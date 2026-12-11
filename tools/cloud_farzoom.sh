#!/usr/bin/env bash
# Lane v021-farzoom (cloudtest, Linux + xvfb + llvmpipe): the far-view cache (chunk_renderer.gd FarTile).
#   bash tools/cloud_farzoom.sh [tests] [bench] [rep] [ab] [period] [shots]
#   tests: tests/test_farzoom.gd + the terrain-buffer test. bench: Owen's seed (gen 2) at 0.25 / 0.5 / 1 / 2x, cache
#   on then off (--bench-off=farcache = the before) on the same runner; rep: the same again, off first.
#   period: fixed water refresh periods + frozen (the floor) + 128 px tiles at 0.25 / 0.5x.
#   ab: --bench-ab=farcache (flips every 0.5 s) at 0.25 and 0.5x. shots: tools/farzoom_shots.gd -> farzoom/shots.
# llvmpipe FPS is software GL: compare runs on the same runner, not with a laptop.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
WHAT="${*:-tests bench shots}"
SEED=1044246578
mkdir -p farzoom/shots
$G --headless --path . --import >/dev/null 2>&1
run() {   # zoom, extra args
	timeout 300 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --seed=$SEED --worldgen=2 --bench=30 --bench-zoom=$1 $2 --resolution 1280x720 --rendering-driver opengl3 2>&1 \
		| grep -E "BENCH far|BENCH result|BENCH ab|BENCH prof|SCRIPT ERROR|Parse Error" | head -6
}
if [[ " $WHAT " == *" tests "* ]]; then
	for t in test_farzoom test_perf; do
		echo "== tests $t"
		COLONY_TEST_ONLY=$t timeout 600 $G --headless --path . -s tests/run_tests.gd 2>&1 | grep -E "^(PASS|FAIL|SKIP)|passed,|  \[|farzoom motion|SCRIPT ERROR|Parse Error|test filter" | tail -40
	done
fi
if [[ " $WHAT " == *" bench "* ]]; then
	for z in 0.25 0.5 1 2; do
		echo "== bench zoom $z cache on"; run $z ""
		echo "== bench zoom $z cache off"; run $z "--bench-off=farcache"
	done
fi
if [[ " $WHAT " == *" rep "* ]]; then
	for z in 0.25 0.5 1 2; do
		echo "== rep zoom $z cache off"; run $z "--bench-off=farcache"
		echo "== rep zoom $z cache on"; run $z ""
	done
fi
if [[ " $WHAT " == *" ab "* ]]; then
	for z in 0.25 0.5; do
		echo "== ab farcache at ${z}x"; run $z "--bench-ab=farcache"
	done
fi
if [[ " $WHAT " == *" period "* ]]; then   # what the water refresh costs: fixed periods, 1000000 = frozen (the floor)
	for z in 0.25 0.5; do
		for p in 6 10 1000000; do
			echo "== period $p zoom $z cache on"; run $z "--bench-farperiod=$p"
		done
		echo "== tile 128 zoom $z cache on"; run $z "--bench-fartile=128"
	done
fi
if [[ " $WHAT " == *" shots "* ]]; then
	echo "== shots"
	timeout 400 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --seed=$SEED --worldgen=2 --bench=60 --bench-farshots="$PWD/farzoom/shots" --resolution 1280x720 --rendering-driver opengl3 2>&1 \
		| grep -E "FARSHOT|SCRIPT ERROR|Parse Error" | grep -v "shot /" | head -40
	ls farzoom/shots | head -60
fi
echo "FARZOOM done"
