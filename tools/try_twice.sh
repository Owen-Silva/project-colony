#!/usr/bin/env bash
# Run a command with a time limit, and once more when it fails or is not done in time (the release scripts: downloads and
# exports, so one stuck download cannot eat the whole job). bash 3.2, macOS (has no `timeout`), Linux and Git Bash.
#   bash tools/try_twice.sh <seconds> "<what it is, plain words>" [--clear <path>] [--log <file>] [--once] -- <command...>
#   --clear  a file or folder the command makes: deleted before the second try, and when the last try was stopped by the
#            limit (a half written file must never look like a finished one)
#   --log    the command's own output goes there (both tries); the lines of this script always go to stdout
#   --once   the time limit only, no second try
# Says every stop and every second try in the log ("RETRY: ..."). Exit code: the last try's own, 124 = stopped by the limit.
set -u
SECS=${1:?usage: try_twice.sh <seconds> "<what>" [--clear <path>] [--log <file>] [--once] -- <command...>}
WHAT=${2:?what is it}
shift 2
CLEAR=""; LOG=""; TRIES=2
while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
	case "$1" in
		--clear) CLEAR=$2; shift 2 ;;
		--log) LOG=$2; shift 2 ;;
		--once) TRIES=1; shift ;;
		*) echo "try_twice: unknown option $1"; exit 2 ;;
	esac
done
[ "$#" -gt 1 ] || { echo "try_twice: no command"; exit 2; }
shift
[ -z "$LOG" ] || : >"$LOG"

limited() {   # run "$@" for at most $SECS seconds
	local pid end i
	if [ -n "$LOG" ]; then "$@" >>"$LOG" 2>&1 & else "$@" & fi
	pid=$!
	end=$(( SECONDS + SECS ))
	while kill -0 "$pid" 2>/dev/null; do
		if [ "$SECONDS" -ge "$end" ]; then
			# Git Bash: the Godot console exe starts the real Godot, so its whole tree has to go
			[ ! -r "/proc/$pid/winpid" ] || taskkill //F //T //PID "$(cat "/proc/$pid/winpid")" >/dev/null 2>&1
			kill -TERM "$pid" 2>/dev/null
			for i in 1 2 3; do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
			kill -KILL "$pid" 2>/dev/null
			return 124   # no wait: a process that cannot be stopped must not hold us either
		fi
		sleep 1
	done
	wait "$pid"
}

n=1
while :; do
	real=$SECS; [ "$n$TRIES" = 12 ] && SECS=1   # DRILL, never merged: every first try is cut off after 1 second
	limited "$@"
	rc=$?; SECS=$real
	[ "$rc" != 0 ] || exit 0
	if [ "$rc" = 124 ]; then why="was not done after $SECS seconds and was stopped"; else why="failed (exit code $rc)"; fi
	if [ "$n" -ge "$TRIES" ]; then
		[ "$TRIES" = 1 ] && echo "STOPPED TRYING: $WHAT $why." || echo "STOPPED TRYING: $WHAT $why, also the second time."
		[ "$rc" = 124 ] && [ -n "$CLEAR" ] && rm -rf "$CLEAR"
		exit "$rc"
	fi
	echo "RETRY: $WHAT $why. Trying it once more."
	[ -z "$CLEAR" ] || rm -rf "$CLEAR"
	n=$(( n + 1 ))
done
