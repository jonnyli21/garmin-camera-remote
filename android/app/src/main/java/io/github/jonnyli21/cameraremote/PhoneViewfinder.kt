package io.github.jonnyli21.cameraremote

import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Log
import android.util.Rational
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.camera.core.CameraInfo
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.core.UseCaseGroup
import androidx.camera.core.ViewPort
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.core.view.doOnLayout
import androidx.lifecycle.LiveData
import androidx.lifecycle.Observer
import java.util.concurrent.ExecutionException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor

internal class PhoneViewfinder(
    private val activity: ComponentActivity,
    private val onStateChanged: () -> Unit,
) {
    enum class State { INACTIVE, STARTING, READY, UNAVAILABLE }

    var state by mutableStateOf(State.INACTIVE)
        private set
    val ready: Boolean get() = state == State.READY

    var previewView by mutableStateOf<PreviewView?>(null)
        private set

    private var provider: ProcessCameraProvider? = null
    private var previewUseCase: Preview? = null
    private var imageCapture: ImageCapture? = null
    private var analysis: ImageAnalysis? = null
    private var analysisEnabled = true
    private var cameraInfo: CameraInfo? = null
    private var previewRotation = 0
    private var previewRequested: PreviewRequest? = null
    private var wifiFrameRequested: PreviewRequest? = null
    private var cameraState: LiveData<CameraState>? = null
    private val cameraObserver = Observer<CameraState> { updateState() }
    private val streamObserver = Observer<PreviewView.StreamState> { updateState() }

    private data class PreviewRequest(val edge: Int, val complete: (LivePreviewFrame?) -> Unit)

    fun start() {
        if (previewView != null) return
        val view = PreviewView(activity).apply {
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            scaleType = PreviewView.ScaleType.FIT_CENTER
        }
        previewView = view
        publishState(State.STARTING)
        view.doOnLayout { bindCamera(view) }
    }

    private fun bindCamera(view: PreviewView) {
        if (previewView !== view) return
        val future = ProcessCameraProvider.getInstance(activity)
        future.addListener({
            // Permission dialogs, Home and lock can interrupt camera initialization.
            if (previewView !== view) return@addListener
            try {
                val cameraProvider = future.get()
                provider = cameraProvider
                val rotation = checkNotNull(view.display).rotation
                val useCase = Preview.Builder().build()
                useCase.setSurfaceProvider(view.surfaceProvider)
                previewUseCase = useCase
                val still = ImageCapture.Builder()
                    .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                    .setResolutionSelector(
                        ResolutionSelector.Builder()
                            .setAllowedResolutionMode(ResolutionSelector.PREFER_HIGHER_RESOLUTION_OVER_CAPTURE_RATE)
                            .setResolutionFilter { sizes, _ -> sizes.sortedByDescending { it.width.toLong() * it.height } }
                            .build(),
                    )
                    .build()
                imageCapture = still
                val analyzer = if (analysisEnabled) {
                    ImageAnalysis.Builder()
                        .setTargetRotation(rotation)
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .build()
                } else null
                analysis = analyzer
                analyzer?.setAnalyzer(ContextCompat.getMainExecutor(activity)) { image ->
                    val upright = analysis === analyzer && image.imageInfo.rotationDegrees == previewRotation
                    val request = previewRequested?.takeIf {
                        upright
                    }
                    val wifi = wifiFrameRequested?.takeIf { upright }
                    val previewFrame: LivePreviewFrame?
                    val wifiFrame: LivePreviewFrame?
                    try {
                        previewFrame = request?.let { encodeFrame(image, it.edge) }
                        wifiFrame = when {
                            wifi == null -> null
                            request?.edge == wifi.edge -> previewFrame
                            else -> encodeFrame(image, wifi.edge)
                        }
                    } finally {
                        image.close()
                    }
                    if (request != null) {
                        previewRequested = null
                        request.complete(previewFrame)
                    }
                    if (wifi != null) {
                        wifiFrameRequested = null
                        wifi.complete(wifiFrame)
                    }
                }
                // Frame the rear camera at 4:3 in landscape and 3:4 in portrait.
                val ratio = if (view.width >= view.height) Rational(4, 3) else Rational(3, 4)
                val viewport = ViewPort.Builder(ratio, rotation).build()
                fun bind(analysisUseCase: ImageAnalysis?) = cameraProvider.bindToLifecycle(
                    activity, CameraSelector.DEFAULT_BACK_CAMERA,
                    UseCaseGroup.Builder().setViewPort(viewport).addUseCase(useCase).addUseCase(still)
                        .apply { analysisUseCase?.let { addUseCase(it) } }.build(),
                )
                val camera = try {
                    bind(analyzer)
                } catch (error: IllegalArgumentException) {
                    if (analyzer == null) throw error
                    Log.w("CameraRemotePreview", "Camera analysis unavailable, keeping the Remote Shutter", error)
                    analyzer.clearAnalyzer()
                    cameraProvider.unbind(useCase, still, analyzer)
                    analysis = null
                    analysisEnabled = false
                    bind(null)
                }
                cameraInfo = camera.cameraInfo
                cameraState = camera.cameraInfo.cameraState
                view.previewStreamState.observe(activity, streamObserver)
                cameraState?.observe(activity, cameraObserver)
            } catch (error: ExecutionException) {
                reportFailure(error)
            } catch (error: RuntimeException) {
                reportFailure(error)
            }
        }, ContextCompat.getMainExecutor(activity))
    }

    fun stop() {
        publishState(State.INACTIVE)
        previewView?.previewStreamState?.removeObserver(streamObserver)
        cameraState?.removeObserver(cameraObserver)
        previewView = null
        cameraState = null
        cameraInfo = null
        previewRequested = null
        cancelWifiFrame()
        analysis?.clearAnalyzer()
        provider?.unbind(*listOfNotNull(previewUseCase, imageCapture, analysis).toTypedArray())
        previewUseCase = null
        imageCapture = null
        analysis = null
        provider = null
    }

    fun requestPreview(edge: Int, onFrame: (LivePreviewFrame?) -> Unit) {
        if (prepareAnalysis()) previewRequested = PreviewRequest(edge, onFrame) else onFrame(null)
    }

    fun requestWifiFrame(edge: Int, onFrame: (LivePreviewFrame?) -> Unit) {
        if (prepareAnalysis()) wifiFrameRequested = PreviewRequest(edge, onFrame) else onFrame(null)
    }

    fun cancelWifiFrame() {
        val request = wifiFrameRequested
        wifiFrameRequested = null
        request?.complete?.invoke(null)
    }

    private fun prepareAnalysis(): Boolean {
        val analyzer = analysis
        val display = previewView?.display
        val info = cameraInfo
        if (!ready || analyzer == null || display == null || info == null) return false
        previewRotation = info.getSensorRotationDegrees(display.rotation)
        analyzer.targetRotation = display.rotation
        return true
    }

    private fun encodeFrame(image: androidx.camera.core.ImageProxy, edge: Int): LivePreviewFrame? {
        return try {
            LivePreviewFrame.from(image, edge)
        } catch (error: RuntimeException) {
            Log.w("CameraRemotePreview", "Could not read the camera frame", error)
            null
        }
    }

    fun cancelPreview() {
        previewRequested = null
    }

    fun capture(id: String, onFinished: (Boolean) -> Unit) {
        val still = imageCapture
        if (!ready || still == null) {
            onFinished(false)
            return
        }
        val receivedAt = SystemClock.elapsedRealtime()
        val media = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "CameraRemote-$id.jpg")
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_DCIM}/Camera Remote")
            }
        }
        val output = ImageCapture.OutputFileOptions.Builder(
            activity.contentResolver, MediaStore.Images.Media.EXTERNAL_CONTENT_URI, media,
        ).build()
        try {
            previewView?.display?.let { still.targetRotation = it.rotation }
            still.takePicture(output, Dispatchers.IO.asExecutor(), object : ImageCapture.OnImageSavedCallback {
                override fun onCaptureStarted() {
                    Log.i("RemoteShutter", "id=$id request_to_capture_started_ms=${SystemClock.elapsedRealtime() - receivedAt}")
                }

                override fun onImageSaved(output: ImageCapture.OutputFileResults) {
                    val saved = isPublished(output.savedUri)
                    Log.i("RemoteShutter", "id=$id gallery_published=$saved request_to_gallery_ms=${SystemClock.elapsedRealtime() - receivedAt}")
                    activity.runOnUiThread { onFinished(saved) }
                }

                override fun onError(error: ImageCaptureException) {
                    Log.w("RemoteShutter", "Capture failed for $id", error)
                    activity.runOnUiThread { onFinished(false) }
                }
            })
        } catch (error: RuntimeException) {
            Log.w("RemoteShutter", "Could not start capture $id", error)
            onFinished(false)
        }
    }

    private fun isPublished(uri: Uri?): Boolean {
        if (uri == null) return false
        val pendingColumn = MediaStore.Images.Media.IS_PENDING
        val hasPendingColumn = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val columns = arrayOf(if (hasPendingColumn) pendingColumn else MediaStore.Images.Media._ID)
        return try {
            activity.contentResolver.query(uri, columns, null, null, null)?.use {
                it.moveToFirst() && (!hasPendingColumn || it.getInt(0) == 0)
            } == true
        } catch (error: RuntimeException) {
            Log.w("RemoteShutter", "Could not verify the gallery entry", error)
            false
        }
    }

    private fun updateState() {
        val camera = cameraState?.value
        if (analysis != null && camera?.error?.code == CameraState.ERROR_STREAM_CONFIG) {
            Log.w("CameraRemotePreview", "Camera stream configuration failed, keeping the Remote Shutter",
                camera.error?.cause)
            analysisEnabled = false
            stop()
            start()
            return
        }
        val streaming = previewView?.previewStreamState?.value == PreviewView.StreamState.STREAMING
        publishState(when {
            camera?.error != null -> State.UNAVAILABLE
            camera?.type == CameraState.Type.OPEN && streaming -> State.READY
            else -> State.STARTING
        })
    }

    private fun reportFailure(error: Exception) {
        Log.w("PhoneViewfinder", "Could not open the rear camera", error)
        stop()
        publishState(State.UNAVAILABLE)
    }

    private fun publishState(value: State) {
        val changed = state != value
        state = value
        if (ready) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        if (changed) onStateChanged()
    }
}
