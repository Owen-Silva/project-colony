#!/usr/bin/env bash
# Lane lockstep: single-player perf A/B on one runner. Runs the headless perf gate (tests/test_perf_gate.gd: sim tick,
# chunk gen, chunk build as ratios to a calibration loop) REPS times, alternating this tree and origin/main, and prints
# every "PERF ratio" line tagged lane/main plus the median per metric. Lockstep must not slow single-player: the only
# single-player change is one null check in Sim.enqueue.
# cloudtest --committed --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_lockstep_perf.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
REPS=${REPS:-5}
OUT=$PWD/perf_out
mkdir -p "$OUT"
$G --headless --path . --import >/dev/null 2>&1
rm -rf ../main_src
git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
(cd ../main_src && git log --oneline -1 && $G --headless --path . --import >/dev/null 2>&1)
git log --oneline -1
for r in $(seq 1 "$REPS"); do
	for side in lane main; do
		dir=.
		[ "$side" = "main" ] && dir=../main_src
		(cd "$dir" && COLONY_TEST_ONLY=test_perf_gate COLONY_TEST_LOCK=0 $G --headless --path . -s tests/run_tests.gd 2>&1) \
			| grep -E "^PERF ratio|passed|SCRIPT ERROR" | sed "s/^/$side r$r: /" | tee -a "$OUT/perf.log"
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
        print("PERF AB %-12s lane median ratio %.3f (%.3f ms) | main %.3f (%.3f ms) | n %d/%d" % (metric,
            statistics.median(x[0] for x in a), statistics.median(x[1] for x in a),
            statistics.median(x[0] for x in b), statistics.median(x[1] for x in b), len(a), len(b)))
PY
