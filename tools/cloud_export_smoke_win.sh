#!/usr/bin/env bash
# Windows export + smoke on cloud (cloudtest --os windows, Git Bash): installs Godot 4.7.2 win64 + export templates,
# exports the "Windows Desktop" preset to build/ProjectColony.exe, then runs THAT exe three ways:
#   1. headless, title screen, --quit-after 1500 frames
#   2. headless, --no-title --seed=424242 (starts a new world straight away), --quit-after 4000 frames, first song
#      5 s in (--music-first=5) so a song is always playing at quit (the v0.1.5 "resources still in use" leak)
#   3. windowed (runner desktop; GL compat, ANGLE fallback), --no-title --seed=424242, 40 s timebox
# Greps every log for SCRIPT ERROR / ERROR: / crash / missing-resource lines and prints "SMOKE OK" or "SMOKE BAD".
# cloudtest --committed --os windows --timeout 30 --artifacts "build/**" -- "bash tools/cloud_export_smoke_win.sh"
set -u
mkdir -p build gd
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
ls "$TPL"

"$G" --headless --path . --import >build/import.log 2>&1
"$G" --headless --path . --export-release "Windows Desktop" build/ProjectColony.exe >build/export.log 2>&1
echo "export exit: $?"
grep -iE "error|warn" build/export.log | head -20
if [ ! -s build/ProjectColony.exe ]; then
	tail -20 build/export.log
	echo "EXPORT BAD"
	echo "SMOKE BAD"
	exit 1
fi
ls -la build
echo "EXPORT OK $(stat -c %s build/ProjectColony.exe) $(sha256sum build/ProjectColony.exe | cut -d' ' -f1)"

# Run the exported exe from a folder with nothing else in it (proves the pck is embedded).
mkdir -p run && cp build/ProjectColony.exe run/
BAD=0
check() {   # $1 = label, $2 = log file, $3 = exit code
# Not game faults: no audio device on the runner (WASAPI), and shutdown noise when the 40 s timebox kills the window run.
NOISE="WASAPI|HRESULT|Unreferenced static string|leaked at exit|PagedAllocator"
	local n
	n=$(grep -iE "SCRIPT ERROR|^ERROR:|USER ERROR|crash|Failed to load|Cannot open file|Resource file not found|No loader found|Parse Error" "$2" | grep -vcE "$NOISE")
	echo "[$1] exit=$3 bad_lines=$n log_lines=$(wc -l <"$2")"
	grep -iE "SCRIPT ERROR|^ERROR:|USER ERROR|crash|Failed to load|Cannot open file|Resource file not found|No loader found|Parse Error" "$2" | grep -vE "$NOISE" | head -15
	tail -6 "$2"
	if [ "$n" != "0" ]; then BAD=1; fi
}
S=$(date +%s)
timeout 120 run/ProjectColony.exe --headless --quit-after 1500 --log-file "$PWD/build/smoke_title.log" >build/smoke_title.out 2>&1
E=$?; echo "title run took $(( $(date +%s) - S )) s"
cat build/smoke_title.out >>build/smoke_title.log
check title build/smoke_title.log $E
[ "$E" = "0" ] || BAD=1

S=$(date +%s)
timeout 240 run/ProjectColony.exe --headless --no-title --seed=424242 --quit-after 4000 --music-first=5 --log-file "$PWD/build/smoke_world.log" >build/smoke_world.out 2>&1
E=$?; echo "new-world headless run took $(( $(date +%s) - S )) s"
cat build/smoke_world.out >>build/smoke_world.log
check world build/smoke_world.log $E
[ "$E" = "0" ] || BAD=1

S=$(date +%s)
timeout 40 run/ProjectColony.exe --no-title --seed=424242 --log-file "$PWD/build/smoke_window.log" >build/smoke_window.out 2>&1
E=$?; echo "windowed run took $(( $(date +%s) - S )) s (exit 124 = still running at the 40 s timebox, expected)"
cat build/smoke_window.out >>build/smoke_window.log
grep -iE "OpenGL|ANGLE|Vulkan|D3D|renderer|video adapter" build/smoke_window.log | head -5
check window build/smoke_window.log $E
if [ "$E" != "0" ] && [ "$E" != "124" ]; then BAD=1; fi

ls run "$(cygpath "$APPDATA")/Godot/app_userdata/Project Colony" 2>/dev/null | head
if [ "$BAD" = "0" ]; then echo "SMOKE OK"; else echo "SMOKE BAD"; exit 1; fi
