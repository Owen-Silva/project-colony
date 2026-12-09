#!/usr/bin/env bash
# Lane dawn (QA run 2 S2-1: the dawn stutter), one cloud run (cloudtest, Linux, headless): the S2-1 repro soak
# (tools/qa/soak.gd --mode=sim --seed=11 --days=48 --prof=1) with the dawn-window timer (--dwin=300), on this branch
# and on origin/main (A/B on the same runner, both sides at once so they share the machine's load). The base tree
# gets this branch's tools/qa/soak.gd (main's has no --dwin / --snap). Prints per side: "DAWN AB side=..." with
# tick mean / worst, dawn-window p50 / p99 / max at pop >= 40, release-tick p50 / max, worst wake delay, pop.
# Env: SEEDS (default 11), DAYS (48), SIDES (default "lane base"; any of lane, lane2 = a second run of this branch
# (same seed must end in the same hash), hold = this branch with IDLE_THINKS_PER_TICK = 1 << 30 (no idle budget, only
# the exact capacity hold: its hash must equal base's), base), SNAP (pop for --snap, 0 = off), PAR (1 = sides in
# parallel, 0 = one after the other), SUITE (1 = also the full suite first).
# cloudtest --committed --timeout 90 --artifacts "dawn_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_dawn.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-11}
DAYS=${DAYS:-48}
SIDES=${SIDES:-lane base}
SNAP=${SNAP:-0}
PAR=${PAR:-1}
OUT=$PWD/dawn_out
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
	[ -f tools/dawn_probe.gd ] && cp tools/dawn_probe.gd ../main_src/tools/dawn_probe.gd
	(cd ../main_src && $G --headless --path . --import >/dev/null 2>&1)
fi
if [[ "$SIDES" == *hold* ]]; then
	rm -rf ../hold_src
	mkdir ../hold_src
	tar --exclude=./Godot_v4.7.2-stable_linux.x86_64 --exclude=./g.zip --exclude=./dawn_out -cf - . | (cd ../hold_src && tar -xf -)
	sed -i 's/^const IDLE_THINKS_PER_TICK := .*/const IDLE_THINKS_PER_TICK := 1 << 30/' ../hold_src/sim/colony.gd
	grep -n "^const IDLE_THINKS_PER_TICK" ../hold_src/sim/colony.gd
fi
run_side() {
	local side=$1 sd=$2 dir=.
	[ "$side" = "base" ] && dir=../main_src
	[ "$side" = "hold" ] && dir=../hold_src
	mkdir -p "$OUT/$side"
	(cd "$dir" && $G --headless --path . -s tools/qa/soak.gd -- --mode=sim --seed="$sd" --days="$DAYS" --prof=1 --dwin=300 \
		--snap="$SNAP" --real=80 --out="$OUT/$side") >"$OUT/$side/s${sd}.log" 2>&1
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
		grep -E "^SOAK DWIN s" "$L" | head -2
		python3 - "$OUT/$side/s${sd}_sim.json" "$side" "$sd" <<'PY'
import json, sys
p, side, sd = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    j = json.load(open(p))
except Exception as e:
    print("DAWN AB side=%s seed=%s json missing: %s" % (side, sd, e)); sys.exit(0)
s = j["summary"]; w = s.get("dawn_win", {})
st = s.get("slow_ticks", {})
print("DAWN AB side=%s seed=%s days=%s pop=%s tick_mean_ms=%s tick_worst_ms=%s over10=%s over20=%s "
      "dawn_late_p50_ms=%.2f p99_ms=%.2f max_ms=%.2f rel_p50_ms=%.2f rel_max_ms=%.2f late_dawns=%s hash=%s wake_delay_max_ticks=%s think_delay_max_ticks=%s moved_p50_max=%s moved_p90_max=%s real_s=%s script_errors=%s" % (
    side, sd, s.get("days"), s.get("pop"), s.get("tick_ms_mean"), s.get("tick_ms_worst"), st.get("over10"), st.get("over20"),
    w.get("late_p50_us", 0) / 1000.0, w.get("late_p99_us", 0) / 1000.0, w.get("late_max_us", 0) / 1000.0,
    w.get("late_rel_p50_us", 0) / 1000.0, w.get("late_rel_max_us", 0) / 1000.0, w.get("late_windows"), s.get("hash"),
    w.get("wake_delay_max_ticks"), w.get("think_delay_max_ticks"), w.get("moved_p50_max"), w.get("moved_p90_max"),
    s.get("real_s"), s.get("script_errors")))
for d in w.get("per_dawn", []):
    if int(d["day"]) % 6 == 0 or int(d["pop"]) >= 40:
        print("  dawn side=%s day=%d pop=%d rel_ms=%.2f win_max_ms=%.2f win_mean_ms=%.3f wake_delay=%d think_delay=%d moved=%s/%s p50=%s p90=%s max=%s" % (side, d["day"], d["pop"],
              d["rel_us"] / 1000.0, d["max_us"] / 1000.0, d["sum_us"] / 1000.0 / max(1, d["n"]), d["wake_delay"],
              d.get("think_delay", -1), d.get("moved"), d.get("unmoved"), d.get("moved_p50"), d.get("moved_p90"), d.get("moved_max")))
wt = s.get("worst_ticks", [])[:3]
for t in wt:
    print("  worst side=%s us=%d day=%d pop=%d tick%%DAY=%d col=%s" % (side, t["us"], t["day"], t["pop"], int(t["tick"]) % 18000, t["col"]))
PY
	done
done
echo "DAWN job done"
