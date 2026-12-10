#!/usr/bin/env bash
# OCEANS shots (cloudtest, Linux + xvfb + llvmpipe): tools/oceans_shots.gd in the real game, gen 2 worlds (seeds 1,
# 77, 424242): a whole-world overview per seed (first size only), the coast nearest the landing at 1x and 2x, the deep
# edge at 0.5x and the in-game map, into shots/<size>/.
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "<SGL recipe>" -- "bash tools/cloud_oceans_shots.sh"
# Judge by "OCEANSHOTS shots: N, errors: 0, no_coast: 0" (one per size).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
IFS=, read -ra SIZES <<< "${RES:-1280x720,2560x1440}"
first=1
for res in "${SIZES[@]}"; do
	out=shots/$res
	mkdir -p "$out"
	echo "OCEANSHOTS size $res -> $out"
	ARGS=(--no-title --out="$out")
	[ $first -eq 1 ] && ARGS+=(--overview)
	first=0
	[ -n "${SEEDS:-}" ] && ARGS+=(--seeds="$SEEDS")
	timeout 1500 $G --path . --resolution "$res" --rendering-driver opengl3 -s tools/oceans_shots.gd -- "${ARGS[@]}" 2>&1 \
		| grep -E "OCEANSHOT|SCRIPT ERROR|Parse Error" | head -150
	ls "$out" | wc -l
done
