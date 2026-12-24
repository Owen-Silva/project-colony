#!/usr/bin/env bash
# tick-730: parse check of every script, the red proof (the new test on the old sim/colony.gd must fail), then the tests.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OLD=${OLD_SHA:-62d699cdb}
bash tools/godot_import.sh "$G" . || exit 1
for f in sim/colony.gd sim/sim.gd sim/citizens/host_colony.gd tests/test_tick730.gd; do
	timeout 120 "$G" --headless --path . --check-only -s $f >c.log 2>&1
	grep -qE "Parse Error|SCRIPT ERROR" c.log && { echo "PARSE BAD $f"; grep -E -A2 "Parse Error|SCRIPT ERROR" c.log | head -9; exit 1; }
done
echo "PARSE OK"
cp sim/colony.gd /tmp/new.gd; git show $OLD:sim/colony.gd >sim/colony.gd
COLONY_TEST_ONLY=test_tick730 timeout 600 "$G" --headless --path . -s tests/run_tests.gd >red.log 2>&1
echo "RED PROOF ($OLD's colony.gd; wants failures): $(grep -aE '[0-9]+ passed' red.log | tail -1)"
grep -aE "^FAIL|SCRIPT ERROR|Parse Error|^  \[" red.log | cut -c1-200 | head -20
cp /tmp/new.gd sim/colony.gd; git diff --quiet -- sim && echo "repair back in place"
bash tools/qa/cloud_space_tests.sh "${1:-test_tick730,test_rock_path,test_stone_dry,test_perf5,test_perf5_co,test_simfix4,test_simfix4b,test_simfix4_spikes}"
