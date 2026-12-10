#!/usr/bin/env bash
# Lane charter-handover, cloud (cloudtest --display, Linux + xvfb + llvmpipe): the citizens town at 1280x720 just
# before the charter and one game day after (tools/cit_charter_shots.gd) into shots/. Prints the CITSHOT lines and
# "CITSHOTS errors: N".
# cloudtest --committed --display --timeout 30 --artifacts "shots/*.png" --setup "<SGL: godot + libgl1 libgl1-mesa-dri unzip xvfb>" -- "bash tools/cloud_cit_charter_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
$G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/cit_charter_shots.gd --no-title --seed=424242 -- --out=shots --tag=1280x720 2>&1 | grep -E "CITSHOT|SCRIPT ERROR"
