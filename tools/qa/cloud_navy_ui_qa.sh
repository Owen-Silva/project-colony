#!/usr/bin/env bash
# Lane navy-n8, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/navy_ui_qa.gd drives the navy UI
# (Recruit tab Ships section + port picker, ship chip, Navy panel, Sail / refused route / Unload / Return) through the
# real controls at 1280x720 and 1920x1080; shots into shots/. Prints the NAVYUI ROW / SUMMARY lines and
# "NAVYUI GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or a run that never summarised).
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_navy_ui_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${NAVYUI_RES:-1280x720 1920x1080}; do
	echo "== $R navy ui"
	timeout ${NAVYUI_TIMEOUT_S:-600} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/navy_ui_qa.gd --no-title \
		-- --out=shots --tag=$R > navyui_$R.log 2>&1
	echo "exit $?"
	grep -E "NAVYUI|SCRIPT ERROR|Parse Error|ERROR:" navyui_$R.log | head -200
	grep -A3 -E "SCRIPT ERROR|Parse Error" navyui_$R.log | head -40
	if ! grep -q "NAVYUI SUMMARY res=$R .*fail=0 .*errors=0" navyui_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "NAVYUI GATE OK" || echo "NAVYUI GATE BAD"
