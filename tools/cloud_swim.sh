#!/usr/bin/env bash
# Lane swim on cloud (Linux): regenerate the helper guide (tools/gen_helper_guide.gd), then the full suite.
# Prints the guide line, every FAIL line, test_swim's lines, the suite summary and "SWIM SUITE OK|BAD".
# Artifacts: suite_out/** (suite.log + the regenerated GUIDE.md / guide.js).
# cloudtest --committed --timeout 40 --artifacts "suite_out/**" --setup "<SH>" -- "bash tools/cloud_swim.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
$G --headless --path . -s tools/gen_helper_guide.gd 2>&1 | grep -E "GUIDE|ERROR"
cp server/helper/guide/GUIDE.md server/helper/src/guide.js suite_out/
git diff --stat -- server/helper
COLONY_TEST_LOCK=0 timeout 2100 $G --headless --path . -s tests/run_tests.gd >suite_out/suite.log 2>&1
echo "suite exit: $?"
grep -n -i "test_swim" suite_out/suite.log | head -40
grep -E "FAIL|failed:" suite_out/suite.log | head -40
grep -E "passed, .* failed|script errors|error x" suite_out/suite.log | tail -12
if grep -qE " 0 failed" suite_out/suite.log && grep -qE "^script errors: 0" suite_out/suite.log; then
	echo "SWIM SUITE OK"
else
	echo "SWIM SUITE BAD"
fi
