#!/usr/bin/env bash
# v0.2.4 LV-D, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/levelsqa.gd drives the building levels UI
# (building panel Upgrade / Cancel, the build dock's Level chips, the tech screen's Stage tabs) through the real controls
# at 1280x720, shots into shots/. Prints the LEVELSQA ROW / SUMMARY lines; "LEVELSQA GATE OK|BAD" at the end (BAD = a
# FAIL row, a script error, or a run that never summarised).
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_levelsqa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${LEVELSQA_RES:-1280x720}; do
	echo "== $R levelsqa"
	timeout ${LEVELSQA_TIMEOUT_S:-900} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/levelsqa.gd --no-title \
		-- --out=shots --tag=$R > levelsqa_$R.log 2>&1
	echo "exit $?"
	grep -E "LEVELSQA|SCRIPT ERROR|Parse Error|ERROR:" levelsqa_$R.log | grep -v "^LEVELSQA SHOT" | head -300
	grep -A3 -E "SCRIPT ERROR|Parse Error" levelsqa_$R.log | head -40
	if ! grep -q "LEVELSQA SUMMARY res=$R .*fail=0 .*errors=0" levelsqa_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "LEVELSQA GATE OK" || echo "LEVELSQA GATE BAD"
