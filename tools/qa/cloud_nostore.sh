#!/usr/bin/env bash
# Lane v021-nostore, cloud (Linux + xvfb + llvmpipe): tools/qa/nostore_qa.gd places a Storage with 0 logs through the
# real Build-mode controls after the colony's Storage was destroyed, runs the game and checks it gets built from
# fresh-cut logs, at 1280x720 and 1920x1080, shots into suite_out/nostore. Then tests/test_nostore.gd alone.
# Prints "NOSTORE GATE OK|BAD" at the end.
# bash ~/scratch/ct-colony.sh gl 30 "bash tools/qa/cloud_nostore.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
$G --headless --path . --import >/dev/null 2>&1
OUT=suite_out/nostore
mkdir -p $OUT
bad=0
for R in ${NOSTORE_RES:-1280x720 1920x1080}; do
	echo "== $R nostore"
	timeout ${NOSTORE_TIMEOUT_S:-900} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/nostore_qa.gd --no-title \
		-- --out=$OUT --tag=$R > $OUT/nostore_$R.log 2>&1
	echo "exit $?"
	grep -E "NOSTORE|SCRIPT ERROR|Parse Error|ERROR:" $OUT/nostore_$R.log | head -100
	grep -A3 -E "SCRIPT ERROR|Parse Error" $OUT/nostore_$R.log | head -40
	if ! grep -q "NOSTORE SUMMARY pass=[0-9]* fail=0 errors=0" $OUT/nostore_$R.log; then bad=1; fi
done
echo "== tests test_nostore"
COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_nostore timeout --signal=KILL 12m $G --headless --path . -s tests/run_tests.gd \
	> $OUT/t_nostore.log 2>&1
grep -E "FAIL|PASS|passed|failed|script errors|SCRIPT ERROR|Parse Error|^  \[" $OUT/t_nostore.log | head -40
if grep -qE "^FAIL|SCRIPT ERROR|Parse Error| [1-9][0-9]* failed|script errors: [1-9]" $OUT/t_nostore.log; then bad=1; fi
if ! grep -qE "passed" $OUT/t_nostore.log; then bad=1; fi
ls $OUT | head -50
[ $bad = 0 ] && echo "NOSTORE GATE OK" || echo "NOSTORE GATE BAD"
