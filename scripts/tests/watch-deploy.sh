#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
temp_parent=$(cd -- "${TMPDIR:-/tmp}" && pwd -P)
fixture=$(mktemp -d "$temp_parent/watch-deploy.XXXXXX")
trap '[[ $fixture == "$temp_parent"/watch-deploy.?????? ]] && rm -r -- "$fixture"' EXIT

export CIQ_SDK="$fixture/SDK with spaces"
export CIQ_DEVELOPER_KEY="$fixture/developer.der"
export APPDATA="$(cygpath -aw "$fixture/App Data")"
export JAVA_HOME="$fixture/Java with spaces"

if output=$(bash scripts/watch-deploy.sh preflight 2>&1); then
    printf 'Preflight should fail with missing inputs.\n' >&2
    exit 1
fi

for diagnostic in 'Java' 'CIQ_SDK' 'Venu 2 profile' 'CIQ_DEVELOPER_KEY'; do
    if [[ $output != *"$diagnostic"* ]]; then
        printf 'Missing diagnostic for %s in:\n%s\n' "$diagnostic" "$output" >&2
        exit 1
    fi
done

printf 'PASS: preflight reports missing inputs together\n'

mkdir -p "$JAVA_HOME/bin"
cat > "$JAVA_HOME/bin/java.exe" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' 'java version "1.8.0_392"' >&2
EOF
chmod +x "$JAVA_HOME/bin/java.exe"
output=$(bash scripts/watch-deploy.sh preflight 2>&1 || :)
if [[ $output != *'Java 11 or later'* ]]; then
    printf 'Preflight should explain that Java 8 is unsupported:\n%s\n' "$output" >&2
    exit 1
fi

printf 'PASS: preflight rejects Java 8\n'

sed -i 's/1\.8\.0_392/21.0.8/' "$JAVA_HOME/bin/java.exe"
profile="$(cygpath -u "$APPDATA")/Garmin/ConnectIQ/Devices/venu2"
mkdir -p "$profile" "$CIQ_SDK/bin"
printf '{}\n' > "$profile/compiler.json"
printf '{"display":{"width":416},"layouts":[{}]}\n' > "$profile/simulator.json"
printf 'simulator firmware fixture\n' > "$profile/venu2.bin"

output=$(bash scripts/watch-deploy.sh preflight 2>&1 || :)
if [[ $output != *'reinstall the Venu 2 profile'* ]]; then
    printf 'Preflight should detect incomplete Venu 2 compiler metadata:\n%s\n' "$output" >&2
    exit 1
fi
printf 'PASS: preflight rejects incomplete compiler metadata\n'
printf '{"deviceId":"venu2","appTypes":[{}]}\n' > "$profile/compiler.json"

openssl genrsa -traditional -out "$fixture/rsa.pem" 2048 2>/dev/null
openssl rsa -in "$fixture/rsa.pem" -traditional -outform DER -out "$CIQ_DEVELOPER_KEY" 2>/dev/null

cat > "$CIQ_SDK/bin/monkeyc.bat" <<'EOF'
@echo off
if "%~1"=="-v" (
    echo Test compiler version
    exit /b 0
)
if not "%~4"=="venu2" exit /b 2
:findOutput
if "%~1"=="" exit /b 3
if "%~1"=="-o" (
    mkdir "%~dp2gen"
    echo Signed test artifact>"%~2"
    exit /b 0
)
shift
goto findOutput
EOF
cat > "$CIQ_SDK/bin/connectiq.bat" <<'EOF'
@echo off
echo Simulator started
EOF
cat > "$CIQ_SDK/bin/monkeydo.bat" <<'EOF'
@echo off
if not "%~2"=="venu2" exit /b 4
if not exist "%~1" exit /b 5
echo Venu 2 app loaded
EOF
printf 'simulator fixture\n' > "$CIQ_SDK/bin/simulator.exe"
printf 'shell fixture\n' > "$CIQ_SDK/bin/shell.exe"

if output=$(bash scripts/watch-deploy.sh preflight 2>&1) || [[ $output != *'PKCS#8 DER'* ]]; then
    printf 'Preflight should explain that Monkey C requires a PKCS#8 key:\n%s\n' "$output" >&2
    exit 1
fi
printf 'PASS: preflight rejects a PKCS#1 signing key\n'

openssl pkcs8 -topk8 -in "$fixture/rsa.pem" -nocrypt -outform DER -out "$CIQ_DEVELOPER_KEY"
if output=$(bash scripts/watch-deploy.sh preflight 2>&1) || [[ $output != *'4096-bit RSA'* ]]; then
    printf 'Preflight should explain that Garmin requires a 4096-bit key:\n%s\n' "$output" >&2
    exit 1
fi
printf 'PASS: preflight rejects a 2048-bit signing key\n'

openssl genrsa -out "$fixture/rsa.pem" 4096 2>/dev/null
openssl pkcs8 -topk8 -in "$fixture/rsa.pem" -nocrypt -outform DER -out "$CIQ_DEVELOPER_KEY"
project="$fixture/Project with spaces"
mkdir -p "$project/scripts" "$project/watch"
cp -- scripts/watch-deploy.sh "$project/scripts/"
output=$(bash "$project/scripts/watch-deploy.sh" simulator)
if [[ $output != *'Simulator started'* || $output != *'Venu 2 app loaded'* ||
      $(tr -d '\r' < "$project/watch/bin/CameraRemote.prg") != 'Signed test artifact' ]]; then
    printf 'Simulator deployment should build and load the PRG for Venu 2:\n%s\n' "$output" >&2
    exit 1
fi
if compgen -G "$project/watch/bin/build.*" >/dev/null; then
    printf 'The build should clean up Monkey C generated files after deployment.\n' >&2
    exit 1
fi
printf 'PASS: simulator command builds and loads the Venu 2 PRG with spaced paths\n'

rm -- "$CIQ_SDK/bin/monkeydo.bat" "$profile/simulator.json"
output=$(bash "$project/scripts/watch-deploy.sh" build)
if [[ $output != *'Signed Venu 2 build:'* ]]; then
    printf 'A standalone build should only need the compiler and Venu 2 compiler profile.\n' >&2
    exit 1
fi
printf 'PASS: standalone build works without simulator tools\n'
