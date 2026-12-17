#!/usr/bin/env bash
# Navy N5 step 2b, one cloud run (cloudtest, Linux + xvfb + llvmpipe): proof shots of the navy defence pieces (aa_gun,
# coastal_gun, radar_post: game/army_view.gd MOD_DEFS cells 42-47) in the running game (tools/qa/navy_wall_shots.gd:
# day 1x, day + night zoomed, plus the side-atlas cell sheet) at 1280x720 and 1920x1080 into shots/navy_walls/.
# Judge by the "NAVYWALL SHOTS errors:" lines (0 = good), then LOOK at the PNGs.
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_navy_wall_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/navy_walls
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
for RES in 1280x720 1920x1080; do
	$G --path . --rendering-driver opengl3 --resolution $RES -s tools/qa/navy_wall_shots.gd --no-title -- \
		--out=shots/navy_walls --tag=$RES > shots/navy_walls_log_$RES.txt 2>&1
	grep -E "NAVYWALL|SCRIPT ERROR|Parse Error|^ERROR|^ +at: " shots/navy_walls_log_$RES.txt | cut -c1-900 | head -60
done
ls shots/navy_walls | wc -l
