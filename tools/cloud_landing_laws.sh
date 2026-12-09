#!/usr/bin/env bash
# Lane landing-laws, one cloud run (cloudtest, Linux + xvfb + llvmpipe): full suite (tools/cloud_suite.sh), the Landing
# laws card shots (tools/landing_laws_shots.gd) at 640x360 (ui 1x), 1280x720 (2x) and 1920x1080 (3x) into shots/, then the
# state-hash A/B against origin/main (tools/cloud_cit_ab.sh: citizens off, SEEDS/REPS/MINUTES below) for the
# text/comment/dead-constant changes: judge "CIT AB hash equal n/N".
# cloudtest --committed --display --timeout 45 --artifacts "shots/*.png" --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_landing_laws.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/cloud_suite.sh | tail -40
mkdir -p shots
for r in 640x360 1280x720 1920x1080; do
	$G --path . --resolution $r --rendering-driver opengl3 -s tools/landing_laws_shots.gd --no-title -- --out=shots --tag=$r 2>&1 | grep -E "LANDING|SCRIPT ERROR"
done
SEEDS=${SEEDS:-1-3} REPS=${REPS:-1} MINUTES=${MINUTES:-10} bash tools/cloud_cit_ab.sh 2>&1 | tail -12
