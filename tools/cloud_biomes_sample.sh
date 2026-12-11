#!/usr/bin/env bash
# Lane biomes-art, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the biome style sample sheet
# (tools/biomes_sample_shots.gd: 1920x1080 at 2x and 0.5x + per-biome sprite sheets) and, for a side-by-side,
# the existing art sample (tools/art_sample.tscn --shots) into shots/.
# cloudtest --committed --display --timeout 20 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_biomes_sample.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/art_sample
$G --headless --path . --import >/dev/null 2>&1
$G --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_sample_shots.gd --no-title -- --out=shots 2>&1 | grep -E "BIOMES|SCRIPT ERROR" | head -80
if [ "${ART_SAMPLE:-1}" = "1" ]; then
	$G --path . --resolution 1920x1080 --rendering-driver opengl3 res://tools/art_sample.tscn --no-title -- --shots=shots/art_sample --size=1920x1080 2>&1 | grep -E "^shot|SCRIPT ERROR" | head -20
fi
