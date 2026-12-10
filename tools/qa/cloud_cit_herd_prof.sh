#!/usr/bin/env bash
# Lane cit-idle-perf (2026-12-10): profile the "sim tick cit" perf gate world (tools/qa/cit_herd_prof.gd) on BASE and on
# this tree ("lane"), plain timing REPS times alternating, then one wrapped-profile pass per side: each side gets a
# second throwaway worktree whose sim files are wrapped by tools/qa/prof_wrap.py (per-function inclusive usec).
#   BASE  base commit (default 75c19c66)   LANE_SHA  optional: lane side at this commit instead of this tree
#   REPS  plain reps (default 5)           WRAP_MIN  min body lines for a wrapped function (default 4)
# cloudtest --committed --timeout 40 --setup "<godot 4.7.2 setup>" -- bash tools/qa/cloud_cit_herd_prof.sh
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-75c19c66}
LANE_SHA=${LANE_SHA:-}
REPS=${REPS:-5}
WRAP_MIN=${WRAP_MIN:-4}
ARGS=${ARGS:---warm=600 --win=600 --wins=3}
OUT=$PWD/herdprof_out
mkdir -p "$OUT"
TOOLS="tools/qa/cit_herd_prof.gd tools/qa/profd.gd tools/qa/prof_wrap.py"
WRAP_FILES="sim/citizens/choices.gd sim/citizens/citizens.gd sim/citizens/host_colony.gd sim/citizens/planner.gd
 sim/citizens/households.gd sim/citizens/land.gd sim/citizens/barter.gd sim/citizens/gov.gd sim/colony.gd sim/hauling.gd
 sim/orders.gd sim/pathfind.gd sim/sim.gd sim/families.gd sim/industry.gd"
echo "lane tree: $(git log --oneline -1 | cut -c1-120)"
nproc
rm -rf ../hp_full
git clone -q https://github.com/Owen-Silva/project-colony.git ../hp_full
mk() {   # mk <dir name> <sha or ""> <wrap 0|1>
	local d
	d=$(cd .. && pwd)/hp_$1
	rm -rf "$d"
	if [ -n "$2" ]; then
		git -C ../hp_full worktree add -q --detach "$d" "$2" || { echo "HPROF no commit $2" >&2; return 1; }
	else
		git -C ../hp_full worktree add -q --detach "$d" "$(git rev-parse HEAD)" 2>/dev/null || { mkdir -p "$d" && git archive HEAD | tar -x -C "$d"; }
	fi
	mkdir -p "$d/tools/qa"
	for f in $TOOLS; do cp "$f" "$d/$f"; done
	if [ "$3" = "1" ]; then
		(cd "$d" && python3 tools/qa/prof_wrap.py "$WRAP_MIN" $WRAP_FILES) >&2
	fi
	(cd "$d" && $G --headless --path . --import >"$OUT/import_$1.log" 2>&1)
	grep -E "SCRIPT ERROR|Parse Error|ERROR:" "$OUT/import_$1.log" | head -5 >&2
	echo "$d"
}
declare -A DIR
DIR[base]=$(mk base "$BASE" 0) || exit 1
DIR[base_w]=$(mk base_w "$BASE" 1) || exit 1
if [ -n "$LANE_SHA" ]; then
	DIR[lane]=$(mk lane "$LANE_SHA" 0) || exit 1
	DIR[lane_w]=$(mk lane_w "$LANE_SHA" 1) || exit 1
else
	$G --headless --path . --import >"$OUT/import_lane.log" 2>&1
	DIR[lane]=$PWD
	DIR[lane_w]=$(mk lane_w "" 1) || exit 1
fi
for s in base lane; do echo "$s: $(git -C "${DIR[$s]}" log --oneline -1 2>/dev/null | cut -c1-100)"; done
run() {   # run <side key> <mode>
	(cd "${DIR[$1]}" && $G --headless --path . -s tools/qa/cit_herd_prof.gd -- --mode="$2" $ARGS 2>&1) \
		| tee "$OUT/$1_$2_$3.log" | grep -E "^H(PLAIN|PROF|STEP|PLAN|FN|CENSUS)|SCRIPT ERROR" | sed "s/^/$1 $3: /"
}
for r in $(seq 1 "$REPS"); do
	run lane plain "r$r"
	run base plain "r$r"
done | tee "$OUT/plain.log"
run base_w prof p1
run lane_w prof p1
python3 - "$OUT/plain.log" <<'PY'
import re, sys, statistics
v = {}
for line in open(sys.argv[1]):
    m = re.match(r"(\w+) r\d+: HPLAIN (w\d) us=([0-9.]+) ratio=([0-9.]+)", line)
    if m:
        v.setdefault((m.group(2), m.group(1)), []).append((float(m.group(3)), float(m.group(4))))
for w in sorted(set(k[0] for k in v)):
    a = v.get((w, "lane"), []); b = v.get((w, "base"), [])
    if a and b:
        ma = statistics.median(x[1] for x in a); mb = statistics.median(x[1] for x in b)
        print("HAB %s lane ratio %.5f (%.2f us) | base %.5f (%.2f us) | lane/base %.3f | n %d/%d" % (w, ma,
            statistics.median(x[0] for x in a), mb, statistics.median(x[0] for x in b), ma / mb, len(a), len(b)))
# best-of-windows per rep, as the gate does
best = {}
for line in open(sys.argv[1]):
    m = re.match(r"(\w+) (r\d+): HPLAIN (w\d) us=([0-9.]+) ratio=([0-9.]+)", line)
    if m:
        k = (m.group(1), m.group(2))
        best[k] = min(best.get(k, 9e9), float(m.group(5)))
for side in ("lane", "base"):
    xs = [v2 for (s, r), v2 in best.items() if s == side]
    if xs:
        print("HAB best-of-windows %s median %.5f n %d" % (side, statistics.median(xs), len(xs)))
PY
echo "HPROF done"
