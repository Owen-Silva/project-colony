#!/usr/bin/env bash
# Lane rel-033: tools/qa/rel033_shots.gd at three sizes. Judge by "R33 GATE OK", then look at the pictures.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
bad=0
mkdir -p "$S"
timeout 600 "$G" --headless --path . --import >/dev/null 2>&1
for R in 1920x1080 1280x720 320x568; do
	L=$S/r33-$R.log
	timeout 900 xvfb-run -a -s "-screen 0 1920x1080x24" "$G" --path . --resolution $R --rendering-driver opengl3 \
		-s tools/qa/rel033_shots.gd -- --out="$S" --tag=$R 2>&1 | head -c 20000000 >"$L"
	grep -E -A2 "^R33|SCRIPT ERROR|Parse Error" "$L" | cut -c1-330 | head -80
	grep -q "^R33 DONE $R fail=0 errors=0" "$L" || bad=1
	grep -qE "SCRIPT ERROR|Parse Error|Error calling" "$L" && bad=1
done
[ $bad = 0 ] && echo "R33 GATE OK" || echo "R33 GATE BAD"
