#!/usr/bin/env bash
# Lane qa-rows, cloud (cloudtest --display): pictures of the screens it changed (tools/qa/qarows_shots.gd) at 1280x720,
# 1920x1080, 393x852 and 320x568, shots into shots/. "QAROWS SHOTS OK" when each size summarised with fail=0 errors=0.
# cloudtest --committed --display --timeout 60 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_qarows_shots.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
[ -n "${QAROWS_NOIMPORT:-}" ] || $G --headless --path . --import > /dev/null 2>&1
mkdir -p shots
bad=""
for R in ${QAROWS_RES:-1280x720 1920x1080 393x852 320x568}; do
	echo "== $R qarows"
	timeout 600 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/qarows_shots.gd --no-title \
		-- --out=shots --tag=$R > qarows_$R.log 2>&1
	echo "exit $?"
	grep -E "LETTERSQA (FAIL|SUMMARY)" qarows_$R.log | cut -c1-600   # first, whole: a flood of errors hid them once
	grep -E "LETTERSQA|SCRIPT ERROR|Parse Error|Error calling method|ERROR:" qarows_$R.log | grep -vE "^LETTERSQA (SHOT|PASS)" | cut -c1-900 | head -80
	grep -A3 -E "SCRIPT ERROR|Parse Error" qarows_$R.log | head -40
	grep -q "LETTERSQA SUMMARY pass=[0-9]* fail=0 shots=[0-9]* errors=0 res=$R" qarows_$R.log || bad="$bad $R"
done
[ -z "$bad" ] && echo "QAROWS SHOTS OK" || echo "QAROWS SHOTS BAD$bad"
