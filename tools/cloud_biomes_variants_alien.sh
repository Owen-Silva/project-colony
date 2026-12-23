#!/usr/bin/env bash
# Lane alien-art-a: the strange biomes' pictures in one cloud run (Linux + xvfb + llvmpipe).
# PARTS=sheets (tools/biomes_variants_alien.gd -> shots/sheets), PARTS=world (tools/alien_world_shots.gd, the real
# game -> shots/world); default both. ONLY=salt,rust limits the sheets, WORLD="--biomes=18 --panel" the game shots.
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_biomes_variants_alien.sh"
# Ends with "ALIENSHOTS OK" or "ALIENSHOTS FAIL <why>" and exit 1: a script that does not load, an error while it ran,
# or no pictures. Several calls in one cloudtest: keep the exit code of each (|| F=1; ...; exit $F).
set -uo pipefail
LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT
fail() { echo "ALIENSHOTS FAIL $1"; exit 1; }
check() {   # <part> <folder>: the log just written holds no script error and the folder holds pictures
	grep -aqE "SCRIPT ERROR|Parse Error" "$LOG" && fail "$1: $(grep -aE 'SCRIPT ERROR|Parse Error' "$LOG" | head -1)"
	ls "$2"/*.png >/dev/null 2>&1 || fail "$1: no pictures in $2"
}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
PARTS=${PARTS:-sheets,world}
RES=${RES:-1920x1080}
mkdir -p shots/sheets shots/world
bash tools/godot_import.sh "$G" . || fail "import"
if [[ ",$PARTS," == *",sheets,"* ]]; then
	$G --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_variants_alien.gd --no-title -- --out=shots/sheets ${ONLY:+--only=$ONLY} >"$LOG" 2>&1
	grep -aE "ALIEN|SCRIPT ERROR|Parse Error|at: " "$LOG" | head -120
	check sheets shots/sheets
fi
if [[ ",$PARTS," == *",world,"* ]]; then
	timeout 1500 $G --path . --resolution "$RES" --rendering-driver opengl3 -s tools/alien_world_shots.gd -- --no-title --out=shots/world ${WORLD:-} >"$LOG" 2>&1
	grep -aE "ALIENWORLD|BIOSHOT|SCRIPT ERROR|Parse Error|at: " "$LOG" | head -150
	check world shots/world
	grep -aqE "ALIENWORLD shots: [1-9][0-9]*, errors: 0" "$LOG" || fail "world: $(grep -a "ALIENWORLD shots:" "$LOG" | tail -1 | grep . || echo "never finished")"
fi
echo "ALIENSHOTS OK"
