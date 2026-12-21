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
    const TAKE = "1:take:";
    const STATUS = "1:stat:";
    const OUTCOME = "1:shot:";
    const OFFER_LENGTH = 36;
    const TIMEOUT_MS = 5000;
    const LINK_EXPIRY_MS = 8000;
    const CAPTURE_TIMEOUT_MS = 30000;
    private const RECEIPT_PING_PREFIX = "r-";
    private const PACED_PING_PREFIX = "r-p-";

    private var timer as Timer.Timer = new Timer.Timer();
    private var session as String;
    private var sequence as Number = 0;
    private var pendingId as String? = null;
    private var sentAt as Number = 0;
    private var expectedAck as String? = null;
    private var linkEpoch as String? = null;
    private var repliedAt as Number = 0;
    private var lastReceivedAt as Number? = null;
    private var shutterOffer as String? = null;
    private var offerReportedAt as Number = 0;
    private var usedOffer as String? = null;
    private var captureId as String? = null;
    private var pressedAt as Number = 0;
    private var captureTimedOut as Boolean = false;
    private var recoverCapture as Boolean = false;
    private var supportsPreviewReceipt as Boolean = false;
    private var supportsPacedPreview as Boolean = false;
    private var previewSlot as Boolean = false;

    var available as Boolean = false;
    var result as String = "";
    var captureResult as String = "";
    var preview as PreviewProbe = new PreviewProbe();
    var livePreview as LivePreview = new LivePreview();
    var wifiPreview as WifiLivePreview = new WifiLivePreview();

    function initialize() {
        session = Time.now().value().toString() + "-" + System.getTimer();
    }

    function start() as Void {
        Communications.registerForPhoneAppMessages(method(:onMessage));
        timer.start(method(:checkLink), 500, true);
    }

    function stop() as Void {
        timer.stop();
        Communications.registerForPhoneAppMessages(null);
        pendingId = null;
        expectedAck = null;
        lastReceivedAt = null;
        available = false;
        shutterOffer = null;
        supportsPreviewReceipt = false;
        supportsPacedPreview = false;
        previewSlot = false;
        result = "";
        preview.reset();
        livePreview.reset();
        wifiPreview.reset();
    }

    function canCapture() as Boolean {
        var offer = shutterOffer;
        return available && captureId == null && offer != null && !offer.equals(usedOffer) &&
            System.getTimer() - offerReportedAt < LINK_EXPIRY_MS;
    }

    function capturePending() as Boolean {
        return captureId != null;
    }

    function takePhoto() as Void {
        var offer = shutterOffer;
        if (offer == null || !canCapture()) {
            return;
        }
        pressedAt = System.getTimer();
        captureId = offer;
        captureTimedOut = false;
        recoverCapture = false;
        usedOffer = offer;
        captureResult = "Taking photo…";
        livePreview.cancelPending("capture_requested");
        wifiPreview.cancelPending("capture_requested");
        WatchUi.requestUpdate();
        System.println("shutter press id=" + offer);
        Communications.transmit(TAKE + offer, null, new ShutterListener(self, offer));
    }

    function togglePreview() as Void {
        if (wifiPreview.selected()) {
            wifiPreview.toggle();
            wifiPreview.check(capturePending(), livePreview.refreshInterval());
        } else if (livePreview.active && !preview.hasFrame()) {
            livePreview.pause();
        } else if (canCapture()) {
            preview.reset();
            livePreview.start();
            refreshPreview(System.getTimer());
        }
    }

    private function refreshPreview(now as Number) as Void {
        if (!wifiPreview.selected() && canCapture() && pendingId == null && expectedAck == null &&
            (!supportsPacedPreview || previewSlot) &&
            !preview.hasFrame() && livePreview.refreshDue(now)) {
            previewSlot = false;
            sequence += 1;
            livePreview.request(session + "-" + sequence, supportsPreviewReceipt, supportsPacedPreview);
        }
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
        livePreview.check(now);
        wifiPreview.check(capturePending(), livePreview.refreshInterval());
        if (pendingId != null && now - sentAt >= TIMEOUT_MS) {
            failPing();
        }
        var receivedAt = lastReceivedAt;
        if (available && receivedAt != null && now - receivedAt >= LINK_EXPIRY_MS) {
            System.println("heartbeat event=link_expired age_ms=" + (now - receivedAt));
            available = false;
            shutterOffer = null;
            previewSlot = false;
            markCaptureForRecovery("heartbeat_expired");
            livePreview.invalidate("link_expired");
            WatchUi.requestUpdate();
        }
        if (shutterOffer != null && now - offerReportedAt >= LINK_EXPIRY_MS) {
            shutterOffer = null;
            livePreview.invalidate("camera_unavailable");
            WatchUi.requestUpdate();
        }
        if (captureId != null && !captureTimedOut && now - pressedAt >= CAPTURE_TIMEOUT_MS) {
            captureTimedOut = true;
            captureResult = "Check phone";
            System.println("shutter id=" + captureId + " event=outcome_timeout");
            WatchUi.requestUpdate();
        }
        if (expectedAck != null && now - repliedAt >= TIMEOUT_MS) {
            System.println("heartbeat ack=" + expectedAck + " event=timeout");
            expectedAck = null;
        }
        refreshPreview(now);
    }

    function onSendError(id as String) as Void {
        if (id.equals(pendingId)) {
            failPing();
        }
    }

    function onShutterSendError(id as String) as Void {
        if (id.equals(captureId)) {
            markCaptureForRecovery("take_send_error");
            WatchUi.requestUpdate();
        }
    }

    private function markCaptureForRecovery(reason as String) as Void {
        var id = captureId;
        if (id != null) {
            recoverCapture = true;
            if (!captureTimedOut) {
                captureResult = "Recovering…";
            }
            System.println("shutter id=" + id + " event=recovery_pending reason=" + reason);
        }
    }

    private function failPing() as Void {
        pendingId = null;
        available = false;
        shutterOffer = null;
        markCaptureForRecovery("ping_failed");
        livePreview.invalidate("ping_failed");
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
        if (wifiPreview.provision(payload)) {
            if (wifiPreview.selected() && livePreview.active) {
                livePreview.pause();
            }
            return;
        }
        if (WifiSnapshot.provision(payload) || WifiPreview.provision(payload)) {
            return;
        }
        if (receiveAck(payload) || receiveOutcome(payload) || livePreview.receive(payload)) {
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
            supportsPreviewReceipt = id.length() >= RECEIPT_PING_PREFIX.length() &&
                RECEIPT_PING_PREFIX.equals(id.substring(0, RECEIPT_PING_PREFIX.length()));
            supportsPacedPreview = id.length() >= PACED_PING_PREFIX.length() &&
                PACED_PING_PREFIX.equals(id.substring(0, PACED_PING_PREFIX.length()));
            System.println("heartbeat id=" + id + " event=ping_received");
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

    private function receiveAck(payload as String) as Boolean {
        var ack = expectedAck;
        if (ack == null) {
            return false;
        }
        var offerOffset = ack.length() + 1;
        var hasStatus = payload.length() > offerOffset &&
            (ack + ":").equals(payload.substring(0, offerOffset));
        if (!hasStatus && !payload.equals(ack)) {
            return false;
        }
        expectedAck = null;
        var elapsed = System.getTimer() - repliedAt;
        if (elapsed < TIMEOUT_MS) {
            var epochEnd = ack.find(".");
            var epoch = epochEnd == null ? null : ack.substring(0, epochEnd);
            if (epoch != null && !epoch.equals(linkEpoch)) {
                markCaptureForRecovery("new_link_epoch");
            }
            linkEpoch = epoch;
            var heartbeat = epochEnd == null ? null : ack.substring(epochEnd + 1, null);
            var settingsOffset = heartbeat == null ? null : heartbeat.find(".");
            livePreview.configure(heartbeat == null || settingsOffset == null || !supportsPacedPreview ?
                null : heartbeat.substring(settingsOffset + 1, null));
            markAvailable();
            shutterOffer = hasStatus && payload.length() == offerOffset + OFFER_LENGTH ?
                payload.substring(offerOffset, null) : null;
            offerReportedAt = System.getTimer();
            previewSlot = shutterOffer != null;
            System.println("heartbeat ack=" + ack + " event=ack_received elapsed_ms=" + elapsed +
                " camera_ready=" + (shutterOffer != null));
            if (shutterOffer == null) {
                livePreview.invalidate("camera_unavailable");
            }
            var id = captureId;
            if (id != null && (recoverCapture || System.getTimer() - pressedAt >= TIMEOUT_MS)) {
                System.println("shutter id=" + id + " event=status_requested");
                Communications.transmit(STATUS + id, null, new Communications.ConnectionListener());
                recoverCapture = false;
            }
            WatchUi.requestUpdate();
        } else {
            System.println("heartbeat ack=" + ack + " event=ack_late elapsed_ms=" + elapsed);
        }
        return true;
    }

    private function receiveOutcome(payload as String) as Boolean {
        var id = captureId;
        if (id == null) {
            return false;
        }
        var prefix = OUTCOME + id + ":";
        if (payload.length() <= prefix.length() || !prefix.equals(payload.substring(0, prefix.length()))) {
            return false;
        }
        var outcome = payload.substring(prefix.length(), null);
        System.println("shutter id=" + id + " event=outcome_received outcome=" + outcome);
        if ("saved".equals(outcome)) {
            captureResult = "Saved";
            System.println("shutter id=" + id + " press_to_saved_ms=" + (System.getTimer() - pressedAt));
        } else if ("failed".equals(outcome)) {
            captureResult = "Failed";
        } else if ("unknown".equals(outcome)) {
            captureResult = "Check phone";
        } else if ("taking".equals(outcome)) {
            if (!captureTimedOut) {
                captureResult = "Taking photo…";
                WatchUi.requestUpdate();
            }
            return true;
        } else {
            return true;
        }
        captureId = null;
        WatchUi.requestUpdate();
        return true;
    }

    private function markAvailable() as Void {
        lastReceivedAt = System.getTimer();
        if (!available) {
            available = true;
            WatchUi.requestUpdate();
        }
    }
}

class ShutterListener extends Communications.ConnectionListener {
    private var link as CompanionLink;
    private var id as String;

    function initialize(companionLink as CompanionLink, requestId as String) {
        ConnectionListener.initialize();
        link = companionLink;
        id = requestId;
    }

    function onError() as Void {
        link.onShutterSendError(id);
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
