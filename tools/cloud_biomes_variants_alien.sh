#!/usr/bin/env bash
# Lane alien-art-a: the strange biomes' pictures in one cloud run (Linux + xvfb + llvmpipe).
# PARTS=sheets (tools/biomes_variants_alien.gd -> shots/sheets), PARTS=world (tools/alien_world_shots.gd, the real
# game -> shots/world); default both. ONLY=salt,rust limits the sheets, WORLD="--biomes=18 --panel" the game shots.
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_biomes_variants_alien.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
PARTS=${PARTS:-sheets,world}
RES=${RES:-1920x1080}
mkdir -p shots/sheets shots/world
bash tools/godot_import.sh "$G" . || exit 1
if [[ ",$PARTS," == *",sheets,"* ]]; then
	$G --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_variants_alien.gd --no-title -- --out=shots/sheets ${ONLY:+--only=$ONLY} 2>&1 \
		| grep -E "ALIEN|SCRIPT ERROR|Parse Error|at: " | head -120
fi
if [[ ",$PARTS," == *",world,"* ]]; then
	timeout 1500 $G --path . --resolution "$RES" --rendering-driver opengl3 -s tools/alien_world_shots.gd -- --no-title --out=shots/world ${WORLD:-} 2>&1 \
		| grep -E "ALIENWORLD|BIOSHOT|SCRIPT ERROR|Parse Error|at: " | head -150
fi
