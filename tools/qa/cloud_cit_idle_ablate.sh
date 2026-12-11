#!/usr/bin/env bash
# Lane cit-idle3: which idle_mode bit costs the "sim tick cit" time. For each MODES value: the census (what the colonists
# do, reviews, job changes) once, then the tick bench (warm 600, early 1800, mid 1800; the perf gate's window) in plain
# mode for ROUNDS interleaved rounds and one prof run. Run from the repo root after the SH setup (Godot in $PWD).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
MODES=${MODES:-"65535 32767 16383 8191 4095 2047 3839 3583 3071 0"}
ROUNDS=${ROUNDS:-3}
$G --headless --path . --import >/dev/null 2>&1
for m in $MODES; do
	$G --headless --path . -s tools/cit_idle_census.gd -- --mode=$m 2>&1 | grep -E "^CENSUS|SCRIPT ERROR" | sed "s/^/m$m: /"
	$G --headless --path . -s tools/perf/cit_tick_bench.gd -- --warm=600 --early=1800 --mid=1800 --prof --mode=$m 2>&1 \
		| grep -E "^CIT|SCRIPT ERROR" | sed "s/^/m$m prof: /"
done
for r in $(seq 1 $ROUNDS); do
	for m in $MODES; do
		$G --headless --path . -s tools/perf/cit_tick_bench.gd -- --warm=600 --early=1800 --mid=1800 --mode=$m 2>&1 \
			| grep -E "^CITBENCH (early|mid)|SCRIPT ERROR" | sed "s/^/m$m r$r: /"
	done
done
