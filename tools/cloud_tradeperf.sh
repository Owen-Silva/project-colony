#!/usr/bin/env bash
# Lane tradeperf (the trade.step stutter: a caravan's approach route search), one cloud run (cloudtest, Linux, headless):
# the seed-11 soak (tools/qa/soak.gd --mode=sim --seed=11 --days=48 --prof=1) on this branch and on origin/main, both
# sides at once (A/B on the same runner, sharing its load). The base tree gets this branch's tools/qa/soak.gd (main's has
# no slow_list / trade_ap). Prints per side: "TRADE AB side=..." with tick mean / worst, over10 / over20, the approach
# ticks (a caravan's "out" leg ended: _approach ran) n / p50 / max, the end hash; then every tick > 10 ms with its cause
# ("slow side=..."), and the lane side's approach searches (trade.ap_log, slowest first).
# Env: SEEDS (default 11), DAYS (48), SIDES (default "lane base"; lane2 = a second run of this branch), PAR (1 = sides
# in parallel), SUITE (1 = also the full suite first).
# cloudtest --committed --timeout 90 --artifacts "trade_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_tradeperf.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-11}
DAYS=${DAYS:-48}
SIDES=${SIDES:-lane base}
PAR=${PAR:-1}
OUT=$PWD/trade_out
mkdir -p "$OUT"
nproc
if [ "${SUITE:-0}" = "1" ]; then
	bash tools/cloud_suite.sh | tail -8
fi
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
if [[ "$SIDES" == *base* ]]; then
	rm -rf ../main_src
	git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
	(cd ../main_src && git log --oneline -1)
	cp tools/qa/soak.gd ../main_src/tools/qa/soak.gd
	(cd ../main_src && $G --headless --path . --import >/dev/null 2>&1)
fi
run_side() {
	local side=$1 sd=$2 dir=.
	[ "$side" = "base" ] && dir=../main_src
	mkdir -p "$OUT/$side"
	(cd "$dir" && $G --headless --path . -s tools/qa/soak.gd -- --mode=sim --seed="$sd" --days="$DAYS" --prof=1 \
		--real=80 --out="$OUT/$side") >"$OUT/$side/s${sd}.log" 2>&1
}
for sd in ${SEEDS//,/ }; do
	pids=""
	for side in $SIDES; do
		if [ "$PAR" = "1" ]; then
			run_side "$side" "$sd" &
			pids="$pids $!"
		else
			run_side "$side" "$sd"
		fi
	done
	[ -n "$pids" ] && wait $pids
	for side in $SIDES; do
		L=$OUT/$side/s${sd}.log
		grep -E "SCRIPT ERROR|SOAK stop" "$L" | head -5
		python3 - "$OUT/$side/s${sd}_sim.json" "$side" "$sd" <<'PY'
import json, sys
p, side, sd = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    j = json.load(open(p))
except Exception as e:
    print("TRADE AB side=%s seed=%s json missing: %s" % (side, sd, e)); sys.exit(0)
s = j["summary"]; st = s.get("slow_ticks", {}); ap = s.get("trade_ap", {})
print("TRADE AB side=%s seed=%s days=%s pop=%s tick_mean_ms=%s tick_worst_ms=%s over10=%s over20=%s ap_n=%s ap_p50_ms=%.2f ap_max_ms=%.2f hash=%s real_s=%s script_errors=%s" % (
    side, sd, s.get("days"), s.get("pop"), s.get("tick_ms_mean"), s.get("tick_ms_worst"), st.get("over10"), st.get("over20"),
    ap.get("n"), ap.get("p50_us", 0) / 1000.0, ap.get("max_us", 0) / 1000.0, s.get("hash"), s.get("real_s"), s.get("script_errors")))
wm = s.get("trade_warm", {})
print("  warm side=%s seed=%s ticks=%s p50_ms=%.3f p99_ms=%.3f max_ms=%.3f" % (side, sd, wm.get("n"), wm.get("p50_us", 0) / 1000.0,
      wm.get("p99_us", 0) / 1000.0, wm.get("max_us", 0) / 1000.0))
print("  parts side=%s part10=%s due10=%s" % (side, json.dumps(st.get("part10")), json.dumps(st.get("due10"))))
for a in ap.get("ticks", []):
    if a[0] >= 3000:
        print("  ap side=%s ms=%.2f day=%d dt=%d" % (side, a[0] / 1000.0, a[1], a[2]))
for t in sorted(s.get("slow_list", []), key=lambda t: -t["us"]):
    print("  slow side=%s ms=%.2f day=%d dt=%d pop=%d part=%s due=%s ap=%d pf=%s" % (side, t["us"] / 1000.0, t["day"], t["dt"], t["pop"],
          t["part"], t["due"], t["ap"], json.dumps(t["pf"], sort_keys=True)))
for a in sorted(s.get("trade_ap_log", []), key=lambda a: -a["us"])[:25]:
    print("  aplog side=%s %s" % (side, json.dumps(a, sort_keys=True)))
PY
	done
done
echo "TRADE job done"
