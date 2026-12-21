import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class WifiForeground {
    private const DURATION_MS = 120000;
    private const INTERVAL_MS = 1000;
    private const POLL_MS = 100;
    private const CHECKPOINT_MS = 10000;
    private var timer as Timer.Timer = new Timer.Timer();
    private var runId as String? = null;
    private var setup as String = "";
    private var url as String = "";
    private var started as Number = 0;
    private var nextRequest as Number = 0;
    private var nextCheckpoint as Number = 0;
    private var sent as Number = 0;
    private var drawn as Number = 0;
    private var lastDraw as Number = -1;
    private var firstDraw as Number = -1;
    private var lastId as String? = null;
    private var intervals as Array<Number> = [];
    private var probe as WifiPreview? = null;
    private var frame as LivePreviewFrame? = null;
    private var pendingDraw as String? = null;
    private var lastError as String? = null;
    var status as String = "";

    function active() as Boolean {
        return runId != null;
    }

    function hasFrame() as Boolean {
        return frame != null;
    }

    function start(endpoint as String, testSetup as String, syncId as String?) as Void {
        runId = WifiPreview.runId();
        setup = testSetup;
        url = endpoint;
        started = System.getTimer();
        nextRequest = 0;
        nextCheckpoint = 0;
        sent = 0;
        drawn = 0;
        lastDraw = -1;
        firstDraw = -1;
        lastId = null;
        intervals = [];
        frame = null;
        pendingDraw = null;
        lastError = null;
        status = "Wi-Fi foreground 0/0";
        log("event=started duration_ms=" + DURATION_MS + " sync_id=" + syncId + WifiPreview.connectionState());
        timer.start(method(:tick), POLL_MS, true);
        WatchUi.requestUpdate();
        tick();
    }

    function tick() as Void {
        var id = runId;
        if (id == null) {
            return;
        }
        var elapsed = System.getTimer() - started;
        if (elapsed >= DURATION_MS) {
            stop("complete");
        } else if (probe == null && pendingDraw == null && elapsed >= nextRequest) {
            sent++;
            nextRequest = elapsed + INTERVAL_MS;
            var request = new WifiPreview("foreground_series", id + "-" + sent, url, method(:onFrame));
            probe = request;
            request.start("frame");
        }
    }

    function onFrame(id as String, mode as String, result as String, verified as WifiVerifiedFrame?) as Void {
        probe = null;
        if (!active()) {
            return;
        }
        if (verified == null) {
            if (!result.equals(lastError)) {
                log("event=error request_id=" + id + " result=" + result + WifiPreview.connectionState());
            }
            lastError = result;
        } else {
            frame = verified.image;
            pendingDraw = id;
        }
        status = "Wi-Fi foreground " + drawn + "/" + sent;
        WatchUi.requestUpdate();
    }

    function draw(dc as Graphics.Dc, x as Number, y as Number, size as Number) as Boolean {
        var image = frame;
        if (image == null) {
            return false;
        }
        paintLivePreview(dc, x, y, image, size);
        var id = pendingDraw;
        if (id != null) {
            pendingDraw = null;
            var elapsed = System.getTimer() - started;
            if (elapsed > DURATION_MS) {
                return true;
            }
            if (lastDraw >= 0) {
                intervals.add(elapsed - lastDraw);
            } else {
                firstDraw = elapsed;
            }
            lastDraw = elapsed;
            lastId = id;
            drawn++;
            status = "Wi-Fi foreground " + drawn + "/" + sent;
            if (elapsed >= nextCheckpoint) {
                log("event=checkpoint request_id=" + id + " elapsed_ms=" + elapsed +
                    " drawn=" + drawn + WifiPreview.connectionState());
                nextCheckpoint = (elapsed / CHECKPOINT_MS + 1) * CHECKPOINT_MS;
            }
        }
        return true;
    }

    function stop(reason as String) as Void {
        var id = runId;
        if (id == null) {
            return;
        }
        var elapsed = System.getTimer() - started;
        timer.stop();
        runId = null;
        var request = probe;
        if (request != null) {
            request.cancel("Foreground run ended");
        }
        pendingDraw = null;
        // At most one sample per request, paced at one request per second.
        for (var index = 1; index < intervals.size(); index++) {
            var value = intervals[index];
            var position = index;
            while (position > 0 && intervals[position - 1] > value) {
                intervals[position] = intervals[position - 1];
                position--;
            }
            intervals[position] = value;
        }
        var count = intervals.size();
        var median = count == 0 ? -1 : (intervals[(count - 1) / 2] + intervals[count / 2]) / 2.0;
        var p95 = count == 0 ? -1 : intervals[(count * 95 + 99) / 100 - 1];
        var timingPass = "complete".equals(reason) && lastDraw >= DURATION_MS - 2000 &&
            count > 0 && median <= 2000 && p95 <= 3000;
        status = "Wi-Fi " + drawn + "/" + sent + (timingPass ? " timing pass" : " " + reason);
        var summary = "wifi foreground id=" + id + " setup=" + setup + " event=finished reason=" + reason +
            " elapsed_ms=" + elapsed + " sent=" + sent + " drawn=" + drawn +
            " first_draw_ms=" + firstDraw + " last_draw_ms=" + lastDraw + " last_id=" + lastId +
            " median_ms=" + median + " p95_ms=" + p95 + " timing_pass=" + timingPass +
            " last_error=" + lastError + WifiPreview.connectionState();
        System.println(summary);
        Application.Storage.setValue("wifiForegroundSummary", summary);
        WatchUi.requestUpdate();
    }

    function dismiss() as Void {
        status = "";
        frame = null;
        WatchUi.requestUpdate();
    }

    private function log(event as String) as Void {
        System.println("wifi foreground id=" + runId + " setup=" + setup + " " + event);
    }
}
