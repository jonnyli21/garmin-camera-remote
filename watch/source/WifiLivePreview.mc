import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

class WifiLivePreview {
    private var grant as Array? = null;
    private var request as WifiPreview? = null;
    private var frame as LivePreviewFrame? = null;
    private var undrawnId as String? = null;
    private var sequence as Number = 0;
    private var requestedAt as Number? = null;
    private var error as String = "";
    private const EXPIRED = "Wi-Fi session expired";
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
            if (previous == null || !(next[1] as String).equals(previous[1] as String)) {
                pause();
                error = "";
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
        if (error.length() > 0) {
            return error;
        }
        if (active) {
            return frame == null ? "Connecting to Wi-Fi" : "Wi-Fi · Tap to pause";
        }
        return frame == null ? "" : "Tap to resume Wi-Fi";
    }

    function buttonLabel() as String {
        if (active) {
            return "Pause preview";
        }
        return error.length() > 0 && !EXPIRED.equals(error) ? "Retry Wi-Fi" : "Show Wi-Fi preview";
    }

    function stale() as Boolean {
        return frame != null && !active;
    }

    function toggle() as Void {
        if (active) {
            pause();
        } else if (expired()) {
            fail(EXPIRED);
        } else {
            error = "";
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
            if (!EXPIRED.equals(error)) {
                fail(EXPIRED);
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
        var run = new WifiPreview("live_preview", id, session[0] as String, method(:onFrame));
        request = run;
        run.startLivePreview(session[1] as String);
    }

    function onFrame(id as String, mode as String, result as String, verified as WifiVerifiedFrame?) as Void {
        if (request == null) {
            return;
        }
        request = null;
        if (expired()) {
            fail(EXPIRED);
        } else if (verified == null) {
            System.println("wifi preview id=" + id + " event=failed status=" + result);
            fail(frame == null ? "Wi-Fi error" : "Wi-Fi error · Tap to retry");
        } else {
            frame = verified.image;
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
        error = "";
    }

    private function expired() as Boolean {
        var session = grant;
        return session == null || Time.now().value() >= (session[2] as Number);
    }

    private function pause() as Void {
        active = false;
        cancelPending("paused");
    }

    private function fail(message as String) as Void {
        pause();
        error = message;
        WatchUi.requestUpdate();
    }
}
