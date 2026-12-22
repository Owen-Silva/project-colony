#!/usr/bin/env bash
# Updater end-to-end on a Windows runner (cloudtest --os windows, Git Bash). Exports the game twice (v0.0.1, v0.0.2:
# the version line is set in the RUNNER's project.godot only), serves a fake releases/latest JSON + the v0.0.2 exe +
# its .sha256 with python -m http.server, then:
#   A. runs v0.0.1 with --update-url=<fake> --update-auto: it must download, verify, swap and relaunch itself;
#      the exe on disk must then hash as v0.0.2 and the relaunched exe must delete ProjectColony.old.exe;
#   B. starts the updated exe again: it must print "running v0.0.2" and "up to date";
#   C. a planted ProjectColony.old.exe is deleted on the next start;
#   D. a release whose .sha256 does not match: the update fails, the old exe stays byte-identical, no temp file left.
# Prints "E2E OK <n> checks" or "E2E BAD <failed>/<n>". Logs: build/e2e_*.log.
# cloudtest --committed --os windows --keep-run --timeout 40 --artifacts "build/*.log" -- "bash tools/cloud_updater_e2e_win.sh"
set -u
export MSYS_NO_PATHCONV=1
mkdir -p build gd
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
curl -sSL -o gd/g.zip "$REL/Godot_v4.7.2-stable_win64.exe.zip" || { echo "godot download failed"; echo "E2E BAD"; exit 1; }
7z x -y -ogd gd/g.zip >/dev/null
G=gd/Godot_v4.7.2-stable_win64_console.exe
[ -f "$G" ] || G=gd/Godot_v4.7.2-stable_win64.exe
TPL="$(cygpath "$APPDATA")/Godot/export_templates/4.7.2.stable"
mkdir -p "$TPL"
curl -sSL -o gd/tpl.zip "$REL/Godot_v4.7.2-stable_export_templates.tpz" || { echo "template download failed"; echo "E2E BAD"; exit 1; }
7z x -y -ogd/tpl gd/tpl.zip "templates/windows_*" "templates/version.txt" >/dev/null
cp -r gd/tpl/templates/. "$TPL/"

if [ ! -f export_presets.cfg ]; then   # before lane export lands on this branch: the same preset, runner-only
	cat >export_presets.cfg <<'EOF'
[preset.0]

name="Windows Desktop"
platform="Windows Desktop"
runnable=true
dedicated_server=false
custom_features=""
export_filter="all_resources"
include_filter=""
exclude_filter="tests/*, tools/*, build/*, dist/*, .cloudtest/*, gd/*, srv*/*, run/*"
export_path="build/ProjectColony.exe"
encrypt_pck=false
encrypt_directory=false
script_export_mode=2

[preset.0.options]

custom_template/debug=""
custom_template/release=""
debug/export_console_wrapper=0
binary_format/embed_pck=true
texture_format/s3tc_bptc=true
texture_format/etc2_astc=false
binary_format/architecture="x86_64"
codesign/enable=false
application/modify_resources=false
application/product_name="Project Colony"
EOF
	echo "export_presets.cfg: runner-only copy"
fi

set_version() {
	sed -i '/^config\/version=/d' project.godot
	sed -i "s/^\[application\]\$/[application]\n\nconfig\/version=\"$1\"/" project.godot
	grep -n "config/version" project.godot
}
export_as() {   # $1 = version, $2 = out dir
	set_version "$1"
	mkdir -p "$2"
	bash tools/godot_import.sh "$G" . "build/import_$1.log" || exit 1
	"$G" --headless --path . --export-release "Windows Desktop" "$2/ProjectColony.exe" >"build/export_$1.log" 2>&1
	if [ ! -s "$2/ProjectColony.exe" ]; then tail -20 "build/export_$1.log"; echo "EXPORT $1 BAD"; echo "E2E BAD"; exit 1; fi
	echo "EXPORT $1 OK $(stat -c %s "$2/ProjectColony.exe") $(sha256sum "$2/ProjectColony.exe" | cut -d' ' -f1)"
}
export_as 0.0.1 build/v1
export_as 0.0.2 build/v2
git checkout -- project.godot 2>/dev/null
SHA1=$(sha256sum build/v1/ProjectColony.exe | cut -d' ' -f1)
SHA2=$(sha256sum build/v2/ProjectColony.exe | cut -d' ' -f1)

PORT=8765
BASE="http://127.0.0.1:$PORT"
mk_srv() {   # $1 = dir, $2 = sha text to serve
	mkdir -p "$1"
	cp build/v2/ProjectColony.exe "$1/"
	echo "$2  ProjectColony.exe" >"$1/ProjectColony.exe.sha256"
	cat >"$1/latest.json" <<EOF
{"tag_name": "v0.0.2", "draft": false, "prerelease": false, "html_url": "$BASE/release",
 "assets": [{"name": "ProjectColony.exe", "browser_download_url": "$BASE/$1/ProjectColony.exe"},
            {"name": "ProjectColony.exe.sha256", "browser_download_url": "$BASE/$1/ProjectColony.exe.sha256"}]}
EOF
}
mk_srv srv "$SHA2"
mk_srv srvbad "$SHA1"
python -m http.server $PORT --bind 127.0.0.1 >build/e2e_http.log 2>&1 &
HTTP_PID=$!
sleep 3
curl -s "$BASE/srv/latest.json" | head -c 200; echo

