#!/usr/bin/env bash
# Swim lane, one cloud run (cloudtest, Linux + xvfb + llvmpipe): proof shots of swimming in the running game
# (tools/army_view_tool.gd --swim: a painted river and lake) at 1366x768 into shots/swim/. Judge by "AVT SHOTS errors:".
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_swim_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/swim
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
RES=1366x768
$G --path . --rendering-driver opengl3 --resolution $RES -s tools/army_view_tool.gd --no-title -- --swim \
	--out=shots/swim --tag=$RES > shots/swim_log.txt 2>&1
grep -E "AVT|SCRIPT ERROR|Parse Error|^ERROR|^ +at: " shots/swim_log.txt | head -80
ls shots/swim | wc -l
