#!/usr/bin/env bash
# Lane fs-int, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/fsint_ui_qa.gd drives the play-test UI
# fixes (Build mode list, Placed tip, night outpost camera, E picker note, at-target panel, Sheltered line) through
# their real controls at 1280x720 and 1920x1080, shots into shots/<res>/. Prints "FSINT GATE OK|BAD" at the end.
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "<SGL>" -- "bash tools/qa/cloud_fsint_ui.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
$G --headless --path . --import >/dev/null 2>&1
bad=0
for R in ${FSINT_RES:-1280x720 1920x1080}; do
	mkdir -p shots/$R
	echo "== $R fsint_ui_qa"
	timeout ${FSINT_TIMEOUT_S:-600} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/fsint_ui_qa.gd \
		--no-title -- --out=shots/$R > fsint_$R.log 2>&1
	echo "exit $?"
	grep -E "FSINT|SCRIPT ERROR|Parse Error|ERROR:" fsint_$R.log | grep -v "^FSINT SHOT" | head -200
	grep -A3 -E "SCRIPT ERROR|Parse Error" fsint_$R.log | head -40
	if ! grep -q "FSINT SUMMARY pass=[0-9]* fail=0 errors=0" fsint_$R.log; then bad=1; fi
done
ls -R shots | head -60
[ $bad = 0 ] && echo "FSINT GATE OK" || echo "FSINT GATE BAD"
