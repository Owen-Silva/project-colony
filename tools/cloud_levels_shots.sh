#!/usr/bin/env bash
# v0.2.4 LV-E screenshots, windowed (cloud: xvfb + llvmpipe opengl3): tools/levels_shots.gd (every family x level day
# and night through the real grade, the tall fade demo, the upgrade scaffolds), then the bench downtown (N towers at
# L5-L7) at 0.5x by day, at dusk ("night", the bench's own start) and at midnight with every light on. Everything
# lands in shots/.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/cloud_levels_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
N=${N:-200}
RES=${RES:-1280x720}   # lv-port: RES=1920x1080 for the second look size
UD="$HOME/.local/share/godot/app_userdata/Project Colony"
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
$G --path . --rendering-driver opengl3 --resolution "$RES" -s tools/levels_shots.gd -- --out="$PWD/shots" 2>&1 \
	| grep -E "SHOTS|SCRIPT ERROR|ERROR:|at: " | head -80
for t in night midnight day; do
	day=""
	[ "$t" = "day" ] && day="--bench-downtown-day"
	[ "$t" = "midnight" ] && day="--bench-downtown-midnight"
	$G --path . --seed=77 --bench=8 --resolution "$RES" --rendering-driver opengl3 --bench-zoom=0.5 \
		--bench-downtown="$N" $day --shot 2>&1 | grep -E "BENCH (result|downtown|warning|screenshot)|SCRIPT ERROR|ERROR:" \
		| head -12 | sed "s/^/[DT 0.5 $t] /"
done
cp "$UD"/bench_downtown_*.png shots/ 2>/dev/null
ls shots | sed 's/^/[shot] /'
echo "SHOTS job done"
