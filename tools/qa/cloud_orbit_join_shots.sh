#!/usr/bin/env bash
# Lane orbit-join: pictures of the pad, the launcher, the icons, the question boxes and a drop, from a big window down to a small phone.
# Run through cloudtest with a screen, Godot unpacked next to the project:
#   cloudtest --committed --detach --name orbit-join-shots --display --timeout 40 --artifacts "shots/**" --setup "$SGL" -- "bash tools/qa/cloud_orbit_join_shots.sh"
# ORB_RES="1280x720" for one size. Pictures and logs: shots/<size>/. Last line: "JOIN GATE OK|BAD".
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
grep -q "PARSE GATE OK" parse.log || { echo "JOIN GATE BAD (a script does not load)"; exit 1; }
for R in ${ORB_RES:-1280x720 1920x1080 1024x768 393x852 320x568}; do
	mkdir -p shots/$R
	echo "== $R"
	timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/orbit_join_shots.gd --no-title -- --out=shots/$R > join_$R.log 2>&1
	echo "exit $?"
	cp join_$R.log shots/$R/
	grep -aE "JOINQA (FAIL|note|summary|GATE)|SCRIPT ERROR|Parse Error|Error calling" join_$R.log | head -80
	grep -a "ERROR:" join_$R.log | sort | uniq -c | sort -rn | head -12
	grep -q "JOINQA GATE OK" join_$R.log || bad=1
	grep -qE "SCRIPT ERROR|Parse Error|Error calling" join_$R.log && bad=1
done
echo "JOIN GATE $([ $bad = 0 ] && echo OK || echo BAD)"
exit $bad
