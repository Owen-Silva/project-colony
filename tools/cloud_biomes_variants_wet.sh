#!/usr/bin/env bash
# Lane bio-art-wet, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the wet start biomes' proof sheets
# (tools/biomes_variants_wet.gd: regions at 2x/1x beside temperate, every curated variant in the real shader,
# grounds tiled at 1x and 2x, every sprite and animation frame, variant sprite rows) into shots/wet/.
# Optional: WET_ONLY=jungle (or swamp, bamboo; comma list) renders just those biomes.
# cloudtest --committed --display --timeout 20 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_biomes_variants_wet.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/wet
$G --headless --path . --import >/dev/null 2>&1
ONLY=""
if [ -n "${WET_ONLY:-}" ]; then ONLY="--only=$WET_ONLY"; fi
$G --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_variants_wet.gd --no-title -- --out=shots/wet $ONLY 2>&1 | grep -E "WET|SCRIPT ERROR" | head -120
