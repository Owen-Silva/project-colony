#!/usr/bin/env bash
# Pacts in the players list, screenshots on cloud (lane pacts): tools/pacts_shots.gd at 1920x1080 and 1280x720.
# Run with cloudtest --committed --display and the --setup of tools/cloud_mp_ui_shots.sh, --artifacts "shots/*.png".
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/pacts_shots.gd -- --phase=game --no-title --seed=${SEED:-11} --out=shots 2>&1 \
	| grep -E "MP UI|PACTS|SCRIPT ERROR|ERROR|at: " | head -120
ls -la shots
