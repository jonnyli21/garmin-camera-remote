# Wi-Fi snapshot and foreground test

The debug **Snapshot** action fetches one new 64-pixel Preview Frame within Garmin sync. When the camera view returns, it displays **Snapshot** beneath the frame. Tapping the frame returns to the Bluetooth preview controls. Android uses the same CameraX viewport and two-bit encoding as Bluetooth preview. Only **Shutter** saves a Photograph.

The snapshot listener uses HTTPS on port 18766. The original HTTP probe on port 18765 serves synthetic frames. A snapshot session lasts two minutes and serves one frame. It closes when disabled, when Android leaves the foreground, or when the session expires. Start a fresh session for each successful snapshot.

## Physical snapshot

1. Install the Android debug APK and the Venu 2 debug PRG using the [deployment instructions](../README.md). Pair the watch through Garmin Connect, then open **Camera Remote** on both devices. Prepare watch and Android logging using the [probe logging instructions](wifi-preview-probe.md#run-the-implemented-single-frame-probe). Retain raw logs locally.
2. Connect both devices to the same Wi-Fi network. Configure local DNS so a hostname resolves to the selected phone interface from the watch. Prepare a password-protected PKCS#12 file with one private key and its certificate chain. The certificate must list that hostname as a DNS subject alternative name and chain to a root trusted by the watch. Load the file onto the phone. Keep the listener on the local network.
3. Hold the phone in portrait and point it at a scene with distinguishable details near each edge. In **Watch diagnostics**, choose **Configure Wi-Fi snapshot**, enter the hostname, select the PKCS#12 file, enter its password, and enable the listener on the chosen interface. Tap **Send snapshot session to watch**. Dismiss Android diagnostics to see the full Phone Viewfinder.
4. On the watch, tap **Snapshot**. Expect Garmin sync, then the **Snapshot** label and an upright image in the ordinary camera view. Reopen **Camera Remote** promptly if Garmin exits it. Check all four edges against the Phone Viewfinder and confirm the phone gallery count is unchanged. The phone should log a snapshot HTTP 200 and the watch should log sync entry, a verified checksum and a render with the same request ID. Repeat separately in landscape after starting a fresh session. The expected dimensions are approximately 48 × 64 in portrait and 64 × 48 in landscape.
5. Try cancelling Garmin sync, disabling the listener before the request, and letting a session expire. Expect a cancelled or failed attempt with no replacement image. Enable and send a fresh session, then confirm a successful snapshot.

## Physical foreground gate

1. With Android and the Venu 2 still paired, start the synthetic listener in **Watch diagnostics** on the chosen interface and send its Wi-Fi address. Keep diagnostics open on the phone for the duration. Before any Garmin sync, open **Wi-Fi test → Cold 2 min** on the watch. The run takes place in the camera view beside **Shutter**. An available path shows a changing patch and rising frame count. Leave it running until the summary even if requests fail.
2. If the cold run fails, choose **Wi-Fi test → Sync + 2 min**. This action runs one Garmin sync, verifies one synthetic frame there, and starts the two-minute trial when the normal camera view returns. Reopen **Camera Remote** promptly if needed. Observe whether frames continue through the full run without another sync screen. **Stop test** cancels a trial.
3. A timing candidate needs three completed runs on the same setup. In each, match the phone's HTTP 200 and watch's final rendered request ID locally. Check that the final draw was at or after 118 seconds, the median rendered interval was at most 2,000 ms, and the 95th percentile was at most 3,000 ms. The watch prints a summary with these measurements and replays its latest summary when you reopen **Wi-Fi test**. For a sync-assisted setup use one initial sync per trial.
4. Repeat separately with phone Bluetooth disabled after provisioning. Restart the Android synthetic listener on the same interface if changing settings paused the app. Match phone and watch evidence to confirm Wi-Fi carried the frames. In a separate run with Bluetooth enabled and **Camera ready** shown, press **Shutter** once. Expect one confirmation and one new Photograph in the gallery.
5. Record the setup, radio state, HTTP outcomes, counts, final render time, interval metrics and shutter result on issue #20. For a failed gate, report the failure codes and when the phone stopped receiving requests. Keep raw request IDs, log filenames, tokens and network addresses out of the report.

## Physical evidence before this implementation

The Venu 2 verified 243 synthetic frames in 30 seconds inside Garmin sync. Earlier foreground tests stopped after five responses at Fast cadence and two draws at the two-second cadence. Those runs establish the prior loss of foreground transfer. The two-minute gate on this build and the physical HTTPS snapshot are pending. [Prior probe results](wifi-preview-probe.md#physical-hotspot-result)

## Virtual foreground result

The Venu 2 simulator drew 76 of 77 requests in a cold run against the Android emulator. The phone returned 77 matching HTTP 200 responses, including the final rendered request. The final draw was at 119.016 s, with a median interval of 1.422 s and a 95th-percentile interval of 2.734 s. One watch shutter press saved one Photograph during the run. The simulator reported Wi-Fi disconnected throughout this test, so the timings cover the app's request and render path. The physical procedure measures the watch's Wi-Fi path.
