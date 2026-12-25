#!/usr/bin/env bash
# Lane power-coal: tools/qa/light_bench.gd in BASE (old) and here (new), three times in turn on one Linux runner.
# Ends with "LB GATE OK|BAD": six "LB DONE" and 0 script errors. Read the numbers yourself.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/tests
L=$PWD/shots/tests/light_bench.log
: >"$L"
git worktree add -q /tmp/lbbase "${BASE:?}" || { echo "LB GATE BAD no base"; exit 1; }
cp tools/qa/light_bench.gd /tmp/lbbase/tools/qa/
bash tools/godot_import.sh "$G" . >/dev/null 2>&1 || { echo "LB GATE BAD import"; exit 1; }
bash tools/godot_import.sh "$G" /tmp/lbbase >/dev/null 2>&1 || { echo "LB GATE BAD import"; exit 1; }
for i in 1 2 3; do
	for side in old new; do
		p=.; [ $side = old ] && p=/tmp/lbbase
		capped "$PWD/shots/tests/lb_$side$i.log" 300 "$G" --headless --path $p -s tools/qa/light_bench.gd
		sed "s/^LB /LB $side /" "shots/tests/lb_$side$i.log" >>"$L"
	done
done
grep -aE "^LB " "$L"
errs=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' "$L")
n=$(grep -acE '^LB (old|new) DONE' "$L")
grep -aE -m 5 -A3 "SCRIPT ERROR|Parse Error|Error calling method" "$L"
echo "LB GATE $([ "$errs" = 0 ] && [ "$n" = 6 ] && echo OK || echo BAD) errors=$errs done=$n"
