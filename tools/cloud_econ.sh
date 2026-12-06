#!/usr/bin/env bash
# Economy on cloud (cloudtest, Linux, headless): the econ tests (CPU profile at 200 firms / 50k pop included), then
# 100-year harness runs with the --synth stand-in for every policy (seeds 1..8 by default; ECON_SEEDS / ECON_YEARS /
# ECON_POLICIES override), two policies at a time. Judge by the "N passed, M failed" line of the econ tests, the
# "PROFILE L2" line and each policy's "OK N seeds" / "FAIL k of N seeds" line (the per-seed lines carry the ranges
# after year 1). Yearly CSVs per seed and policy land in econ_out/ (artifacts).
# cloudtest --timeout 40 --artifacts "econ_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_econ.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
SEEDS=${ECON_SEEDS:-1..8}
YEARS=${ECON_YEARS:-100}
POLICIES=${ECON_POLICIES:-"hands_off taylor stimulus austerity hostile_0 hostile_1 hostile_2 hostile_3 hostile_4 hostile_5"}
mkdir -p econ_out
$G --headless --path . --import >/dev/null 2>&1
echo "== econ tests"
$G --headless --path . -s tests/run_tests.gd 2>&1 | grep -E "^(FAIL|SKIP).*econ|^FAIL|PROFILE|passed,|SCRIPT ERROR" | tail -40
echo "== harness: $YEARS years, seeds $SEEDS, --synth, hourly invariant checks on"
run() {
	$G --headless --path . -s tools/econ_sim.gd -- --seeds=$SEEDS --years=$YEARS --pop=2000 --synth --policy=$1 --quiet \
		--out=econ_out >econ_out/run_$1.log 2>&1
}
set -- $POLICIES
while [ $# -gt 0 ]; do
	run "$1" &
	if [ $# -gt 1 ]; then run "$2" & fi
	wait
	for P in "$1" ${2:-}; do
		echo "== $P"
		grep -E "^seed=[0-9]+ years|^OK|^FAIL|SCRIPT ERROR" econ_out/run_$P.log | sed -E 's/ L2 .*//' | cut -c1-230
	done
	shift; [ $# -gt 0 ] && shift
done
