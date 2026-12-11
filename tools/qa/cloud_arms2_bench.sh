#!/usr/bin/env bash
# v0.2.1 lane arms2 perf, before/after in ONE run on one runner (Linux, software GL under xvfb, so compare the two
# trees here, not absolute numbers): this tree (HEAD) and the base it branched from (BENCH_BASE, fetched into
# /tmp/base), interleaved base / head / base / head: game/bench.gd --bench=40 on a citizens-off world (the one
# colony_view flies family pennants in), then tools/dev_city_bench.gd windowed "city" (citizens on) once each.
# cloudtest --committed --display --timeout 50 --setup "<SGL>" -- "bash tools/qa/cloud_arms2_bench.sh"
set -u
HERE=$PWD
G=$HERE/Godot_v4.7.2-stable_linux.x86_64
BASE=${BENCH_BASE:-62a6bc6a43755b7ea73a2c1060afc1f02dacab89}
lscpu | grep -E "Model name|^CPU\(s\)" || true
git fetch -q --depth=1 origin "$BASE" && mkdir -p /tmp/base && git archive FETCH_HEAD | tar -x -C /tmp/base || { echo "BENCH no base tree"; exit 1; }
for D in "$HERE" /tmp/base; do
	(cd "$D" && $G --headless --path . --import >/dev/null 2>&1)
done
for i in 1 2; do
	for D in /tmp/base "$HERE"; do
		N=$([ "$D" = "$HERE" ] && echo head || echo base)
		echo "== $N bench $i"
		(cd "$D" && timeout 600 $G --path . --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 2>&1 | grep -E "BENCH result|SCRIPT ERROR" | head -5)
	done
done
for D in /tmp/base "$HERE"; do
	N=$([ "$D" = "$HERE" ] && echo head || echo base)
	echo "== $N dev city"
	(cd "$D" && timeout 900 $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/dev_city_bench.gd -- --case=city --fps 2>&1 | grep -E "^DCB FPS|SCRIPT ERROR" | head -5)
done
