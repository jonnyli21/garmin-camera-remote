# garmin-camera-remote

A personal Android camera remote for the Garmin Venu 2.

- [Implementation and hardware validation plan](docs/implementation-plan.md)
- [Glossary](GLOSSARY.md)

## Android build and deployment

Install Git for Windows and a JDK (17 or 21). In Android Studio's SDK Manager, install **Android SDK Platform 36**, **Android SDK Build-Tools 35.0.0**, and **Android SDK Platform-Tools**. Start an emulator from Device Manager or plug in the Galaxy S22+ with USB debugging enabled. Unlock the phone and accept the USB debugging prompt.

Open Git Bash in this repository. If Java is outside `PATH`, set `JAVA_HOME` to your JDK. The example uses Android Studio's bundled JDK. The command uses the SDK at `%LOCALAPPDATA%/Android/Sdk` by default. Set `ANDROID_HOME` if yours is elsewhere. If Android Studio created `android/local.properties`, make sure its `sdk.dir` points to the same SDK. Git ignores that file.

```bash
export JAVA_HOME='/c/Program Files/Android/Android Studio/jbr'
bash scripts/android-deploy.sh preflight
bash scripts/android-deploy.sh deploy
bash scripts/android-deploy.sh smoke
```

With multiple ready devices, `deploy` and `smoke` list their serials and ask for an explicit target. Pass `--serial SERIAL` to both commands, or set `ANDROID_SERIAL` for the session. For example, `bash scripts/android-deploy.sh deploy --serial emulator-5554` targets that emulator.

The smoke command cold-launches the installed app and reports whether its activity started. Confirm that **Phone Viewfinder** appears on the unlocked target. On first launch, deny camera permission and check that the app explains how to recover. Grant permission and verify that the rear camera view updates as you move the device or the emulator's virtual scene. Check that the viewfinder stays on past the normal display timeout. Press Home and reopen the app, then lock and unlock the device. The preview should resume each time and display **Camera ready** once it is live.

Run `bash scripts/android-deploy.sh build` to build the APK by itself at `android/app/build/outputs/apk/debug/app-debug.apk`. Run `bash scripts/tests/android-deploy.sh` for the deployment command's automated checks.

## Venu 2 build and deployment

Install Git for Windows and Java 11 or later. In [Garmin Connect IQ SDK Manager](https://developer.garmin.com/connect-iq/sdk/), activate a Windows SDK and download the **Venu 2** device profile. Generate a developer key using **Monkey C: Generate a Developer Key** in the [Garmin Monkey C extension](https://marketplace.visualstudio.com/items?itemName=garmin.monkey-c). Save the DER file outside this repository and use the same key for subsequent builds.

Open Git Bash in this repository. Set the key location for your shell session, then run preflight and launch the simulator.

```bash
export CIQ_DEVELOPER_KEY='/c/path/to/developer_key.der'
bash scripts/watch-deploy.sh preflight
bash scripts/watch-deploy.sh simulator
```

Set `JAVA_HOME` if Java is outside `PATH`. Set `CIQ_SDK` to an SDK root if you want to override the active SDK. The script accepts Windows paths and Git Bash paths with spaces. Build artifacts go to `watch/bin/`.

In the Venu 2 simulator, check that **Link unavailable** appears and **Shutter** is disabled before you connect the companion. Follow the [companion messaging smoke check](docs/messaging-smoke.md) to test the link and the [Remote Shutter validation](docs/remote-shutter.md) to check gallery saves and timing on the physical pair.

The [synthetic Preview Frame probe](docs/preview-probe.md) compares payloads and renderers and gives the offline hardware test steps.

For refresh and shutter timing and the four-edge check, see [Watch Preview Frame](docs/live-preview.md).

Connect the physical Venu 2 over USB and run `bash scripts/watch-deploy.sh watch`. The command installs or updates the signed app on one identifiable Venu 2. For a Windows portable device, it reads the copied PRG back to verify the transfer. If the command prints manual sideload steps, copy `watch/bin/CameraRemote.prg` to the watch's `GARMIN/APPS` folder in File Explorer. Eject if offered, unplug, and open **Camera Remote** from the watch's app list. Follow the [offline physical-pair check](docs/messaging-smoke.md#physical-pair).

Run `bash scripts/watch-deploy.sh build` for the signed PRG alone, or `bash scripts/tests/watch-deploy.sh` for automated workflow checks.
