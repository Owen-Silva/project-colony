#!/usr/bin/env bash
# tests/test_age_away.gd must be red without each rule of "nobody grows older while the player is away": one line out at a
# time, each in its own copy of the tree, four at once (cloudtest, no screen). Run tools/godot_import.sh first.
# A proof counts only when the test named for it is red; the control is a copy with nothing taken out and must be green
# (without it a test that is always red would "prove" every rule).
# Judge: "AGE CONTROL ok" and "AGE REDS 8 of 8 red".
set -u
H=$PWD
red() {   # name, file, sed expression, the test that must be red
	D=/tmp/age_$1; rm -rf "$D"; cp -r "$H" "$D"; cd "$D" || exit 1
	sed -i "$3" "$2"
	{
		echo "--- AGE RED $1"
		git diff -U0 -- "$2" | grep -E "^[-+][^-+]" | cut -c1-160
		mkdir -p home; HOME=$D/home XDG_DATA_HOME=$D/home COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_age_away timeout 900 ./Godot_v4.7.2-stable_linux.x86_64 --headless --path . -s tests/run_tests.gd >red.txt 2>&1
		grep -cE "SCRIPT ERROR|Parse Error" red.txt | sed 's/^/script errors: /'
		grep -E "^FAIL|^  \[|[0-9] passed" red.txt | cut -c1-220 | head -14
		if [ -z "$3" ]; then
			if grep -qE "[1-9][0-9]* passed, 0 failed" red.txt && ! grep -q "SCRIPT ERROR" red.txt; then echo "AGE CONTROL ok"; else echo "AGE CONTROL BAD"; fi
		elif ! git diff --quiet -- "$2" && ! grep -q "SCRIPT ERROR" red.txt && grep -qE "^FAIL .*:(scene_)?test_age_away_$4 " red.txt; then echo "AGE RED ok $1"; else echo "AGE RED BAD $1"; tail -5 red.txt; fi
	} >out.txt 2>&1
	cat out.txt; cp out.txt "/tmp/age_$1.out"
}
F=sim/families.gd
rm -f /tmp/age_*.out
{
	red 1_never_rests sim/sim.gd 's/var rest := away(colony.pid)/var rest := false/' 200_days &
	red 2_no_grace sim/sim.gd 's/var rest := away(colony.pid)/var rest: bool = not players[colony.pid].present/' not_before &
	red 3_only_the_roll_skipped $F '/^\t\t\trest_day(c.agents\[_cur\], t)$/d' 200_days &
	red 4_births_do_not_wait $F 's/e\[0\] = int(e\[0\]) + 30/pass/' 200_days &
	wait
	red 0_control sim/families.gd '' none &
	red 5_soldiers $F 's/^\t\t\t\trest_day(a, t)$/\t\t\t\tpass/' soldiers &
	red 6_couriers sim/sim.gd 's/Families.rest_day(cr.agent, tick)/pass/' couriers &
	red 7_no_line ui/away_card.gd '/Nobody grew older/s/out.append.*/pass/' card_line &
	red 8_no_scroll ui/away_card.gd 's/var tall := clampf(.*/var tall := want.y/' card_fits &
	wait
}
echo "AGE REDS $(cat /tmp/age_*.out | grep -c '^AGE RED ok') of 8 red"
