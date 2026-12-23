#!/usr/bin/env bash
# draw-night: is the night picture the same as with an older grade.gdshader? One frozen frame through both shaders, every
# pixel compared (tools/night_same.gd). REF=<commit of the old shader>, FUZZ=<made up light sets per zoom>, RES, ONLY="test files".
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --artifacts "same_out/**" --setup "<SGL>" -- "bash tools/cloud_night_same.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p same_out
git show "${REF:-d3b79128e}:game/art/grade.gdshader" > same_out/ref.gdshader || { echo "NIGHTSAME no old shader"; exit 1; }
"$G" --headless --path . --import >/dev/null 2>&1
for t in ${ONLY:-}; do
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY="$t" timeout --signal=KILL 12m "$G" --headless --path . -s tests/run_tests.gd 2>&1 \
		| grep -aE -A3 "[0-9]+ passed, [0-9]+ failed|script errors|^NIGHTTILES |FAIL|SCRIPT ERROR|Parse Error" | head -60 | sed "s/^/[$t] /"
done
for r in ${RES:-1280x720}; do
	timeout 2400 "$G" --path . --rendering-driver opengl3 --resolution "$r" --fixed-fps 30 -s tools/night_same.gd -- \
		--ref="$PWD/same_out/ref.gdshader" --out="$PWD/same_out/$r" --sizes="$r" --town=young --fuzz="${FUZZ:-40}" --no-title --seed=77 2>&1 \
		| grep -aE "NIGHTSAME|SCRIPT ERROR|SHADER ERROR|ERROR:|Parse Error|at: " | cut -c1-300 | head -300 | sed "s/^/[$r] /"
done
echo "NIGHTSAME job done"
