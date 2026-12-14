#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: bash scripts/watch-deploy.sh {preflight|build|simulator|watch}
  preflight  Check the Windows Connect IQ tools, Venu 2 profile and signing key.
  build      Build the signed Venu 2 PRG.
  simulator  Build and launch the app in the Venu 2 simulator.
  watch      Build and copy to a mounted Venu 2, or print USB sideload steps.
EOF
}

action=${1:-}
case "$action" in
    -h|--help) usage; exit 0 ;;
    preflight|build|simulator|watch) ;;
    *) usage >&2; exit 2 ;;
esac
if [[ $# != 1 ]]; then
    usage >&2
    exit 2
fi
if [[ ${OSTYPE:-} != msys* ]] || ! command -v cygpath >/dev/null; then
    printf 'Open Git Bash on Windows to run this command.\n' >&2
    exit 1
fi

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
product=venu2
sdk_tools=(monkeyc.bat)
check_simulator=0
if [[ $action == preflight || $action == simulator ]]; then
    sdk_tools+=(monkeydo.bat connectiq.bat simulator.exe shell.exe)
    check_simulator=1
fi
connect_iq_data="$(cygpath -u "${APPDATA:?Windows APPDATA is required}")/Garmin/ConnectIQ"
sdk_path=${CIQ_SDK:-}
if [[ -z $sdk_path && -r $connect_iq_data/current-sdk.cfg ]]; then
    sdk_path=$(< "$connect_iq_data/current-sdk.cfg")
    sdk_path=${sdk_path%$'\r'}
fi
sdk_bin=
if [[ -n $sdk_path ]]; then
    sdk_bin="$(cygpath -au "$sdk_path")/bin"
fi

key=
if [[ -n ${CIQ_DEVELOPER_KEY:-} ]]; then
    key=$(cygpath -au "$CIQ_DEVELOPER_KEY")
fi

export MSYS2_ARG_CONV_EXCL='*'

run_sdk() {
    local tool=$1
    shift
    cmd.exe /d /c call "$(cygpath -aw "$sdk_bin/$tool")" "$@"
}

preflight_errors=0
missing() {
    printf 'ERROR: %s\n' "$1" >&2
    preflight_errors=1
}

if [[ -n ${JAVA_HOME:-} ]]; then
    java_home=$(cygpath -au "$JAVA_HOME")
    export JAVA_HOME=$(cygpath -aw "$java_home")
    export PATH="$java_home/bin:$PATH"
    java="$java_home/bin/java.exe"
else
    java=java.exe
fi
java_version=
if java_version=$("$java" -version 2>&1); then
    printf 'Java: %s\n' "${java_version%%$'\n'*}"
    if [[ $java_version =~ version[[:space:]]+\"(1\.)?([0-9]+) ]] &&
        (( BASH_REMATCH[2] < 11 )); then
        missing 'Garmin Connect IQ requires Java 11 or later. Set JAVA_HOME to a supported Java installation.'
        java_version=
    fi
else
    missing 'Install Java 11 or later and set JAVA_HOME to its installation directory, or put java.exe on PATH.'
    java_version=
fi

if [[ -z $sdk_bin || ! -d $sdk_bin ]]; then
    missing 'Install and activate an SDK in Garmin Connect IQ SDK Manager, or set CIQ_SDK to the SDK root containing bin.'
else
    printf 'Connect IQ SDK: %s\n' "$sdk_path"
    for tool in "${sdk_tools[@]}"; do
        if [[ ! -s $sdk_bin/$tool ]]; then
            missing "Missing $tool in $sdk_bin. Reinstall the Windows SDK in Garmin Connect IQ SDK Manager."
        fi
    done
    if [[ -n $java_version && -s $sdk_bin/monkeyc.bat ]]; then
        if compiler_version=$(run_sdk monkeyc.bat -v 2>&1); then
            printf 'Monkey C: %s\n' "$compiler_version"
        else
            missing 'Monkey C could not start with the selected Java. Check the SDK Java requirement and set JAVA_HOME to a compatible installation.'
            printf '%s\n' "$compiler_version" >&2
        fi
    fi
fi

profile="$connect_iq_data/Devices/$product"
if [[ -s $profile/compiler.json ]] &&
    CIQ_PROFILE_DIR="$(cygpath -aw "$profile")" CIQ_CHECK_SIMULATOR="$check_simulator" \
    powershell.exe -NoProfile -Command '
        $ErrorActionPreference = "Stop"
        $profile = $env:CIQ_PROFILE_DIR
        $compiler = Get-Content -Raw -LiteralPath (Join-Path $profile "compiler.json") | ConvertFrom-Json
        if ($compiler.deviceId -ne "venu2" -or !$compiler.appTypes) { exit 1 }
        if ($env:CIQ_CHECK_SIMULATOR -eq "1") {
            $simulator = Get-Content -Raw -LiteralPath (Join-Path $profile "simulator.json") | ConvertFrom-Json
            if (!$simulator.display -or !$simulator.layouts -or
                !(Test-Path -LiteralPath (Join-Path $profile "venu2.bin") -PathType Leaf)) { exit 1 }
        }
    ' >/dev/null 2>&1; then
    printf 'Venu 2 profile: %s\n' "$profile"
else
    missing 'Download or reinstall the Venu 2 profile under Devices in Garmin Connect IQ SDK Manager.'
fi

if [[ -z $key || ! -f $key || ! -r $key || ! -s $key ]]; then
    missing 'Generate a Garmin developer key outside the repo and set CIQ_DEVELOPER_KEY to its .der file.'
elif ! command -v openssl >/dev/null; then
    missing 'OpenSSL is required to check the developer key. Put the Git for Windows OpenSSL on PATH.'
elif key_windows=$(cygpath -aw "$key") &&
    openssl pkcs8 -inform DER -in "$key_windows" -nocrypt >/dev/null 2>&1 &&
    openssl rsa -inform DER -in "$key_windows" -passin pass: -check -noout >/dev/null 2>&1 &&
    public_key=$(openssl pkey -inform DER -in "$key_windows" -passin pass: -text_pub -noout 2>/dev/null) &&
    [[ $public_key == 'Public-Key: (4096 bit)'* ]]; then
    printf 'Developer signing key: ready\n'
else
    missing 'CIQ_DEVELOPER_KEY must point to an unencrypted 4096-bit RSA private key in PKCS#8 DER format. Generate one with the Garmin Monkey C extension.'
fi

if (( preflight_errors )); then
    exit 1
fi
printf 'Venu 2 preflight passed.\n'
if [[ $action == preflight ]]; then
    exit 0
fi

cd -- "$repo/watch"
mkdir -p bin
output_dir=$(cd -- bin && pwd -P)
build_dir=$(mktemp -d "$output_dir/build.XXXXXX")
trap '[[ $build_dir == "$output_dir"/build.?????? && ! -L $build_dir ]] && rm -r -- "$build_dir"' EXIT

build_prg="$build_dir/CameraRemote.prg"
build_windows=$(cygpath -aw "$build_prg")
run_sdk monkeyc.bat -f monkey.jungle -d "$product" -l 3 -w \
    -y "$key_windows" -o "$build_windows"
if [[ ! -s $build_prg ]]; then
    printf 'Monkey C did not produce the signed PRG.\n' >&2
    exit 1
fi
artifact="$output_dir/CameraRemote.prg"
cp -- "$build_prg" "$build_dir/publish.prg"
mv -f -- "$build_dir/publish.prg" "$artifact"
artifact_windows=$(cygpath -aw "$artifact")
printf 'Signed Venu 2 build: %s\n' "$artifact_windows"

case "$action" in
    simulator)
        run_sdk connectiq.bat
        printf 'Smoke test: tap Shutter and verify Test presses changes to 1. Press the top button and verify it changes to 2.\n'
        run_sdk monkeydo.bat "$build_windows" "$product"
        ;;
    watch)
        powershell.exe -NoProfile -ExecutionPolicy RemoteSigned \
            -File "$(cygpath -aw "$repo/scripts/install-venu2.ps1")" \
            -Artifact "$build_windows" -PublishedArtifact "$artifact_windows"
        ;;
esac
