#!/usr/bin/env bash
# Lane space-small-3: the badges and the cards of the corner, a question without a tooltip, the hint card beside PAUSED, the head of Diplomacy,
# from a big window down to a small phone.
# Run through cloudtest with a screen, Godot unpacked next to the project:
#   cloudtest --committed --detach --name ss3-shots --display --timeout 40 --artifacts "shots/**" --setup "$SGL" -- "bash tools/qa/cloud_space_small3_shots.sh"
# ORB_RES="393x852" for one size. SEED: the same world each time; in a chance one a planet may have no second place for Kai (1282775931). Pictures and logs: shots/<size>/. Last line: "SCREENS GATE OK|BAD".
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
bad=0
timeout 300 $G --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head -40
grep -q "PARSE GATE OK" parse.log || { echo "SCREENS GATE BAD (a script does not load)"; exit 1; }
for R in ${ORB_RES:-1920x1080 1280x720 568x320 393x852 320x568}; do
	mkdir -p shots/$R
	echo "== $R"
	timeout 600 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/space_small3_shots.gd --no-title -- --seed=${SEED:-891094878} --out=shots/$R > screens_$R.log 2>&1
	echo "exit $?"
	cp screens_$R.log shots/$R/
	grep -aE -A 9 "ORBSCR FAIL" screens_$R.log | grep -aE "ORBSCR FAIL|^   " | head -90
	grep -aE "ORBSCR (note|summary|GATE)|SCRIPT ERROR|Parse Error|Error calling" screens_$R.log | head -60
	grep -a "ERROR:" screens_$R.log | sort | uniq -c | sort -rn | head -12
	grep -q "ORBSCR GATE OK" screens_$R.log || bad=1
	grep -qE "SCRIPT ERROR|Parse Error|Error calling" screens_$R.log && bad=1
done
echo "SCREENS GATE $([ $bad = 0 ] && echo OK || echo BAD)"
exit $bad
