package io.github.jonnyli21.cameraremote

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.lifecycleScope
import com.garmin.android.connectiq.ConnectIQ
import com.garmin.android.connectiq.ConnectIQ.IQMessageStatus
import com.garmin.android.connectiq.IQApp
import com.garmin.android.connectiq.IQDevice
import com.garmin.android.connectiq.IQDevice.IQDeviceStatus
import com.garmin.android.connectiq.exception.InvalidStateException
import com.garmin.android.connectiq.exception.ServiceUnavailableException
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal enum class CaptureDisconnect(val label: String) {
    BEFORE_ACCEPTANCE("Before acceptance"),
    AFTER_ACCEPTANCE("After acceptance"),
    AFTER_SAVE("After gallery save"),
}

internal class CompanionLink(
    private val activity: ComponentActivity,
    tethered: Boolean,
    private val cameraReady: () -> Boolean,
    private val capture: (String, (Boolean) -> Unit) -> Unit,
    private val requestPreview: (Int, (LivePreviewFrame?) -> Unit) -> Unit,
    private val cancelPreview: () -> Unit,
    private val previewSettings: () -> WatchPreviewSettings,
) : ConnectIQ.ConnectIQListener {
    private companion object {
        const val WATCH_APP_ID = "5801fe3f07ba48b9b69f68e8193fab9d"
        const val PING = "1:ping:"
        const val PONG = "1:pong:"
        const val ACK = "1:ack:"
        const val TAKE = "1:take:"
        const val STATUS = "1:stat:"
        const val OUTCOME = "1:shot:"
        const val PREVIEW_RECEIPT = "1:preview-received:"
        const val PREVIEW_BUSY = "1:preview-busy:"
        const val PREVIEW_FRAME = "1:preview-frame:"
        const val PREVIEW_ERROR = "1:preview-error:"
        const val PREVIEW_TAG = "CameraRemotePreview"
        const val PACED_PING_PREFIX = "r-p-"
        const val PREVIEW_SEND_RETRY_MS = 100L
        const val TIMEOUT_MS = 5_000L
        const val PROBE_INTERVAL_MS = 3_000L
        const val LINK_EXPIRY_MS = 8_000L
        const val TEST_DISCONNECT_MS = 10_000L
        const val CONFIRMATION_RETRY_MS = 500L
        const val TAG = "CameraRemoteLink"
        const val SHUTTER_TAG = "RemoteShutter"
    }

    private data class PendingPing(val id: String, val sentAt: Long, val manual: Boolean)
    private enum class PreviewRequest(val prefix: String, val size: PreviewSize, val paced: Boolean) {
        DETAIL("1:preview:", PreviewSize.DETAIL, false),
        SMALL("1:preview-small:", PreviewSize.SMALL, false),
        PACED_DETAIL("1:preview-paced:", PreviewSize.DETAIL, true),
        PACED_SMALL("1:preview-paced-small:", PreviewSize.SMALL, true),
    }

    private enum class CaptureOutcome(val wireValue: String) {
        TAKING("taking"), SAVED("saved"), FAILED("failed"), UNKNOWN("unknown"),
    }

    private data class CompletedCapture(val id: String, val outcome: CaptureOutcome)

    private val sdk = ConnectIQ.getInstance(
        activity,
        if (tethered) ConnectIQ.IQConnectType.TETHERED else ConnectIQ.IQConnectType.WIRELESS,
    )
    // The tethered SDK reports incoming messages with an empty application ID.
    private val watchApp = IQApp(if (tethered) "" else WATCH_APP_ID)
    private val handler = Handler(Looper.getMainLooper())
    private val previewSends = mutableListOf<Job>()
    val preview = PreviewProbe(handler) {
        previewSends.forEach(Job::cancel)
        previewSends.clear()
    }
    @OptIn(ExperimentalCoroutinesApi::class)
    private val sendDispatcher = Dispatchers.IO.limitedParallelism(1)
    private val controlSends = AtomicInteger()
    private val expireLink = Runnable { invalidateLink("heartbeat_expired") }
    private val restoreTestLink = Runnable {
        testLinkDown = false
        Log.i(SHUTTER_TAG, "event=test_link_restored")
        probeNow()
    }
    private val previewTimeout = Runnable { stopLivePreview("timeout") }
    private val pingTimeout = Runnable {
        pending?.let { Log.i(TAG, "heartbeat id=${it.id} event=pong_timeout") }
        finishPing("No pong")
    }
    private val probe = object : Runnable {
        override fun run() {
            if (pending == null) sendPing(manual = false)
            handler.postDelayed(this, PROBE_INTERVAL_MS)
        }
    }
    private var target: IQDevice? = null
    private var pending by mutableStateOf<PendingPing?>(null)
    private var foreground = false
    private var closed = false
    // Include a link epoch in heartbeat IDs so the watch also notices short outages.
    private var linkEpoch = UUID.randomUUID().toString().take(13)
    private var shutterOffer: String? = null
    private var expiredOffer: String? = null
    private var activeCapture by mutableStateOf<String?>(null)
    private var completedCapture: CompletedCapture? = null
    private var livePreviewId: String? = null
    private var livePreviewSend: Job? = null
    private var pacedPreview by mutableStateOf(false)
    var captureDisconnect by mutableStateOf<CaptureDisconnect?>(null)
        private set
    var testLinkDown by mutableStateOf(false)
        private set

    var transportStatus by mutableStateOf("Connecting to Garmin")
        private set
    private var transportConnected by mutableStateOf(false)
    var available by mutableStateOf(false)
        private set
    var result by mutableStateOf("")
        private set
    var previewDeliveryPaused by mutableStateOf(false)
        private set
    private val canCommunicate: Boolean get() = foreground && transportConnected && !testLinkDown
    val canPing: Boolean get() = canCommunicate && !pacedPreview && pending?.manual != true
    val canSendPreview: Boolean get() = available && activeCapture == null && !preview.running && livePreviewId == null
    val capturePending: Boolean get() = activeCapture != null

    fun start() = sdk.initialize(activity, false, this)

    fun resume() {
        foreground = true
        handler.post(probe)
    }

    fun pause() {
        foreground = false
        handler.removeCallbacks(probe)
        invalidateLink("paused")
    }

    fun close() {
        closed = true
        pause()
        handler.removeCallbacks(restoreTestLink)
        try {
            sdk.unregisterAllForEvents()
        } catch (_: InvalidStateException) {
            // Initialization can fail before the activity closes.
        }
        try {
            sdk.shutdown(activity)
        } catch (_: InvalidStateException) {
            // The SDK may already be shut down.
        }
    }

    override fun onSdkReady() = activity.runOnUiThread {
        if (closed) return@runOnUiThread
        withSdk {
            val known = sdk.knownDevices.orEmpty()
            val device = known.singleOrNull { it.friendlyName.equals("Venu 2", ignoreCase = true) }
                ?: known.singleOrNull()
            if (device == null) {
                transportStatus = "Pair a Venu 2 in Garmin Connect and reopen this app"
                return@withSdk
            }
            target = device
            sdk.registerForDeviceEvents(device) { _, status ->
                activity.runOnUiThread {
                    if (!closed) updateDeviceStatus(device, status)
                }
            }
            sdk.registerForAppEvents(device, watchApp) { _, _, messages, status ->
                activity.runOnUiThread {
                    if (canCommunicate && status == IQMessageStatus.SUCCESS) {
                        onMessage(device, messages.singleOrNull() as? String)
                    }
                }
            }
            updateDeviceStatus(device, sdk.getDeviceStatus(device))
        }
    }

    override fun onInitializeError(status: ConnectIQ.IQSdkErrorStatus) = activity.runOnUiThread {
        if (!closed) transportLost("Garmin SDK: ${status.name}")
    }

    override fun onSdkShutDown() = activity.runOnUiThread {
        if (!closed) transportLost("Garmin service stopped. Reopen this app.")
    }

    fun ping() = sendPing(manual = true)

    fun cameraStateChanged() {
        if (!cameraReady()) {
            expireOffer("camera_unavailable")
            stopLivePreview("camera unavailable")
        }
        if (pending == null) sendPing(manual = false)
    }

    fun sendPreview(trial: PreviewTrial) {
        val device = target ?: return
        if (!foreground || !canSendPreview) return
        preview.start(trial) { payload, report -> previewSends.add(send(device, payload, report = report)) }
    }

    fun sendWifiProbeAddress(url: String, onResult: (String) -> Unit) {
        val device = target ?: return
        if (!foreground || !available) return
        send(device, "1:wifi-probe:$url") { status ->
            Log.i("CameraRemoteWifi", "event=provision_sdk status=$status")
            onResult("Address send: $status")
        }
    }

    fun sendWifiCameraGrant(mode: WifiCameraMode, grant: String, onResult: (String) -> Unit) {
        val device = target ?: return
        if (!foreground || !available) return
        send(device, grant) { status ->
            Log.i("CameraRemoteWifi", "${mode.route} event=provision_sdk status=$status")
            onResult("${mode.label} session send: $status")
        }
    }

    fun togglePreviewDelivery() {
        previewDeliveryPaused = !previewDeliveryPaused
        if (previewDeliveryPaused) stopLivePreview("delivery paused")
    }

    fun armCaptureDisconnect(point: CaptureDisconnect) {
        captureDisconnect = if (captureDisconnect == point) null else point
    }

    private fun simulateDisconnect(point: CaptureDisconnect, id: String): Boolean {
        if (captureDisconnect != point) return false
        captureDisconnect = null
        testLinkDown = true
        Log.i(SHUTTER_TAG, "id=$id event=test_link_lost point=${point.name}")
        invalidateLink("test_disconnect")
        handler.postDelayed(restoreTestLink, TEST_DISCONNECT_MS)
        return true
    }

    private fun sendPing(manual: Boolean) {
        val device = target ?: return
        if (!canPing) return

        // Keep the link epoch before the first dot so older watches can still recognize it.
        val settings = previewSettings()
        val id = "$PACED_PING_PREFIX$linkEpoch.${UUID.randomUUID()}.${settings.size.edge}.${settings.refresh.seconds}"
        val ping = PendingPing(id, SystemClock.elapsedRealtime(), manual)
        pending = ping
        if (manual) result = "Waiting for pong"
        handler.removeCallbacks(pingTimeout)
        handler.postDelayed(pingTimeout, TIMEOUT_MS)
        send(device, PING + ping.id)
    }

    private fun onMessage(device: IQDevice, payload: String?) {
        if (payload == null || preview.onMessage(payload)) return
        if (payload.startsWith(PREVIEW_RECEIPT)) {
            val id = payload.substring(PREVIEW_RECEIPT.length)
            if (pacedPreview && id == livePreviewId && livePreviewSend != null) {
                stopLivePreview("watch_received")
            }
            return
        }
        val previewRequest = PreviewRequest.entries.firstOrNull { payload.startsWith(it.prefix) }
        if (previewRequest != null) {
            val fields = payload.substring(previewRequest.prefix.length).split(':', limit = 2)
            if (fields.all { id -> id.length in 1..32 && id.all { it in '0'..'9' || it == '-' } }) {
                val id = fields[0]
                val receipt = fields.getOrNull(1)
                val edge = previewRequest.size.edge
                val paced = previewRequest.paced
                Log.i(PREVIEW_TAG, "live id=$id event=request_received edge=$edge paced=$paced receipt=$receipt")
                if (receipt != null && receipt != id && receipt == livePreviewId && livePreviewSend != null) {
                    stopLivePreview("watch_received")
                }
                sendLivePreview(device, id, edge, paced)
            }
            return
        }
        if (payload.startsWith(TAKE) || payload.startsWith(STATUS)) {
            val id = payload.substring(TAKE.length)
            if (id.length == 36) onCaptureMessage(device, id, payload.startsWith(TAKE))
            return
        }
        if (payload.length !in (PING.length + 1)..(PING.length + 64)) return

        val id = payload.substring(PING.length)
        when (payload.substring(0, PING.length)) {
            PING -> send(device, PONG + id)
            PONG -> {
                val ping = pending ?: return
                if (id != ping.id) return
                val elapsed = SystemClock.elapsedRealtime() - ping.sentAt
                Log.i(TAG, "heartbeat id=$id event=pong_received elapsed_ms=$elapsed")
                if (elapsed >= TIMEOUT_MS) {
                    finishPing("No pong")
                    return
                }
                markAvailable()
                // A ready offer is also the ID of the single request it can authorize.
                if (cameraReady() && activeCapture == null && shutterOffer == null) {
                    shutterOffer = UUID.randomUUID().toString()
                }
                send(device, ACK + id + ":" + (shutterOffer ?: "-"))
                finishPing("Pong: $elapsed ms")
                handler.removeCallbacks(probe)
                handler.postDelayed(probe, PROBE_INTERVAL_MS)
                if (ping.manual) Log.i(TAG, "phone rtt_ms=$elapsed")
            }
        }
    }

    private fun sendLivePreview(device: IQDevice, id: String, edge: Int, paced: Boolean) {
        val skipReason = when {
            previewDeliveryPaused -> "delivery_paused"
            !available -> "link_unavailable"
            activeCapture != null -> "capture_active"
            preview.running -> "probe_active"
            livePreviewId != null -> "preview_in_progress"
            !cameraReady() -> "camera_unavailable"
            paced && pending != null -> "heartbeat_pending"
            else -> null
        }
        if (skipReason != null) {
            Log.i(PREVIEW_TAG, "live id=$id event=request_skipped reason=$skipReason active_id=$livePreviewId")
            if (skipReason == "heartbeat_pending") send(device, PREVIEW_BUSY + id)
            return
        }
        livePreviewId = id
        pacedPreview = paced
        handler.postDelayed(previewTimeout, TIMEOUT_MS)
        val started = SystemClock.elapsedRealtime()
        requestPreview(edge) { frame ->
            if (livePreviewId != id) return@requestPreview
            val payload = if (frame == null) {
                PREVIEW_ERROR + id
            } else {
                PREVIEW_FRAME + id + ":" + frame.width.toString().padStart(2, '0') +
                    frame.height.toString().padStart(2, '0') + ":" + frame.encode()
            }
            Log.i(PREVIEW_TAG, "live id=$id edge=$edge width=${frame?.width} height=${frame?.height} " +
                "message_chars=${payload.length} read_ms=${SystemClock.elapsedRealtime() - started}")
            livePreviewSend = send(device, payload, control = false) { status ->
                if (livePreviewId == id) {
                    if (paced && frame != null && status == "SUCCESS") {
                        Log.i(PREVIEW_TAG, "live id=$id event=sdk_sent waiting_for=watch_receipt")
                    } else {
                        stopLivePreview("SDK $status")
                    }
                }
            }
        }
    }

    private fun stopLivePreview(reason: String) {
        val id = livePreviewId ?: return
        val wasPaced = pacedPreview
        pacedPreview = false
        livePreviewId = null
        handler.removeCallbacks(previewTimeout)
        cancelPreview()
        livePreviewSend?.cancel()
        livePreviewSend = null
        Log.i(PREVIEW_TAG, "live id=$id finished=$reason")
        if (wasPaced && foreground && transportConnected && activeCapture == null) {
            handler.removeCallbacks(probe)
            handler.post(probe)
        }
    }

    private fun onCaptureMessage(device: IQDevice, id: String, take: Boolean) {
        Log.i(SHUTTER_TAG, "id=$id event=${if (take) "take_received" else "status_received"}")
        val completed = completedCapture
        when {
            id == activeCapture -> sendOutcome(device, id, CaptureOutcome.TAKING)
            id == completed?.id -> sendOutcome(device, id, completed.outcome)
            id == expiredOffer -> sendOutcome(device, id, CaptureOutcome.FAILED)
            !take && id == shutterOffer -> {
                // A query can close an unaccepted request, even if its TAKE arrives later.
                expireOffer("status_before_acceptance")
                sendOutcome(device, id, CaptureOutcome.FAILED)
            }
            !take -> sendOutcome(device, id, CaptureOutcome.UNKNOWN)
            !available || id != shutterOffer || activeCapture != null || !cameraReady() ->
                sendOutcome(device, id, CaptureOutcome.FAILED)
            else -> {
                if (simulateDisconnect(CaptureDisconnect.BEFORE_ACCEPTANCE, id)) return
                shutterOffer = null
                activeCapture = id
                Log.i(SHUTTER_TAG, "id=$id event=accepted")
                simulateDisconnect(CaptureDisconnect.AFTER_ACCEPTANCE, id)
                preview.cancel("capture requested")
                stopLivePreview("capture requested")
                capture(id) { saved ->
                    val outcome = if (saved) CaptureOutcome.SAVED else CaptureOutcome.FAILED
                    activeCapture = null
                    completedCapture = CompletedCapture(id, outcome)
                    Log.i(SHUTTER_TAG, "id=$id event=completed outcome=${outcome.wireValue}")
                    if (saved) simulateDisconnect(CaptureDisconnect.AFTER_SAVE, id)
                    if (sendOutcome(device, id, outcome)) {
                        val completionEpoch = linkEpoch
                        // Retry once on the same link. A new link recovers by querying the request.
                        handler.postDelayed({
                            if (linkEpoch == completionEpoch && completedCapture?.id == id && activeCapture == null) {
                                sendOutcome(device, id, outcome)
                            }
                        }, CONFIRMATION_RETRY_MS)
                    }
                    if (pending == null) sendPing(manual = false)
                }
            }
        }
    }

    private fun sendOutcome(device: IQDevice, id: String, outcome: CaptureOutcome): Boolean {
        if (closed || !canCommunicate || !available) {
            Log.i(SHUTTER_TAG, "id=$id event=outcome_deferred outcome=${outcome.wireValue}")
            return false
        }
        Log.i(SHUTTER_TAG, "id=$id event=outcome_queued outcome=${outcome.wireValue}")
        send(device, OUTCOME + id + ":" + outcome.wireValue)
        return true
    }

    private fun send(
        device: IQDevice,
        payload: Any,
        control: Boolean = true,
        report: ((String) -> Unit)? = null,
    ): Job {
        val heartbeat = when {
            payload !is String -> null
            payload.startsWith(PING) -> payload
            payload.startsWith(ACK) -> payload.substringBeforeLast(':')
            else -> null
        }
        val queuedAt = SystemClock.elapsedRealtime()
        heartbeat?.let { Log.i(TAG, "heartbeat message=$it event=queued") }
        val listener = report?.let {
            ConnectIQ.IQSendMessageListener { _, _, status ->
                handler.post { it(status.name) }
            }
        }
        if (control) controlSends.incrementAndGet()
        val job = activity.lifecycleScope.launch {
            try {
                do {
                    val sent = withContext(sendDispatcher) {
                        if (!control && controlSends.get() > 0) {
                            false
                        } else {
                            heartbeat?.let {
                                Log.i(TAG, "heartbeat message=$it event=submitting queue_ms=" +
                                    (SystemClock.elapsedRealtime() - queuedAt))
                            }
                            sdk.sendMessage(device, watchApp, payload, listener, true)
                            true
                        }
                    }
                    // Keep the frame cancellable while control messages take the next SDK slot.
                    if (!sent) delay(PREVIEW_SEND_RETRY_MS)
                } while (!sent)
            } catch (error: InvalidStateException) {
                Log.w(TAG, "Connect IQ send failed", error)
                report?.invoke("SDK_INVALID_STATE")
            } catch (error: ServiceUnavailableException) {
                Log.w(TAG, "Connect IQ send failed", error)
                report?.invoke("SDK_UNAVAILABLE")
            }
        }
        if (control) job.invokeOnCompletion { controlSends.decrementAndGet() }
        return job
    }

    private fun markAvailable() {
        available = true
        handler.removeCallbacks(expireLink)
        handler.postDelayed(expireLink, LINK_EXPIRY_MS)
    }

    private fun finishPing(message: String) {
        val ping = pending ?: return
        pending = null
        handler.removeCallbacks(pingTimeout)
        if (ping.manual) result = message
    }

    private fun updateDeviceStatus(device: IQDevice, status: IQDeviceStatus) {
        if (status == IQDeviceStatus.CONNECTED) {
            val reconnecting = !transportConnected
            transportConnected = true
            transportStatus = "${device.friendlyName} connected"
            if (reconnecting) probeNow()
        } else {
            transportLost("${device.friendlyName} disconnected")
        }
    }

    private fun transportLost(message: String) {
        transportConnected = false
        transportStatus = message
        invalidateLink("transport_disconnected")
    }

    private fun invalidateLink(reason: String) {
        Log.i(TAG, "heartbeat event=link_invalidated reason=$reason active_id=$activeCapture")
        available = false
        expireOffer(reason)
        linkEpoch = UUID.randomUUID().toString().take(13)
        handler.removeCallbacks(expireLink)
        finishPing("Disconnected")
        preview.cancel(reason)
        stopLivePreview(reason)
    }

    private fun expireOffer(reason: String) {
        val id = shutterOffer ?: return
        shutterOffer = null
        expiredOffer = id
        Log.i(SHUTTER_TAG, "id=$id event=offer_expired reason=$reason")
    }

    private fun probeNow() {
        if (!canCommunicate) return
        handler.removeCallbacks(probe)
        handler.post(probe)
    }

    private inline fun withSdk(action: () -> Unit) {
        try {
            action()
        } catch (_: InvalidStateException) {
            transportLost("Garmin service unavailable. Reopen this app.")
        } catch (_: ServiceUnavailableException) {
            transportLost("Garmin Connect unavailable. Open it and reopen this app.")
        }
    }
}
