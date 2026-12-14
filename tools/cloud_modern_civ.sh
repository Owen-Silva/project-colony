#!/usr/bin/env bash
# Lane v023-art-civ, one cloud run (cloudtest, Linux + xvfb): the tests that touch the modern town looks, the modern
# defences and the night lights one file at a time, then tools/modern_civ_sheet.gd (contact sheets headless, the
# in-game town + defence line windowed) into shots/modern_civ/, then tools/army_walls_v021_shots.gd (XOR matrix and
# the pixel identity of the pre-v0.2.1 wall sprites) into shots/walls_v021/. Options (environment):
#   MODCIV_SHEETS=0  skip the tests, sheets and shots (bench / suite only)
#   MODCIV_BENCH=1   A/B frame time: tools/dev_city_bench.gd --case=${MODCIV_BENCH_CASE:-city} --fps --modern, windowed,
#                    by day and at night (--night), alternating this tree and BASE (default 096a1c17, a git worktree
#                    given this tree's dev_city_bench.gd so it takes the same flags) MODCIV_BENCH_N times (default 3)
#                    each; prints every DCB FPS line and the median avg_ms per side and hour with the change in %.
#   MODCIV_SUITE=1   then the full suite (COLONY_SUITE_WATCHDOG_MIN=30 bash tools/cloud_suite.sh; --timeout 75+).
# cloudtest --committed --display --timeout 60 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_modern_civ.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=shots/modern_civ
mkdir -p $OUT
$G --headless --path . --import >/dev/null 2>&1
if [ "${MODCIV_SHEETS:-1}" = "1" ]; then
	for T in modern_civ army_walls army_art art art2 art_jobs s3b_view; do
		COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$T timeout 600 $G --headless --path . -s tests/run_tests.gd > $OUT/tests_$T.txt 2>&1
		echo "== tests $T (exit $?)"
		grep -E "^FAIL|passed,|modern civ:|SCRIPT ERROR|Parse Error|^ +at: " $OUT/tests_$T.txt | head -20
	done
	timeout 900 $G --headless --path . -s tools/modern_civ_sheet.gd -- --out=$OUT > $OUT/sheet_log.txt 2>&1
	echo "== sheets (exit $?)"
	grep -E "MODCIV|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " $OUT/sheet_log.txt | head -60
	timeout 600 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/modern_civ_sheet.gd --no-title -- --town --out=$OUT > $OUT/town_log.txt 2>&1
	echo "== town (exit $?)"
	grep -E "MODCIV|SCRIPT ERROR|Parse Error|^ +at: " $OUT/town_log.txt | head -40
	mkdir -p shots/walls_v021
	cp tools/_walls_base.gd.txt tools/_walls_base.gd
	timeout 600 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_walls_v021_shots.gd -- --out=shots/walls_v021 > shots/walls_v021_log.txt 2>&1
	echo "== walls v021 (exit $?)"
	grep -E "WALLS V021 (base|silhouettes|shots:|ERROR|bake)|SCRIPT ERROR|Parse Error|^ +at: " shots/walls_v021_log.txt | head -40
	rm -f tools/_walls_base.gd
fi
if [ "${MODCIV_BENCH:-0}" = "1" ]; then
	# full sha: GitHub serves a fetch by full sha only
	BASE=${MODCIV_BASE:-096a1c17e0758b56553a616682b3d69eef2fc324}
	CASE=${MODCIV_BENCH_CASE:-city}
	N=${MODCIV_BENCH_N:-3}
	BL=$OUT/bench_log.txt
	: >"$BL"
	git fetch -q --depth=1 origin "$BASE" >>"$BL" 2>&1 || git fetch -q --unshallow origin >>"$BL" 2>&1 || git fetch -q origin >>"$BL" 2>&1
	git worktree add -f ../base_wt FETCH_HEAD >>"$BL" 2>&1 || git worktree add -f ../base_wt "$BASE" >>"$BL" 2>&1
	[ -d ../base_wt ] || { echo "BENCH base checkout failed: $(tail -2 "$BL")"; }
	cp tools/dev_city_bench.gd ../base_wt/tools/dev_city_bench.gd
	echo "== bench base $(git -C ../base_wt rev-parse --short HEAD) vs lane $(git rev-parse --short HEAD), case $CASE x $N, --modern, day + night"
	(cd ../base_wt && $G --headless --path . --import >/dev/null 2>&1)
	for i in $(seq 1 "$N"); do
		for HOUR in day night; do
			FL="--modern"
			[ "$HOUR" = "night" ] && FL="--modern --night"
			for SIDE in lane base; do
				D=.
				[ "$SIDE" = "base" ] && D=../base_wt
				L=$(cd $D && timeout 1200 $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/dev_city_bench.gd -- --case=$CASE --fps $FL 2>&1 | tee -a "$PWD/../bench_$SIDE.txt" | grep -E "^DCB FPS" | tail -1)
				echo "$SIDE $HOUR $i $L" | tee -a "$BL"
			done
		done
	done
	for HOUR in day night; do
		for SIDE in lane base; do
			grep "^$SIDE $HOUR " "$BL" | grep -oE "avg_ms=[0-9.]+" | cut -d= -f2 | sort -n | awk -v s=$SIDE -v h=$HOUR '{a[NR]=$1} END {if (NR==0) {print "MEDIAN " h " " s " none"} else {m=(NR%2)?a[(NR+1)/2]:(a[NR/2]+a[NR/2+1])/2; print "MEDIAN " h " " s " avg_ms " m " runs " NR}}'
		done
	done | tee -a "$BL" > $OUT/bench_median.txt
	cat $OUT/bench_median.txt
	for HOUR in day night; do
		awk -v h=$HOUR '$2 == h && $3 == "lane" {l=$5} $2 == h && $3 == "base" {b=$5} END {if (b > 0) printf "BENCH %s lane vs base: %+.2f%%\n", h, (l - b) / b * 100}' $OUT/bench_median.txt
	done | tee -a $OUT/bench_median.txt
	grep -h "SCRIPT ERROR" ../bench_lane.txt ../bench_base.txt 2>/dev/null | head -5
fi
if [ "${MODCIV_SUITE:-0}" = "1" ]; then
	echo "== full suite"
	COLONY_SUITE_WATCHDOG_MIN=30 bash tools/cloud_suite.sh
	mkdir -p $OUT/suite && cp suite_out/*.log $OUT/suite/ 2>/dev/null || true
fi
