package io.github.jonnyli21.cameraremote

import android.util.Log
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.LiveData
import androidx.lifecycle.Observer
import java.util.concurrent.ExecutionException

internal class PhoneViewfinder(private val activity: ComponentActivity) {
    enum class State { INACTIVE, STARTING, READY, UNAVAILABLE }

    var state by mutableStateOf(State.INACTIVE)
        private set
    val ready: Boolean get() = state == State.READY

    var previewView by mutableStateOf<PreviewView?>(null)
        private set

    private var provider: ProcessCameraProvider? = null
    private var previewUseCase: Preview? = null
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
                val camera = cameraProvider.bindToLifecycle(
                    activity, CameraSelector.DEFAULT_BACK_CAMERA, useCase,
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
        previewUseCase?.let { provider?.unbind(it) }
        previewUseCase = null
        provider = null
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
        state = value
        if (ready) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }
}
