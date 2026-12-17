#!/usr/bin/env bash
# Army screen on cloud (lane army-ui-screen): first the lane test file (tests/test_army_screen.gd, headless, via
# tools/cloud_suite.sh with COLONY_TEST_ONLY), then tools/qa/army_screen_shots.gd under xvfb: every tab of
# ui/army_screen.gd at 1280x720 and 1920x1080 (+ the empty Recruit state, the discharge confirm, Relations with 2 players).
# Judge by the suite's "N passed, M failed" line, the "ARMY SHOT" lines (16), "ARMY DONE", no OFFSCREEN, no SCRIPT ERROR.
# navy-n8: then tools/qa/cloud_navy_ui_qa.sh (navy shots, both sizes): judge by "NAVYUI GATE OK".
# cloudtest --committed --display --timeout 20 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/qa/cloud_army_screen_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
if [ "${ARMY_SKIP_TESTS:-0}" != "1" ]; then
	COLONY_TEST_ONLY=test_army_screen COLONY_SUITE_WATCHDOG_MIN=6 bash tools/cloud_suite.sh 2>&1 | tail -40
	grep -E "^  \[" suite_out/suite.log | head -40   # t.check failure messages
else
	timeout 300 $G --headless --path . --import >/dev/null 2>&1
fi
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/army_screen_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > shots_godot.log 2>&1
echo "exit $?"
grep -E "ARMY|SCRIPT ERROR|ERROR|at: " shots_godot.log | head -200
echo "ARMY SHOT lines: $(grep -c 'ARMY SHOT ' shots_godot.log)"
echo "ARMY OFFSCREEN lines: $(grep -c 'OFFSCREEN' shots_godot.log)"
echo "SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' shots_godot.log)"
ls shots | head -40
# navy-n8: the Ships section, the port picker, the Navy panel with fuel bars and the route previews (good and refused)
# need a dock on the map, which this world has not; tools/qa/navy_ui_qa.gd shoots them (port arena, real controls) at
# 1280x720 and 1920x1080. ARMY_NAVY=0 skips it.
if [ "${ARMY_NAVY:-1}" = "1" ]; then
	bash tools/qa/cloud_navy_ui_qa.sh
fi
