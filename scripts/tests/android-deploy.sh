#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temp_parent=$(cd -- "${TMPDIR:-/tmp}" && pwd -P)
fixture=$(mktemp -d "$temp_parent/android-deploy.XXXXXX")
trap '[[ $fixture == "$temp_parent"/android-deploy.?????? ]] && rm -r -- "$fixture"' EXIT

export JAVA_HOME="$fixture/Java with spaces"
export ANDROID_HOME="$fixture/SDK with spaces"
unset ANDROID_SERIAL

expect_failure() {
    if output=$(bash "$deployment" "$@" 2>&1); then
        printf 'Expected %s to fail.\n%s\n' "$*" "$output" >&2
        exit 1
    fi
}

expect_message() {
    if [[ $output != *"$1"* ]]; then
        printf 'Expected output containing "%s".\n%s\n' "$1" "$output" >&2
        exit 1
    fi
}

deployment="$repo/scripts/android-deploy.sh"
expect_failure preflight
expect_message 'JAVA_HOME'
expect_message 'ANDROID_HOME'
expect_message 'Platform-Tools'
printf 'PASS: preflight reports missing Java, SDK and ADB together\n'

project="$fixture/Project with spaces"
mkdir -p "$project/scripts" "$project/android" "$ANDROID_HOME/platform-tools"
cp -- "$deployment" "$project/scripts/"
deployment="$project/scripts/android-deploy.sh"
output=$(bash "$deployment" preflight 2>&1 || :)
expect_message 'Restore the Gradle wrapper'
printf 'PASS: preflight explains how to restore a missing Gradle wrapper\n'

mkdir -p "$JAVA_HOME/bin" "$ANDROID_HOME/platforms/android-36" \
    "$ANDROID_HOME/build-tools/35.0.0" "$project/android/gradle/wrapper"
touch "$ANDROID_HOME/platforms/android-36/android.jar" "$ANDROID_HOME/build-tools/35.0.0/aapt2.exe"
printf 'wrapper fixture\n' > "$project/android/gradle/wrapper/gradle-wrapper.jar"
printf 'wrapper fixture\n' > "$project/android/gradle/wrapper/gradle-wrapper.properties"
cat > "$JAVA_HOME/bin/java.exe" <<'EOF'
#!/usr/bin/env bash
printf 'openjdk version "21.0.8"\n' >&2
EOF
cat > "$project/android/gradlew.bat" <<'EOF'
@echo off
if not "%~1"==":app:assembleDebug" exit /b 3
if not exist "%ANDROID_HOME%\platforms\android-36\android.jar" exit /b 4
if not exist "%JAVA_HOME%\bin\java.exe" exit /b 5
if exist local.properties exit /b 7
if "%~2"=="--dry-run" exit /b 0
mkdir app\build\outputs\apk\debug
echo Debug APK>app\build\outputs\apk\debug\app-debug.apk
EOF
cat > "$ANDROID_HOME/platform-tools/adb.exe" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
    version)
        printf 'Android Debug Bridge version 1.0.41\n'
        ;;
    'devices -l')
        printf 'List of devices attached\r\nphone-123\tdevice product:phone\r\nemulator-5554\tdevice product:emulator\r\nother\tunauthorized\r\n'
        ;;
    '-s emulator-5554 install -r '*)
        [[ $# == 5 && $5 == *'Project with spaces'* ]]
        grep -q 'Debug APK' "$(cygpath -u "$5")"
        printf 'Success\n'
        ;;
    '-s phone-123 shell am start -S -W -n io.github.jonnyli21.cameraremote/.MainActivity')
        printf 'Status: ok\r\nActivity: io.github.jonnyli21.cameraremote/.MainActivity\r\n'
        ;;
    '-s emulator-5554 shell am start -S -W -n io.github.jonnyli21.cameraremote/.MainActivity')
        printf 'Error type 3\r\nActivity class does not exist.\r\n'
        ;;
    *) exit 6 ;;
esac
EOF
chmod +x "$JAVA_HOME/bin/java.exe" "$ANDROID_HOME/platform-tools/adb.exe"

output=$(bash "$deployment" preflight 2>&1)
expect_message 'Android preflight passed'
[[ ! -e $project/android/app/build ]]
touch "$project/android/local.properties"
expect_failure preflight
expect_message 'Check android/local.properties'
rm -- "$project/android/local.properties"
printf 'PASS: preflight checks Gradle configuration without building\n'

expect_failure deploy
expect_message 'Multiple ADB targets are ready'
expect_message 'phone-123'
expect_message 'emulator-5554'
[[ ! -e $project/android/app/build ]]
expect_failure deploy --serial other
expect_message 'No ready ADB target matches other'
printf 'PASS: deployment requires selection and rejects an unauthorized target\n'

output=$(bash "$deployment" deploy --serial emulator-5554 2>&1)
expect_message 'Success'
printf 'PASS: deployment builds and installs to the selected target with spaces in both paths\n'

touch "$project/android/local.properties"
expect_failure deploy --serial emulator-5554
expect_message 'Debug build failed'
printf 'PASS: a failed build prevents deployment of an older APK\n'

output=$(ANDROID_SERIAL=phone-123 bash "$deployment" smoke 2>&1)
expect_message 'Camera Remote launch passed'
expect_failure smoke --serial emulator-5554
expect_message 'Launch did not reach Camera Remote'
printf 'PASS: smoke verifies launch and rejects an ADB launch error with exit status zero\n'
