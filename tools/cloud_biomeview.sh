#!/usr/bin/env bash
# Lane v021-biomeview (cloudtest, Linux + xvfb + llvmpipe): the lane's tests, biome map shots + map build costs on
# 3 seeds (tools/biomeview_shots.gd), and the far-zoom bench on Owen's seed (gen 2) at 0.25 / 0.5 / 1 / 2x with an
# A/B of the main layers at 0.25x. llvmpipe FPS is software GL: compare runs with each other, not with a laptop.
#   bash tools/cloud_biomeview.sh [shots] [bench] [ab]
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
U="$HOME/.local/share/godot/app_userdata/Project Colony"
WHAT="${*:-shots bench ab}"
mkdir -p shots
SEED=1044246578
if [[ " $WHAT " == *" shots "* ]]; then
	echo "== lane tests"
	COLONY_TEST_ONLY=test_biomeview_map timeout 600 $G --headless --path . -s tests/run_tests.gd 2>&1 | grep -E "^(PASS|FAIL|SKIP)|passed,|  \[|SCRIPT ERROR|test filter" | tail -30
	for s in $SEED 77 31337; do
		echo "== shots seed $s"
		timeout 400 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --seed=$s --worldgen=2 --biome-shots="$PWD/shots" --resolution 1280x720 --rendering-driver opengl3 2>&1 \
			| grep -E "BIOMESHOT|SCRIPT ERROR|ERROR:" | grep -v "shot /" | head -40
	done
	ls shots
fi
if [[ " $WHAT " == *" bench "* ]]; then
	for z in 0.25 0.5 1 2; do
		echo "== bench zoom $z"
		timeout 300 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --seed=$SEED --worldgen=2 --bench=30 --bench-zoom=$z --resolution 1280x720 --rendering-driver opengl3 2>&1 \
			| grep -E "BENCH result|BENCH dist|SCRIPT ERROR" | head -5
	done
fi
if [[ " $WHAT " == *" ab "* ]]; then
	for a in chunks objects night; do
		echo "== ab $a at 0.25x"
		timeout 300 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --seed=$SEED --worldgen=2 --bench=30 --bench-zoom=0.25 --bench-ab=$a --resolution 1280x720 --rendering-driver opengl3 2>&1 \
			| grep -E "BENCH result|BENCH ab|SCRIPT ERROR" | head -5
	done
fi
