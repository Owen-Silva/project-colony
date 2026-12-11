#!/usr/bin/env bash
# v0.2.1 lane arms2 on cloud, one run: the lane's test files headless (tests/test_arms_public_quote.gd,
# tests/test_arms2_ownership.gd, tests/test_arms_market_ui.gd, tests/test_citizen_view.gd through tools/cloud_suite.sh
# with COLONY_TEST_ONLY), then tools/qa/pennant_shots.gd under xvfb at 1920x1080 (family pennants, citizens off),
# then tools/qa/pennant_cit_shots.gd (citizens on, the Developed city, 2x).
# Judge by each "summary:" line, the PEN SHOT count, "PEN DONE", no SCRIPT ERROR.
# cloudtest --committed --display --timeout 40 --setup "<SGL>" --artifacts "shots/**" -- "bash tools/qa/cloud_pennant_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
for f in ${PEN_TESTS:-test_arms_public_quote test_arms2_ownership test_arms2_pennant test_arms_market_ui test_citizen_view}; do
	echo "=== suite $f"
	COLONY_TEST_ONLY=$f COLONY_SUITE_WATCHDOG_MIN=8 bash tools/cloud_suite.sh 2>&1 | tail -6
	grep -aE "\[[a-z0-9_]+\.gd:(scene_)?test_[a-z0-9_]+\]" suite_out/suite.log | head -40   # t.check failure messages
	grep -aE "SCRIPT ERROR|Parse Error|at: " suite_out/suite.log | head -20
done
[ "${PEN_SHOTS:-1}" = "1" ] || exit 0
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
echo "=== pennant shots"
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/qa/pennant_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > shots_godot.log 2>&1
echo "exit $?"
grep -E "PEN|SCRIPT ERROR|ERROR|at: " shots_godot.log | head -60
echo "PEN SHOT lines: $(grep -c 'PEN SHOT ' shots_godot.log)"
echo "PEN SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' shots_godot.log)"
echo "=== pennant shots, citizens on (Developed city)"
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/qa/pennant_cit_shots.gd -- --no-title --out=shots > shots_cit_godot.log 2>&1
echo "exit $?"
grep -E "PENCIT|SCRIPT ERROR|ERROR|at: " shots_cit_godot.log | head -40
echo "PENCIT SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' shots_cit_godot.log)"
ls shots
