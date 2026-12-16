#!/usr/bin/env bash
# fs-draw: before/after shots of the same paused scenes (tools/dev_city_bench.gd --shots), head vs BASE_SHA (the base
# gets head's bench script, measuring only), then a pixel diff (tools/fs_draw_diff.gd). Cases: DCB_SHOT_CASES.
# cloudtest --committed --display --fetch-depth 0 --artifacts "shots/**" --setup "<SGL setup>" -- "BASE_SHA=<sha> bash tools/cloud_fs_draw_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/head shots/base shots/diff
git worktree add -q /tmp/base "${BASE_SHA:?}"
cp tools/dev_city_bench.gd /tmp/base/tools/dev_city_bench.gd
$G --headless --path . --import >/dev/null 2>&1
$G --headless --path /tmp/base --import >/dev/null 2>&1
for C in ${DCB_SHOT_CASES:-town city}; do
	for side in head base; do
		D=.; [ $side = base ] && D=/tmp/base
		echo "== shots $C $side"
		timeout 900 $G --path $D --resolution 1280x720 --rendering-driver opengl3 -s tools/dev_city_bench.gd -- --case=$C --shots=$PWD/shots/$side 2>&1 | grep -E "^DCB SHOT|SCRIPT ERROR|SHADER ERROR|^ERROR" | head -20
	done
done
echo "== noise floor: head vs head 40 frames later (time-driven pixels)"
$G --headless --path . -s tools/fs_draw_diff.gd -- shots/head shots/head/again shots/noise 2>&1 | grep -E "SHOTDIFF|SCRIPT ERROR"
if [ -d shots/head/legacy ]; then
	echo "== same frame: head vs head/legacy (shadows one canvas item each)"
	$G --headless --path . -s tools/fs_draw_diff.gd -- shots/head shots/head/legacy shots/legacy 2>&1 | grep -E "SHOTDIFF|SCRIPT ERROR"
fi
echo "== head vs base"
$G --headless --path . -s tools/fs_draw_diff.gd -- shots/head shots/base shots/diff 2>&1 | grep -E "SHOTDIFF|SCRIPT ERROR"
