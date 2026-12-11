#!/usr/bin/env bash
# Lane v021-fix (temporary): regenerate the helper guide, then single test files with their check messages.
# ONLY="<space-separated file substrings>" picks the files. Artifacts: suite_out/**.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out/keep
$G --headless --path . --import >suite_out/import0.log 2>&1
echo "=== gen_helper_guide"
timeout 600 $G --headless --path . -s tools/gen_helper_guide.gd > suite_out/keep/gen.log 2>&1
echo "gen exit $?"
tail -5 suite_out/keep/gen.log
cp server/helper/guide/GUIDE.md suite_out/keep/GUIDE.md
cp server/helper/src/guide.js suite_out/keep/guide.js
for f in ${ONLY:-test_helper_guide}; do
	echo "=== suite $f"
	COLONY_TEST_ONLY=$f COLONY_SUITE_WATCHDOG_MIN=12 bash tools/cloud_suite.sh 2>&1 | tail -20
	grep -E "^  \[" suite_out/suite.log | head -40
	grep "^DIAG" suite_out/suite.log | cut -c1-400 | head -150
	cp suite_out/suite.log suite_out/keep/$f.log
done
