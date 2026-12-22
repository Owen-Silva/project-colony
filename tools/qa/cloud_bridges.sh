#!/usr/bin/env bash
# Lane v022-bridges, cloud (cloudtest --display --fetch-depth 0, Linux + xvfb + llvmpipe). One run does:
#   1. the helper guide regenerated (tools/gen_helper_guide.gd) -> cloud_out/guide/ (commit GUIDE.md + guide.js)
#   2. tests/test_bridges.gd alone (tools/cloud_suite.sh with COLONY_TEST_ONLY)
#   3. tools/qa/bridges_qa.gd (the REAL build dock, drag, upgrade button) at 1280x720 and 1920x1080 -> cloud_out/shots/
#   4. A/B against BASE_SHA (default 5bc96e1c): tools/bridges_path_bench.gd (copied into the base tree) and main's
#      scripted bench (--seed=77 --bench=40), interleaved, BENCH_REPS times each.
# Prints "BRIDGEQA ..." lines, "PATHBENCH" / "BENCHAB" lines and a final "BRIDGES GATE OK|BAD"
# (OK = test_bridges 0 failed, every resolution summarised with fail=0 and shots>0, no script or parse error).
# cloudtest --committed --display --fetch-depth 0 --timeout 50 --artifacts "cloud_out/**" --setup "<SGL>" -- "bash tools/qa/cloud_bridges.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
O=cloud_out
mkdir -p $O/shots $O/guide $O/logs
bash tools/godot_import.sh "$G" . $O/logs/import.log || exit 1
bad=0

echo "== guide"
timeout 300 $G --headless --path . -s tools/gen_helper_guide.gd >$O/logs/guide.log 2>&1
echo "exit $?"
tail -3 $O/logs/guide.log
cp server/helper/guide/GUIDE.md server/helper/src/guide.js $O/guide/ 2>/dev/null
git status --short server/helper | head

echo "== test_bridges"
COLONY_TEST_ONLY=test_bridges bash tools/cloud_suite.sh >$O/logs/test_bridges.out 2>&1
grep -E "FAIL|summary:|SUITE|script errors" $O/logs/test_bridges.out | head -40
grep -q "SUITE OK" $O/logs/test_bridges.out || bad=1

for R in ${BRIDGES_RES:-1280x720 1920x1080}; do
	echo "== $R bridges_qa"
	timeout ${BRIDGES_TIMEOUT_S:-600} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/bridges_qa.gd --no-title \
		-- --out=$O/shots --tag=$R > $O/logs/qa_$R.log 2>&1
	echo "exit $?"
	grep -E "^BRIDGEQA|SCRIPT ERROR|Parse Error" $O/logs/qa_$R.log | head -120
	grep -A3 -E "SCRIPT ERROR|Parse Error" $O/logs/qa_$R.log | head -30
	if grep -qE "SCRIPT ERROR|Parse Error" $O/logs/qa_$R.log; then bad=1; fi
	if ! grep -qE "BRIDGEQA SUMMARY pass=[0-9]+ fail=0 shots=[1-9][0-9]* res=$R" $O/logs/qa_$R.log; then bad=1; fi
done

echo "== bench A/B"
BASE=${BASE_SHA:-5bc96e1c}
rm -rf ../base_tree
if git worktree add -q ../base_tree "$BASE" 2>$O/logs/wt.err; then
	echo "BENCHAB base $(git -C ../base_tree log --oneline -1) head $(git log --oneline -1)"
	cp tools/bridges_path_bench.gd ../base_tree/tools/
	bash tools/godot_import.sh "$G" ../base_tree $O/logs/import_base.log || exit 1
	for rep in $(seq 1 ${BENCH_REPS:-3}); do
		for side in base head; do
			dir=.
			[ "$side" = "base" ] && dir=../base_tree
			echo "PATHBENCH $side r$rep $(timeout 300 $G --headless --path "$dir" -s tools/bridges_path_bench.gd 2>&1 | grep -m1 '^PATHBENCH' || echo '<missing>')"
		done
	done
	for rep in $(seq 1 ${BENCH_REPS_GAME:-2}); do
		for side in base head; do
			dir=.
			[ "$side" = "base" ] && dir=../base_tree
			timeout 300 $G --path "$dir" --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 >$O/logs/bench_${side}_$rep.log 2>&1
			echo "BENCHAB $side r$rep $(grep -m1 'BENCH result' $O/logs/bench_${side}_$rep.log || echo 'BENCH result <missing>')"
		done
	done
else
	echo "BENCHAB base checkout failed: $(head -2 $O/logs/wt.err)"
fi

ls $O/shots | head -60
[ $bad = 0 ] && echo "BRIDGES GATE OK" || echo "BRIDGES GATE BAD"
