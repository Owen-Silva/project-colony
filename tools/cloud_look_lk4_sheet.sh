#!/usr/bin/env bash
# Lane look-lk4: other civs' settlements + ports (dock / harbour / airport) sheet, BEFORE (<base-ref>) | AFTER (this
# checkout), headless.
#   bash tools/cloud_look_lk4_sheet.sh <base-ref> [--time]
# Builds <base-ref> as a side worktree (it gets THIS checkout's tools/look_lk4_sheet.gd), runs the strip on both sides,
# stacks them. Out: artifacts/look_lk4/sheet_<part>_{1x,2x}.png (part = civ_<style>, ports, air), before_*.png,
# after_*.png, logs. Lines: [before]/[after] LK4 atlas / civ / civleak(s) / portleak(s); LK4 stack; the lane's art
# tests; with --time [before<i>]/[after<i>] LK4T lines; SCRIPT ERROR lines: before N after N
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "artifacts/look_lk4/**" --setup "<SGL>" -- "bash tools/cloud_look_lk4_sheet.sh 76ec2fa2"
set -u
BASE_REF=${1:?usage: cloud_look_lk4_sheet.sh <base-ref> [--time]}
TIME=${2:-}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
A=$HERE/artifacts/look_lk4
rm -rf "$A"
mkdir -p "$A/logs"
B=$HERE/../lk4_base
rm -rf "$B"
git worktree add -q --detach "$B" "$BASE_REF" >"$A/logs/wt.err" 2>&1 || { echo "LK4 no base tree ($BASE_REF): $(head -2 "$A/logs/wt.err")"; exit 1; }
cp "$HERE/tools/look_lk4_sheet.gd" "$B/tools/look_lk4_sheet.gd"
echo "LK4 base $(git -C "$B" log --oneline -1 | cut -c1-80)"
echo "LK4 lane $(git -C "$HERE" log --oneline -1 | cut -c1-80)"
for D in "$B" "$HERE"; do (cd "$D" && timeout 600 $G --headless --path . --import >/dev/null 2>&1); done
(cd "$B" && timeout 1200 $G --headless --path . -s tools/look_lk4_sheet.gd -- --strip="$A/before" >"$A/logs/before.log" 2>&1)
(cd "$HERE" && timeout 1200 $G --headless --path . -s tools/look_lk4_sheet.gd -- --strip="$A/after" >"$A/logs/after.log" 2>&1)
grep -E "^LK4" "$A/logs/before.log" | sed "s/^/[before] /"
grep -E "^LK4" "$A/logs/after.log" | sed "s/^/[after] /"
(cd "$HERE" && timeout 300 $G --headless --path . -s tools/look_lk4_sheet.gd -- --stack="$A/before,$A/after,$A/sheet" 2>&1) | grep -E "^LK4|SCRIPT ERROR"
echo "SCRIPT ERROR lines: before $(grep -c 'SCRIPT ERROR' "$A/logs/before.log") after $(grep -c 'SCRIPT ERROR' "$A/logs/after.log")"
grep -m3 -A3 "SCRIPT ERROR" "$A/logs/after.log" || true
# the lane's art tests on this checkout (COLONY_TEST_ONLY is a file-name substring)
for T in test_look_lk test_art test_transport_art test_ruin_art test_civs_view; do
	(cd "$HERE" && COLONY_TEST_ONLY=$T timeout 900 $G --headless --path . -s tests/run_tests.gd >"$A/logs/$T.log" 2>&1)
	grep -E "passed, [0-9]+ failed|script errors|^FAIL|ratio|error x|^  \[|look-lk4" "$A/logs/$T.log" | head -60 | sed "s/^/[$T] /"
done
if [ "$TIME" = "--time" ]; then
	for i in 1 2; do
		(cd "$B" && timeout 600 $G --headless --path . -s tools/look_lk4_sheet.gd -- --time 2>&1) | grep -E "^LK4T|SCRIPT ERROR" | sed "s/^/[before$i] /"
		(cd "$HERE" && timeout 600 $G --headless --path . -s tools/look_lk4_sheet.gd -- --time 2>&1) | grep -E "^LK4T|SCRIPT ERROR" | sed "s/^/[after$i] /"
	done
fi
