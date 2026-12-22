#!/usr/bin/env bash
# works-art: the dense downtown bench on this tree against the same bench on BASE, on one runner, in alternating order.
# (tools/cloud_downtown_bench.sh compares the downtown with a flat town on one tree; this one compares two trees.)
# Env: BASE (sha, needed), N (towers, default 200), SECS (default 20), PAIRS (default 3), CASES (default below).
# Judge by the lane/base ratio of avg_fps and low1_fps in the "AB" lines (software GL: absolute FPS means nothing).
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --setup "<SGL>" -- "BASE=<sha> bash tools/cloud_downtown_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
N=${N:-200}
SECS=${SECS:-20}
PAIRS=${PAIRS:-3}
CASES=${CASES:-2:dusk 0.5:midnight 0.5:day}
git worktree add -q --detach /tmp/ab_base "$BASE" || { echo "AB no base tree for $BASE"; exit 1; }
for d in "$PWD" /tmp/ab_base; do "$G" --headless --path "$d" --import >/dev/null 2>&1; done
declare -A SUM
one() { # side dir zoom time
	local t="" r avg low
	[ "$4" = dusk ] || t="--bench-downtown-$4"
	r=$("$G" --path "$2" --seed=77 --bench="$SECS" --resolution 1280x720 --rendering-driver opengl3 --bench-zoom="$3" \
		--bench-downtown="$N" $t 2>&1 | grep -E "BENCH (result|downtown)|SCRIPT ERROR")
	avg=$(grep -m1 "BENCH result" <<<"$r" | grep -oE "avg_fps=[0-9.]+" | cut -d= -f2)
	low=$(grep -m1 "BENCH result" <<<"$r" | grep -oE "low1_fps=[0-9.]+" | cut -d= -f2)
	echo "[$1 z=$3 $4] avg=$avg low1=$low script_errors=$(grep -c 'SCRIPT ERROR' <<<"$r")"
	grep -E "BENCH downtown" <<<"$r" | cut -c1-260 | sed "s/^/[$1 z=$3 $4] /"
	SUM[$1.$3.$4.a]="${SUM[$1.$3.$4.a]:-} ${avg:-0}"
	SUM[$1.$3.$4.l]="${SUM[$1.$3.$4.l]:-} ${low:-0}"
}
med() { tr ' ' '\n' <<<"$1" | grep . | sort -n | awk '{a[NR]=$1} END {print (NR % 2) ? a[(NR+1)/2] : (a[NR/2]+a[NR/2+1])/2}'; }
for k in $(seq 1 "$PAIRS"); do
	for c in $CASES; do
		if [ $((k % 2)) -eq 1 ]; then order="lane base"; else order="base lane"; fi
		for s in $order; do
			d=$PWD; [ "$s" = base ] && d=/tmp/ab_base
			one "$s" "$d" "${c%%:*}" "${c##*:}"
		done
	done
done
for c in $CASES; do
	z=${c%%:*}; t=${c##*:}
	for m in a l; do
		L=$(med "${SUM[lane.$z.$t.$m]}"); B=$(med "${SUM[base.$z.$t.$m]}")
		awk -v l="$L" -v b="$B" -v n="z=$z $t $([ $m = a ] && echo avg_fps || echo low1_fps)" \
			'BEGIN {printf "AB %s lane %.2f base %.2f ratio %.3f\n", n, l, b, (b > 0) ? l / b : 0}'
	done
done
echo "AB done"
