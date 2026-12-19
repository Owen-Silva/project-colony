#!/usr/bin/env bash
# Lane look-lk1: the homes + town services contact sheet, BEFORE (<base-ref>) over AFTER (this checkout), headless.
#   bash tools/cloud_look_lk1_sheet.sh <base-ref>
# Builds <base-ref> as a side worktree (it gets THIS checkout's tools/look_lk1_sheet.gd), runs the strip on both
# sides, stacks them. Out: artifacts/look_lk1/houses-sheet.png, before*.png, after*.png (row chunks), logs.
# Lines: [before]/[after] LK1 atlas ... / LK1 cells ...; LK1 stack ...; SCRIPT ERROR lines: before N after N
# cloudtest --committed --fetch-depth 0 --timeout 30 --artifacts "artifacts/look_lk1/**" --setup "<SGL>" -- "bash tools/cloud_look_lk1_sheet.sh 54bd6705"
set -u
BASE_REF=${1:?usage: cloud_look_lk1_sheet.sh <base-ref>}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
A=$HERE/artifacts/look_lk1
rm -rf "$A"
mkdir -p "$A/logs"
B=$HERE/../lk1_base
rm -rf "$B"
git worktree add -q --detach "$B" "$BASE_REF" >"$A/logs/wt.err" 2>&1 || { echo "LK1 no base tree ($BASE_REF): $(head -2 "$A/logs/wt.err")"; exit 1; }
cp "$HERE/tools/look_lk1_sheet.gd" "$B/tools/look_lk1_sheet.gd"
echo "LK1 base $(git -C "$B" log --oneline -1 | cut -c1-80)"
echo "LK1 lane $(git -C "$HERE" log --oneline -1 | cut -c1-80)"
for D in "$B" "$HERE"; do (cd "$D" && timeout 600 $G --headless --path . --import >/dev/null 2>&1); done
(cd "$B" && timeout 600 $G --headless --path . -s tools/look_lk1_sheet.gd -- --strip="$A/before" >"$A/logs/before.log" 2>&1)
(cd "$HERE" && timeout 600 $G --headless --path . -s tools/look_lk1_sheet.gd -- --strip="$A/after" >"$A/logs/after.log" 2>&1)
grep -E "^LK1" "$A/logs/before.log" | sed "s/^/[before] /"
grep -E "^LK1" "$A/logs/after.log" | sed "s/^/[after] /"
(cd "$HERE" && timeout 300 $G --headless --path . -s tools/look_lk1_sheet.gd -- --stack="$A/before.png,$A/after.png,$A/houses-sheet.png" 2>&1) | grep -E "^LK1|SCRIPT ERROR"
echo "SCRIPT ERROR lines: before $(grep -c 'SCRIPT ERROR' "$A/logs/before.log") after $(grep -c 'SCRIPT ERROR' "$A/logs/after.log")"
grep -m3 -A3 "SCRIPT ERROR" "$A/logs/after.log" || true
