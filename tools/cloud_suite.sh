#!/usr/bin/env bash
# Full headless test suite on cloud (cloudtest, Linux): imports, runs tests/run_tests.gd, prints every FAIL/SKIP
# line, the runner's "N passed, M failed" summary and "script errors: N" (lines containing "SCRIPT ERROR").
# Exits non-zero when the summary is missing, M > 0, or any SCRIPT ERROR was logged. Full log: suite_out/suite.log.
# Parts: the test files are split over COLONY_SUITE_SHARDS (default 3; 1 = one process, the old way) processes at the
# same time, each with its own user:// folder and log (suite_out/suite_<part>.log); then the files with a time budget
# run by themselves ("alone", see tests/shard_times.txt). One "part <p>: N passed, M failed" line each, then ONE summary with
# the counts added up. A part without a summary, or parts that together did not run every tests/test_*.gd file and the
# built-in tests exactly once = summary <missing> = SUITE BAD. suite.log holds the logs of all parts in order.
# COLONY_SUITE_XPLAT=1 also runs the two replay checks (tools/cloud_lockstep_xplat.sh, tools/cloud_army_pvp_xplat.sh)
# beside the parts, on the same import, and prints their text after the suite's verdict.
# Watchdog: a process is killed after COLONY_SUITE_WATCHDOG_MIN minutes (default 30; pass cloudtest --timeout 45 or more)
# so a hanging test still yields a report: the last finished tests are printed (the hanging one is the next
# test in file order after the last PASS/FAIL line) and the suite is BAD (summary missing). Fail-fast: a parse error in
# a script outside tests/test_*.gd stops the runner within seconds and names file:line (suite BAD).
# Pass COLONY_TEST_ONLY=<file name substring> through the command to run one test file (one process).
# cloudtest --timeout 45 --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_suite.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
LOG=suite_out/suite.log
WD=${COLONY_SUITE_WATCHDOG_MIN:-30}
N=${COLONY_SUITE_SHARDS:-3}
[ -z "${COLONY_TEST_ONLY:-}" ] || N=1
rm -f suite_out/suite*.log
bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
declare -A PID RC
BROKEN=""

start() { # <part>: "all" (everything in one process), 0..N-1, or "alone"
	local shard=$1
	case $1 in all) shard="" ;; [0-9]*) shard=$1/$N ;; esac
	mkdir -p "suite_out/home_$1"
	COLONY_TEST_SHARD=$shard XDG_DATA_HOME=$PWD/suite_out/home_$1 COLONY_TEST_LOCK=0 timeout --signal=KILL "${WD}m" \
		$G --headless --path . -s tests/run_tests.gd >"suite_out/suite_$1.log" 2>&1 &
	PID[$1]=$!
}
# Fail fast: a parse error in a script outside tests/ (sim, ui, the runner's own deps) breaks every test after it
# and has hung the runner before, so stop at once and name the file. A broken tests/test_*.gd file is not fatal:
# the runner counts it as one <file>:LOAD failure and carries on.
finish() { # <part>...: wait for these parts
	local p busy=1
	while [ $busy = 1 ]; do
		sleep 3
		busy=0
		for p in "$@"; do kill -0 "${PID[$p]}" 2>/dev/null && busy=1; done
		BROKEN=$(for p in "$@"; do grep -A2 "Parse Error" "suite_out/suite_$p.log"; done | grep -oE "res://[A-Za-z0-9_/.-]+\.gd:[0-9]+" | grep -v "^res://tests/test_" | sort -u | head -5)
		if [ -n "$BROKEN" ]; then
			for p in "$@"; do kill -TERM "${PID[$p]}" 2>/dev/null; done
			break
		fi
	done
	for p in "$@"; do wait "${PID[$p]}"; RC[$p]=$?; done
}

XP=""
if [ "${COLONY_SUITE_XPLAT:-0}" = 1 ]; then
	for x in lockstep army_pvp; do   # nice: the test processes get the processor first
		XPLAT_GODOT=$G nice -n 15 bash tools/cloud_${x}_xplat.sh >"suite_out/xplat_$x.txt" 2>&1 &
		XP="$XP $!"
	done
