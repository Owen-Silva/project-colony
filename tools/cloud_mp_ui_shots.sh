#!/usr/bin/env bash
# Multiplayer UI screenshots on cloud (cloudtest, Linux + xvfb + llvmpipe): tools/mp_ui_shots.gd, both phases,
# every shot at 1920x1080 and 1280x720: home designs + title multiplayer pages incl. the claim code (title phase), HUD players chip +
# Players panel host / claim / client views, hold-` players list 2p / 6p (game phase, --no-title). Screenshots only: frame times there mean nothing.
# cloudtest --committed --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/cloud_mp_ui_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/mp_ui_shots.gd -- --phase=title --out=shots 2>&1 \
	| grep -E "MP UI|SCRIPT ERROR|ERROR|at: " | head -60
$G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/mp_ui_shots.gd -- --phase=game --no-title --seed=${SEED:-11} --out=shots 2>&1 \
	| grep -E "MP UI|SCRIPT ERROR|ERROR|at: " | head -60
ls -la shots
