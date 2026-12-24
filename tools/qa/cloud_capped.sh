#!/usr/bin/env bash
# Sourced by cloud scripts:  . tools/qa/cloud_capped.sh ; capped <log> <seconds> <command> [args...]
# Runs one command with its whole output in <log>. The command is ended at the first line with "Parse Error", at
# 20,000,000 bytes of log, or after <seconds>. Godot ignores a closed pipe and would play on, so it is ended by its
# number here (never by its name). A run that ends by itself gives the log it always gave.
capped() {
	local log=$1 secs=$2 dir pid
	shift 2
	dir=$(mktemp -d) || return 1
	mkfifo "$dir/out" || return 1
	timeout -k 20 "$secs" "$@" >"$dir/out" 2>&1 &
	pid=$!
	awk '{print; fflush()} /Parse Error/ {exit}' <"$dir/out" | head -c 20000000 >"$log"
	kill "$pid" 2>/dev/null   # already gone after a good run
	wait "$pid" 2>/dev/null
	rm -rf "$dir"
	return 0
}
