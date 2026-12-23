#!/usr/bin/env bash
# join-5b: tools/qa/joined_shots.gd (the screens five lanes changed together) under xvfb, 1280x720 and 1920x1080.
# Judge by "WARVIEW GATE OK" (checks > 0, fail=0, no SCRIPT ERROR), then LOOK at shots/war_*.png.
# cloudtest --committed --display --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/**" -- "bash tools/qa/cloud_joined.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
for seed in ${SEEDS:-77 4242 9001 5 11}; do
	timeout 900 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/joined_shots.gd -- --no-title --seed=$seed --out=shots > shots/warview.log 2>&1
	echo "seed $seed exit $?"
	grep -q "WARVIEW NO CIV" shots/warview.log || break
done
grep -aE "^WARVIEW|SCRIPT ERROR|Parse Error|^ +at: " shots/warview.log | cut -c1-600 | head -160
E=$(grep -ac "SCRIPT ERROR" shots/warview.log)
if grep -aqE "WARVIEW SUMMARY checks=[1-9][0-9]* fail=0" shots/warview.log && [ "$E" = 0 ]; then
	echo "WARVIEW GATE OK"
else
	echo "WARVIEW GATE BAD (script errors $E)"
	exit 1
fi
