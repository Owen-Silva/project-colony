#!/usr/bin/env bash
# Lane exchange-start on cloud (cloudtest, Linux, headless): does the Developed city's exchange open on every seed?
# Builds the city (tools/dev_city_bench.gd --build-only) for seeds x family counts, runs the economy up to DAYS econ
# days, prints one DCB SWEEP line each (open_day -1 = never opened) and the CITY line (missed kinds).
# cloudtest --committed --timeout 20 --artifacts "suite_out/**" --setup "<SH setup>" -- "bash tools/cloud_dev_city_sweep.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
LOG=suite_out/sweep.log
: >"$LOG"
[ -d .godot ] || bash tools/godot_import.sh "$G" . suite_out/import_sweep.log || exit 1
SEEDS=${SWEEP_SEEDS:-"1 2 3 4 5 6 7 8"}
FAMS=${SWEEP_FAMILIES:-"96 120"}
DAYS=${SWEEP_DAYS:-160}
for F in $FAMS; do
	for S in $SEEDS; do
		timeout 300 $G --headless --path . -s tools/dev_city_bench.gd -- --case=city --seed=$S --families=$F --days=$DAYS --build-only >>"$LOG" 2>&1
	done
done
grep -E "^DCB (SWEEP|CITY)" "$LOG"
echo "sweep script errors: $(grep -c "SCRIPT ERROR" "$LOG")"
grep -m 6 -A3 "SCRIPT ERROR" "$LOG"
