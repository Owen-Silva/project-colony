#!/usr/bin/env bash
# Lane lockstep: single-player perf A/B on one runner. Runs the headless perf gate (tests/test_perf_gate.gd: sim tick,
# chunk gen, chunk build as ratios to a calibration loop) REPS times, alternating this tree and origin/main, and prints
# every "PERF ratio" line tagged lane/main plus the median per metric. Lockstep must not slow single-player: the only
# single-player change is one null check in Sim.enqueue.
# Citizens on (lane cit-perf-0110, 12-10): the gate's "sim tick cit" metric (lane only until it reaches main) plus
# tools/perf/cit_tick_bench.gd on both sides (copied into main when main lacks it), as "PERF ratio cit early|mid";
# new worlds in the real game start with citizens on. A metric only one side has prints with "main n/a".
# cloudtest --committed --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_lockstep_perf.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
REPS=${REPS:-5}
OUT=$PWD/perf_out
mkdir -p "$OUT"
$G --headless --path . --import >/dev/null 2>&1
rm -rf ../main_src
# BASE=<sha> (lane cit-herd): the "main" side is that commit of the public repo instead of the default branch tip.
if [ -n "${BASE:-}" ]; then
	git clone -q https://github.com/Owen-Silva/project-colony.git ../main_src && git -C ../main_src checkout -q "$BASE"
else
	git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
fi
(cd ../main_src && git log --oneline -1 && $G --headless --path . --import >/dev/null 2>&1)
[ -f ../main_src/tools/perf/cit_tick_bench.gd ] || { mkdir -p ../main_src/tools/perf && cp tools/perf/cit_tick_bench.gd ../main_src/tools/perf/; }
git log --oneline -1
for r in $(seq 1 "$REPS"); do
	for side in lane main; do
		dir=.
		[ "$side" = "main" ] && dir=../main_src
		(cd "$dir" && COLONY_TEST_ONLY=test_perf_gate COLONY_TEST_LOCK=0 $G --headless --path . -s tests/run_tests.gd 2>&1) \
			| grep -E "^PERF ratio|passed|SCRIPT ERROR" | sed "s/^/$side r$r: /" | tee -a "$OUT/perf.log"
		(cd "$dir" && $G --headless --path . -s tools/perf/cit_tick_bench.gd 2>&1) | grep -E "^CITBENCH (early|mid)" \
			| sed -E "s/^CITBENCH (early|mid) avg_ms=([0-9.]+) ratio=([0-9.]+) cal_ms=([0-9.]+)/PERF ratio cit \1: \3 (\2 ms per tick, calibration \4 ms)/" \
			| sed "s/^/$side r$r: /" | tee -a "$OUT/perf.log"
	done
done
python3 - "$OUT/perf.log" <<'PY'
import re, sys, statistics
v = {}
for line in open(sys.argv[1]):
    m = re.match(r"(\w+) r\d+: PERF ratio ([a-z ]+): ([0-9.]+) \(([0-9.]+) ms", line)
    if m:
        v.setdefault((m.group(2), m.group(1)), []).append((float(m.group(3)), float(m.group(4))))
for metric in sorted(set(k[0] for k in v)):
    a = v.get((metric, "lane"), []); b = v.get((metric, "main"), [])
    if a and b:
        ma = statistics.median(x[0] for x in a); mb = statistics.median(x[0] for x in b)
        print("PERF AB %-12s lane median ratio %.5f (%.4f ms) | main %.5f (%.4f ms) | lane/main %.3f | spread lane %.5f..%.5f main %.5f..%.5f | n %d/%d" % (
            metric, ma, statistics.median(x[1] for x in a), mb, statistics.median(x[1] for x in b), ma / mb,
            min(x[0] for x in a), max(x[0] for x in a), min(x[0] for x in b), max(x[0] for x in b), len(a), len(b)))
    elif a:
        print("PERF AB %-12s lane median ratio %.5f (%.4f ms) | main n/a | n %d" % (metric,
            statistics.median(x[0] for x in a), statistics.median(x[1] for x in a), len(a)))
PY