fi
if [ "$N" -gt 1 ]; then
	PARTS=$(seq -s' ' 0 $((N - 1)))
	for p in $PARTS; do start "$p"; done
	finish $PARTS
	[ -z "$XP" ] || wait $XP
	if [ -z "$BROKEN" ]; then
		PARTS="$PARTS alone"
		start alone
		finish alone
	fi
else
	PARTS=all
	start all
	finish all
	[ -z "$XP" ] || wait $XP
fi

if [ -n "$BROKEN" ]; then
	echo "suite fail-fast: parse error outside tests/ (runner stopped):"
	echo "$BROKEN"
	for p in $PARTS; do grep -h -m5 "Parse Error" "suite_out/suite_$p.log"; done | head -5
fi
PASSED=0; FAILED=0; BUILTIN=0; MISSING=""
for p in $PARTS; do
	L=suite_out/suite_$p.log
	echo "runner exit: ${RC[$p]}$([ "$p" = all ] || echo " (part $p)")"
	if [ "${RC[$p]}" = "137" ] || [ "${RC[$p]}" = "124" ]; then
		echo "suite watchdog: part $p killed after ${WD} min (hang); last finished tests:"
		grep -E "^(PASS|FAIL) " "$L" | tail -3
		echo "suite watchdog: last log lines:"
		tail -5 "$L"
	fi
	S=$(grep -E "^[0-9]+ passed, [0-9]+ failed" "$L" | tail -1)
	[ "$p" = all ] || echo "part $p: ${S:-NO SUMMARY} ($(grep -m1 '^test shard:' "$L" | sed 's/^test shard: [^ ]* //'), $(grep -E '^file ms: ' "$L" | awk '{ s += $4 } END { printf "%d", s / 1000 }') s in files)"
	[ -n "$S" ] || MISSING="$MISSING $p"
	PASSED=$((PASSED + $(sed -nE 's/^([0-9]+) passed.*/\1/p' <<<"${S:-0 passed}")))
	FAILED=$((FAILED + $(sed -nE 's/.* ([0-9]+) failed.*/\1/p' <<<"${S:-, 0 failed}")))
	BUILTIN=$((BUILTIN + $(sed -nE 's/^test shard: .* built-in: ([0-9]+).*/\1/p' "$L" | head -1 | grep . || echo 0)))
	cat "$L" >>"$LOG"
done
if [ "$PARTS" != all ]; then
	DIFF=$(diff <(ls tests/test_*.gd | sed 's#.*/##' | LC_ALL=C sort) <(sed -nE 's/^file ms: ([^ ]+) .*/\1/p' "$LOG" | LC_ALL=C sort) | grep '^[<>]')
	if [ -n "$DIFF" ] || [ "$BUILTIN" != 1 ]; then
		echo "suite parts: built-in tests ran $BUILTIN times; test files not run (<) or run twice (>):"
		head -10 <<<"$DIFF"
		MISSING="$MISSING files"
	fi
fi
rm -rf suite_out/home_*
grep -E "^(FAIL|SKIP)|SCRIPT ERROR" "$LOG" | head -60
echo "slowest test files (ms):"
grep -E "^file ms: " "$LOG" | sed 's/^file ms: //' | sort -k2,2nr | head -10 | sed 's/^/  /'
SUMMARY="$PASSED passed, $FAILED failed"
[ -z "$MISSING" ] || SUMMARY=""
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "summary: ${SUMMARY:-<missing>}"
echo "script errors: $ERRS"
if [ -z "$SUMMARY" ] || [ "$PASSED" = 0 ] || [ "$FAILED" != 0 ] || [ "$ERRS" != 0 ]; then
	V="SUITE BAD"
else
	V="SUITE OK"
fi
echo "$V"
[ "${COLONY_SUITE_XPLAT:-0}" = 1 ] && cat suite_out/xplat_lockstep.txt suite_out/xplat_army_pvp.txt
[ "$V" = "SUITE OK" ]
