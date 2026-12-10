#!/usr/bin/env bash
# Letters UI screenshots on cloud (cloudtest, Linux + xvfb + llvmpipe): tools/letters_shots.gd, game phase (--no-title),
# every shot at 1280x720, 1366x768 and 2560x1440: write dialog with a gift, mailbox Inbox / Sent, arrival toast + badge,
# bottom-left system lines, Players panel with "Write letter". Screenshots only: frame times there mean nothing.
# cloudtest --committed --display --timeout 25 --setup "$SGL" --artifacts "shots_letters/*.png" -- "bash tools/cloud_letters_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots_letters
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/letters_shots.gd -- --phase=game --no-title --seed=${SEED:-11} --out=shots_letters 2>&1 \
	| grep -E "LETTERS|SCRIPT ERROR|ERROR|at: " | head -80
ls -la shots_letters
