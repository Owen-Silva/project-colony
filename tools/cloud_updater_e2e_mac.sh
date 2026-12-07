#!/usr/bin/env bash
# Updater end-to-end on a macOS runner (GitHub Actions macos-latest, run by .github/workflows/release.yml on release-test
# pushes after the smoke; bash 3.2 compatible, no GNU timeout). Exports the game twice with tools/cloud_export_mac.sh
# (v0.0.1, v0.0.2: the version line is set in the RUNNER's project.godot only, plus
# application/run/flush_stdout_on_print=true so every log line is on disk even when a run is stopped), packages v0.0.2
# with the release packaging (cloud_export_mac.sh --package), serves a fake releases/latest JSON (Mac zip + .sha256 and
# Windows decoys) with python3 -m http.server, then:
#   A. v0.0.1 in a new world (--no-title) with --update-url=<fake> --update-auto: it must pick the Mac zip, verify it,
#      unpack it, save the world, swap the bundle and relaunch itself with `open -n`; the app on disk must then be the
#      v0.0.2 export file for file, the relaunched v0.0.2 must start (its log, its process) and delete the .old.app,
#      and the world save written just before the swap must still be there, byte-identical, holding the seed;
#   B. the updated app started again prints "running v0.0.2" and "up to date", and its title screen takes that save in
#      as a world (worlds/<id>/world.json byte-identical to it);
#   C. a planted "Project Colony.old.app" and a stale ".Project Colony.update" folder are deleted on the next start;
#   D. a release whose .sha256 does not match: the update fails, the app stays byte-identical, nothing left behind;
#   E. an app in a folder it cannot write to never tries: manual-download mode, app untouched.
# Prints "E2E OK <n> checks" or "E2E BAD <failed>/<n>: <failing checks>". Logs: build/e2e/*.log.
set -u
E2=build/e2e
mkdir -p "$E2"
UD="$HOME/Library/Application Support/Godot/app_userdata/Project Colony"
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
timebox() {   # <seconds> <cmd...>: the command's exit code, or 124 when it was still running at the timebox (then killed)
	local secs=$1 pid end
	shift
	"$@" &
	pid=$!
	end=$(( $(date +%s) + secs ))   # wall clock: a loop count drifts on a slow runner
	while kill -0 "$pid" 2>/dev/null; do
		if [ "$(date +%s)" -ge "$end" ]; then
			kill -TERM "$pid" 2>/dev/null
			sleep 3
			kill -KILL "$pid" 2>/dev/null
			wait "$pid" 2>/dev/null
			return 124
		fi
		sleep 0.2
	done
	wait "$pid"
}
set_setting() {   # <section line> <key> <value>: replace or add a line in the runner's project.godot
	awk -v sec="$1" -v k="$2" -v v="$3" '
		index($0, k "=") == 1 { next }
		{ print }
		$0 == sec { print ""; print k "=" v }' project.godot >project.godot.tmp && mv project.godot.tmp project.godot
}
export_as() {   # <version> <out dir>
	set_setting "[application]" "config/version" "\"$1\""
	set_setting "[application]" "run/flush_stdout_on_print" "true"
	grep -n 'config/version\|flush_stdout' project.godot
	COLONY_EXPORT_LOG="$E2/export_$1" bash tools/cloud_export_mac.sh "$2/Project Colony.app" >"$E2/export_$1.out" 2>&1
	local ok
	ok=$(grep -E '^EXPORT OK ' "$E2/export_$1.out" | tail -1)
	if [ -z "$ok" ]; then tail -30 "$E2/export_$1.out"; echo "EXPORT $1 BAD"; echo "E2E BAD export $1"; exit 1; fi
	echo "EXPORT $1: $ok"
}
export_as 0.0.1 "$E2/v1"
export_as 0.0.2 "$E2/v2"
git checkout -- project.godot 2>/dev/null
T1=$(bash tools/cloud_export_mac.sh --tree-sha "$E2/v1/Project Colony.app")
T2=$(bash tools/cloud_export_mac.sh --tree-sha "$E2/v2/Project Colony.app")
echo "tree v0.0.1 $T1"
echo "tree v0.0.2 $T2"
[ "$T1" != "$T2" ] || { echo "E2E BAD v1 and v2 exports are identical"; exit 1; }

