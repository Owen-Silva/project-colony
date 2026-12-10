#!/usr/bin/env bash
# Lane letters-fix: the letters + couriers cross-platform fixture on this OS (tools/letters_xplat_fixture.gd).
# Downloads Godot 4.7.2 for the runner (Linux x86_64, Windows win64 console exe under Git Bash, macOS universal) like
# tools/cloud_army_pvp_xplat.sh, imports, then:
#   MODE=record (default): records xplat_out/letters_xplat.json here (REAL_ROUTE=1 adds --real-route: the real
#     CourierRoute planner instead of the synthetic Letters.plan_fn route), then replays it here.
#   MODE=replay: replays FIXTURE=<path> (a JSON recorded on another OS, e.g. a downloaded artifact copied into the tree).
# Logs: xplat_out/letters_record.log, xplat_out/letters_<os>_replay.log, xplat_out/import_<os>.log.
# Prints the LETTERS REC lines (record), the LETTERS start / counts / facts / end / recorder_match lines (replay),
# "script errors: N", then ONE verdict line:
#   LETTERS XPLAT ok os=<os> ...       |       LETTERS XPLAT FAIL os=<os> <reasons>
# NOTE: the fixture JSON is NOT committed. It is recorded per run into xplat_out/ (take it from the artifacts to replay
# it on another OS). The default route is synthetic (CourierRoute.plan is a stub today); the lead re-records with
# REAL_ROUTE=1 (--real-route) after the letters-route lane merges.
# Linux:   cloudtest --committed --timeout 30 --artifacts "xplat_out/**" -- "MODE=record bash tools/cloud_letters_xplat.sh"
# Windows: cloudtest --committed --os windows --timeout 30 --artifacts "xplat_out/**" -- "MODE=record bash tools/cloud_letters_xplat.sh"
# Replay:  cloudtest ... -- "MODE=replay FIXTURE=xplat_in/letters_xplat.json bash tools/cloud_letters_xplat.sh"
set -u
MODE=${MODE:-record}
OUT=xplat_out
mkdir -p "$OUT"
ABS=$(pwd)
FX=${FIXTURE:-}
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	Darwin*) OSN=macos; ZIP=Godot_v4.7.2-stable_macos.universal.zip; G=$GD/Godot.app/Contents/MacOS/Godot ;;
	*) echo "unknown OS $(uname -s)"; echo "LETTERS XPLAT FAIL os=unknown unknown_os"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "LETTERS XPLAT FAIL os=$OSN no_godot"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "LETTERS XPLAT FAIL os=$OSN no_godot"; exit 1; }
echo "os=$OSN arch=$(uname -m) godot=$G mode=$MODE"
git log --oneline -1 2>/dev/null
"$G" --headless --path . --import >"$OUT/import_$OSN.log" 2>&1

WHY=""
LOGS=""
if [ "$MODE" = "record" ]; then
	FX="$ABS/$OUT/letters_xplat.json"
	EXTRA=""
	[ "${REAL_ROUTE:-0}" = "1" ] && EXTRA="--real-route"
	rm -f "$FX"
	"$G" --headless --path . -s tools/letters_xplat_fixture.gd -- --out="$FX" $EXTRA >"$OUT/letters_record.log" 2>&1
	LOGS="$OUT/letters_record.log"
	echo "== record"
	grep -h "^LETTERS" "$OUT/letters_record.log" | head -20
	[ -f "$FX" ] || WHY="$WHY record_wrote_nothing"
elif [ -z "$FX" ]; then
	echo "MODE=replay needs FIXTURE=<path>"
	echo "LETTERS XPLAT FAIL os=$OSN no_fixture_given"
	exit 1
else
	case "$FX" in
		/*|res://*|[A-Za-z]:*) ;;
		*) FX="$ABS/$FX" ;;
	esac
fi

RL="$OUT/letters_${OSN}_replay.log"
if [ -f "$FX" ] || [ "${FX#res://}" != "$FX" ]; then
	"$G" --headless --path . -s tools/letters_xplat_fixture.gd -- --replay="$FX" >"$RL" 2>&1
	LOGS="$LOGS $RL"
	echo "== replay $FX"
	grep -h "^LETTERS" "$RL" | grep -v "^LETTERS XPLAT ok\|^LETTERS XPLAT FAIL" | head -30
else
	WHY="$WHY fixture_missing($FX)"
fi

ERRS=0
[ -n "$LOGS" ] && ERRS=$(cat $LOGS | grep -c "SCRIPT ERROR")
echo "script errors: $ERRS"
[ "$ERRS" = "0" ] || { WHY="$WHY script_errors=$ERRS"; grep -h -A3 "SCRIPT ERROR" $LOGS | head -30; }
V=""
[ -f "$RL" ] && V=$(grep -h "^LETTERS XPLAT ok\|^LETTERS XPLAT FAIL" "$RL" | tail -1)
if [ -z "$V" ]; then
	WHY="$WHY no_verdict"
elif echo "$V" | grep -q "^LETTERS XPLAT FAIL"; then
	WHY="$WHY $(echo "$V" | sed 's/^LETTERS XPLAT FAIL os=[a-z]* //' | cut -c1-600)"
fi
if [ -z "$WHY" ]; then
	echo "$V"
else
	echo "LETTERS XPLAT FAIL os=$OSN$WHY"
fi
