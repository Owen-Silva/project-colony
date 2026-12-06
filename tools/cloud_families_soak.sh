#!/usr/bin/env bash
# Lane families: multi-year life-cycle soak on cloud (cloudtest, Linux, headless): tools/families_soak.gd.
# SEEDS (env, default 1,2,3), DAYS (default 36 = 3 game years), EVERY (row interval in game days, default 2).
# One "SOAK row" per interval and one "SOAK end" per seed. Split seeds over parallel jobs: SEEDS=1 / SEEDS=2 / SEEDS=3.
# cloudtest --timeout 45 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "SEEDS=1 bash tools/cloud_families_soak.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
COLONY_SOAK_SEEDS=${SEEDS:-1,2,3} COLONY_SOAK_DAYS=${DAYS:-36} COLONY_SOAK_EVERY=${EVERY:-2} $G --headless --path . -s tools/families_soak.gd 2>&1 \
	| grep --line-buffered -E "SOAK|SCRIPT ERROR|ERROR" | head -300
