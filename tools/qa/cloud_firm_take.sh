#!/usr/bin/env bash
# Lane small-7 point 6, cloud only: the firms' search for workers, OLD commit against this one on the same runner.
# cloudtest --committed --fetch-depth 0 --timeout 40 --setup "$SH" -- "OLD=32abe82de bash tools/qa/cloud_firm_take.sh"
# TOOL=firm_shed_cost WANT=12: the letting go of people instead (lane site-order-3).
# "FIRM TAKE GATE bad=0" = every run printed its WANT lines without a script error.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git worktree add -q /tmp/takeold "${OLD:-32abe82de}" || { echo "FIRM TAKE BAD no old tree"; exit 1; }
TOOL=${TOOL:-firm_take_cost} WANT=${WANT:-3}
cp tools/firm_take_cost.gd tools/$TOOL.gd /tmp/takeold/tools/
bash tools/godot_import.sh "$G" . /tmp/imp1.log || exit 1
bash tools/godot_import.sh "$G" /tmp/takeold /tmp/imp2.log || exit 1
bad=0
for i in 1 2 3; do for side in old new; do
	d=.; [ $side = old ] && d=/tmp/takeold
	SIDE=$side timeout 600 "$G" --headless --path $d -s tools/$TOOL.gd >/tmp/take.log 2>&1
	e=$(grep -cE "SCRIPT ERROR|Parse Error|Error calling" /tmp/take.log); n=$(grep -c "^FIRM.*us=" /tmp/take.log)
	[ "$e" = 0 ] && [ "$n" = "$WANT" ] && ! grep -q "^FIRM.* BAD" /tmp/take.log || bad=$((bad + 1))
	grep -m3 -A2 -E "SCRIPT ERROR|Parse Error|Error calling" /tmp/take.log
	grep "^FIRM" /tmp/take.log | sed "s/^/run=$i /"
done; done
echo "FIRM TAKE GATE bad=$bad"
[ $bad = 0 ]
