#!/usr/bin/env bash
# Cloud bench (cloudtest, Linux + xvfb + llvmpipe): runs the tests, the 1B bench with --shot (screenshots into shots/)
# and a short --lights=2d bench. FPS here is software GL: use it for screenshots and crash checks, not numbers.
# cloudtest --display --timeout 20 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/cloud_bench.sh"
set -e
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . -s tests/run_tests.gd 2>&1 | grep -E "^(PASS|FAIL)|passed,|  \[" | tail -50
$G --path . --seed=77 --bench=40 --shot --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH|ERROR" | head -30
mkdir -p shots && cp "$HOME/.local/share/godot/app_userdata/Project Colony/"bench_*.png shots/ && ls -la shots
$G --path . --seed=77 --bench=20 --lights=2d --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH result|BENCH 1B" | head -5
