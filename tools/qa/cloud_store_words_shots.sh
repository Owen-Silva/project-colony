#!/usr/bin/env bash
# Lane rel-032, cloud: the pictures of tools/qa/store_words_shots.gd (3 subjects at 1280x720, 568x320 and 320x568). Judge by
# "STORE WORDS SHOTS OK", then LOOK at shots/. Set up and run as tools/qa/cloud_credit_shots.sh.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
bash tools/godot_import.sh "$G" . || exit 1
timeout 600 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/store_words_shots.gd -- --no-title --out=shots 2>&1 | head -c 20000000 > shots.log
grep -E "^SW|SCRIPT ERROR|Parse Error|Error calling|^ +at: " shots.log | head -80
echo "script errors: $(grep -cE 'SCRIPT ERROR|Parse Error|Error calling' shots.log)"
grep -qE "^SW SUMMARY pass=[1-9][0-9]* fail=0" shots.log && ! grep -qE "SCRIPT ERROR|Parse Error|Error calling" shots.log && echo "STORE WORDS SHOTS OK" || { echo "STORE WORDS SHOTS BAD"; exit 1; }
