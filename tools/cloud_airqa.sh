#!/usr/bin/env bash
# Lane navy-n9, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/airqa.gd drives the air UI
# (Recruit tab Planes section + airport picker + full-berths refusal, plane chip, AIR panel, a ground order refused,
# Go / Strike / Scout / Patrol / Home / Base) through the real controls at 1280x720 and 1920x1080; shots into shots/.
# Prints the AIRQA ROW / SUMMARY lines and "AIRQA GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or a
# run that never summarised).
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/cloud_airqa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${AIRQA_RES:-1280x720 1920x1080}; do
	echo "== $R navy ui"
	timeout ${AIRQA_TIMEOUT_S:-600} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/airqa.gd --no-title \
		-- --out=shots --tag=$R > airqa_$R.log 2>&1
	echo "exit $?"
	grep -E "AIRQA|SCRIPT ERROR|Parse Error|ERROR:" airqa_$R.log | head -200
	grep -A3 -E "SCRIPT ERROR|Parse Error" airqa_$R.log | head -40
	if ! grep -q "AIRQA SUMMARY res=$R .*fail=0 .*errors=0" airqa_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "AIRQA GATE OK" || echo "AIRQA GATE BAD"
