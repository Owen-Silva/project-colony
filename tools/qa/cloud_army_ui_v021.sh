#!/usr/bin/env bash
# v0.2.1 lane L16 (modern military UI) on cloud, one run: the lane's test files headless (tests/test_army_ui_v021.gd,
# tests/test_army_screen.gd, tests/test_map_overlays.gd, each through tools/cloud_suite.sh with COLONY_TEST_ONLY),
# then both shot tools under xvfb at 1280x720 and 1920x1080 (army_screen_shots.gd: every tab incl. Arms + the modern
# recruit cards + the Squads loadout/retrain row; army_map_shots.gd: + the wall inspector, its pending state, the mine tool).
# Judge by each "summary:" line, the SHOT counts, "ARMY DONE" / "AMAP DONE", no OFFSCREEN/OVERLAP, no SCRIPT ERROR.
# cloudtest --committed --timeout 60 --setup "<SGL>" --artifacts "shots/*.png" -- "bash tools/qa/cloud_army_ui_v021.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
for f in test_army_ui_v021 test_army_screen test_map_overlays; do
	echo "=== suite $f"
	COLONY_TEST_ONLY=$f COLONY_SUITE_WATCHDOG_MIN=8 bash tools/cloud_suite.sh 2>&1 | tail -25
	grep -aE "\[[a-z0-9_]+\.gd:(scene_)?test_[a-z0-9_]+\]" suite_out/suite.log | head -30   # t.check failure messages
done
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
echo "=== army screen shots"
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/army_screen_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > shots_godot.log 2>&1
echo "exit $?"
grep -E "ARMY|SCRIPT ERROR|ERROR|at: " shots_godot.log | grep -v "ARMY CMD" | head -120
echo "ARMY SHOT lines: $(grep -c 'ARMY SHOT ' shots_godot.log)"
echo "ARMY OFFSCREEN lines: $(grep -c 'OFFSCREEN' shots_godot.log)"
echo "ARMY SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' shots_godot.log)"
echo "=== army map shots"
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/army_map_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > amap_godot.log 2>&1
echo "exit $?"
grep -E "AMAP|SCRIPT ERROR|ERROR|at: " amap_godot.log | grep -v "AMAP CMD" | head -120
echo "AMAP CMD lines: $(grep -c 'AMAP CMD' amap_godot.log)"
grep "AMAP CMD" amap_godot.log | grep -E "landmine|wall_upgrade" | head -6 | cut -c1-240
echo "AMAP SHOT lines: $(grep -c 'AMAP SHOT ' amap_godot.log)"
echo "AMAP OFFSCREEN lines: $(grep 'AMAP SHOT ' amap_godot.log | grep -c 'OFFSCREEN')"
echo "AMAP OVERLAP lines: $(grep -c 'AMAP OVERLAP' amap_godot.log)"
echo "AMAP SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' amap_godot.log)"
ls shots | wc -l
