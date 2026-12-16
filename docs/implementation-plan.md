# Implementation and hardware validation plan

The target pair is a Garmin Venu 2 and a Samsung Galaxy S22+ running Android 16 with One UI 8.0. Both apps live in this repository and are sideloaded for personal use. The first usable milestone is a reliable remote shutter with the phone viewfinder. The final watch preview should reproduce that viewfinder's full composition at the best practical quality and refresh rate.

## Repository layout

- `watch/` holds the Monkey C watch project and its Connect IQ build configuration.
- `android/` holds the Kotlin companion app and its Gradle project.
- `scripts/` holds the Git Bash commands for preflight, build, deployment, and smoke tests.
- `docs/` holds the implementation plan, ADRs, and contributor guidance.

The first watch and Android deployment tickets set up their respective projects using each SDK's directory conventions and add their commands to `scripts/`.

## Agreed behavior

- Opening the Android companion app starts the live phone viewfinder as soon as camera permission and the camera are ready. The screen stays awake while the viewfinder is visible. The watch enables its shutter when the phone reports the camera is ready over the link. Leaving the app or locking the phone makes the camera unavailable to the watch.
- After pairing, verify the shutter and any preview with Bluetooth enabled, Wi-Fi off on both devices, and mobile data off on the phone. [Offline operation decision](adr/0001-require-offline-camera-control.md)
- The phone accepts one capture request at a time. The watch shows **Taking photo…** during capture and **Saved** after the photograph reaches the gallery. An accepted request completes if Bluetooth drops while the companion app stays open. On reconnect, query the outcome of the original request. [Capture and reconnect decision](adr/0002-expire-unaccepted-capture-requests-on-disconnect.md)
- Select still-photo resolution in the Android companion app. Offer resolutions verified for the selected camera and capture configuration, with the highest available setting as the default. Record the dimensions of the saved photographs during validation.
- Select a **0, 3, 5, or 10 second** countdown in the watch app's settings. The phone runs the countdown and the watch displays the remaining time. With the countdown off, aim for less than one second from the watch press to exposure where feasible. Measure the time to **Saved** separately.
- Preserve the full phone viewfinder image and the saved photograph's composition on the watch. If preview updates stall, mark the last frame **Stale** and keep the shutter available while the camera is ready. [Preview framing decision](adr/0003-preserve-the-phone-viewfinder-framing-on-the-watch.md)

## Architecture to test

The Kotlin companion app uses Compose and CameraX for the phone viewfinder and still capture. MediaStore publishes the photograph to the gallery. Add `ImageAnalysis` for the watch preview after proving the image path. Use CameraX's shared viewport to align the framing of preview, analysis, and capture. Verify orientation, framing, and the effective saved resolution together on the S22+. [CameraX use cases](https://developer.android.com/media/camera/camerax/architecture) · [Shared viewport](https://developer.android.com/media/camera/camerax/configuration#crop-rect) · [MediaStore](https://developer.android.com/training/data-storage/shared/media)

