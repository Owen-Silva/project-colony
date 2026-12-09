#!/usr/bin/env bash
# Citizens CPU profile on cloud (lane cit-perf): tools/citizens_sim.gd on the stub colony (phase 0: worst citizens.step
# tick and the worst-tick list; STUB_REPS runs of seed 1, 60 game min) and on the real Sim (--fixture=real: seeds
# SEEDS, MINUTES game min, citizens on, then off) one after another (no parallel jobs: timings stay clean). Judge by
# the "CITSIM cpu" / "CITSIM worst" lines and the "CITPROF ... col=" table rows (mean / p99 / worst usec per part).
# cloudtest --committed --timeout 40 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_prof.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-3}
MIN=${MINUTES:-30}
STUB_REPS=${STUB_REPS:-2}
OFF=${OFF:-1}
mkdir -p cit_prof
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
for r in $(seq 1 "$STUB_REPS"); do
	$G --headless --path . -s tools/citizens_sim.gd -- --seed=1 --minutes=60 --top=8 >cit_prof/stub$r.log 2>&1
	echo "== stub rep $r"
	grep -E "SCRIPT ERROR|CITSIM (cpu|worst|bench|result|replay|hash)" cit_prof/stub$r.log | cut -c1-300
done
$G --headless --path . -s tools/citizens_sim.gd -- --fixture=real --seeds="$SEEDS" --minutes="$MIN" --cit=1 --top=${TOP:-8} --probe=${PROBE:-1} >cit_prof/on.log 2>&1
echo "== real, citizens on"
grep -E "SCRIPT ERROR|^CITPROF" cit_prof/on.log | cut -c1-420
if [ "$OFF" = "1" ]; then
	$G --headless --path . -s tools/citizens_sim.gd -- --fixture=real --seeds="$SEEDS" --minutes="$MIN" --cit=0 --top=3 >cit_prof/off.log 2>&1
	echo "== real, citizens off"
	grep -E "SCRIPT ERROR|^CITPROF" cit_prof/off.log | cut -c1-420
fi
if [ "${VERIFY:-0}" = "1" ]; then
	$G --headless --path . -s tools/citizens_sim.gd -- --fixture=real --seeds="$SEEDS" --minutes="$MIN" --cit=1 --verify=1 >cit_prof/verify.log 2>&1
	echo "== real, citizens on, Colony.reach_verify"
	grep -E "SCRIPT ERROR|^CITPROF|stale answer" cit_prof/verify.log | sort | uniq -c | sort -rn | head -20 | cut -c1-300
fi
echo "CITPROF done"
