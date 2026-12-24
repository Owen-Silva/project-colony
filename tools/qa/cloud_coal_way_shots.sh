#!/usr/bin/env bash
# Lane coal-way: tools/qa/coal_way_shots.gd at two window sizes (needs --display and the SGL setup). "CW SHOTS OK|BAD".
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . /tmp/imp.log || { echo "CW SHOTS BAD import"; exit 1; }
bad=0
for s in 1280x720 393x852; do
	mkdir -p "shots/$s"
	capped "shots/$s/run.log" 900 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution "$s" \
		-s tools/qa/coal_way_shots.gd --no-title --seed=1 -- "--size=$s" "--out=shots/$s"
	grep -aE "^CW " "shots/$s/run.log" | cut -c1-700
	grep -am 5 -A3 -E "SCRIPT ERROR|Parse Error|Error calling method" "shots/$s/run.log" && bad=1
	grep -aqE "^CW DONE .*shots=3" "shots/$s/run.log" || bad=1
	grep -aq "^CW TOLD true" "shots/$s/run.log" || bad=1   # the warning itself is on the picture
done
echo "CW SHOTS $([ $bad = 0 ] && echo OK || echo BAD)"
