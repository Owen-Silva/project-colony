#!/usr/bin/env bash
# Lane v021-art-jobs, one cloud run (cloudtest, Linux + xvfb): the art jobs tests ALONE (COLONY_TEST_ONLY=art_jobs),
# then the proof shots of game/art/recipes/civic_jobs.gd (school, university, clinic) and housing_marks.gd (sale /
# rent signs, door crest) into artjobs/.
# cloudtest --committed --display --timeout 30 --artifacts "artjobs/**" --setup "$SGL" -- "bash tools/cloud_art_jobs.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p artjobs
$G --headless --path . --import >/dev/null 2>&1
COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=art_jobs $G --headless --path . -s tests/run_tests.gd > artjobs/tests.txt 2>&1
grep -E "^(PASS|FAIL)|passed,|  \[|SCRIPT ERROR|Parse Error|^ +at: |art jobs:|silhouettes" artjobs/tests.txt | head -60
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/art_jobs_shots.gd -- --out=artjobs > artjobs/shots_log.txt 2>&1
grep -E "ART JOBS|summary:|SCRIPT ERROR|^ERROR|Parse Error|^ +at: " artjobs/shots_log.txt | head -80
