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
# Downloads, import and export have a time limit and are tried again (tools/try_twice.sh): normal is 10, 30 and 10 seconds.
bash tools/try_twice.sh 180 "The Godot download" --clear gd/g.zip -- curl -fsSL -o gd/g.zip "$REL/Godot_v4.7.2-stable_win64.exe.zip" || { echo "godot download failed"; echo "SMOKE BAD"; exit 1; }
7z x -y -ogd gd/g.zip >/dev/null
G=gd/Godot_v4.7.2-stable_win64_console.exe
[ -f "$G" ] || G=gd/Godot_v4.7.2-stable_win64.exe
TPL="$(cygpath "$APPDATA")/Godot/export_templates/4.7.2.stable"
mkdir -p "$TPL"
bash tools/try_twice.sh 180 "The download of the export templates" --clear gd/tpl.zip -- curl -fsSL -o gd/tpl.zip "$REL/Godot_v4.7.2-stable_export_templates.tpz" || { echo "template download failed"; echo "SMOKE BAD"; exit 1; }
7z x -y -ogd/tpl gd/tpl.zip "templates/windows_*" "templates/version.txt" >/dev/null
cp -r gd/tpl/templates/. "$TPL/"
ls "$TPL"

IMPORT_TIMEOUT=240 bash tools/godot_import.sh "$G" . build/import.log || exit 1
bash tools/try_twice.sh 180 "The Windows export" --clear build/ProjectColony.exe --log build/export.log -- "$G" --headless --path . --export-release "Windows Desktop" build/ProjectColony.exe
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

# 4. The exported exe as a headless world server: the editor binary makes a meta-only world (both share the user dir
# "Project Colony": no custom user dir in project.godot), the exe lands and hosts it with stdout redirected to a file
# (the READY line must reach that pipe while the server runs), the editor binary joins with this install's key (= the
# server's colony 0 = admin) and asks it to stop; the exe must exit 0 with "COLONY SERVER STOPPED" and a save.
# The client is the editor binary running tools/server_join_check.gd: the export excludes tools/*, so the exported exe
# cannot run that script.
SV="ok"
sv_bad() { [ "$SV" = "ok" ] && SV="BAD($1)"; BAD=1; }
timeout 120 "$G" --headless --path . -s tools/server_join_check.gd -- --create="Export Server" >build/server_create.log 2>&1
SID=$(grep -a "^CHECK WORLD " build/server_create.log | tr -d '\r' | awk '{print $3}')
if [ -z "$SID" ]; then
	tail -10 build/server_create.log
	sv_bad "no world made"
else
	SP=41795
	S=$(date +%s)
	timeout 300 run/ProjectColony.exe --headless --log-file "$PWD/build/server_export.log" -- --server "$SID" --port=$SP --name=Owner --civ=Owners >build/server_export.out 2>&1 &
	SRV=$!
	PIPE=no; LOGAT=0
	for i in $(seq 1 120); do
		if grep -aq "COLONY SERVER READY" build/server_export.out; then PIPE=yes; break; fi
		if [ "$LOGAT" = "0" ] && grep -aq "COLONY SERVER READY" build/server_export.log 2>/dev/null; then LOGAT=$i; fi
		if [ "$LOGAT" != "0" ] && [ $(( i - LOGAT )) -ge 15 ]; then break; fi
		kill -0 $SRV 2>/dev/null || break
		sleep 1
	done
	echo "server: READY on the pipe=$PIPE (log file had it after ${LOGAT} s; $(( $(date +%s) - S )) s since start)"
	grep -a "COLONY SERVER\|Project Colony server" build/server_export.out build/server_export.log 2>/dev/null | tr -d '\r' | head -6
	if [ "$PIPE" = "no" ]; then
		if [ "$LOGAT" != "0" ]; then
			sv_bad "READY printed but not on the stdout pipe within 15 s: expected until application/run/flush_stdout_on_print=true is in project.godot"
		else
			sv_bad "no READY line in 120 s"
		fi
	fi
	if kill -0 $SRV 2>/dev/null; then
		timeout 120 "$G" --headless --path . -s tools/server_join_check.gd -- --join --port=$SP --stop --timeout=90 >build/server_join.log 2>&1
		grep -a "^CHECK " build/server_join.log | tr -d '\r'
		grep -aq "^CHECK JOIN OK pid=0 admin=true stop=true" build/server_join.log || sv_bad "the admin join/stop failed"
		for _ in $(seq 1 60); do kill -0 $SRV 2>/dev/null || break; sleep 1; done
	fi
	if kill -0 $SRV 2>/dev/null; then
		kill $SRV 2>/dev/null; wait $SRV; SE=999
	else
		wait $SRV; SE=$?
	fi
	echo "server exe exit: $SE ($(( $(date +%s) - S )) s)"
	cat build/server_export.out >>build/server_export.log
	check server build/server_export.log $SE
	[ "$SE" = "0" ] || sv_bad "exe exit $SE"
	grep -aq "COLONY SERVER STOPPED world=$SID" build/server_export.log || sv_bad "no STOPPED line"
	timeout 120 "$G" --headless --path . -s tools/server_join_check.gd -- --saved="$SID" >build/server_saved.log 2>&1
	grep -a "^CHECK " build/server_saved.log | tr -d '\r'
	grep -aq "^CHECK SAVED yes" build/server_saved.log || sv_bad "no save after the stop"
fi
[ "$SV" = "ok" ] || BAD=1

ls run "$(cygpath "$APPDATA")/Godot/app_userdata/Project Colony" 2>/dev/null | head
if [ "$BAD" = "0" ]; then echo "SMOKE OK server=$SV"; else echo "SMOKE BAD server=$SV"; exit 1; fi
