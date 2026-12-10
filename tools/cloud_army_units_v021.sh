#!/usr/bin/env bash
# Lane v021-art L13, one cloud run (cloudtest, Linux + xvfb): checks + proof shots of the v0.2.1 soldiers / bandits
# (game/art/recipes/army_units.gd) and the dragoon (army_beasts.gd) into shots/v021/.
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "<godot 4.7.2 + libgl1 + xvfb>" -- "bash tools/cloud_army_units_v021.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=99c28194f045cc984f88fbf162ee49189b33ac65
mkdir -p shots/v021
# the base recipes, for the pixel-identity check of every kind that already existed
git cat-file -e $BASE^{commit} 2>/dev/null || git fetch -q --depth=1 origin $BASE 2>/dev/null || true
git show $BASE:game/art/recipes/army_units.gd > tools/_base_units.gd 2>/dev/null || rm -f tools/_base_units.gd
git show $BASE:game/art/recipes/army_beasts.gd > tools/_base_beasts.gd 2>/dev/null || rm -f tools/_base_beasts.gd
ls -la tools/_base_*.gd 2>/dev/null
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_units_v021_shots.gd -- --out=shots/v021 > shots/v021_log.txt 2>&1
rm -f tools/_base_units.gd tools/_base_beasts.gd
grep -E "^V021|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " shots/v021_log.txt | head -120
