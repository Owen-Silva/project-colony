#!/usr/bin/env bash
# Lane v023-art-ind, one cloud run (cloudtest, Linux + xvfb): the art tests that touch game/art/recipes/industry.gd
# one file at a time, then tools/modern_ind_sheet.gd (contact sheets headless, the in-game district windowed) into
# shots/modern_ind/. Options (environment):
#   MODIND_BENCH=1   A/B frame time: tools/dev_city_bench.gd --case=${MODIND_BENCH_CASE:-city} --fps, windowed,
#                    alternating this tree and BASE (default 3cca22b7, a git worktree) MODIND_BENCH_N times (default 3)
#                    each; prints every DCB FPS line and the median avg_ms per side with the change in %.
#   MODIND_SUITE=1   then the full suite (COLONY_SUITE_WATCHDOG_MIN=30 bash tools/cloud_suite.sh; --timeout 75+).
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "$SH" -- "bash tools/cloud_modern_ind.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=shots/modern_ind
mkdir -p $OUT
$G --headless --path . --import >/dev/null 2>&1
for T in army_workshops_art s3view_buildings s3b_view s3view_icons arms2_pennant army_walls; do
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$T timeout 600 $G --headless --path . -s tests/run_tests.gd > $OUT/tests_$T.txt 2>&1
	echo "== tests $T (exit $?)"
	grep -E "^FAIL|passed,|SCRIPT ERROR|Parse Error|^ +at: " $OUT/tests_$T.txt | head -20
done
timeout 900 $G --headless --path . -s tools/modern_ind_sheet.gd -- --out=$OUT > $OUT/sheet_log.txt 2>&1
echo "== sheets (exit $?)"
grep -E "MODIND|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " $OUT/sheet_log.txt | head -40
timeout 600 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/modern_ind_sheet.gd --no-title -- --district --out=$OUT > $OUT/district_log.txt 2>&1
echo "== district (exit $?)"
grep -E "MODIND|SCRIPT ERROR|Parse Error|^ +at: " $OUT/district_log.txt | head -40
if [ "${MODIND_BENCH:-0}" = "1" ]; then
	# full sha: GitHub serves a fetch by full sha only (run 2's short-sha fetch failed and the base side was empty)
	BASE=${MODIND_BASE:-3cca22b76e2d0f1e0aa3cf5f1f9cbb6f656c13c6}
	CASE=${MODIND_BENCH_CASE:-city}
	N=${MODIND_BENCH_N:-3}
	BL=$OUT/bench_log.txt
	: >"$BL"
	git fetch -q --depth=1 origin "$BASE" >>"$BL" 2>&1 || git fetch -q --unshallow origin >>"$BL" 2>&1 || git fetch -q origin >>"$BL" 2>&1
	git worktree add -f ../base_wt FETCH_HEAD >>"$BL" 2>&1 || git worktree add -f ../base_wt "$BASE" >>"$BL" 2>&1
	[ -d ../base_wt ] || { echo "BENCH base checkout failed: $(tail -2 "$BL")"; }
	echo "== bench base $(git -C ../base_wt rev-parse --short HEAD) vs lane $(git rev-parse --short HEAD), case $CASE x $N"
	(cd ../base_wt && $G --headless --path . --import >/dev/null 2>&1)
	for i in $(seq 1 "$N"); do
		for SIDE in lane base; do
			D=.
			[ "$SIDE" = "base" ] && D=../base_wt
			L=$(cd $D && timeout 1200 $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/dev_city_bench.gd -- --case=$CASE --fps 2>&1 | tee -a "$PWD/../bench_$SIDE.txt" | grep -E "^DCB FPS" | tail -1)
			echo "$SIDE $i $L" | tee -a "$BL"
		done
	done
	for SIDE in lane base; do
		grep "^$SIDE " "$BL" | grep -oE "avg_ms=[0-9.]+" | cut -d= -f2 | sort -n | awk -v s=$SIDE '{a[NR]=$1} END {if (NR==0) {print "MEDIAN " s " none"} else {m=(NR%2)?a[(NR+1)/2]:(a[NR/2]+a[NR/2+1])/2; print "MEDIAN " s " avg_ms " m " runs " NR}}'
	done | tee -a "$BL" > $OUT/bench_median.txt
	cat $OUT/bench_median.txt
	awk '/MEDIAN lane/ {l=$4} /MEDIAN base/ {b=$4} END {if (b > 0) printf "BENCH lane vs base: %+.2f%%\n", (l - b) / b * 100}' $OUT/bench_median.txt
	grep -h "SCRIPT ERROR" ../bench_lane.txt ../bench_base.txt 2>/dev/null | head -5
fi
if [ "${MODIND_SUITE:-0}" = "1" ]; then
	echo "== full suite"
	COLONY_SUITE_WATCHDOG_MIN=30 bash tools/cloud_suite.sh
	mkdir -p $OUT/suite && cp suite_out/*.log $OUT/suite/ 2>/dev/null || true
fi
