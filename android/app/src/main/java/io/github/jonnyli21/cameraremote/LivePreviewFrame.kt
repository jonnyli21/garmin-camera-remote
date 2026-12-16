package io.github.jonnyli21.cameraremote

import android.util.Base64
import androidx.camera.core.ImageProxy
import kotlin.math.roundToInt

internal class LivePreviewFrame private constructor(
    val width: Int,
    val height: Int,
    private val pixels: ByteArray,
) {
    fun encode(): String = Base64.encodeToString(pixels, Base64.NO_WRAP)

    companion object {
        private const val MAX_EDGE = 32

        fun from(image: ImageProxy): LivePreviewFrame {
            val crop = image.cropRect
            val rotation = image.imageInfo.rotationDegrees
            val sideways = rotation == 90 || rotation == 270
            val sourceWidth = if (sideways) crop.height() else crop.width()
            val sourceHeight = if (sideways) crop.width() else crop.height()
            require(minOf(sourceWidth, sourceHeight) > 0 && maxOf(sourceWidth, sourceHeight) >= MAX_EDGE)
            val scale = MAX_EDGE.toDouble() / maxOf(sourceWidth, sourceHeight)
            val width = (sourceWidth * scale).roundToInt().coerceAtLeast(1)
            val height = (sourceHeight * scale).roundToInt().coerceAtLeast(1)
            val plane = image.planes[0]
            val luma = plane.buffer
            val pixelStride = plane.pixelStride
            val rowStride = plane.rowStride
            val cropStart = luma.position() + crop.top * rowStride + crop.left * pixelStride
            // Locate the upright top-left pixel and the strides for walking right and down.
            val (origin, xStep, yStep) = when (rotation) {
                90 -> Triple(cropStart + (crop.height() - 1) * rowStride, -rowStride, pixelStride)
                180 -> Triple(
                    cropStart + (crop.height() - 1) * rowStride + (crop.width() - 1) * pixelStride,
                    -pixelStride, -rowStride,
                )
                270 -> Triple(cropStart + (crop.width() - 1) * pixelStride, rowStride, -pixelStride)
                else -> Triple(cropStart, pixelStride, rowStride)
            }
            val packed = ByteArray((width * height + 1) / 2)

            for (row in 0 until height) {
                val top = row * sourceHeight / height
                val bottom = (row + 1) * sourceHeight / height
                for (column in 0 until width) {
                    val left = column * sourceWidth / width
                    val right = (column + 1) * sourceWidth / width
                    var sum = 0
                    for (y in top until bottom) {
                        var offset = origin + y * yStep + left * xStep
                        for (x in left until right) {
                            sum += luma.get(offset).toInt() and 0xff
                            offset += xStep
                        }
                    }
                    val shade = (sum / ((right - left) * (bottom - top))) ushr 4
                    val index = row * width + column
                    val shift = if (index % 2 == 0) 4 else 0
                    packed[index / 2] = (packed[index / 2].toInt() or (shade shl shift)).toByte()
                }
            }
            return LivePreviewFrame(width, height, packed)
        }
    }
}
