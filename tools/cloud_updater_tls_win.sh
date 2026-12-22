#!/usr/bin/env bash
# Updater vs a Windows root store that lacks GitHub's roots (cloudtest --os windows, Git Bash; the job runs elevated).
# A fresh Windows PC fills its root store lazily (automatic root update, triggered only by CryptoAPI chain building),
# and Godot 4.7.2 trusts only what is in the store right now (OS_Windows::get_system_ca_certificates). This probe:
#   1. saves the chains api.github.com, github.com and the release-asset host serve, and reports where their CAs live;
#   2. CONTROL: the released $OLD exe checks the real releases/latest with the store intact;
#   3. strips those CAs from LocalMachine Root + AuthRoot, turns automatic root update off (policy + hosts block);
#   4. BEFORE: the released exe again: it must log "TLS handshake error" and "check failed (result 5";
#   5. AUTHROOT: the CAs put back into LocalMachine\AuthRoot only (where root update installs them), released exe again;
#   6. AFTER: the branch-built exe (own version) must log a successful check through its bundled roots, and a copy
#      exported as v0.0.1 with --update-auto must fetch the real .sha256 + exe (github.com -> asset host) and install;
#   7. restores every CA (trap on exit) so the runner can upload its log.
# SKIP_AFTER=1 skips the Godot download/export (steps 1-5 only). Prints "TLS OK" or "TLS BAD <why>". Logs: build/tls_*.
# cloudtest --committed --os windows --timeout 40 --artifacts "build/*.log,build/*.txt" -- "bash tools/cloud_updater_tls_win.sh"
set -u
export MSYS_NO_PATHCONV=1
OLD=${OLD:-v0.1.6}
REPO=https://github.com/Owen-Silva/project-colony
API=https://api.github.com/repos/Owen-Silva/project-colony/releases/latest
mkdir -p build chain saved
winpath() { cygpath -m "$PWD/$1"; }
roots() { pwsh -NoProfile -ExecutionPolicy Bypass -File tools/cloud_updater_tls_roots.ps1 "$@" "$(winpath chain)" "$(winpath saved)" 2>&1; }
BAD=""

# --- downloads + exports (all network work before the store is touched) ----------------------------------------
mkdir -p run_old
curl -sSL -o run_old/ProjectColony.exe "$REPO/releases/download/$OLD/ProjectColony.exe"
OLD_SHA=$(sha256sum run_old/ProjectColony.exe | cut -d' ' -f1)
LATEST=$(curl -sS -H "User-Agent: ProjectColony-Updater" "$API" | grep -m1 '"tag_name"' | sed 's/.*"tag_name": *"\([^"]*\)".*/\1/')
LATEST_SHA=$(curl -sSL "$REPO/releases/download/$LATEST/ProjectColony.exe.sha256" | cut -c1-64)
ASSET_HOST=$(curl -sSI "$REPO/releases/download/$LATEST/ProjectColony.exe.sha256" | tr -d '\r' | sed -n 's/^[Ll]ocation: https:\/\/\([^/]*\)\/.*/\1/p' | head -1)
echo "old $OLD exe sha $OLD_SHA; latest $LATEST (exe sha $LATEST_SHA); asset redirect host: $ASSET_HOST"

if [ "${SKIP_AFTER:-0}" != "1" ]; then
	GREL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
	mkdir -p gd
	curl -sSL -o gd/g.zip "$GREL/Godot_v4.7.2-stable_win64.exe.zip" && 7z x -y -ogd gd/g.zip >/dev/null
	G=gd/Godot_v4.7.2-stable_win64_console.exe
	TPL="$(cygpath "$APPDATA")/Godot/export_templates/4.7.2.stable"
	mkdir -p "$TPL"
	curl -sSL -o gd/tpl.zip "$GREL/Godot_v4.7.2-stable_export_templates.tpz"
	7z x -y -ogd/tpl gd/tpl.zip "templates/windows_*" "templates/version.txt" >/dev/null
	cp -r gd/tpl/templates/. "$TPL/"
	export_to() {   # $1 = out dir, $2 = version override ("" = project.godot's)
		if [ -n "$2" ]; then
			sed -i "s/^config\/version=.*/config\/version=\"$2\"/" project.godot
		fi
		mkdir -p "$1"
		bash tools/godot_import.sh "$G" . "build/tls_import_$(basename "$1").log" || exit 1
		"$G" --headless --path . --export-release "Windows Desktop" "$1/ProjectColony.exe" >"build/tls_export_$(basename "$1").log" 2>&1
		git checkout -- project.godot 2>/dev/null
		[ -s "$1/ProjectColony.exe" ] || { tail -20 "build/tls_export_$(basename "$1").log"; echo "TLS BAD export $1"; exit 1; }
		echo "export $1 ($(grep -m1 '^config/version' project.godot) / override '${2}') $(stat -c %s "$1/ProjectColony.exe") bytes"
	}
	export_to run_new ""
	export_to run_low 0.0.1
