#!/usr/bin/env bash
# Lane map-click on cloud, one run: the test files round a map click (each through tools/cloud_suite.sh), then
# tools/qa/map_click_shots.gd under xvfb at 1280x720 and 1920x1080.
# Judge by each "summary:" line, the MAPCLICK counts, "CLICK SHOT" (4), no CLICK BAD, "CLICK DONE", no SCRIPT ERROR.
# cloudtest --committed --display --timeout 30 --setup "<SGL>" --artifacts "clickshots/**" -- "bash tools/qa/cloud_map_click.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p clickshots
for f in test_map_click test_map_overlays test_map_command_ui test_army_ui_v021; do
	echo "=== suite $f"
	COLONY_TEST_ONLY=$f COLONY_SUITE_WATCHDOG_MIN=8 bash tools/cloud_suite.sh 2>&1 | tail -25
	grep -E "^  \[|^MAPCLICK" suite_out/suite.log | head -40
done
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
echo "=== map click shots"
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/map_click_shots.gd -- --no-title --seed=11 --out=clickshots > clickshots/godot.log 2>&1
echo "exit $?"
grep -E "^CLICK |SCRIPT ERROR|Parse Error|at: " clickshots/godot.log | head -40
