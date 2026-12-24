#!/usr/bin/env bash
# Lane farm-levels: tools/qa/farm_shots.gd at a desktop and two phone sizes.
# cloudtest --committed --display --timeout 40 --setup "$SGL" --artifacts "shots/**" -- "bash tools/qa/cloud_farm_shots.sh"
# Judge by three "FS DONE" lines and no SCRIPT ERROR, then look at the pictures.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
mkdir -p "$S"
bash tools/godot_import.sh "$G" . "$S/import.log" || exit 1
for s in 1280x720 393x852 320x568; do
	timeout 700 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution $s \
		-s tools/qa/farm_shots.gd --no-title -- --size=$s --out="$S" >"$S/$s.log" 2>&1
	echo "== $s exit $?"
	grep -E -A3 "^FS|SCRIPT ERROR|Parse Error|Error calling method" "$S/$s.log" | cut -c1-400 | head -80
done
