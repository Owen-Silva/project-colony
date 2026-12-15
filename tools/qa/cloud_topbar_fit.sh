#!/usr/bin/env bash
# Lane v023-topbar: the top resource bar + speed/zoom badge at 1280x720 / 393x852 / 320x568 / 1920x1080 in a running
# colony, then every good at 10k+ at 1280 and 1920 (tools/qa/topbar_fit_qa.gd). Judge by "TOPBAR GATE OK" and the
# "TOPBAR summary:" line. Shots: shots/topbar-*.png.
# cloudtest --committed --display --timeout 30 --artifacts "shots/*.png" --setup "$SGL" -- "bash tools/qa/cloud_topbar_fit.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
timeout 900 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 \
	-s tools/qa/topbar_fit_qa.gd --no-title -- --out=shots > shots_topbar.log 2>&1
echo "exit $?"
grep -aE "TOPBAR|SCRIPT ERROR|Parse Error|at: " shots_topbar.log | head -120
ls shots
