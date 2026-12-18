#!/usr/bin/env bash
# Lane look-lk2b: the industry finishing + lit-window leak sheet, BEFORE (<base-ref>) | AFTER (this checkout), headless.
#   bash tools/cloud_look_lk2b_sheet.sh <base-ref> [--time | --prof | --ab]
# Builds <base-ref> as a side worktree (it gets THIS checkout's tools/look_lk2b_sheet.gd), runs the strip on both
# sides, stacks them. Out: artifacts/look_lk2b/sheet_{ind,town}_{1x,2x}.png, sheet_town_leak_1x.png, before_*.png,
# after_*.png, logs. Lines: [before]/[after] LK2B atlas / leak / band / leaks; LK2B stack; with --time [before<i>]/
# [after<i>] LK2BT lines; with --ab [ab] LK2BAB lines (B.legacy_draw on/off: build ms + sprites byte-identical);
# SCRIPT ERROR lines: before N after N
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "artifacts/look_lk2b/**" --setup "<SGL>" -- "bash tools/cloud_look_lk2b_sheet.sh 4d85d0ec"
set -u
BASE_REF=${1:?usage: cloud_look_lk2b_sheet.sh <base-ref> [--time]}
TIME=${2:-}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
A=$HERE/artifacts/look_lk2b
rm -rf "$A"
mkdir -p "$A/logs"
B=$HERE/../lk2b_base
rm -rf "$B"
git worktree add -q --detach "$B" "$BASE_REF" >"$A/logs/wt.err" 2>&1 || { echo "LK2B no base tree ($BASE_REF): $(head -2 "$A/logs/wt.err")"; exit 1; }
cp "$HERE/tools/look_lk2b_sheet.gd" "$B/tools/look_lk2b_sheet.gd"
echo "LK2B base $(git -C "$B" log --oneline -1 | cut -c1-80)"
echo "LK2B lane $(git -C "$HERE" log --oneline -1 | cut -c1-80)"
for D in "$B" "$HERE"; do (cd "$D" && timeout 600 $G --headless --path . --import >/dev/null 2>&1); done
if [ "$TIME" = "--prof" ]; then
	(cd "$HERE" && timeout 600 $G --headless --path . -s tools/look_lk2b_sheet.gd -- --prof 2>&1) | grep -E "^LK2BP|SCRIPT ERROR" | sed "s/^/[prof] /"
fi
if [ "$TIME" != "--prof" ]; then
(cd "$B" && timeout 900 $G --headless --path . -s tools/look_lk2b_sheet.gd -- --strip="$A/before" >"$A/logs/before.log" 2>&1)
(cd "$HERE" && timeout 900 $G --headless --path . -s tools/look_lk2b_sheet.gd -- --strip="$A/after" >"$A/logs/after.log" 2>&1)
grep -E "^LK2B" "$A/logs/before.log" | sed "s/^/[before] /"
grep -E "^LK2B" "$A/logs/after.log" | sed "s/^/[after] /"
(cd "$HERE" && timeout 300 $G --headless --path . -s tools/look_lk2b_sheet.gd -- --stack="$A/before,$A/after,$A/sheet" 2>&1) | grep -E "^LK2B|SCRIPT ERROR"
echo "SCRIPT ERROR lines: before $(grep -c 'SCRIPT ERROR' "$A/logs/before.log") after $(grep -c 'SCRIPT ERROR' "$A/logs/after.log")"
grep -m3 -A3 "SCRIPT ERROR" "$A/logs/after.log" || true
fi
# the lane's art tests on this checkout (COLONY_TEST_ONLY is a file-name substring)
for T in test_look_lk test_art; do
	(cd "$HERE" && COLONY_TEST_ONLY=$T timeout 900 $G --headless --path . -s tests/run_tests.gd >"$A/logs/$T.log" 2>&1)
	grep -E "passed, [0-9]+ failed|script errors|^FAIL|ratio|error x|^  \[|look-lk2b" "$A/logs/$T.log" | head -60 | sed "s/^/[$T] /"
done
if [ "$TIME" = "--time" ]; then
	for i in 1 2; do
		(cd "$B" && timeout 600 $G --headless --path . -s tools/look_lk2b_sheet.gd -- --time 2>&1) | grep -E "^LK2BT|SCRIPT ERROR" | sed "s/^/[before$i] /"
		(cd "$HERE" && timeout 600 $G --headless --path . -s tools/look_lk2b_sheet.gd -- --time 2>&1) | grep -E "^LK2BT|SCRIPT ERROR" | sed "s/^/[after$i] /"
	done
fi
if [ "$TIME" = "--ab" ]; then
	(cd "$HERE" && timeout 600 $G --headless --path . -s tools/look_lk2b_sheet.gd -- --ab 2>&1) | grep -E "^LK2BAB|SCRIPT ERROR" | sed "s/^/[ab] /"
fi
