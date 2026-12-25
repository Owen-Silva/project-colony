#!/usr/bin/env bash
# Lane closed-in, cloud only (it breaks the tree it runs in): one line of the rule broken at a time, a test of
# tests/test_closed_in.gd must fail. Judge by "CLOSED LINES caught=N of N"; also prints the nine-tile hash of the old rule.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import.log || exit 1
n=0; ok=0
run() { XDG_DATA_HOME="$PWD/home_$1" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_closed_in timeout 900 "$G" --headless --path . -s tests/run_tests.gd > "red_line_$1.log" 2>&1; }
line() { # what, the test that must fail, old text, new text
	n=$((n + 1))
	python3 - "$3" "$4" <<'P' || { echo "NOT PUT IN: $1"; git checkout -q -- sim; return; }
import sys
s = open("sim/colony.gd").read()
sys.exit(1) if s.count(sys.argv[1]) != 1 else open("sim/colony.gd", "w").write(s.replace(sys.argv[1], sys.argv[2]))
P
	run "$n"; git checkout -q -- sim
	local e; e=$(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' "red_line_$n.log")
	if grep -qE "^FAIL [a-z0-9_.]*:test_closed_in_$2( |\$)" "red_line_$n.log" && [ "$e" = 0 ]; then ok=$((ok + 1)); echo "CAUGHT $1"; else echo "MISSED $1 errors=$e"; fi
	echo "      failed: $(grep -oE "^FAIL [a-z0-9_.]*:[a-z0-9_]*" "red_line_$n.log" | sed 's/.*test_closed_in_//' | tr '\n' ' ')"
}
run whole; grep -E "[0-9]+ passed" red_line_whole.log | tail -1; grep -h "nine tiles:" red_line_whole.log
line "waiting people not asked" asked_on_his_tick 'if t.is_empty() or t.k == "shelter":' 'if false:'
line "nobody without a refuge asked" asked_on_his_tick 'if t.is_empty() or t.k == "shelter":' 'if t.is_empty():'
line "not asked after a look for work" asked_on_his_tick $'\t\t\t_ask_out(a)              # lane closed-in\n' ''
line "not asked while he sits the night out" pocket_of_two_at_night 'elif not a.inside:       # lane closed-in' 'elif false:              # lane closed-in'
line "asked in bed" asked_on_his_tick 'elif not a.inside:       # lane closed-in' 'else:                    # lane closed-in'
line "more than one look a tick" two_asked_on_one_tick 'if _ask_due(a) and _out_left > 0 and' 'if _ask_due(a) and'
line "pocket of 9" nine_tiles_nobody_asked 'const OUT_POCKET := 8 ' 'const OUT_POCKET := 9 '
line "pocket of 7" pocket_of_eight 'const OUT_POCKET := 8 ' 'const OUT_POCKET := 7 '
line "no building beside the pocket" islet_is_no_pocket 'if not own or buildings.is_empty():' 'if buildings.is_empty():'
line "one hour length for all" ids_an_hour_apart 'tick % (OUT_ASK + id / OUT_ASK)' 'tick % OUT_ASK'
line "cut off waits for a turn" cut_off_waits_for_nobody ' and _in_pocket(a, Defs.REACH_FLOOD_TILES)):' '):'
line "crate yard counts as a pocket" crate_yard_is_no_pocket $'\t\tif ring.has(k):\n\t\t\treturn false' $'\t\tif false:\n\t\t\treturn false'
git show 109bf2563:sim/colony.gd > sim/colony.gd; run old; git checkout -q -- sim
echo "without the rule: $(grep -h "nine tiles:" red_line_old.log)"
echo "CLOSED LINES caught=$ok of $n"
