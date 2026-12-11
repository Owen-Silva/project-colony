#!/usr/bin/env bash
# Lane v021-biomeview (cloudtest, Linux + xvfb + llvmpipe): the lane's tests, biome map shots + map build costs on
# 3 seeds (tools/biomeview_shots.gd), and the far-zoom bench on Owen's seed (gen 2) at 0.25 / 0.5 / 1 / 2x with an
# A/B of the main layers at 0.25x. llvmpipe FPS is software GL: compare runs with each other, not with a laptop.
#   bash tools/cloud_biomeview.sh [shots] [bench] [ab] [budget]   (budget: tools/biomeview_budget.gd on the base map files, then the lane's)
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
			| grep -E "BIOMESHOT|SCRIPT ERROR" | grep -v "shot /" | head -60
	done
	ls shots
fi
if [[ " $WHAT " == *" bench "* ]]; then
	for z in 0.25 0.5 1 2; do
		echo "== bench zoom $z"
		timeout 300 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --seed=$SEED --worldgen=2 --bench=30 --bench-zoom=$z --resolution 1280x720 --rendering-driver opengl3 2>&1 \
			| grep -E "BENCH result|BENCH dist|BENCH prof|BENCH art2|SCRIPT ERROR" | head -6
	done
fi
if [[ " $WHAT " == *" ab "* ]]; then
	for za in 0.25:chunks 0.25:objects 0.25:night 1:chunks 1:objects; do
		z=${za%%:*}; a=${za#*:}
		echo "== ab $a at ${z}x"
		timeout 300 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --seed=$SEED --worldgen=2 --bench=30 --bench-zoom=$z --bench-ab=$a --resolution 1280x720 --rendering-driver opengl3 2>&1 \
			| grep -E "BENCH result|BENCH ab|BENCH prof|SCRIPT ERROR" | head -6
	done
fi
if [[ " $WHAT " == *" budget "* ]]; then
	# Before/after on the same runner: the base map files (9a3574ec, before this lane) then the lane's.
	BASE=9a3574ec
	git fetch -q --depth=200 origin 2>/dev/null; git cat-file -e $BASE 2>/dev/null || git fetch -q origin $BASE 2>/dev/null
	mkdir -p /tmp/lanemap
	for f in game/map_view.gd game/map.gdshader game/minimap.gd; do cp $f /tmp/lanemap/$(basename $f); git show $BASE:$f > $f || echo "BUDGET no base for $f"; done
	for tag in before after; do
		if [ $tag = after ]; then for f in game/map_view.gd game/map.gdshader game/minimap.gd; do cp /tmp/lanemap/$(basename $f) $f; done; fi
		$G --headless --path . --import >/dev/null 2>&1   # the global class cache (an -s run needs Sim / Defs / MapView)
		echo "== budget $tag"
		timeout 500 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/biomeview_budget_main.gd -- $tag 2>&1 \
			| grep -E "^BUDGET|SCRIPT ERROR|Parse Error" | head -20
	done
	git status --short game/
fi
