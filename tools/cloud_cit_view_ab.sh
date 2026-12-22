#!/usr/bin/env bash
# Lane cit-view frame-cost A/B, one cloud job (cloudtest, Linux + xvfb + llvmpipe: SOFTWARE rendering, so relative only).
# Windowed 1280x720, tools/cit_view_bench.gd (same seed, same camera path: 2x pan then 0.5x command-mode pan, SECS s):
#   A = a fresh clone of origin/main (bench script copied in), citizens off; B = this lane, citizens off;
#   C = this lane, citizens on (the landing party); D = this lane, citizens on + migrant households (100+ citizens).
# Interleaved A B C D x REPS so contention hits all alike. Then headless CPU-only: cit_view.sync_now() and
# cit_view._process(0.016) avg usec for C and D. Judge by the "CVB TABLE" lines.
# cloudtest --committed --display --timeout 40 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_view_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
REPS=${REPS:-3}
SECS=${SECS:-20}
OUT=$PWD/cvb
mkdir -p "$OUT"
git log --oneline -1
bash tools/godot_import.sh "$G" . || exit 1
rm -rf ../main_src
git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
cp tools/cit_view_bench.gd ../main_src/tools/
(cd ../main_src && git log --oneline -1) && bash tools/godot_import.sh "$G" ../main_src || exit 1
run() {  # tag dir case
	(cd "$2" && $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/cit_view_bench.gd --no-title -- \
		--case=$3 --secs=$SECS --tag=$1) 2>&1 | grep -E "CVB|SCRIPT ERROR" | tee -a "$OUT/all.log"
}
for rep in $(seq 1 $REPS); do
	run A ../main_src off
	run B . off
	run C . on
	run D . many
done
for c in on many; do
	$G --headless --path . -s tools/cit_view_bench.gd --no-title -- --case=$c --cpu --tag=cpu 2>&1 | grep -E "CVB|SCRIPT ERROR"
done
python3 - "$OUT/all.log" <<'PY'
import re, sys
rows = {}
for line in open(sys.argv[1]):
    m = re.search(r"CVB RESULT tag=(\w) case=(\w+) frames=(\d+) avg_ms=([\d.]+) p99_ms=([\d.]+) view_us=(-?[\d.]+) citizens=(\d+)", line)
    if m:
        rows.setdefault(m.group(1), []).append((float(m.group(4)), float(m.group(5)), float(m.group(6)), int(m.group(7)), int(m.group(3))))
for t in "ABCD":
    r = rows.get(t, [])
    if not r:
        print("CVB TABLE %s: no runs" % t); continue
    n = len(r)
    print("CVB TABLE %s: runs %d avg %.2f ms  p99 %.2f ms  view %s us  citizens %d  frames %d  (avg per run: %s)" % (t, n,
        sum(x[0] for x in r) / n, sum(x[1] for x in r) / n,
        ("%.1f" % (sum(x[2] for x in r) / n)) if r[0][2] >= 0 else "n/a", r[0][3], sum(x[4] for x in r) // n,
        " ".join("%.2f" % x[0] for x in r)))
PY
echo "CVB done"
