#!/usr/bin/env bash
# Lane reach-3: tools/qa/trade_way_shots.gd at five window sizes into out/trade.
# cloudtest --committed --display --timeout 60 --setup "<SGL>" --artifacts "out/**" -- "bash tools/qa/cloud_trade_way_shots.sh"
# Judge by five "TW DONE" lines with shots=4 fail=0 and no SCRIPT ERROR, then look at the pictures.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/out/trade
mkdir -p "$S"
bash tools/godot_import.sh "$G" . import.log || exit 1
for s in ${TRADE_RES:-1920x1080 1280x720 1024x768 393x852 320x568}; do
	timeout 480 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution $s \
		-s tools/qa/trade_way_shots.gd -- --size=$s --out="$S" >"$S/$s.log" 2>&1
	echo "== trade $s exit $?"
	grep -E -A2 "^TW|SCRIPT ERROR|Parse Error" "$S/$s.log" | cut -c1-400 | head -60
done
