#!/usr/bin/env bash
# lane war-l4: tools/qa/townfight_qa.gd in the real game under xvfb, 1280x720 and 1920x1080.
# Judge by "TOWNFIGHT GATE OK" (checks > 0, fail=0, no SCRIPT ERROR), then LOOK at shots/war_*.png.
# cloudtest --committed --display --timeout 40 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/**" -- "bash tools/cloud_townfight_qa.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
for seed in ${SEEDS:-77 4242 9001 5 11}; do
	timeout 1500 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/townfight_qa.gd -- --no-title --seed=$seed --out=shots > shots/townfight.log 2>&1
	echo "seed $seed exit $?"
	grep -q "WARVIEW NO CIV" shots/townfight.log || break
done
grep -aE "^WARVIEW|SCRIPT ERROR|Parse Error|^ +at: " shots/townfight.log | cut -c1-600 | head -160
E=$(grep -ac "SCRIPT ERROR" shots/townfight.log)
if grep -aqE "WARVIEW SUMMARY checks=[1-9][0-9]* fail=0" shots/townfight.log && [ "$E" = 0 ]; then
	echo "TOWNFIGHT GATE OK"
else
	echo "TOWNFIGHT GATE BAD (script errors $E)"
	exit 1
fi
