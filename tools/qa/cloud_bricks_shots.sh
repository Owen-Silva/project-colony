#!/usr/bin/env bash
# Lane bricks-031: tools/qa/bricks_shots.gd at a desktop and a phone size, and the looks of the works kinds by level.
# cloudtest --committed --display --timeout 60 --setup "$SGL" --artifacts "shots/**" -- "bash tools/qa/cloud_bricks_shots.sh"
# Judge by two "BR DONE" lines, "SHOTS wrote" and no SCRIPT ERROR, then look at the pictures.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
mkdir -p "$S/works"
bash tools/godot_import.sh "$G" . "$S/import.log" || exit 1
for s in 1280x720 393x851; do
	timeout 700 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution $s \
		-s tools/qa/bricks_shots.gd --no-title -- --size=$s --out="$S" >"$S/$s.log" 2>&1
	echo "== $s exit $?"
	grep -E -A3 "^BR|SCRIPT ERROR|Parse Error|Error calling method" "$S/$s.log" | cut -c1-330 | head -120
done
timeout 700 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 \
	-s tools/levels_shots.gd -- --out="$S/works" --fam=works 2>&1 | grep -E "SHOTS|SCRIPT ERROR|Parse Error" | head -20
