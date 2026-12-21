package io.github.jonnyli21.cameraremote

import android.Manifest
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.lifecycle.lifecycleScope
import java.io.IOException
import java.net.InetAddress
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {
    private lateinit var link: CompanionLink
    private lateinit var viewfinder: PhoneViewfinder
    private val debuggable get() = applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
    private var wifiProbe by mutableStateOf<WifiPreviewProbe?>(null)
    private var wifiProbeResult by mutableStateOf("")
    private var wifiCameraServer by mutableStateOf<WifiCameraServer?>(null)
    private var snapshotResult by mutableStateOf("")
    private var snapshotSetup by mutableStateOf<Job?>(null)
    private var snapshotProgress by mutableStateOf("")
    private var snapshotSettings by mutableStateOf(WifiSnapshotSettings())
    private var snapshotSettingsLoading by mutableStateOf(true)
    private val snapshotStore by lazy { WifiSnapshotSettingsStore(this) }
    private var savedSnapshotCertificate: Uri? = null
    private val selectCertificate = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            try {
                contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                val previous = snapshotSettings.certificate
                snapshotSettings = snapshotSettings.copy(certificate = uri)
                if (previous != savedSnapshotCertificate && previous != uri) releaseSnapshotCertificate(previous)
                snapshotResult = ""
            } catch (_: SecurityException) {
                snapshotResult = "Could not retain access to this certificate. Choose it from phone storage."
            }
        }
    }
    private var foreground = false
    private var hasCameraPermission by mutableStateOf(false)
    private var canRequestCameraPermission by mutableStateOf(true)
    private val cameraPermission = Manifest.permission.CAMERA
    private val preferences by lazy { getPreferences(MODE_PRIVATE) }
    private val permissionRequestedKey = "camera_permission_requested"
    private val storagePermissionRequestedKey = "storage_permission_requested"
    private val previewSizeKey = "watch_preview_edge"
    private val previewRefreshKey = "watch_preview_refresh_seconds"
    private var previewSettings by mutableStateOf(WatchPreviewSettings())
    private val storagePermission = Manifest.permission.WRITE_EXTERNAL_STORAGE
    private var canSaveToGallery by mutableStateOf(false)
    private val requestCamera = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        updateCameraAccess()
    }
    private val requestStorage = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        updateCameraAccess()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.getInsetsController(window, window.decorView).isAppearanceLightStatusBars = true
        val savedEdge = preferences.getInt(previewSizeKey, PreviewSize.DETAIL.edge)
        val savedRefresh = preferences.getInt(previewRefreshKey, PreviewRefresh.STANDARD.seconds)
        previewSettings = WatchPreviewSettings(
            PreviewSize.entries.firstOrNull { it.edge == savedEdge } ?: PreviewSize.DETAIL,
            PreviewRefresh.entries.firstOrNull { it.seconds == savedRefresh } ?: PreviewRefresh.STANDARD,
        )
        viewfinder = PhoneViewfinder(this) { link.cameraStateChanged() }
        val tethered = debuggable && intent.getBooleanExtra("connectiq_tethered", false)
        link = CompanionLink(
            this, tethered,
            cameraReady = { foreground && viewfinder.ready && canSaveToGallery },
            capture = { id, onFinished ->
                if (wifiCameraServer?.mode == WifiCameraMode.PREVIEW) viewfinder.cancelWifiFrame()
                viewfinder.capture(id, onFinished)
            },
            requestPreview = viewfinder::requestPreview,
            cancelPreview = viewfinder::cancelPreview,
            previewSettings = { previewSettings },
        )
        link.start()
        if (debuggable) {
            lifecycleScope.launch {
                try {
                    snapshotSettings = withContext(Dispatchers.IO) { snapshotStore.load() }
                    savedSnapshotCertificate = snapshotSettings.certificate
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    snapshotResult = "Could not read saved snapshot settings. Enter them again."
                } finally {
                    snapshotSettingsLoading = false
                }
            }
        }
        setContent {
            MaterialTheme {
                Surface(modifier = Modifier.fillMaxSize()) {
                    ViewfinderScreen()
                }
            }
        }
    }

    @Composable
    private fun ViewfinderScreen() {
        var showDiagnostics by rememberSaveable { mutableStateOf(false) }
        var showPreviewSettings by rememberSaveable { mutableStateOf(false) }
        Column(
            modifier = Modifier.fillMaxSize().safeDrawingPadding(),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                stringResource(R.string.viewfinder_title),
                Modifier.padding(12.dp),
                style = MaterialTheme.typography.titleLarge,
            )
            Box(Modifier.weight(1f).fillMaxSize().background(Color.Black)) {
                val preview = viewfinder.previewView
                if (preview != null) {
                    key(preview) {
                        AndroidView(factory = { preview }, modifier = Modifier.fillMaxSize())
                    }
                }
                if (!viewfinder.ready) {
                    Surface(
                        modifier = Modifier.align(Alignment.Center).padding(16.dp),
                        shape = MaterialTheme.shapes.medium,
                    ) {
                        Column(
                            modifier = Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            CameraMessage()
                        }
                    }
                }
            }
            if (viewfinder.ready && canSaveToGallery) {
                Text(stringResource(R.string.camera_ready), Modifier.padding(top = 8.dp))
            }
            if (viewfinder.ready && !canSaveToGallery) {
                TextButton(onClick = ::askForStoragePermission) {
                    Text(stringResource(R.string.allow_gallery_save))
                }
            }
            Row {
                TextButton(onClick = { showPreviewSettings = true }) {
                    Text(stringResource(R.string.watch_preview_settings))
                }
                TextButton(onClick = { showDiagnostics = true }) {
                    Text(stringResource(R.string.watch_diagnostics))
                }
            }
        }
        if (showDiagnostics) WatchDiagnostics(link, debuggable, onClose = {
            stopWifiProbe("diagnostics_closed")
            showDiagnostics = false
        }) {
            val probe = wifiProbe
            if (probe == null) {
                val addresses = WifiPreviewProbe.addresses(intent.getBooleanExtra("wifi_probe_loopback", false))
                if (addresses.isEmpty()) Text("Join an IPv4 Wi-Fi network to run the probe")
                for (address in addresses) {
                    TextButton(onClick = { startWifiProbe(address) }) {
                        Text("Start Wi-Fi probe on ${address.hostAddress}")
                    }
                }
            } else {
                Text(probe.url)
                TextButton(onClick = { link.sendWifiProbeAddress(probe.url) { wifiProbeResult = it } },
                    enabled = link.available) { Text("Send Wi-Fi address to watch") }
                TextButton(onClick = { stopWifiProbe("manual") }) { Text("Stop Wi-Fi probe") }
            }
            if (wifiProbeResult.isNotEmpty()) Text(wifiProbeResult)
            WifiCameraControls()
        }
        if (showPreviewSettings) {
            WatchPreviewSettingsDialog(previewSettings, ::savePreviewSettings) { showPreviewSettings = false }
        }
    }

    @Composable
    private fun WifiCameraControls() {
        var configuring by remember { mutableStateOf(false) }
        val settings = snapshotSettings
        val server = wifiCameraServer
        if (server != null) {
            Text("${server.mode.label} enabled for up to ${server.mode.durationMs / 60_000} minutes")
            TextButton(onClick = {
                val grant = server.grant()
                if (grant == null) snapshotResult = "End this session and enable a new one"
                else link.sendWifiCameraGrant(server.mode, grant) { if (wifiCameraServer === server) snapshotResult = it }
            }, enabled = link.available) { Text("Send ${server.mode.route} session to watch") }
            TextButton(onClick = { stopWifiCameraServer("manual") }) { Text("Disable ${server.mode.label}") }
        } else if (snapshotSettingsLoading) {
            Text("Loading snapshot settings")
        } else if (snapshotSetup != null) {
            Text(snapshotProgress)
            TextButton(onClick = { stopWifiCameraServer("cancelled") }) { Text("Cancel") }
        } else if (configuring || settings.certificate != null) {
            OutlinedTextField(settings.hostname, { snapshotSettings = settings.copy(hostname = it) },
                label = { Text("Local HTTPS hostname") }, singleLine = true)
            TextButton(onClick = { selectCertificate.launch(arrayOf("*/*")) }) {
                Text(if (settings.certificate == null) "Choose PKCS#12 certificate" else "Replace PKCS#12 certificate")
            }
            OutlinedTextField(settings.password, { snapshotSettings = settings.copy(password = it) },
                label = { Text("PKCS#12 password") }, singleLine = true, visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
            if (settings.updateGoIp || GoIpSnapshotDns.supports(settings.hostname.trim().lowercase())) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Switch(settings.updateGoIp, { snapshotSettings = settings.copy(updateGoIp = it) })
                    Text("Update GoIP when enabling Wi-Fi camera")
                }
                if (settings.updateGoIp) {
                    OutlinedTextField(settings.goIpUsername, { snapshotSettings = settings.copy(goIpUsername = it) },
                        label = { Text("GoIP Routerliste username") }, singleLine = true)
                    OutlinedTextField(settings.goIpPassword, { snapshotSettings = settings.copy(goIpPassword = it) },
                        label = { Text("GoIP Routerliste password") }, singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                }
            }
            TextButton(onClick = { saveWifiCameraSettings() }) { Text("Save Wi-Fi camera settings") }
            val addresses = WifiPreviewProbe.addresses(intent.getBooleanExtra("wifi_probe_loopback", false))
            for (address in addresses) {
                for (mode in WifiCameraMode.entries) {
                    TextButton(onClick = { saveWifiCameraSettings(address, mode) },
                        enabled = settings.certificate != null && settings.hostname.isNotBlank() && viewfinder.ready) {
                        val label = if (mode == WifiCameraMode.PREVIEW) "experimental ${mode.label}" else mode.label
                        Text("Enable $label on ${address.hostAddress}")
                    }
                }
            }
            if (addresses.isEmpty()) Text("Join an IPv4 Wi-Fi network to enable the Wi-Fi camera")
        } else {
            TextButton(onClick = { configuring = true }) { Text("Configure Wi-Fi camera") }
        }
        if (snapshotResult.isNotEmpty()) Text(snapshotResult)
    }

    private fun saveWifiCameraSettings(address: InetAddress? = null, mode: WifiCameraMode = WifiCameraMode.SNAPSHOT) {
        if (!debuggable || !foreground || snapshotSetup != null || wifiCameraServer != null) return
        val settings = snapshotSettings.copy(hostname = snapshotSettings.hostname.trim().lowercase())
        if (address != null && settings.updateGoIp && (!GoIpSnapshotDns.supports(settings.hostname) ||
                settings.goIpUsername.isBlank() || settings.goIpPassword.isEmpty() || !address.isSiteLocalAddress)) {
            snapshotResult = "GoIP needs a .goip.de hostname, Routerliste credentials and a private IPv4 interface."
            return
        }
        snapshotResult = ""
        snapshotProgress = "Saving Wi-Fi camera settings"
        snapshotSetup = lifecycleScope.launch {
            var failure = "Could not save Wi-Fi camera settings."
            try {
                withContext(Dispatchers.IO) { snapshotStore.save(settings) }
                if (savedSnapshotCertificate != settings.certificate) releaseSnapshotCertificate(savedSnapshotCertificate)
                savedSnapshotCertificate = settings.certificate
                snapshotSettings = settings
                if (address == null) {
                    snapshotResult = "Wi-Fi camera settings saved"
                    return@launch
                }
                failure = "Could not read the Wi-Fi camera certificate. Check the hostname, certificate and password."
                snapshotProgress = "Loading Wi-Fi camera certificate"
                val tls = withContext(Dispatchers.IO) {
                    val certificate = settings.certificate ?: throw IOException("Certificate unavailable")
                    val input = contentResolver.openInputStream(certificate) ?: throw IOException("Certificate unavailable")
                    val password = settings.password.toCharArray()
                    try {
                        input.use { WifiCameraServer.tls(it, password, settings.hostname) }
                    } finally {
                        password.fill('\u0000')
                    }
                }
                if (settings.updateGoIp) {
                    failure = "Could not confirm the GoIP address. Check mobile data, GoIP credentials and the selected interface."
                    snapshotProgress = "Checking GoIP address"
                    withContext(Dispatchers.IO) {
                        GoIpSnapshotDns.ensureAddress(settings, address) {
                            withContext(Dispatchers.Main) { snapshotProgress = "Updating GoIP and waiting for DNS" }
                        }
                    }
                }
                failure = "Could not start ${mode.label} on the selected interface."
                wifiCameraServer = WifiCameraServer(address, settings.hostname, tls, mode, { onFrame ->
                    if (mode == WifiCameraMode.PREVIEW && link.capturePending) {
                        onFrame(null)
                    } else {
                        val edge = if (mode == WifiCameraMode.PREVIEW) previewSettings.size.edge else PreviewSize.DETAIL.edge
                        viewfinder.requestWifiFrame(edge, onFrame)
                    }
                }, viewfinder::cancelWifiFrame) {
                    stopWifiCameraServer("expired")
                    snapshotResult = "${mode.label} session expired"
                }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                snapshotResult = failure
            } finally {
                snapshotSetup = null
            }
        }
    }

    private fun releaseSnapshotCertificate(uri: Uri?) {
        if (uri != null) {
            runCatching { contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        }
    }

    private fun stopWifiCameraServer(reason: String) {
        snapshotSetup?.cancel()
        wifiCameraServer?.stop(reason)
        wifiCameraServer = null
        snapshotResult = ""
    }

    private fun savePreviewSettings(settings: WatchPreviewSettings) {
        previewSettings = settings
        preferences.edit()
            .putInt(previewSizeKey, settings.size.edge)
            .putInt(previewRefreshKey, settings.refresh.seconds)
            .apply()
    }

    @Composable
    private fun CameraMessage() {
        when {
            !hasCameraPermission -> {
                val message = if (canRequestCameraPermission) {
                    R.string.camera_permission_required
                } else {
                    R.string.camera_permission_settings
                }
                Text(stringResource(message), textAlign = TextAlign.Center)
                if (canRequestCameraPermission) {
                    Button(onClick = ::askForCameraPermission) {
                        Text(stringResource(R.string.allow_camera))
                    }
                } else {
                    Button(onClick = ::openAppSettings) {
                        Text(stringResource(R.string.app_settings))
                    }
                }
            }
            viewfinder.state == PhoneViewfinder.State.UNAVAILABLE -> {
                Text(stringResource(R.string.camera_unavailable))
                Text(stringResource(R.string.camera_unavailable_detail), textAlign = TextAlign.Center)
                Button(onClick = {
                    viewfinder.stop()
                    updateCameraAccess()
                }) {
                    Text(stringResource(R.string.camera_retry))
                }
            }
            else -> Text(stringResource(R.string.camera_starting))
        }
    }

    private fun askForCameraPermission() {
        preferences.edit().putBoolean(permissionRequestedKey, true).apply()
        requestCamera.launch(cameraPermission)
    }

    private fun openAppSettings() {
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
    }

    private fun askForStoragePermission() {
        if (preferences.getBoolean(storagePermissionRequestedKey, false) &&
            !shouldShowRequestPermissionRationale(storagePermission)
        ) {
            openAppSettings()
            return
        }
        preferences.edit().putBoolean(storagePermissionRequestedKey, true).apply()
        requestStorage.launch(storagePermission)
    }

    private fun updateCameraAccess() {
        canSaveToGallery = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ||
            checkSelfPermission(storagePermission) == PackageManager.PERMISSION_GRANTED
        link.cameraStateChanged()
        hasCameraPermission = checkSelfPermission(cameraPermission) == PackageManager.PERMISSION_GRANTED
        canRequestCameraPermission = !preferences.getBoolean(permissionRequestedKey, false) ||
            shouldShowRequestPermissionRationale(cameraPermission)
        if (foreground && hasCameraPermission) viewfinder.start() else viewfinder.stop()
    }

    override fun onResume() {
        super.onResume()
        foreground = true
        updateCameraAccess()
        if (!hasCameraPermission && !preferences.getBoolean(permissionRequestedKey, false)) {
            askForCameraPermission()
        }
        link.resume()
    }

    override fun onPause() {
        stopWifiProbe("activity_paused")
        stopWifiCameraServer("activity_paused")
        foreground = false
        viewfinder.stop()
        link.pause()
        super.onPause()
    }

    override fun onDestroy() {
        link.close()
        super.onDestroy()
    }

    private fun startWifiProbe(address: InetAddress) {
        wifiProbeResult = ""
        try {
            wifiProbe = WifiPreviewProbe(address)
        } catch (_: IOException) {
            wifiProbeResult = "Could not listen on ${address.hostAddress}"
        }
    }

    private fun stopWifiProbe(reason: String) {
        wifiProbe?.stop(reason)
        wifiProbe = null
        wifiProbeResult = ""
    }
}

