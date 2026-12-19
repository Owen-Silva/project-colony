#!/usr/bin/env bash
# Lane navy-perf: tools/perf/navy_late_bench.gd on a cloud runner. NLB_RUNS = space-separated tag:navy pairs, run in
# order (default "navy:1 plain:0"); NLB_ARGS pass through (default --days=6 --win=9000). With BASE set, the bench
# also runs on BASE (a commit that has the bench and the prof hooks) in ABBA order per pair: tags get a base_/lane_
# prefix, and the per-window hashes of base and lane are compared (they must be equal: same results).
# cloudtest --committed --fetch-depth 0 --timeout 90 --artifacts "bench_out/**" --setup "<G>" -- "bash tools/perf/cloud_navy_late.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
mkdir -p bench_out
$G --headless --path . --import >bench_out/import.log 2>&1
lscpu | grep -E "Model name|^CPU\(s\)" || true
ARGS=${NLB_ARGS:---days=6 --win=9000}
run() {   # run <dir> <tag> <navy>
	(cd "$1" && timeout 3000 $G --headless --path . -s tools/perf/navy_late_bench.gd -- $ARGS --navy=$3 --tag=$2 > "$HERE/bench_out/nlb_$2.log" 2>&1)
	grep -E "^NLB $2 (setup|fifth)|SCRIPT ERROR|Parse Error" "bench_out/nlb_$2.log" | head -6
}
if [ -z "${BASE:-}" ]; then
	for P in ${NLB_RUNS:-navy:1 plain:0}; do
		run . "${P%%:*}" "${P##*:}"
	done
else
	B=$PWD/../nlb_base
	git worktree add -q "$B" "$BASE" || { echo "NLB no base tree $BASE"; exit 1; }
	cp tools/perf/navy_late_bench.gd "$B/tools/perf/navy_late_bench.gd"
	(cd "$B" && timeout 300 $G --headless --path . --import >/dev/null 2>&1)
	for P in ${NLB_RUNS:-navy:1}; do
		T=${P%%:*}
		N=${P##*:}
		run "$B" "base_$T" "$N"
		run . "lane_$T" "$N"
		run . "lane2_$T" "$N"
		run "$B" "base2_$T" "$N"
		for X in lane lane2 base2; do
			if diff <(grep -oE "win=[0-9]+ .*hash=-?[0-9]+" "bench_out/nlb_base_$T.log" | sed -E 's/ tick_us=.* hash=/ hash=/; s/worst_us=[0-9]+ //') \
				<(grep -oE "win=[0-9]+ .*hash=-?[0-9]+" "bench_out/nlb_${X}_$T.log" | sed -E 's/ tick_us=.* hash=/ hash=/; s/worst_us=[0-9]+ //') >/dev/null; then
				echo "NLB HASH $T base vs $X SAME ($(grep -c 'hash=' bench_out/nlb_${X}_$T.log) windows)"
			else
				echo "NLB HASH $T base vs $X DIFF"
			fi
		done
	done
fi
ERRS=$(cat bench_out/nlb_*.log | grep -c "SCRIPT ERROR\|Parse Error")
echo "NLB script errors: $ERRS"
grep -h -m 5 -A3 "SCRIPT ERROR\|Parse Error" bench_out/nlb_*.log | head -30
[ "$ERRS" = "0" ]
