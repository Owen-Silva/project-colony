#!/usr/bin/env bash
# v0.2.1 lane crewwage on cloud (Linux, xvfb + opengl3): tools/qa/crewwage_shots.gd at 1280x720, a sandbox citizens
# town with wage jobs: the Works crew tab before / after the charter, Running public buildings, the Economy budget,
# Fire all + sunrise, Fire all building staff + sunrise. Shots in shots/. Judge by "CW SHOT" lines, "CW DONE" and no
# SCRIPT ERROR.
# cloudtest --committed --display --timeout 40 --setup "<SGL>" --artifacts "shots/**" -- "bash tools/qa/cloud_crewwage_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots suite_out
timeout 300 $G --headless --path . --import >suite_out/import.log 2>&1
timeout 900 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 \
	-s tools/qa/crewwage_shots.gd -- --out=shots >shots/cw.log 2>&1
echo "exit $?"
grep -E "^CW|SCRIPT ERROR|Parse Error|   at: " shots/cw.log | head -120
ls shots