PORT=8765
BASE="http://127.0.0.1:$PORT"
SRV="$E2/srv"
mkdir -p "$SRV"
bash tools/cloud_export_mac.sh --package "$E2/v2/Project Colony.app" tools/playtest_README_mac.txt "$SRV/ProjectColony-macos.zip"
ZSHA=$(sha "$SRV/ProjectColony-macos.zip")
printf '%s' "$ZSHA" >"$SRV/ProjectColony-macos.zip.sha256"
printf '%s' "$(sha tools/release_notes.md)" >"$SRV/bad.sha256"
mk_json() {   # <file> <sha asset file>: Windows decoys point at files that do not exist (a Mac must never ask for them)
	cat >"$1" <<EOF
{"tag_name": "v0.0.2", "draft": false, "prerelease": false, "html_url": "$BASE/release",
 "assets": [{"name": "ProjectColony.exe", "browser_download_url": "$BASE/$SRV/missing/ProjectColony.exe"},
            {"name": "ProjectColony.exe.sha256", "browser_download_url": "$BASE/$SRV/missing/ProjectColony.exe.sha256"},
            {"name": "ProjectColony-v0.0.2-macos.zip", "browser_download_url": "$BASE/$SRV/missing/tagged.zip"},
            {"name": "ProjectColony-macos.zip", "browser_download_url": "$BASE/$SRV/ProjectColony-macos.zip"},
            {"name": "ProjectColony-macos.zip.sha256", "browser_download_url": "$BASE/$SRV/$2"}]}
EOF
}
mk_json "$SRV/latest.json" ProjectColony-macos.zip.sha256
mk_json "$SRV/latest_bad.json" bad.sha256
python3 -m http.server $PORT --bind 127.0.0.1 >"$E2/http.log" 2>&1 &
HTTP_PID=$!
sleep 3
curl -s "$BASE/$SRV/latest.json" | head -c 160; echo

N=0; BADN=0; FAILED=""
check() {   # <label> <0 when ok>
	N=$((N + 1))
	if [ "$2" = "0" ]; then echo "CHECK ok   $1"; else echo "CHECK FAIL $1"; BADN=$((BADN + 1)); FAILED="$FAILED; $1"; fi
}
haslog() { grep -qF -- "$2" "$1"; echo $?; }
ok() { if "$@"; then echo 0; else echo 1; fi; }
procs() { pgrep -f "$1/Contents/MacOS/Project Colony" | tr '\n' ' '; }

# --- A: v0.0.1 in a world updates itself ---------------------------------------------------------------------------
rm -rf "$UD/saves" "$UD/worlds" "$UD/logs" run_e2e
mkdir -p run_e2e && ditto "$E2/v1/Project Colony.app" "run_e2e/Project Colony.app"
APP="$PWD/run_e2e/Project Colony.app"
S=$(date +%s)
timebox 300 "$APP/Contents/MacOS/Project Colony" --headless --no-title --seed=424242 --update-url="$BASE/$SRV/latest.json" \
	--update-auto --log-file "$PWD/$E2/e2e_old.log" >"$E2/e2e_old.out" 2>&1
E=$?
echo "A: old app exit=$E after $(( $(date +%s) - S )) s"
cat "$E2/e2e_old.out" >>"$E2/e2e_old.log"
grep "UPDATER" "$E2/e2e_old.log"
check "A old run exited by itself (exit 0)" "$(ok [ "$E" = "0" ])"
check "A saw v0.0.2" "$(haslog "$E2/e2e_old.log" 'update available v0.0.2')"
check "A sha256 verified" "$(haslog "$E2/e2e_old.log" "sha256 ok $ZSHA")"
check "A downloaded the Mac zip, never a Windows file" \
	"$(ok grep -q "GET /$SRV/ProjectColony-macos.zip " "$E2/http.log")"
check "A asked for nothing missing" "$(ok sh -c "! grep -q 'GET /$SRV/missing/' '$E2/http.log'")"
check "A unpacked" "$(haslog "$E2/e2e_old.log" 'unpacked Project Colony.app')"
check "A saved the world before the swap" "$(haslog "$E2/e2e_old.log" 'saved world before update (ok)')"
check "A installed + relaunched" "$(haslog "$E2/e2e_old.log" 'installed v0.0.2, launched pid')"
NOW=$(bash tools/cloud_export_mac.sh --tree-sha "$APP")
echo "A: app on disk $NOW"
check "A app on disk is the v0.0.2 export, file for file" "$(ok [ "$NOW" = "$T2" ])"
plutil -p "$APP/Contents/Info.plist" | grep CFBundleShortVersionString
check "A Info.plist says 0.0.2" "$(ok sh -c "plutil -p '$APP/Contents/Info.plist' | grep -q 'CFBundleShortVersionString\" => \"0.0.2\"'")"
GONE=1
for i in $(seq 1 60); do
	if [ ! -e "run_e2e/Project Colony.old.app" ]; then GONE=0; break; fi
	sleep 1
