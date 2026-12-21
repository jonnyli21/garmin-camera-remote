import Toybox.Application;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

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
        System.println("wifi probe event=provisioned url=" + url);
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
            System.println("wifi probe id=" + pending + " mode=sync event=" + event + connectionState());
        }
    }

    private var mode as String;
    private var id as String;
    private var url as String;
    private var done as Method;
    private var timeout as Timer.Timer = new Timer.Timer();
    private var active as Boolean = false;
    private var started as Number = 0;
    private var runStarted as Number = 0;
    private var route as String = "";

    function initialize(testMode as String, run as String, endpointUrl as String, onDone as Method) {
        mode = testMode;
        id = run;
        url = endpointUrl;
        done = onDone;
    }

    function start(firstRoute as String) as Void {
        active = true;
        runStarted = System.getTimer();
        request(firstRoute);
    }

    private function request(path as String) as Void {
        route = path;
        started = System.getTimer();
        log("event=request route=" + route + " url=" + url + connectionState());
        try {
            timeout.start(method(:onTimeout), 15000, false);
            Communications.makeWebRequest(url + "/" + route, { "id" => id }, {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            }, method(:onResponse));
        } catch (error instanceof Lang.Exception) {
            log("event=exception route=" + route + " message=" + error.getErrorMessage());
            finish("Request failed", null);
        }
    }

    function onResponse(code as Number, data as Communications.ContentType?) as Void {
        if (!active) {
            return;
        }
        timeout.stop();
        log("event=response route=" + route + " code=" + code + " elapsed_ms=" +
            (System.getTimer() - started) + connectionState());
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
        var encoded = data["pixels"];
        var pixels = encoded instanceof String ? decodePreviewPixels(encoded, 0, 768) : null;
        if (pixels == null || !48.equals(data["width"] as Object?) || !64.equals(data["height"] as Object?)) {
            finish("Invalid frame", null);
            return;
        }
        var sum = 0;
        for (var index = 0; index < pixels.size(); index++) {
            sum += pixels[index];
        }
        log("event=frame packed_bytes=" + pixels.size() + " checksum=" + sum);
        if (!sum.equals(data["checksum"] as Object?)) {
            finish("Checksum mismatch", null);
            return;
        }
        finish("Frame verified", encoded as String);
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

    private function finish(status as String, encoded as String?) as Void {
        active = false;
        timeout.stop();
        log("event=finished status=" + status + " elapsed_ms=" + (System.getTimer() - runStarted));
        done.invoke(id, mode, status, encoded);
    }

    private function log(event as String) as Void {
        System.println("wifi probe id=" + id + " mode=" + mode + " " + event);
    }
}

class WifiPreviewSync extends Communications.SyncDelegate {
    private var probe as WifiPreview? = null;

    function initialize() {
        SyncDelegate.initialize();
    }

    function isSyncNeeded() as Boolean {
        WifiPreview.logPendingSync("sync_needed");
        return Application.Storage.getValue("wifiProbeSyncRun") instanceof String;
    }

    function onStartSync() as Void {
        var id = Application.Storage.getValue("wifiProbeSyncRun") as String?;
        Application.Storage.deleteValue("wifiProbeSyncRun");
        var url = WifiPreview.endpoint();
        if (id == null || url == null) {
            Communications.notifySyncComplete("Wi-Fi probe not configured");
            return;
        }
        System.println("wifi probe id=" + id + " mode=sync event=sync_started" + WifiPreview.connectionState());
        Communications.notifySyncProgress(0);
        var run = new WifiPreview("sync", id, url, method(:onDone));
        probe = run;
        run.start("health");
    }

    function onStopSync() as Void {
        var run = probe;
        if (run != null) {
            run.cancel("Sync cancelled");
        }
    }

    function onDone(id as String, mode as String, status as String, pixels as String?) as Void {
        probe = null;
        Application.Storage.setValue("wifiProbeSyncResult", [id, status, pixels]);
        if (pixels != null) {
            Communications.notifySyncProgress(100);
        }
        Communications.notifySyncComplete(pixels == null ? status : null);
    }
}

class WifiPreviewView extends WatchUi.View {
    private const SERIES_DURATION_MS = 30000;
    private const SERIES_POLL_MS = 100;
    private const PACED_INTERVAL_MS = 2000;
    private const FAST_RETRY_MS = 1000;
    private const BUTTON_HEIGHT = 42;
    private const BUTTON_WIDTH = 210;

    private var probe as WifiPreview? = null;
    private var status as String = "Choose a Wi-Fi test";
    private var idToLog as String? = null;
    private var mode as String = "";
    private var image as LivePreviewFrame? = null;
    private var centerX as Number = 0;
    private var height as Number = 0;
    private var fast as Boolean = true;
    private var seriesTimer as Timer.Timer = new Timer.Timer();
    private var seriesId as String? = null;
    private var seriesUrl as String = "";
    private var seriesStarted as Number = 0;
    private var seriesNext as Number = 0;
    private var seriesSent as Number = 0;
    private var seriesVerified as Number = 0;
    private var seriesDrawn as Number = 0;
    private var seriesFailed as Number = 0;

    function initialize() {
        View.initialize();
    }

    function onLayout(dc as Graphics.Dc) as Void {
        centerX = dc.getWidth() / 2;
        height = dc.getHeight();
    }

