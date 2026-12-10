#!/usr/bin/env bash
# Lane army-view, one cloud run (cloudtest, Linux + xvfb + llvmpipe): proof shots of game/army_view.gd in the running game
# (tools/army_view_tool.gd --shots) at 1280x720 and 1920x1080 into shots/av/. Judge by the "AVT SHOTS errors:" lines.
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_army_view.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/av
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
for RES in 1280x720 1920x1080; do
	$G --path . --rendering-driver opengl3 --resolution $RES -s tools/army_view_tool.gd --no-title -- --shots \
		--out=shots/av --tag=$RES > shots/av_log_$RES.txt 2>&1
	grep -E "AVT|SCRIPT ERROR|Parse Error|^ERROR|^ +at: " shots/av_log_$RES.txt | head -80
done
ls shots/av | wc -l
