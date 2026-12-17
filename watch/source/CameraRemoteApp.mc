import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

class CameraRemoteApp extends Application.AppBase {
    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var view = new CameraRemoteView();
        return [view, new CameraRemoteInput(view)];
    }
}

class CameraRemoteView extends WatchUi.View {
    private const PREVIEW_BUTTON_WIDTH = 168;
    private const PREVIEW_BUTTON_HEIGHT = 42;

    private var centerX as Number = 0;
    private var centerY as Number = 0;
    private var radius as Number = 0;
    private var pingY as Number = 0;
    private var previewY as Number = 0;
    private var link as CompanionLink = new CompanionLink();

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
    }

    function onHide() as Void {
        link.stop();
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var previewSize = link.livePreview.DISPLAY_SIZE;
        var previewX = centerX - previewSize / 2;
        var showProbe = link.preview.hasFrame();
        if (showProbe) {
            link.preview.draw(dc, previewX, previewY);
        }
        var shown = !showProbe && link.livePreview.draw(dc, previewX, previewY);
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
        if (showProbe) {
            dc.drawText(centerX, previewY + previewSize, Graphics.FONT_XTINY,
                link.preview.status, Graphics.TEXT_JUSTIFY_CENTER);
        } else if (shown) {
            dc.drawText(centerX, previewY + previewSize, Graphics.FONT_XTINY,
                previewStatus, Graphics.TEXT_JUSTIFY_CENTER);
        } else if (link.livePreview.canRequest()) {
            drawPreviewButton(dc, enabled);
        } else {
            dc.drawText(centerX, previewY + previewSize / 2, Graphics.FONT_XTINY,
                previewStatus, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(centerX, centerY + radius, Graphics.FONT_XTINY, link.captureResult,
            Graphics.TEXT_JUSTIFY_CENTER);
    }

    private function previewButtonTop() as Number {
        var top = previewY + (link.livePreview.DISPLAY_SIZE - PREVIEW_BUTTON_HEIGHT) / 2;
        return link.livePreview.unavailable ? top + 16 : top;
    }

    private function drawPreviewButton(dc as Graphics.Dc, enabled as Boolean) as Void {
        var top = previewButtonTop();
        if (link.livePreview.unavailable) {
            dc.drawText(centerX, top - dc.getFontHeight(Graphics.FONT_XTINY) - 4,
                Graphics.FONT_XTINY, "Preview unavailable", Graphics.TEXT_JUSTIFY_CENTER);
        }
        dc.setColor(enabled ? Graphics.COLOR_WHITE : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(centerX - PREVIEW_BUTTON_WIDTH / 2, top,
            PREVIEW_BUTTON_WIDTH, PREVIEW_BUTTON_HEIGHT, PREVIEW_BUTTON_HEIGHT / 2);
        dc.setColor(enabled ? Graphics.COLOR_BLACK : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(centerX, top + PREVIEW_BUTTON_HEIGHT / 2, Graphics.FONT_XTINY,
            link.livePreview.unavailable ? "Retry preview" : "Show preview",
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
        } else if (link.canCapture() && hitsPreview(offsetX.abs(), y)) {
            link.requestPreview();
        }
    }

    private function hitsPreview(distanceX as Number, y as Number) as Boolean {
        var previewSize = link.livePreview.DISPLAY_SIZE;
        if (link.preview.hasFrame() || link.livePreview.hasFrame()) {
            return distanceX <= previewSize && y >= previewY && y <= previewY + previewSize + 20;
        }
        var top = previewButtonTop();
        return link.livePreview.canRequest() && distanceX <= PREVIEW_BUTTON_WIDTH / 2 &&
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
