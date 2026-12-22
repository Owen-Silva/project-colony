#!/usr/bin/env bash
# BIO-INT PERF attribution on one runner (cloudtest, Linux + xvfb + llvmpipe): gen 1 bench (--seed=77 --bench=40)
# with --bench-ab=chunks (half-second terrain shown/hidden toggle) on variant trees built here from git:
#   base   b19f877e (v0.2.0 base)          pre    43569760 (lane/bio-int, before this lane)
#   head   HEAD                            oldsh  HEAD + cc0d9f0d's terrain.gdshader (pre bio-view shader)
#   a16    HEAD shader, uniform arrays [128] -> [16] (diagnostic only: gen 2 needs 128)
#   mir    HEAD shader, mirror select back to one mask (diagnostic)
#   newsh  cc0d9f0d (pre bio-view code) + HEAD's terrain.gdshader + terrain_material.gd
#   full   HEAD, every material on the full shader (no NO_SHEETS / NO_SLOTS variant; lane bio-int)
# Interleaved REPS times. Prints per run the BENCH result and BENCH ab lines, then medians per variant of the
# result keys, the ab shown/hidden ms and the prof keys. FPS is software GL: compare variants inside one run only.
# cloudtest --committed --display --timeout 50 --fetch-depth 0 --setup "$SGL" --artifacts "bench_out/**" -- "bash tools/cloud_bioint_perf2.sh"
# Judge by the "BIPERF2 median" lines and "BIPERF2 errors: 0 missing: 0".
set -u
unset COLONY_WORLDGEN
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
VARS=${VARS:-"base pre head oldsh a16 mir newsh"}
mkdir -p bench_out
SH=game/art/terrain.gdshader
mk() {   # name sha
	local d=$(pwd)/../v_$1
	rm -rf "$d"
	git worktree add -q --detach "$d" "$2" 2>bench_out/wt.err || { echo "BIPERF2 checkout $2 failed: $(head -2 bench_out/wt.err)"; exit 1; }
	echo "$d"
}
declare -A DIR
for v in $VARS; do
	case $v in
		base) d=$(mk base b19f877e) ;;
		pre) d=$(mk pre 43569760) ;;
		head) d=$(mk head HEAD) ;;
		oldsh) d=$(mk oldsh HEAD); git -C "$d" checkout -q cc0d9f0d -- $SH ;;
		a16) d=$(mk a16 HEAD); sed -i -E 's/^(uniform (int|float|vec4) [a-z_]+)\[128\];/\1[16];/' "$d/$SH"
			echo "BIPERF2 a16 arrays [16]: $(grep -cE '^uniform (int|float|vec4) [a-z_]+\[16\];' "$d/$SH")" ;;
		mir) d=$(mk mir HEAD)
			perl -pi -e 's/\Q((word_of(layer, mirror_mask, mirror_mask_hi, mirror_mask_2, mirror_mask_3) >> (layer & 31)) & 1)\E/((mirror_mask >> layer) & 1)/' "$d/$SH"
			echo "BIPERF2 mir one-mask lines: $(grep -c '((mirror_mask >> layer) & 1)' "$d/$SH")" ;;
		newsh) d=$(mk newsh cc0d9f0d); cp $SH "$d/$SH"; cp game/art/terrain_material.gd "$d/game/art/terrain_material.gd" ;;
		full) d=$(mk full HEAD); sed -i 's/m.shader = shader_for(not bx\["sheets"\], not bx\["slots"\])/m.shader = shader_for(false, false)/' "$d/game/art/terrain_material.gd"
			echo "BIPERF2 full shader_for(false, false) lines: $(grep -c 'm.shader = shader_for(false, false)' "$d/game/art/terrain_material.gd")" ;;
		*) echo "BIPERF2 unknown variant $v"; exit 1 ;;
	esac
	echo "BIPERF2 tree $v $(git -C "$d" log --oneline -1 | cut -c1-60) diff: $(git -C "$d" diff --stat HEAD | tail -1)"
	bash tools/godot_import.sh "$G" "$d" bench_out/import_$v.log || exit 1
	DIR[$v]=$d
done
for rep in $(seq 1 ${REPS:-3}); do
	for v in $VARS; do
		timeout 400 $G --path "${DIR[$v]}" --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 --bench-ab=chunks >bench_out/bench_${v}_$rep.log 2>&1
		echo "BIPERF2 $v r$rep $(grep -m1 'BENCH result' bench_out/bench_${v}_$rep.log | sed -E 's/renderer=[^)]*\) //' | cut -c1-150 || echo 'BENCH result <missing>')"
		echo "BIPERF2 $v r$rep $(grep -m1 'BENCH ab' bench_out/bench_${v}_$rep.log || echo 'BENCH ab <missing>')"
	done
done
med() {   # stdin numbers -> median
	sort -g | awk '{a[NR]=$1} END {if (NR == 0) print "n/a"; else if (NR % 2) print a[(NR+1)/2]; else printf "%.3f\n", (a[NR/2]+a[NR/2+1])/2}'
}
for v in $VARS; do
	line="BIPERF2 median $v:"
	for k in avg_fps low1_fps worst_frame_ms worst_chunk_build_ms; do
		line="$line $k=$(grep -h 'BENCH result' bench_out/bench_${v}_*.log | grep -oE "$k=[0-9.]+" | grep -oE '[0-9.]+$' | med)"
	done
	line="$line shown_ms=$(grep -h 'BENCH ab' bench_out/bench_${v}_*.log | grep -oE 'shown [0-9.]+ ms' | grep -oE '[0-9.]+' | med)"
	line="$line hidden_ms=$(grep -h 'BENCH ab' bench_out/bench_${v}_*.log | grep -oE 'hidden [0-9.]+ ms' | grep -oE '[0-9.]+' | med)"
	echo "$line"
	line="BIPERF2 prof $v:"
	for k in frame all_process flush_render_swap render_cpu render_gpu chunks sprites; do
		line="$line $k=$(grep -h 'BENCH prof' bench_out/bench_${v}_*.log | grep -oE "\"$k\":[0-9.]+" | grep -oE '[0-9.]+$' | med)"
	done
	echo "$line"
done
ERRS=$(cat bench_out/bench_*.log | grep -c "SCRIPT ERROR\|SHADER ERROR")
MISS=$(grep -L "BENCH result" bench_out/bench_*.log | wc -l)
grep -h -m 3 "SCRIPT ERROR\|SHADER ERROR\|ERROR:" bench_out/bench_*.log | sort | uniq -c | head -8
echo "BIPERF2 errors: $ERRS missing: $MISS"
[ "$ERRS" = "0" ] && [ "$MISS" = "0" ]
