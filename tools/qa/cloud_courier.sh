#!/usr/bin/env bash
# Lane v021-courier, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/courier_qa.gd sends couriers
# through the REAL letters UI (Letters button -> Write -> To -> Send) at 1280x720 and 1024x600: a river they swim,
# a sea they can't (the reason, no ETA, nothing sent) and a lake they walk round. Shots into shots/.
# Prints the COURIER PASS / FAIL / INFO / SUMMARY lines per resolution, then "COURIER GATE OK|BAD"
# (OK = every resolution summarised with fail=0 and shots>0, and no script or parse error).
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_courier.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${COURIER_RES:-1280x720 1024x600}; do
	echo "== $R courier"
	timeout ${COURIER_TIMEOUT_S:-900} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/courier_qa.gd --no-title \
		-- --out=shots --tag=$R > courier_$R.log 2>&1
	echo "exit $?"
	grep -E "^COURIER|SCRIPT ERROR|Parse Error|ERROR:" courier_$R.log | head -300
	grep -A3 -E "SCRIPT ERROR|Parse Error" courier_$R.log | head -40
	if grep -qE "SCRIPT ERROR|Parse Error" courier_$R.log; then bad=1; fi
	if ! grep -qE "COURIER SUMMARY pass=[0-9]+ fail=0 shots=[1-9][0-9]* res=$R" courier_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "COURIER GATE OK" || echo "COURIER GATE BAD"
