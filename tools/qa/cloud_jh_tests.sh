#!/usr/bin/env bash
# lane join-hitch, cloud only: some test files (TESTS="a b", parts of file names), one after the other.
set -u
G=${G:-$(ls ./Godot_v4.7.2-stable_linux.x86_64 2>/dev/null)}
mkdir -p jh_out
bash tools/godot_import.sh "$G" . jh_out/import.log || exit 1
grep -c "Parse Error" jh_out/import.log
for x in $TESTS; do
	echo "== $x"
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$x timeout 1200 $G --headless --path . -s tests/run_tests.gd 2>&1 \
		| grep -aE "^FAIL|passed,|script errors|SCRIPT ERROR|Parse Error|Error calling method|^  error|^  \[|^   at" | head -120
done
for m in ${MULTI:-}; do   # friends joining in the middle of things: MULTI="spread frame mixed"
	timeout 1800 $G --headless --path . -s res://tools/qa/join_multi.gd -- mode=$m 2>&1 | grep -aE "^JM |^join_multi|SCRIPT ERROR|Parse Error|Error calling method|^   at" | head -60
done
echo "jh_tests DONE"
