#!/usr/bin/env bash
# v0.2.1 map-command on cloud, one run: the lane's test files headless (tests/test_map_command.gd,
# tests/test_map_command_ui.gd, tests/test_map_overlays.gd, each through tools/cloud_suite.sh with COLONY_TEST_ONLY),
# then tools/qa/map_command_shots.gd under xvfb at 1280x720 and 1920x1080 (the army panel, a scout sweeping with fog
# revealed, a blockade on a road, the patrol tool + the sent route).
# Judge by each "summary:" line, "MC SHOT lines: 10", "MC DONE", no MC OVERLAP, no SCRIPT ERROR.
# cloudtest --committed --timeout 30 --setup "<SGL>" --artifacts "mcshots/**" -- "bash tools/qa/cloud_map_command.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p mcshots
for f in test_map_command test_map_command_ui test_map_overlays; do
	echo "=== suite $f"
	COLONY_TEST_ONLY=$f COLONY_SUITE_WATCHDOG_MIN=8 bash tools/cloud_suite.sh 2>&1 | tail -25
	grep -E "^  \[" suite_out/suite.log | head -40   # t.check failure messages
done
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
echo "=== map-command shots"
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/map_command_shots.gd -- --no-title --seed=${SEED:-11} --out=mcshots > mc_godot.log 2>&1
echo "exit $?"
grep -E "^MC |SCRIPT ERROR|ERROR|at: " mc_godot.log | grep -v "^MC CMD" | head -120
echo "MC CMD lines: $(grep -c '^MC CMD' mc_godot.log)"
grep "^MC CMD" mc_godot.log | cut -c1-260 | head -16
echo "MC SHOT lines: $(grep -c '^MC SHOT ' mc_godot.log)"
echo "MC OVERLAP lines: $(grep -c '^MC OVERLAP' mc_godot.log)"
echo "MC SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' mc_godot.log)"
ls mcshots | wc -l
