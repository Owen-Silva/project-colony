#!/usr/bin/env bash
# Lane planet-rules, one cloud run (Linux, xvfb, llvmpipe): its pictures and the space map's own check, 720 and 1080.
#   cloudtest --committed --display --artifacts "shots/**" --setup "<SGL>" -- "bash tools/cloud_planet_rules.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
mkdir -p shots
for r in 1280x720 1920x1080; do
	timeout 900 "$G" --path . --resolution "$r" --rendering-driver opengl3 -s tools/planet_rules_shots.gd -- \
		--no-title --out="$PWD/shots" --tag="${r#*x}" 2>&1 | grep -E "PLANETRULESSHOT|SCRIPT ERROR|Parse Error|at: " | head -60
	timeout 900 "$G" --path . --resolution "$r" --rendering-driver opengl3 -s tools/qa/space_map_qa.gd -- \
		--out="$PWD/shots/map$r" 2>&1 | grep -E "SPACEMAP (FAIL|GATE|error|INFO)|SCRIPT ERROR|Parse Error" | head -40
done
