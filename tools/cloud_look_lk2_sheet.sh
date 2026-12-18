#!/usr/bin/env bash
# Lane look-lk2: the industry, power and outpost contact sheet, BEFORE (<base-ref>) over AFTER (this checkout), headless.
#   bash tools/cloud_look_lk2_sheet.sh <base-ref> [--time]
# Builds <base-ref> as a side worktree (it gets THIS checkout's tools/look_lk2_sheet.gd), runs the strip on both
# sides, stacks them. Out: artifacts/look_lk2/industry-sheet.png (+ _g<i>.png chunks), before*.png, after*.png (row chunks), logs.
# Lines: [before]/[after] LK2 atlas ... / LK2 cells ...; LK2 stack ...; with --time [before]/[after] LK2T lines; SCRIPT ERROR lines: before N after N
# cloudtest --committed --fetch-depth 0 --timeout 30 --artifacts "artifacts/look_lk2/**" --setup "<SGL>" -- "bash tools/cloud_look_lk2_sheet.sh abafb503"
set -u
BASE_REF=${1:?usage: cloud_look_lk2_sheet.sh <base-ref> [--time]}
TIME=${2:-}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
A=$HERE/artifacts/look_lk2
rm -rf "$A"
mkdir -p "$A/logs"
B=$HERE/../lk2_base
rm -rf "$B"
git worktree add -q --detach "$B" "$BASE_REF" >"$A/logs/wt.err" 2>&1 || { echo "LK2 no base tree ($BASE_REF): $(head -2 "$A/logs/wt.err")"; exit 1; }
cp "$HERE/tools/look_lk2_sheet.gd" "$B/tools/look_lk2_sheet.gd"
echo "LK2 base $(git -C "$B" log --oneline -1 | cut -c1-80)"
echo "LK2 lane $(git -C "$HERE" log --oneline -1 | cut -c1-80)"
for D in "$B" "$HERE"; do (cd "$D" && timeout 600 $G --headless --path . --import >/dev/null 2>&1); done
(cd "$B" && timeout 600 $G --headless --path . -s tools/look_lk2_sheet.gd -- --strip="$A/before" >"$A/logs/before.log" 2>&1)
(cd "$HERE" && timeout 600 $G --headless --path . -s tools/look_lk2_sheet.gd -- --strip="$A/after" >"$A/logs/after.log" 2>&1)
grep -E "^LK2" "$A/logs/before.log" | sed "s/^/[before] /"
grep -E "^LK2" "$A/logs/after.log" | sed "s/^/[after] /"
(cd "$HERE" && timeout 300 $G --headless --path . -s tools/look_lk2_sheet.gd -- --stack="$A/before,$A/after,$A/industry-sheet" 2>&1) | grep -E "^LK2|SCRIPT ERROR"
echo "SCRIPT ERROR lines: before $(grep -c 'SCRIPT ERROR' "$A/logs/before.log") after $(grep -c 'SCRIPT ERROR' "$A/logs/after.log")"
grep -m3 -A3 "SCRIPT ERROR" "$A/logs/after.log" || true
if [ "$TIME" = "--time" ]; then
	for i in 1 2; do
		(cd "$B" && timeout 600 $G --headless --path . -s tools/look_lk2_sheet.gd -- --time 2>&1) | grep -E "^LK2T|SCRIPT ERROR" | sed "s/^/[before$i] /"
		(cd "$HERE" && timeout 600 $G --headless --path . -s tools/look_lk2_sheet.gd -- --time 2>&1) | grep -E "^LK2T|SCRIPT ERROR" | sed "s/^/[after$i] /"
	done
fi
