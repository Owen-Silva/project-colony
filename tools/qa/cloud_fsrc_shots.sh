#!/usr/bin/env bash
# Lane fs-rc on cloud (Linux, xvfb + opengl3): tools/qa/fsrc_shots.gd at 1280x720 and 1920x1080, the firm building
# panel's Status line (fix 3b) and the Build dock's "short: ... (storage full)" tooltip (fix 3a). Shots in shots/.
# Judge by "FSRC SHOT" lines, "FSRC DONE" (twice) and no SCRIPT ERROR.
# cloudtest --committed --display --timeout 40 --setup "<SGL>" --artifacts "shots/**" -- "bash tools/qa/cloud_fsrc_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots suite_out
timeout 300 $G --headless --path . --import >suite_out/import.log 2>&1
for R in 1280x720 1920x1080; do
	timeout 600 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution $R \
		-s tools/qa/fsrc_shots.gd -- --out=shots --res=$R >shots/fsrc-$R.log 2>&1
	echo "exit $R $?"
	grep -E "^FSRC|SCRIPT ERROR|Parse Error|   at: " shots/fsrc-$R.log | head -60
done
ls shots
