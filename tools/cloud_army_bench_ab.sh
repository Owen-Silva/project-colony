#!/usr/bin/env bash
# Empty-army cost on the real game bench, same runner (cloudtest, Linux + xvfb): runs main's scripted bench
# (--seed=77 --bench=40; no army exists before stage 5) at BASE_SHA (default origin/main; needs --fetch-depth 0)
# and at the current tree, BENCH_REPS times each, interleaved, and prints the "BENCH result" lines (avg / worst sim
# tick ms are CPU numbers; FPS is software GL, ignore it). Also prints tools/army_cal.gd's CAL for the runner.
# cloudtest --display --timeout 30 --fetch-depth 0 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_army_bench_ab.sh"
set -u
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE_SHA:-origin/main}
mkdir -p bench_out
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE" 2>bench_out/wt.err || { echo "BENCHAB base checkout failed: $(head -2 bench_out/wt.err)"; exit 1; }
echo "BENCHAB base $(git -C ../base_tree log --oneline -1) head $(git log --oneline -1)"
bash tools/godot_import.sh "$G" ../base_tree bench_out/import_base.log || exit 1
bash tools/godot_import.sh "$G" . bench_out/import_head.log || exit 1
echo "BENCHAB $(timeout 300 $G --headless --path . -s tools/army_cal.gd 2>&1 | grep -E '^CAL' || echo 'CAL <missing>')"
for rep in $(seq 1 ${BENCH_REPS:-2}); do
	for side in base head; do
		dir=.
		[ "$side" = "base" ] && dir=../base_tree
		timeout 300 $G --path "$dir" --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 >bench_out/bench_${side}_$rep.log 2>&1
		echo "BENCHAB $side r$rep $(grep -m1 'BENCH result' bench_out/bench_${side}_$rep.log || echo 'BENCH result <missing>')"
	done
done
echo "script errors: $(cat bench_out/bench_*.log | grep -c 'SCRIPT ERROR')"
grep -h -m 5 "SCRIPT ERROR" bench_out/bench_*.log
ERRS=$(cat bench_out/bench_*.log | grep -c "SCRIPT ERROR")
MISS=$(grep -L "BENCH result" bench_out/bench_*.log | wc -l)
[ "$ERRS" = "0" ] && [ "$MISS" = "0" ]
