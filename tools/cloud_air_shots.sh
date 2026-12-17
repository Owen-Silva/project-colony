#!/usr/bin/env bash
# navy-n7b, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the warplane proof (tools/qa/air_shots.gd: bake report,
# facing sheets, parked / flying over land / over sea / crash shots in the running game, day + night, and the FPS A/B
# of 30 flying planes vs none) at 1280x720 and 1920x1080 into shots/air/.
# Judge by the "AIRFPS ... VERDICT" and "AIRSHOTS errors:" lines (0 = good), then LOOK at the PNGs.
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_air_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/air
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
for RES in 1280x720 1920x1080; do
	$G --path . --rendering-driver opengl3 --resolution $RES -s tools/qa/air_shots.gd --no-title -- \
		--out=shots/air --tag=$RES ${AIR_ARGS:-} > shots/air_log_$RES.txt 2>&1
	grep -E "AIRSHOTS|AIRFPS|SCRIPT ERROR|Parse Error|^ERROR|^ +at: " shots/air_log_$RES.txt | cut -c1-1200 | head -80
done
ls shots/air | wc -l
