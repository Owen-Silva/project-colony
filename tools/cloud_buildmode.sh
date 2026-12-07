#!/usr/bin/env bash
# Lane buildmode screenshots on cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/buildmode_shots.gd at
# 1280x720 and 1920x1080. Screenshots only.
# cloudtest --committed --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/cloud_buildmode.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
TAG=${TAG:-bm}
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
for R in 1280x720 1920x1080; do
	H=${R#*x}
	$G --path . --rendering-driver opengl3 --resolution $R -s tools/buildmode_shots.gd -- --no-title --seed=${SEED:-7} --out=shots --tag=${TAG}_$H \
		> run_$H.log 2>&1
	grep -E "BUILDMODE|SCRIPT ERROR|ERROR:" run_$H.log | head -40
	echo "BUILDMODE script errors ($H): $(grep -c "SCRIPT ERROR" run_$H.log)"
done
ls shots