Use the Connect IQ Mobile SDK and a foreground Monkey C watch app to test native companion messaging over the paired link. Start with a versioned message envelope for control and status. Assign a request ID so the phone can recognize repeated deliveries and the watch can query an earlier outcome. Use a fresh session after reconnect so the phone can recognize expired requests. Give capture and status traffic priority over preview updates. Keep the final preview payload and chunk sizes open until the hardware probe. [Garmin Android SDK and samples](https://github.com/garmin/connectiq-android-sdk) · [Monkey C communications](https://developer.garmin.com/connect-iq/api-docs/Toybox/Communications.html)

## Preview feasibility

Garmin lists the Venu 2 at Connect IQ API 5.0 and documents companion messages and basic drawing. It added watch-side `ByteArray` transmission via `Communications.transmit` in API 6.0. `StringUtil.convertEncodedString` is documented from API 3.0 and can decode Base64 into a local byte array, which gives the phone a candidate text format to send. These APIs establish a path to test. Usable payload size, queue behavior, renderer speed, app memory and graphics memory still require measurement. [Garmin device compatibility](https://developer.garmin.com/connect-iq/compatible-devices/) · [Communications API](https://developer.garmin.com/connect-iq/api-docs/Toybox/Communications.html#transmit-instance_function) · [String conversion](https://developer.garmin.com/connect-iq/api-docs/Toybox/StringUtil.html#convertEncodedString-instance_function)

| Candidate | What to test |
| --- | --- |
| Packed grayscale or indexed color in a text message | Start with a 32 × 32 synthetic pattern in four-bit grayscale. It needs 512 bytes before text encoding and message overhead. Draw it with `Graphics.Dc` primitives and compare the time and memory cost of drawing into a reusable buffered bitmap. Scale toward 64 × 64 and 100 × 100 or equivalent rectangular image sizes. |
| Higher color depth or chunked frames | At 64 × 64, four-bit grayscale starts at 2 KiB and RGB565 at 8 KiB before encoding. Try larger payloads or chunks only if the basic path works. Keep at most one frame in progress, discard old or partial frames, and measure shutter latency while preview traffic is active. |
| Compression and frame differences | Try simple run-length encoding if real frames benefit. Consider frame differences only if measurements justify the added state and recovery behavior. JPEG would need a verified local decoding path. |
| Image download requests | Garmin's `makeImageRequest` takes an image URL. It remains a candidate only if a phone-local source can be demonstrated under the offline requirement. |
| On-demand full frame | Try this if automatic refresh is too slow. The shutter alone remains a usable milestone if the watch image cannot support framing. |

Measure completed-frame delivery, render time, useful update interval, dropped frames, memory and shutter latency. Start around a fresh frame every two seconds at 64 × 64 or an equivalent rectangular size. For the shipped preview, place distinct markers near all four edges and verify they remain visible on the watch and in the photograph. Follow with a person or group on the physical pair. [Graphics drawing](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics/Dc.html) · [Buffered bitmaps](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics/BufferedBitmap.html) · [Runtime memory statistics](https://developer.garmin.com/connect-iq/api-docs/Toybox/System/Stats.html) · [Image requests](https://developer.garmin.com/connect-iq/api-docs/Toybox/Communications.html#makeImageRequest-instance_function)

## Build and validate in phases

| Phase | Deliverable and exit check |
| --- | --- |
| 0. Toolchain | Local inspection found Android Studio's JDK 21.0.8, Android SDK platforms 34–36 and ADB 36.0.0. ADB saw zero attached devices. The Connect IQ SDK, Monkey C compiler and Venu 2 profile were absent from the standard locations checked. Set up the missing Garmin tools, check Java compatibility, generate a signing key outside Git, and record the versions and watch firmware. Add a reusable Bash preflight command and verify it from Git Bash on Windows. |
| 1. Minimal apps | Build a signed Venu 2 watch app with a shutter control and a minimal Android companion app. Provide Bash deployment commands verified from Git Bash on Windows. Install the Android APK on the selected ADB target and verify that paths containing spaces work. Launch the signed watch app in the simulator or sideload it where the Garmin tooling exposes a device target. Use a small PowerShell helper from Bash if physical watch deployment needs Windows-specific discovery or transfer. If physical transfer requires interaction, produce the signed app and print the sideload step. Keep SDK paths and developer keys local. Verify both apps launch on the physical pair. |
| 2. Messaging and synthetic preview | Verify bidirectional ping/pong on the physical pair with the offline radio settings. Record latency, then send and render the synthetic frame before integrating the camera. Measure payload, rendering and memory limits. Add a smoke test for the messaging and image probe that runs from Git Bash on Windows. |
| 3. Remote shutter milestone | Add the live phone viewfinder, camera permission, CameraX still capture and gallery storage. Drive the capture from the watch. Exercise rapid presses, denied permissions, camera unavailability, loss before and after acceptance, and automatic reconnection. Measure press-to-exposure and press-to-confirmation. Verify the phone viewfinder and saved output at supported resolutions. |
| 4. Full watch preview | Deliver the best practical full-image preview using the probe results. Verify matching framing, stale state, and shutter responsiveness during preview traffic. Test the on-demand fallback if automatic refresh falls short. |
| 5. Camera controls and longer runs | Add countdown, front/rear switching, flash where supported, zoom, and capture haptics. Evaluate preview settings and optional last-photo display at watch-preview resolution. Exercise reconnect during a countdown, review battery and memory during longer sessions, and document physical-device results and remaining limitations. |

Compile and validate each increment using the [implementation testing workflow](../AGENTS.md#implementation-testing). The physical-device exit checks above are manual acceptance steps for the user, including checks for Bluetooth, camera, media storage and performance. The first implementation step is the toolchain check and a minimal watch build.
