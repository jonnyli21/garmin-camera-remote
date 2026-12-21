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
    private const DEFAULT_EDGE = 64;
    private const SMALL_EDGE = 32;
    private const REQUEST = "1:preview:";
    private const PACED_REQUEST = "1:preview-paced:";
    private const PACED_SMALL_REQUEST = "1:preview-paced-small:";
    private const RECEIPT = "1:preview-received:";
    private const FRAME = "1:preview-frame:";
    private const ERROR = "1:preview-error:";
    private const BUSY = "1:preview-busy:";
    private const REQUEST_TIMEOUT_MS = 8000;
    private const DEFAULT_REFRESH_MS = 2000;
    private const SLOW_REFRESH_MS = 8000;
    private const RETRY_MS = 3000;
    private const STALE_AFTER_MS = 6000;

    private var pendingId as String? = null;
    private var frameEdge as Number = DEFAULT_EDGE;
    private var refreshMs as Number = DEFAULT_REFRESH_MS;
    private var requestedAt as Number = 0;
    private var nextRequestAt as Number? = null;
    private var retryAt as Number? = null;
    private var lastFrameAt as Number = 0;
    private var frame as LivePreviewFrame? = null;
    private var receivedId as String? = null;
    private var lastRenderedId as String? = null;
    private var sendReceipt as Boolean = false;
    private var unavailable as Boolean = false;
    var active as Boolean = false;
    private var stale as Boolean = false;

    function reset() as Void {
        pendingId = null;
        frameEdge = DEFAULT_EDGE;
        refreshMs = DEFAULT_REFRESH_MS;
        nextRequestAt = null;
        retryAt = null;
        frame = null;
        receivedId = null;
        lastRenderedId = null;
        sendReceipt = false;
        unavailable = false;
        active = false;
        stale = false;
    }

    function configure(settings as String?) as Void {
        // Settings follow the heartbeat UUID. Older phones have no suffix.
        var separator = settings == null ? null : settings.find(".");
        var small = settings != null && separator != null && "32".equals(settings.substring(0, separator));
        var slow = settings != null && separator != null && "8".equals(settings.substring(separator + 1, null));
        var edge = small ? SMALL_EDGE : DEFAULT_EDGE;
        var interval = slow ? SLOW_REFRESH_MS : DEFAULT_REFRESH_MS;
        if (edge != frameEdge) {
            cancelPending("size_changed");
            markStale();
            frameEdge = edge;
        }
        if (interval != refreshMs && nextRequestAt != null) {
            nextRequestAt = requestedAt + interval;
        }
        refreshMs = interval;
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

    function refreshInterval() as Number {
        return refreshMs;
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
        var retry = retryAt;
        return active && pendingId == null && receivedId == null &&
            (scheduled == null || now - scheduled >= 0) && (retry == null || now - retry >= 0);
    }

    function request(id as String, supportsReceipt as Boolean, paced as Boolean) as Void {
        pendingId = id;
        requestedAt = System.getTimer();
        nextRequestAt = requestedAt + refreshMs;
        retryAt = null;
        sendReceipt = paced;
        var prefix = REQUEST;
        if (paced) {
            prefix = frameEdge == SMALL_EDGE ? PACED_SMALL_REQUEST : PACED_REQUEST;
        }
        var receipt = supportsReceipt ? lastRenderedId : null;
        var payload = receipt == null ? prefix + id : prefix + id + ":" + receipt;
        System.println("live preview id=" + id + " status=requested edge=" + frameEdge +
            " refresh_ms=" + refreshMs + " request_at_ms=" + requestedAt +
            " paced=" + paced + " receipt=" + receipt);
        Communications.transmit(payload, null, new LivePreviewListener(self, id));
    }

    function check(now as Number) as Void {
        if (pendingId != null && now - requestedAt >= REQUEST_TIMEOUT_MS) {
            fail("timeout");
        }
        var staleAfter = refreshMs == SLOW_REFRESH_MS ? refreshMs + STALE_AFTER_MS : STALE_AFTER_MS;
        if (frame != null && !stale && now - lastFrameAt >= staleAfter) {
            markStale();
        }
    }

    function invalidate(reason as String) as Void {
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
            retryAt = System.getTimer() + RETRY_MS;
        }
    }

    private function fail(reason as String) as Void {
        cancelPending(reason);
        if (frame == null) {
            unavailable = true;
        }
        markStale();
        WatchUi.requestUpdate();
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
        if (payload.equals(BUSY + id)) {
            System.println("live preview id=" + id + " status=heartbeat_pending");
            pendingId = null;
            return true;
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
            frameWidth > frameEdge || frameHeight > frameEdge ||
            (frameWidth != frameEdge && frameHeight != frameEdge)) {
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
        paintLivePreview(dc, x, y, image, DISPLAY_SIZE);
        if (id != null) {
            lastRenderedId = id;
            receivedId = null;
            if (sendReceipt) {
                Communications.transmit(RECEIPT + id, null, new Communications.ConnectionListener());
            }
            var finished = System.getTimer();
            System.println("live preview id=" + id + " status=rendered width=" + image.width +
                " height=" + image.height + " draw_ms=" + (finished - started) +
                " elapsed_ms=" + (finished - requestedAt) + " render_at_ms=" + finished +
                " used_b=" + System.getSystemStats().usedMemory);
        }
        return true;
    }
}

function paintLivePreview(dc as Graphics.Dc, x as Number, y as Number, image as LivePreviewFrame,
                          size as Number) as Void {
    var edge = image.width > image.height ? image.width : image.height;
    var scale = size / edge;
    var left = x + (size - image.width * scale) / 2;
    var top = y + (size - image.height * scale) / 2;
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
