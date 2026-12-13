#!/usr/bin/env bash
# Lane v021-fixup, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/fixup_shots.gd drives the real game
# through the v0.2.1 layout fixes (join row, "You are" card under the pause menu, the session line under the strip,
# the ticker fade, the close hints, the chart axis labels) at 1280x720 and 1920x1080, shots into shots/.
# Prints the FIXUP PASS/FAIL / SUMMARY lines; "FIXUP GATE OK|BAD" at the end (BAD = a FAIL, a script error, or a run
# that never summarised).
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_fixup.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${FIXUP_RES:-1280x720 1920x1080}; do
	echo "== $R fixup"
	timeout ${FIXUP_TIMEOUT_S:-600} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/fixup_shots.gd \
		-- --out=shots --tag=$R > fixup_$R.log 2>&1
	echo "exit $?"
	grep -E "FIXUP|SCRIPT ERROR|Parse Error|ERROR:" fixup_$R.log | head -200
	grep -A3 -E "SCRIPT ERROR|Parse Error" fixup_$R.log | head -40
	if ! grep -q "FIXUP SUMMARY res=$R .*fail=0 errors=0" fixup_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "FIXUP GATE OK" || echo "FIXUP GATE BAD"
