#!/usr/bin/env bash
# Lane orbit-5: the screens for ships and fights in orbit, with real clicks, from a big window down to a small phone.
# Run through cloudtest with a screen, Godot unpacked next to the project:
#   cloudtest --committed --detach --name orbit-view --display --timeout 40 --artifacts "shots/**" --setup "$SGL" -- "bash tools/qa/cloud_orbit_view.sh"
# ORB_RES="1280x720" for one size. Pictures and logs: shots/<size>/. Last line: "ORBIT GATE OK|BAD".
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
grep -q "PARSE GATE OK" parse.log || { echo "ORBIT GATE BAD (a script does not load)"; exit 1; }
for R in ${ORB_RES:-1280x720 1920x1080 1024x768 393x852 320x568}; do
	mkdir -p shots/$R
	echo "== $R"
	timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/orbit_view_qa.gd --no-title -- --out=shots/$R > orb_$R.log 2>&1
	echo "exit $?"
	cp orb_$R.log shots/$R/
	grep -aE "ORBQA (FAIL|note|summary|GATE)|SCRIPT ERROR|Parse Error|Error calling" orb_$R.log | head -80
	grep -a "ERROR:" orb_$R.log | sort | uniq -c | sort -rn | head -12
	grep -q "ORBQA GATE OK" orb_$R.log || bad=1
	grep -qE "SCRIPT ERROR|Parse Error|Error calling" orb_$R.log && bad=1
done
echo "ORBIT GATE $([ $bad = 0 ] && echo OK || echo BAD)"
exit $bad
