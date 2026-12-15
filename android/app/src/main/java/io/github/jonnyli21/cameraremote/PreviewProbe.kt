package io.github.jonnyli21.cameraremote

import android.os.Handler
import android.os.SystemClock
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.Base64
import java.util.UUID

internal enum class PreviewTrial(val label: String, val size: Int = 32, val renderer: Char = 'd', val count: Int = 1) {
    BASE64("Base64 32 · Direct"),
    BITMAP("Base64 32 · Bitmap", renderer = 'b'),
    NATIVE("Native 32 · Direct"),
    LARGER("Base64 64 · Direct", size = 64),
    BURST("Base64 32 · Burst ×5", count = 5),
}

internal class PreviewProbe(private val handler: Handler, private val onFinished: () -> Unit) {
    private companion object {
        const val TAG = "CameraRemotePreview"
        const val REPLY = "1:frame-result:"
        const val TIMEOUT_MS = 15_000L
    }

    private data class Attempt(val sentAt: Long, val checksum: Int)

    private val pending = mutableMapOf<String, Attempt>()
    private val timeout = Runnable { cancel("timeout") }
    private var rendered = 0
    private var total = 0

    var running by mutableStateOf(false)
        private set
    var result by mutableStateOf("")
        private set

    fun start(trial: PreviewTrial, send: (Any, (String) -> Unit) -> Unit) {
        if (running) return
        val runId = UUID.randomUUID().toString().take(7)
        rendered = 0
        total = trial.count
        running = true
        result = "Waiting for Preview Frame results"
        handler.postDelayed(timeout, TIMEOUT_MS)

        repeat(total) { index ->
            val id = runId + index.toString(16)
            val packed = pattern(trial.size, index)
            val header = "1:frame:$id${trial.size}${trial.renderer}:"
            val payload: Any
            val shape: String
            if (trial == PreviewTrial.NATIVE) {
                payload = buildList {
                    add(header)
                    for (offset in packed.indices step 4) {
                        var word = 0
                        for (byte in offset until offset + 4) {
                            word = (word shl 8) or (packed[byte].toInt() and 255)
                        }
                        add(word)
                    }
                }
                shape = "header_chars=${header.length} int32_words=${packed.size / 4}"
            } else {
                val encoded = Base64.getEncoder().encodeToString(packed)
                payload = header + encoded
                shape = "text_chars=${header.length + encoded.length} base64_chars=${encoded.length}"
            }
            val sum = packed.sumOf { it.toInt() and 255 }
            Log.i(TAG, "send id=$id trial=${trial.name} packed_bytes=${packed.size} checksum=$sum $shape")
            pending[id] = Attempt(SystemClock.elapsedRealtime(), sum)
            send(payload) { status ->
                Log.i(TAG, "sdk id=$id status=$status")
                if (status != "SUCCESS") finish(id, status)
            }
        }
    }

    fun onMessage(message: String): Boolean {
        if (!message.startsWith(REPLY)) return false
        val fields = message.removePrefix(REPLY).split(':', limit = 3)
        if (fields.size >= 2) {
            val id = fields[0]
            val attempt = pending[id] ?: return true
            val metrics = fields.getOrElse(2) { "" }
            val expected = "checksum=${attempt.checksum} "
            val status = if (fields[1] == "rendered" && !metrics.startsWith(expected)) {
                "checksum_mismatch"
            } else {
                fields[1]
            }
            finish(id, status, metrics)
        }
        return true
    }

    fun cancel(reason: String) {
        pending.keys.toList().forEach { finish(it, reason) }
    }

    private fun finish(id: String, status: String, metrics: String = "") {
        val attempt = pending.remove(id) ?: return
        val elapsed = SystemClock.elapsedRealtime() - attempt.sentAt
        if (status == "rendered") rendered++
        Log.i(TAG, "result id=$id status=$status phone_elapsed_ms=$elapsed $metrics")
        if (pending.isEmpty()) {
            handler.removeCallbacks(timeout)
            running = false
            onFinished()
        }
        result = "$rendered/$total rendered · $status · $elapsed ms"
    }

    private fun pattern(size: Int, index: Int): ByteArray {
        fun shade(x: Int, y: Int): Int {
            val column = x * 16 / size
            return when {
                y < size / 8 && x < size / 8 -> 15 - index
                y < size / 8 && x >= size * 7 / 8 -> 0
                y >= size * 7 / 8 && x < size / 8 -> 4
                y >= size * 7 / 8 && x >= size * 7 / 8 -> 12
                y < size / 2 -> column
                (x / (size / 8) + y / (size / 8)) % 2 == 0 -> 3
                else -> 11
            }
        }
        return ByteArray(size * size / 2) { offset ->
            val x = (offset * 2) % size
            val y = (offset * 2) / size
            ((shade(x, y) shl 4) or shade(x + 1, y)).toByte()
        }
    }
}
