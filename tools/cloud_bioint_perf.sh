#!/usr/bin/env bash
# BIO-INT PERF bisect on one runner (cloudtest, Linux + xvfb + llvmpipe): the real game bench (--seed=77 --bench=40)
# at each sha in SHAS (gen 1, interleaved BENCH_REPS times), then GEN2_SHAS with COLONY_WORLDGEN=2 in the same
# rotation, then AB_SHAS with --bench-ab=$AB (half-second shown/hidden toggle of a main member) AB_REPS times.
# Prints every "BENCH result" line, the medians per side and the medians of the "BENCH prof" sections per side.
# FPS is software GL: compare sides inside one run only.
# cloudtest --committed --display --timeout 50 --fetch-depth 0 --setup "$SGL" --artifacts "bench_out/**" -- "bash tools/cloud_bioint_perf.sh"
# Judge by the "BIPERF median" lines and "BIPERF errors: 0 missing: 0".
set -u
unset COLONY_WORLDGEN
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
SHAS=${SHAS:-"b19f877e cc0d9f0d e3ab8992 43569760"}
GEN2_SHAS=${GEN2_SHAS:-"43569760"}
AB=${AB:-chunks}
AB_SHAS=${AB_SHAS:-"b19f877e 43569760"}
mkdir -p bench_out
declare -A DIR
for s in $SHAS $GEN2_SHAS $AB_SHAS; do
	[ -n "${DIR[$s]:-}" ] && continue
	if [ "$s" = "HEAD" ]; then DIR[$s]=$(pwd); continue; fi
	d=$(pwd)/../t_$s
	rm -rf "$d"
	git worktree add -q "$d" "$s" 2>bench_out/wt.err || { echo "BIPERF checkout $s failed: $(head -2 bench_out/wt.err)"; exit 1; }
	echo "BIPERF tree $(git -C "$d" log --oneline -1)"
	bash tools/godot_import.sh "$G" "$d" bench_out/import_$s.log || exit 1
	DIR[$s]=$d
done
one() {   # side rep dir env extra-args
	local side=$1 rep=$2 dir=$3
	timeout 400 env ${4:-COLONY_BIPERF=1} $G --path "$dir" --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 ${5:-} >bench_out/bench_${side}_$rep.log 2>&1
	echo "BIPERF $side r$rep $(grep -m1 'BENCH result' bench_out/bench_${side}_$rep.log | cut -c1-170 || echo 'BENCH result <missing>')"
}
SIDES=""
for rep in $(seq 1 ${BENCH_REPS:-4}); do
	for s in $SHAS; do one g1_$s $rep "${DIR[$s]}"; done
	for s in $GEN2_SHAS; do one g2_$s $rep "${DIR[$s]}" COLONY_BIPERF=1 --worldgen=2; done
done
for rep in $(seq 1 ${AB_REPS:-2}); do
	for s in $AB_SHAS; do
		one ab_$s $rep "${DIR[$s]}" "" "--bench-ab=$AB"
		echo "BIPERF ab_$s r$rep $(grep -m1 'BENCH ab' bench_out/bench_ab_${s}_$rep.log || echo 'BENCH ab <missing>')"
	done
done
med() {   # side key (from BENCH result and BENCH prof lines)
	grep -h -E "BENCH result|BENCH prof" bench_out/bench_$1_*.log 2>/dev/null | grep -oE "\"?$2\"?[=:][0-9.]+" | grep -oE "[0-9.]+$" | sort -g \
		| awk '{a[NR]=$1} END {if (NR == 0) print "n/a"; else if (NR % 2) print a[(NR+1)/2]; else printf "%.3f\n", (a[NR/2]+a[NR/2+1])/2}'
}
for side in $(for s in $SHAS; do echo g1_$s; done) $(for s in $GEN2_SHAS; do echo g2_$s; done) $(for s in $AB_SHAS; do echo ab_$s; done); do
	line="BIPERF median $side:"
	for k in avg_fps low1_fps worst_frame_ms avg_tick_ms worst_chunk_gen_ms worst_chunk_build_ms chunks_built; do
		line="$line $k=$(med $side $k)"
	done
	echo "$line"
	line="BIPERF prof $side:"
	for k in frame all_process flush_render_swap flush_redraws render_cpu render_gpu sim chunks sprites night hud; do
		line="$line $k=$(med $side $k)"
	done
	echo "$line"
done
grep -h -m1 "BENCH prof" bench_out/bench_g1_*_1.log | head -2
ERRS=$(cat bench_out/bench_*.log | grep -c "SCRIPT ERROR")
MISS=$(grep -L "BENCH result" bench_out/bench_*.log | wc -l)
grep -h -m 5 "SCRIPT ERROR" bench_out/bench_*.log
echo "BIPERF errors: $ERRS missing: $MISS"
[ "$ERRS" = "0" ] && [ "$MISS" = "0" ]
