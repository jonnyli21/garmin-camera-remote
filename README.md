# garmin-camera-remote

A personal Android camera remote for the Garmin Venu 2.

- [Implementation and hardware validation plan](docs/implementation-plan.md)
- [Glossary](GLOSSARY.md)

## Venu 2 build and deployment

Install Git for Windows and Java 11 or later. In [Garmin Connect IQ SDK Manager](https://developer.garmin.com/connect-iq/sdk/), activate a Windows SDK and download the **Venu 2** device profile. Generate a developer key using **Monkey C: Generate a Developer Key** in the [Garmin Monkey C extension](https://marketplace.visualstudio.com/items?itemName=garmin.monkey-c). Save the DER file outside this repository and use the same key for subsequent builds.

Open Git Bash in this repository. Set the key location for your shell session, then run preflight and launch the simulator.

```bash
export CIQ_DEVELOPER_KEY='/c/path/to/developer_key.der'
bash scripts/watch-deploy.sh preflight
bash scripts/watch-deploy.sh simulator
```

Set `JAVA_HOME` if Java is outside `PATH`. Set `CIQ_SDK` to an SDK root if you want to override the active SDK. The script accepts Windows paths and Git Bash paths with spaces. Build artifacts go to `watch/bin/`.

In the Venu 2 simulator, check that **Shutter** and **Test mode** appear. Tap outside the shutter and verify the display stays at **Test mode**. Tap **Shutter** and check for **Test presses: 1**, then press the top button and check for **Test presses: 2**. This build records shutter presses locally for the smoke test.

Connect the physical Venu 2 over USB and run `bash scripts/watch-deploy.sh watch`. The command installs or updates the signed app on one identifiable Venu 2. For a Windows portable device, it reads the copied PRG back to verify the transfer. If the command prints manual sideload steps, copy `watch/bin/CameraRemote.prg` to the watch's `GARMIN/APPS` folder in File Explorer. Eject if offered, unplug, and open **Camera Remote** from the watch's app list. Repeat the shutter smoke test on the watch.

Run `bash scripts/watch-deploy.sh build` for the signed PRG alone, or `bash scripts/tests/watch-deploy.sh` for automated workflow checks.
