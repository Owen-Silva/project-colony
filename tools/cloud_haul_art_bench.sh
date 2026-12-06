#!/usr/bin/env bash
# Lane perf5-art: tools/haul_art_bench.gd on cloud (Linux, headless): haul_art build ms per part, base vs lane
# interleaved in one job (base = uncommitted tools/_perf5_base/haul_art_base.gd copy of main's recipe), + sprite hashes.
# cloudtest --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_haul_art_bench.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
for i in ${RUNS:-1 2}; do
	timeout 300 $G --headless --path . -s tools/haul_art_bench.gd -- --rounds=${ROUNDS:-7} 2>&1 | grep -E "^HAUL|SCRIPT ERROR|ERROR" | head -30
done
