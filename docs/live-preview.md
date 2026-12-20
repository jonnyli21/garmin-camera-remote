# Watch Preview Frame

When the watch shows **Camera ready**, tap **Show preview** to start automatic refresh. Tap the frame to pause or resume refresh. The watch retains the last complete frame and marks it **Stale** when paused, after a preview error, when the camera or link becomes unavailable, or when too much time passes between frames. The Remote Shutter stays available whenever the camera is ready. A capture pauses requests until the camera is ready again.

The phone shares a CameraX viewport across Preview, ImageAnalysis, and ImageCapture. The watch shows the whole 3:4 portrait or 4:3 landscape frame in a 128 × 128 area. The 64-pixel long edge gives 48 × 64 or 64 × 48 samples, packed at two bits per pixel. A single Base64 message carries the entire frame with 1,024 characters of image data. The [synthetic probe](preview-probe.md) measured about four seconds and one timeout in three trials for a 64 × 64 frame with four bits per pixel.

Open **Watch preview settings** on Android to pick a size and minimum interval for automatic preview. The choices are saved on the phone and sent to the watch on the next acknowledged heartbeat.

| Setting | Options |
| --- | --- |
| Preview frame size | **64 px long edge** (default), 48 × 64 portrait or 64 × 48 landscape. The physical pair acknowledged all 18 frames in the [automatic preview test](https://github.com/jonnyli21/garmin-camera-remote/issues/10#issuecomment-7886222904), with a 4.8-second median interval. **32 px long edge**, 24 × 32 portrait or 32 × 24 landscape, sends 256 Base64 characters of image data. This size rendered in the virtual pair's on-demand and recovery trials. |
| Minimum refresh interval | **2 seconds** (default), the minimum between requests in the measured automatic preview. **8 seconds** gives the link more time for heartbeats and creates longer gaps between frames. Complete-frame delivery also depends on the link and capture activity. The watch marks a frame stale after six seconds with the default interval and after 14 seconds with the slower interval. |

Both sizes show the same Phone Viewfinder composition. The watch keeps the last complete frame visible until a complete replacement arrives, and marks it **Stale** while applying a size change. It waits for each complete frame or timeout before asking again. The phone holds one preview while control traffic takes priority and cancels pending preview work when it accepts a capture. A message already submitted to Connect IQ can still finish. The watch discards replies after canceling their request.

With both builds installed, each ready heartbeat allows one preview request. Android defers its periodic heartbeat while the frame is in flight. Once the watch renders the frame, its receipt ends the transfer and Android starts the next heartbeat. A lost receipt releases the transfer after the phone's five-second timeout. The next request also carries the last rendered ID, and the shutter can still preempt a preview.

## Simulator and emulator results

The preset check used the Venu 2 simulator and Android 16 emulator over ADB. The watch rendered 48 × 64 portrait frames with both minimum intervals, then switched to 24 × 32 while automatic preview was running at the 8-second setting. The window, checkerboard display, and floor kept their positions in the Phone Viewfinder, both watch frame sizes, and the saved photograph. Requests in the sampled 48 × 64 slow run were 8.0–8.5 seconds apart. The first 24 × 32 request started 8.0 seconds after the last 48 × 64 request, and the next was another 8.0 seconds later.

At 32 pixels and 8 seconds, pausing delivery left the last frame visible as **Stale** with **Camera ready** and **Shutter** still available. One press during active preview and one during the interruption each published a photograph. Android measured request receipt to capture start at 2.628 seconds with preview active and 1.601 seconds with delivery paused. These are single emulator samples. The new presets still need Bluetooth measurements on the physical pair.

### Earlier fixed-size baseline

The Venu 2 simulator (Connect IQ SDK 9.3.1) and Android 16 emulator rendered the first 11 consecutive 48 × 64 portrait frames with no timeout before a shutter press canceled the next request. The complete messages were 1,067–1,068 characters. Completed-frame intervals were 3.0–6.8 seconds with a 4.2-second median across the ten intervals. Drawing took 79–312 ms. This run missed the experimental one-to-two-second refresh target. The ADB tether applied a one-second simulated Bluetooth delay per frame. The earlier 24 × 32 on-demand baseline rendered one frame in 2.8 seconds on the same virtual pair.

| Virtual capture | Phone receipt to CameraX capture start | Phone receipt to gallery publication | Watch press to Saved |
| --- | ---: | ---: | ---: |
| Automatic preview, request in progress | 5.257 s | 19.624 s | 20.485 s |
| Preview paused on the watch | 2.204 s | 7.492 s | 7.750 s |

Each press added one gallery photograph. The active trial took 12.735 seconds longer to confirm, with 12.132 seconds of that difference inside the phone's receipt-to-gallery interval. These are single samples from ADB tethering. Compare several trials on the physical pair to measure the effect on exposure and confirmation over Bluetooth.

Pausing delivery in Android diagnostics left **Camera ready**, **Shutter**, and the last complete frame visible with **Stale**. A press during the interruption added one gallery photograph and confirmed **Saved** in 11.203 seconds. Resuming delivery cleared **Stale** and restarted automatic draws.

An earlier recovery check stopped delivering 48 × 64 frames after the first two. The watch build at the time fell back to 24 × 32 and rendered its next two requests in 1.09 and 0.98 seconds. That experiment predates the fixed-size paced preview.

## Physical Venu 2 and Android acceptance

1. Pair the Venu 2 through Garmin Connect. Install both builds using the [deployment commands](../README.md). Open **Camera Remote** on both devices, grant camera and any gallery permissions, and keep the Phone Viewfinder visible. Leave Bluetooth on, disable Wi-Fi on both devices and mobile data on the phone, and wait for **Camera ready**.
2. Put four high-contrast markers near the top, right, bottom, and left edges of the Phone Viewfinder. Tap **Show preview** on the watch. In Android **Watch preview settings**, switch between **64 px long edge** and **32 px long edge** while the watch is updating. Move one marker after each switch. Expect the watch to retain its last frame until a complete replacement arrives with the selected detail and all four edges in the same orientation as the Phone Viewfinder and saved photograph. Repeat in portrait and both landscape orientations.
3. Switch between **2 seconds** and **8 seconds**. Use consecutive watch `request_at_ms` values to check the minimum spacing once the new setting is active, and confirm the last frame stays current between normally paced updates. Reopen Android and check that both selections are retained. For each interval, open **Watch diagnostics** and tap **Pause preview delivery**. Expect the watch to keep its last frame, show **Stale** after about six seconds or 14 seconds respectively, and keep **Camera ready** and **Shutter** available. Press **Shutter** and expect **Saved** and one new gallery photograph. Tap **Resume preview delivery** and check that a new complete frame clears **Stale** without reopening either app.
4. Compare five captures while preview is active with five while paused from the watch. Wait for **Camera ready** before each press. Expect one new photograph and **Saved** for each accepted press. Use the [shutter timing procedure](remote-shutter.md#timing) and the [watch logging setup](preview-probe.md#physical-venu-2-and-galaxy-s22-test). Compare the change in press-to-exposure and press-to-**Saved**, and use consecutive `render_at_ms` values to calculate completed-frame intervals. Record the preset for each run. Report the timings and whether the four edges were usable on [issue #11](https://github.com/jonnyli21/garmin-camera-remote/issues/11).

For intermittent **Stale**, record two minutes with preview off, then two minutes with preview active under the same conditions. Match watch `status=requested` and `status=rendered` lines to Android `event=request_received`, `event=request_skipped`, or `finished` lines by preview ID. Match heartbeat IDs across both logs to see where control traffic slowed. Android's ACK log omits the shutter offer ID. Check whether each stale period follows `link_expired`, a skipped preview request, or a request that never reached Android's handler.
