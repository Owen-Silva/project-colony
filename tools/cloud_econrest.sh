#!/usr/bin/env bash
# Economy L3-L7 on cloud (cloudtest, Linux, headless): the per-module CPU profile at 200 firms / 50k pop
# (tools/econ_prof_rest.gd), then the official harness (tools/econ_sim.gd, no --synth, --firms=0: every module live, the
# private economy grows from zero firms) AND the L3-L7 harness (tools/econ_rest_sim.gd) for YEARS x SEEDS per policy,
# NP policies in parallel. Judge by the "PROF" lines, econ_sim's per-seed lines + "OK/FAIL N seeds", econ_rest_sim's
# per-seed summaries + "REST OK/FAIL", and "script errors: N". Logs + CSVs land in econ_out/ (artifacts).
# Env: YEARS (100), SEEDS (1..4), POLICIES (hands_off taylor hostile_0..hostile_5), NP (4), PROF (1), SIM (1), REST (1),
# DIAG (0; N > 0 = econ_rest_sim --diag=N: a state dump every N years, kept in econ_out/rest_<policy>.log),
# WORKS (1: econ_rest_sim's works layer on every policy: the town uses building materials, keeps reserves of them and
# posts a public-works build contract each quarter, so contracts are tendered, bid, awarded and delivered; 0 = off).
# cloudtest --timeout 120 --artifacts "econ_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_econrest.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
YEARS=${YEARS:-100}
SEEDS=${SEEDS:-1..4}
POLICIES=${POLICIES:-"hands_off taylor hostile_0 hostile_1 hostile_2 hostile_3 hostile_4 hostile_5"}
NP=${NP:-4}
mkdir -p econ_out
$G --headless --path . --import >econ_out/import.log 2>&1
echo "cpus: $(nproc)"
if [ "${PROF:-1}" = "1" ]; then
	echo "== profile per module (200 active firms, 50k pop, 1 warm year, 2 timed years)"
	$G --headless --path . -s tools/econ_prof_rest.gd -- --pop=50000 --firms=200 --warm=288 --hours=576 >econ_out/prof.log 2>&1
	grep -E "^PROF" econ_out/prof.log
	echo "profile script errors: $(grep -c 'SCRIPT ERROR' econ_out/prof.log)"
fi
run_policy() {
	local P=$1
	if [ "${SIM:-1}" = "1" ]; then
		$G --headless --path . -s tools/econ_sim.gd -- --seeds=$SEEDS --years=$YEARS --pop=2000 --firms=0 --policy=$P --quiet --out=econ_out >econ_out/sim_$P.log 2>&1
	fi
	if [ "${REST:-1}" = "1" ]; then
		$G --headless --path . -s tools/econ_rest_sim.gd -- --seeds=$SEEDS --years=$YEARS --pop=2000 --policy=$P --quiet --diag=${DIAG:-0} --works=${WORKS:-1} --out=econ_out >econ_out/rest_$P.log 2>&1
	fi
}
echo "== harness: $YEARS years, seeds $SEEDS, policies: $POLICIES"
T0=$(date +%s)
for P in $POLICIES; do
	run_policy "$P" &
	while [ "$(jobs -rp | wc -l)" -ge "$NP" ]; do sleep 2; done
done
wait
echo "harness wall seconds: $(( $(date +%s) - T0 ))"
for P in $POLICIES; do
	echo "-- $P"
	[ -f econ_out/sim_$P.log ] && grep -E "^seed=[0-9]+ years=|^(OK|FAIL) " econ_out/sim_$P.log | cut -c1-400
	[ -f econ_out/rest_$P.log ] && grep -E "^seed=|^REST " econ_out/rest_$P.log | cut -c1-600
	[ -f econ_out/rest_$P.log ] && grep -m3 "SCRIPT ERROR" -A2 econ_out/rest_$P.log | cut -c1-300
done
echo "script errors: $(cat econ_out/*.log | grep -c 'SCRIPT ERROR')"
