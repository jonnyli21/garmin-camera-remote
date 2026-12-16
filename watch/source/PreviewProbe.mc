import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.WatchUi;

class PreviewFrame {
    var id as String;
    var size as Number;
    var buffered as Boolean;
    var pixels as ByteArray;
    var receivedAt as Number;
    var decodeMs as Number;
    var receivedUsed as Number;
    var decodedUsed as Number;
    var checksum as Number;

    function initialize(frameId as String, side as Number, useBitmap as Boolean,
                        bytes as ByteArray, arrival as Number, used as Number) {
        id = frameId;
        size = side;
        buffered = useBitmap;
        pixels = bytes;
        receivedAt = arrival;
        receivedUsed = used;
        var sum = 0;
        for (var index = 0; index < bytes.size(); index++) {
            sum += bytes[index];
        }
        checksum = sum;
        decodeMs = System.getTimer() - arrival;
        decodedUsed = System.getSystemStats().usedMemory;
    }
}

class PreviewProbe {
    const PREFIX = "1:frame:";
    const HEADER_LENGTH = 20;
    const DISPLAY_SIZE = 128;
    const REPLY = "1:frame-result:";

    private var pending as PreviewFrame? = null;
    private var directFrame as PreviewFrame? = null;
    private var bitmap as Graphics.BufferedBitmap? = null;
    private var showBitmap as Boolean = false;
    private var grays as Array<Graphics.ColorType> = [
        0x000000, 0x111111, 0x222222, 0x333333, 0x444444, 0x555555, 0x666666, 0x777777,
        0x888888, 0x999999, 0xaaaaaa, 0xbbbbbb, 0xcccccc, 0xdddddd, 0xeeeeee, 0xffffff
    ];

    var status as String = "";

    function hasFrame() as Boolean {
        return pending != null || directFrame != null || showBitmap;
    }

    function reset() as Void {
        pending = null;
        directFrame = null;
        bitmap = null;
        showBitmap = false;
        status = "";
    }

    function receive(payload as Object?) as Boolean {
        var receivedAt = System.getTimer();
        var header = null;
        if (payload instanceof String) {
            header = payload;
        } else if (payload instanceof Array && payload.size() > 0) {
            header = payload[0];
        }
        if (!(header instanceof String) || header.length() < PREFIX.length() ||
            !PREFIX.equals(header.substring(0, PREFIX.length()))) {
            return false;
        }
        if (header.length() < HEADER_LENGTH || !":".equals(header.substring(19, 20))) {
            return true;
        }
        var id = header.substring(8, 16) as String;
        System.println("preview receive id=" + id);
        var side = header.substring(16, 18);
        var renderer = header.substring(18, 19);
        if ((!"32".equals(side) && !"64".equals(side)) ||
            (!"b".equals(renderer) && !"d".equals(renderer))) {
            reply(id, "invalid", "");
            return true;
        }
        if (pending != null) {
            reply(id, "busy", "");
            return true;
        }
        var size = "32".equals(side) ? 32 : 64;
        var receivedUsed = System.getSystemStats().usedMemory;
        var bytes = decode(payload, size * size / 2);
        if (bytes == null) {
            reply(id, "invalid", "");
            return true;
        }
        pending = new PreviewFrame(id, size, "b".equals(renderer), bytes, receivedAt, receivedUsed);
        WatchUi.requestUpdate();
        return true;
    }

    private function decode(payload as Object?, packedSize as Number) as ByteArray? {
        if (payload instanceof String) {
            return decodePreviewPixels(payload, HEADER_LENGTH, packedSize);
        } else if (payload instanceof Array && payload.size() == 1 + packedSize / 4) {
            var bytes = []b;
            for (var index = 0; index < packedSize; index += 4) {
                var word = payload[1 + index / 4];
                if (!(word instanceof Number)) {
                    return null;
                }
                bytes.add((word >> 24) & 255);
                bytes.add((word >> 16) & 255);
                bytes.add((word >> 8) & 255);
                bytes.add(word & 255);
            }
            return bytes;
        }
        return null;
    }

    function draw(dc as Graphics.Dc, x as Number, y as Number) as Void {
        var frame = pending;
        if (frame == null) {
            var last = directFrame;
            var cached = bitmap;
            if (showBitmap && cached != null) {
                dc.drawBitmap(x, y, cached);
            } else if (last != null) {
                paint(dc, x, y, last);
            }
            return;
        }
        pending = null;
        var started = System.getTimer();
        var graphics = "direct";
        if (frame.buffered) {
            try {
                var buffer = bitmap;
                graphics = "reused";
                if (buffer == null) {
                    var reference = Graphics.createBufferedBitmap({
                        :width => DISPLAY_SIZE, :height => DISPLAY_SIZE, :palette => grays
                    });
                    buffer = reference.get() as Graphics.BufferedBitmap?;
                    if (buffer == null) {
                        reply(frame.id, "graphics_unavailable", "");
                        return;
                    }
                    bitmap = buffer;
                    graphics = "allocated";
                }
                paint(buffer.getDc(), 0, 0, frame);
                dc.drawBitmap(x, y, buffer);
            } catch (error instanceof Graphics.OutOfGraphicsMemoryException) {
                reply(frame.id, "graphics_oom", "");
                return;
            } catch (error instanceof Graphics.InvalidPaletteException) {
                reply(frame.id, "graphics_palette", "");
                return;
            }
        } else {
            paint(dc, x, y, frame);
        }
        var doneAt = System.getTimer();
        showBitmap = frame.buffered;
        directFrame = frame.buffered ? null : frame;
        status = frame.size + " px · " + (doneAt - started) + " ms";
        var stats = System.getSystemStats();
        reply(frame.id, "rendered", "checksum=" + frame.checksum + " decode_ms=" + frame.decodeMs
            + " draw_ms=" + (doneAt - started) + " watch_elapsed_ms=" + (doneAt - frame.receivedAt)
            + " used_rx_b=" + frame.receivedUsed + " used_decoded_b=" + frame.decodedUsed
            + " used_draw_b=" + stats.usedMemory + " app_total_b=" + stats.totalMemory
            + " graphics=" + graphics);
    }

    private function paint(dc as Graphics.Dc, x as Number, y as Number, frame as PreviewFrame) as Void {
        var scale = DISPLAY_SIZE / frame.size;
        var index = 0;
        for (var row = 0; row < frame.size; row++) {
            for (var column = 0; column < frame.size; column += 2) {
                var packed = frame.pixels[index];
                index++;
                var px = x + column * scale;
                var py = y + row * scale;
                dc.setColor(grays[packed >> 4], Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(px, py, scale, scale);
                dc.setColor(grays[packed & 15], Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(px + scale, py, scale, scale);
            }
        }
    }

    private function reply(id as String, status as String, metrics as String) as Void {
        System.println("preview id=" + id + " status=" + status + " " + metrics);
        Communications.transmit(REPLY + id + ":" + status + ":" + metrics, null,
            new Communications.ConnectionListener());
    }
}

function decodePreviewPixels(payload as String, offset as Number, packedSize as Number) as ByteArray? {
    if (payload.length() != offset + 4 * ((packedSize + 2) / 3)) {
        return null;
    }
    try {
        var bytes = StringUtil.convertEncodedString(payload.substring(offset, null) as String, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_BASE64,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        });
        if (bytes instanceof ByteArray && bytes.size() == packedSize) {
            return bytes;
        }
    } catch (error instanceof Lang.Exception) {
        System.println("preview decode failed: " + error.getErrorMessage());
    }
    return null;
}
