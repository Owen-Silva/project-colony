#!/usr/bin/env bash
# Lane cit-idle: perf probe (tools/cit_idle_perfprobe.gd) and the citizens profile (tools/citizens_sim.gd real, seed
# 77, 2 min) on this tree and on BASE (default bfab8135). Sequential (clean timings). Run from the repo root after SH.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-bfab8135}
rm -rf ../base_src
git clone -q https://github.com/Owen-Silva/project-colony.git ../base_src && git -C ../base_src checkout -q "$BASE"
cp tools/cit_idle_perfprobe.gd ../base_src/tools/
for side in lane base lane base; do
	d=.; [ $side = base ] && d=../base_src
	(cd $d && $G --headless --path . --import >/dev/null 2>&1)
	(cd $d && $G --headless --path . -s tools/cit_idle_perfprobe.gd 2>&1) | grep -E "^PPROBE|SCRIPT ERROR" | cut -c1-900 | sed "s/^/$side: /"
done
for side in lane base; do
	d=.; [ $side = base ] && d=../base_src
	(cd $d && $G --headless --path . -s tools/citizens_sim.gd -- --fixture=real --seeds=77 --minutes=${MIN:-2} --cit=1 --top=6 --probe=1 2>&1) \
		| grep -E "SCRIPT ERROR|^CITPROF" | cut -c1-420 | sed "s/^/$side prof: /"
done
