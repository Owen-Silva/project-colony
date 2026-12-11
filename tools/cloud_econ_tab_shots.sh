#!/usr/bin/env bash
# Lane econ-tab-fix, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/cit_charter_shots.gd (citizens town:
# before, day after, Government Economy tab, Economy window Overview) and tools/charter_shots.gd (non-citizens
# charter + Economy window) at 1280x720 and 1920x1080 into shots/. Prints the CITSHOT / CHARTER lines and error counts.
# cloudtest --committed --display --timeout 25 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/cloud_econ_tab_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
for R in 1280x720 1920x1080; do
	echo "== $R cit_charter_shots"
	$G --path . --resolution $R --rendering-driver opengl3 -s tools/cit_charter_shots.gd --no-title --seed=424242 -- --out=shots --tag=$R 2>&1 | grep -E "CITSHOT|SCRIPT ERROR"
	echo "== $R charter_shots"
	$G --path . --resolution $R --rendering-driver opengl3 -s tools/charter_shots.gd --no-title --seed=424242 -- --out=shots --tag=$R 2>&1 | grep -E "CHARTER|SCRIPT ERROR"
done
ls shots
