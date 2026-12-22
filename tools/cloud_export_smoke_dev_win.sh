#!/usr/bin/env bash
# Lane dev-channel: both Windows presets on a Windows runner (cloudtest --os windows, Git Bash). Installs Godot 4.7.2
# win64 + templates, exports "Windows Desktop" (as committed) to build/rel/ProjectColony.exe, then stamps the runner's
# project.godot (tools/dev_stamp.sh) and exports "Windows Dev" to build/dev/ProjectColony-dev.exe. Then:
#   1. user dirs: each exe run headless with the test-only --print-user-dir; the release exe must print
#      ".../Godot/app_userdata/Project Colony", the dev exe ".../Godot/app_userdata/Project Colony Dev".
#   2. dev exe smoke (same three runs as tools/cloud_export_smoke_win.sh 1-3): headless title, headless new world,
#      windowed new world (40 s timebox); every log grepped for SCRIPT ERROR / ERROR: / crash / missing-resource lines.
# The release exe's full smoke (incl. the server run) stays tools/cloud_export_smoke_win.sh.
# Prints "USERDIRS OK|BAD", "SMOKE OK|BAD". Logs: build/**.
# cloudtest --committed --os windows --timeout 30 --artifacts "build/**" -- "bash tools/cloud_export_smoke_dev_win.sh"
set -u
mkdir -p build/rel build/dev gd
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
curl -sSL -o gd/g.zip "$REL/Godot_v4.7.2-stable_win64.exe.zip" || { echo "godot download failed"; echo "SMOKE BAD"; exit 1; }
7z x -y -ogd gd/g.zip >/dev/null
G=gd/Godot_v4.7.2-stable_win64_console.exe
[ -f "$G" ] || G=gd/Godot_v4.7.2-stable_win64.exe
TPL="$(cygpath "$APPDATA")/Godot/export_templates/4.7.2.stable"
mkdir -p "$TPL"
curl -sSL -o gd/tpl.zip "$REL/Godot_v4.7.2-stable_export_templates.tpz" || { echo "template download failed"; echo "SMOKE BAD"; exit 1; }
7z x -y -ogd/tpl gd/tpl.zip "templates/windows_*" "templates/version.txt" >/dev/null
cp -r gd/tpl/templates/. "$TPL/"

bash tools/godot_import.sh "$G" . build/import.log || exit 1
"$G" --headless --path . --export-release "Windows Desktop" build/rel/ProjectColony.exe >build/export_rel.log 2>&1
echo "export release exit: $?"
bash tools/dev_stamp.sh | tee build/dev_stamp.txt
"$G" --headless --path . --export-release "Windows Dev" build/dev/ProjectColony-dev.exe >build/export_dev.log 2>&1
echo "export dev exit: $?"
grep -iE "error|warn" build/export_rel.log build/export_dev.log | head -20
for f in build/rel/ProjectColony.exe build/dev/ProjectColony-dev.exe; do
	if [ ! -s "$f" ]; then echo "EXPORT BAD $f"; echo "SMOKE BAD"; exit 1; fi
	echo "EXPORT OK $f $(stat -c %s "$f") $(sha256sum "$f" | cut -d' ' -f1)"
done

# Run each exe from a folder with nothing else in it (proves the pck is embedded).
mkdir -p run_rel run_dev
cp build/rel/ProjectColony.exe run_rel/ && cp build/dev/ProjectColony-dev.exe run_dev/
UD=ok
timeout 120 run_rel/ProjectColony.exe --headless --quit-after 300 --print-user-dir --log-file "$PWD/build/userdir_rel.log" >build/userdir_rel.out 2>&1
timeout 120 run_dev/ProjectColony-dev.exe --headless --quit-after 300 --print-user-dir --log-file "$PWD/build/userdir_dev.log" >build/userdir_dev.out 2>&1
R=$(grep -ah "^USER DIR: " build/userdir_rel.out build/userdir_rel.log | head -1 | tr -d '\r')
D=$(grep -ah "^USER DIR: " build/userdir_dev.out build/userdir_dev.log | head -1 | tr -d '\r')
echo "release exe: $R"
echo "dev exe:     $D"
echo "$R" | grep -qE "/Godot/app_userdata/Project Colony \(" || UD="BAD(release dir)"
echo "$D" | grep -qE "/Godot/app_userdata/Project Colony Dev \([0-9.]+-dev\.[0-9a-f]{7}\)" || UD="BAD(dev dir)"
grep -ah "UPDATER" build/userdir_rel.out build/userdir_dev.out | tr -d '\r' | head -6
echo "USERDIRS $UD"

BAD=0
[ "$UD" = "ok" ] || BAD=1
check() {   # $1 = label, $2 = log file, $3 = exit code
NOISE="WASAPI|HRESULT|Unreferenced static string|leaked at exit|PagedAllocator"
	local n
	n=$(grep -iE "SCRIPT ERROR|^ERROR:|USER ERROR|crash|Failed to load|Cannot open file|Resource file not found|No loader found|Parse Error" "$2" | grep -vcE "$NOISE")
	echo "[$1] exit=$3 bad_lines=$n log_lines=$(wc -l <"$2")"
	grep -iE "SCRIPT ERROR|^ERROR:|USER ERROR|crash|Failed to load|Cannot open file|Resource file not found|No loader found|Parse Error" "$2" | grep -vE "$NOISE" | head -15
	tail -4 "$2"
	if [ "$n" != "0" ]; then BAD=1; fi
}
timeout 120 run_dev/ProjectColony-dev.exe --headless --quit-after 1500 --log-file "$PWD/build/smoke_dev_title.log" >build/smoke_dev_title.out 2>&1
E=$?; cat build/smoke_dev_title.out >>build/smoke_dev_title.log
check dev_title build/smoke_dev_title.log $E
[ "$E" = "0" ] || BAD=1
timeout 240 run_dev/ProjectColony-dev.exe --headless --no-title --seed=424242 --quit-after 4000 --music-first=5 --log-file "$PWD/build/smoke_dev_world.log" >build/smoke_dev_world.out 2>&1
E=$?; cat build/smoke_dev_world.out >>build/smoke_dev_world.log
check dev_world build/smoke_dev_world.log $E
[ "$E" = "0" ] || BAD=1
timeout 40 run_dev/ProjectColony-dev.exe --no-title --seed=424242 --log-file "$PWD/build/smoke_dev_window.log" >build/smoke_dev_window.out 2>&1
E=$?; echo "windowed dev run exit $E (124 = still running at the 40 s timebox, expected)"
cat build/smoke_dev_window.out >>build/smoke_dev_window.log
check dev_window build/smoke_dev_window.log $E
if [ "$E" != "0" ] && [ "$E" != "124" ]; then BAD=1; fi

ROAM="$(cygpath "$APPDATA")/Godot/app_userdata"
echo "user dirs on the runner:"; ls "$ROAM"
echo "dev dir:"; ls "$ROAM/Project Colony Dev" 2>/dev/null | head
if [ "$BAD" = "0" ]; then echo "SMOKE OK userdirs=$UD"; else echo "SMOKE BAD userdirs=$UD"; exit 1; fi
