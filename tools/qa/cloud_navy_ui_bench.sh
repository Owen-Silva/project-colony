#!/usr/bin/env bash
# Lane navy-n8 perf, lane vs base in ONE run on one runner (Linux, software GL under xvfb: compare the two trees here,
# not absolute numbers): tools/qa/navy_ui_bench.gd (Developed city, Army screen closed / open on Recruit) on this tree
# and on BASE (fetched by sha, the bench copied in), base lane lane base x2 (ABBA). Prints the NAVYBENCH lines and
# "NAVYBENCH DELTA closed|open lane=.. base=.. pct=..": the mean frame ms over both rounds (+ = the lane is slower).
# cloudtest --committed --display --fetch-depth 0 --timeout 30 --setup "<SGL>" -- "BASE=<sha> bash tools/qa/cloud_navy_ui_bench.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
BASE=${BASE:-d2725ebd}
lscpu | grep -E "Model name|^CPU\(s\)" || true
B=$PWD/../navy_bench_base
git worktree add -q "$B" "$BASE" || { echo "NAVYBENCH no base tree $BASE"; exit 1; }
cp tools/qa/navy_ui_bench.gd "$B/tools/qa/navy_ui_bench.gd"
for D in "$HERE" "$B"; do (cd "$D" && timeout 300 $G --headless --path . --import >/dev/null 2>&1); done
# ABBA order (base lane lane base, twice): a runner that slows down over the run (it does, ~1%/run) hits both sides alike
for R in base1 lane1 lane2 base2 base3 lane3 lane4 base4; do
	N=${R%[0-9]}
	D=$([ "$N" = lane ] && echo "$HERE" || echo "$B")
	(cd "$D" && timeout 180 $G --path . --rendering-driver opengl3 --resolution ${RES:-1280x720} -s tools/qa/navy_ui_bench.gd -- --no-title --tag=$R > "$HERE/navybench_$R.log" 2>&1)
	grep -E "NAVYBENCH|SCRIPT ERROR" "$HERE/navybench_$R.log" | grep -vE "_(closed|open) " | head -6
done
for k in closed open; do
	l=$(grep -hE "^NAVYBENCH lane[0-9] $k mean_ms" navybench_lane*.log | sed -E 's/.*mean_ms=([0-9.]+).*/\1/' | awk '{s+=$1;n++} END{if(n) printf "%.3f", s/n}')
	b=$(grep -hE "^NAVYBENCH base[0-9] $k mean_ms" navybench_base*.log | sed -E 's/.*mean_ms=([0-9.]+).*/\1/' | awk '{s+=$1;n++} END{if(n) printf "%.3f", s/n}')
	awk -v k=$k -v l="$l" -v b="$b" 'BEGIN{ if (b+0 > 0) printf "NAVYBENCH DELTA %s lane=%s base=%s pct=%+.2f\n", k, l, b, (l-b)*100/b; else print "NAVYBENCH DELTA " k " no numbers" }'
done
echo "SCRIPT ERROR lines: $(cat navybench_*.log | grep -c 'SCRIPT ERROR')"
