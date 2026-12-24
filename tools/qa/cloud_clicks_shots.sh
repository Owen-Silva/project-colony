#!/usr/bin/env bash
# The new buttons of lane v030-clicks in the real game: tools/qa/clicks_shots.gd under xvfb at 1280x720, 1920x1080 and
# 2560x1440 (the biggest text). Judge by "CLK SHOT lines: 33", "CLK DONE", "CLK BAD lines: 0", "SCRIPT ERROR lines: 0".
# cloudtest --committed --display --timeout 25 --setup "<SGL>" --artifacts "shots/*.png" -- "bash tools/qa/cloud_clicks_shots.sh"
# (<SGL>: the --setup line written out in tools/qa/cloud_army_screen_shots.sh)
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
[ -d .godot/imported ] || bash tools/godot_import.sh "$G" . || exit 1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
timeout 900 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/clicks_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > clicks_godot.log 2>&1
echo "exit $?"
grep -E "CLK|SCRIPT ERROR|ERROR|at: " clicks_godot.log | head -150
echo "CLK SHOT lines: $(grep -c 'CLK SHOT ' clicks_godot.log)"
echo "CLK BAD lines: $(grep -c 'CLK BAD' clicks_godot.log)"
echo "SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' clicks_godot.log)"
ls shots | grep clicks | head -40
