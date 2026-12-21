import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

enum WifiPreviewError {
    WIFI_PREVIEW_FAILED,
    WIFI_PREVIEW_EXPIRED
}

class WifiLivePreview {
    private var grant as WifiCameraGrant? = null;
    private var request as WifiPreview? = null;
    private var frame as LivePreviewFrame? = null;
    private var undrawnId as String? = null;
    private var sequence as Number = 0;
    private var requestedAt as Number? = null;
    private var error as WifiPreviewError? = null;
    private var frameStale as Boolean = false;
    var active as Boolean = false;

    function provision(payload as String) as Boolean {
        var prefix = "1:wifi-preview:";
        if (!WifiSnapshot.enabled() || payload.length() < prefix.length() ||
            !prefix.equals(payload.substring(0, prefix.length()))) {
            return false;
        }
        var next = WifiSnapshot.parseGrant(payload, prefix, 300);
        if (next != null) {
            var previous = grant;
            if (previous == null || !next.token.equals(previous.token)) {
                pause();
                error = null;
            }
            grant = next;
            System.println("wifi preview event=provisioned");
            WatchUi.requestUpdate();
        }
        return true;
    }

    function selected() as Boolean {
        return grant != null;
    }

    function hasFrame() as Boolean {
        return frame != null;
    }

    function status() as String {
        if (error == WIFI_PREVIEW_EXPIRED) {
            return frameStale ? "Stale · Wi-Fi session expired" : "Wi-Fi session expired";
        }
        if (error == WIFI_PREVIEW_FAILED) {
            return frameStale ? "Stale · Wi-Fi error · Tap to retry" : "Wi-Fi error";
        }
        if (active) {
            if (frameStale) {
                return "Stale · Connecting";
            }
            return frame == null ? "Connecting to Wi-Fi" : "Wi-Fi · Tap to pause";
        }
        return frameStale ? "Stale · Tap to resume Wi-Fi" : "";
    }

    function buttonLabel() as String {
        if (active) {
            return "Pause preview";
        }
        return error == WIFI_PREVIEW_FAILED ? "Retry Wi-Fi" : "Show Wi-Fi preview";
    }

    function toggle() as Void {
        if (active) {
            pause();
        } else if (expired()) {
            fail(WIFI_PREVIEW_EXPIRED);
        } else {
            error = null;
            active = true;
        }
        WatchUi.requestUpdate();
    }

    function check(capturePending as Boolean, interval as Number) as Void {
        var session = grant;
        if (session == null) {
            return;
        }
        if (expired()) {
            if (error != WIFI_PREVIEW_EXPIRED) {
                fail(WIFI_PREVIEW_EXPIRED);
            }
            return;
        }
        if (!active) {
            return;
        }
        var now = System.getTimer();
        var lastRequest = requestedAt;
        if (capturePending || request != null || undrawnId != null ||
            (lastRequest != null && now - lastRequest < interval)) {
            return;
        }
        requestedAt = now;
        sequence++;
        var id = WifiPreview.runId() + "-" + sequence;
        var run = new WifiPreview("live_preview", id, session.url, method(:onFrame));
        request = run;
        run.startLivePreview(session.token);
    }

    function onFrame(id as String, mode as String, result as String, verified as WifiVerifiedFrame?) as Void {
        if (request == null) {
            return;
        }
        request = null;
        if (expired()) {
            fail(WIFI_PREVIEW_EXPIRED);
        } else if (verified == null) {
            System.println("wifi preview id=" + id + " event=failed status=" + result);
            fail(WIFI_PREVIEW_FAILED);
        } else {
            frame = verified.image;
            frameStale = false;
            undrawnId = id;
            WatchUi.requestUpdate();
        }
    }

    function draw(dc as Graphics.Dc, x as Number, y as Number, size as Number) as Boolean {
        var image = frame;
        if (image == null) {
            return false;
        }
        paintLivePreview(dc, x, y, image, size);
        if (undrawnId != null) {
            System.println("wifi preview id=" + undrawnId + " event=rendered width=" + image.width +
                " height=" + image.height + WifiPreview.connectionState());
            undrawnId = null;
        }
        return true;
    }

    function cancelPending(reason as String) as Void {
        var run = request;
        request = null;
        requestedAt = null;
        if (run != null) {
            run.cancel(reason);
        }
    }

    function reset() as Void {
        pause();
        grant = null;
        frame = null;
        undrawnId = null;
        error = null;
        frameStale = false;
    }

    private function expired() as Boolean {
        var session = grant;
        return session == null || Time.now().value() >= session.expiresAt;
    }

    private function pause() as Void {
        active = false;
        frameStale = frame != null;
        cancelPending("paused");
    }

    private function fail(reason as WifiPreviewError) as Void {
        pause();
        error = reason;
        WatchUi.requestUpdate();
    }
}
