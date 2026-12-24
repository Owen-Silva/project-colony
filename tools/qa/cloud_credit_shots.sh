#!/usr/bin/env bash
# Lane store-sells, cloud: the pictures of tools/qa/credit_shots.gd (5 subjects at 1280x720 and 393x852). Judge by
# "CS SUMMARY ... fail=0" and 0 script errors, then LOOK at shots/.
# cloudtest --committed --display --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/**" -- "bash tools/qa/cloud_credit_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
bash tools/godot_import.sh "$G" . || exit 1
timeout 1200 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/credit_shots.gd -- --no-title --seed=${SEED:-56} --out=shots 2>&1 | head -c 20000000 > shots.log
grep -E "^CS|SCRIPT ERROR|Parse Error|Error calling|^ +at: " shots.log | head -150
echo "script errors: $(grep -cE 'SCRIPT ERROR|Parse Error|Error calling' shots.log)"
grep -qE "^CS SUMMARY pass=[1-9][0-9]* fail=0" shots.log && ! grep -qE "SCRIPT ERROR|Parse Error|Error calling" shots.log && echo "CREDIT SHOTS OK" || { echo "CREDIT SHOTS BAD"; exit 1; }
