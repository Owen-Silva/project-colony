#!/usr/bin/env bash
# Lane navy-n14, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/navy_n14_qa.gd drives the N14 chain
# (console /sandbox on, Arms tab orders crafted by a vehicle factory + arms factory, Recruit tab ships at a dock and a
# fighter at an airport, Load troops, Unload at a beach) through the real controls at 1280x720 and 1920x1080; shots
# into shots/. Prints the N14QA ROW / SUMMARY lines and "N14QA GATE OK|BAD" (BAD = a FAIL row, a script error, or a
# run that never summarised; BLOCKED rows are reported, not failed).
# cloudtest --committed --display --timeout 50 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_navy_n14_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${N14QA_RES:-1280x720 1920x1080}; do
	echo "== $R navy n14"
	timeout ${N14QA_TIMEOUT_S:-900} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/navy_n14_qa.gd --no-title \
		-- --out=shots --tag=$R > n14qa_$R.log 2>&1
	echo "exit $?"
	grep -E "N14QA|SCRIPT ERROR|Parse Error|ERROR:" n14qa_$R.log | head -200
	grep -A3 -E "SCRIPT ERROR|Parse Error" n14qa_$R.log | head -40
	if ! grep -q "N14QA SUMMARY res=$R .*fail=0 .*errors=0" n14qa_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "N14QA GATE OK" || echo "N14QA GATE BAD"
