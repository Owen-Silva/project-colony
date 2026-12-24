#!/usr/bin/env bash
# SPACE + v0.3.2: every script of the tree is read first (stops there on an error), then the unit tests named in $1.
# GUIDE=1 also writes the helper's guide into shots/guide/. RED="<file>|<exact line to take out>" runs the tests without
# that line, in this copy only. Judge by "PARSE GATE", "TESTS GATE" and "GUIDE GATE".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
if [ -n "${RED:-}" ]; then
	F=${RED%%|*} L=${RED#*|}
	n=$(grep -cF -- "$L" "$F")
	[ "$n" = 1 ] || { echo "TESTS GATE BAD: the line to take out is there $n times in $F"; exit 1; }
	grep -vF -- "$L" "$F" > red.tmp && cat red.tmp > "$F" && rm red.tmp
	echo "TAKEN OUT IN THIS COPY ONLY: $L"
fi
bash tools/godot_import.sh "$G" . || { echo "TESTS GATE BAD: import"; exit 1; }
timeout 600 "$G" --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -aE "PARSE GATE|SCRIPT ERROR|Parse Error" parse.log | cut -c1-300 | head -40
grep -aq "PARSE GATE OK" parse.log || { echo "TESTS GATE BAD: parse"; exit 1; }
[ -z "${GUIDE:-}" ] || bash tools/qa/cloud_space_guide.sh
bash tools/qa/cloud_space_tests.sh "$1"
