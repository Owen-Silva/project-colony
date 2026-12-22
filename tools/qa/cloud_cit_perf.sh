#!/usr/bin/env bash
# v0.2.1 citizens perf (lane v021-citperf), cloud only (never run Godot on the laptop): ONE world at a time (alone on
# the runner), jobs on and off, each seed, then REPEAT more runs of the same worlds (determinism: a real spike recurs
# at the same day / tick of day; scheduler noise does not).
#   cloudtest --committed --timeout 50 --setup "<unzip + godot>" --artifacts "perf_out/**" -- "bash tools/qa/cloud_cit_perf.sh"
# Env: PERF_SEEDS (1 7 11), PERF_DAYS (60), PERF_REPEAT (7: seeds run a second time), PERF_WORST (10).
# Ends with PERF lines per run (SUMMARY + WORST + OVER) and "CIT_PERF DONE n=<runs>".
set -u
SEEDS=${PERF_SEEDS:-"1 7 11"}
DAYS=${PERF_DAYS:-60}
REPEAT=${PERF_REPEAT:-""}
WORST=${PERF_WORST:-10}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
[ -x "$G" ] || { echo "godot binary missing: $G"; echo "CIT_PERF FAIL"; exit 1; }
OUT=perf_out
mkdir -p "$OUT"
echo "cpus=$(nproc) seeds=[$SEEDS] days=$DAYS repeat=[$REPEAT] lane: $(git log --oneline -1 | cut -c1-100)"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
# fail fast on a script error (a broken script hangs each world to its timeout): the errors with their "at:" lines
if grep -q "SCRIPT ERROR" "$OUT/import.log"; then
	grep -A2 "SCRIPT ERROR" "$OUT/import.log" | head -30
	echo "CIT_PERF FAIL script errors at import"
	exit 1
fi
timeout 300 "$G" --headless --path . -s tools/cit_jobs_measure.gd -- --seed=1 --days=1 --jobs=1 --check=0 >"$OUT/probe.log" 2>&1
if grep -q "SCRIPT ERROR" "$OUT/probe.log" || ! grep -q "CITJOBS SUMMARY" "$OUT/probe.log"; then
	grep -A2 "SCRIPT ERROR" "$OUT/probe.log" | head -30
	tail -5 "$OUT/probe.log"
	echo "CIT_PERF FAIL probe world"
	exit 1
fi
N=0
one() {
	local tag=$1
	shift
	timeout 900 "$G" --headless --path . -s tools/cit_jobs_measure.gd -- "$@" --check=0 --worst=$WORST >"$OUT/$tag.log" 2>&1
	N=$((N + 1))
	echo "== $tag"
	grep -m3 -A1 "SCRIPT ERROR\|Parse Error" "$OUT/$tag.log"
	grep "CITJOBS SUMMARY" "$OUT/$tag.log" | grep -o "cm_mean_ms=[^ ]* cm_p99_ms=[^ ]* cm_worst_ms=[^ ]* step_mean_ms=[^ ]*.*hash=[^ ]*" | sed 's/ budget_mean.*wall_s/ wall_s/'
	grep "CITJOBS WORST\|CITJOBS OVER\|CITJOBS PROF" "$OUT/$tag.log" | cut -c1-600
}
for sd in $SEEDS; do
	one "on_s$sd" --seed=$sd --days=$DAYS --jobs=1
	one "off_s$sd" --seed=$sd --days=$DAYS --jobs=0
done
for sd in $REPEAT; do
	one "on_s${sd}_r2" --seed=$sd --days=$DAYS --jobs=1
	one "off_s${sd}_r2" --seed=$sd --days=$DAYS --jobs=0
done
echo "CIT_PERF DONE n=$N"
