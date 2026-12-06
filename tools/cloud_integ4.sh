#!/usr/bin/env bash
# Lane integ4 cloud run (cloudtest, Linux + xvfb + llvmpipe). Modes (any of them, in order):
#   shots        tools/integ4_shots.gd (bar, Build picker, tech, People, map at 720p + 1080p) + bench_s3.png
#   bench=<sha>  headless tick bench --seed=77 --bench=40, 3 runs each of <sha> (a git worktree) and this tree,
#                interleaved; prints each "BENCH result" line tagged base / this. Needs --fetch-depth 0.
#   s3           one headless --bench-s3 run (BENCH s3 lines).
# FPS here is software GL: compare the sim tick numbers only, relative to the base.
# cloudtest --display --fetch-depth 0 --timeout 40 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_integ4.sh shots bench=43c92fd s3"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
UD="$HOME/.local/share/godot/app_userdata/Project Colony"
mkdir -p shots/integ4
$G --headless --path . --import >/dev/null 2>&1
for mode in "$@"; do
	case "$mode" in
	shots)
		$G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/integ4_shots.gd -- --no-title --seed=11 --out="$PWD/shots/integ4" 2>&1 | grep -E "INTEG4|SCRIPT ERROR|ERROR" | head -40
		$G --path . --seed=77 --bench=40 --bench-s3 --shot --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH s3|SCRIPT ERROR" | head -10
		cp "$UD"/bench_s3.png shots/integ4/ 2>/dev/null; cp "$UD"/bench_map.png shots/integ4/ 2>/dev/null
		ls shots/integ4
		;;
	bench=*)
		SHA=${mode#bench=}
		git worktree add -q /tmp/basewt "$SHA" && (cd /tmp/basewt && $G --headless --path . --import >/dev/null 2>&1)
		for i in 1 2 3; do
			(cd /tmp/basewt && $G --headless --path . --seed=77 --bench=40 2>&1 | grep -E "^BENCH result" | sed "s/^/base $i: /")
			$G --headless --path . --seed=77 --bench=40 2>&1 | grep -E "^BENCH result" | sed "s/^/this $i: /"
		done
		;;
	s3)
		$G --headless --path . --seed=77 --bench=40 --bench-s3 2>&1 | grep -E "^BENCH (result|s3)" | head -6
		;;
	esac
done
echo "INTEG4 CLOUD done"
