#!/usr/bin/env bash
# Lane space-w0: 1, 2 and 6 Sims stepped in turn in one process (tools/two_worlds_bench.gd), base vs head on ONE runner.
# BASE_SHA is checked out in a side worktree and gets this commit's bench scripts. TW_RUNS (default 3) rounds, each
# base / head at every size of TW_NS (default "1 2 6"), every run its own process. TW_PROF=1 adds one profiled run per
# size on head. Prints the TW lines, then one "TWT" line per side and size: median avg us of the runs and its ratio to one
# Sim (targets on head: two <= 2.3, six <= 7), then every end hash (one distinct hash = nothing changed) and
# "script errors: N".
# cloudtest --committed --fetch-depth 0 --timeout 60 --setup "<godot setup>" -- "BASE_SHA=<sha> bash tools/cloud_two_worlds_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
: "${BASE_SHA:?BASE_SHA=<sha>}"
git worktree add -q /tmp/base "$BASE_SHA" 2>&1 | tail -2
cp tools/bigtown_bench.gd tools/two_worlds_bench.gd /tmp/base/tools/
$G --headless --path . --import >/dev/null 2>&1
$G --headless --path /tmp/base --import >/dev/null 2>&1
LOG=/tmp/tw.log
: >$LOG
for i in $(seq 1 "${TW_RUNS:-3}"); do
	for n in ${TW_NS:-1 2 6}; do
		for side in base head; do
			P=.; [ "$side" = base ] && P=/tmp/base
			echo "AB side=$side sims=$n run=$i" | tee -a $LOG
			TW_SIMS=$n TW_PROF=0 $G --headless --path $P -s tools/two_worlds_bench.gd 2>&1 | grep -E "^TW |SCRIPT ERROR|Parse Error" | tee -a $LOG
		done
	done
done
if [ "${TW_PROF:-0}" = 1 ]; then
	for n in ${TW_NS:-1 2 6}; do
		echo "PROF side=head sims=$n"
		TW_SIMS=$n TW_PROF=1 $G --headless --path . -s tools/two_worlds_bench.gd 2>&1 | grep -E "^TW (round|path|prof)|SCRIPT ERROR"
	done
fi
python3 - $LOG <<'PY'
import re, statistics, sys
side = None; runs = {}; ends = {}
for l in open(sys.argv[1]):
    m = re.match(r"AB side=(\w+) sims=(\d+)", l)
    if m: side = m[1]; continue
    m = re.match(r"TW round sims=(\d+) n=\d+ avg_us=(\d+)", l)
    if m: runs.setdefault((side, int(m[1])), []).append(int(m[2]))
    m = re.match(r"TW end sims=\d+ (tick=\d+ same=\d) hash=(-?\d+)", l)
    if m: ends.setdefault(m[1] + " hash=" + m[2], set()).add(side)
for (sd, n), v in sorted(runs.items()):
    one = statistics.median(runs.get((sd, 1), [0])) or 1
    md = statistics.median(v)
    print(f"TWT side={sd} sims={n} median_avg_us={md:.0f} runs={v} ratio={md / one:.2f}")
for k, s in ends.items():
    print("TWT end", k, "sides=" + ",".join(sorted(s)))
print("TWT distinct_ends=%d" % len(ends))
PY
echo "script errors: $(grep -c 'SCRIPT ERROR' $LOG)"
