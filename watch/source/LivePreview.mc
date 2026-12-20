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
    private const STANDARD_EDGE = 64;
    private const SMALL_EDGE = 32;
    private const REQUEST = "1:preview:";
    private const SMALL_REQUEST = "1:preview-small:";
    private const FRAME = "1:preview-frame:";
    private const ERROR = "1:preview-error:";
    private const REQUEST_TIMEOUT_MS = 8000;
    private const REFRESH_MS = 2000;
    private const RETRY_MS = 3000;
    private const STALE_AFTER_MS = 6000;
    private const LINK_EXPIRIES_BEFORE_FALLBACK = 2;

    private var pendingId as String? = null;
    private var requestedAt as Number = 0;
    private var nextRequestAt as Number? = null;
    private var lastFrameAt as Number = 0;
    private var frame as LivePreviewFrame? = null;
    private var receivedId as String? = null;
    private var lastRenderedId as String? = null;
    private var requestEdge as Number = STANDARD_EDGE;
    private var linkExpiries as Number = 0;
    private var unavailable as Boolean = false;
    var active as Boolean = false;
    private var stale as Boolean = false;

    function reset() as Void {
        pendingId = null;
        nextRequestAt = null;
        frame = null;
        receivedId = null;
        lastRenderedId = null;
        requestEdge = STANDARD_EDGE;
        linkExpiries = 0;
        unavailable = false;
        active = false;
        stale = false;
    }

    function status() as String {
        if (stale) {
            return active ? "Stale · Tap to pause" : "Stale · Tap to resume";
        }
        if (frame != null) {
            return "Tap to pause";
        }
        if (unavailable) {
            return "Preview unavailable";
        }
        return "Loading preview";
    }

    function hasFrame() as Boolean {
        return frame != null;
    }

    function start() as Void {
        active = true;
        unavailable = false;
        WatchUi.requestUpdate();
    }

    function pause() as Void {
        active = false;
        cancelPending("paused");
        markStale();
        WatchUi.requestUpdate();
    }

    function refreshDue(now as Number) as Boolean {
        var scheduled = nextRequestAt;
        return active && pendingId == null && receivedId == null &&
            (scheduled == null || now - scheduled >= 0);
    }

    function request(id as String, supportsReceipt as Boolean) as Void {
        pendingId = id;
        requestedAt = System.getTimer();
        nextRequestAt = requestedAt + REFRESH_MS;
        var prefix = requestEdge == STANDARD_EDGE ? REQUEST : SMALL_REQUEST;
        var receipt = supportsReceipt ? lastRenderedId : null;
        var payload = receipt == null ? prefix + id : prefix + id + ":" + receipt;
        System.println("live preview id=" + id + " status=requested edge=" + requestEdge + " receipt=" + receipt);
        Communications.transmit(payload, null, new LivePreviewListener(self, id));
    }

    function check(now as Number) as Void {
        if (pendingId != null && now - requestedAt >= REQUEST_TIMEOUT_MS) {
            fail("timeout");
        }
        if (frame != null && !stale && now - lastFrameAt >= STALE_AFTER_MS) {
            markStale();
        }
    }

    function invalidate(reason as String) as Void {
        if (pendingId != null && requestEdge == STANDARD_EDGE) {
            if (reason.equals("link_expired")) {
                linkExpiries += 1;
            }
            if (linkExpiries >= LINK_EXPIRIES_BEFORE_FALLBACK ||
                System.getTimer() - requestedAt >= STALE_AFTER_MS) {
                useSmallFrames(reason);
            }
        }
        if (active && frame == null && !unavailable) {
            fail(reason);
        } else {
            cancelPending(reason);
            markStale();
        }
    }

    private function markStale() as Void {
        if (frame != null && !stale) {
            stale = true;
            WatchUi.requestUpdate();
        }
    }

    function cancelPending(reason as String) as Void {
        var id = pendingId;
        if (id != null) {
            System.println("live preview id=" + id + " status=" + reason +
                " elapsed_ms=" + (System.getTimer() - requestedAt));
            pendingId = null;
            nextRequestAt = System.getTimer() + RETRY_MS;
        }
    }

    private function fail(reason as String) as Void {
        if (reason.equals("timeout") || reason.equals("send_failed")) {
            useSmallFrames(reason);
        }
        cancelPending(reason);
        if (frame == null) {
            unavailable = true;
        }
        markStale();
        WatchUi.requestUpdate();
    }

    private function useSmallFrames(reason as String) as Void {
        if (requestEdge == STANDARD_EDGE) {
            requestEdge = SMALL_EDGE;
            System.println("live preview edge=" + requestEdge + " reason=" + reason);
        }
    }

    function sendFailed(id as String) as Void {
        if (id.equals(pendingId)) {
            fail("send_failed");
        }
    }

    function receive(payload as String) as Boolean {
        var id = pendingId;
        if (id == null) {
            return false;
        }
        if (payload.equals(ERROR + id)) {
            fail("phone_unavailable");
            return true;
        }
        var prefix = FRAME + id + ":";
        var offset = prefix.length();
        if (payload.length() <= offset || !prefix.equals(payload.substring(0, offset))) {
            return false;
        }
        var now = System.getTimer();
        var elapsed = now - requestedAt;
        if (elapsed >= REQUEST_TIMEOUT_MS) {
            fail("timeout");
            return true;
        }
        if (payload.length() < offset + 5 || !":".equals(payload.substring(offset + 4, offset + 5))) {
            fail("invalid");
            return true;
        }
        var frameWidth = (payload.substring(offset, offset + 2) as String).toNumber();
        var frameHeight = (payload.substring(offset + 2, offset + 4) as String).toNumber();
        if (frameWidth == null || frameHeight == null || frameWidth < 1 || frameHeight < 1 ||
            frameWidth > requestEdge || frameHeight > requestEdge ||
            (frameWidth != requestEdge && frameHeight != requestEdge)) {
            fail("invalid");
            return true;
        }
        var bytes = decodePreviewPixels(payload, offset + 5, (frameWidth * frameHeight + 3) / 4);
        if (bytes == null) {
            fail("invalid");
            return true;
        }
        frame = new LivePreviewFrame(frameWidth, frameHeight, bytes);
        lastFrameAt = now;
        receivedId = id;
        pendingId = null;
        stale = false;
        unavailable = false;
        if (elapsed >= STALE_AFTER_MS) {
            useSmallFrames("slow_frame");
        }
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
        var edge = image.width > image.height ? image.width : image.height;
        var scale = DISPLAY_SIZE / edge;
        var left = x + (DISPLAY_SIZE - image.width * scale) / 2;
        var top = y + (DISPLAY_SIZE - image.height * scale) / 2;
        var index = 0;
        for (var row = 0; row < image.height; row++) {
            var py = top + row * scale;
            var runStart = 0;
            var shade = -1;
            for (var column = 0; column < image.width; column++) {
                var packed = image.pixels[index / 4];
                var gray = (packed >> (6 - (index % 4) * 2)) & 3;
                if (gray != shade) {
                    if (column > 0) {
                        dc.fillRectangle(left + runStart * scale, py, (column - runStart) * scale, scale);
                    }
                    dc.setColor(gray * 0x555555, Graphics.COLOR_TRANSPARENT);
                    shade = gray;
                    runStart = column;
                }
                index++;
            }
            dc.fillRectangle(left + runStart * scale, py, (image.width - runStart) * scale, scale);
        }
        if (id != null) {
            lastRenderedId = id;
            receivedId = null;
            var finished = System.getTimer();
            System.println("live preview id=" + id + " status=rendered width=" + image.width +
                " height=" + image.height + " draw_ms=" + (finished - started) +
                " elapsed_ms=" + (finished - requestedAt) + " render_at_ms=" + finished +
                " used_b=" + System.getSystemStats().usedMemory);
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
