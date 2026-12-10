#!/usr/bin/env bash
# Lane charter-handover econ gate (cloudtest, Linux, headless): the econ harness (tools/econ_sim.gd) chartered as a
# citizens town (--cit) with the --synth stand-in, at pop 40 / 80 / 150 colonists (x ECON_SCALE 5 = 200 / 400 / 750
# citizens), policies hands_off and taylor; plus pop 80 without --cit for reference. Judge each "OK N seeds" line.
# cloudtest --committed --timeout 30 --setup "<SH>" -- "bash tools/cloud_econ_cit.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
SEEDS=${ECON_SEEDS:-1..8}
YEARS=${ECON_YEARS:-20}
$G --headless --path . --import >/dev/null 2>&1
run() {
	echo "== econ pop=$1 policy=$2 $3"
	$G --headless --path . -s tools/econ_sim.gd -- --seeds=$SEEDS --years=$YEARS --policy=$2 --pop=$1 --synth $3 --quiet 2>&1 \
		| grep -E "^CIT handover|^OK|^FAIL|refused|SCRIPT ERROR" | head -12
}
for p in 200 400 750; do
	for pol in hands_off taylor; do
		run $p $pol --cit &
	done
	wait
done
run 400 taylor ""
