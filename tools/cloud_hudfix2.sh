#!/usr/bin/env bash
# Lane hudfix2 screenshots + error count on cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/hudfix2_shots.gd
# at 1280x720, 1366x768 and 1920x1080. Screenshots only: frame times there mean nothing.
# cloudtest --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/cloud_hudfix2.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
TAG=${TAG:-x}
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
for R in 1280x720 1366x768 1920x1080; do
	H=${R#*x}
	$G --path . --rendering-driver opengl3 --resolution $R -s tools/hudfix2_shots.gd -- --no-title --seed=${SEED:-77} --out=shots --tag=${TAG}_$H 2>&1 \
		> run_$H.log 2>&1; grep -E "HUDFIX2|SCRIPT ERROR" run_$H.log | grep -v "SHOT shots/map" | head -40; echo "HUDFIX2 already-connected lines ($H): $(grep -c "already connected" run_$H.log)"
done
ls shots | head -80
