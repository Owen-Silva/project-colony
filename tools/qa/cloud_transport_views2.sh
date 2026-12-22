#!/usr/bin/env bash
# Lane v023-views2, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the view tests for caravans / couriers by water
# and air (tests/test_transport_views2.gd + the older caravan / courier / vessel view tests), then
# tools/qa/transport_views2_shots.gd in the real game (shots + contact sheet in v2_out/). AB=1: instead the bench,
# BASE_SHA (default 41eb5b58, the lane base; needs --fetch-depth 0) vs this tree, BENCH_REPS each, interleaved; prints every
# "V2 PERF" line and the medians per side (frame times on llvmpipe: compare base vs head on the same runner only).
# cloudtest --committed --display --timeout 40 --artifacts "v2_out/**" --setup "<godot setup>" -- "bash tools/qa/cloud_transport_views2.sh"
# cloudtest --committed --display --fetch-depth 0 --timeout 50 --artifacts "v2_out/**" --setup "<godot setup>" -- "AB=1 bash tools/qa/cloud_transport_views2.sh"
set -u
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
mkdir -p v2_out
RUN=()
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
bash tools/godot_import.sh "$G" . v2_out/import_head.log || exit 1
if [ "${AB:-0}" != "1" ]; then
	for t in test_transport_views2 test_trade_view test_courier_view test_vessel_layer; do
		echo "== tests $t"
		[ -f tests/$t.gd ] || { echo "(no tests/$t.gd)"; continue; }
		COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$t timeout 600 $G --headless --path . -s tests/run_tests.gd > v2_out/tests_$t.txt 2>&1
		grep -E "FAIL|SCRIPT ERROR|Parse Error|passed|failed|at: " v2_out/tests_$t.txt | head -60
	done
	echo "== shots"
	timeout 900 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/transport_views2_shots.gd -- \
		--no-title --mp-players=2 --seed=${SEED:-11} --out=v2_out 2>&1 | tee v2_out/shots.txt \
		| grep -E "V2 (SITE|SCENE|AIM|PLATES|SHOT|HOVER|FAIL|done)|SCRIPT ERROR|Parse Error|ERROR|at: " | head -240
	ls v2_out | head -60
	exit 0
fi
BASE=${BASE_SHA:-41eb5b58}   # the lane base: transport sim in, these views not (origin/main may predate the sim)
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE" 2>v2_out/wt.err || { echo "V2AB base checkout failed: $(head -2 v2_out/wt.err)"; exit 1; }
mkdir -p ../base_tree/tools/qa
cp tools/qa/transport_views2_shots.gd ../base_tree/tools/qa/
echo "V2AB base $(git -C ../base_tree log --oneline -1) head $(git log --oneline -1)"
bash tools/godot_import.sh "$G" ../base_tree v2_out/import_base.log || exit 1
one() {   # side rep dir
	local side=$1 rep=$2 dir=$3
	timeout 600 "${RUN[@]}" $G --path "$dir" --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/transport_views2_shots.gd -- \
		--no-title --mp-players=2 --seed=${SEED:-11} --out=/tmp/v2b --v2bench >v2_out/bench_${side}_$rep.log 2>&1
	echo "V2AB $side r$rep $(grep -m1 'V2 PERF loss_pct' v2_out/bench_${side}_$rep.log || echo 'loss <missing>')"
	grep -E "V2 (PERF n=|BENCH|FAIL|done)|SCRIPT ERROR" v2_out/bench_${side}_$rep.log | head -12
}
for rep in $(seq 1 ${BENCH_REPS:-3}); do
	one base $rep ../base_tree
	one head $rep .
done
med() {   # side key  (median over reps of the key in the loss line)
	grep -h -m1 "V2 PERF loss_pct" v2_out/bench_$1_*.log 2>/dev/null | grep -oE "$2[=:] ?[-0-9.]+" | grep -oE "[-0-9.]+$" | sort -g \
		| awk '{a[NR]=$1} END {if (NR == 0) print "n/a"; else if (NR % 2) print a[(NR+1)/2]; else printf "%.2f\n", (a[NR/2]+a[NR/2+1])/2}'
}
for side in base head; do
	echo "V2AB median $side: loss_pct=$(med $side loss_pct) none_us=$(med $side 'none') drawn_us=$(med $side 'drawn')"
done
ERRS=$(cat v2_out/bench_*.log | grep -c "SCRIPT ERROR")
echo "V2AB errors: $ERRS"