N=0; BADN=0
check() {   # $1 = label, $2 = 0 when ok
	N=$((N + 1))
	if [ "$2" = "0" ]; then echo "CHECK ok   $1"; else echo "CHECK FAIL $1"; BADN=$((BADN + 1)); fi
}
haslog() { grep -q "$2" "$1"; echo $?; }
winpath() { cygpath -m "$PWD/$1"; }

# --- A: v0.0.1 updates itself -----------------------------------------------------------------------------------
mkdir -p run && cp build/v1/ProjectColony.exe run/
S=$(date +%s)
timeout 240 run/ProjectColony.exe --headless --update-url="$BASE/srv/latest.json" --update-auto --log-file "$(winpath build/e2e_old.log)" >build/e2e_old.out 2>&1
E=$?
echo "A: old exe exit=$E after $(( $(date +%s) - S )) s"
cat build/e2e_old.out >>build/e2e_old.log
grep "UPDATER" build/e2e_old.log
check "A old run exited by itself (exit 0)" "$([ "$E" = "0" ]; echo $?)"
check "A saw v0.0.2" "$(haslog build/e2e_old.log 'update available v0.0.2')"
check "A sha256 verified" "$(haslog build/e2e_old.log "sha256 ok $SHA2")"
check "A installed + relaunched" "$(haslog build/e2e_old.log 'installed v0.0.2, launched pid')"
NOW=$(sha256sum run/ProjectColony.exe | cut -d' ' -f1)
echo "A: exe on disk $NOW (v1 $SHA1, v2 $SHA2)"
check "A exe on disk is v0.0.2" "$([ "$NOW" = "$SHA2" ]; echo $?)"
GONE=1
for i in $(seq 1 40); do
	if [ ! -e run/ProjectColony.old.exe ]; then GONE=0; break; fi
	sleep 1
done
echo "A: .old.exe gone=$([ $GONE = 0 ] && echo yes || echo no) after ~$i s; run/: $(ls run | tr '\n' ' ')"
check "A relaunched exe deleted ProjectColony.old.exe" "$GONE"
check "A no .download.tmp left" "$([ ! -e run/ProjectColony.download.tmp ]; echo $?)"
NPID=$(sed -nE 's/.*launched pid ([0-9]+).*/\1/p' build/e2e_old.log | tail -1)
tasklist //FI "PID eq $NPID" 2>/dev/null | grep -i colony
[ -n "$NPID" ] && taskkill //PID "$NPID" //F >/dev/null 2>&1
sleep 2

# --- B: the updated exe is v0.0.2 and up to date ------------------------------------------------------------------
timeout 25 run/ProjectColony.exe --headless --update-url="$BASE/srv/latest.json" --update-exit-after-check --log-file "$(winpath build/e2e_new.log)" >build/e2e_new.out 2>&1
E=$?; echo "B: exit=$E"
cat build/e2e_new.out >>build/e2e_new.log
grep "UPDATER" build/e2e_new.log
check "B exited by itself after the check (exit 0)" "$([ "$E" = "0" ]; echo $?)"
check "B updated exe prints running v0.0.2" "$(haslog build/e2e_new.log 'UPDATER: running v0.0.2')"
check "B updated exe is up to date" "$(haslog build/e2e_new.log 'up to date (latest v0.0.2)')"

# --- C: a leftover .old.exe is deleted on the next start ----------------------------------------------------------
cp build/v1/ProjectColony.exe run/ProjectColony.old.exe
timeout 20 run/ProjectColony.exe --headless --update-url="$BASE/srv/latest.json" --update-exit-after-check --log-file "$(winpath build/e2e_clean.log)" >build/e2e_clean.out 2>&1
cat build/e2e_clean.out >>build/e2e_clean.log
grep "UPDATER" build/e2e_clean.log
check "C planted .old.exe removed on start" "$([ ! -e run/ProjectColony.old.exe ]; echo $?)"
check "C log says removed" "$(haslog build/e2e_clean.log 'removed old exe ProjectColony.old.exe')"

# --- D: checksum mismatch keeps the old exe -----------------------------------------------------------------------
mkdir -p runbad && cp build/v1/ProjectColony.exe runbad/
timeout 60 runbad/ProjectColony.exe --headless --update-url="$BASE/srvbad/latest.json" --update-auto --log-file "$(winpath build/e2e_bad.log)" >build/e2e_bad.out 2>&1
echo "D: exit=$? (124 expected: the game keeps running after a failed update)"
cat build/e2e_bad.out >>build/e2e_bad.log
grep "UPDATER" build/e2e_bad.log
check "D mismatch reported" "$(haslog build/e2e_bad.log 'FAILED: Download was damaged')"
check "D old exe untouched" "$([ "$(sha256sum runbad/ProjectColony.exe | cut -d' ' -f1)" = "$SHA1" ]; echo $?)"
check "D no temp / old files left" "$([ ! -e runbad/ProjectColony.download.tmp ] && [ ! -e runbad/ProjectColony.old.exe ]; echo $?)"

kill $HTTP_PID 2>/dev/null
grep -E "SCRIPT ERROR|^ERROR:" build/e2e_*.log | head -10
SE=$(cat build/e2e_*.log | grep -c 'SCRIPT ERROR')
echo "script errors: $SE"
check "no SCRIPT ERROR in any exported run" "$([ "$SE" = "0" ]; echo $?)"
if [ "$BADN" = "0" ]; then echo "E2E OK $N checks"; else echo "E2E BAD $BADN/$N"; exit 1; fi
