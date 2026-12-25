#!/usr/bin/env bash
# How long leaving a world waits for the landing search: tools/qa/leave_search_probe.gd (headless). LSP lines are the answer.
# With a commit as argument: the same answers and the wait with the search of that commit too (LSPSAME, "old:"), the tests
# named in $2 (commas), and the red proof of test_leave_search. Needs --fetch-depth 0. Judge by "LSP GATE OK|BAD".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 $G --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head -40
grep -q "PARSE GATE OK" parse.log || { echo "LSP GATE BAD (a script does not load)"; exit 1; }
bad=0
OLD=${1:-}
probe() {   # <name> <LS_SAME>
	LS_SAME=$2 timeout 1200 $G --headless --path . -s tools/qa/leave_search_probe.gd > "ls_$1.log" 2>&1
	grep -aE "^LSP |LSPSAME DONE|SCRIPT ERROR|Parse Error|Error calling|ERROR:|   at:" "ls_$1.log" | sed "s/^/$1: /" | head -90
	grep -qE "LSP DONE|LSPSAME DONE" "ls_$1.log" || bad=1
	grep -qE "SCRIPT ERROR|Parse Error|Error calling" "ls_$1.log" && bad=1
}
probe new 0
if [ -n "$OLD" ]; then
	probe same_new 1
	if [ -n "${2:-}" ]; then
		bash tools/qa/cloud_space_tests.sh "$2" | tee tests.txt
		grep -q "TESTS GATE OK" tests.txt || bad=1
	fi
	echo "== red: no look after the draws"
	sed -i '/Player.land_point(world_seed, 0, w.gen, stop)/{n;N;d}' sim/sim.gd
	git diff --quiet -- sim/sim.gd && { echo "nothing taken out"; bad=1; }
	COLONY_TEST_ONLY=test_landing_stop timeout 900 $G --headless --path . -s tests/run_tests.gd > red0.log 2>&1
	grep -aE "^FAIL|^  \\[|[0-9]+ passed|SCRIPT ERROR|Parse Error" red0.log | cut -c1-300 | head -20
	grep -aqE "on after [0-9]+ looks: nothing to read" red0.log && echo "RED PROOF DRAWS OK" || { echo "no red: the draws"; bad=1; }
	grep -aqE "SCRIPT ERROR|Parse Error" red0.log && { echo "red for the wrong reason"; bad=1; }
	git checkout -q -- sim/sim.gd
	F="game/landing_search.gd sim/sim.gd sim/player.gd sim/space/books.gd sim/space/landing.gd sim/space/universe.gd"
	git checkout -q "$OLD" -- $F || bad=1
	mv tests/test_landing_stop.gd test_landing_stop.away       # it names what the old files do not have
	probe old 0
	probe same_old 1
	grep -a "^LSPSAME" ls_same_new.log > a.txt; grep -a "^LSPSAME" ls_same_old.log > b.txt
	if cmp -s a.txt b.txt && [ "$(wc -l < a.txt)" -gt 200 ]; then echo "SAME ANSWERS $(tail -n 1 a.txt)"; else echo "ANSWERS DIFFER"; diff a.txt b.txt | head -10; bad=1; fi
	COLONY_TEST_ONLY=test_leave_search timeout 900 $G --headless --path . -s tests/run_tests.gd > red.log 2>&1
	grep -aE "^FAIL|^  |[0-9]+ passed|SCRIPT ERROR|Parse Error" red.log | cut -c1-300 | head -20
	grep -aq "the worker ends in less than half" red.log || { echo "no red"; bad=1; }
	grep -aqE "SCRIPT ERROR|Parse Error" red.log && { echo "red for the wrong reason"; bad=1; }
fi
echo "LSP GATE $([ $bad = 0 ] && echo OK || echo BAD)"
[ $bad = 0 ]
