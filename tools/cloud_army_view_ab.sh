#!/usr/bin/env bash
# Lane army-view frame-cost A/B, one cloud job (cloudtest, Linux + xvfb + llvmpipe: SOFTWARE rendering, so relative only).
# Windowed 1280x720, tools/army_view_tool.gd --bench (seed 4242, SECS s, vsync off):
#   A = a clone at the lane base 8f58332c (no army view; the tool copied in), empty world (the cit bench camera path);
#   B = this lane, the same empty world (A vs B = the view's cost when there is no army: must be the same);
#   C = this lane, battle (6 squads x 12 + a wall run with gate, tower, 2 gun turrets), camera fixed at 1x;
#   D = C with the view detached (--off: army_view.main = null) -> the view's whole cost = C - D;
#   E = this lane, big (1200 units, 50 squads a side, closing), camera fixed at 0.5x;  F = E --off.
# Interleaved A..F x REPS so contention hits all alike. Judge by the "AVT TABLE" lines.
# BASE_SCENES=1 (env) adds G = battle and H = big at BASE, for a lane-vs-base view cost on the same scenes.
# cloudtest --committed --display --timeout 50 --setup "$SGL" -- "bash tools/cloud_army_view_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
REPS=${REPS:-3}
SECS=${SECS:-20}
BASE=${BASE:-8f58332c}
OUT=$PWD/avb
mkdir -p "$OUT"
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
rm -rf ../main_src
git clone -q --filter=blob:none https://github.com/Owen-Silva/project-colony.git ../main_src
(cd ../main_src && git checkout -q $BASE && git log --oneline -1)
cp tools/army_view_tool.gd ../main_src/tools/
(cd ../main_src && $G --headless --path . --import >/dev/null 2>&1)
run() {  # tag dir args...
	local t=$1 d=$2; shift 2
	(cd "$d" && $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/army_view_tool.gd --no-title -- \
		"$@" --secs=$SECS --tag=$t) 2>&1 | grep -E "AVT|SCRIPT ERROR|Parse Error" | tee -a "$OUT/all.log"
}
for rep in $(seq 1 $REPS); do
	run A ../main_src --avbench=empty
	run B . --avbench=empty
	run C . --avbench=battle
	run D . --avbench=battle --off
	run E . --avbench=big
	run F . --avbench=big --off
	if [ -n "${BASE_SCENES:-}" ]; then   # BASE_SCENES=1: also G = battle and H = big at BASE (the tool copied in)
		run G ../main_src --avbench=battle
		run H ../main_src --avbench=big
	fi
done
python3 - "$OUT/all.log" <<'PY'
import re, sys
rows = {}
for line in open(sys.argv[1]):
    m = re.search(r"AVT RESULT tag=(\w) case=(\w+) off=(\d) frames=(\d+) avg_ms=([\d.]+) p99_ms=([\d.]+) view_us=(-?[\d.]+) worst_us=(-?\d+) units=(\d+) drawn=(-?\d+) errors=(\d+)", line)
    if m:
        rows.setdefault(m.group(1), []).append(m.groups())
for t in "ABCDEFGH":
    r = rows.get(t, [])
    if not r:
        print("AVT TABLE %s: no runs" % t); continue
    n = len(r)
    f = lambda i: sum(float(x[i]) for x in r) / n
    print("AVT TABLE %s %s off=%s: runs %d avg %.2f ms  p99 %.2f ms  view %.1f us (worst %d)  units %s drawn %s  frames %d  errors %d  (avg per run: %s)" % (
        t, r[0][1], r[0][2], n, f(4), f(5), f(6), max(int(x[7]) for x in r), r[0][8], r[0][9], int(f(3)),
        sum(int(x[10]) for x in r), " ".join(x[4] for x in r)))
PY
echo "AVT done"
