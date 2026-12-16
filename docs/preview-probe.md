# Synthetic Preview Frame probe

On Android, open **Watch diagnostics** from the Phone Viewfinder to access the probe controls.

The Android app sends a four-bit grayscale pattern with a 16-step ramp on top, a checkerboard below, and four distinct corner patches. The watch draws it in a 128 × 128 square. The same bytes drive both renderers, with the high nibble representing the left pixel of each pair. The upper-left patch darkens on successive frames in the burst.

| Android control | Image data | What it exercises |
| --- | --- | --- |
| Base64 32 · Direct | 512 packed bytes, 684 Base64 characters, 704 with the header | Baseline using screen rectangles |
| Base64 32 · Bitmap | Same as baseline | Draw into a graphics-pool bitmap, then copy to the screen. The first draw allocates the bitmap and subsequent draws reuse it until the watch app closes. |
| Native 32 · Direct | 512 packed bytes in 128 signed 32-bit integers, plus a 20-character header | Native Connect IQ array with four grayscale bytes per integer |
| Base64 64 · Direct | 2,048 packed bytes, 2,732 Base64 characters, 2,752 with the header | One larger message and four times as many rectangles |
| Base64 32 · Burst ×5 | Five baseline messages submitted without waiting for draw replies | SDK send callbacks, completed draws, timeouts, and the watch's one-frame render queue |

