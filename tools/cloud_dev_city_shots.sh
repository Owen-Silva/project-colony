#!/usr/bin/env bash
# Lane exchange-start, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/dev_city_shots.gd (the dev-only
# Developed city: Create form, the city, Government Economy tab, Economy window Exchange tab) at 1280x720 and
# 1920x1080 into shots/. Prints the DCSHOT lines and the error counts.
# cloudtest --committed --display --timeout 25 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/cloud_dev_city_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
for R in 1280x720 1920x1080; do
	echo "== $R dev_city_shots"
	timeout 600 $G --path . --resolution $R --rendering-driver opengl3 -s tools/dev_city_shots.gd --no-title -- --out=shots --tag=$R 2>&1 | grep -E "DCSHOT|SCRIPT ERROR|Developed city created"
done
ls shots