@Composable
private fun WatchPreviewSettingsDialog(
    settings: WatchPreviewSettings,
    onChange: (WatchPreviewSettings) -> Unit,
    onClose: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.watch_preview_settings)) },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(Modifier.selectableGroup()) {
                    Text(stringResource(R.string.watch_preview_size), style = MaterialTheme.typography.titleSmall)
                    for (size in PreviewSize.entries) {
                        PreviewOption(stringResource(size.label), settings.size == size) {
                            onChange(settings.copy(size = size))
                        }
                    }
                }
                Column(Modifier.selectableGroup()) {
                    Text(stringResource(R.string.watch_preview_refresh), style = MaterialTheme.typography.titleSmall)
                    for (refresh in PreviewRefresh.entries) {
                        PreviewOption(
                            stringResource(R.string.watch_preview_refresh_seconds, refresh.seconds),
                            settings.refresh == refresh,
                        ) {
                            onChange(settings.copy(refresh = refresh))
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onClose) { Text(stringResource(R.string.close_diagnostics)) }
        },
    )
}

@Composable
private fun PreviewOption(label: String, selected: Boolean, onSelect: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth()
            .selectable(selected, onClick = onSelect, role = Role.RadioButton)
            .padding(vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RadioButton(selected = selected, onClick = null)
        Text(label)
    }
}

