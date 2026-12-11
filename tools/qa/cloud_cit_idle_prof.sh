#!/usr/bin/env bash
# Lane cit-idle r2: perf A/B on one runner vs BASE (default 75c19c66): the tick bench's prof mode (parts of a tick) and
# plain mode (ratios) for the gate's window (warm 600, early 1800, mid 1800), plus tools/cit_idle_census.gd (what the
# colonists do each tick). Interleaved lane/base. Run from the repo root after the SH setup (Godot in $PWD).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-75c19c66}
rm -rf ../base_src
git clone -q https://github.com/Owen-Silva/project-colony.git ../base_src && git -C ../base_src checkout -q "$BASE"
cp tools/cit_idle_census.gd ../base_src/tools/
cp tools/perf/cit_tick_bench.gd ../base_src/tools/perf/
for side in lane base; do
	d=.; [ $side = base ] && d=../base_src
	(cd $d && $G --headless --path . --import >/dev/null 2>&1)
	(cd $d && $G --headless --path . -s tools/cit_idle_census.gd 2>&1) | grep -E "^CENSUS|SCRIPT ERROR" | sed "s/^/$side: /"
done
for r in 1 2; do
	for side in lane base; do
		d=.; [ $side = base ] && d=../base_src
		(cd $d && $G --headless --path . -s tools/perf/cit_tick_bench.gd -- --warm=600 --early=1800 --mid=1800 --prof 2>&1) \
			| grep -E "^CIT|SCRIPT ERROR" | sed "s/^/$side r$r prof: /"
	done
done
for r in 1 2 3; do
	for side in lane base; do
		d=.; [ $side = base ] && d=../base_src
		(cd $d && $G --headless --path . -s tools/perf/cit_tick_bench.gd -- --warm=600 --early=1800 --mid=1800 2>&1) \
			| grep -E "^CITBENCH (early|mid)|SCRIPT ERROR" | sed "s/^/$side r$r: /"
	done
done
