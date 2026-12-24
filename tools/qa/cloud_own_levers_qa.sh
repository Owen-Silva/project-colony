#!/usr/bin/env bash
# Lane own-levers, cloud (xvfb + llvmpipe): tools/qa/own_levers_qa.gd at four sizes (320x568: the Laws page alone), then the tower card with a squad
# picked (tools/qa/clicks_shots.gd --only=tower). Shots into shots/. "OWNLEVERS GATE OK|BAD" at the end.
# cloudtest --committed --display --timeout 60 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_own_levers_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
SIZES=${OWNLEVERS_RES:-1280x720 1024x768 393x852 1920x1080}
LAWS=${OWNLEVERS_LAWS_RES-320x568}
for R in $SIZES $LAWS; do
	ONLY=""; [ "$R" = "$LAWS" ] && ONLY="--laws"
	echo "== $R own levers"
	timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/own_levers_qa.gd --no-title \
		-- --out=shots --tag=$R $ONLY 2>&1 | head -c 20000000 > own_$R.log
	grep -E "OWNLEVERS|SCRIPT ERROR|Parse Error|Error calling method|ERROR:" own_$R.log | cut -c1-600 | head -90
	grep -A3 -E "SCRIPT ERROR|Parse Error" own_$R.log | head -40
	grep -q "OWNLEVERS SUMMARY res=$R .*fail=0 .*errors=0" own_$R.log || bad=1
done
echo "== tower card"
timeout 900 $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/clicks_shots.gd --no-title \
	-- --out=shots --only=tower --sizes=$(echo $SIZES | tr ' ' ',') 2>&1 | head -c 20000000 > own_tower.log
grep -E "^CLK|SCRIPT ERROR|Parse Error|Error calling method" own_tower.log | cut -c1-400 | head -60
grep -q "CLK DONE" own_tower.log || bad=1
grep -qE "CLK BAD|SCRIPT ERROR|Parse Error" own_tower.log && bad=1
ls shots
[ $bad = 0 ] && echo "OWNLEVERS GATE OK" || echo "OWNLEVERS GATE BAD"
