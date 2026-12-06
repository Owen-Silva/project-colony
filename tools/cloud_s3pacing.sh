#!/usr/bin/env bash
# Stage 3 pacing on cloud (cloudtest, Linux, headless): tests/test_stage3_pacing.gd with COLONY_S3PACE=1 runs the
# scripted human-paced player on seeds 1-3, Chill, from landing through stages 1-2 to the cloth chain, then stage 3
# (research hut, mines, smelter, coal generator + pole + machine shop) to the first powered part, then 10 game min
# hands-off. One "S3PACE ..." line per seed; judge by the PASS/FAIL lines and the "N passed, M failed" summary.
# Runs only that file (tools/s3pace_run.gd), not the whole suite. Optional args: seeds (e.g. 1,3), and a trace interval
# in game minutes (timeline rows + stage 3 events), and a cap in game minutes, e.g. "bash tools/cloud_s3pacing.sh 1 3 60".
# cloudtest --timeout 30 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_s3pacing.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
export COLONY_S3PACE=1
export COLONY_S3PACE_SEED="${1:-}"
export COLONY_S3PACE_TRACE="${2:-0}"
export COLONY_S3PACE_CAP="${3:-0}"
$G --headless --path . -s tools/s3pace_run.gd 2>&1 \
	| grep -E "^(PASS|FAIL|SKIP)|passed,|  \[|S3PACE|SCRIPT ERROR|ERROR|^  t=|^      s3|^      w12|^    ev" | tail -2000
