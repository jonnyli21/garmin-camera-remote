# Remote Shutter validation

## Physical Venu 2 and Android phone

1. Pair the Venu 2 and phone in Garmin Connect. Follow the [build and deployment instructions](../README.md) to install the Android debug APK with `bash scripts/android-deploy.sh deploy --serial SERIAL` and sideload the signed PRG with `bash scripts/watch-deploy.sh watch`. Replace `SERIAL` with the phone's ADB serial. Open **Camera Remote** on both devices, grant camera permission, and leave the Phone Viewfinder visible. On Android 8 or 9, also grant **Allow saving to the gallery**.
2. Leave Bluetooth on. Switch Wi-Fi off on both devices and mobile data off on the phone. The watch should show **Link available** and **Camera ready**, with **Shutter** enabled.
3. Tap **Shutter**, then repeat with the watch's top button after **Camera ready** returns. Each press should show **Taking photo…**, publish one JPEG in the phone gallery, and then show **Saved**. Open the gallery and record the saved image dimensions. On Android 10 and later the JPEGs are in `DCIM/Camera Remote`.
4. On another capture, press the top button repeatedly while **Taking photo…** is displayed. The gallery should contain one new JPEG for that accepted press.
5. Press Home on the phone or lock it. The watch should disable **Shutter** as the link expires, within about eight seconds of the last response. Press the top button while it is disabled, then reopen the Phone Viewfinder. Wait for **Camera ready** and check that the gallery count stays the same until a fresh press.
6. Run the three [disconnect scenarios](#capture-recovery) with the phone app still visible.
7. Try locking the phone immediately after a fresh press to interrupt the camera during capture. Unlock and reopen the Phone Viewfinder so the watch can retrieve the outcome. If the camera aborts a capture Android accepted, verify **Failed** and check that no JPEG was added. A capture that saved before the interruption should show **Saved** and add one JPEG.

## Capture recovery

The Android debug build lets you simulate a ten-second interruption in companion messaging while the camera remains open. Run these checks on the physical pair after installing both apps and waiting for **Camera ready**. The same controls work with the [simulator pair](messaging-smoke.md#simulator-pair).

1. On Android, open **Watch diagnostics**. Choose a disconnect point from the table, tap **Close**, then press **Shutter** once on the watch.
2. Keep both apps open. Wait for the watch to reconnect and report a result. Compare the number of new JPEGs in `DCIM/Camera Remote` with the table. Return to the Phone Viewfinder and wait for **Camera ready** between rows.
3. After **Before acceptance**, take a fresh shot. Confirm **Saved** and exactly one new JPEG from the fresh press.
4. To check **Check phone**, repeat **After gallery save**. When the phone log shows `test_link_lost point=AFTER_SAVE`, force-stop and reopen the Android app, leaving the watch app open. The JPEG should still be in the gallery. The restarted companion has lost its in-memory outcome, so the watch should report **Check phone**. With USB debugging, run these two commands in a second terminal. On the simulator pair, use the tethered launch command from the messaging guide for the second command.

   ```powershell
   adb -s SERIAL shell am force-stop io.github.jonnyli21.cameraremote
   adb -s SERIAL shell am start -n io.github.jonnyli21.cameraremote/.MainActivity
   ```

5. To check the actual Bluetooth connection, press **Shutter** and switch Bluetooth off on the phone as soon as the watch shows **Taking photo…**. Keep the companion open. Wait for **Link unavailable** on the watch, then turn Bluetooth back on. Check the phone log for `accepted` and `gallery_published=true`. If those entries fall on either side of the disconnect, the watch should recover **Saved** and the gallery should contain exactly one new JPEG. If the watch already showed **Saved** before Bluetooth went off, repeat the check. The controls above simulate message loss and leave the Bluetooth radio on.

| Disconnect point | Watch result | New JPEGs from that press |
| --- | --- | --- |
| **Before acceptance** | **Failed** after reconnect | 0 |
| **After acceptance** | **Saved** after reconnect if the camera saves successfully | 1 |
| **After gallery save** | **Saved** after reconnect | 1 |

For logs, connect the watch over USB before the run and use `./scripts/debug-watch.ps1 -Action Prepare` in PowerShell. Unplug the watch and reopen the app. In another PowerShell window, use `./scripts/debug-phone.ps1 -Serial SERIAL` with the phone's USB debugging serial. After the run, reconnect the watch over USB and run `./scripts/debug-watch.ps1 -Action Collect`. Both scripts save under `watch/bin/debug-logs`. Match the request ID across the two logs.

- **Before acceptance** shows `offer_expired`, then `status_received` and `outcome=failed` on Android.
- **After acceptance** and **After gallery save** show one `accepted` and one `gallery_published=true`. The outage appears as `test_link_lost`, and the matching watch `status_requested` and Android `status_received` show recovery. The watch ends with `outcome_received outcome=saved`.

## Timing

Run five captures with the Countdown off. Put a running millisecond timer in the phone's viewfinder and record both the timer and the user's watch press with a separate high-frame-rate camera. Read the timer at the press in the video and in the saved JPEG. The difference estimates press-to-exposure. Record the video time from the press until **Saved** separately. If possible, keep the same timer and recording setup for all five samples.

For diagnostic timings, collect Android logs with `adb -s SERIAL logcat -T 1 -v brief -s RemoteShutter:I`. The CameraX capture-start callback measures time from phone receipt and the gallery entry measures publication. To read watch timings, create an empty `GARMIN/APPS/LOGS/CameraRemote.TXT` before the run, using the installed PRG's base name. After the run, copy the file and match the request IDs to Android's logs. The watch's `press_to_saved_ms` measures receipt of the matching confirmation. [Garmin device logging](https://developer.garmin.com/connect-iq/core-topics/debugging/#basic-debugging)

Record the runs, firmware and app versions, photograph dimensions, and the number of exposures under 1,000 ms on [issue #7](https://github.com/jonnyli21/garmin-camera-remote/issues/7).

| Run | JPEG dimensions | Press to exposure (ms) | Press to Saved (ms) |
| --- | --- | ---: | ---: |
| 1 | | | |
| 2 | | | |
| 3 | | | |
| 4 | | | |
| 5 | | | |

## Simulator results

On December 20, 2026, the Venu 2 simulator and Android 16 emulator exercised capture recovery over ADB tethering. A loss before acceptance yielded **Failed** and no gallery entry. The next fresh press saved one JPEG. A loss after acceptance left the capture running, and Android published one JPEG while messages were blocked. A loss after gallery publication suppressed the original confirmation. In both cases the watch queried the same request, showed **Saved**, and the gallery had one matching JPEG. Restarting Android after gallery publication yielded **Check phone** with the published JPEG still present.

A separate simulator run redelivered the expired shutter request after reconnect, before querying its status. Android rejected that request and added no JPEG.

On December 16, 2026, the Venu 2 simulator (Connect IQ SDK 9.3.1) and Android 16 emulator produced 1280 × 960 JPEGs. Both MediaStore entries showed `is_pending=0` when checked. A five-tap burst with the same request replayed during capture and after confirmation added one JPEG.

Backgrounding the Android app disabled the watch shutter. A press while disabled added no gallery entry, and camera readiness returned after reopening the app. A test build using a MediaStore destination rejected by Android showed **Failed** on the watch and added no gallery entry. When the tether was disconnected after another capture started, Android published one JPEG while disconnected and the watch recovered **Saved** after reconnecting.

| Virtual run | Phone receipt to CameraX capture-start callback | Phone receipt to gallery publication | Watch press to Saved |
| --- | ---: | ---: | ---: |
| Single tap | 1,540 ms | 9,223 ms | 10,031 ms |
| Five taps and request replay | 1,906 ms | 9,206 ms | 9,766 ms |

The virtual runs used ADB tethering. The under-1,000 ms press-to-exposure target and offline Bluetooth behavior still need measurement on the physical pair.
