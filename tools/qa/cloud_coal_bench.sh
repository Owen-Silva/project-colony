#!/usr/bin/env bash
# Lane coal-way: tools/qa/coal_bench.gd three times on one Linux runner (after an import). Judge by "CB GATE OK|BAD": no
# "warm" row over 3 ms in at least two of the three runs, three "CB DONE" and 0 script errors.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/tests
L=shots/tests/coal_bench.log
: >$L
good=0
for i in 1 2 3; do
	capped shots/tests/cb_$i.log 900 "$G" --headless --path . -s tools/qa/coal_bench.gd
	cat shots/tests/cb_$i.log >>$L
	grep -aqE "^CB warm .*over_3ms=[1-9]" shots/tests/cb_$i.log || good=$((good + 1))
done
grep -aE "^CB " $L
errs=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' $L)
done_n=$(grep -ac '^CB DONE' $L)
echo "script errors: $errs, done: $done_n of 3, runs with every warm tick under 3 ms: $good of 3"
grep -aE -m 5 -A3 "SCRIPT ERROR|Parse Error|Error calling method" $L
echo "CB GATE $([ "$errs" = 0 ] && [ "$done_n" = 3 ] && [ $good -ge 2 ] && echo OK || echo BAD)"
