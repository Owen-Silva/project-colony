#!/usr/bin/env bash
# Army perf ladder on cloud (cloudtest, Linux): tools/army_perf_ladder.gd, the whole Sim tick with the army core
# fighting inside a real single-player game at 400 / 1000 / 2000 units plus 3 simultaneous fights (and a no-army
# control). Prints every ARMYPERF line, the final "ARMY PERF ..." line and "script errors: N"; exits non-zero on a
# missing final line, a failed rung or any SCRIPT ERROR (over budget is a finding, not a failure). JSON per rung and
# summary.json in suite_out/army_perf/; full log suite_out/army_perf/ladder.log. LADDER_ARGS overrides the arguments.
# Baseline: tools/army_perf_baseline.json (3 cloud runs). Compare a later lane against it on the same recipe:
# cloudtest --committed --timeout 25 --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_army_perf_ladder.sh"
# LADDER_ARGS="--host" or "--town" runs only that comparison (CIVHOST / TOWNFIGHT lines, judged by their SUMMARY).
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
OUT=suite_out/army_perf
mkdir -p "$OUT"
LOG=$OUT/ladder.log
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
ARGS=${LADDER_ARGS:---rungs=none,400,1000,2000,3x400 --ticks=900}
timeout 1200 $G --headless --path . -s tools/army_perf_ladder.gd -- $ARGS --out=$OUT >"$LOG" 2>&1
echo "ladder exit: $?"
grep -E "^ARMYPERF|^CIVHOST|^TOWNFIGHT" "$LOG"
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "script errors: $ERRS"
grep -m 10 -A2 "SCRIPT ERROR" "$LOG"
case "$ARGS" in *--town*|*--host*)
	grep -qE "^(TOWNFIGHT|CIVHOST) SUMMARY" "$LOG" && ! grep -qE "^(TOWNFIGHT|CIVHOST) BAD" "$LOG" && [ "$ERRS" = "0" ] && echo "STEP DONE" && exit 0
	tail -n 20 "$LOG"; echo "STEP BAD"; exit 1 ;;
esac
FINAL=$(grep -E "^ARMY PERF" "$LOG" | tail -1)
echo "final: ${FINAL:-<missing>}"
if [ -z "${FINAL:-}" ] || [ "$ERRS" != "0" ] || ! echo "$FINAL" | grep -q "errors=0"; then
	echo "ARMY PERF LADDER BAD"
	exit 1
fi
echo "ARMY PERF LADDER DONE"
