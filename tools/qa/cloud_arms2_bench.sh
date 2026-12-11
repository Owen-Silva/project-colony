#!/usr/bin/env bash
# v0.2.1 lane arms2 perf, before/after on the same runner type (Linux, software GL under xvfb; compare runs, not
# absolute numbers): game/bench.gd on a citizens-off world (the one colony_view flies family pennants in) twice, then
# tools/dev_city_bench.gd windowed "city" (citizens on: citizen_view's marks, colony_view's pennant check only).
# cloudtest --committed --display --timeout 40 --setup "<SGL>" -- "bash tools/qa/cloud_arms2_bench.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
for i in 1 2; do
	timeout 600 $G --path . --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH result|SCRIPT ERROR" | head -5
done
DCB_HEADLESS=" " DCB_WINDOWED="city" bash tools/cloud_dev_city_bench.sh 2>&1 | grep -E "^DCB FPS|script errors"