@Composable
private fun WatchDiagnostics(
    link: CompanionLink,
    debuggable: Boolean,
    onClose: () -> Unit,
    wifiControls: @Composable () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.watch_diagnostics)) },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(link.transportStatus)
                Text(if (link.available) "Link available" else "Link unavailable")
                Button(onClick = link::ping, enabled = link.canPing) {
                    Text("Ping watch")
                }
                if (link.result.isNotEmpty()) Text(link.result)
                TextButton(onClick = link::togglePreviewDelivery) {
                    Text(if (link.previewDeliveryPaused) "Resume preview delivery" else "Pause preview delivery")
                }
                if (debuggable) {
                    wifiControls()
                    Text(
                        when {
                            link.testLinkDown -> "Simulated disconnect (10 seconds)"
                            link.captureDisconnect != null -> "Armed: ${link.captureDisconnect?.label}"
                            else -> "Simulate disconnect on next shutter press"
                        },
                    )
                    for (point in CaptureDisconnect.entries) {
                        TextButton(onClick = { link.armCaptureDisconnect(point) }, enabled = !link.testLinkDown) {
                            Text(point.label)
                        }
                    }
                }
                for (trial in PreviewTrial.entries) {
                    Button(onClick = { link.sendPreview(trial) }, enabled = link.canSendPreview) {
                        Text(trial.label)
                    }
                }
                if (link.preview.result.isNotEmpty()) Text(link.preview.result)
            }
        },
        confirmButton = {
            TextButton(onClick = onClose) { Text(stringResource(R.string.close_diagnostics)) }
        },
    )
}