done
echo "A: .old.app gone=$([ $GONE = 0 ] && echo yes || echo no) after ~$i s; run_e2e/: $(ls -a run_e2e | tr '\n' ' ')"
check "A relaunched app deleted Project Colony.old.app" "$GONE"
check "A no stage folder left" "$(ok [ ! -e "run_e2e/.Project Colony.update" ])"
sleep 3
NPIDS=$(procs "$APP")
echo "A: processes of the updated app: ${NPIDS:-none}"
NPID=$(echo "$NPIDS" | awk '{print $1}')
NARGS=$( [ -n "$NPID" ] && ps -o args= -p "$NPID" )
echo "A: relaunched args: $NARGS"
check "A relaunched process runs from the app" "$(ok [ -n "$NPID" ])"
check "A relaunch kept the world args, dropped --update-auto" \
	"$(ok sh -c "echo \"\$1\" | grep -q -- '--no-title' && echo \"\$1\" | grep -q -- '--seed=424242' && ! echo \"\$1\" | grep -q -- '--update-auto'" _ "$NARGS")"
NLOG="$UD/logs/godot.log"
ls -la "$UD/logs" 2>/dev/null
grep "UPDATER" "$NLOG" 2>/dev/null
cp "$NLOG" "$E2/e2e_relaunched.log" 2>/dev/null
check "A relaunched app logged running v0.0.2" "$(haslog "$NLOG" 'UPDATER: running v0.0.2')"
check "A relaunched app logged removing the old app" "$(haslog "$NLOG" 'removed old app Project Colony.old.app')"
ls -la "$UD/saves" 2>/dev/null
SAVE=$(ls -t "$UD/saves"/auto_*.json 2>/dev/null | head -1)
SAVE_SHA=$( [ -n "$SAVE" ] && sha "$SAVE" )
echo "A: world save ${SAVE:-none} $(wc -c <"$SAVE" 2>/dev/null | tr -d ' ') bytes $SAVE_SHA"
check "A world save written" "$( [ -n "$SAVE" ] && [ -s "$SAVE" ]; echo $? )"
for p in $NPIDS; do kill -TERM "$p" 2>/dev/null; done
sleep 4
for p in $(procs "$APP"); do kill -KILL "$p" 2>/dev/null; done
check "A world save intact after the swap and relaunch" "$( [ -n "$SAVE" ] && [ "$(sha "$SAVE" 2>/dev/null)" = "$SAVE_SHA" ]; echo $? )"
check "A the save holds the world (seed 424242)" "$( [ -n "$SAVE" ] && grep -qE "\"seed\": ?\"424242\"" "$SAVE"; echo $? )"

# --- B: the updated app is v0.0.2, up to date, and the save survived ------------------------------------------------
# (Its title screen moves dev autosaves from saves/ into a world: saves/migrated/<file> + worlds/<id>/world.json.)
timebox 40 "$APP/Contents/MacOS/Project Colony" --headless --update-url="$BASE/$SRV/latest.json" --update-exit-after-check \
	--log-file "$PWD/$E2/e2e_new.log" >"$E2/e2e_new.out" 2>&1
