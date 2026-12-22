#!/usr/bin/env bash
# Citizens phase 1 (lane cit1), flag OFF against main in one job: tools/perf5_bench.gd (the balance player, Chill,
# MINUTES game minutes, REPS runs per seed) on SEEDS for base = a fresh clone of origin/main and lane = this tree, run
# side by side (same contention). Judge: "CIT AB hash equal n/N" (end and quarter state hashes, base vs lane: flag off
# is byte-identical) and the per-side mean / p99 / worst Sim.step usec ("CIT AB cost").
# cloudtest --committed --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-6}
REPS=${REPS:-2}
MIN=${MINUTES:-30}
OUT=$PWD/cit_ab
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . || exit 1
git log --oneline -1
rm -rf ../main_src
if [ -n "${BASE:-}" ]; then   # BASE=<commit>: compare against that commit instead of main's head
  git clone -q https://github.com/Owen-Silva/project-colony.git ../main_src && (cd ../main_src && git checkout -q "$BASE")
else
  git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
fi
(cd ../main_src && git log --oneline -1) && bash tools/godot_import.sh "$G" ../main_src || exit 1
for side in base lane; do
	dir=.
	[ "$side" = "base" ] && dir=../main_src
	(cd "$dir" && PERF5_TAG=$side $G --headless --path . -s tools/perf5_bench.gd -- --seeds="$SEEDS" --reps="$REPS" \
		--minutes="$MIN") >"$OUT/$side.log" 2>&1 &
done
wait
grep -h -E "SCRIPT ERROR" "$OUT"/*.log | head -5
grep -h -E "^P5 seed" "$OUT"/*.log
python3 - "$OUT" <<'PY'
import re, sys, os
out = sys.argv[1]
runs = {}
for side in ("base", "lane"):
    for line in open(os.path.join(out, side + ".log")):
        m = re.match(r"P5 run tag=(\w+) seed=(\d+) rep=(\d+) worst=(\d+) t=\d+ p99=(\d+) p999=\d+ mean=([\d.]+) hash=(-?\d+) q=(\[.*?\])", line)
        if m:
            runs.setdefault(side, []).append((int(m.group(2)), int(m.group(3)), int(m.group(4)), int(m.group(5)), float(m.group(6)), m.group(7), m.group(8)))
b = {(r[0], r[1]): r for r in runs.get("base", [])}
l = {(r[0], r[1]): r for r in runs.get("lane", [])}
keys = sorted(set(b) & set(l))
eq = sum(1 for k in keys if b[k][5] == l[k][5] and b[k][6] == l[k][6])
print("CIT AB hash equal %d/%d (end + quarter state hashes, base vs lane, flag off)" % (eq, len(keys)))
for side, d in (("base", b), ("lane", l)):
    rs = [d[k] for k in keys]
    if rs:
        print("CIT AB cost %s: mean %.2f us, p99 %.0f us, worst %.0f us (avg over %d runs)" % (side,
            sum(r[4] for r in rs) / len(rs), sum(r[3] for r in rs) / len(rs), sum(r[2] for r in rs) / len(rs), len(rs)))
PY
echo "CIT AB done"
