#!/usr/bin/env bash
# Lane stone-dry: tools/qa/rock_bench.gd three times on one Linux runner. Judge by three "RB DONE" and 0 script errors.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/tests
L=shots/tests/rock_bench.log
: >$L
bash tools/godot_import.sh "$G" . || exit 1
for i in 1 2 3; do
	echo "RB RUN $i" >>$L
	timeout 900 "$G" --headless --path . -s tools/qa/rock_bench.gd >>$L 2>&1
done
grep -aE "^RB (six|tick|out)" $L | sort -u
grep -aE "^RB " $L | grep -avE "^RB (six|tick|out)" | sort -u | head -200
echo "script errors: $(grep -acE 'SCRIPT ERROR|Parse Error' $L), done: $(grep -ac '^RB DONE' $L) of 3"
grep -aE -m 5 -A3 "SCRIPT ERROR|Parse Error" $L
true
