#!/usr/bin/env bash
# Lane v021-govborrow, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/govborrow_qa.gd drives the
# Borrowing box (Taxes & levers) through its real controls at 1280x720 and 1024x600, shots into shots/. Prints the
# GOVBQ ROW / SIM / Q1 / SUMMARY lines; "GOVBQ GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or no summary).
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_govborrow.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${GOVBQ_RES:-1280x720 1024x600}; do
	echo "== $R govborrow"
	timeout ${GOVBQ_TIMEOUT_S:-1200} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/govborrow_qa.gd --no-title \
		-- --out=shots --tag=$R > govborrow_$R.log 2>&1
	echo "exit $?"
	grep -E "GOVBQ|SCRIPT ERROR|Parse Error|ERROR:" govborrow_$R.log | grep -v "^GOVBQ SHOT" | head -300
	grep -A3 -E "SCRIPT ERROR|Parse Error" govborrow_$R.log | head -40
	if ! grep -q "GOVBQ SUMMARY res=$R .*fail=0 .*errors=0" govborrow_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "GOVBQ GATE OK" || echo "GOVBQ GATE BAD"
