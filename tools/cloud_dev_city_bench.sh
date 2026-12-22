#!/usr/bin/env bash
# Lane exchange-start on cloud (cloudtest, Linux, software GL under xvfb): tools/dev_city_bench.gd. Headless build +
# tick cost for town / city / big (city twice: same seed = same hash), then windowed frame time for each case.
# cloudtest --committed --display --timeout 60 --artifacts "suite_out/**" --setup "<SGL setup>" -- "bash tools/cloud_dev_city_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
LOG=suite_out/dcb.log
: >"$LOG"
bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
for C in ${DCB_HEADLESS:-town city city big}; do
	echo "== headless $C" | tee -a "$LOG"
	timeout 1200 $G --headless --path . -s tools/dev_city_bench.gd -- --case=$C >>"$LOG" 2>&1
	echo "exit $?" | tee -a "$LOG"
done
for C in ${DCB_WINDOWED:-town city big}; do
	echo "== windowed $C" | tee -a "$LOG"
	timeout 1200 $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/dev_city_bench.gd -- --case=$C --fps >>"$LOG" 2>&1
	echo "exit $?" | tee -a "$LOG"
done
# fs-perf-3 (measuring only): DCB_HIDE="none sim chunks,objects ..." = one windowed city run per entry with those
# main members hidden + stopped ("sim" = paused); DCB FRAME lines carry TIME_PROCESS and the viewport's render CPU/GPU.
for H in ${DCB_HIDE:-}; do
	echo "== windowed ${DCB_HIDE_CASE:-city} hide=$H" | tee -a "$LOG"
	HA=""; [ "$H" != none ] && HA="--hide=$H"
	timeout 1200 $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/dev_city_bench.gd -- --case=${DCB_HIDE_CASE:-city} --fps $HA >>"$LOG" 2>&1
	echo "exit $?" | tee -a "$LOG"
done
# fs-draw (measuring only): DCB_YS="none obj colonist ..." = one windowed run per entry with the y-sort items of those
# kinds hidden (comma list; kinds as the DCB YS census line names them).
for Y in ${DCB_YS:-}; do
	echo "== windowed ${DCB_HIDE_CASE:-city} ys=$Y" | tee -a "$LOG"
	YA=""; [ "$Y" != none ] && YA="--ys=$Y"
	timeout 1200 $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/dev_city_bench.gd -- --case=${DCB_HIDE_CASE:-city} --fps $YA ${DCB_ARGS:-} >>"$LOG" 2>&1
	echo "exit $?" | tee -a "$LOG"
done
grep -E "^DCB (BUILD|CITY|KINDS|TICK|FPS|FRAME|HIDE|YS)" "$LOG"
grep -E "^DCB Q" "$LOG" | awk 'NR%4==1' | head -60
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "script errors: $ERRS"
grep -m 8 -A3 "SCRIPT ERROR" "$LOG" || true   # no match = no errors, not a failure
