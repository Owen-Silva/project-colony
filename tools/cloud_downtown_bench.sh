#!/usr/bin/env bash
# v0.2.4 LV-E render gate: the bench with --bench-downtown=N (N finished towers at L5-L7 next to the scripted colony,
# hero parked in the downtown) at each zoom, night (dusk) and day (noon), windowed. On the cloud this is xvfb +
# llvmpipe (software GL): absolute FPS means nothing there, so every case is an A/B on one runner:
#   DT   = --bench-downtown=N (level sprites, long shadows, tall fade)
#   FLAT = --bench-downtown=N --bench-downtown-flat (the same lots, every building left at its kind's own level)
# alternating order per case; and, when BASE_SHA is set, the plain bench (no downtown) at 2x night on BASE_SHA and on
# this tree (the scripted colony's own cost, unchanged). Judge by the DT/FLAT and LANE/BASE ratios of avg and 1%-low.
# Env: N (default 200), SECS (bench seconds, default 20), ZOOMS (default "2 0.5 0.25"), TIMES (default "night day"; "midnight" = every light on),
#      BASE_SHA (optional; needs --fetch-depth 0), SHOTS=1 (adds --shot: bench_downtown_*.png into shots/).
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --artifacts "shots/*.png" --setup "<SGL>" -- \
#   "BASE_SHA=3004ab61 bash tools/cloud_downtown_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
N=${N:-200}
SECS=${SECS:-20}
ZOOMS=${ZOOMS:-2 0.5 0.25}
TIMES=${TIMES:-night day}
UD="$HOME/.local/share/godot/app_userdata/Project Colony"
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
run() { # tag dir args...
	local tag=$1 dir=$2
	shift 2
	$G --path "$dir" --seed=77 --bench="$SECS" --resolution 1280x720 --rendering-driver opengl3 "$@" 2>&1 \
		| grep -E "BENCH (result|downtown|warning)|SCRIPT ERROR|ERROR:" | head -12 | sed "s/^/[$tag] /"
}
i=0
for z in $ZOOMS; do
	for t in $TIMES; do
		day=""
		[ "$t" = "day" ] && day="--bench-downtown-day"
		[ "$t" = "midnight" ] && day="--bench-downtown-midnight"
		shot=""
		[ "${SHOTS:-0}" = "1" ] && shot="--shot"
		order="dt flat"
		[ $((i % 2)) -eq 1 ] && order="flat dt"
		i=$((i + 1))
		for side in $order; do
			if [ "$side" = "dt" ]; then
				run "DT z=$z $t" . --bench-zoom="$z" --bench-downtown="$N" $day $shot
			else
				run "FLAT z=$z $t" . --bench-zoom="$z" --bench-downtown="$N" --bench-downtown-flat $day
			fi
		done
	done
done
cp "$UD"/bench_downtown_*.png shots/ 2>/dev/null
if [ -n "${BASE_SHA:-}" ]; then
	rm -rf ../dtbase
	git worktree add -f ../dtbase "$BASE_SHA" >/dev/null 2>&1 || { echo "DT base: worktree failed for $BASE_SHA"; exit 0; }
	$G --headless --path ../dtbase --import >/dev/null 2>&1
	for k in 1 2; do
		for side in lane base; do
			[ $k -eq 2 ] && [ "$side" = "lane" ] && continue
			if [ "$side" = "lane" ]; then run "LANE plain z=2 night #$k" . --bench-zoom=2; else run "BASE plain z=2 night #$k" ../dtbase --bench-zoom=2; fi
		done
		[ $k -eq 2 ] && run "LANE plain z=2 night #$k" . --bench-zoom=2
	done
fi
echo "DT job done"
