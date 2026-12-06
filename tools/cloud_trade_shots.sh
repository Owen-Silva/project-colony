#!/usr/bin/env bash
# Trade screenshots on cloud (cloudtest, Linux + xvfb + llvmpipe): tools/trade_shots.gd in the real game at
# 1920x1080 (the Trade screen also at 1280x720). Screenshots only: frame times there mean nothing.
# cloudtest --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/cloud_trade_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/trade_shots.gd -- --no-title --seed=${SEED:-11} --out=shots 2>&1 \
	| grep -E "TRADE SHOT|SCRIPT ERROR|ERROR|at: " | head -40
ls -la shots
