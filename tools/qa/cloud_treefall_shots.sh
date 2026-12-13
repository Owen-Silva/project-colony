#!/usr/bin/env bash
# Lane v021-treefall2: a chopped tree falls, lands and hands over to its lying trunk, chopped through the real play
# path (tools/qa/treefall_shots.gd). Two passes: --mode=base on the gen-1 boot world (tree/* trees) and --mode=bio on
# --worldgen=2 (bio/<key>/* trees). Judge by the last line: "TREEFALL GATE OK" (both passes "TREEFALL PASS OK", no
# SCRIPT ERROR) or "TREEFALL GATE FAIL". An ALSA ERR_CANT_OPEN line is harmless.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL: apt libgl1 libgl1-mesa-dri unzip xvfb + Godot 4.7.2 zip>" -- "bash tools/qa/cloud_treefall_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 1280x720x24")
fi
S=${SEED:-7}
OK=1
# the unit test first (break_fx: the pile hidden until the landing, the fall's ground shadows)
COLONY_TEST_ONLY=test_break_fx timeout 600 $G --headless --path . -s tests/run_tests.gd > unit_break_fx.log 2>&1
grep -E "FAIL|passed, |script errors" unit_break_fx.log | head -20
grep -q "^[0-9]* passed, 0 failed" unit_break_fx.log && grep -q "script errors: 0" unit_break_fx.log || OK=0
for M in base bio; do
	EXTRA=""
	[ "$M" = bio ] && EXTRA="--worldgen=2"
	timeout 900 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/treefall_shots.gd -- --no-title $EXTRA --seed=$S --mode=$M --out=shots/$M > shots_godot_$M.log 2>&1
	echo "pass $M exit $?"
	grep -E "TREEFALL (mode|LOOK|NOTE|ASSERT|SHADE|FLOOR|PASS|SHOTS|[a-z]+_[a-c] felled)|SCRIPT ERROR|Parse Error|ERROR:|at: " shots_godot_$M.log | head -130
	grep -q "TREEFALL PASS OK $M" shots_godot_$M.log || OK=0
	grep -q "SCRIPT ERROR\|Parse Error" shots_godot_$M.log && OK=0
	for f in shots/$M/*.png; do [ -e "$f" ] && mv "$f" "shots/$(basename "$f")"; done
done
ls shots | grep -c png
ls shots | grep -E "sheet|full" | head -40
if [ $OK = 1 ]; then echo "TREEFALL GATE OK"; else echo "TREEFALL GATE FAIL"; fi
