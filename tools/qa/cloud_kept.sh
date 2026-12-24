#!/usr/bin/env bash
# Lane late-fast: the answers sim/colony.gd keeps until a building changes are always the fresh ones. One cloud run:
#   1. tests/test_kept_answers.gd, test_kept_writers.gd, test_levels_b2.gd, test_look_pure.gd and the test files round the changed functions (ALSO)
#   2. tools/kept_long.gd: DAYS game days per seed in SEEDS, every kept answer worked out twice, with building, upgrades,
#      demolition, fire and a siege
#   3. PARTS with "suite": the whole test suite with the check on; prints every KEPT WRONG line (a test that writes
#      b.done by hand shows up here as well as a missed writer: read them)
# Ends with "KEPT SUMMARY: ...". Needs Godot in the tree (the cloudtest --setup of tools/qa/cloud_look_pure.sh).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
DAYS=${DAYS:-3}
FAMILIES=${FAMILIES:-60}
SEEDS=${SEEDS:-4242 7}
PARTS=${PARTS:-tests long}
ALSO=${ALSO-test_fix_1222 test_cit_idle4 test_hauling test_nostore test_orders test_families test_automation test_levels_sim test_bridges test_army_wire_d5}
ERR="SCRIPT ERROR|Parse Error|Error calling method"
OUT=$PWD/kept_out
mkdir -p "$OUT"
nproc
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
want() { case " $PARTS " in *" $1 "*) return 0 ;; esac; return 1; }
bad=0
if want long; then
	for sd in $SEEDS; do
		"$G" --headless --path . -s tools/kept_long.gd -- --days="$DAYS" --families="$FAMILIES" --seed="$sd" >"$OUT/long_$sd.log" 2>&1 &
	done
fi
if want tests; then
	for f in test_kept_answers test_kept_writers test_levels_b2 test_look_pure $ALSO; do
		[ -f "tests/$f.gd" ] || { echo "no tests/$f.gd"; continue; }
		"$G" --headless --path . -s tools/run_test_file.gd -- "tests/$f.gd" >"$OUT/$f.log" 2>&1
		e=$(grep -acE "$ERR" "$OUT/$f.log")
		line=$(grep -aE "^[0-9]+ passed, " "$OUT/$f.log" | tail -1)
		echo "== $f: ${line:-no summary}, script errors $e"
		grep -aE "^FAIL|^  \[|^KEPT short" "$OUT/$f.log" | head -20 | cut -c1-500
		grep -aEA2 "$ERR" "$OUT/$f.log" | head -18 | cut -c1-300
		case "$line" in *", 0 failed") [ "$e" = 0 ] || bad=$((bad + 1)) ;; *) bad=$((bad + 1)) ;; esac
	done
fi
if want suite; then
	sed -i 's/^static var cache_verify := false/static var cache_verify := true/' sim/colony.gd
	grep -c '^static var cache_verify := true' sim/colony.gd
	COLONY_SUITE_WATCHDOG_MIN=30 bash tools/cloud_suite.sh >"$OUT/suite_run.log" 2>&1
	echo "== suite with the check on: $(grep -ahE '[0-9]+ passed, ' "$OUT/suite_run.log" | tail -1)"
	grep -a "^FAIL" "$OUT/suite_run.log" | head -30 | cut -c1-300
	# each line names the test that was running (its PASS/FAIL comes after)
	grep -aE "^KEPT WRONG|^PASS|^FAIL" suite_out/suite.log | grep -v "pid 99" | awk '/^KEPT/{n++; if (n==1) f=$0; next} n{print n" wrong in "$0" | first: "f; n=0} END{if (n) print n" wrong after the last test | first: "f}' | head -60 | cut -c1-300
	echo "KEPT WRONG lines (pid 99 is meant): $(grep -a "^KEPT WRONG" suite_out/suite.log | grep -vc "pid 99")"
fi
wait
long=skipped
if want long; then
	long=ok
	for sd in $SEEDS; do
		echo "== long $sd"
		grep -a "^KEPT" "$OUT/long_$sd.log" | tail -8 | cut -c1-1200
		grep -aEA2 "$ERR" "$OUT/long_$sd.log" | head -12 | cut -c1-300
		grep -aq "^KEPT GATE OK" "$OUT/long_$sd.log" && ! grep -aqE "$ERR" "$OUT/long_$sd.log" || { long=BAD; bad=$((bad + 1)); }
	done
fi
echo "KEPT SUMMARY: $bad bad | parts $PARTS on $(git rev-parse --short HEAD) | long: $long"
[ "$bad" = 0 ]
