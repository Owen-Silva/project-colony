#!/usr/bin/env bash
# Lane cit-sbx: sandbox worlds, citizens flag OFF, against main in one job, plus the citizens Developed town's cost.
# Phase 1 (side by side, same contention): tools/sbx_ab.gd --cit=0 for the Developed town and the Empty start on SEEDS,
# MINUTES game minutes, base = a fresh clone of origin/main (the tool copied in: it uses only main's API with --cit=0)
# and lane = this tree. Judge: "SBX AB hash equal n/N" (end + quarter hashes and the tick-0 hash, base vs lane).
# Phase 2 (side by side): lane flag-off town vs lane citizens town (--cit=1 --charter=1): "SBX COST" per side
# (Sim.step mean / p99 / worst usec, averaged over seeds) and the citizens town lines (households, ledger, charter probe).
# cloudtest --committed --timeout 40 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_sbx_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-4}
MIN=${MINUTES:-5}
OUT=$PWD/sbx_ab
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . || exit 1
git log --oneline -1
rm -rf ../main_src
git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
cp tools/sbx_ab.gd ../main_src/tools/sbx_ab.gd
(cd ../main_src && git log --oneline -1) && bash tools/godot_import.sh "$G" ../main_src || exit 1
for start in town empty; do
	for side in base lane; do
		dir=.
		[ "$side" = "base" ] && dir=../main_src
		(cd "$dir" && $G --headless --path . -s tools/sbx_ab.gd -- --seeds="$SEEDS" --minutes="$MIN" --cit=0 \
			--start=$start --tag=$side) >"$OUT/$side.$start.log" 2>&1 &
	done
	wait
done
$G --headless --path . -s tools/sbx_ab.gd -- --seeds="$SEEDS" --minutes="$MIN" --cit=0 --tag=off >"$OUT/cost.off.log" 2>&1 &
$G --headless --path . -s tools/sbx_ab.gd -- --seeds="$SEEDS" --minutes="$MIN" --cit=1 --charter=1 --tag=cit >"$OUT/cost.cit.log" 2>&1 &
wait
grep -h -E "SCRIPT ERROR" "$OUT"/*.log | head -5
grep -h -E "^SBX (run|town|cit|charter)" "$OUT"/*.log | cut -c1-400
python3 - "$OUT" <<'PY'
import re, sys, os
out = sys.argv[1]
def runs(name):
    d = {}
    p = os.path.join(out, name)
    if not os.path.exists(p):
        return d
    for line in open(p):
        m = re.match(r"SBX run tag=(\w+) seed=(\d+) start=(\w+) cit=(\d) build_ms=[\d.]+ mean=([\d.]+) p99=(\d+) worst=(\d+) hash=(-?\d+) q=\[(.*?)\]", line)
        if m:
            d[(int(m.group(2)), m.group(3))] = (float(m.group(5)), int(m.group(6)), int(m.group(7)), m.group(8), m.group(9))
    return d
eq = tot = 0
for start in ("town", "empty"):
    b, l = runs("base.%s.log" % start), runs("lane.%s.log" % start)
    for k in sorted(set(b) & set(l)):
        tot += 1
        same = b[k][3] == l[k][3] and b[k][4] == l[k][4]
        eq += same
        if not same:
            print("SBX AB DIFF seed=%d start=%s base=%s/%s lane=%s/%s" % (k[0], k[1], b[k][3], b[k][4], l[k][3], l[k][4]))
print("SBX AB hash equal %d/%d (tick-0 + quarter + end state hashes, base vs lane, flag off, town + empty)" % (eq, tot))
for name in ("cost.off.log", "cost.cit.log"):
    rs = list(runs(name).values())
    if rs:
        print("SBX COST %s: mean %.1f us, p99 %.0f us, worst %.0f us (avg over %d seeds)" % (name[5:8],
            sum(r[0] for r in rs) / len(rs), sum(r[1] for r in rs) / len(rs), sum(r[2] for r in rs) / len(rs), len(rs)))
PY
echo "SBX AB done"
