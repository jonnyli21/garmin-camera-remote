import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

class LivePreviewFrame {
    var width as Number;
    var height as Number;
    var pixels as ByteArray;

    function initialize(frameWidth as Number, frameHeight as Number, data as ByteArray) {
        width = frameWidth;
        height = frameHeight;
        pixels = data;
    }
}

class LivePreview {
    const DISPLAY_SIZE = 128;
    private const MAX_EDGE = 32;
    private const REQUEST = "1:preview:";
    private const FRAME = "1:preview-frame:";
    private const ERROR = "1:preview-error:";
    private const REQUEST_TIMEOUT_MS = 8000;
    private const STALE_AFTER_MS = 10000;

    private var pendingId as String? = null;
    private var requestedAt as Number = 0;
    private var lastFrameAt as Number = 0;
    private var frame as LivePreviewFrame? = null;
    private var receivedId as String? = null;
    var unavailable as Boolean = false;
    private var stale as Boolean = false;

    function reset() as Void {
        pendingId = null;
        frame = null;
        receivedId = null;
        unavailable = false;
        stale = false;
    }

    function status() as String {
        if (pendingId != null) {
            return stale ? "Stale · Refreshing" : "Loading preview";
        }
        if (stale) {
            return unavailable ? "Stale · Preview unavailable" : "Stale · Tap to refresh";
        }
        if (unavailable) {
            return "Preview unavailable";
        }
        return frame == null ? "" : "Tap to refresh";
    }

    function hasFrame() as Boolean {
        return frame != null;
    }

    function canRequest() as Boolean {
        return pendingId == null && receivedId == null;
    }

    function request(id as String) as Void {
        if (!canRequest()) {
            return;
        }
        pendingId = id;
        requestedAt = System.getTimer();
        unavailable = false;
        WatchUi.requestUpdate();
        Communications.transmit(REQUEST + id, null, new LivePreviewListener(self, id));
    }

    function check(now as Number) as Void {
        if (pendingId != null && now - requestedAt >= REQUEST_TIMEOUT_MS) {
            invalidate("timeout");
        }
        if (frame != null && !stale && now - lastFrameAt >= STALE_AFTER_MS) {
            stale = true;
            WatchUi.requestUpdate();
        }
    }

    function invalidate(reason as String) as Void {
        var id = pendingId;
        if (id != null) {
            System.println("live preview id=" + id + " status=" + reason +
                " elapsed_ms=" + (System.getTimer() - requestedAt));
            pendingId = null;
            unavailable = true;
        }
        if (id != null || (frame != null && !stale)) {
            WatchUi.requestUpdate();
        }
        stale = frame != null;
    }

    function sendFailed(id as String) as Void {
        if (id.equals(pendingId)) {
            invalidate("send_failed");
        }
    }

    function receive(payload as String) as Boolean {
        var id = pendingId;
        if (id == null) {
            return false;
        }
        if (payload.equals(ERROR + id)) {
            invalidate("phone_unavailable");
            return true;
        }
        var prefix = FRAME + id + ":";
        var offset = prefix.length();
        if (payload.length() <= offset || !prefix.equals(payload.substring(0, offset))) {
            return false;
        }
        if (System.getTimer() - requestedAt >= REQUEST_TIMEOUT_MS) {
            invalidate("timeout");
            return true;
        }
        if (payload.length() < offset + 5 || !":".equals(payload.substring(offset + 4, offset + 5))) {
            invalidate("invalid");
            return true;
        }
        var frameWidth = (payload.substring(offset, offset + 2) as String).toNumber();
        var frameHeight = (payload.substring(offset + 2, offset + 4) as String).toNumber();
        if (frameWidth == null || frameHeight == null || frameWidth < 1 || frameHeight < 1 ||
            frameWidth > MAX_EDGE || frameHeight > MAX_EDGE ||
            (frameWidth != MAX_EDGE && frameHeight != MAX_EDGE)) {
            invalidate("invalid");
            return true;
        }
        var bytes = decodePreviewPixels(payload, offset + 5, (frameWidth * frameHeight + 1) / 2);
        if (bytes == null) {
            invalidate("invalid");
            return true;
        }
        frame = new LivePreviewFrame(frameWidth, frameHeight, bytes);
        lastFrameAt = System.getTimer();
        receivedId = id;
        pendingId = null;
        stale = false;
        unavailable = false;
        WatchUi.requestUpdate();
        return true;
    }

    function draw(dc as Graphics.Dc, x as Number, y as Number) as Boolean {
        var image = frame;
        if (image == null) {
            return false;
        }
        var id = receivedId;
        var started = System.getTimer();
        var scale = DISPLAY_SIZE / MAX_EDGE;
        var left = x + (DISPLAY_SIZE - image.width * scale) / 2;
        var top = y + (DISPLAY_SIZE - image.height * scale) / 2;
        var index = 0;
        for (var row = 0; row < image.height; row++) {
            var py = top + row * scale;
            for (var column = 0; column < image.width; column++) {
                var packed = image.pixels[index / 2];
                var gray = index % 2 == 0 ? packed >> 4 : packed & 15;
                dc.setColor(gray * 0x111111, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(left + column * scale, py, scale, scale);
                index++;
            }
        }
        if (id != null) {
            receivedId = null;
            var finished = System.getTimer();
            System.println("live preview id=" + id + " status=rendered width=" + image.width +
                " height=" + image.height + " draw_ms=" + (finished - started) +
                " elapsed_ms=" + (finished - requestedAt) + " used_b=" + System.getSystemStats().usedMemory);
        }
        return true;
    }
}

class LivePreviewListener extends Communications.ConnectionListener {
    private var preview as LivePreview;
    private var id as String;

    function initialize(livePreview as LivePreview, requestId as String) {
        ConnectionListener.initialize();
        preview = livePreview;
        id = requestId;
    }

    function onError() as Void {
        preview.sendFailed(id);
    }
}
