#!/usr/bin/env bash
# Balance matrix on cloud (cloudtest, Linux, headless): tests/test_balance.gd with COLONY_BALANCE=1 runs the
# scripted human-paced player on seeds 1-3 x Peaceful/Chill/Hard for 50 game min each, the Hard first night with
# nobody sheltered, and the full-time hunter's food yield. One "BALANCE ..." line per run; judge by the
# test_balance PASS/FAIL lines and the runner's "N passed, M failed" summary.
# cloudtest --timeout 20 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_balance.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
COLONY_BALANCE=1 $G --headless --path . -s tests/run_tests.gd 2>&1 \
	| grep -E "^(PASS|FAIL|SKIP)|passed,|  \[|BALANCE|SCRIPT ERROR|test lock" | tail -80
