#!/usr/bin/env bash
# Lane v021-treefall: a chopped biome tree keeps its look standing, mid-fall and on the ground (tools/qa/treefall_shots.gd).
# Screenshots only. Judge by the "TREEFALL SHOT" lines (5 per look), "TREEFALL DONE", no FAIL and no SCRIPT ERROR.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL: apt libgl1 libgl1-mesa-dri unzip xvfb + Godot 4.7.2 zip>" -- "bash tools/qa/cloud_treefall_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 1280x720x24")
fi
for S in ${SEEDS:-7}; do
	timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/treefall_shots.gd -- --no-title --worldgen=2 --seed=$S --out=shots/s$S > shots_godot_$S.log 2>&1
	echo "seed $S exit $?"
	grep -E "TREEFALL|SCRIPT ERROR|ERROR|at: " shots_godot_$S.log | head -80
	for f in shots/s$S/*.png; do mv "$f" "shots/s${S}_$(basename "$f")"; done
done
ls shots | head -60
