#!/usr/bin/env bash
# Lane navy-slow (bench-only): tools/perf/save_tick_bench.gd on a cloud runner, on the committed world saves
# tools/perf/saves/*.json.gz. STB_SAVES = save names (default all), STB_ARGS pass through. With BASE set, the same
# bench also runs on BASE (ABBA per save, tags base_/lane_) and the per-window hashes are compared.
# cloudtest --committed --fetch-depth 0 --timeout 90 --artifacts "bench_out/**" --setup "<G>" -- "bash tools/perf/cloud_save_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
mkdir -p bench_out/saves
for z in tools/perf/saves/*.json.gz; do gunzip -c "$z" > "bench_out/saves/$(basename "$z" .gz)"; done
$G --headless --path . --import >bench_out/import.log 2>&1
lscpu | grep -E "Model name|^CPU\(s\)" || true
ARGS=${STB_ARGS:---ticks=6000 --win=600}
SAVES=${STB_SAVES:-$(ls bench_out/saves | sed 's/.json$//')}
run() {   # run <dir> <tag> <save>
	(cd "$1" && timeout 2400 $G --headless --path . -s tools/perf/save_tick_bench.gd -- --save="$HERE/bench_out/saves/$3.json" $ARGS --tag=$2 > "$HERE/bench_out/stb_$2.log" 2>&1)
	grep -aE "^STB $2 (setup|done)|SCRIPT ERROR|Parse Error" "bench_out/stb_$2.log" | head -6
}
if [ -z "${BASE:-}" ]; then
	for S in $SAVES; do run . "$S" "$S"; done
else
	B=$PWD/../stb_base
	git worktree add -q "$B" "$BASE" || { echo "STB no base tree $BASE"; exit 1; }
	mkdir -p "$B/tools/perf"; cp tools/perf/save_tick_bench.gd "$B/tools/perf/"
	[ -f "$B/sim/probe_acc.gd" ] || true
	(cd "$B" && timeout 300 $G --headless --path . --import >/dev/null 2>&1)
	for S in $SAVES; do
		run "$B" "base_$S" "$S"; run . "lane_$S" "$S"; run . "lane2_$S" "$S"; run "$B" "base2_$S" "$S"
		a=$(grep -a "^STB base_$S win" bench_out/stb_base_$S.log | sed -E 's/.* win (tick=[0-9]+).*(hash=[-0-9]+).*/\1 \2/')
		b=$(grep -a "^STB lane_$S win" bench_out/stb_lane_$S.log | sed -E 's/.* win (tick=[0-9]+).*(hash=[-0-9]+).*/\1 \2/')
		if [ -n "$a" ] && [ "$a" = "$b" ]; then echo "STB HASH $S SAME ($(echo "$a" | wc -l) windows)"; else echo "STB HASH $S DIFF"; diff <(echo "$a") <(echo "$b") | head -6; fi
		ga=$(grep -a "^STB base_$S win" bench_out/stb_base_$S.log | sed -E 's/.* win (tick=[0-9]+).*(gh=[-0-9]+).*/\1 \2/')
		gb=$(grep -a "^STB lane_$S win" bench_out/stb_lane_$S.log | sed -E 's/.* win (tick=[0-9]+).*(gh=[-0-9]+).*/\1 \2/')
		if [ -n "$ga" ] && [ "$ga" = "$gb" ]; then echo "STB GHASH $S SAME ($(echo "$ga" | wc -l) windows)"; else echo "STB GHASH $S DIFF"; diff <(echo "$ga") <(echo "$gb") | head -6; fi
		for T in base_$S lane_$S lane2_$S base2_$S; do grep -a "^STB $T done" bench_out/stb_$T.log; done
	done
fi
