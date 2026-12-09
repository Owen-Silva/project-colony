#!/usr/bin/env bash
# Lane charter2: tick A/B + same-game hash check, one cloud run (cloudtest, Linux, headless). Sides (all on the same
# runner, in parallel per seed): lane = this commit; prev = 77fc5e8 (lane/charter after merging main + tradeperf,
# before the charter2 fixes: proves the sim-side fixes leave a normal game's hash alone); base = origin/main.
# Each side runs this branch's tools/qa/soak.gd --mode=sim for SEEDS x DAYS and prints
# "CHARTER2 AB side=.. seed=.. tick_mean_ms=.. tick_worst_ms=.. hash=..".
# cloudtest --committed --timeout 60 --artifacts "ab_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_charter2_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1,2,3,4}
DAYS=${DAYS:-10}
PREV=${PREV:-77fc5e8}
OUT=$PWD/ab_out
mkdir -p "$OUT"
nproc
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
for side in prev base; do
	rm -rf "../${side}_src"
	git clone -q https://github.com/Owen-Silva/project-colony.git "../${side}_src"
	[ "$side" = "prev" ] && git -C ../prev_src checkout -q "$PREV"
	git -C "../${side}_src" log --oneline -1 | sed "s/^/$side: /"
	cp tools/qa/soak.gd "../${side}_src/tools/qa/soak.gd"
	(cd "../${side}_src" && $G --headless --path . --import >/dev/null 2>&1)
done
run_side() {
	local side=$1 sd=$2 dir=.
	[ "$side" != "lane" ] && dir=../${side}_src
	mkdir -p "$OUT/$side"
	(cd "$dir" && $G --headless --path . -s tools/qa/soak.gd -- --mode=sim --seed="$sd" --days="$DAYS" --prof=1 \
		--real=80 --out="$OUT/$side") >"$OUT/$side/s${sd}.log" 2>&1
}
for sd in ${SEEDS//,/ }; do
	pids=""
	for side in lane prev base; do
		run_side "$side" "$sd" &
		pids="$pids $!"
	done
	wait $pids
	for side in lane prev base; do
		grep -E "SCRIPT ERROR|SOAK stop" "$OUT/$side/s${sd}.log" | head -5
		python3 - "$OUT/$side/s${sd}_sim.json" "$side" "$sd" <<'PY'
import json, sys
p, side, sd = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    j = json.load(open(p))
except Exception as e:
    print("CHARTER2 AB side=%s seed=%s json missing: %s" % (side, sd, e)); sys.exit(0)
s = j["summary"]; st = s.get("slow_ticks", {})
print("CHARTER2 AB side=%s seed=%s days=%s pop=%s tick_mean_ms=%s tick_worst_ms=%s over10=%s hash=%s script_errors=%s" % (
    side, sd, s.get("days"), s.get("pop"), s.get("tick_ms_mean"), s.get("tick_ms_worst"), st.get("over10"), s.get("hash"),
    s.get("script_errors")))
PY
	done
done
echo "CHARTER2 AB done"
