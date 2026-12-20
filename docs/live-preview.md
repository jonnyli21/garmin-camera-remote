# Watch Preview Frame

When the watch shows **Camera ready**, tap **Show preview** to start automatic refresh. Tap the frame to pause or resume refresh. The watch retains the last complete frame and marks it **Stale** when paused, after a preview error, when the camera or link becomes unavailable, or six seconds after the last complete frame. The Remote Shutter stays available whenever the camera is ready. A capture pauses requests until the camera is ready again.

The phone shares a CameraX viewport across Preview, ImageAnalysis, and ImageCapture. The watch shows the whole 3:4 portrait or 4:3 landscape frame in a 128 × 128 area. The 64-pixel long edge gives 48 × 64 or 64 × 48 samples, packed at two bits per pixel. A single Base64 message carries the entire frame with 1,024 characters of image data. The [synthetic probe](preview-probe.md) measured about four seconds and one timeout in three trials for a 64 × 64 frame with four bits per pixel.

If a larger request fails to send, returns slowly, or times out, the watch requests smaller full frames for the rest of the watch app session. It also switches after two link expiries during larger requests. The smaller frames use a 32-pixel long edge and 256 Base64 characters of image data for a 24 × 32 or 32 × 24 frame. The old frame stays visible until a complete replacement arrives.

The watch starts requests at least two seconds apart and waits for each complete frame or timeout before asking again. The phone holds one preview while control traffic takes priority and cancels pending preview work when it accepts a capture. A message already submitted to Connect IQ can still finish. The watch discards replies after canceling their request.

With both builds installed, the next request includes the ID of the last rendered frame. If Android is still waiting for that frame's SDK callback, it records `finished=watch_received` and releases it before handling the new request.

## Simulator and emulator results

The Venu 2 simulator (Connect IQ SDK 9.3.1) and Android 16 emulator rendered the first 11 consecutive 48 × 64 portrait frames with no timeout before a shutter press canceled the next request. The complete messages were 1,067–1,068 characters. Completed-frame intervals were 3.0–6.8 seconds with a 4.2-second median across the ten intervals. Drawing took 79–312 ms. This run missed the experimental one-to-two-second refresh target. The ADB tether applied a one-second simulated Bluetooth delay per frame. The earlier 24 × 32 on-demand baseline rendered one frame in 2.8 seconds on the same virtual pair.

| Virtual capture | Phone receipt to CameraX capture start | Phone receipt to gallery publication | Watch press to Saved |
| --- | ---: | ---: | ---: |
| Automatic preview, request in progress | 5.257 s | 19.624 s | 20.485 s |
| Preview paused on the watch | 2.204 s | 7.492 s | 7.750 s |

Each press added one gallery photograph. The active trial took 12.735 seconds longer to confirm, with 12.132 seconds of that difference inside the phone's receipt-to-gallery interval. These are single samples from ADB tethering. Compare several trials on the physical pair to measure the effect on exposure and confirmation over Bluetooth.

Pausing delivery in Android diagnostics left **Camera ready**, **Shutter**, and the last complete frame visible with **Stale**. A press during the interruption added one gallery photograph and confirmed **Saved** in 11.203 seconds. Resuming delivery cleared **Stale** and restarted automatic draws.

In the recovery check, the emulator stopped delivering 48 × 64 frames after the first two. The previous watch build timed out repeatedly and stayed **Stale** with the camera ready. The updated build timed out once, switched to 24 × 32, and rendered its next two requests in 1.09 and 0.98 seconds. The fault test exercised recovery from missing larger frames. The cause of the stall on the physical pair remains open.

## Physical Venu 2 and Android acceptance

1. Pair the Venu 2 through Garmin Connect. Install both builds using the [deployment commands](../README.md). Open **Camera Remote** on both devices, grant camera and any gallery permissions, and keep the Phone Viewfinder visible. Leave Bluetooth on, disable Wi-Fi on both devices and mobile data on the phone, and wait for **Camera ready**.
2. Put four high-contrast markers near the top, right, bottom, and left edges of the Phone Viewfinder. Tap **Show preview** once, then move one marker and watch for several automatic updates. Expect all four edges to stay visible and in the same orientation as the Phone Viewfinder and saved photograph. Repeat in portrait and both landscape orientations.
3. On Android, open **Watch diagnostics** and tap **Pause preview delivery**. Expect the watch to keep its last frame, show **Stale** within about six seconds of the last update, and keep **Camera ready** and **Shutter** available. Press **Shutter** and wait for **Saved**. Expect one new gallery photograph. Tap **Resume preview delivery**, move the phone, and check that refresh resumes and clears **Stale** without reopening either app. Allow up to 20 seconds for a pending request to expire and retry. A coarser frame with the same framing is expected after a timeout.
4. Compare five captures while preview is active with five while paused from the watch. Wait for **Camera ready** before each press. Expect one new photograph and **Saved** for each accepted press. Use the [shutter timing procedure](remote-shutter.md#timing) and the [watch logging setup](preview-probe.md#physical-venu-2-and-galaxy-s22-test). Compare the change in press-to-exposure and press-to-**Saved**, and use consecutive `render_at_ms` values to calculate completed-frame intervals. Report the timings and whether the four edges were usable on [issue #10](https://github.com/jonnyli21/garmin-camera-remote/issues/10).

For intermittent **Stale**, record two minutes with preview off, then two minutes with preview active under the same conditions. Match watch `status=requested` and `status=rendered` lines to Android `event=request_received`, `event=request_skipped`, or `finished` lines by preview ID. Match heartbeat IDs across both logs to see where control traffic slowed. Android's ACK log omits the shutter offer ID. Check whether each stale period follows `link_expired`, a skipped preview request, or a request that never reached Android's handler.
