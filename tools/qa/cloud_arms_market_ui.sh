#!/usr/bin/env bash
# v0.2.1 lane L20 (arms market UI) on cloud, one run: the lane's test files headless (tests/test_arms_market_ui.gd,
# tests/test_army_ui_v021.gd, tests/test_army_screen.gd, each through tools/cloud_suite.sh with COLONY_TEST_ONLY),
# then tools/qa/arms_market_shots.gd under xvfb at 1280x720 and 1920x1080 (the Arms tab market: offers, a request
# with 3 bids + the public row, deals; then a private arms shop's building panel).
# Judge by each "summary:" line, the ARMS SHOT count, "ARMS DONE", no OFFSCREEN, no SCRIPT ERROR.
# cloudtest --committed --display --timeout 40 --setup "<SGL>" --artifacts "shots/**" -- "bash tools/qa/cloud_arms_market_ui.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
for f in test_arms_market_ui test_army_ui_v021 test_army_screen; do
	echo "=== suite $f"
	COLONY_TEST_ONLY=$f COLONY_SUITE_WATCHDOG_MIN=8 bash tools/cloud_suite.sh 2>&1 | tail -25
	grep -aE "\[[a-z0-9_]+\.gd:(scene_)?test_[a-z0-9_]+\]" suite_out/suite.log | head -30   # t.check failure messages
	grep -aE "SCRIPT ERROR|Parse Error|at: " suite_out/suite.log | head -20
done
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
echo "=== arms market shots"
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/arms_market_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > shots_godot.log 2>&1
echo "exit $?"
grep -E "ARMS|SCRIPT ERROR|ERROR|at: " shots_godot.log | grep -v "ARMS CMD" | head -120
echo "ARMS SHOT lines: $(grep -c 'ARMS SHOT ' shots_godot.log)"
echo "ARMS OFFSCREEN lines: $(grep -c 'OFFSCREEN' shots_godot.log)"
echo "ARMS SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' shots_godot.log)"
