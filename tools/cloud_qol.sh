#!/usr/bin/env bash
# Lane qol, one cloud run (cloudtest, Linux + xvfb + llvmpipe): full suite (tools/cloud_suite.sh), the qol UI screenshots
# (tools/qol_shots.gd at 1280x720 and 1920x1080) into shots/, then a bench A/B against origin/main (software GL: compare
# the two sides of the same run, not absolute FPS). QOL_NO_BENCH=1 skips the bench.
# cloudtest --committed --display --timeout 45 --artifacts "shots/*.png" --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_qol.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/cloud_suite.sh | tail -12
mkdir -p shots
for r in 1280x720 1920x1080; do
	$G --path . --resolution $r --rendering-driver opengl3 -s tools/qol_shots.gd --no-title --seed=424242 -- --out=shots --tag=$r 2>&1 | grep -E "QOL SHOT|SCRIPT ERROR"
done
[ "${QOL_NO_BENCH:-0}" = "1" ] && exit 0
git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
(cd ../main_src && git log --oneline -1) && bash tools/godot_import.sh "$G" ../main_src || exit 1
for i in 1 2; do
	echo "A$i main:"
	(cd ../main_src && $G --path . --seed=77 --bench=30 --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH result" | head -3)
	echo "B$i qol:"
	$G --path . --seed=77 --bench=30 --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH result|SCRIPT ERROR" | head -3
done
