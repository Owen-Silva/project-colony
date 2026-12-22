#!/usr/bin/env bash
# Navy N2: the 2-peer ship lockstep check on this OS (tools/qa/ship_xplat.gd). Same pattern as
# tools/cloud_army_pvp_xplat.sh: downloads Godot 4.7.2 for the runner (Linux x86_64, Windows win64 console exe under
# Git Bash, macOS universal), imports, then:
#   MODE=replay (default): runs tools/qa/ship_xplat.gd against the committed fixture (tools/qa/ship_xplat.json;
#     FIXTURE overrides). Peers A and B play the same input stream, peer C joins from A's save at tick 600; every 30
#     ticks all hashes must match each other AND the fixture's hash for that tick (recorded on Linux).
#   MODE=record: runs it with --out=xplat_out/ship_xplat.json (no fixture compare); copy that file to
#     tools/qa/ship_xplat.json to commit.
#     Recorded 12-17 on lane/navy-n2 bc42bbf4 (run 49958869823): end hash 1962173361 at tick 1800, checked=61
#     diff=0, facts landed=8 aground=0 wrecks=1 ships=43.
# Logs xplat_out/ship_<os>.log; prints the SHIPX lines, "script errors: N" and ONE verdict line:
#   SHIP XPLAT ok os=<os> peers=3 checked=N diff=0 fixture=<match|none> end=<hash>
#   SHIP XPLAT FAIL os=<os> <reasons>
# Linux:   cloudtest --committed --timeout 30 --artifacts "xplat_out/**" -- "bash tools/cloud_ship_xplat.sh"
# Windows: cloudtest --committed --os windows --timeout 30 --artifacts "xplat_out/**" -- "bash tools/cloud_ship_xplat.sh"
# Record:  cloudtest --committed --timeout 30 --artifacts "xplat_out/**" -- "MODE=record bash tools/cloud_ship_xplat.sh"
set -u
MODE=${MODE:-replay}
OUT=xplat_out
mkdir -p "$OUT"
ABS=$(pwd)
FX=${FIXTURE:-res://tools/qa/ship_xplat.json}
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	Darwin*) OSN=macos; ZIP=Godot_v4.7.2-stable_macos.universal.zip; G=$GD/Godot.app/Contents/MacOS/Godot ;;
	*) echo "unknown OS $(uname -s)"; echo "SHIP XPLAT FAIL unknown_os"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "SHIP XPLAT FAIL no_godot"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "SHIP XPLAT FAIL no_godot"; exit 1; }
echo "os=$OSN arch=$(uname -m) godot=$G"
git log --oneline -1 2>/dev/null
# Hang guard (as tools/cloud_army_pvp_xplat.sh): kill Godot at the first Parse/Compile Error or after GD_MAX_MIN.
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

L="$OUT/ship_$OSN.log"
if [ "$MODE" = "record" ]; then
	gd_run "$L" --headless --path . -s tools/qa/ship_xplat.gd -- --out="$ABS/$OUT/ship_xplat.json"
else
	gd_run "$L" --headless --path . -s tools/qa/ship_xplat.gd -- --fixture="$FX"
fi
grep -h "^SHIPX" "$L" | head -40
ERRS=$(grep -c "SCRIPT ERROR" "$L")
echo "script errors: $ERRS"
V=$(grep -h "^SHIP XPLAT" "$L" | tail -1)
if [ "$ERRS" != "0" ]; then
	grep -h -A3 "SCRIPT ERROR" "$L" | head -20
	echo "SHIP XPLAT FAIL os=$OSN script_errors=$ERRS ${V#SHIP XPLAT }"
elif [ -z "$V" ]; then
	tail -20 "$L"
	echo "SHIP XPLAT FAIL os=$OSN no_verdict"
else
	echo "$V"
fi
