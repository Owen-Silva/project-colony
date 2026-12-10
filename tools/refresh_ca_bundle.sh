#!/usr/bin/env bash
# Refresh game/certs/ca-bundle.crt (the updater's fallback roots; see game/certs/README.txt).
#   bash tools/refresh_ca_bundle.sh               Godot 4.7.2-stable's thirdparty/certs/ca-bundle.crt
#   bash tools/refresh_ca_bundle.sh 4.8-stable    another Godot tag
#   bash tools/refresh_ca_bundle.sh curl          curl's https://curl.se/ca/cacert.pem (Mozilla, newest)
# Prints the cert count and the Mozilla date; update the README's Source/Fetched lines to match.
set -euo pipefail
cd "$(dirname "$0")/.."
src="${1:-4.7.2-stable}"
if [ "$src" = curl ]; then
	url="https://curl.se/ca/cacert.pem"
else
	url="https://raw.githubusercontent.com/godotengine/godot/$src/thirdparty/certs/ca-bundle.crt"
fi
tmp="$(mktemp)"
curl -fsSL "$url" -o "$tmp"
n=$(grep -c -- "-----BEGIN CERTIFICATE-----" "$tmp" || true)
if [ "$n" -lt 100 ]; then
	echo "refresh_ca_bundle: only $n certs in $url; not replacing" >&2
	rm -f "$tmp"
	exit 1
fi
tr -d '\r' < "$tmp" > game/certs/ca-bundle.crt
rm -f "$tmp"
echo "refresh_ca_bundle: $n certs from $url"
grep -m1 "Certificate data from Mozilla" game/certs/ca-bundle.crt || echo "(no Mozilla date line)"
