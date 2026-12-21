import Toybox.Application;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

class WifiVerifiedFrame {
    var image as LivePreviewFrame;
    var encoded as String;

    function initialize(width as Number, height as Number, pixels as ByteArray, base64 as String) {
        image = new LivePreviewFrame(width, height, pixels);
        encoded = base64;
    }

    static function restore(width as Number, height as Number, base64 as String?) as WifiVerifiedFrame? {
        if (base64 == null) {
            return null;
        }
        var pixels = decodePreviewPixels(base64, 0, (width * height + 3) / 4);
        return pixels == null ? null : new WifiVerifiedFrame(width, height, pixels, base64);
    }
}

class WifiPreview {
    static function endpoint() as String? {
        return Application.Storage.getValue("wifiProbeEndpoint") as String?;
    }

    static function provision(payload as String) as Boolean {
        var prefix = "1:wifi-probe:http://";
        if (payload.length() <= prefix.length() || !prefix.equals(payload.substring(0, prefix.length()))) {
            return false;
        }
        var port = ":18765";
        var end = payload.length() - port.length();
        if (end <= prefix.length() || end - prefix.length() > 15 ||
            !port.equals(payload.substring(end, null))) {
            return true;
        }
        var host = payload.substring(prefix.length(), end) as String;
        for (var index = 0; index < host.length(); index++) {
            if ("0123456789.".find(host.substring(index, index + 1) as String) == null) {
                return true;
            }
        }
        var url = "http://" + host + port;
        Application.Storage.setValue("wifiProbeEndpoint", url);
        System.println("wifi probe event=provisioned");
        WatchUi.requestUpdate();
        return true;
    }

    static function runId() as String {
        return Time.now().value().toString() + "-" + System.getTimer();
    }

    static function connectionState() as String {
        var settings = System.getDeviceSettings();
        var wifi = settings.connectionInfo[:wifi] as System.ConnectionInfo?;
        var bluetooth = settings.connectionInfo[:bluetooth] as System.ConnectionInfo?;
        return " at_ms=" + System.getTimer() +
            " wifi=" + (wifi == null ? "unknown" : wifi.state.toString()) +
            " bluetooth=" + (bluetooth == null ? "unknown" : bluetooth.state.toString()) +
            " phone_connected=" + settings.phoneConnected;
    }

    static function logPendingSync(event as String) as Void {
        var pending = Application.Storage.getValue("wifiProbeSyncRun") as String?;
        if (pending != null) {
            var mode = true.equals(Application.Storage.getValue("wifiProbeSyncBatch")) ? "sync_series" : "sync";
            System.println("wifi probe id=" + pending + " mode=" + mode + " event=" + event + connectionState());
        }
    }

    static function queueSync(batch as Boolean, foregroundWarmup as Boolean) as Void {
        var id = runId();
        var mode = batch ? "sync_series" : (foregroundWarmup ? "foreground_warmup" : "sync");
        logPendingSync("pending_sync_replaced");
        Application.Storage.deleteValue("wifiProbeSyncResult");
        Application.Storage.deleteValue("wifiForegroundWarmupResult");
        if (batch) {
            Application.Storage.deleteValue("wifiProbeBatchSummary");
        }
        Application.Storage.setValue("wifiProbeSyncBatch", batch);
        Application.Storage.setValue("wifiForegroundWarmup", foregroundWarmup);
        Application.Storage.setValue("wifiProbeSyncRequestedAt", System.getTimer());
        Application.Storage.setValue("wifiProbeSyncRun", id);
        System.println("wifi probe id=" + id + " mode=" + mode + " event=sync_requested" + connectionState());
        Communications.startSync();
    }

    private var mode as String;
    private var id as String;
    private var url as String;
    private var done as Method;
    private var verbose as Boolean;
    private var timeout as Timer.Timer = new Timer.Timer();
    private var active as Boolean = false;
    private var started as Number = 0;
    private var runStarted as Number = 0;
    private var route as String = "";
    private var token as String? = null;
    private const TIMEOUT_MS = 15000;

    function initialize(testMode as String, run as String, endpointUrl as String, onDone as Method) {
        mode = testMode;
        id = run;
        url = endpointUrl;
        done = onDone;
        verbose = !"sync_series".equals(mode) && !"foreground_series".equals(mode);
    }

