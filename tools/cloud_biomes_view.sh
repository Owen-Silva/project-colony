#!/usr/bin/env bash
# BIO-VIEW shots (cloudtest, Linux + xvfb + llvmpipe): tools/biomes_shots.gd in the real game, gen 2 worlds (6 seeds:
# landing, every biome of the set, borders at 2x and 0.5x) plus each seed's gen 1 landing, into shots/.
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_biomes_view.sh"
# Env SEEDS=1,77 limits the seeds. Env RES=1280x720,1920x1080 renders each size into shots/<size>/ (default one
# 1920x1080 pass into shots/). Judge by "BIOSHOTS shots: N, errors: 0, weather_missing: 0, wrong_biome: 0" (one per size).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
IFS=, read -ra SIZES <<< "${RES:-1920x1080}"
for res in "${SIZES[@]}"; do
	out=shots
	[ ${#SIZES[@]} -gt 1 ] && out=shots/$res
	mkdir -p "$out"
	echo "BIOSHOTS size $res -> $out"
	ARGS=(--no-title --out="$out")
	[ -n "${SEEDS:-}" ] && ARGS+=(--seeds="$SEEDS")
	timeout 1500 $G --path . --resolution "$res" --rendering-driver opengl3 -s tools/biomes_shots.gd -- "${ARGS[@]}" 2>&1 \
		| grep -E "BIOSHOT|SCRIPT ERROR|Parse Error" | head -150
	ls "$out" | wc -l
done