    function onShow() as Void {
        WifiPreview.logPendingSync("view_opened_with_pending_sync");
        var result = Application.Storage.getValue("wifiProbeSyncResult");
        if (result instanceof Array && result.size() == 3) {
            Application.Storage.deleteValue("wifiProbeSyncResult");
            System.println("wifi probe id=" + result[0] + " mode=sync event=sync_result_opened" +
                WifiPreview.connectionState());
            onDone(result[0] as String, "sync", result[1] as String, result[2] as String?);
        }
    }

    function onHide() as Void {
        if (seriesId != null) {
            endSeries("view_closed");
            return;
        }
        var run = probe;
        if (run != null) {
            run.cancel("View closed");
        }
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var idle = probe == null && seriesId == null;
        drawWifiProbeButton(dc, centerX, height * 18 / 100, BUTTON_WIDTH, BUTTON_HEIGHT, "Foreground test", idle);
        drawWifiProbeButton(dc, centerX, height * 30 / 100, BUTTON_WIDTH, BUTTON_HEIGHT, "Sync test", idle);
        drawWifiProbeButton(dc, centerX - 55, height * 42 / 100, 146, BUTTON_HEIGHT,
            seriesId == null ? "Run 30 s" : "Stop test", idle || seriesId != null);
        drawWifiProbeButton(dc, centerX + 78, height * 42 / 100, 102, BUTTON_HEIGHT,
            fast ? "Fast" : "2 s", idle);
        var frame = image;
        if (frame != null) {
            var started = System.getTimer();
            paintLivePreview(dc, centerX - 64, height * 48 / 100, frame, 128);
            if (idToLog != null) {
                var now = System.getTimer();
                System.println("wifi probe id=" + idToLog + " mode=" + mode + " event=rendered draw_ms=" +
                    (now - started) + " at_ms=" + now);
                if (seriesId != null) {
                    seriesDrawn++;
                }
                idToLog = null;
            }
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.drawText(centerX, height * 83 / 100, Graphics.FONT_XTINY,
            seriesId == null ? status : seriesDrawn + "/" + seriesSent + " drawn",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function tap(x as Number, y as Number) as Void {
        var url = WifiPreview.endpoint();
        if (url == null) {
            return;
        }
        if ((y - height * 42 / 100).abs() <= BUTTON_HEIGHT / 2) {
            if ((x - (centerX - 55)).abs() <= 73) {
                if (seriesId != null) {
                    endSeries("stopped");
                } else if (probe == null) {
                    startSeries(url);
                }
            } else if (probe == null && seriesId == null && (x - (centerX + 78)).abs() <= 51) {
                fast = !fast;
                WatchUi.requestUpdate();
            }
            return;
        }
        if (probe != null || seriesId != null || (x - centerX).abs() > BUTTON_WIDTH / 2) {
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
        } else if ((y - height * 30 / 100).abs() <= BUTTON_HEIGHT / 2) {
            WifiPreview.logPendingSync("pending_sync_replaced");
            Application.Storage.setValue("wifiProbeSyncRun", id);
            System.println("wifi probe id=" + id + " mode=sync event=sync_requested url=" + url +
                WifiPreview.connectionState());
            Communications.startSync();
        }
    }

    private function startSeries(url as String) as Void {
        seriesId = WifiPreview.runId();
        seriesUrl = url;
        seriesStarted = System.getTimer();
        seriesNext = seriesStarted;
        seriesSent = 0;
        seriesVerified = 0;
        seriesDrawn = 0;
        seriesFailed = 0;
        image = null;
        idToLog = null;
        System.println("wifi probe id=" + seriesId + " mode=series event=series_started cadence=" +
            (fast ? "fast" : "2000ms") + " duration_ms=" + SERIES_DURATION_MS + WifiPreview.connectionState());
        seriesTimer.start(method(:seriesTick), SERIES_POLL_MS, true);
        WatchUi.requestUpdate();
        seriesTick();
    }

    function seriesTick() as Void {
        var id = seriesId;
        if (id == null) {
            return;
        }
        var now = System.getTimer();
        if (now - seriesStarted >= SERIES_DURATION_MS) {
            endSeries("complete");
        } else if (probe == null && idToLog == null && now - seriesNext >= 0) {
            seriesSent++;
            seriesNext = now + (fast ? 0 : PACED_INTERVAL_MS);
            var run = new WifiPreview("series", id + "-" + seriesSent, seriesUrl, method(:onDone));
            probe = run;
            run.start("frame");
        }
    }

    private function endSeries(reason as String) as Void {
        var id = seriesId;
        seriesId = null;
        seriesTimer.stop();
        var run = probe;
        if (run != null) {
            run.cancel("Series ended");
        }
        status = seriesDrawn + "/" + seriesSent + " drawn";
        System.println("wifi probe id=" + id + " mode=series event=series_finished reason=" + reason +
            " elapsed_ms=" + (System.getTimer() - seriesStarted) + " sent=" + seriesSent +
            " verified=" + seriesVerified + " drawn=" + seriesDrawn + " failed=" + seriesFailed +
            " pending=" + (run != null) + WifiPreview.connectionState());
        WatchUi.requestUpdate();
    }

    function onDone(id as String, testMode as String, result as String, pixels as String?) as Void {
        probe = null;
        var bytes = pixels == null ? null : decodePreviewPixels(pixels, 0, 768);
        if ("series".equals(testMode)) {
            if (seriesId == null) {
                return;
            }
            if (bytes == null) {
                seriesFailed++;
                if (fast) {
                    seriesNext = System.getTimer() + FAST_RETRY_MS;
                }
                WatchUi.requestUpdate();
                return;
            }
            seriesVerified++;
        }
        status = result;
        mode = testMode;
        image = bytes == null ? null : new LivePreviewFrame(48, 64, bytes);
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
