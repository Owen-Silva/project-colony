#!/usr/bin/env bash
# Lane qa-play-1210: tools/qa/perf.gd on cloud (cloudtest, Linux + xvfb + llvmpipe, opengl3). Software GL: judge by
# relative numbers (case vs case, s3 vs sandbox) and the worst / p99 frame shape, never absolute FPS.
# Params (env): WORLDS ("s3 sandbox"), SECS (10), CASES (play,cmd,map), POP (24), S3REAL (480), CAP (900).
#   cloudtest --committed --display --timeout 40 --setup "<godot setup>" --artifacts "qa_out/**" -- "bash tools/qa/cloud_perf.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
WORLDS=${WORLDS:-s3 sandbox}
SECS=${SECS:-10}
CASES=${CASES:-play,cmd,map}
POP=${POP:-24}
S3REAL=${S3REAL:-480}
CAP=${CAP:-900}
mkdir -p qa_out/perf
$G --headless --path . --import >qa_out/perf/import.log 2>&1
for W in $WORLDS; do
	echo "== perf world=$W secs=$SECS cases=$CASES pop=$POP"
	timeout $(( CAP + 120 )) $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/perf.gd -- \
		--world="$W" --out="qa_out/perf" --secs="$SECS" --cases="$CASES" --pop="$POP" --s3real="$S3REAL" --cap="$CAP" \
		>"qa_out/perf/godot_$W.log" 2>&1
	echo "godot exit: $?"
	grep -E "^PERF|SCRIPT ERROR|^ERROR" "qa_out/perf/godot_$W.log" | cut -c1-500 | head -60
	echo "script errors: $(grep -c 'SCRIPT ERROR' qa_out/perf/godot_$W.log)"
done
ls qa_out/perf | head -40
N=$(grep -h "PERF .*TOTAL world=" qa_out/perf/godot_*.log | wc -l)
echo "PERF RESULT: $N world(s) finished with PERF TOTAL"
