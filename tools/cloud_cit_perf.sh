#!/usr/bin/env bash
# Citizens-ON N=1 sim tick A/B (lane cit-perf-0110, 2026-12-10). The perf gate's sim tick runs with citizens off; new
# worlds in the real game start with citizens on. This runs tools/perf/cit_tick_bench.gd (fresh seed-77 Chill world,
# citizens on; an "early" and a "mid" window, each as a ratio to the gate's calibration loop) REPS times per point,
# interleaved and rotated on one runner. Points: "lane" (this tree) plus each commit in POINTS, checked out from a full
# clone of the public repo, the bench copied in unchanged. The first POINTS entry is the baseline for the AB ratio.
# Prints every CITBENCH line tagged with its point and rep, then medians, spread and ratio to the baseline.
#   POINTS  commits to compare with the lane (default: main v0.1.9 3a6e250b)    REPS  default 9
#   ARGS    extra bench args (default "--warm=600 --early=3000 --mid=9000 --cit=on")
# cloudtest --committed --timeout 25 --setup "$SH" -- "bash tools/cloud_cit_perf.sh"
# cloudtest --committed --timeout 25 --setup "$SH" -- "POINTS='3a6e250b 0c712e45 7c53ebe6' bash tools/cloud_cit_perf.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
REPS=${REPS:-9}
POINTS=${POINTS:-3a6e250b}
ARGS=${ARGS:---warm=600 --early=3000 --mid=9000 --cit=on}
OUT=$PWD/perf_out
mkdir -p "$OUT"
: > "$OUT/cit.log"
LANE=$PWD
BENCH=$LANE/tools/perf/cit_tick_bench.gd
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
rm -rf ../cit_full
git clone -q https://github.com/Owen-Silva/project-colony.git ../cit_full
declare -A DIR
DIR[lane]=$LANE
ORDER=""
for p in $POINTS; do
	d=$(cd .. && pwd)/cit_w_$p
	rm -rf "$d"
	git -C ../cit_full worktree add -q --detach "$d" "$p" || { echo "CITPERF no commit $p"; continue; }
	mkdir -p "$d/tools/perf" && cp "$BENCH" "$d/tools/perf/cit_tick_bench.gd"
	(cd "$d" && git log --oneline -1 && $G --headless --path . --import >/dev/null 2>&1)
	DIR[$p]=$d
	ORDER="$ORDER $p"
done
ORDER="$ORDER lane"
pts=($ORDER)
np=${#pts[@]}
for r in $(seq 1 "$REPS"); do
	for k in $(seq 0 $((np - 1))); do
		p=${pts[$(( (k + r) % np ))]}
		(cd "${DIR[$p]}" && $G --headless --path . -s tools/perf/cit_tick_bench.gd -- $ARGS 2>&1) \
			| grep -E "^CITBENCH|^CITPROF|^CITSTEP|^CITPLAN|SCRIPT ERROR|ERROR" | sed "s/^/$p r$r: /" | tee -a "$OUT/cit.log"
	done
done
python3 - "$OUT/cit.log" "${pts[0]}" <<'PY'
import re, sys, statistics
base = sys.argv[2]
v, census, order = {}, {}, []
for line in open(sys.argv[1]):
    m = re.match(r"(\S+) r\d+: CITBENCH (\w+) avg_ms=([0-9.]+) ratio=([0-9.]+)", line)
    if m:
        p = m.group(1)
        if p not in order: order.append(p)
        v.setdefault((p, m.group(2)), []).append((float(m.group(4)), float(m.group(3))))
    m = re.match(r"(\S+) r\d+: CITBENCH census (.*)", line)
    if m:
        census.setdefault(m.group(1), set()).add(m.group(2))
for w in ("early", "mid"):
    b = v.get((base, w))
    if not b: continue
    bm = statistics.median(x[0] for x in b)
    for p in order:
        a = v.get((p, w), [])
        if not a: continue
        r = [x[0] for x in a]; ms = [x[1] for x in a]
        med = statistics.median(r)
        print("CITPERF AB %-5s %-9s median ratio %.5f (%.4f ms) spread %.5f..%.5f (%.4f..%.4f ms) n %d | vs %s %.3f" % (
            w, p, med, statistics.median(ms), min(r), max(r), min(ms), max(ms), len(a), base, med / bm))
for p in order:
    print("CITPERF census %-9s %s" % (p, " / ".join(sorted(census.get(p, ["none"])))))
prof = {}
for line in open(sys.argv[1]):
    m = re.match(r"(\S+) r\d+: CITPROF (\w+) sim=(\S+) colony=(\S+) cit=(\S+) total_us=([0-9.]+)", line)
    if m:
        row = [float(x) for x in (m.group(3) + "," + m.group(4) + "," + m.group(5)).split(",")] + [float(m.group(6))]
        prof.setdefault((m.group(1), m.group(2)), []).append(row)
for (p, w), rows in sorted(prof.items(), key=lambda kv: (kv[0][1], order.index(kv[0][0]) if kv[0][0] in order else 99)):
    med = [statistics.median(r[k] for r in rows) for k in range(len(rows[0]))]
    print("CITPROF median %-5s %-9s sim=%s | colony=%s | cit=%s | total %.2f us n %d" % (w, p,
        ",".join("%.1f" % x for x in med[0:7]), ",".join("%.1f" % x for x in med[7:11]),
        ",".join("%.1f" % x for x in med[11:16]), med[16], len(rows)))
cs = {}
for line in open(sys.argv[1]):
    m = re.match(r"(\S+) r\d+: (CITSTEP|CITPLAN) (\w+) (.*)", line)
    if m:
        cs.setdefault((m.group(2), m.group(1), m.group(3)), []).append(dict((kv.split("=")[0], float(kv.split("=")[1])) for kv in m.group(4).split()))
for (tag, p, w), rows in sorted(cs.items()):
    print("%s median %-5s %-9s %s n %d" % (tag, w, p, " ".join("%s=%.2f" % (k, statistics.median(r[k] for r in rows)) for k in rows[0]), len(rows)))
PY
