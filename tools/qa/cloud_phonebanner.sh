#!/usr/bin/env bash
# Lane v023-phonebanner: STORAGE FULL banner + Build dock at phone sizes (tools/qa/phonebanner_qa.gd).
# Judge by "PHONEBANNER GATE OK" and the "PHONEBANNER summary:" line. Shots: shots/phonebanner-*.png.
# cloudtest --committed --display --timeout 30 --artifacts "shots/*.png" --setup "$SGL" -- "bash tools/qa/cloud_phonebanner.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
timeout 900 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 \
	-s tools/qa/phonebanner_qa.gd --no-title -- --out=shots > shots_phonebanner.log 2>&1
echo "exit $?"
grep -aE "PHONEBANNER|SCRIPT ERROR|Parse Error|at: " shots_phonebanner.log | head -120
ls shots
