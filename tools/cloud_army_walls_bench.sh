#!/usr/bin/env bash
# Lane army-art, one cloud run (cloudtest, Linux, headless): bake time of game/art/recipes/army_walls.gd ALONE
# (tools/army_walls_bench.gd), against a BASE commit's copy of the recipe (default df313e3a, the walls as merged),
# with a per-piece digest compare. Then the walls proof shots (tools/army_walls_shots.gd) into shots/walls/.
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_army_walls_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${WALLS_BASE:-df313e3a}
OLD=game/art/recipes/_walls_base.gd
mkdir -p shots/walls
git show "$BASE:game/art/recipes/army_walls.gd" > $OLD 2>/dev/null \
  || { git fetch -q --depth=1 origin "$BASE" && git show "$BASE:game/art/recipes/army_walls.gd" > $OLD; } \
  || curl -fsSL "https://raw.githubusercontent.com/Owen-Silva/project-colony/$BASE/game/art/recipes/army_walls.gd" -o $OLD
echo "base recipe: $(wc -l < $OLD) lines from $BASE"
$G --headless --path . --import >/dev/null 2>&1
$G --headless --path . -s tools/army_walls_bench.gd -- --a=res://$OLD --b=res://game/art/recipes/army_walls.gd --reps=5 > shots/walls_bench.txt 2>&1
grep -E "ARMY WALLS|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " shots/walls_bench.txt | head -40
rm -f $OLD
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_walls_shots.gd -- --out=shots/walls > shots/walls_log.txt 2>&1
grep -E "ARMY WALLS|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " shots/walls_log.txt | head -60
