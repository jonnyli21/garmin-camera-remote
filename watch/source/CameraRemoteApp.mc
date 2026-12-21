import Toybox.Application;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

class CameraRemoteApp extends Application.AppBase {
    private var wifiSync as WifiPreviewSync? = null;

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var view = new CameraRemoteView();
        return [view, new CameraRemoteInput(view)];
    }

    function getSyncDelegate() as Communications.SyncDelegate? {
        WifiPreview.logPendingSync("sync_delegate_requested");
        if (wifiSync == null) {
            wifiSync = new WifiPreviewSync();
        }
        return wifiSync;
    }
}

class CameraRemoteView extends WatchUi.View {
    private const PREVIEW_BUTTON_WIDTH = 168;
    private const WIFI_PREVIEW_BUTTON_WIDTH = 208;
    private const PREVIEW_BUTTON_HEIGHT = 42;

    private var centerX as Number = 0;
    private var centerY as Number = 0;
    private var radius as Number = 0;
    private var pingY as Number = 0;
    private var previewY as Number = 0;
    private var link as CompanionLink = new CompanionLink();
    private var foregroundTest as WifiForeground = new WifiForeground();
    private var snapshot as LivePreviewFrame? = null;
    private var snapshotId as String? = null;
    private var snapshotStatus as String = "";
    private var syncWait as Timer.Timer = new Timer.Timer();

    function initialize() {
        View.initialize();
    }

    function onLayout(dc as Dc) as Void {
        centerX = dc.getWidth() / 2;
        centerY = dc.getHeight() * 4 / 5;
        radius = dc.getWidth() / 8;
        pingY = dc.getHeight() * 23 / 100;
        previewY = dc.getHeight() * 3 / 10;
    }

    function onShow() as Void {
        link.start();
        resumeWifiResult();
        if (WifiSnapshot.pending() || waitingForWarmup()) {
            syncWait.start(method(:checkSyncWait), 1000, true);
        }
    }

    function onHide() as Void {
        syncWait.stop();
        foregroundTest.stop("view_closed");
        link.stop();
    }

    private function resumeWifiResult() as Void {
        var result = WifiSnapshot.takeResult();
        if (result != null) {
            var stored = result.size() == 5 ?
                WifiVerifiedFrame.restore(result[2] as Number, result[3] as Number, result[4] as String) : null;
            snapshot = stored == null ? null : stored.image;
            snapshotId = snapshot == null ? null : result[0] as String;
            snapshotStatus = snapshot == null ? "Snapshot: " + (result[1] as String) : "Snapshot";
        }
        var warmup = Application.Storage.getValue("wifiForegroundWarmupResult") as Array?;
        if (warmup == null) {
            return;
        }
        Application.Storage.deleteValue("wifiForegroundWarmupResult");
        var url = WifiPreview.endpoint();
        if (url != null && true.equals(warmup[3] as Boolean) && Time.now().value() - (warmup[2] as Number) <= 30) {
            foregroundTest.start(url, "after_sync", warmup[0] as String);
        } else {
            foregroundTest.status = true.equals(warmup[3] as Boolean) ? "Sync window expired" : "Sync: " + (warmup[1] as String);
        }
    }

    private function waitingForWarmup() as Boolean {
        return true.equals(Application.Storage.getValue("wifiForegroundWarmup"));
    }

    function checkSyncWait() as Void {
        if (WifiSnapshot.pendingExpired()) {
            cancelSnapshot("Snapshot: sync timed out");
        }
        var requested = Application.Storage.getValue("wifiProbeSyncRequestedAt") as Number?;
        if (waitingForWarmup() && (requested == null || System.getTimer() - requested >= 20000 ||
            System.getTimer() < requested)) {
            cancelWarmup("Sync timed out");
        }
        if (!WifiSnapshot.pending() && !waitingForWarmup()) {
            syncWait.stop();
        }
    }

