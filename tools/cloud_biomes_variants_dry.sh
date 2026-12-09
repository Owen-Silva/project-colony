#!/usr/bin/env bash
# Lane bio-art-dry-tools, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the dry biome review sheets of
# tools/biomes_variants_dry.gd into shots/dry_<biome>_<sheet>.png. Args: any of savanna desert badlands (none = all).
# Prints "DRYSHOTS <file> <w>x<h>" per sheet, "DRYNAMES <file> <i> <name>" per cell / row, then "DRYSHOTS errors: N".
# cloudtest --committed --display --timeout 20 --artifacts "shots/*.png" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_biomes_variants_dry.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
LIST=$(echo "$*" | tr ' ' ',')
LOG=dryshots.log
$G --headless --path . --import >/dev/null 2>&1
$G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/biomes_variants_dry.gd --no-title -- --out=shots --biomes="$LIST" >"$LOG" 2>&1
echo "godot exit: $?"
grep -E "^DRY|SCRIPT ERROR|^ERROR" "$LOG" | head -400
if ! grep -qE "^DRYSHOTS errors: 0$" "$LOG"; then
	echo "DRYSHOTS BAD (errors line missing or non-zero); last log lines:"
	tail -20 "$LOG"
	exit 1
fi
echo "DRYSHOTS OK"
