#!/usr/bin/env bash
# Lane v021-art-L15 workshops, one cloud run (cloudtest, Linux + xvfb): the workshop tests ALONE
# (COLONY_TEST_ONLY=army_workshops_art), then the proof shots of game/art/recipes/industry.gd build_workshops + flags
# into shots/workshops/, with a stage 3 identity check against BASE's copy of industry.gd (default e8e8c372, the
# commit before the workshops were appended).
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_workshops_v021.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${IND_BASE:-e8e8c372}
OLD=game/art/recipes/_industry_base.gd
mkdir -p shots/workshops
git show "$BASE:game/art/recipes/industry.gd" > $OLD 2>/dev/null \
  || { git fetch -q --depth=1 origin "$BASE" && git show "$BASE:game/art/recipes/industry.gd" > $OLD; } \
  || curl -fsSL "https://raw.githubusercontent.com/Owen-Silva/project-colony/$BASE/game/art/recipes/industry.gd" -o $OLD
echo "base industry.gd: $(wc -l < $OLD) lines from $BASE"
$G --headless --path . --import >/dev/null 2>&1
COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=army_workshops_art $G --headless --path . -s tests/run_tests.gd > shots/workshops_tests.txt 2>&1
grep -E "^(PASS|FAIL)|passed,|  \[|SCRIPT ERROR|Parse Error|^ +at: " shots/workshops_tests.txt | head -60
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/workshops_v021_shots.gd -- --out=shots/workshops --base=res://$OLD > shots/workshops_log.txt 2>&1
grep -E "WORKSHOPS|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " shots/workshops_log.txt | head -80
rm -f $OLD