    private function cancelSnapshot(status as String) as Void {
        var request = WifiSnapshot.takeRequest();
        if (request != null) {
            System.println("wifi snapshot id=" + (request[0] as String) + " event=sync_wait_ended status=" + status);
        }
        snapshotStatus = status;
        WatchUi.requestUpdate();
    }

    private function cancelWarmup(status as String) as Void {
        WifiPreview.logPendingSync("warmup_wait_ended");
        Application.Storage.deleteValue("wifiForegroundWarmup");
        Application.Storage.deleteValue("wifiProbeSyncRun");
        Application.Storage.deleteValue("wifiProbeSyncBatch");
        Application.Storage.deleteValue("wifiProbeSyncRequestedAt");
        foregroundTest.status = status;
        WatchUi.requestUpdate();
    }

    function startForeground(sync as Boolean) as Void {
        var url = WifiPreview.endpoint();
        if (url == null) {
            return;
        }
        clearSnapshot();
        foregroundTest.dismiss();
        if (sync) {
            foregroundTest.status = "Waiting for Wi-Fi sync";
            syncWait.start(method(:checkSyncWait), 1000, true);
            WifiPreview.queueSync(false, true);
        } else {
            foregroundTest.start(url, "cold", null);
        }
    }

    private function clearSnapshot() as Void {
        snapshot = null;
        snapshotId = null;
        snapshotStatus = "";
    }