    function startSnapshot(credential as String) as Void {
        token = credential;
        start("snapshot");
    }

    function startLivePreview(credential as String) as Void {
        token = credential;
        start("preview");
    }

    function start(firstRoute as String) as Void {
        active = true;
        runStarted = System.getTimer();
        request(firstRoute);
    }

    private function request(path as String) as Void {
        route = path;
        started = System.getTimer();
        if (verbose) {
            log("event=request route=" + route + connectionState());
        }
        try {
            timeout.start(method(:onTimeout), TIMEOUT_MS, false);
            var headers = {};
            if (token != null) {
                headers["Authorization"] = "Bearer " + token;
            }
            Communications.makeWebRequest(url + "/" + route, { "id" => id }, {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :headers => headers,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            }, method(:onResponse));
        } catch (error instanceof Lang.Exception) {
            log("event=exception route=" + route);
            finish("Request failed", null);
        }
    }

    function onResponse(code as Number, data as Communications.ContentType?) as Void {
        if (!active) {
            return;
        }
        if (System.getTimer() - started >= TIMEOUT_MS) {
            onTimeout();
            return;
        }
        timeout.stop();
        if (verbose) {
            log("event=response route=" + route + " code=" + code + " elapsed_ms=" +
                (System.getTimer() - started) + connectionState());
        }
        if (code != 200) {
            finish(route + " code " + code, null);
            return;
        }
        if (!(data instanceof Dictionary) || !id.equals(data["id"] as Object?)) {
            finish("Invalid response ID", null);
            return;
        }
        if ("health".equals(route)) {
            request("frame");
            return;
        }
        var width = data["width"];
        var height = data["height"];
        if (!(width instanceof Number) || !(height instanceof Number) || !validDimensions(width, height)) {
            finish("Invalid dimensions", null);
            return;
        }
        var encoded = data["pixels"];
        var frame = encoded instanceof String ? WifiVerifiedFrame.restore(width, height, encoded) : null;
        if (frame == null) {
            finish("Invalid frame", null);
            return;
        }
        var pixels = frame.image.pixels;
        var sum = 0;
        for (var index = 0; index < pixels.size(); index++) {
            sum += pixels[index];
        }
        if (verbose) {
            log("event=frame packed_bytes=" + pixels.size() + " checksum=" + sum);
        }
        if (!sum.equals(data["checksum"] as Object?)) {
            finish("Checksum mismatch", null);
            return;
        }
        finish("Frame verified", frame);
    }

    private function validDimensions(width as Number, height as Number) as Boolean {
        if ("frame".equals(route)) {
            return width == 48 && height == 64;
        }
        var edge = width > height ? width : height;
        return width > 0 && height > 0 && (edge == 64 || (edge == 32 && "preview".equals(route)));
    }

    function onTimeout() as Void {
        log("event=watch_timeout route=" + route + connectionState());
        cancel(route + " timed out");
    }

    function cancel(status as String) as Void {
        if (active) {
            active = false;
            Communications.cancelAllRequests();
            finish(status, null);
        }
    }

    private function finish(status as String, frame as WifiVerifiedFrame?) as Void {
        active = false;
        token = null;
        timeout.stop();
        if (verbose) {
            log("event=finished status=" + status + " elapsed_ms=" + (System.getTimer() - runStarted));
        }
        done.invoke(id, mode, status, frame);
    }

    private function log(event as String) as Void {
        System.println("wifi probe id=" + id + " mode=" + mode + " " + event);
    }
}

class WifiPreviewSync extends Communications.SyncDelegate {
    private const BATCH_DURATION_MS = 30000;
    private const BATCH_CHECKPOINT_MS = 5000;
    private var probe as WifiPreview? = null;
    private var foregroundWarmup as Boolean = false;
    private var batchTimer as Timer.Timer = new Timer.Timer();
    private var batchId as String? = null;
    private var batchUrl as String = "";
    private var batchStarted as Number = 0;
    private var batchStartupMs as Number = -1;
    private var nextCheckpointMs as Number = 0;
    private var batchSent as Number = 0;
    private var batchVerified as Number = 0;
    private var firstVerifiedMs as Number = -1;
    private var lastVerifiedMs as Number = -1;
    private var maxFrameGapMs as Number = 0;
    private var batchPixels as String? = null;

