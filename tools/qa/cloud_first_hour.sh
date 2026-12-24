#!/usr/bin/env bash
# Lane first-hour, cloud: the pictures of tools/qa/first_hour_shots.gd (18: six subjects at three sizes). Judge by
# "FHS SUMMARY ... fail=0" and 0 script errors, then LOOK at shots/.
# cloudtest --committed --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/qa/cloud_first_hour.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
bash tools/godot_import.sh "$G" . || exit 1
timeout 600 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/first_hour_shots.gd -- --no-title --seed=${SEED:-11} --out=shots 2>&1 | head -c 20000000 > shots.log
grep -E "^FHS|SCRIPT ERROR|Parse Error|Error calling|^ +at: " shots.log | head -150
echo "script errors: $(grep -cE 'SCRIPT ERROR|Parse Error|Error calling' shots.log)"
ls shots | wc -l
grep -qE "^FHS SUMMARY pass=[1-9][0-9]* fail=0" shots.log && ! grep -qE "SCRIPT ERROR|Parse Error|Error calling" shots.log && echo "FIRST HOUR SHOTS OK" || { echo "FIRST HOUR SHOTS BAD"; exit 1; }
