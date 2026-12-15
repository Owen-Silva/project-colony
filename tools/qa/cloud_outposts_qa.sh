#!/usr/bin/env bash
# Lane v023-outui, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/outposts_qa.gd drives the outposts
# UI (borders, the rival's hover note, the Outpost row locked before Boatbuilding, the outpost ghost ring, placing
# inside a claim, a road and a Dock on claim land) through the real controls at
# 1280x720, 1920x1080 and 1024x600; shots into shots/. Prints the OUTPOSTS ROW / FPS / SUMMARY lines and
# "OUTPOSTS GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or a run that never summarised).
# cloudtest --committed --display --timeout 60 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_outposts_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${OUTPOSTS_RES:-1280x720 1920x1080 1024x600}; do
	echo "== $R outposts"
	timeout ${OUTPOSTS_TIMEOUT_S:-900} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/outposts_qa.gd --no-title \
		-- --out=shots --tag=$R > outposts_$R.log 2>&1
	echo "exit $?"
	grep -E "OUTPOSTS|SCRIPT ERROR|Parse Error|ERROR:" outposts_$R.log | grep -v "^OUTPOSTS SHOT" | head -200
	grep -A3 -E "SCRIPT ERROR|Parse Error" outposts_$R.log | head -40
	if ! grep -q "OUTPOSTS SUMMARY res=$R .*fail=0 .*errors=0" outposts_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "OUTPOSTS GATE OK" || echo "OUTPOSTS GATE BAD"
