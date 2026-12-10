#!/usr/bin/env bash
# Lane v021-art-L15, one cloud run (cloudtest, Linux + xvfb): proof shots of the v0.2.1 additions to
# game/art/recipes/army_walls.gd into shots/walls_v021/, plus a pixel-identity check of the old wall sprites
# against the base file (army_walls.gd at the lane's merge-base, fetched from the public repo).
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_army_walls_v021.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=3a6e250be0105fbf65370352828b2aa00ceae4b4
mkdir -p shots/walls_v021
wget -q "https://raw.githubusercontent.com/Owen-Silva/project-colony/$BASE/game/art/recipes/army_walls.gd" -O tools/_walls_base.gd \
	|| git show "$BASE:game/art/recipes/army_walls.gd" > tools/_walls_base.gd 2>/dev/null || rm -f tools/_walls_base.gd
[ -s tools/_walls_base.gd ] || rm -f tools/_walls_base.gd
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_walls_v021_shots.gd -- --out=shots/walls_v021 > shots/walls_v021_log.txt 2>&1
grep -E "WALLS V021|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " shots/walls_v021_log.txt | head -80
