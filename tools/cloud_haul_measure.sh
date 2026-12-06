#!/usr/bin/env bash
# Lane hauling: tools/haul_measure.gd on cloud (Linux, headless): one hour of the bench colony (seed 77, Chill),
# per-tick sim cost every 10 game min + the save size at the end. Relative numbers only (before vs after).
# cloudtest --timeout 20 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_haul_measure.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
for i in 1 2; do
	$G --headless --path . -s tools/haul_measure.gd -- --minutes=${MINUTES:-60} --seed=77 2>&1 | grep -E "^HAUL|SCRIPT ERROR" | head -20
done
