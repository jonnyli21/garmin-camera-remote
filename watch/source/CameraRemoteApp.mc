import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

class CameraRemoteApp extends Application.AppBase {
    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var view = new PingView();
        return [view, new PingInput(view)];
    }
}

class PingView extends WatchUi.View {
    private var centerX as Number = 0;
    private var centerY as Number = 0;
    private var radius as Number = 0;
    private var link as CompanionLink = new CompanionLink();

    function initialize() {
        View.initialize();
    }

    function onLayout(dc as Dc) as Void {
        centerX = dc.getWidth() / 2;
        centerY = dc.getHeight() * 10 / 13;
        radius = dc.getWidth() / 7;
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
        link.preview.draw(dc, centerX - link.preview.DISPLAY_SIZE / 2, dc.getHeight() / 4);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(centerX, centerY, radius);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(centerX, centerY, Graphics.FONT_XTINY, "Ping phone",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var status = link.available ? "Link available" : "Link unavailable";
        dc.drawText(centerX, dc.getHeight() / 9, Graphics.FONT_XTINY, status,
            Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(centerX, dc.getHeight() / 4 + link.preview.DISPLAY_SIZE + 4, Graphics.FONT_XTINY,
            link.preview.status, Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(centerX, centerY + radius, Graphics.FONT_XTINY, link.result,
            Graphics.TEXT_JUSTIFY_CENTER);
    }

    function pressPing() as Void {
        link.ping();
    }

    function tapPing(x as Number, y as Number) as Void {
        var offsetX = x - centerX;
        var offsetY = y - centerY;
        if (offsetX * offsetX + offsetY * offsetY <= radius * radius) {
            pressPing();
        }
    }
}

class PingInput extends WatchUi.InputDelegate {
    private var view as PingView;

    function initialize(pingView as PingView) {
        InputDelegate.initialize();
        view = pingView;
    }

    function onTap(event as WatchUi.ClickEvent) as Boolean {
        var coordinates = event.getCoordinates();
        view.tapPing(coordinates[0], coordinates[1]);
        return true;
    }

    function onKey(event as WatchUi.KeyEvent) as Boolean {
        if (event.getKey() != WatchUi.KEY_ENTER) {
            return false;
        }
        view.pressPing();
        return true;
    }
}
