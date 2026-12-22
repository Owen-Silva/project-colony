#!/usr/bin/env bash
# Multiplayer cost (lane mp-net): runs tools/lockstep_cost.gd on a cloud runner. The balance player plays MINUTES game
# minutes, then colonies are added up to 2 and (same world) up to 6; per count it prints the join round trip, the
# save's size raw / zstd and the sliced per-turn hash cost. Judge: the two "COST n=..." lines, "script errors: N" and
# the last line "COST VERDICT ok|BAD" (BAD exits non-zero).
# cloudtest --committed --timeout 40 --artifacts "cost_out/**" -- "bash tools/cloud_lockstep_cost.sh"
# Env: SEED=11 MINUTES=150 SETTLE=5 TURNS=3000 REPS=5 LIMIT=1800 (seconds before the tool is killed)
set -u
SEED=${SEED:-11}
MINUTES=${MINUTES:-150}
SETTLE=${SETTLE:-5}
TURNS=${TURNS:-3000}
REPS=${REPS:-5}
LIMIT=${LIMIT:-1800}
OUT=cost_out
mkdir -p "$OUT"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	*) echo "unsupported OS $(uname -s)"; echo "COST VERDICT BAD"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "COST VERDICT BAD"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "COST VERDICT BAD"; exit 1; }
echo "os=$OSN arch=$(uname -m) cpus=$(nproc 2>/dev/null) godot=$G"
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1

LOG=$OUT/cost.log
timeout "$LIMIT" "$G" --headless --path . -s tools/lockstep_cost.gd -- --seed="$SEED" --minutes="$MINUTES" \
	--settle="$SETTLE" --turns="$TURNS" --reps="$REPS" >"$LOG" 2>&1
rc=$?
echo "tool exit $rc"
grep -E "^(cost-extra|COST )" "$LOG" | grep -v "^COST VERDICT"
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "script errors: $ERRS"
grep -m 5 -A 3 "SCRIPT ERROR" "$LOG"
V=$(grep "^COST VERDICT" "$LOG" | tail -1)
NC=$(grep -c "^COST n=" "$LOG")
if [ "$ERRS" = "0" ] && [ "$NC" = "2" ] && [ "$V" = "COST VERDICT ok" ]; then
	echo "COST VERDICT ok"
	exit 0
fi
[ -n "$V" ] && echo "tool said: $V"
[ "$rc" = "124" ] && echo "tool killed after ${LIMIT}s"
tail -n 15 "$LOG"
echo "COST VERDICT BAD"
exit 1
