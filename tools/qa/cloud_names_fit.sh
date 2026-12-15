#!/usr/bin/env bash
# Lane v023-smallfix: the names page at 1280 / 393 / 320 / 1920 while a join is landing (tools/qa/names_fit_qa.gd).
# Judge by "NAMESFIT GATE OK" and the "NAMESFIT summary:" line. Shots: shots/names_fit_*.png.
# cloudtest --committed --display --timeout 30 --artifacts "shots/*.png" --setup "$SGL" -- "bash tools/qa/cloud_names_fit.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
timeout 600 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 \
	-s tools/qa/names_fit_qa.gd -- --out=shots > shots_names_fit.log 2>&1
echo "exit $?"
grep -aE "NAMESFIT|SCRIPT ERROR|Parse Error|at: " shots_names_fit.log | head -80
ls shots
