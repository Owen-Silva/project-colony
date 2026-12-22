#!/usr/bin/env bash
# Lane cit-herd (2026-12-10), one cloud run: the no-player food probe (tools/qa/cit_food_probe.gd, the test_cit_grow
# world) on BASE, PREV and this tree, the citizens tests (COLONY_TEST_ONLY=test_cit_) on this tree, then the base vs
# lane measure (tools/qa/cloud_cit_herd.sh, SEEDS/MIN as there). Prints the FOODPROBE lines per side, the tests'
# FAIL lines and summary, and the measure's output.
#   BASE default 75c19c66   PREV default d513b267   PMIN probe minutes, default 60   SKIP_MEASURE=1 skips the measure
# cloudtest --committed --timeout 60 --artifacts "citherd_out/**" --setup "<SH>" -- bash tools/qa/cloud_cit_food_probe.sh
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-75c19c66}
PREV=${PREV:-d513b267}
PMIN=${PMIN:-60}
OUT=$PWD/citherd_out
mkdir -p "$OUT"
echo "lane tree: $(git log --oneline -1 | cut -c1-120)"
bash tools/godot_import.sh "$G" . "$OUT/import_lane.log" || exit 1
rm -rf ../probe_full
git clone -q https://github.com/Owen-Silva/project-colony.git ../probe_full
declare -A DIR
DIR[lane]=$PWD
for side in base prev; do
	sha=$BASE
	[ "$side" = prev ] && sha=$PREV
	d=$(cd .. && pwd)/probe_$side
	rm -rf "$d"
	git -C ../probe_full worktree add -q --detach "$d" "$sha" || { echo "FOODPROBE no commit $sha"; exit 1; }
	mkdir -p "$d/tools/qa" && cp tools/qa/cit_food_probe.gd "$d/tools/qa/cit_food_probe.gd"
	bash tools/godot_import.sh "$G" "$d" "$OUT/import_$side.log" || exit 1
	DIR[$side]=$d
done
for side in base prev lane; do
	(cd "${DIR[$side]}" && $G --headless --path . -s tools/qa/cit_food_probe.gd -- --min=$PMIN) >"$OUT/probe_$side.log" 2>&1 &
done
(COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_cit_ $G --headless --path . -s tests/run_tests.gd) >"$OUT/cit_tests.log" 2>&1 &
[ "${SKIP_MEASURE:-0}" = "1" ] || NO_LANE_IMPORT=1 bash tools/qa/cloud_cit_herd.sh >"$OUT/measure.txt" 2>&1
wait
for side in base prev lane; do
	echo "== probe $side ($(git -C "${DIR[$side]}" log --oneline -1 | cut -c1-60))"
	grep -E "^FOODPROBE" "$OUT/probe_$side.log" | cut -c1-330
	echo "probe $side script errors: $(grep -c "SCRIPT ERROR" "$OUT/probe_$side.log")"
	grep -A3 "SCRIPT ERROR" "$OUT/probe_$side.log" | head -8
done
echo "== cit tests"
grep -E "^FAIL|^  \[|CITGROW|CITHERD lockstep|passed, .* failed" "$OUT/cit_tests.log" | cut -c1-400
echo "cit tests script errors: $(grep -c "SCRIPT ERROR" "$OUT/cit_tests.log")"
grep -A3 "SCRIPT ERROR" "$OUT/cit_tests.log" | head -12
[ "${SKIP_MEASURE:-0}" = "1" ] || { echo "== measure"; grep -vE "^\s*$" "$OUT/measure.txt" | cut -c1-900; }