    function initialize() {
        SyncDelegate.initialize();
    }

    function isSyncNeeded() as Boolean {
        WifiPreview.logPendingSync("sync_needed");
        return WifiSnapshot.pending() || Application.Storage.getValue("wifiProbeSyncRun") instanceof String;
    }

    function onStartSync() as Void {
        if (WifiSnapshot.pending()) {
            startSnapshot();
            return;
        }
        var enteredAt = System.getTimer();
        var id = Application.Storage.getValue("wifiProbeSyncRun") as String?;
        var batch = true.equals(Application.Storage.getValue("wifiProbeSyncBatch"));
        var requestedAt = Application.Storage.getValue("wifiProbeSyncRequestedAt") as Number?;
        foregroundWarmup = true.equals(Application.Storage.getValue("wifiForegroundWarmup"));
        Application.Storage.deleteValue("wifiForegroundWarmup");
        Application.Storage.deleteValue("wifiProbeSyncRun");
        Application.Storage.deleteValue("wifiProbeSyncBatch");
        Application.Storage.deleteValue("wifiProbeSyncRequestedAt");
        var url = WifiPreview.endpoint();
        if (id == null || url == null) {
            Communications.notifySyncComplete("Wi-Fi probe not configured");
            return;
        }
        var mode = batch ? "sync_series" : (foregroundWarmup ? "foreground_warmup" : "sync");
        System.println("wifi probe id=" + id + " mode=" + mode + " event=sync_started" + WifiPreview.connectionState());
        Communications.notifySyncProgress(0);
        if (batch) {
            batchId = id;
            batchUrl = url;
            batchStarted = System.getTimer();
            batchStartupMs = requestedAt == null ? -1 : enteredAt - requestedAt;
            nextCheckpointMs = 0;
            batchSent = 0;
            batchVerified = 0;
            firstVerifiedMs = -1;
            lastVerifiedMs = -1;
            maxFrameGapMs = 0;
            batchPixels = null;
            batchTimer.start(method(:onBatchDeadline), BATCH_DURATION_MS, false);
            requestBatchFrame(id);
            return;
        }
        var run = new WifiPreview(mode, id, url, method(:onDone));
        probe = run;
        run.start("health");
    }

    private function startSnapshot() as Void {
        var expired = WifiSnapshot.pendingExpired();
        var pending = WifiSnapshot.takeRequest();
        if (pending == null) {
            Communications.notifySyncComplete("Snapshot cancelled");
            return;
        }
        var id = pending[0] as String;
        if (expired) {
            onSnapshot(id, "snapshot", "Sync timed out", null);
            return;
        }
        System.println("wifi snapshot id=" + id + " event=sync_started" + WifiPreview.connectionState());
        var grant = WifiSnapshot.takeGrant();
        if (grant == null) {
            onSnapshot(id, "snapshot", "Session expired", null);
            return;
        }
        Communications.notifySyncProgress(0);
        var run = new WifiPreview("snapshot", id, grant[0] as String, method(:onSnapshot));
        probe = run;
        run.startSnapshot(grant[1] as String);
    }

    function onSnapshot(id as String, mode as String, status as String, frame as WifiVerifiedFrame?) as Void {
        probe = null;
        WifiSnapshot.saveResult(id, status, frame);
        if (frame != null) {
            Communications.notifySyncProgress(100);
        }
        Communications.notifySyncComplete(frame == null ? status : null);
    }

    function onStopSync() as Void {
        if (batchId != null) {
            finishBatch("cancelled", null);
            return;
        }
        var run = probe;
        if (run != null) {
            run.cancel("Sync cancelled");
        }
    }

    function onDone(id as String, mode as String, status as String, frame as WifiVerifiedFrame?) as Void {
        probe = null;
        var pixels = frame == null ? null : frame.encoded;
        if (foregroundWarmup) {
            foregroundWarmup = false;
            Application.Storage.setValue("wifiForegroundWarmupResult", [id, status, Time.now().value(), pixels != null]);
        }
        Application.Storage.setValue("wifiProbeSyncResult", [id, status, pixels]);
        if (pixels != null) {
            Communications.notifySyncProgress(100);
        }
        Communications.notifySyncComplete(pixels == null ? status : null);
    }

