#!/usr/bin/env bash
# Letters UI screenshots on cloud (cloudtest, Linux + xvfb + llvmpipe): tools/letters_shots.gd, game phase (--no-title),
# every shot at 1280x720, 1366x768 and 2560x1440: write dialog with a gift, "Finding a road..." (Send off), mailbox
# Inbox / Sent, a gift-only letter ("A gift from Leo"), arrival toast + badge, bottom-left system lines (over the goal
# cards), Players panel with "Write letter". Screenshots only: frame times there mean nothing.
# Each written file prints one line: "LETTERS SHOT <name> <size> <path>".
# cloudtest --committed --display --timeout 25 --setup "$SGL" --artifacts "shots_letters/*.png" -- "bash tools/cloud_letters_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots_letters
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/letters_shots.gd -- --phase=game --no-title --seed=${SEED:-11} --out=shots_letters 2>&1 \
	| grep -E "LETTERS|SCRIPT ERROR|ERROR|at: " | head -120
ls -la shots_letters
