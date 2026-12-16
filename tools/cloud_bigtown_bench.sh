#!/usr/bin/env bash
# Lane fs-perf: big-town tick cost + night-skip wall time (tools/bigtown_bench.gd), base vs head on ONE runner (relative
# numbers only). BASE_SHA (default 1460a848, lane/v022-int's friends-server candidate) is checked out in a side worktree
# and gets this commit's bench script; sizes BT_SIZES (default "150 300 500" colonists, BT_PLAYERS colonies, default 4)
# run alternately base / head BT_RUNS times (default 2). BT_PROF=1 adds one profiled run per size for each side in
# BT_PROF_SIDES (default "base head"; BT prof lines).
# Prints "AB size=N side=base|head run=i" then the BT lines; ends with "BT hashes" (base and head must match per size)
# and "script errors: N".
# cloudtest --committed --fetch-depth 0 --timeout 60 --setup "<godot setup>" -- "bash tools/cloud_bigtown_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE_SHA:-1460a848}
SIZES=${BT_SIZES:-150 300 500}
RUNS=${BT_RUNS:-2}
git worktree add -q /tmp/base "$BASE" 2>&1 | tail -2
cp tools/bigtown_bench.gd /tmp/base/tools/bigtown_bench.gd
$G --headless --path . --import >/dev/null 2>&1
$G --headless --path /tmp/base --import >/dev/null 2>&1
LOG=/tmp/bt.log
: >$LOG
for n in $SIZES; do
	for i in $(seq 1 "$RUNS"); do
		for side in base head; do
			P=.; [ "$side" = base ] && P=/tmp/base
			echo "AB size=$n side=$side run=$i" | tee -a $LOG
			BT_POP=$n BT_PROF=0 $G --headless --path $P -s tools/bigtown_bench.gd 2>&1 | grep -E "^BT |SCRIPT ERROR" | tee -a $LOG
		done
	done
	if [ "${BT_PROF:-0}" = 1 ]; then
		for side in ${BT_PROF_SIDES:-base head}; do
			P=.; [ "$side" = base ] && P=/tmp/base
			echo "PROF size=$n side=$side" | tee -a $LOG
			BT_POP=$n BT_PROF=1 $G --headless --path $P -s tools/bigtown_bench.gd 2>&1 | grep -E "^BT (prof|xprof|spike|day|night|skip|slices)|SCRIPT ERROR" | tee -a $LOG
		done
	fi
done
echo "BT table (one line per run: size side day avg/p95/max us | night us/tick, turn avg/p95/max ms | skip wall s):"
awk '/^AB size=/{split($2,a,"=");split($3,b,"=");sz=a[2];sd=b[2]}
/^BT day /{d=$4" "$5" "$6}
/^BT night /{nt=$4" "$7" "$8" "$9}
/^BT skip /{print "  T size=" sz " side=" sd " day " d " | night " nt " | skip " $3 " " $5}' $LOG
echo "BT hashes:"
awk '/^AB size=/{split($2,a,"=");split($3,b,"=");sz=a[2];sd=b[2]} /^BT end/{print "  size=" sz " side=" sd " " $0}' $LOG | sort -u
echo "script errors: $(grep -c 'SCRIPT ERROR' $LOG)"
