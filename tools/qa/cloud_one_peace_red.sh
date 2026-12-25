#!/usr/bin/env bash
# One peace, red proofs: takes one part of the repair out at a time and runs tests/test_one_peace.gd; each must fail.
# The tree must be imported. ONLY=<part of a name> proves just those rules. Judge by "REDPROOF OK|BAD <how many rules>".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bad=0 ran=0
prove() { # <name> <file> <sed command> <test that must fail>
	case "$1" in *"${ONLY:-}"*) ran=$((ran + 1)) ;; *) return ;; esac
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
prove "the desk asks the planet" ui/diplo_screen.gd '/^func _pact_afar(/a\	return false' test_one_peace_with_who_lost_his_town_at_home
prove "a new town has no masks" sim/sim.gd '/^\t_rel_key = 1 if _rel_key > 0/d' test_one_peace_a_town_founded_later
prove "a peace over in the sleep is forgotten" sim/space/rest.gd 's/_calm(got.sim, .*/_calm(got.sim)/' test_one_peace_made_and_over_while_it_slept
prove "a sleeping war outlives the peace" sim/space/rest.gd '/^static func pact_made(/a\	return' test_one_peace_ends_the_war_it_sleeps_with
prove "old sleepers have no record" sim/space/universe.gd 's/^\tif old: .*/\tif false:/' test_one_peace_an_old_alliance_asleep
prove "a day of notice of its own" sim/space/universe.gd 's/^\t\tif s.relations.notice_left(s.tick) != left:/\t\tif false:/' test_one_peace_the_notice_is_homes
prove "shields at home count there" ui/players_panel.gd 's/^\tif here != s and .*/\tif false:/' test_one_peace_protected_at_home_only
prove "home does not hear of the fight there" sim/space/universe.gd 's/^\tr.foes_away = .*/\tpass/' test_one_peace_offered_at_home_too
prove "peace is offered with no fight" ui/players_panel.gd 's/ or r.foes_afar(me, pid))):/ or true)):/' test_one_peace_offered_at_home_too
prove "a ban hides Break" ui/players_panel.gd 's/^\tif banned and k == Rel.PACT_NONE:/\tif banned:/' test_one_peace_a_banned_ally_can_be_left
[ $ran = 0 ] && bad=1
echo "REDPROOF $([ $bad = 0 ] && echo OK || echo BAD) $ran rules"
