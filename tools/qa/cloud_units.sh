#!/usr/bin/env bash
# A few test files in one cloud job (COLONY_TEST_ONLY takes one name): bash tools/qa/cloud_units.sh test_a test_b ...
# Judge by the "UNITS" line of each file and "UNITS SUMMARY files=N bad=0".
bad=0
for n in "$@"; do
	echo "== $n"
	COLONY_TEST_ONLY=$n COLONY_SUITE_WATCHDOG_MIN=10 bash tools/cloud_suite.sh >units.txt 2>&1
	grep -E "^(FAIL|SKIP|summary|script errors|suite)|SCRIPT ERROR|Parse Error|res://" units.txt | cut -c1-400 | head -40
	mv suite_out/suite.log "suite_out/$n.log"
	grep -A8 -E "SCRIPT ERROR|^FAIL|^  \[" "suite_out/$n.log" | cut -c1-400 | head -40
	if grep -q "^SUITE OK" units.txt; then echo "UNITS ok $n"; else echo "UNITS BAD $n"; bad=$((bad + 1)); fi
done
echo "UNITS SUMMARY files=$# bad=$bad"
[ "$bad" = 0 ]
