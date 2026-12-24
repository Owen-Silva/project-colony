#!/usr/bin/env bash
# How long do the thousand trips of tests/test_space_ship.gd take in each of these pushed commits? All at the same time
# on one machine (at most 3), so the times can be compared.   cloud_space_ship_time.sh <commit> <commit> [<commit>]
# Judge by "SHIP TIME OK|BAD" (OK = every commit ran and passed) and compare the milliseconds yourself.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
ROOT=$PWD
OUT=$ROOT/shots/shiptime
mkdir -p "$OUT"
for c in "$@"; do
	d=/tmp/time_$c
	mkdir -p "$d/home" && cp -r "$ROOT" "$d/tree" && cd "$d/tree" || exit 1
	rm -rf shots
	git fetch -q --depth 1 origin "$c" && git checkout -q -f "$c" && bash tools/godot_import.sh "$G" . || exit 1
done
for c in "$@"; do
	cd "/tmp/time_$c/tree" || exit 1
	XDG_DATA_HOME=/tmp/time_$c/home COLONY_TEST_ONLY=test_space_ship timeout 1200 "$G" --headless --path . -s tests/run_tests.gd >"$OUT/$c.log" 2>&1 &
done
wait
ok=OK
for c in "$@"; do
	echo "== $c"
	grep -aE "SPACESHIP (TRIPS|DIGEST|RUN)|^(PASS|FAIL).*(thousand|late_game)|^[0-9]+ passed|SCRIPT ERROR" "$OUT/$c.log" | cut -c1-420
	grep -aqE "[1-9][0-9]* passed, 0 failed" "$OUT/$c.log" || ok=BAD
done
echo "SHIP TIME $ok"
