#!/usr/bin/env bash
# Lane navy-art (N7a), one cloud run (cloudtest, Linux + xvfb + llvmpipe). Everything lands in shots/ship_art/:
#  1. tests/test_ship_art.gd alone (COLONY_TEST_ONLY=test_ship_art)                       -> tests.txt
#  2. tools/qa/ship_shots.gd: the warships at 8 facings by a dock + harbour with the barge and cargo ship, 1280x720
#     and 1920x1080 (1x) + the quay at 2x, and a 3x sheet, day + night; bake ms and texture memory -> *.png, shots.txt
# cloudtest --committed --fetch-depth 0 --timeout 30 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_ship_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
O=shots/ship_art
mkdir -p $O
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
$G --headless --path . --import >/dev/null 2>&1

echo "== tests (COLONY_TEST_ONLY=test_ship_art)"
COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_ship_art timeout 600 $G --headless --path . -s tests/run_tests.gd > $O/tests.txt 2>&1
grep -E "FAIL|SKIP|SCRIPT ERROR|Parse Error|SHIPART|passed|failed|at: " $O/tests.txt | head -60

echo "== shots"
timeout 900 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/ship_shots.gd -- --out=$O > $O/shots.txt 2>&1
grep -E "SHIPART|SCRIPT ERROR|Parse Error|ERROR|summary|at: " $O/shots.txt | head -60
ls -la $O
