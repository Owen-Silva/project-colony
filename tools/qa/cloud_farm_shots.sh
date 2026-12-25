#!/usr/bin/env bash
# Lane farm-levels: tools/qa/farm_shots.gd at desktop sizes (2560x1440 = the biggest text: the HUD grows with the window) and phone sizes.
# cloudtest --committed --display --timeout 80 --setup "$SGL" --artifacts "shots/**" -- "bash tools/qa/cloud_farm_shots.sh"
# Judge by one "FS DONE" line per size (SIZES="1280x720" for some only) and no SCRIPT ERROR, then look at the pictures.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
mkdir -p "$S"
bash tools/godot_import.sh "$G" . "$S/import.log" || exit 1
for s in ${SIZES:-1280x720 1920x1080 2560x1440 393x852 320x568 568x320}; do
	timeout 700 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution $s \
		-s tools/qa/farm_shots.gd --no-title -- --size=$s --out="$S" >"$S/$s.log" 2>&1
	echo "== $s exit $?"
	grep -E -A3 "^FS|SCRIPT ERROR|Parse Error|Error calling method" "$S/$s.log" | cut -c1-400 | head -80
done