E=$?; echo "B: exit=$E"
cat "$E2/e2e_new.out" >>"$E2/e2e_new.log"
grep "UPDATER" "$E2/e2e_new.log"
check "B exited by itself after the check (exit 0)" "$(ok [ "$E" = "0" ])"
check "B updated app prints running v0.0.2" "$(haslog "$E2/e2e_new.log" 'UPDATER: running v0.0.2')"
check "B updated app is up to date" "$(haslog "$E2/e2e_new.log" 'up to date (latest v0.0.2)')"
WSAVE=""
for w in "$UD"/worlds/*/world.json; do
	[ -f "$w" ] && [ "$(sha "$w")" = "$SAVE_SHA" ] && WSAVE="$w"
done
ls -la "$UD/worlds" "$UD/saves/migrated" 2>/dev/null
echo "B: world made from the save: ${WSAVE:-none}"
check "B the updated game took the save in as a world, byte-identical" "$( [ -n "$WSAVE" ]; echo $? )"
check "B the original save kept in saves/migrated" \
	"$( [ -n "$SAVE" ] && [ "$(sha "$UD/saves/migrated/$(basename "$SAVE")" 2>/dev/null)" = "$SAVE_SHA" ]; echo $? )"

# --- C: leftovers are deleted on the next start ----------------------------------------------------------------------
ditto "$E2/v1/Project Colony.app" "run_e2e/Project Colony.old.app"
mkdir -p "run_e2e/.Project Colony.update/unpacked" && echo x >"run_e2e/.Project Colony.update/ProjectColony-macos.zip"
timebox 40 "$APP/Contents/MacOS/Project Colony" --headless --update-url="$BASE/$SRV/latest.json" --update-exit-after-check \
	--log-file "$PWD/$E2/e2e_clean.log" >"$E2/e2e_clean.out" 2>&1
cat "$E2/e2e_clean.out" >>"$E2/e2e_clean.log"
grep "UPDATER" "$E2/e2e_clean.log"
check "C planted .old.app removed on start" "$(ok [ ! -e "run_e2e/Project Colony.old.app" ])"
check "C stale stage folder removed on start" "$(ok [ ! -e "run_e2e/.Project Colony.update" ])"
check "C log says removed" "$(haslog "$E2/e2e_clean.log" 'removed old app Project Colony.old.app')"
check "C the app itself untouched" "$(ok [ "$(bash tools/cloud_export_mac.sh --tree-sha "$APP")" = "$T2" ])"

# --- D: checksum mismatch keeps the old app ------------------------------------------------------------------------
rm -rf runbad && mkdir -p runbad && ditto "$E2/v1/Project Colony.app" "runbad/Project Colony.app"
BAPP="$PWD/runbad/Project Colony.app"
timebox 60 "$BAPP/Contents/MacOS/Project Colony" --headless --update-url="$BASE/$SRV/latest_bad.json" --update-auto \
	--log-file "$PWD/$E2/e2e_bad.log" >"$E2/e2e_bad.out" 2>&1
echo "D: exit=$? (124 expected: the game keeps running after a failed update)"
cat "$E2/e2e_bad.out" >>"$E2/e2e_bad.log"
grep "UPDATER" "$E2/e2e_bad.log"
check "D mismatch reported" "$(haslog "$E2/e2e_bad.log" 'FAILED: Download was damaged')"
check "D app untouched" "$(ok [ "$(bash tools/cloud_export_mac.sh --tree-sha "$BAPP")" = "$T1" ])"
check "D no stage folder / old app left" "$( [ ! -e "runbad/.Project Colony.update" ] && [ ! -e "runbad/Project Colony.old.app" ]; echo $? )"

# --- E: a folder the app cannot write to: manual download, nothing touched --------------------------------------------
rm -rf runro && mkdir -p runro && ditto "$E2/v1/Project Colony.app" "runro/Project Colony.app"
chmod 555 runro
RAPP="$PWD/runro/Project Colony.app"
timebox 60 "$RAPP/Contents/MacOS/Project Colony" --headless --update-url="$BASE/$SRV/latest.json" --update-auto \
	--update-exit-after-check --log-file "$PWD/$E2/e2e_ro.log" >"$E2/e2e_ro.out" 2>&1
E=$?; echo "E: exit=$E"
cat "$E2/e2e_ro.out" >>"$E2/e2e_ro.log"
grep "UPDATER" "$E2/e2e_ro.log"
check "E exited by itself (exit 0)" "$(ok [ "$E" = "0" ])"
check "E says it cannot update itself (not_writable)" "$(haslog "$E2/e2e_ro.log" 'cannot update itself (not_writable)')"
check "E no download tried" "$(ok sh -c "! grep -q 'downloading v0.0.2' '$E2/e2e_ro.log'")"
check "E app untouched" "$(ok [ "$(bash tools/cloud_export_mac.sh --tree-sha "$RAPP")" = "$T1" ])"
chmod 755 runro

kill $HTTP_PID 2>/dev/null
for p in $(pgrep -f "Project Colony.app/Contents/MacOS/Project Colony"); do kill -KILL "$p" 2>/dev/null; done
grep -E "SCRIPT ERROR|^ERROR:" "$E2"/e2e_*.log | head -10
SE=$(cat "$E2"/e2e_*.log | grep -c 'SCRIPT ERROR')
echo "script errors: $SE"
check "no SCRIPT ERROR in any exported run" "$(ok [ "$SE" = "0" ])"
if [ "$BADN" = "0" ]; then echo "E2E OK $N checks"; else echo "E2E BAD $BADN/$N:${FAILED#;}"; exit 1; fi
