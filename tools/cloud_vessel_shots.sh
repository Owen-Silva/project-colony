#!/usr/bin/env bash
# Lane v022-tr-views, one cloud run (cloudtest, Linux + xvfb + llvmpipe): tests/test_vessel_layer.gd alone
# (COLONY_TEST_ONLY=test_vessel_layer), then tools/vessel_shots.gd in the real game (shots + VESSEL PERF 0 vs 50
# vessels on screen; frame times on llvmpipe are relative only). Shots in shots/, test log in shots/tests.txt.
# cloudtest --committed --timeout 30 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_vessel_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
echo "== tests (COLONY_TEST_ONLY=test_vessel_layer)"
COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_vessel_layer timeout 600 $G --headless --path . -s tests/run_tests.gd > shots/tests.txt 2>&1
grep -E "FAIL|SKIP|SCRIPT ERROR|Parse Error|passed|failed|at: " shots/tests.txt | head -80
echo "== shots + perf"
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
timeout 900 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/vessel_shots.gd -- \
	--no-title --mp-players=2 --seed=${SEED:-11} --out=shots 2>&1 | tee shots/shots.txt \
	| grep -E "VESSEL (SHOT|HOVER|FAIL|PERF|SITE)|SCRIPT ERROR|Parse Error|ERROR|at: " | head -160
ls -la shots
