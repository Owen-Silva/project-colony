#!/usr/bin/env bash
# Lane army-art, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the army art proof sheets of
# tools/army_art_variants.gd into shots/army/ (units x anims x 2 team colours on grass and dirt at 1x and 3x,
# close-up look sheets, every wall / gate / tower piece, a small fort, the GPU shader check).
# ARMY_ART_RAW=1 renders only the raw humanoid frames of game/art/recipes/army_units.gd (no atlas).
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_army_art_variants.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=shots/army
mkdir -p "$OUT"
$G --headless --path . --import >/dev/null 2>&1
ARGS="--out=$OUT"
if [ -n "${ARMY_ART_RAW:-}" ]; then ARGS="$ARGS --raw"; fi
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_art_variants.gd -- $ARGS > shots/army_log.txt 2>&1
echo "== errors"
grep -E "SCRIPT ERROR|^ERROR|Parse Error|^ +at: |SHADER ERROR|ARMY ART ERROR" shots/army_log.txt | head -60
echo "== lines"
grep -E "ARMY ART" shots/army_log.txt | grep -v "ARMY ART ERROR" | head -150
