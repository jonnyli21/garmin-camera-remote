import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

class CameraRemoteApp extends Application.AppBase {
    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var view = new ShutterView();
        return [view, new ShutterInput(view)];
    }
}

class ShutterView extends WatchUi.View {
    private var centerX as Number = 0;
    private var centerY as Number = 0;
    private var radius as Number = 0;
    private var presses as Number = 0;

    function initialize() {
        View.initialize();
    }

    function onLayout(dc as Dc) as Void {
        centerX = dc.getWidth() / 2;
        centerY = dc.getHeight() / 2;
        radius = dc.getWidth() / 5;
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.fillCircle(centerX, centerY, radius);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(centerX, centerY, Graphics.FONT_SMALL, "Shutter",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var status = presses == 0 ? "Test mode" : "Test presses: " + presses;
        dc.drawText(centerX, centerY + radius + 16, Graphics.FONT_XTINY, status,
            Graphics.TEXT_JUSTIFY_CENTER);
    }

    function pressShutter() as Void {
        presses += 1;
        WatchUi.requestUpdate();
    }

    function tapShutter(x as Number, y as Number) as Void {
        var offsetX = x - centerX;
        var offsetY = y - centerY;
        if (offsetX * offsetX + offsetY * offsetY <= radius * radius) {
            pressShutter();
        }
    }
}

class ShutterInput extends WatchUi.InputDelegate {
    private var view as ShutterView;

    function initialize(shutterView as ShutterView) {
        InputDelegate.initialize();
        view = shutterView;
    }

    function onTap(event as WatchUi.ClickEvent) as Boolean {
        var coordinates = event.getCoordinates();
        view.tapShutter(coordinates[0], coordinates[1]);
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
