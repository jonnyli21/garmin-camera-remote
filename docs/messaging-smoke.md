# Companion messaging smoke check

Both apps use Connect IQ messages in the v1 envelope `1:ping:<id>` / `1:pong:<id>`. The responder echoes the request ID. Each initiator measures elapsed time locally from sending the ping to receiving its matching pong. While visible, Android sends periodic probes over the connected transport and acknowledges each matching reply with `1:ack:<id>:<offer>`. The offer is a single-use capture ID when Android can accept a new capture, or `-` while the camera is unready or busy. The watch shows **Link available** after receiving that acknowledgment or a matching pong. It reverts to **Link unavailable** when these responses stop or a manual ping fails.

On Android, open **Watch diagnostics** from the Phone Viewfinder to see the link status and ping controls.

## Simulator pair

1. Start an Android emulator. Deploy the debug APK to it and start the Venu 2 app in the Connect IQ simulator using the [deployment commands](../README.md).
2. In Git Bash, use the Android SDK's ADB. Replace `emulator-5554` if needed.

   ```bash
   adb -s emulator-5554 forward tcp:7381 tcp:7381
   adb -s emulator-5554 shell am force-stop io.github.jonnyli21.cameraremote
   adb -s emulator-5554 shell am start -n io.github.jonnyli21.cameraremote/.MainActivity --ez connectiq_tethered true
   ```

3. In the Connect IQ simulator, choose **adb Connection → Start** (Ctrl+F1). With both apps visible, wait for **Link available**. Tap **Ping phone** in the watch simulator and **Ping watch** on Android. Each initiator should show **Pong** with a round-trip time in milliseconds. When the watch shows **Camera ready**, its top button or **Shutter** should take one photograph on the Android emulator.
4. Go to the Android emulator's Home screen. Keep the watch app open and check that it shows **Link unavailable** within about ten seconds. Press **Ping phone** and verify **No pong**. Bring **Camera Remote** back to the foreground on Android and verify **Link available** and a fresh round trip from each app.
5. After testing, exit the watch app, choose **adb Connection → Release** (Ctrl+F2), and remove the ADB forward with `adb -s emulator-5554 forward --remove tcp:7381`.

The Android launch extra selects the SDK's tethered connection in debug builds. Normal launches use Garmin Connect and the paired device. [Garmin mobile communications guide](https://developer.garmin.com/connect-iq/core-topics/communicating-with-mobile-apps/)

On December 15, 2026, the Venu 2 simulator (Connect IQ SDK 9.3.1) and the Android 16 emulator completed both directions over ADB. Watch touch and top-button round trips were 16 ms each. Android round trips were 79 ms before backgrounding and 61 ms after recovery. The watch showed **Link unavailable** and **No pong** while Android was on Home, then recovered and measured another 16 ms round trip after Android resumed.

## Physical pair

1. Pair the Venu 2 and Galaxy S22+ in Garmin Connect before going offline. Deploy both apps using the [deployment commands](../README.md) and launch **Camera Remote** from the app list on each device. Keep both apps visible.
2. Leave Bluetooth on. Switch Wi-Fi off on the watch and on the phone, and switch mobile data off on the phone. Verify that both apps show **Link available**.
3. On the watch, tap **Ping phone**, wait for **Pong**, and record the milliseconds displayed. Tap the displayed result to repeat the ping five times in total. Then tap **Ping watch** on the phone five times, waiting for and recording each pong. For the phone's measurements, you can also use `adb -s SERIAL logcat -d -s CameraRemoteLink:I`.
4. Turn Bluetooth off on the phone and keep the watch app open. Verify the watch changes to **Link unavailable** within about ten seconds and that a manual ping shows **No pong**. Turn Bluetooth back on, leave Wi-Fi and mobile data off, wait for **Link available**, and repeat a ping from each side.
5. Record the results on [issue #4](https://github.com/jonnyli21/garmin-camera-remote/issues/4).

| What to record | Result |
| --- | --- |
| Test date, watch firmware, Android and Garmin Connect versions | |
| Bluetooth on, watch and phone Wi-Fi off, phone mobile data off | |
| Five watch round-trip times in ms | |
| Five phone round-trip times in ms | |
| Time for the watch to show link unavailable | |
| Link recovery and a fresh round trip from each side | |
