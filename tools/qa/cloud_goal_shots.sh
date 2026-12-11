#!/usr/bin/env bash
# Goal cards screenshots on cloud (lane goal-cards-shots): tools/qa/goal_shots.gd at 1280x720 and 2560x1440, citizens ON
# (strip, checklist, strip / checklist with the Controls card + STORAGE FULL + a toast, the dismissed "Goals" button).
# Plus Build mode (picker docked left) at 1280x720, 1366x768, 1920x1080, 2560x1440: the Goals button, checklist, strip.
# Screenshots only. Judge by the "GOAL SHOT" lines (16 + 12 Build = 28), no "GOAL OVERLAP" (side panels included), no
# "FAIL" (WAIT PRESS / HOLD, PANEL CLOSE) and no SCRIPT ERROR.
# cloudtest --committed --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/qa/cloud_goal_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/goal_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > shots_godot.log 2>&1
echo "exit $?"
grep -E "GOAL|SCRIPT ERROR|ERROR|at: " shots_godot.log | head -300
echo "GOAL SHOT lines: $(grep -c 'GOAL SHOT [a-z]' shots_godot.log)"
echo "GOAL OVERLAP lines: $(grep -c 'GOAL OVERLAP' shots_godot.log)"
echo "GOAL BUILD shots: $(grep -c 'GOAL SHOT build_' shots_godot.log)"
echo "GOAL FAIL lines: $(grep -c 'GOAL.* FAIL' shots_godot.log)"
ls shots | head -40
