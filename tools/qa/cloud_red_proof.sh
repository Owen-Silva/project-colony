#!/usr/bin/env bash
# A repair and its proof: the named test files run in this tree (must pass), then with FILES put back to BASE (must fail).
#   TESTS="test_late_firm" FILES="sim/econ/econ.gd" BASE=<commit> [MORE="test_a test_b"] bash tools/qa/cloud_red_proof.sh
# MORE: neighbours that must stay green, in this tree only. Needs --fetch-depth 0.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || { echo "RED PROOF BAD import"; exit 1; }
git worktree add -q /tmp/redbase HEAD || { echo "RED PROOF BAD no worktree"; exit 1; }
(cd /tmp/redbase && git checkout -q "$BASE" -- $FILES) || { echo "RED PROOF BAD no base"; exit 1; }
bash tools/godot_import.sh "$G" /tmp/redbase "$OUT/import_red.log" || { echo "RED PROOF BAD import base"; exit 1; }
one() {   # side dir test
	mkdir -p "$OUT/home_$1_$3"
	COLONY_TEST_ONLY=$3 COLONY_TEST_LOCK=0 XDG_DATA_HOME=$OUT/home_$1_$3 timeout --signal=KILL 45m \
		"$G" --headless --path "$2" -s tests/run_tests.gd >"$OUT/$1_$3.log" 2>&1
}
for t in $TESTS; do one red /tmp/redbase "$t" & done
for t in $TESTS ${MORE:-}; do
	while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done
	one green . "$t" &
done
wait
bad=0
say() {   # side test
	local f=$OUT/$1_$2.log
	grep -aE "^FAIL|SCRIPT ERROR|Parse Error|^LATEFIRM" "$f" | cut -c1-300 | head -12
	echo "$1 $2: $(grep -aE "[0-9]+ passed" "$f" | tail -1) script_errors=$(grep -aEc "SCRIPT ERROR|Parse Error|Error calling" "$f")"
}
for t in $TESTS ${MORE:-}; do
	say green "$t"
	grep -aqE "[1-9][0-9]* passed, 0 failed" "$OUT/green_$t.log" && ! grep -aqE "SCRIPT ERROR|Parse Error|Error calling" "$OUT/green_$t.log" || bad=1
done
for t in $TESTS; do
	say red "$t"
	grep -aqE "passed, [1-9][0-9]* failed" "$OUT/red_$t.log" || bad=1
done
echo "RED PROOF $([ $bad = 0 ] && echo OK || echo BAD)"
[ $bad = 0 ]
