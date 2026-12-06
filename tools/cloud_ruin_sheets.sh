#!/usr/bin/env bash
# Derelict art sheets on cloud (cloudtest, Linux, headless), lane ruins: tools/civ_sheet.gd --ruins, one
# ruins_<id>.png per style (intact | a | r* | rb* per role and tech, broken walls, debris + weeds, ground
# wear) plus the DERELICT build lines (ms, atlas size, MB) and the summary.
#   $1 = styles (e.g. 0,4; default all); the rest = extra sheet args (--roles=.. --techs=.. --scale=..).
# cloudtest --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/cloud_ruin_sheets.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
echo "== ruin sheets (headless)"
$G --headless --path . -s tools/civ_sheet.gd -- --out=shots --ruins${1:+=$1} "${@:2}" 2>&1 \
	| grep -E -A2 "DERELICT|AREA|wrote|missing|SCRIPT ERROR|^ERROR|Parse Error" | grep -v "^--$" | head -120
echo "== tests/test_ruin_art.gd (headless, alone)"
COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_ruin_art $G --headless --path . -s tests/run_tests.gd 2>&1 	| grep -E -A3 "^(PASS|FAIL|SKIP)|SCRIPT ERROR|passed," | grep -v "^--$" | head -80
ls -la shots
