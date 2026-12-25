#!/usr/bin/env bash
# Lane firm-goods, cloud only: what an hour of the economy costs on OLD and on this commit (tools/econ_prof_rest.gd, 200
# companies, contracts flowing), in turns on the same runner. Compare the n= numbers; "FIRM COST" lines are the table.
# cloudtest --committed --fetch-depth 0 --timeout 40 --setup "$SH" -- "OLD=3dda27ed5 bash tools/qa/cloud_firm_cost.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git worktree add -q /tmp/costold "${OLD:-3dda27ed5}" || { echo "FIRM COST BAD no old tree"; exit 1; }
# The old profiler left out two modules, so its save (and the hash) failed: the same repair for the old tree.
sed -i 's/e\.fx, e\.officials\]/e.fx, e.officials, e.freight, e.notables]/' /tmp/costold/tools/econ_prof_rest.gd
grep -q "e.officials, e.freight, e.notables]" /tmp/costold/tools/econ_prof_rest.gd || { echo "FIRM COST BAD old profiler"; exit 1; }
bash tools/godot_import.sh "$G" . /tmp/imp1.log || exit 1
bash tools/godot_import.sh "$G" /tmp/costold /tmp/imp2.log || exit 1
bad=0
for i in 1 2 3; do for side in old new; do for det in 0 1; do
	d=.; [ $side = old ] && d=/tmp/costold
	timeout 500 "$G" --headless --path $d -s tools/econ_prof_rest.gd -- --pop=50000 --firms=200 --warm=288 --hours=576 --works=1 --detail=$det >/tmp/cost.log 2>&1
	e=$(grep -cE "SCRIPT ERROR|Parse Error|Error calling" /tmp/cost.log); [ "$e" = 0 ] && grep -q "^PROF total" /tmp/cost.log || bad=$((bad + 1))
	grep -m3 -A2 -E "SCRIPT ERROR|Parse Error|Error calling" /tmp/cost.log
	grep -E "^PROF (total|market|construction|contracts|gov|firms|hash +all|k\._materials|slot +2 )" /tmp/cost.log | sed "s/^/FIRM COST $side run=$i detail=$det /" | cut -c1-230
done; done; done
echo "FIRM COST GATE bad=$bad"
[ $bad = 0 ]
