import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

class WifiCameraGrant {
    var url as String;
    var token as String;
    var expiresAt as Number;

    function initialize(endpoint as String, credential as String, expiration as Number) {
        url = endpoint;
        token = credential;
        expiresAt = expiration;
    }
}

class WifiSnapshot {
    private static const GRANT = "wifiSnapshotGrant";
    private static const REQUEST = "wifiSnapshotRequest";
    private static const RESULT = "wifiSnapshotResult";

    // Monkey C omits this symbol in a release build.
    (:debug)
    static function debugBuild() as Boolean {
        return true;
    }

    static function enabled() as Boolean {
        return WifiSnapshot has :debugBuild;
    }

    static function provision(payload as String) as Boolean {
        var prefix = "1:wifi-snapshot:";
        if (!enabled() || payload.length() < prefix.length() ||
            !prefix.equals(payload.substring(0, prefix.length()))) {
            return false;
        }
        var grant = parseGrant(payload, prefix, 120);
        if (grant != null) {
            Application.Storage.setValue(GRANT, [grant.url, grant.token, grant.expiresAt]);
            System.println("wifi snapshot event=provisioned");
            WatchUi.requestUpdate();
        }
        return true;
    }

    static function parseGrant(payload as String, prefix as String, maxTtl as Number) as WifiCameraGrant? {
        var first = payload.find("|");
        if (first == null || first > prefix.length() + 267 || first <= prefix.length() + 14) {
            return null;
        }
        var url = payload.substring(prefix.length(), first) as String;
        var https = "https://";
        var port = ":18766";
        if (!https.equals(url.substring(0, https.length())) ||
            !port.equals(url.substring(url.length() - port.length(), null))) {
            return null;
        }
        var host = url.substring(https.length(), url.length() - port.length()) as String;
        if (!charactersAllowed(host, "abcdefghijklmnopqrstuvwxyz0123456789.-") ||
            payload.length() <= first + 45 || payload.length() > first + 48 ||
            !"|".equals(payload.substring(first + 44, first + 45))) {
            return null;
        }
        var token = payload.substring(first + 1, first + 44) as String;
        var ttl = payload.substring(first + 45, null) as String;
        var seconds = ttl.toNumber();
        if (!charactersAllowed(token, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-") ||
            !charactersAllowed(ttl, "0123456789") || seconds == null || seconds < 1 || seconds > maxTtl) {
            return null;
        }
        return new WifiCameraGrant(url, token, Time.now().value() + seconds);
    }

    private static function charactersAllowed(value as String, allowed as String) as Boolean {
        for (var index = 0; index < value.length(); index++) {
            if (allowed.find(value.substring(index, index + 1) as String) == null) {
                return false;
            }
        }
        return value.length() > 0;
    }

    static function hasGrant() as Boolean {
        return enabled() && validGrant() != null;
    }

    static function takeGrant() as Array? {
        var grant = validGrant();
        Application.Storage.deleteValue(GRANT);
        return grant;
    }

    private static function validGrant() as Array? {
        var grant = Application.Storage.getValue(GRANT) as Array?;
        if (grant != null && Time.now().value() >= (grant[2] as Number)) {
            Application.Storage.deleteValue(GRANT);
            return null;
        }
        return grant;
    }

    static function pending() as Boolean {
        return enabled() && Application.Storage.getValue(REQUEST) instanceof Array;
    }

    static function request() as Void {
        var id = WifiPreview.runId();
        Application.Storage.deleteValue(RESULT);
        Application.Storage.setValue(REQUEST, [id, Time.now().value()]);
        System.println("wifi snapshot id=" + id + " event=sync_requested" + WifiPreview.connectionState());
        Communications.startSync();
    }

    static function takeRequest() as Array? {
        var request = Application.Storage.getValue(REQUEST) as Array?;
        Application.Storage.deleteValue(REQUEST);
        return request;
    }

    static function pendingExpired() as Boolean {
        var request = Application.Storage.getValue(REQUEST) as Array?;
        return request != null && Time.now().value() - (request[1] as Number) >= 20;
    }

    static function saveResult(id as String, status as String, frame as WifiVerifiedFrame?) as Void {
        if (frame == null) {
            Application.Storage.setValue(RESULT, [id, status]);
        } else {
            Application.Storage.setValue(RESULT, [id, status, frame.image.width, frame.image.height, frame.encoded]);
        }
    }

    static function takeResult() as Array? {
        if (!enabled()) {
            return null;
        }
        var result = Application.Storage.getValue(RESULT) as Array?;
        if (result != null) {
            Application.Storage.deleteValue(RESULT);
        }
        return result;
    }
}
