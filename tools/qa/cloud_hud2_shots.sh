#!/usr/bin/env bash
# Survival HUD / notice screenshots on cloud (lane fix-hud2): tools/qa/hud2_shots.gd at 1280x720, 1366x768,
# 1920x1080 and 2560x1440 (starter / full Controls card, STORAGE FULL, stage-up card, "You are" card, join toast).
# Screenshots only. Judge by the "HUD2 SHOT" lines (7 a size = 28) and no SCRIPT ERROR.
# cloudtest --committed --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/qa/cloud_hud2_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/hud2_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > shots_godot.log 2>&1
echo "exit $?"
grep -E "HUD2|SCRIPT ERROR|ERROR|at: " shots_godot.log | head -80
echo "HUD2 SHOT lines: $(grep -c 'HUD2 SHOT' shots_godot.log)"
ls shots | head -40
