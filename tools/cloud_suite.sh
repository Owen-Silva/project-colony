#!/usr/bin/env bash
# Full headless test suite on cloud (cloudtest, Linux): imports, runs tests/run_tests.gd, prints every FAIL/SKIP
# line, the runner's "N passed, M failed" summary and "script errors: N" (lines containing "SCRIPT ERROR").
# Exits non-zero when the summary is missing, M > 0, or any SCRIPT ERROR was logged. Full log: suite_out/suite.log.
# Watchdog: the runner is killed after COLONY_SUITE_WATCHDOG_MIN minutes (default 30; pass cloudtest --timeout 45 or more)
# so a hanging test still yields a report: the last finished tests are printed (the hanging one is the next
# test in file order after the last PASS/FAIL line) and the suite is BAD (summary missing). Fail-fast: a parse error in
# a script outside tests/test_*.gd stops the runner within seconds and names file:line (suite BAD).
# Pass COLONY_TEST_ONLY=<file name substring> through the command to run one test file.
# cloudtest --timeout 45 --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_suite.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
LOG=suite_out/suite.log
WD=${COLONY_SUITE_WATCHDOG_MIN:-30}
bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
COLONY_TEST_LOCK=0 timeout --signal=KILL "${WD}m" $G --headless --path . -s tests/run_tests.gd >"$LOG" 2>&1 &
PID=$!
# Fail fast: a parse error in a script outside tests/ (sim, ui, the runner's own deps) breaks every test after it
# and has hung the runner before, so stop at once and name the file. A broken tests/test_*.gd file is not fatal:
# the runner counts it as one <file>:LOAD failure and carries on.
BROKEN=""
while kill -0 "$PID" 2>/dev/null; do
	sleep 3
	BROKEN=$(grep -A2 "Parse Error" "$LOG" | grep -oE "res://[A-Za-z0-9_/.-]+\.gd:[0-9]+" | grep -v "^res://tests/test_" | sort -u | head -5)
	if [ -n "$BROKEN" ]; then
		kill -TERM "$PID" 2>/dev/null
		break
	fi
done
wait "$PID"
RC=$?
echo "runner exit: $RC"
if [ -n "$BROKEN" ]; then
	echo "suite fail-fast: parse error outside tests/ (runner stopped):"
	echo "$BROKEN"
	grep -m5 "Parse Error" "$LOG"
fi
if [ "$RC" = "137" ] || [ "$RC" = "124" ]; then
	echo "suite watchdog: runner killed after ${WD} min (hang); last finished tests:"
	grep -E "^(PASS|FAIL) " "$LOG" | tail -3
	echo "suite watchdog: last log lines:"
	tail -5 "$LOG"
fi
grep -E "^(FAIL|SKIP)|SCRIPT ERROR" "$LOG" | head -60
echo "slowest test files (ms):"
grep -E "^file ms: " "$LOG" | sed 's/^file ms: //' | sort -k2,2nr | head -10 | sed 's/^/  /'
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