    private function drawSnapshot(dc as Dc, x as Number, y as Number, size as Number) as Boolean {
        var image = snapshot;
        if (image == null) {
            return false;
        }
        paintLivePreview(dc, x, y, image, size);
        if (snapshotId != null) {
            System.println("wifi snapshot id=" + snapshotId + " event=rendered width=" + image.width +
                " height=" + image.height + WifiPreview.connectionState());
            snapshotId = null;
        }
        return true;
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var previewSize = link.livePreview.DISPLAY_SIZE;
        var previewX = centerX - previewSize / 2;
        var wifiImage = foregroundTest.draw(dc, previewX, previewY, previewSize) ||
            drawSnapshot(dc, previewX, previewY, previewSize);
        var wifiDisplay = wifiImage || foregroundTest.active() || waitingForWarmup() || WifiSnapshot.pending();
        var showWifi = !wifiDisplay && link.wifiPreview.selected();
        var wifiFrame = showWifi && link.wifiPreview.draw(dc, previewX, previewY, previewSize);
        var showProbe = !wifiDisplay && !showWifi && link.preview.hasFrame();
        if (showProbe) {
            link.preview.draw(dc, previewX, previewY);
        }
        var shown = !wifiDisplay && !showWifi && !showProbe && link.livePreview.draw(dc, previewX, previewY);
        var enabled = link.canCapture();
        dc.setColor(enabled ? Graphics.COLOR_WHITE : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(centerX, centerY, radius);
        dc.setColor(enabled ? Graphics.COLOR_BLACK : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(centerX, centerY, Graphics.FONT_XTINY, "Shutter",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var status = link.available ? "Link available" : "Link unavailable";
        dc.drawText(centerX, dc.getHeight() / 9, Graphics.FONT_XTINY, status,
            Graphics.TEXT_JUSTIFY_CENTER);
        var cameraStatus = "Camera unavailable";
        if (enabled) {
            cameraStatus = "Camera ready";
        } else if (link.available && link.capturePending()) {
            cameraStatus = "Camera busy";
        }
        dc.drawText(centerX, dc.getHeight() / 6, Graphics.FONT_XTINY, cameraStatus,
            Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(centerX, pingY, Graphics.FONT_XTINY,
            link.result.length() == 0 ? "Ping phone" : link.result, Graphics.TEXT_JUSTIFY_CENTER);
        var previewStatus = link.livePreview.status();
        if (wifiDisplay) {
            var wifiStatus = snapshotStatus.length() > 0 ? snapshotStatus : foregroundTest.status;
            dc.drawText(centerX, previewY + (wifiImage ? previewSize : previewSize / 2), Graphics.FONT_XTINY,
                wifiStatus, Graphics.TEXT_JUSTIFY_CENTER);
        } else if (wifiFrame) {
            var labelY = previewY + previewSize;
            dc.drawText(centerX, labelY, Graphics.FONT_XTINY, link.wifiPreview.status(), Graphics.TEXT_JUSTIFY_CENTER);
            if (link.wifiPreview.stale()) {
                dc.drawText(centerX, labelY + dc.getFontHeight(Graphics.FONT_XTINY), Graphics.FONT_XTINY,
                    "Stale", Graphics.TEXT_JUSTIFY_CENTER);
            }
        } else if (showProbe) {
            dc.drawText(centerX, previewY + previewSize, Graphics.FONT_XTINY,
                link.preview.status, Graphics.TEXT_JUSTIFY_CENTER);
        } else if (shown) {
            dc.drawText(centerX, previewY + previewSize, Graphics.FONT_XTINY,
                previewStatus, Graphics.TEXT_JUSTIFY_CENTER);
        } else {
            drawPreviewButton(dc, enabled || link.livePreview.active || showWifi);
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        if (!wifiDisplay && !showWifi && (snapshotStatus.length() > 0 || foregroundTest.status.length() > 0)) {
            dc.drawText(centerX, previewY + previewSize + 21, Graphics.FONT_XTINY,
                snapshotStatus.length() > 0 ? snapshotStatus : foregroundTest.status, Graphics.TEXT_JUSTIFY_CENTER);
        }
        dc.drawText(centerX, centerY + radius, Graphics.FONT_XTINY, link.captureResult,
            Graphics.TEXT_JUSTIFY_CENTER);
        if (showsWifiTestButton()) {
            drawWifiProbeButton(dc, centerX / 2, centerY, 102, 42,
                foregroundTest.active() || waitingForWarmup() ? "Stop test" : "Wi-Fi test", !WifiSnapshot.pending());
        }
        if (showsSnapshotButton()) {
            drawWifiProbeButton(dc, centerX * 3 / 2, centerY, 102, 42,
                WifiSnapshot.pending() ? "Cancel" : "Snapshot", !foregroundTest.active() && !waitingForWarmup());
        }
    }

    private function showsWifiTestButton() as Boolean {
        return WifiPreview.endpoint() != null &&
            (!link.wifiPreview.selected() || foregroundTest.active() || waitingForWarmup());
    }

    private function showsSnapshotButton() as Boolean {
        return WifiSnapshot.pending() || (!link.wifiPreview.selected() && WifiSnapshot.hasGrant());
    }

    private function previewButtonStatus() as String {
        if (link.wifiPreview.selected()) {
            return link.wifiPreview.status();
        }
        return link.livePreview.active ? link.livePreview.status() : "";
    }

    private function previewButtonTop() as Number {
        var top = previewY + (link.livePreview.DISPLAY_SIZE - PREVIEW_BUTTON_HEIGHT) / 2;
        return previewButtonStatus().length() > 0 ? top + 16 : top;
    }

    private function drawPreviewButton(dc as Graphics.Dc, enabled as Boolean) as Void {
        var top = previewButtonTop();
        var wifi = link.wifiPreview.selected();
        var width = wifi ? WIFI_PREVIEW_BUTTON_WIDTH : PREVIEW_BUTTON_WIDTH;
        var status = previewButtonStatus();
        if (status.length() > 0) {
            dc.drawText(centerX, top - dc.getFontHeight(Graphics.FONT_XTINY) - 4,
                Graphics.FONT_XTINY, status, Graphics.TEXT_JUSTIFY_CENTER);
        }
        dc.setColor(enabled ? Graphics.COLOR_WHITE : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(centerX - width / 2, top,
            width, PREVIEW_BUTTON_HEIGHT, PREVIEW_BUTTON_HEIGHT / 2);
        dc.setColor(enabled ? Graphics.COLOR_BLACK : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var label = wifi ? link.wifiPreview.buttonLabel() : (link.livePreview.active ? "Pause preview" : "Show preview");
        dc.drawText(centerX, top + PREVIEW_BUTTON_HEIGHT / 2, Graphics.FONT_XTINY, label,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function pressShutter() as Void {
        link.takePhoto();
    }

    function tap(x as Number, y as Number) as Void {
        var offsetX = x - centerX;
        var offsetY = y - centerY;
        if (offsetX * offsetX + offsetY * offsetY <= radius * radius) {
            pressShutter();
        } else if (offsetX.abs() <= radius && y >= pingY && y < pingY + 24) {
            link.ping();
        } else if ((x - centerX / 2).abs() <= 51 && offsetY.abs() <= 21 &&
                   showsWifiTestButton() && !WifiSnapshot.pending()) {
            if (foregroundTest.active()) {
                foregroundTest.stop("stopped");
            } else if (waitingForWarmup()) {
                cancelWarmup("Sync cancelled");
            } else {
                var probeView = new WifiPreviewView(method(:startForeground));
                WatchUi.pushView(probeView, new WifiPreviewInput(probeView), WatchUi.SLIDE_IMMEDIATE);
            }
        } else if ((x - centerX * 3 / 2).abs() <= 51 && offsetY.abs() <= 21 &&
                   showsSnapshotButton() && !foregroundTest.active() && !waitingForWarmup()) {
            if (WifiSnapshot.pending()) {
                cancelSnapshot("Snapshot cancelled");
            } else if (WifiSnapshot.hasGrant()) {
                foregroundTest.dismiss();
                clearSnapshot();
                snapshotStatus = "Waiting for snapshot sync";
                syncWait.start(method(:checkSyncWait), 1000, true);
                WifiSnapshot.request();
                WatchUi.requestUpdate();
            }
        } else if (!foregroundTest.active() && !waitingForWarmup() && !WifiSnapshot.pending() &&
                   (snapshot != null || foregroundTest.hasFrame()) &&
                   offsetX.abs() <= link.livePreview.DISPLAY_SIZE / 2 && y >= previewY &&
                   y <= previewY + link.livePreview.DISPLAY_SIZE + 20) {
            clearSnapshot();
            foregroundTest.dismiss();
        } else if (!foregroundTest.active() && !waitingForWarmup() && !WifiSnapshot.pending() &&
                   hitsPreview(offsetX.abs(), y)) {
            link.togglePreview();
        }
    }

    private function hitsPreview(distanceX as Number, y as Number) as Boolean {
        var previewSize = link.livePreview.DISPLAY_SIZE;
        var wifi = link.wifiPreview.selected();
        if (wifi && link.wifiPreview.hasFrame()) {
            return distanceX <= previewSize && y >= previewY && y <= previewY + previewSize + 40;
        }
        if (!wifi && (link.preview.hasFrame() || link.livePreview.hasFrame())) {
            return distanceX <= previewSize && y >= previewY && y <= previewY + previewSize + 20;
        }
        var top = previewButtonTop();
        var width = wifi ? WIFI_PREVIEW_BUTTON_WIDTH : PREVIEW_BUTTON_WIDTH;
        return distanceX <= width / 2 &&
            y >= top && y < top + PREVIEW_BUTTON_HEIGHT;
    }
}

class CameraRemoteInput extends WatchUi.InputDelegate {
    private var view as CameraRemoteView;

    function initialize(cameraView as CameraRemoteView) {
        InputDelegate.initialize();
        view = cameraView;
    }

    function onTap(event as WatchUi.ClickEvent) as Boolean {
        var coordinates = event.getCoordinates();
        view.tap(coordinates[0], coordinates[1]);
        return true;
    }

    function onKey(event as WatchUi.KeyEvent) as Boolean {
        if (event.getKey() != WatchUi.KEY_ENTER) {
            return false;
        }
        view.pressShutter();
        return true;
    }
}