    private function requestBatchFrame(id as String) as Void {
        batchSent++;
        var run = new WifiPreview("sync_series", id + "-" + batchSent, batchUrl, method(:onBatchFrame));
        probe = run;
        run.start("frame");
    }

    function onBatchFrame(id as String, mode as String, status as String, frame as WifiVerifiedFrame?) as Void {
        var runId = batchId;
        if (runId == null) {
            return;
        }
        probe = null;
        if (frame == null) {
            finishBatch("failed", status);
            return;
        }
        batchPixels = frame.encoded;
        batchVerified++;
        var elapsed = System.getTimer() - batchStarted;
        if (batchVerified == 1) {
            firstVerifiedMs = elapsed;
        } else if (elapsed - lastVerifiedMs > maxFrameGapMs) {
            maxFrameGapMs = elapsed - lastVerifiedMs;
        }
        lastVerifiedMs = elapsed;
        if (elapsed >= nextCheckpointMs) {
            System.println("wifi probe id=" + id + " mode=sync_series event=batch_checkpoint" +
                " elapsed_ms=" + elapsed + " verified=" + batchVerified + WifiPreview.connectionState());
            nextCheckpointMs = (elapsed / BATCH_CHECKPOINT_MS + 1) * BATCH_CHECKPOINT_MS;
        }
        if (lastVerifiedMs >= BATCH_DURATION_MS) {
            onBatchDeadline();
            return;
        }
        Communications.notifySyncProgress(lastVerifiedMs * 100 / BATCH_DURATION_MS);
        requestBatchFrame(runId);
    }

    function onBatchDeadline() as Void {
        finishBatch("deadline", batchVerified == 0 ? "No frames verified" : null);
    }

    private function finishBatch(reason as String, error as String?) as Void {
        var id = batchId;
        if (id == null) {
            return;
        }
        batchId = null;
        batchTimer.stop();
        var run = probe;
        probe = null;
        if (run != null) {
            run.cancel("Sync batch ended");
        }
        var result = batchVerified + "/" + batchSent + " verified";
        var status = result + " - " + reason;
        var detail = error == null ? "" : " error=" + error;
        var summary = "wifi probe id=" + id + " mode=sync_series event=batch_finished reason=" + reason +
            " startup_ms=" + batchStartupMs + " elapsed_ms=" + (System.getTimer() - batchStarted) + " sent=" + batchSent +
            " verified=" + batchVerified + " first_verified_ms=" + firstVerifiedMs +
            " last_verified_ms=" + lastVerifiedMs + " max_frame_gap_ms=" + maxFrameGapMs +
            " pending=" + (run != null) + WifiPreview.connectionState() + detail;
        Application.Storage.setValue("wifiProbeBatchSummary", summary);
        System.println(summary);
        Application.Storage.setValue("wifiProbeSyncResult", [id, status, batchPixels, "sync_series"]);
        if ("deadline".equals(reason) && error == null) {
            Communications.notifySyncProgress(100);
        }
        Communications.notifySyncComplete(error);
    }
}

class WifiPreviewView extends WatchUi.View {
    private const BUTTON_HEIGHT = 42;
    private const BUTTON_WIDTH = 210;

    private var probe as WifiPreview? = null;
    private var status as String = "Choose a Wi-Fi test";
    private var idToLog as String? = null;
    private var mode as String = "";
    private var image as LivePreviewFrame? = null;
    private var centerX as Number = 0;
    private var height as Number = 0;
    private var startForeground as Method;

    function initialize(onForeground as Method) {
        View.initialize();
        startForeground = onForeground;
    }

    function onLayout(dc as Graphics.Dc) as Void {
        centerX = dc.getWidth() / 2;
        height = dc.getHeight();
    }

