#!/usr/bin/env bash
# Lane nits-2: the named test files, one summary each, with the reasons of what failed.
# cloudtest --committed --detach --name nits2-tests --timeout 60 --setup "<SH>" -- "bash tools/qa/cloud_nits_2_tests.sh test_look_fix test_diplo_screen"
set -u
for f in "$@"; do
	echo "FILE $f"
	COLONY_TEST_ONLY=$f bash tools/cloud_suite.sh
	grep -hE '^  \[|SCRIPT ERROR|Parse Error|Error calling method' suite_out/suite_all.log | cut -c1-420 | head -40
	grep -hE '^SAY (ui-left wide news|dock rows)' suite_out/suite_all.log | cut -c1-600 | head -20
done
