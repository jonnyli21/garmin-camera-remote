package io.github.jonnyli21.cameraremote

import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Log
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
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
    private var cameraState: LiveData<CameraState>? = null
    private val cameraObserver = Observer<CameraState> { updateState() }
    private val streamObserver = Observer<PreviewView.StreamState> { updateState() }

    fun start() {
        if (previewView != null) return
        val view = PreviewView(activity).apply {
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            scaleType = PreviewView.ScaleType.FIT_CENTER
        }
        previewView = view
        publishState(State.STARTING)
        val future = ProcessCameraProvider.getInstance(activity)
        future.addListener({
            // Permission dialogs, Home and lock can interrupt camera initialization.
            if (previewView !== view) return@addListener
            try {
                val cameraProvider = future.get()
                provider = cameraProvider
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
                val camera = cameraProvider.bindToLifecycle(
                    activity, CameraSelector.DEFAULT_BACK_CAMERA, useCase, still,
                )
                cameraState = camera.cameraInfo.cameraState
                cameraState?.observe(activity, cameraObserver)
                view.previewStreamState.observe(activity, streamObserver)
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
        provider?.unbind(*listOfNotNull(previewUseCase, imageCapture).toTypedArray())
        previewUseCase = null
        imageCapture = null
        provider = null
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
