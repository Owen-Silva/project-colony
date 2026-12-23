#!/usr/bin/env bash
# Lane tower2, cloud (cloudtest --display, xvfb + llvmpipe): tools/qa/districtqa.gd at both sizes, shots into shots/.
# "DISTRICTQA GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or a run that never summarised).
# cloudtest --committed --display --timeout 60 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_districtqa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${DISTRICTQA_RES:-1280x720 1920x1080}; do
	echo "== $R districtqa"
	timeout ${DISTRICTQA_TIMEOUT_S:-1200} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/districtqa.gd --no-title \
		-- --out=shots --tag=$R > districtqa_$R.log 2>&1
	echo "exit $?"
	grep -E "DISTRICTQA|SCRIPT ERROR|Parse Error|ERROR:" districtqa_$R.log | grep -v "^DISTRICTQA SHOT" | cut -c1-900 | head -120
	grep -A3 -E "SCRIPT ERROR|Parse Error" districtqa_$R.log | head -40
	if ! grep -q "DISTRICTQA SUMMARY res=$R .*fail=0 .*errors=0" districtqa_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "DISTRICTQA GATE OK" || echo "DISTRICTQA GATE BAD"
