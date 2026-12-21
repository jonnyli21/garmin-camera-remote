# Wi-Fi snapshot and foreground test

The debug **Snapshot** action fetches one new 64-pixel Preview Frame within Garmin sync. When the camera view returns, it displays **Snapshot** beneath the frame. Tapping the frame returns to the Bluetooth preview controls. Android uses the same CameraX viewport and two-bit encoding as Bluetooth preview. Only **Shutter** saves a Photograph.

The snapshot listener uses HTTPS on port 18766. The original HTTP probe on port 18765 serves synthetic frames. A snapshot session lasts two minutes and serves one frame. It closes when disabled, when Android leaves the foreground, or when the session expires. Start a fresh session for each successful snapshot.

**Save Wi-Fi camera settings** or enabling a session keeps the hostname, certificate selection, PKCS#12 password and optional GoIP settings across Android app restarts. Keep the selected certificate file on the phone. For a dedicated `.goip.de` hostname, enable **Update GoIP when enabling Wi-Fi camera** and enter its Routerliste credentials. When you select a phone interface and enable a session, the app checks DNS and updates GoIP if its IPv4 record differs. The listener starts after DNS matches the selected address. An update needs Internet access from the phone and may take about a minute. [GoIP update API](https://www.goip.de/update-url.html)

## Issue the certificate from a Linux server

Use a dedicated DNS name under a domain you control. The Linux server can issue the certificate while the local DNS name points to the Android phone. DNS validation uses the DNS provider for the domain. The server needs outbound access to the DNS provider and Let's Encrypt. [DNS-01 validation](https://letsencrypt.org/docs/challenge-types/#dns-01-challenge)

