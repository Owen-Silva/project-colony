#!/usr/bin/env bash
# Lane playfix-1222, cloud (cloudtest --committed --display --timeout 60 --setup "<SGL>" --artifacts "shots/**"):
# the pictures of tools/qa/playfix_shots.gd, the pacts list, and the war and peace check that presses the real
# controls (tools/qa/warpeace_qa.gd). "PLAYFIX OK" at the end when all passed; then LOOK at shots/.
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
timeout 600 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/playfix_shots.gd -- --no-title --seed=${SEED:-612} --out=shots >shots/playfix.log 2>&1
grep -E "^PF|SCRIPT ERROR|Parse Error|^ +at: " shots/playfix.log | head -80
bash tools/cloud_pacts_shots.sh 2>&1 | tee shots/pacts.log | grep -E "BAD|SCRIPT ERROR" | head
CIVDESK_SCRIPT=warpeace_qa bash tools/cloud_civdesk_qa.sh >shots/warpeace.log 2>&1
grep -E "SUMMARY|FAIL|GATE|SCRIPT ERROR" shots/warpeace.log | head -30
if grep -qE "^PF SUMMARY pass=[1-9][0-9]* fail=0" shots/playfix.log && ! grep -q "SCRIPT ERROR" shots/playfix.log shots/pacts.log \
	&& ! grep -q "PACTS FIT BAD" shots/pacts.log && grep -q "CIVDESKQA GATE OK" shots/warpeace.log; then
	echo "PLAYFIX OK"
else
	echo "PLAYFIX BAD"
	exit 1
fi
