#!/usr/bin/env bash
# Lane cit-bal: which cit-bal change keeps the works crew from filling (test_citizens_answer_a)? Runs that test file
# under variants of the tree (sed toggles, restored after each): head, food-project valuation off, stall off,
# FARM_RING 20, all three off. Judge by the "VARIANT" headers, the CITANSA lines and PASS/FAIL per variant.
# cloudtest --committed --timeout 30 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_crew_probe.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
ONLY=${ONLY:-test_citizens_answer_a}
$G --headless --path . --import >/dev/null 2>&1
F1=sim/citizens/choices.gd; F2=sim/citizens/defs_cit.gd; F3=sim/citizens/planner.gd
cp $F1 /tmp/f1; cp $F2 /tmp/f2; cp $F3 /tmp/f3
off_food() { sed -i 's/if site > 0 and DC.FOOD_KINDS.has(_c.hh.plan_kind\[hid\]):/if false:/' $F1; }
off_stall() { sed -i 's/^const PROJECT_STALL_TICKS := 10800/const PROJECT_STALL_TICKS := 1000000000/' $F2; }
ring20() { sed -i 's/^const FARM_RING := 28/const FARM_RING := 20/' $F3; }
for V in ${VARIANTS:-head food stall ring all}; do
	cp /tmp/f1 $F1; cp /tmp/f2 $F2; cp /tmp/f3 $F3
	case $V in food) off_food;; stall) off_stall;; ring) ring20;; all) off_food; off_stall; ring20;; esac
	echo "=== VARIANT $V (diff lines: $(git diff --numstat | awk '{s+=$1} END {print s+0}'))"
	CIT_CREW_PROBE=${PROBE:-0} COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$ONLY $G --headless --path . -s tests/run_tests.gd 2>&1 \
		| grep -E "^(PASS|FAIL)|^  \[|CITANSA|SCRIPT ERROR|passed, " | cut -c1-600
done
cp /tmp/f1 $F1; cp /tmp/f2 $F2; cp /tmp/f3 $F3
