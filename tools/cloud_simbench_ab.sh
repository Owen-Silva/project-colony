#!/usr/bin/env bash
# Lane charter-handover perf gate, one cloud run (cloudtest --display, Linux + xvfb + llvmpipe; relative numbers only):
# the seed-77 bench (as tools/cloud_simbench.sh) at BASE_SHA (default 20e4bb30, the lane's base) and at this commit,
# alternating base / head 2x on the same runner; then tools/cit_charter_tickcost.gd (this commit) for the tick cost
# of a citizens town just after signing vs the same town unsigned. Prints "AB side=base|head" + the BENCH lines,
# the CITTICK lines and "script errors: N".
# cloudtest --committed --display --fetch-depth 0 --timeout 30 --setup "<SGL>" -- "bash tools/cloud_simbench_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE_SHA:-20e4bb30}
git worktree add -q /tmp/base "$BASE" 2>&1 | tail -2
$G --headless --path . --import >/dev/null 2>&1
$G --headless --path /tmp/base --import >/dev/null 2>&1
LOG=/tmp/ab.log
: >$LOG
for i in 1 2; do
	for side in base head; do
		P=.; [ "$side" = base ] && P=/tmp/base
		echo "AB side=$side run=$i"
		$G --path $P --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 2>&1 | tee -a $LOG | grep -E "BENCH (result|colony)" | head -6
	done
done
$G --headless --path . -s tools/cit_charter_tickcost.gd 2>&1 | tee -a $LOG | grep -E "CITTICK"
echo "script errors: $(grep -c 'SCRIPT ERROR' $LOG)"
