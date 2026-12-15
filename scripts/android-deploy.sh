#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: bash scripts/android-deploy.sh {preflight|build|deploy|smoke} [--serial SERIAL]
  preflight  Check the JDK, Android SDK, Gradle wrapper and ADB.
  build      Build the debug APK.
  deploy     Build and install the debug APK on a phone or emulator.
  smoke      Cold-launch the installed app and check that its activity starts.

Use --serial or ANDROID_SERIAL for deploy and smoke when multiple targets are ready.
EOF
}

fail() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

action=${1:-}
serial=
case "$action" in
    -h|--help) usage; exit 0 ;;
    preflight|build|deploy|smoke) shift ;;
    *) usage >&2; exit 2 ;;
esac
if [[ $# -eq 2 && $1 == --serial && -n $2 && ( $action == deploy || $action == smoke ) ]]; then
    serial=$2
    shift 2
fi
if (( $# )); then
    usage >&2
    exit 2
fi
if [[ ${OSTYPE:-} != msys* ]] || ! command -v cygpath >/dev/null; then
    fail 'Open Git Bash on Windows to run this command.'
fi

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
cd -- "$repo/android"
export MSYS2_ARG_CONV_EXCL='*'

errors=0
missing() {
    printf 'ERROR: %s\n' "$1" >&2
    errors=1
}

check_build_tools() {
    local java=java.exe java_home version wrapper_file
    if [[ -n ${JAVA_HOME:-} ]]; then
        java_home=$(cygpath -au "$JAVA_HOME")
        java="$java_home/bin/java.exe"
        export JAVA_HOME=$(cygpath -aw "$java_home")
    fi
    if version=$("$java" -version 2>&1) &&
        [[ $version =~ version[[:space:]]+\"([0-9]+) ]] &&
        (( BASH_REMATCH[1] >= 17 )); then
        printf 'Java: %s\n' "${version%%$'\n'*}"
    else
        missing 'Install JDK 17 or 21 and set JAVA_HOME to its installation directory, or put its java.exe on PATH.'
    fi

    if [[ ! -f $sdk/platforms/android-36/android.jar || ! -f $sdk/build-tools/35.0.0/aapt2.exe ]]; then
        missing 'Set ANDROID_HOME to the SDK root and install Android SDK Platform 36 and Build-Tools 35.0.0 in Android Studio SDK Manager.'
    else
        printf 'Android SDK: %s\n' "$sdk"
    fi
    for wrapper_file in gradlew.bat gradle/wrapper/gradle-wrapper.jar gradle/wrapper/gradle-wrapper.properties; do
        if [[ ! -s $wrapper_file ]]; then
            missing "Missing android/$wrapper_file. Restore the Gradle wrapper files from the repository."
        fi
    done
}

sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
if [[ -z $sdk && -n ${LOCALAPPDATA:-} ]]; then
    sdk="$(cygpath -u "$LOCALAPPDATA")/Android/Sdk"
fi
sdk=$(cygpath -au "${sdk:-/nonexistent}")
export ANDROID_HOME=$(cygpath -aw "$sdk")
# Keep Gradle's legacy SDK variable consistent with the SDK used by ADB.
unset ANDROID_SDK_ROOT
adb="$sdk/platform-tools/adb.exe"

if [[ $action != smoke ]]; then
    check_build_tools
fi
if [[ $action != build ]]; then
    if adb_version=$("$adb" version 2>&1); then
        printf 'ADB: %s\n' "${adb_version%%$'\n'*}"
    else
        missing 'Install Android SDK Platform-Tools in Android Studio SDK Manager and check ANDROID_HOME.'
    fi
fi
if (( errors )); then
    exit 1
fi

run_gradle() {
    cmd.exe /d /c call gradlew.bat "$@"
}

if [[ $action != build ]]; then
    if ! devices=$("$adb" devices -l); then
        fail 'ADB could not list devices. Check the Platform-Tools installation and ADB server.'
    fi
    if [[ $action == preflight ]]; then
        run_gradle :app:assembleDebug --dry-run ||
            fail 'Gradle could not configure the debug build. Check android/local.properties, JAVA_HOME and access to the Gradle repositories. See the output above.'
        printf 'Android preflight passed.\n'
        exit 0
    fi

    serial=${serial:-${ANDROID_SERIAL:-}}
    devices=${devices//$'\r'/}
    ready=()
    while read -r device state _; do
        if [[ $state == device ]]; then
            ready+=("$device")
        fi
    done <<< "$devices"

    if [[ -z $serial && ${#ready[@]} -eq 1 ]]; then
        serial=${ready[0]}
    fi
    found=false
    for device in "${ready[@]}"; do
        if [[ $device == "$serial" ]]; then
            found=true
            break
        fi
    done
    if [[ $found == false ]]; then
        printf '%s\n' "$devices" >&2
        if [[ -z $serial && ${#ready[@]} -gt 1 ]]; then
            fail 'Multiple ADB targets are ready. Select one with --serial SERIAL or ANDROID_SERIAL.'
        fi
        fail "No ready ADB target matches ${serial:-the request}. Start an emulator or unlock the phone, enable USB debugging and accept its authorization prompt."
    fi
    printf 'ADB target: %s\n' "$serial"
fi

if [[ $action == smoke ]]; then
    app_id=io.github.jonnyli21.cameraremote
    if ! launch=$("$adb" -s "$serial" shell am start -S -W -n "$app_id/.MainActivity" 2>&1); then
        printf '%s\n' "$launch" >&2
        fail 'Launch failed. Deploy the debug APK to this target first.'
    fi
    launch=${launch//$'\r'/}
    printf '%s\n' "$launch"
    if ! grep -Fxq 'Status: ok' <<< "$launch" ||
        ! grep -Fxq "Activity: $app_id/.MainActivity" <<< "$launch"; then
        fail 'Launch did not reach Camera Remote. Check the output above and deploy the debug APK if needed.'
    fi
    printf 'Camera Remote launch passed.\n'
    exit 0
fi

run_gradle :app:assembleDebug ||
    fail 'Debug build failed. See the Gradle output above for the cause.'
apk=app/build/outputs/apk/debug/app-debug.apk
[[ -s $apk ]] || fail "Gradle did not produce android/$apk."
apk_windows=$(cygpath -aw "$apk")
printf 'Android debug APK: %s\n' "$apk_windows"

if [[ $action == deploy ]]; then
    "$adb" -s "$serial" install -r "$apk_windows" ||
        fail 'ADB install failed. Check the device and the ADB output above.'
fi
