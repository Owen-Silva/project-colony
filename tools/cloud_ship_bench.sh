#!/usr/bin/env bash
# Navy N2: the 40-ship worst-case tick bench (tools/qa/ship_bench.gd) on a cloud runner, with tools/army_cal.gd's
# runner-speed CAL line before and after. SHIPBENCH_ARGS pass through (default --reps=5 --measure=600).
# navy-n6: the absolute 0.05 ms/tick cap failed this runner for base too (base 0.0761/0.0754), so with BASE set the
# gate is relative: this tree and BASE (fetched by sha, the bench copied in) in ABBA order (base lane lane base, twice,
# as tools/qa/cloud_navy_ui_bench.sh), every run's absolute numbers printed, then
#   SHIPBENCH DELTA lane=<mean delta_ms_tick> base=<mean> pct=<+..> VERDICT ok|OVER|SEARCH
# ok = the lane within 3% of base and no run searched. Without BASE: the old single run against the absolute cap.
# cloudtest --committed --fetch-depth 0 --timeout 40 --setup "<SGL>" -- "BASE=<sha> bash tools/cloud_ship_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
mkdir -p bench_out
$G --headless --path . --import >bench_out/import.log 2>&1
echo "SHIPBENCH CAL before $(timeout 300 $G --headless --path . -s tools/army_cal.gd 2>&1 | grep -E '^CAL' || echo 'CAL <missing>')"
if [ -z "${BASE:-}" ]; then
	timeout 900 $G --headless --path . -s tools/qa/ship_bench.gd -- ${SHIPBENCH_ARGS:---reps=5 --measure=600} >bench_out/ship_bench.log 2>&1
	echo "SHIPBENCH CAL after $(timeout 300 $G --headless --path . -s tools/army_cal.gd 2>&1 | grep -E '^CAL' || echo 'CAL <missing>')"
	grep -E "^SHIPBENCH" bench_out/ship_bench.log
	ERRS=$(grep -c "SCRIPT ERROR\|Parse Error" bench_out/ship_bench.log)
	echo "script errors: $ERRS"
	grep -h -m 5 -A2 "SCRIPT ERROR\|Parse Error" bench_out/ship_bench.log
	grep -q "VERDICT ok" bench_out/ship_bench.log && [ "$ERRS" = "0" ]
	exit $?
fi
lscpu | grep -E "Model name|^CPU\(s\)" || true
B=$PWD/../ship_bench_base
git worktree add -q "$B" "$BASE" || { echo "SHIPBENCH no base tree $BASE"; exit 1; }
cp tools/qa/ship_bench.gd "$B/tools/qa/ship_bench.gd"
(cd "$B" && timeout 300 $G --headless --path . --import >/dev/null 2>&1)
# ABBA order: a runner that slows down over the run hits both sides alike
for R in base1 lane1 lane2 base2 base3 lane3 lane4 base4; do
	N=${R%[0-9]}
	D=$([ "$N" = lane ] && echo "$HERE" || echo "$B")
	(cd "$D" && timeout 900 $G --headless --path . -s tools/qa/ship_bench.gd -- ${SHIPBENCH_ARGS:---reps=5 --measure=600} --cap=0 --tag=$R > "$HERE/bench_out/ship_bench_$R.log" 2>&1)
	grep -E "^SHIPBENCH $R |SCRIPT ERROR|Parse Error" "bench_out/ship_bench_$R.log" | head -4
done
echo "SHIPBENCH CAL after $(timeout 300 $G --headless --path . -s tools/army_cal.gd 2>&1 | grep -E '^CAL' || echo 'CAL <missing>')"
ERRS=$(cat bench_out/ship_bench_*.log | grep -c "SCRIPT ERROR\|Parse Error")
echo "script errors: $ERRS"
mean() { grep -hE "^SHIPBENCH $1[0-9] .*delta_ms_tick=" bench_out/ship_bench_$1*.log | sed -E 's/.*delta_ms_tick=([0-9.-]+).*/\1/' | awk '{s+=$1;n++} END{if(n==4) printf "%.4f", s/n}'; }
L=$(mean lane)
Bm=$(mean base)
SRCH=$(cat bench_out/ship_bench_*.log | grep -cE "^SHIPBENCH .*VERDICT SEARCH")
awk -v l="$L" -v b="$Bm" -v s="$SRCH" -v e="$ERRS" 'BEGIN{
	if (l == "" || b == "" || b+0 <= 0) { print "SHIPBENCH DELTA no numbers lane=" l " base=" b " VERDICT OVER"; exit 1 }
	p = (l-b)*100/b; v = (s+0 > 0) ? "SEARCH" : (p > 3.0 || e+0 > 0) ? "OVER" : "ok"
	printf "SHIPBENCH DELTA lane=%s base=%s pct=%+.2f searches_bad=%d VERDICT %s\n", l, b, p, s, v
	exit (v == "ok") ? 0 : 1 }'
