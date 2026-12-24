#!/usr/bin/env bash
# Lane rel-032, one cloud run for the words of the town store: the changed scripts parse (else it stops here), the unit tests
# that read them, the nine pictures, and LAST the red proofs (they break this tree). Judge by "PARSE OK", "TESTS GATE OK",
# "STORE WORDS SHOTS OK" and "STORE SELLS RED PROOFS red=N of N", and look at shots/.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . /tmp/imp.log || { echo "IMPORT BAD"; exit 1; }
bad=0
for F in sim/colony.gd sim/citizens/citizens.gd sim/citizens/host_colony.gd sim/citizens/host_stub.gd sim/citizens/view_api.gd \
	tests/test_store_sells.gd tests/test_store_fix.gd tests/test_first_hour.gd tests/test_v032.gd tools/qa/store_words_shots.gd; do
	timeout 120 "$G" --headless --path . --check-only -s "$F" >/tmp/check.log 2>&1
	grep -aE -m 4 -A2 "Parse Error|Compile Error|Failed to load script" /tmp/check.log && { echo "PARSE BAD $F"; bad=1; }
done
[ $bad = 0 ] || exit 1
echo "PARSE OK"
export COLONY_TEST_LOCK=0
bash tools/qa/cloud_space_tests.sh "test_store_sells,test_store_fix,test_first_hour,test_v032"
bash tools/qa/cloud_store_words_shots.sh
bash tools/qa/cloud_store_sells_red.sh
