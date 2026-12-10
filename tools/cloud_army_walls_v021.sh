#!/usr/bin/env bash
# Lane v021-art-L15, one cloud run (cloudtest, Linux + xvfb): proof shots of the v0.2.1 additions to
# game/art/recipes/army_walls.gd into shots/walls_v021/, plus a pixel-identity check of the old wall sprites
# against the base file (army_walls.gd at BASE, frozen in tools/_walls_base.gd.txt).
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_army_walls_v021.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=99c28194  # last commit before the v0.2.1 art (the lane/army-view merge)
mkdir -p shots/walls_v021
# Frozen copy of army_walls.gd at BASE (git show BASE:game/art/recipes/army_walls.gd), committed as .txt so
# Godot never parses it in the main project; copied to a .gd here only for this run.
cp tools/_walls_base.gd.txt tools/_walls_base.gd
[ -s tools/_walls_base.gd ] && echo "WALLS V021 base file: $(wc -l < tools/_walls_base.gd) lines" || echo "WALLS V021 base file: MISSING"
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_walls_v021_shots.gd -- --out=shots/walls_v021 > shots/walls_v021_log.txt 2>&1
grep -E "WALLS V021|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " shots/walls_v021_log.txt | head -80