    function onShow() as Void {
        WifiPreview.logPendingSync("view_opened_with_pending_sync");
        var foregroundSummary = Application.Storage.getValue("wifiForegroundSummary") as String?;
        if (foregroundSummary != null) {
            System.println(foregroundSummary + " replay=true");
        }
        var summary = Application.Storage.getValue("wifiProbeBatchSummary") as String?;
        if (summary != null) {
            System.println(summary + " replay=true");
        }
        var result = Application.Storage.getValue("wifiProbeSyncResult");
        if (result instanceof Array && (result.size() == 3 || result.size() == 4)) {
            Application.Storage.deleteValue("wifiProbeSyncResult");
            var testMode = result.size() == 4 ? result[3] as String : "sync";
            System.println("wifi probe id=" + result[0] + " mode=" + testMode + " event=sync_result_opened" +
                WifiPreview.connectionState());
            var encoded = result[2] as String?;
            onDone(result[0] as String, testMode, result[1] as String, WifiVerifiedFrame.restore(48, 64, encoded));
        }
    }

    function onHide() as Void {
        var run = probe;
        if (run != null) {
            run.cancel("View closed");
        }
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var idle = probe == null;
        drawWifiProbeButton(dc, centerX, height * 18 / 100, BUTTON_WIDTH, BUTTON_HEIGHT, "Foreground test", idle);
        drawWifiProbeButton(dc, centerX - 55, height * 30 / 100, 100, BUTTON_HEIGHT, "Sync test", idle);
        drawWifiProbeButton(dc, centerX + 55, height * 30 / 100, 100, BUTTON_HEIGHT, "Sync 30 s", idle);
        drawWifiProbeButton(dc, centerX - 70, height * 42 / 100, 128, BUTTON_HEIGHT, "Cold 2 min", idle);
        drawWifiProbeButton(dc, centerX + 70, height * 42 / 100, 128, BUTTON_HEIGHT, "Sync + 2 min", idle);
        var frame = image;
        if (frame != null) {
            var started = System.getTimer();
            paintLivePreview(dc, centerX - 64, height * 48 / 100, frame, 128);
            if (idToLog != null) {
                var now = System.getTimer();
                System.println("wifi probe id=" + idToLog + " mode=" + mode + " event=rendered draw_ms=" +
                    (now - started) + " at_ms=" + now);
                idToLog = null;
            }
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.drawText(centerX, height * 83 / 100, Graphics.FONT_XTINY,
            status,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function tap(x as Number, y as Number) as Void {
        var url = WifiPreview.endpoint();
        if (url == null) {
            return;
        }
        if (probe != null) {
            return;
        }
        if ((y - height * 42 / 100).abs() <= BUTTON_HEIGHT / 2) {
            var sync = x > centerX;
            if ((x - (centerX + (sync ? 70 : -70))).abs() <= 64) {
                WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
                startForeground.invoke(sync);
            }
            return;
        }
        if ((x - centerX).abs() > BUTTON_WIDTH / 2) {
            return;
        }
        var id = WifiPreview.runId();
        if ((y - height * 18 / 100).abs() <= BUTTON_HEIGHT / 2) {
            image = null;
            status = "Fetching health and frame";
            var run = new WifiPreview("foreground", id, url, method(:onDone));
            probe = run;
            WatchUi.requestUpdate();
            run.start("health");
        } else if ((y - height * 30 / 100).abs() <= BUTTON_HEIGHT / 2 &&
                   (x - centerX).abs() >= 5 && (x - centerX).abs() <= 105) {
            WifiPreview.queueSync(x > centerX, false);
        }
    }

    function onDone(id as String, testMode as String, result as String, frame as WifiVerifiedFrame?) as Void {
        probe = null;
        status = result;
        mode = testMode;
        image = frame == null ? null : frame.image;
        idToLog = image == null ? null : id;
        WatchUi.requestUpdate();
    }
}

function drawWifiProbeButton(dc as Graphics.Dc, x as Number, y as Number, width as Number,
                             height as Number, label as String, enabled as Boolean) as Void {
    dc.setColor(enabled ? Graphics.COLOR_WHITE : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
    dc.fillRoundedRectangle(x - width / 2, y - height / 2, width, height, height / 2);
    dc.setColor(enabled ? Graphics.COLOR_BLACK : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
    dc.drawText(x, y, Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
}

class WifiPreviewInput extends WatchUi.InputDelegate {
    private var view as WifiPreviewView;

    function initialize(probeView as WifiPreviewView) {
        InputDelegate.initialize();
        view = probeView;
    }

    function onTap(event as WatchUi.ClickEvent) as Boolean {
        var coordinates = event.getCoordinates();
        view.tap(coordinates[0], coordinates[1]);
        return true;
    }
}
