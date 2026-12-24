#!/usr/bin/env bash
# SPACE screens, six small faults: tools/qa/space_left_qa.gd at three sizes (cloudtest), as the game is ("after") and with
# the six repairs cut out ("before", the cuts of cloud_space_screens_red.sh, in a copy). Shots into shots/<when>_<size>/.
# Judge by "LEFT GATE OK|BAD": every "after" size OK, and every "before" size with failed checks.
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
ROOT=$PWD
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 "$G" --headless --path . -s tools/qa/space_parse.gd > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head -40
grep -q "PARSE GATE OK" parse.log || { echo "LEFT GATE BAD (a script does not load)"; exit 1; }
bad=0
sed -n '/^cat > red_cut.py/,/^P$/p' tools/qa/cloud_space_screens_red.sh > make_cut.sh && bash make_cut.sh
rm -rf /tmp/before && cp -r . /tmp/before
for k in stay short padlost news hintwait hintgone packbar; do
	(cd /tmp/before && python3 red_cut.py cut $k) || bad=1
done
for W in after before; do
	[ $W = after ] && T=$ROOT || T=/tmp/before
	for R in ${FLY_RES:-1280x720 1024x768 393x852}; do
		O=$ROOT/shots/${W}_$R
		mkdir -p "$O"
		echo "== $W $R"
		(cd "$T" && timeout 900 "$G" --path . --resolution $R --rendering-driver opengl3 -s tools/qa/space_left_qa.gd \
			--no-title -- --out="$O" 2>&1 | head -c 20000000 > "$O/log.txt")
		grep -aE "FLYQA (FAIL|SKIP|note|summary|GATE)|SCRIPT ERROR|Parse Error|Error calling method" "$O/log.txt" | cut -c1-400 | head -40
		if [ $W = after ]; then
			grep -aq "FLYQA GATE OK" "$O/log.txt" || bad=1
			grep -aqE "SCRIPT ERROR|Error calling method" "$O/log.txt" && bad=1
		else
			grep -aq "FLYQA GATE BAD" "$O/log.txt" || bad=1
		fi
	done
done
echo "LEFT GATE $([ $bad = 0 ] && echo OK || echo BAD)"
