#!/usr/bin/env bash
# Lane space-test: the red proofs. Each repair's files go back to the commit before it, and its own test must fail then,
# by its own checks: a script error or no result is no proof. Judge by "RED PROOFS red=N of N".
# Arguments: "<test file name>|<commit>|<file> <file>..." one per proof. Needs --fetch-depth 0.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || { echo "RED PROOFS BAD import"; exit 1; }
red=0 n=0
mkdir -p shots/red
for P in "$@"; do
	n=$((n + 1))
	IFS='|' read -r T C F <<<"$P"
	for f in $F; do git show "$C:$f" > "$f" || { echo "RED PROOFS BAD no $f in $C"; exit 1; }; done
	COLONY_TEST_ONLY=$T capped "shots/red/$n.log" 900 "$G" --headless --path . -s tests/run_tests.gd
	git checkout -q -- $F
	echo "== $T with $F of $C: $(grep -aE '[0-9]+ passed' shots/red/$n.log | tail -1)"
	grep -aE "^FAIL|SCRIPT ERROR|Parse Error|^  \[" "shots/red/$n.log" | cut -c1-260 | head -14
	grep -aqE "[1-9][0-9]* failed" "shots/red/$n.log" && ! grep -aqE "SCRIPT ERROR|Parse Error" "shots/red/$n.log" && red=$((red + 1))
done
echo "RED PROOFS red=$red of $n"
[ $red = $n ]
