#!/usr/bin/env bash
# towers-t3 render gate (xvfb + llvmpipe: only the ratios count). Base and head on one runner, alternating, both with
# THIS tree's game/bench.gd, so they build the same downtown (200 towers next to the scripted colony).
#   PART=low   L1-L5 downtown, base against head (the gate: average and 1%-low within 3%)
#   PART=tall  L6 / L7 downtown, base against head, and head with 16 people holes against 8 (--bench-people)
#   PART=holes L6 / L7 downtown, head only: 0, 8 and 16 people-sized holes open all run long (--bench-holes); use ZOOMS="2 1"
# Env: BASE_SHA (needs --fetch-depth 0), N (200), SECS (20), ZOOMS ("2 1 0.5"), TIMES ("night day"), REPS (3).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
N=${N:-200}; SECS=${SECS:-20}; ZOOMS=${ZOOMS:-2 1 0.5}; TIMES=${TIMES:-night day}; REPS=${REPS:-3}; PART=${PART:-low}
$G --headless --path . --import >/dev/null 2>&1
git worktree add -f ../tbase "$BASE_SHA" >/dev/null 2>&1 || { echo "TB no worktree for $BASE_SHA"; exit 1; }
cp game/bench.gd ../tbase/game/bench.gd
$G --headless --path ../tbase --import >/dev/null 2>&1
run() { # side zoom time rep args...
	local side=$1 z=$2 t=$3 k=$4 dir=. day=""
	shift 4
	[ "$side" = base ] && dir=../tbase
	[ "$t" = day ] && day=--bench-downtown-day
	[ "$t" = midnight ] && day=--bench-downtown-midnight
	$G --path "$dir" --seed=77 --bench="$SECS" --resolution 1280x720 --rendering-driver opengl3 --bench-zoom="$z" \
		--bench-downtown="$N" $day "$@" 2>&1 | grep -E "BENCH|SCRIPT ERROR|ERROR:" | cut -c1-700 | head -30 | sed "s/^/[$PART $side z=$z $t #$k] /"
}
for z in $ZOOMS; do for t in $TIMES; do for k in $(seq "$REPS"); do
	if [ "$PART" = low ]; then
		if [ $((k % 2)) -eq 1 ]; then o="base head"; else o="head base"; fi
		for side in $o; do run $side "$z" "$t" "$k" --bench-levels=1-5; done
	elif [ "$PART" = holes ]; then
		if [ $((k % 2)) -eq 1 ]; then o="0 8 16"; else o="16 8 0"; fi
		for h in $o; do run "h$h" "$z" "$t" "$k" --bench-levels=6-7 --bench-people=0 --bench-holes="$h"; done
	else
		if [ $((k % 2)) -eq 1 ]; then o="base p8 p16"; else o="p16 p8 base"; fi
		for side in $o; do
			case $side in base) run base "$z" "$t" "$k" --bench-levels=6-7 ;; p8) run p8 "$z" "$t" "$k" --bench-levels=6-7 --bench-people=8 ;;
			p16) run p16 "$z" "$t" "$k" --bench-levels=6-7 --bench-people=16 ;; esac
		done
	fi
done; done; done
echo "TB job done"
