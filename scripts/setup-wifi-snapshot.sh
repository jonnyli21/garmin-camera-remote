#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
    cat <<'EOF'
Usage: bash scripts/setup-wifi-snapshot.sh HOSTNAME PHONE_IPV4 EMAIL DNS_PLUGIN [DNS_PLUGIN_OPTIONS...]
       bash scripts/setup-wifi-snapshot.sh HOSTNAME PHONE_IPV4 EMAIL webroot WEBROOT

Run on Linux with Certbot and OpenSSL installed. DNS validation needs the matching
Certbot plugin. Webroot validation needs public HTTP access to WEBROOT on port 80.
Use a dedicated hostname under your domain and the phone's current LAN IPv4.
Outputs include a PKCS#12 bundle, its password file, and a dnsmasq record.
Run again with the same arguments to use or renew the certificate and export it.
EOF
}

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    usage
    exit 0
fi
if (( $# < 4 )); then
    usage >&2
    exit 2
fi

hostname=${1,,}
phone_ip=$2
email=$3
provider=$4
shift 4

export LC_ALL=C
label='[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?'
first_label='[a-z]([a-z0-9-]{0,61}[a-z0-9])?'
[[ ${#hostname} -le 253 && $hostname =~ ^${first_label}(\.${label})+$ ]] ||
    fail 'Use a DNS hostname under a domain you control.'
[[ $phone_ip =~ ^(10|172|192)\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] ||
    fail 'Use the phone’s private LAN IPv4 address.'
IFS=. read -r first second third fourth <<< "$phone_ip"
if (( second > 255 || third > 255 || fourth > 255 ||
      (first == 172 && (second < 16 || second > 31)) ||
      (first == 192 && second != 168) )); then
    fail 'Use the phone’s private LAN IPv4 address.'
fi

if [[ $provider == webroot ]]; then
    (( $# == 1 )) && [[ -d $1 && -w $1 ]] || fail 'Give the writable webroot for this hostname after webroot.'
    challenge=(--webroot --webroot-path "$1" --preferred-challenges http)
else
    [[ $provider =~ ^dns-[a-z0-9][a-z0-9-]*$ ]] || fail 'Use webroot or a Certbot DNS plugin name such as dns-cloudflare.'
    for option in "$@"; do
        case "$option" in
            --"$provider"-*) ;;
            -*) fail "Only --$provider-* plugin options may follow the plugin name." ;;
        esac
    done
    challenge=(--authenticator "$provider" --preferred-challenges dns "$@")
fi

for tool in certbot openssl flock; do
    command -v "$tool" >/dev/null || fail "Install $tool."
done

state="${XDG_DATA_HOME:-$HOME/.local/share}/garmin-camera-snapshot/$hostname"
mkdir -p -- "$state"
[[ ! -L $state && -O $state ]] || fail 'The hostname directory must be owned by the current user.'
chmod 700 -- "$state"
exec 9>"$state/.lock"
flock -x 9

(
    # Webroot challenge files must be readable by the web server. ACME state is under the private directory above.
    umask 022
    certbot certonly --config /dev/null --config-dir "$state/acme" \
        --work-dir "$state/work" --logs-dir "$state/logs" \
        --non-interactive --agree-tos --email "$email" --server https://acme-v02.api.letsencrypt.org/directory \
        --key-type rsa --keep-until-expiring --cert-name "$hostname" -d "$hostname" "${challenge[@]}"
)

cert_dir="$state/acme/live/$hostname"
password_file="$state/camera-snapshot.password"
tmp_dir=$(mktemp -d "$state/export.XXXXXX")
trap 'rm -f -- "$tmp_dir/camera-snapshot.p12" "$tmp_dir/camera-snapshot.password" "$tmp_dir/camera-snapshot.dnsmasq.conf"; rmdir -- "$tmp_dir"' EXIT

if [[ ! -s $password_file ]]; then
    openssl rand -hex 24 > "$tmp_dir/camera-snapshot.password"
    mv -f -- "$tmp_dir/camera-snapshot.password" "$password_file"
fi
openssl pkcs12 -export -in "$cert_dir/cert.pem" -inkey "$cert_dir/privkey.pem" \
    -certfile "$cert_dir/chain.pem" -passout "file:$password_file" \
    -out "$tmp_dir/camera-snapshot.p12"
printf 'host-record=%s,%s\n' "$hostname" "$phone_ip" > "$tmp_dir/camera-snapshot.dnsmasq.conf"
mv -f -- "$tmp_dir/camera-snapshot.p12" "$tmp_dir/camera-snapshot.dnsmasq.conf" "$state/"

printf '\nBundle: %s/camera-snapshot.p12\nPassword file: %s\n' "$state" "$password_file"
printf 'dnsmasq record: %s/camera-snapshot.dnsmasq.conf\n' "$state"
printf 'Configure LAN DNS for %s and select that same hostname in Android Watch diagnostics.\n' "$hostname"
