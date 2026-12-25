#!/usr/bin/env bash
# Lane left-fix, cloud only: each test must FAIL when the file it guards is put back to what it was before the repair.
# One file at a time (never commit the result). Needs --fetch-depth 0. $1 = list file (default tools/qa/left_red.txt),
# lines "file[,file] commit test_file test_name". Judge by "LEFT RED PROOFS red=N of N": a pair counts only if the test
# is green on the whole tree and fails on a check of its own, with no script error (a fifth word "errors" on the line
# allows them: the fault is one).
# TIP=<sha> (a list written for another branch, whose tip was <sha>): only what that branch changed in the file since the
# commit is taken out, change by change, and what this tree has besides stays. "kept N" = changes that no longer fit alone.
# If that leaves a script that does not load, the row runs once more with the whole old file there.
# Where nothing at all fits (this tree has changed the same lines), only the old words go back into them (left_words.py).
# "commit..later" on a line = only what changed from commit to later is taken out (the file got other things after it).
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import.log || exit 1
run() { XDG_DATA_HOME="$PWD/home_$1" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$2 timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "red_$1.log"; }
red=0; n=0
while read -r f b tf x err; do
	[ -n "$f" ] || continue
	n=$((n + 1))
	[ -f "red_whole_$tf.log" ] || run "whole_$tf" "$tf"
	tip=${TIP:-}; [[ $b == *..* ]] && { tip=${b#*..}; b=${b%%..*}; }
	for one in ${f//,/ }; do
		if [ -z "$tip" ]; then git show "$b:$one" > "$one" || echo "no $one at $b"; continue; fi
		git diff "$b" "$tip" -- "$one" > one.diff
		git apply -R --reject one.diff 2>/dev/null || echo "      $one: kept $(grep -c '^@@' "$one.rej" 2>/dev/null) of $(grep -c '^@@' one.diff)"
		rm -f "$one.rej"
		if git diff --quiet -- "$one"; then
			git diff -U0 "$b" "$tip" -- "$one" > one.diff
			echo "      $one: $(python3 tools/qa/left_words.py one.diff "$one")"
			git diff --quiet -- "$one" && echo "      $one: nothing taken out"
		fi
	done
	run "$n" "$tf"
	git checkout -q -- sim net game ui
	if [ -n "$tip" ] && grep -q 'Parse Error' "red_$n.log"; then
		echo "      half a cut does not load: again, with the whole old file wherever a change no longer fits alone"
		for one in ${f//,/ }; do
			git diff "$b" "$tip" -- "$one" > one.diff
			git apply -R "one.diff" 2>/dev/null || { git show "$b:$one" > "$one"; echo "      $one: whole, as at $b"; }
		done
		run "$n" "$tf"
		git checkout -q -- sim net game ui
	fi
	e=$(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' "red_$n.log")
	if grep -qE "^PASS [a-z0-9_.]*:$x( |\$)" "red_whole_$tf.log" && grep -qE "^FAIL [a-z0-9_.]*:$x( |\$)" "red_$n.log" && { [ "$e" = 0 ] || [ "${err:-}" = errors ]; }; then
		red=$((red + 1)); echo "RED   $f at $b -> $x: $(grep -m1 -F ":$x]" "red_$n.log" | sed -E 's/^ *\[[^]]*\] *//' | cut -c1-260)"
	else
		echo "GREEN $f at $b -> $x"; grep -E 'SCRIPT ERROR|Parse Error' "red_$n.log" | head -3
	fi
	echo "      all red: $(grep -oE "^FAIL [a-z0-9_.]*:[a-z0-9_]*" "red_$n.log" | sed 's/.*://' | tr '\n' ' ') errors=$e"
	grep -E '^  \[' "red_$n.log" | cut -c1-260 | sed -n '2,8p'
done < "${1:-tools/qa/left_red.txt}"
echo "LEFT RED PROOFS red=$red of $n"
