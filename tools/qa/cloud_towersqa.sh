#!/usr/bin/env bash
# towers-t3, cloud (cloudtest --display, xvfb + llvmpipe): tools/qa/towersqa.gd at both sizes, shots into shots/.
# "TOWERSQA GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or a run that never summarised).
# cloudtest --committed --display --timeout 60 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_towersqa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${TOWERSQA_RES:-1280x720 1920x1080}; do
	echo "== $R towersqa"
	timeout ${TOWERSQA_TIMEOUT_S:-1200} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/towersqa.gd --no-title \
		-- --out=shots --tag=$R > towersqa_$R.log 2>&1
	echo "exit $?"
	grep -E "TOWERSQA|SCRIPT ERROR|Parse Error|ERROR:" towersqa_$R.log | grep -v "^TOWERSQA SHOT" | cut -c1-900 | head -120
	grep -A3 -E "SCRIPT ERROR|Parse Error" towersqa_$R.log | head -40
	if ! grep -q "TOWERSQA SUMMARY res=$R .*fail=0 .*errors=0" towersqa_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "TOWERSQA GATE OK" || echo "TOWERSQA GATE BAD"
