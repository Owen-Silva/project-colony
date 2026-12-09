#!/usr/bin/env bash
# macOS export + smoke (GitHub Actions macos-latest; bash 3.2 compatible, no GNU timeout). Exports the "macOS" preset
# with tools/cloud_export_mac.sh to build/Project Colony.app (prints its EXPORT OK line), copies the bundle to run/ with
# ditto and runs the binary inside it (Contents/MacOS/Project Colony) three ways:
#   1. headless, title screen, --quit-after 1500 frames
#   2. headless, --no-title --seed=424242 (starts a new world straight away), --quit-after 4000 frames, first song
#      5 s in (--music-first=5) so a song is always playing at quit (the v0.1.5 "resources still in use" leak)
#   3. windowed (runner desktop, GL compatibility), --no-title --seed=424242, 40 s timebox
# Greps every log for SCRIPT ERROR / ERROR: / crash / missing-resource lines and prints "SMOKE OK" or "SMOKE BAD".
# Run by .github/workflows/release.yml (job macos): bash tools/cloud_export_smoke_mac.sh
set -u
mkdir -p build
bash tools/cloud_export_mac.sh "build/Project Colony.app"
APP="build/Project Colony.app"
if [ ! -x "$APP/Contents/MacOS/Project Colony" ]; then echo "SMOKE BAD"; exit 1; fi

# timebox <seconds> <cmd...>: the command's exit code, or 124 when it was still running at the timebox (then killed).
timebox() {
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

# Run the app from a folder with nothing else in it (proves the pck travels inside the bundle).
rm -rf run && mkdir -p run && ditto "$APP" "run/Project Colony.app"
EXE="run/Project Colony.app/Contents/MacOS/Project Colony"
BAD=0
check() {   # $1 = label, $2 = log file, $3 = exit code
	# Not game faults: shutdown noise when the 40 s timebox stops the windowed run.
	local NOISE="Unreferenced static string|leaked at exit|PagedAllocator"
	local PAT="SCRIPT ERROR|^ERROR:|USER ERROR|crash|Failed to load|Cannot open file|Resource file not found|No loader found|Parse Error"
	local n
	n=$(grep -iE "$PAT" "$2" | grep -vcE "$NOISE")
	echo "[$1] exit=$3 bad_lines=$n log_lines=$(wc -l <"$2" | tr -d ' ')"
	grep -iE "$PAT" "$2" | grep -vE "$NOISE" | head -15
	tail -6 "$2"
	if [ "$n" != "0" ]; then BAD=1; fi
}
S=$(date +%s)
timebox 120 "$EXE" --headless --quit-after 1500 --log-file "$PWD/build/smoke_mac_title.log" >build/smoke_mac_title.out 2>&1
E=$?; echo "title run took $(( $(date +%s) - S )) s"
cat build/smoke_mac_title.out >>build/smoke_mac_title.log
check title build/smoke_mac_title.log $E
[ "$E" = "0" ] || BAD=1

S=$(date +%s)
timebox 240 "$EXE" --headless --no-title --seed=424242 --quit-after 4000 --music-first=5 --log-file "$PWD/build/smoke_mac_world.log" >build/smoke_mac_world.out 2>&1
E=$?; echo "new-world headless run took $(( $(date +%s) - S )) s"
cat build/smoke_mac_world.out >>build/smoke_mac_world.log
check world build/smoke_mac_world.log $E
grep -q "Project Colony: seed 424242" build/smoke_mac_world.log || { echo "[world] no 'seed 424242' line: the world never started"; BAD=1; }
[ "$E" = "0" ] || BAD=1

S=$(date +%s)
timebox 40 "$EXE" --no-title --seed=424242 --log-file "$PWD/build/smoke_mac_window.log" >build/smoke_mac_window.out 2>&1
E=$?; echo "windowed run took $(( $(date +%s) - S )) s (exit 124 = still running at the 40 s timebox, expected)"
cat build/smoke_mac_window.out >>build/smoke_mac_window.log
grep -iE "OpenGL|ANGLE|Metal|renderer|video adapter" build/smoke_mac_window.log | head -5
check window build/smoke_mac_window.log $E
if [ "$E" != "0" ] && [ "$E" != "124" ]; then BAD=1; fi

ls run "$HOME/Library/Application Support/Godot/app_userdata/Project Colony" 2>/dev/null | head
if [ "$BAD" = "0" ]; then echo "SMOKE OK"; else echo "SMOKE BAD"; exit 1; fi
