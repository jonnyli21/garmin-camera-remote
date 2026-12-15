import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

class CompanionLink {
    const PING = "1:ping:";
    const PONG = "1:pong:";
    const ACK = "1:ack:";
    const TIMEOUT_MS = 5000;
    const LINK_EXPIRY_MS = 8000;

    private var timer as Timer.Timer = new Timer.Timer();
    private var session as String;
    private var sequence as Number = 0;
    private var pendingId as String? = null;
    private var sentAt as Number = 0;
    private var expectedAck as String? = null;
    private var repliedAt as Number = 0;
    private var lastReceivedAt as Number? = null;

    var available as Boolean = false;
    var result as String = "";
    var preview as PreviewProbe = new PreviewProbe();

    function initialize() {
        session = Time.now().value().toString() + "-" + System.getTimer();
    }

    function start() as Void {
        Communications.registerForPhoneAppMessages(method(:onMessage));
        timer.start(method(:checkLink), 1000, true);
    }

    function stop() as Void {
        timer.stop();
        Communications.registerForPhoneAppMessages(null);
        pendingId = null;
        expectedAck = null;
        lastReceivedAt = null;
        available = false;
        result = "";
        preview.reset();
    }

    function ping() as Void {
        if (pendingId != null) {
            return;
        }
        if (!available) {
            result = "No pong";
            WatchUi.requestUpdate();
            return;
        }
        sequence += 1;
        var id = session + "-" + sequence;
        pendingId = id;
        sentAt = System.getTimer();
        result = "Waiting for pong";
        WatchUi.requestUpdate();
        Communications.transmit(PING + id, null, new PingListener(self, id));
    }

    function checkLink() as Void {
        var now = System.getTimer();
        if (pendingId != null && now - sentAt >= TIMEOUT_MS) {
            failPing();
        }
        var receivedAt = lastReceivedAt;
        if (available && receivedAt != null && now - receivedAt >= LINK_EXPIRY_MS) {
            available = false;
            WatchUi.requestUpdate();
        }
    }

    function onSendError(id as String) as Void {
        if (id.equals(pendingId)) {
            failPing();
        }
    }

    private function failPing() as Void {
        pendingId = null;
        available = false;
        result = "No pong";
        WatchUi.requestUpdate();
    }

    function onMessage(message as Communications.PhoneAppMessage) as Void {
        var payload = message.data;
        if (preview.receive(payload)) {
            return;
        }
        if (!(payload instanceof String)) {
            return;
        }
        if (payload.equals(expectedAck)) {
            expectedAck = null;
            if (System.getTimer() - repliedAt < TIMEOUT_MS) {
                markAvailable();
            }
            return;
        }
        if (payload.length() <= PING.length() || payload.length() > PING.length() + 64) {
            return;
        }
        var type = payload.substring(0, PING.length());
        var id = payload.substring(PING.length(), null);
        if (type == null || id == null) {
            return;
        }
        if (type.equals(PING)) {
            expectedAck = ACK + id;
            repliedAt = System.getTimer();
            Communications.transmit(PONG + id, null, new Communications.ConnectionListener());
        } else if (type.equals(PONG) && id.equals(pendingId)) {
            var elapsed = System.getTimer() - sentAt;
            if (elapsed >= TIMEOUT_MS) {
                failPing();
                return;
            }
            pendingId = null;
            markAvailable();
            result = "Pong: " + elapsed + " ms";
            System.println("watch rtt_ms=" + elapsed);
            WatchUi.requestUpdate();
        }
    }

    private function markAvailable() as Void {
        lastReceivedAt = System.getTimer();
        if (!available) {
            available = true;
            WatchUi.requestUpdate();
        }
    }
}

class PingListener extends Communications.ConnectionListener {
    private var link as CompanionLink;
    private var id as String;

    function initialize(companionLink as CompanionLink, requestId as String) {
        ConnectionListener.initialize();
        link = companionLink;
        id = requestId;
    }

    function onError() as Void {
        link.onSendError(id);
    }
}
