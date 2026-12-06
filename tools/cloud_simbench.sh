#!/usr/bin/env bash
# Sim tick cost on cloud (relative numbers only: Linux + xvfb + llvmpipe). Runs the seed-77 bench 2x and prints
# the BENCH result lines (avg / worst sim tick ms). Compare before/after on the same runner type, never absolute.
# cloudtest --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_simbench.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
for i in 1 2; do
	$G --path . --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH (result|colony)|SCRIPT ERROR" | head -6
done
