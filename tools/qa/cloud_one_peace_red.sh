#!/usr/bin/env bash
# One peace, red proofs: takes one part of the repair out at a time and runs tests/test_one_peace.gd; each must fail.
# The tree must be imported. Judge by "REDPROOF OK|BAD".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bad=0
prove() { # <name> <file> <sed command> <test that must fail>
	cp "$2" /tmp/keep.gd
	sed -i "$3" "$2"
	cmp -s "$2" /tmp/keep.gd && { echo "== $1: the line was not found"; bad=1; return; }
	COLONY_TEST_ONLY=test_one_peace timeout 600 "$G" --headless --path . -s tests/run_tests.gd >/tmp/red.log 2>&1
	cp /tmp/keep.gd "$2"
	echo "== $1: $(grep -aE '[0-9]+ passed' /tmp/red.log | tail -1), parse errors $(grep -ac 'Parse Error' /tmp/red.log)"
	grep -aE "^FAIL" /tmp/red.log | cut -c1-160
	grep -aqE "^FAIL .*$4" /tmp/red.log && ! grep -aq "Parse Error" /tmp/red.log || bad=1
}
prove "a table on each planet" sim/army/relations.gd '/^func follow(/a\	return' test_one_peace_at_home_stops_a_siege_there
prove "the order stays on the planet" sim/space/universe.gd 's/^\(const HOME_ONLY.*\), "pact"\]/\1]/' test_one_peace_said_once_wherever_they_stand
prove "attacks there go on" sim/space/universe.gd '/^func _stand_down(/a\	return' test_one_peace_at_home_stops_a_siege_there
prove "attacks go on after a sleep" sim/space/rest.gd '/func _calm(/a\	return' test_one_peace_made_while_it_slept
prove "old tables are left" sim/space/universe.gd '/^func _one_table(/a\	return' test_one_peace_a_save_with_a_table_on_each_planet
prove "the desk asks the planet" ui/diplo_screen.gd '/^func _pact_afar(/a\	return false' test_one_peace_from_the_desk_there
echo "REDPROOF $([ $bad = 0 ] && echo OK || echo BAD)"
