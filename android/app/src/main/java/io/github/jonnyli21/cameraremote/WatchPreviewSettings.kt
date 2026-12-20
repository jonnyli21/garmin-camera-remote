package io.github.jonnyli21.cameraremote

import androidx.annotation.StringRes

internal enum class PreviewSize(val edge: Int, @get:StringRes val label: Int) {
    DETAIL(64, R.string.watch_preview_size_detail),
    SMALL(32, R.string.watch_preview_size_small),
}

internal enum class PreviewRefresh(val seconds: Int) {
    STANDARD(2),
    SLOW(8),
}

internal data class WatchPreviewSettings(
    val size: PreviewSize = PreviewSize.DETAIL,
    val refresh: PreviewRefresh = PreviewRefresh.STANDARD,
)
