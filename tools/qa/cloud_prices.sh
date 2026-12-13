#!/usr/bin/env bash
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<install godot>" -- "bash tools/qa/cloud_prices.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
passed=0
failed=0
shots=0
errors='SCRIPT ERROR|Parse Error|ERROR:'
fail() {
	echo "PRICES FAIL $1: $2"
	failed=$((failed + 1))
}
if ! "$G" --headless --path . --import >prices_import.log 2>&1 || grep -Eq "$errors" prices_import.log; then
	grep -A3 -E "$errors" prices_import.log | head -40
	fail import "Godot import failed or reported errors"
else
	for res in 1280x720 1920x1080 1024x600; do
		echo "== $res prices"
		log="prices_${res}.log"
		timeout "${PRICES_TIMEOUT_S:-1200}" "$G" --path . --resolution "$res" --rendering-driver opengl3 \
			-s tools/qa/prices_qa.gd --no-title -- --out=shots --tag="$res" >"$log" 2>&1
		status=$?
		grep -E '^PRICES (PASS|FAIL|SHOT|error)' "$log"
		summary=$(grep '^PRICES SUMMARY ' "$log")
		if [[ $summary =~ ^PRICES\ SUMMARY\ pass=([0-9]+)\ fail=([0-9]+)\ shots=([0-9]+)$ ]]; then
			passed=$((passed + BASH_REMATCH[1]))
			failed=$((failed + BASH_REMATCH[2]))
			shots=$((shots + BASH_REMATCH[3]))
			if (( BASH_REMATCH[3] < 4 )); then fail "$res" "missing screenshots"; fi
		else
			fail "$res" "missing or invalid summary"
		fi
		if grep -Eq "$errors" "$log"; then
			grep -A3 -E "$errors" "$log" | head -40
			fail "$res" "Godot reported errors"
		elif [ "$status" -ne 0 ]; then
			fail "$res" "Godot exited $status"
		fi
	done
fi
echo "PRICES SUMMARY pass=$passed fail=$failed shots=$shots"
if [ "$failed" -eq 0 ]; then
	echo "PRICES GATE OK"
else
	echo "PRICES GATE BAD"
	exit 1
fi
