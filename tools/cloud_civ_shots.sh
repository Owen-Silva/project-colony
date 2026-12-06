#!/usr/bin/env bash
# Other civilizations on cloud (cloudtest, Linux + xvfb + llvmpipe), lane civs: the civ layer's perf pass
# (headless; CPU numbers of a cloud runner, not the laptop), the full headless suite (FAIL/SKIP lines,
# test_civs_view, the summary), then the windowed screenshots of tools/civ_shots.gd at 1920x1080 (lane civs2:
# + the hover line, a shrunk town with abandoned houses, ruins by day and night), then the style sheets
# (samples + one ruins sheet per style: intact | abandoned | ruin per role and tech, broken walls).
# cloudtest --display --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/cloud_civ_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
echo "== civ layer perf (headless)"
for i in 1 2; do   # twice: the steady numbers move between runs on a shared runner
	$G --headless --path . -s tools/civ_shots.gd -- --perf 2>&1 | grep -E "CIVPERF|SCRIPT ERROR|^ERROR" | head -40
done
echo "== full suite (headless)"
$G --headless --path . -s tests/run_tests.gd 2>&1 | grep -E "^FAIL|^SKIP|civs_view|passed,|^  \[|SCRIPT ERROR" | head -60
echo "== screenshots (windowed, 1920x1080)"
$G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/civ_shots.gd -- --no-title --seed=77 --out=shots 2>&1 \
	| grep -E "CIV SHOT|CIV GOTO|CIV FALL|SCRIPT ERROR|^ERROR" | head -60
echo "== style sample sheets (headless)"
$G --headless --path . -s tools/civ_sheet.gd -- --out=shots 2>&1 | grep -E "sheet|SCRIPT ERROR|^ERROR" | head -10
$G --headless --path . -s tools/civ_sheet.gd -- --out=shots --ruins 2>&1 | grep -E "sheet|ms|SCRIPT ERROR|^ERROR" | head -20
ls -la shots
