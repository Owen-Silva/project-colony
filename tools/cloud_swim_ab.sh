#!/usr/bin/env bash
# Swim lane perf A/B, one cloud job (cloudtest, Linux + xvfb + llvmpipe: SOFTWARE rendering, relative numbers only).
# A = a clone at BASE (default f6727196, the lane base, its own tools/army_view_tool.gd), B = this tree. Interleaved:
#   army view bench (tools/army_view_tool.gd --avbench=empty|battle|big, 1280x720, SECS s) x REPS, then
#   the seed-77 game bench (--bench=40: sim tick avg / worst ms) x SIMREPS.
# Judge by the "SWAB TABLE" and "SWAB SIM" lines.
# cloudtest --committed --display --timeout 60 --setup "$SGL" -- "bash tools/cloud_swim_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
REPS=${REPS:-3}
SIMREPS=${SIMREPS:-2}
SECS=${SECS:-20}
BASE=${BASE:-f6727196}
OUT=$PWD/avb
mkdir -p "$OUT"
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
rm -rf ../base_src
git clone -q --filter=blob:none https://github.com/Owen-Silva/project-colony.git ../base_src
(cd ../base_src && git checkout -q $BASE && git log --oneline -1)
(cd ../base_src && $G --headless --path . --import >/dev/null 2>&1)
run() {  # tag dir args...
	local t=$1 d=$2; shift 2
	(cd "$d" && $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/army_view_tool.gd --no-title -- \
		"$@" --secs=$SECS --tag=$t) 2>&1 | grep -E "AVT|SCRIPT ERROR|Parse Error" | tee -a "$OUT/all.log" | grep -E "RESULT|ERROR|Error"
}
for rep in $(seq 1 $REPS); do
	for c in empty battle big; do
		run A_$c ../base_src --avbench=$c
		run B_$c . --avbench=$c
	done
done
python3 - "$OUT/all.log" <<'PY'
import re, sys
rows = {}
for line in open(sys.argv[1]):
    m = re.search(r"AVT RESULT tag=(\w+) case=(\w+) off=(\d) frames=(\d+) avg_ms=([\d.]+) p99_ms=([\d.]+) view_us=(-?[\d.]+) worst_us=(-?\d+) units=(\d+) drawn=(-?\d+) errors=(\d+)", line)
    if m:
        rows.setdefault(m.group(1), []).append(m.groups())
for c in ["empty", "battle", "big"]:
    for t in ["A_" + c, "B_" + c]:
        r = rows.get(t, [])
        if not r:
            print("SWAB TABLE %s: no runs" % t); continue
        n = len(r)
        f = lambda i: sum(float(x[i]) for x in r) / n
        print("SWAB TABLE %s: runs %d avg %.2f ms  p99 %.2f ms  view %.1f us (worst %d)  units %s drawn %s  frames %d  errors %d  (avg per run: %s)" % (
            t, n, f(4), f(5), f(6), max(int(x[7]) for x in r), r[0][8], r[0][9], int(f(3)),
            sum(int(x[10]) for x in r), " ".join(x[4] for x in r)))
PY
for i in $(seq 1 $SIMREPS); do
	for side in A B; do
		d=.; [ $side = A ] && d=../base_src
		(cd $d && $G --path . --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 2>&1) \
			| grep -E "BENCH (result|colony)|SCRIPT ERROR" | head -6 | sed "s/^/SWAB SIM $side run$i: /"
	done
done
echo "SWAB done"
