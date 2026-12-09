#!/usr/bin/env bash
# Lane cit-view, one cloud run (cloudtest, Linux + xvfb + llvmpipe): full suite (tools/cloud_suite.sh), then the citizens
# view screenshots (tools/cit_view_shots.gd: crests, crew sash, intent ghost + tag, tooltip, market bubbles, 0.5x
# command view; day and night) at 1280x720 and 1920x1080 into shots/.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_view.sh"
# SHOTS_ONLY=1: skip the suite.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1
[ "${SHOTS_ONLY:-0}" = "1" ] || bash tools/cloud_suite.sh | tail -40
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
for r in 1280x720 1920x1080; do
	$G --path . --resolution $r --rendering-driver opengl3 -s tools/cit_view_shots.gd --no-title -- --out=shots --tag=$r 2>&1 | grep -E "CITVIEW|SCRIPT ERROR"
done
# diagnostic: the same shots with the tunic shader's double texel multiply patched at runtime (see _fix_tunic)
$G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/cit_view_shots.gd --no-title -- --out=shots --tag=1280x720_fixtunic --fix-tunic 2>&1 | grep -E "CITVIEW (SHOT|SHOTS|--fix)|SCRIPT ERROR"
