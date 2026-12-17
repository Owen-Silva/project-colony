#!/usr/bin/env bash
# Navy N2, one cloud run (cloudtest, Linux + xvfb + llvmpipe): proof shots of the three warships sailing in the running
# game (tools/qa/ship_view_shots.gd: day + night, 1x + zoomed) at 1280x720 and 1920x1080 into shots/ships/.
# Judge by the "SHIPVIEW SHOTS errors:" lines (0 = good), then LOOK at the PNGs.
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_ship_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/ships
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
for RES in 1280x720 1920x1080; do
	$G --path . --rendering-driver opengl3 --resolution $RES -s tools/qa/ship_view_shots.gd --no-title -- \
		--out=shots/ships --tag=$RES > shots/ships_log_$RES.txt 2>&1
	grep -E "SHIPVIEW|SHIPLAMP|SCRIPT ERROR|Parse Error|^ERROR|^ +at: " shots/ships_log_$RES.txt | cut -c1-900 | head -60
done
ls shots/ships | wc -l
