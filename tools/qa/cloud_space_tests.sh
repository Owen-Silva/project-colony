#!/usr/bin/env bash
# SPACE screens: the unit tests they touch, one after another (names in $1, comma separated). Judge by "TESTS GATE OK|BAD".
# "files N of M" = how many of the named files reported a result; a second argument or a name without a file is BAD.
# Every run ends at its first "Parse Error" and at 20,000,000 bytes of log (tools/qa/cloud_capped.sh).
set -u
[ $# -le 1 ] || { echo "TESTS GATE BAD: names are separated by commas"; exit 1; }
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 "$G" --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | sort | uniq -c | sort -rn | head -40
grep -aA2 "Parse Error" parse.log | grep -a "at:" | sort | uniq -c | head -30
grep -q "PARSE GATE OK" parse.log || { echo "TESTS GATE BAD (a script does not load)"; exit 1; }
bad=0 asked=0 ran=0
for T in ${1//,/ }; do
	asked=$((asked + 1))
	[ -f "tests/$T.gd" ] || { echo "== $T: no file tests/$T.gd"; bad=1; continue; }
	COLONY_TEST_ONLY=$T capped t_$T.log 900 "$G" --headless --path . -s tests/run_tests.gd
	echo "== $T: $(grep -aE '[0-9]+ passed' t_$T.log | tail -1)"
	grep -aqE "[0-9]+ passed" t_$T.log && ran=$((ran + 1))
	grep -aE "^FAIL" t_$T.log | cut -c1-200               # every name first: one test with many lines must not hide the others
	grep -aE "SCRIPT ERROR|Parse Error|^  \[" t_$T.log | cut -c1-1400 | awk '{ k = $1; if (k ~ /^\[/) { if (++n[k] > 6) next } print }' | head -60
	grep -aE "^ORBITPLAY|orbit bench|^(PASS|FAIL) .*test_orbit_join_up_stopped" t_$T.log | cut -c1-900          # the fingerprints of the game played whole, and what a round over the planets costs
	mkdir -p shots/tests && tail -c 200000 t_$T.log > shots/tests/$T.log
	grep -aqE "[1-9][0-9]* passed, 0 failed" t_$T.log || bad=1
	grep -aqE "SCRIPT ERROR|Parse Error" t_$T.log && bad=1
done
echo "files $ran of $asked"
[ $ran -gt 0 ] && [ $ran = $asked ] || bad=1
echo "TESTS GATE $([ $bad = 0 ] && echo OK || echo BAD)"
