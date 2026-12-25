#!/usr/bin/env bash
# The same test files several times on this commit and on another one, on one machine, in turns: noise or a real change?
# $1 = the other commit, $2 = names with commas, $3 = rounds. Prints each round's summary and FAIL lines, never a verdict.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git worktree add -q -f ../other "$1" || exit 1
for D in "$PWD" "$PWD/../other"; do (cd "$D" && bash tools/godot_import.sh "$G" . | tail -2) || exit 1; done
mkdir -p shots/tests
for i in $(seq 1 "$3"); do
	for T in ${2//,/ }; do
		for W in here other; do
			D=$PWD; [ $W = other ] && D=$PWD/../other
			L=$PWD/shots/tests/$T.$W.$i.log
			(cd "$D" && COLONY_TEST_ONLY=$T timeout 900 "$G" --headless --path . -s tests/run_tests.gd >"$L" 2>&1)
			echo "== $T $W round $i: $(grep -aE '[0-9]+ passed' "$L" | tail -1)"
			grep -aE "^FAIL|SCRIPT ERROR|Parse Error|^  \[test" "$L" | cut -c1-250 | head -8
		done
	done
done
echo "AB DONE"
