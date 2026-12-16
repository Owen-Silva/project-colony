#!/usr/bin/env bash
# Lane fs-final (owen-recs gate), cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/owen_recs_crew_qa.gd
# presses the building panel's real Add crew before the charter at 0 meals (an idle grown-up joins and goes) at
# 1280x720 and 1920x1080; shots into shots/. Prints the RECS ROW / SUMMARY lines and "RECS GATE OK|BAD" at the end
# (BAD = a FAIL row, a script error, or a run that never summarised).
# cloudtest --committed --display --timeout 30 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_owen_recs_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${RECS_RES:-1280x720 1920x1080}; do
	echo "== $R owen-recs crew"
	timeout ${RECS_TIMEOUT_S:-600} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/owen_recs_crew_qa.gd --no-title \
		-- --out=shots --tag=$R > recs_$R.log 2>&1
	echo "exit $?"
	grep -E "RECS|SCRIPT ERROR|Parse Error|ERROR:" recs_$R.log | grep -v "^RECS SHOT" | head -200
	grep -A3 -E "SCRIPT ERROR|Parse Error" recs_$R.log | head -40
	if ! grep -q "RECS SUMMARY res=$R .*fail=0 .*errors=0" recs_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "RECS GATE OK" || echo "RECS GATE BAD"
