#!/usr/bin/env bash
# Lane births C: tools/qa/births_shots.gd at each window size. Judge by one "N3 DONE ... faults=0" a size and errors: 0.
# cloudtest --committed --display --timeout 60 --setup "<SGL>" --artifacts "shots/after/**" -- "bash tools/qa/cloud_births_shots.sh"
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots/after
mkdir -p "$S"
capped "$S/import.log" 400 "$G" --headless --path "$PWD" --import
for s in ${SIZES:-1280x720 1024x768 393x852 320x693}; do
	capped "$S/$s.log" 900 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path "$PWD" --rendering-driver opengl3 --resolution $s \
		-s tools/qa/births_shots.gd --no-title --seed=424242 -- --size=$s --out="$S/$s"
	echo "== $s"
	echo "errors: $(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' "$S/$s.log")"
	grep -A2 "SCRIPT ERROR\|Parse Error\|Error calling method" "$S/$s.log" | cut -c1-300 | head -12
	grep "^N3" "$S/$s.log" | cut -c1-260 | head -40
done
