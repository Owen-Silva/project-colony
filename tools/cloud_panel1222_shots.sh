#!/usr/bin/env bash
# Lane panel-1222: pictures of the building panel at the three screen sizes (cloud, xvfb + opengl3).
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/cloud_panel1222_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
for r in 1280x720 1366x768 1920x1080; do
	timeout 400 $G --path . --rendering-driver opengl3 --resolution "$r" -s tools/panel1222_shots.gd --no-title --seed=424242 \
		-- --out="$PWD/shots" --tag="${r#*x}" 2>&1 | grep -E "P1222|SCRIPT ERROR|ERROR:|at: " | head -40
done
ls shots | sed 's/^/[shot] /'
