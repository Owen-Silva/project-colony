#!/usr/bin/env bash
# fs-draw: windowed DCB FRAME + y-sort batch census, head vs AB_BASE interleaved (same machine, same run), plus the
# tests named in AB_TESTS on head. Measuring only.
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --setup "<SGL setup>" -- "AB_BASE=<sha> bash tools/cloud_fs_draw_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git worktree add -q /tmp/base "${AB_BASE:?}"
cp tools/dev_city_bench.gd /tmp/base/tools/dev_city_bench.gd
$G --headless --path . --import >/dev/null 2>&1
$G --headless --path /tmp/base --import >/dev/null 2>&1
for T in ${AB_TESTS:-}; do
	echo "== test $T"
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$T timeout 900 $G --headless --path . -s tests/run_tests.gd 2>&1 | grep -E "^FAIL|passed,|script errors|SCRIPT ERROR|SHADER ERROR" | head -20
done
for R in $(seq 1 ${AB_RUNS:-2}); do
	for C in ${AB_CASES:-city}; do
		for side in head base; do
			D=.; [ $side = base ] && D=/tmp/base
			echo "== $side $C run $R"
			timeout 1200 $G --path $D --resolution 1280x720 --rendering-driver opengl3 -s tools/dev_city_bench.gd -- --case=$C --fps ${DCB_ARGS:-} 2>&1 \
				| grep -E "^DCB (FRAME|FPS|YS|YSB|SHAD) |SCRIPT ERROR|SHADER ERROR" | cut -c1-700 | head -16
		done
	done
done
