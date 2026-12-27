#!/usr/bin/env bash
# Full headless test suite on cloud (cloudtest, Linux): imports, runs tests/run_tests.gd, prints every FAIL/SKIP
# line, the runner's "N passed, M failed" summary and "script errors: N" (lines containing "SCRIPT ERROR").
# Exits non-zero when the summary is missing, M > 0, or any SCRIPT ERROR was logged. Full log: suite_out/suite.log.
# Parts: the test files are split over COLONY_SUITE_SHARDS (default 4; 1 = one process, the old way) processes at the
# same time, each with its own user:// folder and log (suite_out/suite_<part>.log); then the files with a time budget
# run by themselves ("alone", see tests/shard_times.txt). One "part <p>: N passed, M failed" line each, then ONE summary with
# the counts added up. A part without a summary, or parts that together did not run every tests/test_*.gd file and the
# built-in tests exactly once = summary <missing> = SUITE BAD. suite.log holds the logs of all parts in order.
# The two replay checks can run after it in the same job without a second import: XPLAT_GODOT=<the Godot binary>.
# Watchdog (hang): a part is killed when no test finished (no new PASS/FAIL line in its log) for COLONY_SUITE_WATCHDOG_MIN
# minutes (default 10; the longest single test takes ~100 s). Cap (too slow): every part still running
# COLONY_SUITE_CAP_MIN minutes (default 105) after this script started is killed, so the run ends inside cloudtest
# --timeout 120. Either way the part's own process id is killed (and its children), the message names which one fired,
# the last finished tests are printed (the hanging one is the next test in file order after the last PASS/FAIL line)
# and the suite is BAD (summary missing). Both take whole or decimal minutes (0.1 = 6 s). Fail-fast: a parse error in
# a script outside tests/test_*.gd stops the runner within seconds and names file:line (suite BAD).
# Pass COLONY_TEST_ONLY=<file name substring> through the command to run one test file (one process).
# cloudtest --timeout 120 --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_suite.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
LOG=suite_out/suite.log
WD=${COLONY_SUITE_WATCHDOG_MIN:-10}
CAP=${COLONY_SUITE_CAP_MIN:-105}
WDS=$(awk -v m="$WD" 'BEGIN { printf "%d", m * 60 }')
CAPS=$(awk -v m="$CAP" 'BEGIN { printf "%d", m * 60 }')
N=${COLONY_SUITE_SHARDS:-4}
[ -z "${COLONY_TEST_ONLY:-}" ] || N=1
rm -f suite_out/suite*.log
bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
declare -A PID RC SEEN LAST WHY
BROKEN=""

start() { # <part>: "all" (everything in one process), 0..N-1, or "alone"
	local shard=$1
	case $1 in all) shard="" ;; [0-9]*) shard=$1/$N ;; esac
	mkdir -p "suite_out/home_$1"
	COLONY_TEST_SHARD=$shard XDG_DATA_HOME=$PWD/suite_out/home_$1 COLONY_TEST_LOCK=0 \
		$G --headless --path . -s tests/run_tests.gd >"suite_out/suite_$1.log" 2>&1 &
	PID[$1]=$!
	SEEN[$1]=0
	LAST[$1]=$SECONDS
}
stop() { # <part> <why>: kill the part's own process (children first), remember why
	WHY[$1]=$2
	pkill -KILL -P "${PID[$1]}" 2>/dev/null
	kill -KILL "${PID[$1]}" 2>/dev/null
}
# Fail fast: a parse error in a script outside tests/ (sim, ui, the runner's own deps) breaks every test after it
# and has hung the runner before, so stop at once and name the file. A broken tests/test_*.gd file is not fatal:
# the runner counts it as one <file>:LOAD failure and carries on.
finish() { # <part>...: wait for these parts; kill one with no new PASS/FAIL line for WD min, or all at the CAP
	local p n busy=1
	while [ $busy = 1 ]; do
		sleep 3
		busy=0
		for p in "$@"; do
			kill -0 "${PID[$p]}" 2>/dev/null || continue
			busy=1
			n=$(grep -cE "^(PASS|FAIL) " "suite_out/suite_$p.log" 2>/dev/null)
			if [ "${n:-0}" != "${SEEN[$p]}" ]; then
				SEEN[$p]=${n:-0}
				LAST[$p]=$SECONDS
			fi
			if [ "$SECONDS" -ge "$CAPS" ]; then
				stop "$p" cap
			elif [ $((SECONDS - ${LAST[$p]})) -ge "$WDS" ]; then
				stop "$p" hang
			fi
		done
		BROKEN=$(for p in "$@"; do grep -A2 "Parse Error" "suite_out/suite_$p.log"; done | grep -oE "res://[A-Za-z0-9_/.-]+\.gd:[0-9]+" | grep -v "^res://tests/test_" | sort -u | head -5)
		if [ -n "$BROKEN" ]; then
			for p in "$@"; do kill -TERM "${PID[$p]}" 2>/dev/null; done
			break
		fi
	done
	for p in "$@"; do wait "${PID[$p]}"; RC[$p]=$?; done
} 2>/dev/null # hush bash's own "Killed" job line; the watchdog message below says it

if [ "$N" -gt 1 ]; then
	PARTS=$(seq -s' ' 0 $((N - 1)))
	for p in $PARTS; do start "$p"; done
	finish $PARTS
	if [ -z "$BROKEN" ]; then
		PARTS="$PARTS alone"
		start alone
		finish alone
	fi
else
	PARTS=all
	start all
	finish all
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
	if [ -n "${WHY[$p]:-}" ]; then
		if [ "${WHY[$p]}" = cap ]; then
			echo "suite watchdog: part $p killed at the ${CAP}-min cap (too slow); last finished tests:"
		else
			echo "suite watchdog: part $p killed: no test finished for ${WD} min (hang); last finished tests:"
		fi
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
[ "$V" = "SUITE OK" ]