1. Install Certbot, its DNS plugin for your DNS provider, OpenSSL and `flock` on the Linux server. Choose the plugin for the service that hosts your public DNS records. The Cloudflare example uses a zone-scoped token in the credentials file as `dns_cloudflare_api_token = YOUR_TOKEN`. Set the file mode to `600`. [Certbot DNS plugins](https://eff-certbot.readthedocs.io/en/stable/using.html#dns-plugins) · [Cloudflare credentials](https://certbot-dns-cloudflare.readthedocs.io/en/stable/#credentials)
2. Reserve the phone's Wi-Fi IPv4 address in your router. Set `PHONE_IPV4` to that reserved address and run the [setup script](../scripts/setup-wifi-snapshot.sh) on the Linux server. This example uses Cloudflare. Substitute your hostname, email, plugin and plugin options.

   ```bash
   bash scripts/setup-wifi-snapshot.sh camera-test.example.net "$PHONE_IPV4" \
     you@example.net dns-cloudflare \
     --dns-cloudflare-credentials "$HOME/.secrets/certbot-cloudflare.ini"
   ```

   The command accepts the Let's Encrypt subscriber agreement for the email you provide. [Let's Encrypt subscriber agreement](https://letsencrypt.org/repository/)

3. Use the generated `camera-snapshot.dnsmasq.conf` if dnsmasq supplies DNS to your Wi-Fi clients. For other DNS servers or routers, add a local IPv4 A record with the hostname and the phone address from that file. Apply the DNS change using your router or resolver's instructions.
4. Transfer `camera-snapshot.p12` to the phone privately. Use the hostname from the command and the password from `camera-snapshot.password` in Android diagnostics. The script prints the file paths. It stores its Certbot state and exports under `${XDG_DATA_HOME:-$HOME/.local/share}/garmin-camera-snapshot/<hostname>/`. Run the same command again when the certificate is due for renewal, then replace the bundle selected in Android. The export keeps the same password.

For HTTP-01 validation, configure the Linux server to serve `/.well-known/acme-challenge/` for the camera hostname on public port 80. Temporarily point the camera hostname's public DNS at that server. While it resolves there, run the script with `webroot` and the writable document root that serves that path. Use the current phone hotspot gateway for `PHONE_IPV4`. After issuance, point the camera hostname back at the hotspot address. Repeat the DNS switch for renewal. [Let's Encrypt HTTP-01](https://letsencrypt.org/docs/challenge-types/#http-01-challenge) · [Certbot webroot](https://eff-certbot.readthedocs.io/en/stable/using.html#webroot)

```bash
bash scripts/setup-wifi-snapshot.sh camera-test.example.net "$PHONE_IPV4" \
  you@example.net webroot "$WEBROOT"
```

## Physical snapshot

1. Install the Android debug APK and the Venu 2 debug PRG using the [deployment instructions](../README.md). Pair the watch through Garmin Connect, then open **Camera Remote** on both devices. Prepare watch and Android logging using the [probe logging instructions](wifi-preview-probe.md#run-the-implemented-single-frame-probe). Retain raw logs locally.
2. Connect both devices to the same Wi-Fi network. Configure local DNS so a hostname resolves to the selected phone interface from the watch. Prepare a password-protected PKCS#12 file with one private key and its certificate chain. The certificate must list that hostname as a DNS subject alternative name and chain to a root trusted by the watch. Load the file onto the phone. Keep the listener on the local network.
3. Hold the phone in portrait and point it at a scene with distinguishable details near each edge. In **Watch diagnostics**, choose **Configure Wi-Fi camera**, enter the hostname, select the PKCS#12 file, enter its password, and enable the snapshot listener on the chosen interface. Tap **Send snapshot session to watch**. Dismiss Android diagnostics to see the full Phone Viewfinder.
4. On the watch, tap **Snapshot**. Expect Garmin sync, then the **Snapshot** label and an upright image in the ordinary camera view. Reopen **Camera Remote** promptly if Garmin exits it. Check all four edges against the Phone Viewfinder and confirm the phone gallery count is unchanged. The phone should log a snapshot HTTP 200 and the watch should log sync entry, a verified checksum and a render with the same request ID. Repeat separately in landscape after starting a fresh session. The expected dimensions are approximately 48 × 64 in portrait and 64 × 48 in landscape.
5. Try cancelling Garmin sync, disabling the listener before the request, and letting a session expire. Expect a cancelled or failed attempt with no replacement image. Enable and send a fresh session, then confirm a successful snapshot.

## Experimental live Wi-Fi preview

1. Install both debug builds, pair through Garmin Connect, and complete the HTTPS setup above. In **Watch diagnostics**, choose **Enable experimental Wi-Fi preview** for the selected interface and tap **Send preview session to watch**. The session lasts up to five minutes. Close diagnostics and keep the Phone Viewfinder open.
2. In the regular watch camera view, tap **Show Wi-Fi preview**. This starts a foreground request without opening Garmin sync. If the network carries the requests, the watch displays a live, full-frame preview. Compare all four edges with the Phone Viewfinder using both the 32- and 64-pixel presets. Repeat in landscape with a fresh session after rotating the phone. For a two-minute trial, record Android `preview` HTTP 200 responses and match the last request ID with the watch render log.
3. Tap the frame to pause, then tap it again to resume. Press **Shutter** once during live preview with Bluetooth enabled. Expect the camera requests to pause until the capture resolves, **Saved** to appear on the watch, and exactly one new Photograph in the gallery.
4. Disable the access point during live preview. Expect a Wi-Fi error and the last complete frame marked **Stale**. To recover, restore the network, enable and send a fresh session if the existing one ended, then tap the preview again. Repeat with the Android listener disabled or the five-minute session expired. The watch stays in Wi-Fi mode until you leave the camera view.
5. Relaunch the watch app without sending a Wi-Fi session. With Bluetooth on and both Wi-Fi radios and phone mobile data off, verify **Show preview** and **Shutter** work through the paired link. Confirm another accepted press shows **Saved** and adds exactly one Photograph.

The physical foreground gate below failed on the tested hotspot. The experimental mode enables a real-frame trial on another setup. Use a separate run with phone Bluetooth disabled after provisioning to establish whether the Venu 2 is using its own Wi-Fi. Connect IQ selects the transport for its web requests. [Garmin Communications API](https://developer.garmin.com/connect-iq/api-docs/Toybox/Communications.html#makeWebRequest-instance_function)

## Physical foreground gate

1. With Android and the Venu 2 still paired, start the synthetic listener in **Watch diagnostics** on the chosen interface and send its Wi-Fi address. Keep diagnostics open on the phone for the duration. Before any Garmin sync, open **Wi-Fi test → Cold 2 min** on the watch. The run takes place in the camera view beside **Shutter**. An available path shows a changing patch and rising frame count. Leave it running until the summary even if requests fail.
2. If the cold run fails, choose **Wi-Fi test → Sync + 2 min**. This action runs one Garmin sync, verifies one synthetic frame there, and starts the two-minute trial when the normal camera view returns. Reopen **Camera Remote** promptly if needed. Observe whether frames continue through the full run without another sync screen. **Stop test** cancels a trial.
3. A timing candidate needs three completed runs on the same setup. In each, match the phone's HTTP 200 and watch's final rendered request ID locally. Check that the final draw was at or after 118 seconds, the median rendered interval was at most 2,000 ms, and the 95th percentile was at most 3,000 ms. The watch prints a summary with these measurements and replays its latest summary when you reopen **Wi-Fi test**. For a sync-assisted setup use one initial sync per trial.
4. Repeat separately with phone Bluetooth disabled after provisioning. Restart the Android synthetic listener on the same interface if changing settings paused the app. Match phone and watch evidence to confirm Wi-Fi carried the frames. In a separate run with Bluetooth enabled and **Camera ready** shown, press **Shutter** once. Expect one confirmation and one new Photograph in the gallery.
5. Record the setup, radio state, HTTP outcomes, counts, final render time, interval metrics and shutter result on issue #20. For a failed gate, report the failure codes and when the phone stopped receiving requests. Keep raw request IDs, log filenames, tokens and network addresses out of the report.

## Physical evidence before this implementation

The Venu 2 verified 243 synthetic frames in 30 seconds inside Garmin sync. Earlier foreground tests stopped after five responses at Fast cadence and two draws at the two-second cadence. Those runs establish the prior loss of foreground transfer. [Prior probe results](wifi-preview-probe.md#physical-hotspot-result)

## Physical snapshot result

The physical Venu 2 fetched and displayed a real camera frame through Garmin sync on the Android phone's hotspot. The first attempt reached the phone and exhausted its two-second TLS handshake wait. With an eight-second handshake timeout, a subsequent transfer negotiated TLS 1.2 in 5.758 s and returned HTTP 200 for a 48 × 64 frame. That frame was encoded at the darkest shade throughout. A follow-up against a brighter scene produced a visible frame on the watch. The tester confirmed the Snapshot framing in portrait and landscape.

## Physical foreground result

On the phone hotspot, the tester reported that **Sync 30 s** completed and that both **Cold 2 min** and **Sync + 2 min** failed. The foreground gate failed on this setup. The two-minute trials checked whether the previous foreground loss also occurred in the regular camera view, with the companion handler and shutter available. **Sync + 2 min** uses sync to establish the connection and places the timed trial after sync closes. The latest result is qualitative. Request failure codes, render timings, and the final transfer time were unavailable for these attempts. Bluetooth remains the live preview and shutter path for offline use.

## Virtual foreground result

The Venu 2 simulator drew 76 of 77 requests in a cold run against the Android emulator. The phone returned 77 matching HTTP 200 responses, including the final rendered request. The final draw was at 119.016 s, with a median interval of 1.422 s and a 95th-percentile interval of 2.734 s. One watch shutter press saved one Photograph during the run. The simulator reported Wi-Fi disconnected throughout this test, so the timings cover the app's request and render path. The physical procedure measures the watch's Wi-Fi path.
