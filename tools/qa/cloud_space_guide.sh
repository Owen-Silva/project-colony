#!/usr/bin/env bash
# SPACE screens: write the helper's guide from the game's data and leave the two files in shots/guide/ for the artifacts.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
$G --headless --path . -s tools/gen_helper_guide.gd > guide.log 2>&1
grep -E "^GUIDE|SCRIPT ERROR|Parse Error" guide.log
mkdir -p shots/guide && cp server/helper/guide/GUIDE.md server/helper/src/guide.js shots/guide/
echo "GUIDE GATE $(grep -q '^GUIDE written' guide.log && ! grep -q 'SCRIPT ERROR' guide.log && echo OK || echo BAD)"
