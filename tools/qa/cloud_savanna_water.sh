#!/usr/bin/env bash
# The savanna's water before and after, in the real game (cloudtest, Linux + xvfb + llvmpipe): tools/savanna_water_shots.gd
# with this tree (shots/new_*) and again with BASE_SHA's biomes_dry.gd (shots/old_*).
#   cloudtest --committed --display --fetch-depth 0 --timeout 40 --artifacts "shots/**" --setup "<SGL>" -- "BASE_SHA=<sha> bash tools/qa/cloud_savanna_water.sh"
# Judge by two "WATERSHOT DONE <tag> pictures=N" lines and 0 script errors.
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
F=game/art/recipes/biomes_dry.gd
bash tools/godot_import.sh "$G" . || exit 1
mkdir -p shots
shoot() {  # <tag> <planets>
	timeout 900 "$G" --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/savanna_water_shots.gd -- \
		--no-title --out="$PWD/shots" --tag="$1" --only="$2" > "shots/$1.log" 2>&1
	grep -E "WATERSHOT|SCRIPT ERROR|Parse Error|at: " "shots/$1.log" | head -40
}
shoot new "${ONLY:-savanna:11,temperate:1}"
git show "$BASE_SHA:$F" > "$F" && echo "OLD $F is $BASE_SHA" && shoot old "${OLD_ONLY:-savanna:11}"
git checkout -q -- "$F"
