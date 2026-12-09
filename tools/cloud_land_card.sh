#!/usr/bin/env bash
# Lane land-card, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the full suite (tools/cloud_suite.sh; SUITE=0
# skips it), then the Landing laws card shots (tools/landing_laws_shots.gd) at 640x360 (ui 1x), 800x600 and 1024x768
# (small / 4:3 windows), 1280x720 (2x) and 1920x1080 (3x) into shots/. Judge the "LANDING camp:" lines (party and
# crate on screen and clear of the card) and "LANDING SHOTS errors: 0"; LOOK at the PNGs.
# cloudtest --committed --display --timeout 30 --artifacts "shots/*.png" --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_land_card.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
if [ "${SUITE:-1}" != "0" ]; then
	bash tools/cloud_suite.sh | tail -40
else
	$G --headless --path . --import >/dev/null 2>&1
fi
mkdir -p shots
for r in 640x360 800x600 1024x768 1280x720 1920x1080; do
	echo "== $r"
	$G --path . --resolution $r --rendering-driver opengl3 -s tools/landing_laws_shots.gd --no-title -- --out=shots --tag=$r 2>&1 | grep -E "LANDING|SCRIPT ERROR"
done