fi

# --- the chains (openssl talks TLS itself: no CryptoAPI chain building, nothing gets fetched) ---------------------
for H in api.github.com github.com $ASSET_HOST; do
	openssl s_client -connect "$H:443" -servername "$H" -showcerts </dev/null 2>/dev/null |
		awk -v h="$H" '/-----BEGIN CERTIFICATE-----/{n++; f="chain/" h "_" (n-1) ".pem"} f{print > f} /-----END CERTIFICATE-----/{f=""}'
done
ls chain | tr '\n' ' '; echo
echo "== store BEFORE strip"; roots report | tee build/tls_report_intact.txt

check_old() {   # $1 = label: run the released exe once, headless, quit after the check
	timeout 90 run_old/ProjectColony.exe --headless --update-exit-after-check --log-file "$(winpath "build/tls_$1.log")" >"build/tls_$1.out" 2>&1
	echo "   exit=$?"
	cat "build/tls_$1.out" >>"build/tls_$1.log"
	grep -hE "UPDATER:|TLS|handshake|mbedtls|certificate" "build/tls_$1.log" | sort -u | sed 's/^/   /'
}
echo "== CONTROL: $OLD, store intact"; check_old control

restored=0
restore() { [ "$restored" = 1 ] && return; restored=1; echo "== restore"; roots restore; }
trap restore EXIT
echo "== strip"; roots strip | tee build/tls_strip.txt
echo "== store AFTER strip"; roots report | tee build/tls_report_stripped.txt

echo "== BEFORE: $OLD, roots stripped"; check_old before
if grep -q "TLS handshake error" build/tls_before.log && grep -q "check failed (result 5" build/tls_before.log; then
	echo "TLS BEFORE reproduced=yes"
else
	echo "TLS BEFORE reproduced=no"; BAD="$BAD before"
fi

echo "== AUTHROOT: the CAs in LocalMachine\\AuthRoot only"; roots authroot; roots report | grep -E "CA |sizes"
check_old authroot
roots unauthroot

if [ "${SKIP_AFTER:-0}" != "1" ]; then
	echo "== AFTER: branch exe, roots stripped"
	timeout 90 run_new/ProjectColony.exe --headless --update-exit-after-check --log-file "$(winpath build/tls_after.log)" >build/tls_after.out 2>&1
	echo "   exit=$?"; cat build/tls_after.out >>build/tls_after.log
	grep -hE "UPDATER:|TLS|handshake" build/tls_after.log | sed 's/^/   /'
	if grep -qE "UPDATER: (up to date|update available)" build/tls_after.log && grep -q "UPDATER: TLS fallback: bundled roots" build/tls_after.log; then
		echo "TLS AFTER check=ok"
	else
		echo "TLS AFTER check=bad"; BAD="$BAD after-check"
	fi
	echo "== AFTER download: branch exe as v0.0.1, --update-auto against the real $LATEST assets"
	timeout 300 run_low/ProjectColony.exe --headless --update-auto --log-file "$(winpath build/tls_after_dl.log)" >build/tls_after_dl.out 2>&1
	echo "   exit=$?"; cat build/tls_after_dl.out >>build/tls_after_dl.log
	grep -hE "UPDATER:|TLS|handshake" build/tls_after_dl.log | sed 's/^/   /'
	sleep 5
	NOW=$(sha256sum run_low/ProjectColony.exe | cut -d' ' -f1)
	echo "   exe on disk now $NOW (released $LATEST: $LATEST_SHA)"
	if grep -q "UPDATER: sha256 ok $LATEST_SHA" build/tls_after_dl.log && [ "$NOW" = "$LATEST_SHA" ]; then
		echo "TLS AFTER download=ok"
	else
		echo "TLS AFTER download=bad"; BAD="$BAD after-download"
	fi
	taskkill /F /IM ProjectColony.exe >/dev/null 2>&1   # the relaunched (released, stripped-store) copy
fi
restore
if [ -z "$BAD" ]; then echo "TLS OK"; else echo "TLS BAD$BAD"; exit 1; fi
