#!/usr/bin/env bash
# navy-n3 step 6: the 2-peer lockstep check for the air force on this OS (tools/qa/air_xplat.gd). A host and a client
# net/lockstep.gd in memory; the client recruits four planes at its home airport and sends AIR_ORDER strike, scout, base
# (re-base to the claim airport) and go through Sim.enqueue -> the real command stream, plus two refused AIR_ORDERs (a
# squad with no planes, op "loiter"); the host an AIR_ORDER for the client's squad (dropped). Same pattern as
# tools/cloud_navy_cmd_xplat.sh:
#   MODE=replay (default): runs it against the committed fixture (tools/qa/air_xplat.json; FIXTURE overrides):
#     every 30 turns host and client hashes must match each other AND the fixture's (recorded on Linux).
#   MODE=record: runs it with --out=xplat_out/air_xplat.json (no fixture compare); copy that file to
#     tools/qa/air_xplat.json to commit. Re-recorded 2026-12-18 on Linux (cloudtest run 50231254928, sim of da21ce07, navy-n10:
#     plane berths, per-airport squads, air vision/morale, patrol, carry; probe op "loiter"; 120 hashes, 3600 turns;
#     script errors 0, host = client at every checkpoint).
#     Re-recorded 12-23 on lane/join-5b a7716ad8f (run 20261223-203709-1a015f, 120 hashes, 3600 turns, end hash 2664202140;
#     script errors 0): every row moved, from turn 30. Rule 4ed0b804d (RES_COUNT 22 -> 27): the resource lists in the
#     colony and transport parts are five zeros longer. cbb1e4b8c (v0.2.11) still gives the old file. The army part (all
#     unit fields) is the same at every checkpoint on both trees (run 20261223-204513-591acf).
# Logs xplat_out/air_<os>.log; prints the AIRX lines, "script errors: N" and ONE verdict line:
#   AIR XPLAT ok os=<os> checked=N diff=0 fixture=<match|none> end=<hash> ...
#   AIR XPLAT FAIL os=<os> <reasons>
# Linux:   cloudtest --committed --timeout 30 --artifacts "xplat_out/**" -- "bash tools/cloud_air_xplat.sh"
# Windows: cloudtest --committed --os windows --timeout 40 --artifacts "xplat_out/**" -- "bash tools/cloud_air_xplat.sh"
# Record:  cloudtest --committed --timeout 30 --artifacts "xplat_out/**" -- "MODE=record bash tools/cloud_air_xplat.sh"
set -u
MODE=${MODE:-replay}
OUT=xplat_out
mkdir -p "$OUT"
ABS=$(pwd)
FX=${FIXTURE:-res://tools/qa/air_xplat.json}
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	Darwin*) OSN=macos; ZIP=Godot_v4.7.2-stable_macos.universal.zip; G=$GD/Godot.app/Contents/MacOS/Godot ;;
	*) echo "unknown OS $(uname -s)"; echo "AIR XPLAT FAIL unknown_os"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "AIR XPLAT FAIL no_godot"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "AIR XPLAT FAIL no_godot"; exit 1; }
echo "os=$OSN arch=$(uname -m) godot=$G"
git log --oneline -1 2>/dev/null
# Hang guard (as tools/cloud_ship_xplat.sh): kill Godot at the first Parse/Compile Error or after GD_MAX_MIN.
GD_MAX_MIN=${GD_MAX_MIN:-20}
gd_run() {
	local log=$1 pid n=0
	shift
	"$G" "$@" >"$log" 2>&1 &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		sleep 2
		n=$((n + 2))
		if grep -q "Parse Error\|Compile Error" "$log" 2>/dev/null; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL parse error, Godot killed: $log"
			grep -m3 -A2 "Parse Error\|Compile Error" "$log"
			break
		fi
		if [ "$n" -ge $((GD_MAX_MIN * 60)) ]; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL no exit after $GD_MAX_MIN min, Godot killed: $log"
			break
		fi
	done
	wait "$pid" 2>/dev/null
	return 0
}
bash tools/godot_import.sh "$G" . "$OUT/import_$OSN.log" || exit 1

L="$OUT/air_$OSN.log"
if [ "$MODE" = "record" ]; then
	gd_run "$L" --headless --path . -s tools/qa/air_xplat.gd -- --out="$ABS/$OUT/air_xplat.json"
else
	gd_run "$L" --headless --path . -s tools/qa/air_xplat.gd -- --fixture="$FX"
fi
grep -h "^AIRX" "$L" | head -120
ERRS=$(grep -c "SCRIPT ERROR" "$L")
echo "script errors: $ERRS"
V=$(grep -h "^AIR XPLAT" "$L" | tail -1)
if [ "$ERRS" != "0" ]; then
	grep -h -A3 "SCRIPT ERROR" "$L" | head -20
	echo "AIR XPLAT FAIL os=$OSN script_errors=$ERRS ${V#AIR XPLAT }"
elif [ -z "$V" ]; then
	tail -20 "$L"
	echo "AIR XPLAT FAIL os=$OSN no_verdict"
else
	echo "$V"
fi
