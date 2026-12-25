#!/usr/bin/env bash
# Lane small-5: every script parsed first, then tools/qa/small5_shots.gd at three sizes, then the zone tool's pictures
# (left_ui_shots.gd steps a18_*). Judge by "S5 GATE OK|BAD" and look at the sheets in shots/sheets.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
bad=0
mkdir -p "$S/s5" "$S/sheets"
bash tools/qa/cloud_left_parse.sh all 2>&1 | tail -15 | tee "$S/parse_tail.txt"
grep -qE "PARSE CHECK files=[0-9]+ ok=[0-9]+ bad=0" "$S/parse_tail.txt" || { echo "S5 GATE BAD parse"; exit 1; }
for R in 1280x720 393x852 320x568; do
	L=$S/s5-$R.log
	timeout 420 xvfb-run -a -s "-screen 0 1920x1080x24" "$G" --path . --resolution $R --rendering-driver opengl3 \
		-s tools/qa/small5_shots.gd --no-title -- --out="$S/s5" --tag=$R 2>&1 | head -c 20000000 >"$L"
	grep -E -A2 "^S5|SCRIPT ERROR|Parse Error" "$L" | cut -c1-420 | head -40
	grep -q "^S5 DONE $R" "$L" || { echo "S5 BAD $R: not finished"; bad=1; }
	grep -qE "SCRIPT ERROR|Parse Error|Error calling" "$L" && bad=1
	grep -q "auto shown true in the window true" "$L" || { echo "S5 BAD $R: no Auto button in the window"; bad=1; }
	grep -q "after Auto: own \[\] auto shown false" "$L" || { echo "S5 BAD $R: Auto did not give it back"; bad=1; }
	H=720; [ $R = 1280x720 ] && H=460
	montage "$S"/s5/${R}_[135]_*.png -geometry "x$H+6+6" -tile 4x -background '#444' "$S/sheets/cards_$R.png"
	montage "$S"/s5/${R}_2_*.png -geometry "x$H+6+6" -tile 5x -background '#444' "$S/sheets/news_$R.png"
done
ONLY=a18_home,a18_goals,a18_shore,a18_shore_after SIZES="1280x720 393x852 320x568" bash tools/qa/cloud_left_ui.sh 2>&1 | tail -40 | cut -c1-300 | tee "$S/zone_tail.txt"
grep -q "LEFT GATE OK" "$S/zone_tail.txt" || bad=1
for R in 1280x720 393x852 320x568; do
	montage $(find "$S/after" -path "*$R*" -name "*a18*.png" | sort) -geometry "x460+6+6" -tile 4x -background '#444' "$S/sheets/zone_$R.png"
done
ls "$S/sheets"
[ $bad = 0 ] && echo "S5 GATE OK" || echo "S5 GATE BAD"