These are application payload sizes. Connect IQ serialization and Bluetooth transport add framing overhead. The watch uses `StringUtil` to decode Base64, `Graphics.Dc` for direct drawing, and `Graphics.createBufferedBitmap` to allocate a reusable surface from the graphics pool. [String conversion](https://developer.garmin.com/connect-iq/api-docs/Toybox/StringUtil.html#convertEncodedString-instance_function) · [Graphics drawing](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics/Dc.html) · [Buffered bitmap allocation](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics.html#createBufferedBitmap-instance_function)

## Physical Venu 2 and Galaxy S22+ test

1. Deploy both apps to the physical devices with the [repository commands](../README.md). Open the watch app from its app list after unplugging it. Open the Android app normally, with both apps visible. Record the watch firmware and Garmin Connect version.
2. Leave Bluetooth on, switch Wi-Fi off on both devices, and switch mobile data off on the phone. Wait for **Link available** on both apps. Tap **Ping watch** and **Ping phone** once to establish a baseline. Start capturing Android logs from Git Bash, replacing `SERIAL` with the Galaxy S22+ ADB serial.

   ```bash
   adb -s SERIAL logcat -T 1 -v brief -s CameraRemotePreview:I CameraRemoteLink:I > preview-physical.log
   ```

3. Tap **Base64 32 · Direct** five times, allowing each attempt to finish. Check that the watch shows the horizontal ramp above the checkerboard and that all four corner patches are present. Take a picture of the watch showing the pattern. A completed attempt shows **1/1 rendered** on Android.
4. Repeat with **Native 32 · Direct** and **Base64 32 · Bitmap**. For bitmap, record both the first allocation and later reuse. Reopen the watch app between groups to compare memory before and after allocating the bitmap.
5. Run **Base64 32 · Burst ×5** three times. Wait for the final count each time, allowing up to 15 seconds. Try **Ping watch** during one burst and again after it completes. Record failures by status and attempt ID, including any `busy` replies from the watch and any `timeout` or SDK error from Android.
6. Try **Base64 64 · Direct** last. If a trial fails, try **Ping watch** and retry **Base64 32 · Direct** once the link is available. If a timeout is repeatable and you can access the watch's USB filesystem, enable watch diagnostics by creating an empty `GARMIN/APPS/LOGS/CameraRemote.TXT` before rerunning. Use the same base name as the installed PRG. Copy the file afterward and match `preview receive` and `preview id=… status=…` lines to Android's IDs. An Android timeout alone leaves watch receipt and draw ambiguous. [Garmin device logging](https://developer.garmin.com/connect-iq/core-topics/debugging/#basic-debugging)
7. Stop the log capture with Ctrl+C. Save the logs, the picture, and the radio settings with the results for [issue #5](https://github.com/jonnyli21/garmin-camera-remote/issues/5).

## Reading the results

- Each `send` line records the trial and payload shape. An SDK `SUCCESS` records the SDK's send status. A `rendered` reply with a matching packed-byte sum counts as one completed delivery. Use the visual pattern to check pixel order. `busy` means the watch already had one frame waiting for a screen update. `timeout` means Android saw no terminal result within the 15-second trial window.
- `phone_elapsed_ms` includes the Android SDK queue, transport in both directions, and watch processing. `watch_elapsed_ms` goes from the watch message callback through the draw calls. `decode_ms` includes parsing, receipt logging, and checksum calculation. `draw_ms` includes drawing and, for the bitmap case, its first allocation or reuse and the screen copy. These timings end at the platform draw calls and do not measure display scan-out.
- `used_rx_b`, `used_decoded_b`, and `used_draw_b` are app memory snapshots at receive, after decode, and after draw. Allocations can be freed between samples, so use them as snapshots. Graphics memory is tracked here through allocation, reuse and failure status. The app memory snapshots give no free-byte count for the graphics pool. [System memory statistics](https://developer.garmin.com/connect-iq/api-docs/Toybox/System/Stats.html)

## Simulator reproduction

Use the [tethered Android and Venu 2 simulator setup](messaging-smoke.md#simulator-pair). With both apps reporting **Link available**, run the trials above. Use the same logcat command with the emulator serial. The simulator uses ADB and host rendering.

## Simulator results

On December 15, 2026, the Android 16 emulator and Venu 2 simulator (Connect IQ SDK 9.3.1, Venu 2 API 5.0.0) produced the following samples over ADB. The screenshot shows the 32 × 32 pattern and a successful watch-initiated ping. [Simulator screenshot](preview-probe-simulator.png) · [Android log excerpt](preview-probe-simulator.txt)

| Trial | Rendered / sent | ADB output bytes per send | Phone elapsed (ms) | Watch draw (ms) | Watch app memory after draw (bytes) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Base64 32, direct | 2/2 | 728 | 1,045–1,061 | 16–31 | 12,952–13,000 |
| Native 32, direct | 2/2 | 689 | 1,052–1,066 | 16–31 | 12,952–13,008 |
| Base64 32, bitmap allocation | 2/2 | 728 | 1,056–1,086 | 32–47 | 13,552–13,608 |
| Base64 32, bitmap reuse | 2/2 | 728 | 1,056–1,065 | 31–47 | 13,096–13,152 |
| Base64 32, two bursts | 10/10 | 728 | 1,043–1,061 for the first, 5,062–5,065 for the fifth | 0–31 | 13,000–13,152 |
| Base64 64, direct | 2/3 | 2,776 | 4,083 and 4,089. One timeout at 15,000. | 47–62 | 14,688 |

The Android SDK logged artificial delays of around one second per 32 × 32 send and four seconds for the 64 × 64 send. Each burst drained at roughly one frame per second with no watch queue rejections. A 0 ms sample falls within the simulator timer's resolution. Native saved 39 ADB output bytes and used about 730 more app bytes at message receipt than Base64 in these samples. Bitmap allocation and reuse both worked. The simulator reported a total watch app memory budget of 781,968 bytes. The drawing API exposed bitmap allocation and reuse, with no free-pool byte counter.

The first 64 × 64 send returned SDK `SUCCESS` after writing 2,776 bytes and timed out. Tethered pings stopped responding, then recovered after a simulator restart. Both subsequent sends of the same size rendered with matching byte sums. The cause of the one stalled session is unresolved. The physical Bluetooth link's payload limit and delivery rate still need measurement.

## Next format experiment

Start with Base64 and direct drawing for the physical baseline. Try a paced 64 × 64 frame split into messages no larger than the successful 32 × 32 message, including the header. Keep one frame in progress, acknowledge chunks before sending the next, and discard incomplete frames on timeout. Compare completed-frame interval and ping latency with the 32 × 32 baseline. The native integer array remains a candidate if measurements on the physical link show a worthwhile reduction in delivery time or overhead.
