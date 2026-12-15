#!/usr/bin/env bash
# Lane v023-outart, one cloud run (cloudtest, Linux + xvfb): the tests that touch the outpost sprite, the army art and
# the army view one file at a time, then tools/outart_sheet.gd (contact sheets headless, the in-game outpost + trap
# row windowed with 2 players) into shots/outart/. Options (environment):
#   OUTART_SHEETS=0  skip the tests, sheets and shots (bench only)
#   OUTART_DENSE=1   also tools/modern_civ_sheet.gd --town (the dense district night shot: lit vs glowing houses)
#   OUTART_BENCH=1   A/B frame time: tools/dev_city_bench.gd --case=${OUTART_BENCH_CASE:-city} --fps --modern, windowed,
#                    by day and at night (--night), alternating this tree and BASE (default f5fcf3e4, a git worktree
#                    given this tree's dev_city_bench.gd) OUTART_BENCH_N times (default 3) each; prints every DCB FPS
#                    line and the median avg_ms per side and hour with the change in %.
# cloudtest --committed --display --timeout 60 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_outart.sh"
# (tools/cloud_modern_civ.sh pattern)
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=shots/outart
mkdir -p $OUT
$G --headless --path . --import >/dev/null 2>&1
if [ "${OUTART_SHEETS:-1}" = "1" ]; then
	for T in test_art. art2 army_art army_walls army_ui_v021 modern_civ s3b_view outposts; do
		COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$T timeout 600 $G --headless --path . -s tests/run_tests.gd > $OUT/tests_$T.txt 2>&1
		echo "== tests $T (exit $?)"
		grep -E "^FAIL|passed,|SCRIPT ERROR|Parse Error|^ +at: " $OUT/tests_$T.txt | head -20
	done
	# the gun turret before / after: the base tree's army_beasts.gd (full sha: GitHub serves a fetch by full sha only)
	git fetch -q --depth=1 origin "${OUTART_BASE:-f5fcf3e4fe77bb8eca35494df093b3a8028e9d4f}" 2>/dev/null && git show FETCH_HEAD:game/art/recipes/army_beasts.gd > tools/_beasts_base.gd 2>/dev/null || rm -f tools/_beasts_base.gd
	timeout 900 $G --headless --path . -s tools/outart_sheet.gd -- --out=$OUT > $OUT/sheet_log.txt 2>&1
	rm -f tools/_beasts_base.gd
	echo "== sheets (exit $?)"
	grep -E "OUTART|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " $OUT/sheet_log.txt | head -40
	timeout 600 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/outart_sheet.gd --no-title -- --game --mp-players=2 --out=$OUT > $OUT/game_log.txt 2>&1
	echo "== game (exit $?)"
	grep -E "OUTART|SCRIPT ERROR|Parse Error|^ +at: " $OUT/game_log.txt | head -60
fi
if [ "${OUTART_DENSE:-0}" = "1" ]; then
	# the night gap: tools/modern_civ_sheet.gd town shots (dense_night_1x: lit on screen S, glowing G in B boxes)
	mkdir -p $OUT/town
	timeout 600 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/modern_civ_sheet.gd --no-title -- --town --out=$OUT/town > $OUT/town_log.txt 2>&1
	echo "== town (exit $?)"
	grep -E "MODCIV (shot|town)|SCRIPT ERROR|Parse Error|^ +at: " $OUT/town_log.txt | head -30
fi
if [ "${OUTART_BENCH:-0}" = "1" ]; then
	# full sha: GitHub serves a fetch by full sha only
	BASE=${OUTART_BASE:-f5fcf3e4fe77bb8eca35494df093b3a8028e9d4f}
	CASE=${OUTART_BENCH_CASE:-city}
	N=${OUTART_BENCH_N:-3}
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
