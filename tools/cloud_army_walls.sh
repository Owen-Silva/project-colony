#!/usr/bin/env bash
# Lane army-walls, one cloud run (cloudtest, Linux + xvfb): proof shots of game/art/recipes/army_walls.gd into shots/walls/.
# cloudtest --display --timeout 30 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_army_walls.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/walls
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_walls_shots.gd -- --out=shots/walls > shots/walls_log.txt 2>&1
grep -E "ARMY WALLS|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " shots/walls_log.txt | head -80
