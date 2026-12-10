#!/usr/bin/env bash
# Courier screenshots on cloud (cloudtest, Linux + xvfb + llvmpipe): tools/courier_shots.gd in the real game, three
# players (--mp-players=3), I am player 0. Frame times on llvmpipe are relative only (COURIER PERF compares 0, 1 and
# 3 couriers on the same machine; COURIER FIRST compares a courier's first appearance with a later one).
# cloudtest --committed --timeout 25 --setup "<SGL: libgl1 libgl1-mesa-dri unzip xvfb + Godot 4.7.2>" --artifacts "shots/*.png" -- "bash tools/cloud_courier_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")   # big enough for the 2560x1440 shot
fi
timeout 300 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/courier_shots.gd -- \
	--no-title --mp-players=3 --seed=${SEED:-11} --out=shots 2>&1 \
	| grep -E "COURIER (SHOT|HOVER|FAIL|PERF|FIRST|LABEL)|SCRIPT ERROR|ERROR|at: " | head -160
ls -la shots
