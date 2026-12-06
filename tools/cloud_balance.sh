#!/usr/bin/env bash
# Balance matrix on cloud (cloudtest, Linux, headless): tests/test_balance.gd with COLONY_BALANCE=1 runs the
# scripted human-paced player on Chill seeds 1-16 + Peaceful/Hard seeds 1-3 for 50 game min each, the Hard first
# night with nobody sheltered, and the full-time hunter's food yield. One "BALANCE ..." line per run; judge by the
# test_balance PASS/FAIL lines and the runner's "N passed, M failed" summary (+ "script errors: N").
# SEEDS=a-b (env) runs only those seeds (default 1-16): split over parallel cloud jobs, e.g.
#   ... -- "SEEDS=1-8 bash tools/cloud_balance.sh" and ... -- "SEEDS=9-16 bash tools/cloud_balance.sh".
# SEEDS may also be a list (7,11,14). DIAG=1 logs failed path searches by cause; TRACE=N prints a timeline row every
# N ticks per Chill run (tuning). Only tests/test_balance.gd runs (COLONY_TEST_ONLY); the full suite is tools/cloud_suite.sh.
# cloudtest --timeout 20 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_balance.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
COLONY_BALANCE_TRACE=${TRACE:-0} COLONY_BALANCE_DIAG=${DIAG:-0} COLONY_TEST_ONLY=test_balance COLONY_BALANCE_SEEDS=${SEEDS:-1-16} COLONY_BALANCE=1 $G --headless --path . -s tests/run_tests.gd 2>&1 \
	| grep --line-buffered -E "^(PASS|FAIL|SKIP)|passed,|  \[|  t=|BALANCE|SCRIPT ERROR|script errors|test lock" | head -400
