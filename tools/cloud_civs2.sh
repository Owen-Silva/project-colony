#!/usr/bin/env bash
# Lane civs2 cloud run (cloudtest, Linux + xvfb): import; the civ life soak (5 game years on seeds 77, 4242,
# 9001 with a stub families object, then seed 77 without one); the full suite (tools/cloud_suite.sh:
# "summary:" + "script errors:"); then, if _ab_base/ holds a copy of the base tree (untracked, made with
# `git archive <base> | tar -x -C _ab_base`), 3 interleaved rounds of the seed-77 bench, base vs this tree
# (same runner: compare avg/worst sim tick relative, never absolute).
# cloudtest --display --timeout 45 --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_civs2.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
AB=""
if [ -d _ab_base ]; then AB=/tmp/ab_base; rm -rf "$AB"; mv _ab_base "$AB"; fi   # out of res:// before importing
echo "nproc=$(nproc)"
$G --headless --path . --import >/dev/null 2>&1
echo "===== soak"
$G --headless --path . -s tools/civ_soak.gd -- --years=5 --seeds=77,4242,9001 2>&1 | grep -E "^(SOAK|  )" | cut -c1-400
$G --headless --path . -s tools/civ_soak.gd -- --years=5 --seeds=77 --families=0 2>&1 | grep -E "^SOAK|  trades"
echo "===== suite"
bash tools/cloud_suite.sh
if [ -n "$AB" ]; then
	echo "===== bench A/B (base = $AB)"
	(cd "$AB" && cp "$G" . 2>/dev/null; $G --headless --path . --import >/dev/null 2>&1)
	for i in 1 2 3; do
		echo "=== round $i base"
		(cd "$AB" && $G --path . --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH result|SCRIPT ERROR" | head -3)
		echo "=== round $i head"
		$G --path . --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH result|SCRIPT ERROR" | head -3
	done
fi
