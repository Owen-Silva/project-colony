#!/usr/bin/env bash
# small-8: tools/qa/far_cost.gd, then the lockstep slices' cost in a big town with walls (tools/bigtown_bench.gd).
# Judge by "FAR COST done", the "BT slices" / "BT family" lines and "script errors: 0".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
L=/tmp/far_cost.log
"$G" --headless --path . -s tools/qa/far_cost.gd 2>&1 | grep -E "^FAR COST|ERROR" | head -60 | tee $L
for n in ${BT_SIZES:-500}; do
	echo "size $n"
	BT_POP=$n BT_WALLS=${BT_WALLS:-1500} "$G" --headless --path . -s tools/bigtown_bench.gd 2>&1 | grep -E "^BT |SCRIPT ERROR" | tee -a $L
done
BT_POP=200 BT_CHARTER=1 "$G" --headless --path . -s tools/bigtown_bench.gd 2>&1 | grep -E "^BT (charter|slices|family)|SCRIPT ERROR" | tee -a $L
echo "script errors: $(grep -c 'SCRIPT ERROR' $L)"
