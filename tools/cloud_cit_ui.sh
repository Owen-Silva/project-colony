#!/usr/bin/env bash
# Lane cit-ui, one cloud run (cloudtest, Linux + xvfb + llvmpipe): full suite (tools/cloud_suite.sh), then Government, People +
# picker screenshots (tools/cit_ui_shots.gd) at 1280x720 and 1920x1080 into shots/.
# cloudtest --committed --display --timeout 30 --artifacts "shots/*.png" --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_ui.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/cloud_suite.sh | tail -40
mkdir -p shots
if [ -n "${CITUI_PP:-}" ]; then
	# lane pub-priv-menus: only the public / private marks shots (citizens on at both sizes, off at 720p)
	for run in "1280x720 on" "1920x1080 on" "1280x720 off"; do
		set -- $run
		$G --path . --resolution $1 --rendering-driver opengl3 -s tools/cit_ui_shots.gd --no-title --seed=424242 -- --out=shots --tag=$1 --pp=$2 2>&1 | grep -E "CITUI|SCRIPT ERROR"
	done
	exit 0
fi
for r in 1280x720 1920x1080; do
	$G --path . --resolution $r --rendering-driver opengl3 -s tools/cit_ui_shots.gd --no-title --seed=424242 -- --out=shots --tag=$r 2>&1 | grep -E "CITUI|SCRIPT ERROR"
done
