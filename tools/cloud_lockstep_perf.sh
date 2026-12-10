#!/usr/bin/env bash
# Lane lockstep: single-player perf A/B on one runner. Runs the headless perf gate (tests/test_perf_gate.gd: sim tick,
# chunk gen, chunk build as ratios to a calibration loop) REPS times, alternating this tree and origin/main, and prints
# every "PERF ratio" line tagged lane/main plus the median per metric. Lockstep must not slow single-player: the only
# single-player change is one null check in Sim.enqueue.
# BASE_SHA=<sha>: compare against that commit instead (git worktree of this checkout; needs cloudtest --fetch-depth 0);
# the base side is then tagged "base". Both sides also run tools/lockstep_endhash.gd (copied into the base tree) once
# and print "LOCKSTEP ENDHASH side=<lane|base> tick=<t> hash=<h>", then "LOCKSTEP ENDHASH SAME|DIFF".
# cloudtest --committed --fetch-depth 0 --timeout 30 --setup <as below> -- "BASE_SHA=98eaa36e REPS=3 bash tools/cloud_lockstep_perf.sh"
# cloudtest --committed --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_lockstep_perf.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
REPS=${REPS:-5}
OUT=$PWD/perf_out
mkdir -p "$OUT"
$G --headless --path . --import >/dev/null 2>&1
BASE_SHA=${BASE_SHA:-}
BL=main
rm -rf ../main_src
if [ -n "$BASE_SHA" ]; then
	BL=base
	git worktree add -q ../main_src "$BASE_SHA" || { echo "LOCKSTEP FAIL: no worktree for $BASE_SHA (fetch-depth 0?)"; exit 1; }
else
	git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
fi
cp tools/lockstep_endhash.gd ../main_src/tools/lockstep_endhash.gd
(cd ../main_src && git log --oneline -1 && $G --headless --path . --import >/dev/null 2>&1)
git log --oneline -1
for side in lane $BL; do
	dir=.
	[ "$side" = "$BL" ] && dir=../main_src
	(cd "$dir" && ENDHASH_SIDE=$side $G --headless --path . -s tools/lockstep_endhash.gd 2>&1) \
		| grep -aE "^LOCKSTEP ENDHASH|SCRIPT ERROR|Parse Error" | tee -a "$OUT/endhash.log"
done
H1=$(grep -a "^LOCKSTEP ENDHASH side=lane " "$OUT/endhash.log" | tail -1 | sed -E 's/.* tick=//')
H2=$(grep -a "^LOCKSTEP ENDHASH side=$BL " "$OUT/endhash.log" | tail -1 | sed -E 's/.* tick=//')
if [ -n "$H1" ] && [ "$H1" = "$H2" ]; then echo "LOCKSTEP ENDHASH SAME"; else echo "LOCKSTEP ENDHASH DIFF"; fi
for r in $(seq 1 "$REPS"); do
	for side in lane $BL; do
		dir=.
		[ "$side" = "$BL" ] && dir=../main_src
		(cd "$dir" && COLONY_TEST_ONLY=test_perf_gate COLONY_TEST_LOCK=0 $G --headless --path . -s tests/run_tests.gd 2>&1) \
			| grep -E "^PERF ratio|passed|SCRIPT ERROR" | sed "s/^/$side r$r: /" | tee -a "$OUT/perf.log"
	done
done
python3 - "$OUT/perf.log" "$BL" <<'PY'
import re, sys, statistics
B = sys.argv[2]
v = {}
for line in open(sys.argv[1]):
    m = re.match(r"(\w+) r\d+: PERF ratio ([a-z ]+): ([0-9.]+) \(([0-9.]+) ms", line)
    if m:
        v.setdefault((m.group(2), m.group(1)), []).append((float(m.group(3)), float(m.group(4))))
for metric in sorted(set(k[0] for k in v)):
    a = v.get((metric, "lane"), []); b = v.get((metric, B), [])
    if a and b:
        ma = statistics.median(x[0] for x in a); mb = statistics.median(x[0] for x in b)
        print("PERF AB %-12s lane median ratio %.3f (%.3f ms) | %s %.3f (%.3f ms) | lane/%s %.3f | n %d/%d" % (metric,
            ma, statistics.median(x[1] for x in a), B, mb, statistics.median(x[1] for x in b), B,
            ma / mb if mb > 0 else 0.0, len(a), len(b)))
PY
