#!/usr/bin/env bash
# Since which commit is the number of the 200 trips (tests/test_space_routes.gd, DIGEST) another one? The trips in each of
# these pushed commits, three at a time, one line each as it ends.   cloud_space_trips_at.sh <commit> <commit> ...
# Reads only: judge by the lines. A commit without a "trips=" says how far it came.
set -u
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 ROOT=$PWD
mkdir -p shots/at
for c in "$@"; do git fetch -q --depth 1 origin "$c" || { echo "TRIPS AT BAD (no commit $c)"; exit 1; }; done
one() {
	local c=$1 d=/tmp/at_$1 log=$ROOT/shots/at/$1.log
	mkdir -p "$d/home" "$d/tree" && cd "$d/tree" || exit 1
	(cd "$ROOT" && git archive "$c") | tar -x || { echo "== $c: not unpacked"; return; }
	bash tools/godot_import.sh "$G" . >"$log.import" 2>&1 || { echo "== $c: not imported"; return; }
	XDG_DATA_HOME=$d/home COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_space_routes timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 >"$log"
	echo "== $c: $(grep -a 'SPACEROUTES trips' "$log" || echo no trips) | $(grep -aE '^[0-9]+ passed' "$log" | tail -1) | script errors $(grep -acE 'SCRIPT ERROR|Parse Error' "$log")"
	cd "$ROOT" && rm -rf "$d"
}
export -f one
printf '%s\n' "$@" | xargs -P 3 -I{} bash -c 'one {}'
echo "TRIPS AT DONE"
