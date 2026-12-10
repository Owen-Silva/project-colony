#!/usr/bin/env bash
# BIO-INT-BAKE in one cloud job (Linux + xvfb + llvmpipe): the full headless suite (tools/cloud_suite.sh), gen 1
# pixels vs MAIN_REF (tools/cloud_biomes_view_gen1.sh) and the gen 2 shots (tools/cloud_biomes_view.sh, SEEDS
# optional) one after the other, then the three judge lines again at the end:
#   "summary: N passed, 0 failed" + "script errors: 0", "GEN1 PIXELS: IDENTICAL (n lines)",
#   "BIOSHOTS shots: N, errors: 0, weather_missing: 0, wrong_biome: 0".
# cloudtest --committed --display --timeout 75 --artifacts "suite_out/**" --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "MAIN_REF=lane/v020-int bash tools/cloud_bioint_bake.sh"
# PARTS=suite,gen1,shots (default all) picks the parts; PARTS=review runs tools/bioint_bake_shots.gd (water + cliff spots).
set -u
PARTS=${PARTS:-suite,gen1,shots}
mkdir -p suite_out shots
: > ../bioint_judge.txt
if [[ ",$PARTS," == *",suite,"* ]]; then
	echo "===== SUITE"
	bash tools/cloud_suite.sh 2>&1 | tee suite_out/cloud_suite.out | tail -60
	grep -E "summary:|script errors:|passed, .* failed" suite_out/cloud_suite.out | tail -3 >> ../bioint_judge.txt
fi
if [[ ",$PARTS," == *",gen1,"* ]]; then
	echo "===== GEN1"
	bash tools/cloud_biomes_view_gen1.sh 2>&1 | tee suite_out/gen1.out | grep -v "^[<>] PIX" | tail -60
	grep -E "^GEN1 PIXELS" suite_out/gen1.out >> ../bioint_judge.txt
	if grep -q "^GEN1 PIXELS: DIFFERENT (.*, 0 main lines)" suite_out/gen1.out && [ -d ../mainsrc_pix ]; then
		echo "----- gen1 main tree printed no PIX lines: its import and run again, unfiltered"
		G=$(cd ../godot_dl && pwd)/Godot_v4.7.2-stable_linux.x86_64
		(cd ../mainsrc_pix && "$G" --headless --path . --import > ../main_import.txt 2>&1; echo "main import exit $?"; \
			grep -E "ERROR|Error" ../main_import.txt | head -20; tail -5 ../main_import.txt; \
			timeout 300 "$G" --path . --resolution 960x540 --rendering-driver opengl3 -s tools/biomes_view_gen1_pixels.gd --no-title 2>&1 | tail -30; \
			echo "main run exit ${PIPESTATUS[0]}") 2>&1 | tee suite_out/gen1_main_diag.out
	fi
fi
if [[ ",$PARTS," == *",shots,"* ]]; then
	echo "===== SHOTS"
	bash tools/cloud_biomes_view.sh 2>&1 | tee shots/shots.out
	grep -E "^BIOSHOTS" shots/shots.out >> ../bioint_judge.txt
fi
if [[ ",$PARTS," == *",review,"* ]]; then
	# tools/bioint_bake_shots.gd: the default shots plus each biome's water edge and mountain face (SEEDS optional)
	echo "===== REVIEW SHOTS"
	G=$PWD/Godot_v4.7.2-stable_linux.x86_64
	$G --headless --path . --import >/dev/null 2>&1
	ARGS=(--no-title --out=shots)
	[ -n "${SEEDS:-}" ] && ARGS+=(--seeds="$SEEDS")
	timeout 2400 $G --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/bioint_bake_shots.gd -- "${ARGS[@]}" 2>&1 \
		| grep -E "BIOSHOT|SCRIPT ERROR|Parse Error" | tee shots/review.out | head -250
	grep -E "^BIOSHOTS" shots/review.out >> ../bioint_judge.txt
fi
echo "===== JUDGE"
cat ../bioint_judge.txt
