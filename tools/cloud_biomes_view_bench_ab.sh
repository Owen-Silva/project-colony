#!/usr/bin/env bash
# BIO-VIEW bench A/B on one runner (cloudtest, Linux + xvfb + llvmpipe): the real game bench (--seed=77 --bench=40)
# at BASE_SHA (default origin/main; needs --fetch-depth 0) and at this tree, BENCH_REPS times each, interleaved,
# then GEN2_REPS runs of this tree with --worldgen=2 (the bench world is gen 1 unless asked; info only, no base exists).
# Prints every "BENCH result" line and the medians per side. CPU numbers (tick, chunk gen/build ms) are the gate;
# FPS is software GL (compare A vs B on the same runner only).
# cloudtest --committed --display --timeout 40 --fetch-depth 0 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "bench_out/**" -- "bash tools/cloud_biomes_view_bench_ab.sh"
# Judge by the "BVBENCH median" lines and "BVBENCH errors: 0 missing: 0".
# GEN2_AB=1 (lane oceans): also bench the base tree with --worldgen=2, interleaved with head's gen 2 runs ("gen2base").
set -u
unset COLONY_WORLDGEN
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE_SHA:-origin/main}
mkdir -p bench_out
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE" 2>bench_out/wt.err || { echo "BVBENCH base checkout failed: $(head -2 bench_out/wt.err)"; exit 1; }
echo "BVBENCH base $(git -C ../base_tree log --oneline -1) head $(git log --oneline -1)"
bash tools/godot_import.sh "$G" ../base_tree bench_out/import_base.log || exit 1
bash tools/godot_import.sh "$G" . bench_out/import_head.log || exit 1
one() {   # side rep dir [extra game arg]
	local side=$1 rep=$2 dir=$3
	timeout 400 $G --path "$dir" --seed=77 --bench=40 ${4:-} --resolution 1280x720 --rendering-driver opengl3 >bench_out/bench_${side}_$rep.log 2>&1
	echo "BVBENCH $side r$rep $(grep -m1 'BENCH result' bench_out/bench_${side}_$rep.log || echo 'BENCH result <missing>')"
}
for rep in $(seq 1 ${BENCH_REPS:-5}); do
	one base $rep ../base_tree
	one head $rep .
done
for rep in $(seq 1 ${GEN2_REPS:-3}); do
	[ "${GEN2_AB:-0}" = "1" ] && one gen2base $rep ../base_tree --worldgen=2
	one gen2 $rep . --worldgen=2
done
med() {   # side key
	grep -h -m1 "BENCH result" bench_out/bench_$1_*.log 2>/dev/null | grep -oE "$2=[0-9.]+" | cut -d= -f2 | sort -g \
		| awk '{a[NR]=$1} END {if (NR == 0) print "n/a"; else if (NR % 2) print a[(NR+1)/2]; else printf "%.3f\n", (a[NR/2]+a[NR/2+1])/2}'
}
for side in base head gen2base gen2; do
	line="BVBENCH median $side:"
	for k in avg_fps low1_fps worst_frame_ms avg_tick_ms worst_tick_ms worst_chunk_gen_ms worst_chunk_build_ms chunks_built; do
		line="$line $k=$(med $side $k)"
	done
	echo "$line"
done
ERRS=$(cat bench_out/bench_*.log | grep -c "SCRIPT ERROR")
MISS=$(grep -L "BENCH result" bench_out/bench_*.log | wc -l)
grep -h -m 5 "SCRIPT ERROR" bench_out/bench_*.log
echo "BVBENCH errors: $ERRS missing: $MISS"
[ "$ERRS" = "0" ] && [ "$MISS" = "0" ]
