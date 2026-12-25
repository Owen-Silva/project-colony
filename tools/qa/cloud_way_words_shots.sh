#!/usr/bin/env bash
# Lane way-words: tools/qa/way_words_shots.gd at each window size (needs --display and the SGL setup). "WW SHOTS OK|BAD".
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . /tmp/imp.log || { echo "WW SHOTS BAD import"; exit 1; }
bad=0
for s in ${SIZES:-1280x720 393x852}; do
	mkdir -p "shots/$s"
	capped "shots/$s/run.log" 900 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution "$s" \
		-s tools/qa/way_words_shots.gd --no-title --seed=1 -- "--size=$s" "--out=shots/$s"
	grep -aE "^WW " "shots/$s/run.log" | cut -c1-700
	grep -am 5 -A3 -E "SCRIPT ERROR|Parse Error|Error calling method" "shots/$s/run.log" && bad=1
	grep -aqE "^WW DONE .*shots=5" "shots/$s/run.log" || bad=1
	[ "$(grep -ac "^WW SEEN true" "shots/$s/run.log")" = 5 ] || bad=1      # each sentence is there, whole and in sight
done
echo "WW SHOTS $([ $bad = 0 ] && echo OK || echo BAD)"
