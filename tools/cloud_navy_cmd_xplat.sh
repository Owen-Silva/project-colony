#!/usr/bin/env bash
# Navy N5 step 6: the 2-peer lockstep check for the navy commands on this OS (tools/qa/navy_cmd_xplat.gd). A host and a
# client net/lockstep.gd in memory; the client sends recruit (patrol boat at a dock), UNLOAD_AT, SHIP_ORDER, AIR_ORDER
# (reserved, refused) and RETURN_TO_BASE through Sim.enqueue -> the real command stream, the host a SHIP_ORDER for the
# client's squad (dropped). Same pattern as tools/cloud_ship_xplat.sh: downloads Godot 4.7.2 for the runner (Linux
# x86_64, Windows win64 console exe under Git Bash, macOS universal), imports, then:
#   MODE=replay (default): runs it against the committed fixture (tools/qa/navy_cmd_xplat.json; FIXTURE overrides):
#     every 30 turns host and client hashes must match each other AND the fixture's (recorded on Linux).
#   MODE=record: runs it with --out=xplat_out/navy_cmd_xplat.json (no fixture compare); copy that file to
#     tools/qa/navy_cmd_xplat.json to commit. Recorded 2026-12-16 on Linux (cloudtest run 49973779552, sim of 903203cd:
#     90 hashes, 2700 turns; script errors 0, host = client at every checkpoint).
#     Re-recorded 12-23 on lane/join-5b a7716ad8f (run 20261223-203709-1a015f, 90 hashes, 2700 turns, end hash 1018064257;
#     script errors 0): every row moved, from turn 30. Rule 4ed0b804d (RES_COUNT 22 -> 27): the resource lists in the
#     colony and transport parts are five zeros longer. cbb1e4b8c (v0.2.11) still gives the old file. The army part (all
#     unit fields) is the same at every checkpoint on both trees (run 20261223-204513-591acf).
# Logs xplat_out/navy_<os>.log; prints the NAVYX lines, "script errors: N" and ONE verdict line:
#   NAVY XPLAT ok os=<os> checked=N diff=0 fixture=<match|none> end=<hash> ...
#   NAVY XPLAT FAIL os=<os> <reasons>
# Linux:   cloudtest --committed --timeout 30 --artifacts "xplat_out/**" -- "bash tools/cloud_navy_cmd_xplat.sh"
# Windows: cloudtest --committed --os windows --timeout 40 --artifacts "xplat_out/**" -- "bash tools/cloud_navy_cmd_xplat.sh"
# Record:  cloudtest --committed --timeout 30 --artifacts "xplat_out/**" -- "MODE=record bash tools/cloud_navy_cmd_xplat.sh"
set -u
MODE=${MODE:-replay}
OUT=xplat_out
mkdir -p "$OUT"
ABS=$(pwd)
FX=${FIXTURE:-res://tools/qa/navy_cmd_xplat.json}
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	Darwin*) OSN=macos; ZIP=Godot_v4.7.2-stable_macos.universal.zip; G=$GD/Godot.app/Contents/MacOS/Godot ;;
	*) echo "unknown OS $(uname -s)"; echo "NAVY XPLAT FAIL unknown_os"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "NAVY XPLAT FAIL no_godot"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "NAVY XPLAT FAIL no_godot"; exit 1; }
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

L="$OUT/navy_$OSN.log"
if [ "$MODE" = "record" ]; then
	gd_run "$L" --headless --path . -s tools/qa/navy_cmd_xplat.gd -- --out="$ABS/$OUT/navy_cmd_xplat.json"
else
	gd_run "$L" --headless --path . -s tools/qa/navy_cmd_xplat.gd -- --fixture="$FX"
fi
grep -h "^NAVYX" "$L" | head -90
ERRS=$(grep -c "SCRIPT ERROR" "$L")
echo "script errors: $ERRS"
V=$(grep -h "^NAVY XPLAT" "$L" | tail -1)
if [ "$ERRS" != "0" ]; then
	grep -h -A3 "SCRIPT ERROR" "$L" | head -20
	echo "NAVY XPLAT FAIL os=$OSN script_errors=$ERRS ${V#NAVY XPLAT }"
elif [ -z "$V" ]; then
	tail -20 "$L"
	echo "NAVY XPLAT FAIL os=$OSN no_verdict"
else
	echo "$V"
fi
