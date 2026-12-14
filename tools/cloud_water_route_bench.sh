#!/usr/bin/env bash
# Lane v022-tr-water, cloud bench (cloudtest, Linux, headless): tools/water_route_bench.gd (validate a ~3000-tile
# route 100x as barge and ship, plan 20 ship routes warm and cold in 2 ms slices), run WR_ROUNDS times (default 3)
# alternating the frozen round-1 module (--impl=ref) and the live one (--impl=new) in one job, so before/after share a
# runner; then the WATER lines the unit tests printed (when tools/cloud_suite.sh ran first in the same job).
# WR_DIAG=1 adds the costliest-unit lines. Output: suite_out/water_route_bench.txt.
# Unit file + bench in one run:
# cloudtest --committed --timeout 45 --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "COLONY_TEST_ONLY=test_water_route bash tools/cloud_suite.sh; bash tools/cloud_water_route_bench.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
OUT=suite_out/water_route_bench.txt
: > "$OUT"
[ -d .godot ] || $G --headless --path . --import >/dev/null 2>&1
D=""
[ "${WR_DIAG:-0}" = "1" ] && D="--diag"
for r in $(seq 1 "${WR_ROUNDS:-3}"); do
	for impl in ref new; do
		echo "WATER BENCH round $r impl $impl" >> "$OUT"
		$G --headless --path . -s tools/water_route_bench.gd -- --reps=${WR_REPS:-100} --plans=${WR_PLANS:-20} --impl=$impl $D >> "$OUT" 2>&1
	done
done
grep -E "WATER BENCH|WATER DIAG|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " "$OUT" | head -120
if [ -f suite_out/suite.log ]; then
	grep -E "^WATER " suite_out/suite.log | head -60
fi
