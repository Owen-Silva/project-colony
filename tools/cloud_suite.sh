#!/usr/bin/env bash
# Full headless test suite on cloud (cloudtest, Linux): imports, runs tests/run_tests.gd, prints every FAIL/SKIP
# line, the runner's "N passed, M failed" summary and "script errors: N" (lines containing "SCRIPT ERROR").
# Exits non-zero when the summary is missing, M > 0, or any SCRIPT ERROR was logged. Full log: suite_out/suite.log.
# cloudtest --timeout 20 --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_suite.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
LOG=suite_out/suite.log
$G --headless --path . --import >suite_out/import.log 2>&1
COLONY_TEST_LOCK=0 $G --headless --path . -s tests/run_tests.gd >"$LOG" 2>&1
echo "runner exit: $?"
grep -E "^(FAIL|SKIP)|SCRIPT ERROR" "$LOG" | head -60
SUMMARY=$(grep -E "^[0-9]+ passed, [0-9]+ failed" "$LOG" | tail -1)
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "summary: ${SUMMARY:-<missing>}"
echo "script errors: $ERRS"
FAILED=$(echo "$SUMMARY" | sed -nE 's/^[0-9]+ passed, ([0-9]+) failed.*/\1/p')
if [ -z "$SUMMARY" ] || [ "${FAILED:-1}" != "0" ] || [ "$ERRS" != "0" ]; then
	echo "SUITE BAD"
	exit 1
fi
echo "SUITE OK"
