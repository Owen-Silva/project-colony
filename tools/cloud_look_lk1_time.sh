#!/usr/bin/env bash
# Lane look-lk1: art build timing + per-sprite pixel digest across refs, then chosen tests on this checkout.
#   bash tools/cloud_look_lk1_time.sh <ref>... [-- <COLONY_TEST_ONLY substring>...]
# Ref "HEAD" is this checkout; any other ref is built as a side worktree with THIS checkout's
# tools/look_lk1_sheet.gd. Consecutive refs get their digests compared (difflines 0 = pixel-identical).
# Lines: [ref] LK1T ... (build/calibration ratio, recipe ms, homes cost); == digest a vs b ...; == test X + summary.
# cloudtest --committed --fetch-depth 0 --timeout 30 --setup "<SGL>" -- "bash tools/cloud_look_lk1_time.sh 54bd6705 HEAD -- test_art"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
A=$HERE/artifacts/look_lk1_time
mkdir -p "$A"
REFS=()
TESTS=()
mode=r
for x in "$@"; do
	if [ "$x" = "--" ]; then mode=t; elif [ "$mode" = r ]; then REFS+=("$x"); else TESTS+=("$x"); fi
done
prev=""
for R in "${REFS[@]}"; do
	if [ "$R" = HEAD ]; then
		D=$HERE
	else
		D=$HERE/../t_$R
		git worktree add -q --detach "$D" "$R" >/dev/null 2>&1 || { echo "== no tree for $R"; continue; }
		cp "$HERE/tools/look_lk1_sheet.gd" "$D/tools/look_lk1_sheet.gd"
	fi
	echo "== ref $R $(git -C "$D" log --oneline -1 | cut -c1-70)"
	(cd "$D" && timeout 600 $G --headless --path . --import >/dev/null 2>&1)
	(cd "$D" && timeout 600 $G --headless --path . -s tools/look_lk1_sheet.gd -- --time 2>&1) | grep -E "^LK1T|SCRIPT ERROR" | sed "s/^/[$R] /"
	(cd "$D" && timeout 600 $G --headless --path . -s tools/look_lk1_sheet.gd -- --digest 2>&1) | grep "^LK1D" >"$A/digest_$R.txt"
	if [ -n "$prev" ]; then
		echo "== digest $prev vs $R: lines $(wc -l <"$A/digest_$prev.txt") / $(wc -l <"$A/digest_$R.txt"), difflines $(diff "$A/digest_$prev.txt" "$A/digest_$R.txt" | grep -c '^[<>]')"
		diff "$A/digest_$prev.txt" "$A/digest_$R.txt" | grep '^[<>]' | head -6
	fi
	prev=$R
done
for T in "${TESTS[@]}"; do
	echo "== test $T"
	COLONY_TEST_ONLY=$T COLONY_TEST_LOCK=0 timeout 900 $G --headless --path . -s tests/run_tests.gd 2>&1 | grep -E "passed, |\] |art build|SCRIPT ERROR" | head -24
done
