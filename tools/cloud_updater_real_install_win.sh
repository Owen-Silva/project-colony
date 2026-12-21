#!/usr/bin/env bash
# A PUBLISHED Windows build updates itself from the REAL latest GitHub release (cloudtest --os windows, Git Bash).
# Nothing is exported, faked or redirected: FROM's ProjectColony.exe is downloaded from its release and started with
# --update-auto only (no --update-url), so it asks api.github.com and downloads the release asset like a player's copy.
# Two passes, each in its own folder: "headless" and "windowed" (the game window a player has).
# Each pass checks: update found, sha256 verified, swap + relaunch, the exe on disk has TO's published sha256, the
# relaunched process runs from that path and deletes ProjectColony.old.exe, and the next start says "running v<TO>"
# and "up to date". Prints "REALINSTALL OK <n> checks" or "REALINSTALL BAD <failed>/<n>".
# cloudtest --committed --os windows --timeout 30 --artifacts "build/*.log,build/*.png" -- "FROM=v0.2.8 TO=v0.2.9 bash tools/cloud_updater_real_install_win.sh"
set -u
export MSYS_NO_PATHCONV=1
FROM=${FROM:?FROM=vX.Y.Z (the published build that updates itself)}
TO=${TO:?TO=vX.Y.Z (must be the latest release)}
REPO=https://github.com/Owen-Silva/project-colony
API=https://api.github.com/repos/Owen-Silva/project-colony/releases/latest
mkdir -p build
winpath() { cygpath -m "$PWD/$1"; }
sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
N=0; BADN=0
check() {   # $1 = label, $2 = 0 when ok
	N=$((N + 1))
	if [ "$2" = "0" ]; then echo "CHECK ok   $1"; else echo "CHECK FAIL $1"; BADN=$((BADN + 1)); fi
}
haslog() { grep -qF -- "$2" "$1"; echo $?; }

LATEST=$(curl -sS -H "User-Agent: ProjectColony-Updater" "$API" | grep -m1 '"tag_name"' | sed 's/.*"tag_name": *"\([^"]*\)".*/\1/')
echo "latest release per API: $LATEST"
check "latest release is $TO" "$([ "$LATEST" = "$TO" ]; echo $?)"
published_sha() { curl -sSfL "$REPO/releases/download/$1/ProjectColony.exe.sha256" | tr -d '\r' | awk '{print tolower($1); exit}'; }
SHA_FROM=$(published_sha "$FROM"); SHA_TO=$(published_sha "$TO")
echo "published sha256: $FROM $SHA_FROM | $TO $SHA_TO"
check "both published sha256 are 64 hex and differ" "$([ ${#SHA_FROM} = 64 ] && [ ${#SHA_TO} = 64 ] && [ "$SHA_FROM" != "$SHA_TO" ]; echo $?)"
curl -sSfL -o build/from.exe "$REPO/releases/download/$FROM/ProjectColony.exe"
check "downloaded $FROM exe has its published sha256" "$([ "$(sha build/from.exe)" = "$SHA_FROM" ]; echo $?)"

pass() {   # $1 = headless | windowed
	local m=$1 d="run_$1" log="build/ri_$1_old.log" new="build/ri_$1_new.log" flag="" s e pid now gone i
	[ "$m" = headless ] && flag="--headless"
	mkdir -p "$d"; cp build/from.exe "$d/ProjectColony.exe"
	echo "== $m: $FROM --update-auto, real release"
	s=$(date +%s)
	timeout 420 "$d/ProjectColony.exe" $flag --update-auto --log-file "$(winpath "$log")" >"build/ri_$m.out" 2>&1
	e=$?
	echo "$m: old exe exit=$e after $(( $(date +%s) - s )) s"
	cat "build/ri_$m.out" >>"$log"
	grep -ah "UPDATER:" "$log" | awk '!seen[$0]++' | sed 's/^/   /'
	check "$m old run exited by itself (exit 0)" "$([ "$e" = 0 ]; echo $?)"
	check "$m started as $FROM" "$(haslog "$log" "UPDATER: running $FROM")"
	check "$m found $TO" "$(haslog "$log" "UPDATER: update available $TO")"
	check "$m sha256 verified = published" "$(haslog "$log" "UPDATER: sha256 ok $SHA_TO")"
	check "$m installed $TO and relaunched" "$(haslog "$log" "UPDATER: installed $TO, launched pid")"
	now=$(sha "$d/ProjectColony.exe")
	echo "$m: exe on disk $now"
	check "$m exe on disk has the published $TO sha256" "$([ "$now" = "$SHA_TO" ]; echo $?)"
	gone=1
	for i in $(seq 1 60); do
		if [ ! -e "$d/ProjectColony.old.exe" ]; then gone=0; break; fi
		sleep 1
	done
	check "$m relaunched exe deleted ProjectColony.old.exe (~$i s)" "$gone"
	check "$m no .download.tmp left" "$([ ! -e "$d/ProjectColony.download.tmp" ]; echo $?)"
	pid=$(sed -nE 's/.*launched pid ([0-9]+).*/\1/p' "$log" | tail -1)
	sleep 12
	local path=""
	[ -n "$pid" ] && path=$(powershell -NoProfile -Command "(Get-Process -Id $pid -ErrorAction SilentlyContinue).Path" | tr -d '\r')
	echo "$m: relaunched pid ${pid:-none} path ${path:-not running}"
	check "$m relaunched process is still running from the same path" "$([ -n "$path" ] && [ "$(cygpath -m "$path" | tr A-Z a-z)" = "$(winpath "$d/ProjectColony.exe" | tr A-Z a-z)" ]; echo $?)"
	if [ "$m" = windowed ]; then   # information only: what the relaunched game shows
		powershell -NoProfile -Command "Add-Type -AssemblyName System.Windows.Forms,System.Drawing; \$b=[System.Windows.Forms.Screen]::PrimaryScreen.Bounds; \$i=New-Object System.Drawing.Bitmap \$b.Width,\$b.Height; \$g=[System.Drawing.Graphics]::FromImage(\$i); \$g.CopyFromScreen(0,0,0,0,\$i.Size); \$i.Save('$(winpath build/ri_windowed_relaunched.png)')"
	fi
	[ -n "$path" ] && taskkill /PID "$pid" /F >/dev/null 2>&1
	sleep 2
	timeout 90 "$d/ProjectColony.exe" --headless --update-exit-after-check --log-file "$(winpath "$new")" >"build/ri_$m.new.out" 2>&1
	e=$?
	cat "build/ri_$m.new.out" >>"$new"
	echo "$m: next start exit=$e"
	grep -ah "UPDATER:" "$new" | awk '!seen[$0]++' | sed 's/^/   /'
	check "$m next start: running $TO" "$(haslog "$new" "UPDATER: running $TO")"
	check "$m next start: up to date" "$(haslog "$new" "UPDATER: up to date (latest $TO)")"
}
pass headless
pass windowed

SE=$(cat build/ri_*.log | grep -ac 'SCRIPT ERROR')
grep -ahE "SCRIPT ERROR|^ERROR:" build/ri_*.log | sort | uniq -c | head -10
check "no SCRIPT ERROR in any run ($SE)" "$([ "$SE" = 0 ]; echo $?)"
if [ "$BADN" = 0 ]; then echo "REALINSTALL OK $N checks"; else echo "REALINSTALL BAD $BADN/$N"; exit 1; fi
