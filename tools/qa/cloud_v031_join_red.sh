#!/usr/bin/env bash
# v0.3.1 join, cloud only: with a repair taken out its test must FAIL. Breaks this checkout (never commit the result):
# the dead man's place in _squad_front, the side of a tile two armies share, the bigger home of a full family, hiring,
# who may climb into a tower, his place there after retraining, the supply rows of squads long gone.
# Judge by "V031 JOIN RED PROOFS red=11 of 11" and the script errors on that line.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/join_red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
python3 - <<'PY' || exit 1
def cut(p, *pairs):
    s = open(p, encoding="utf-8", newline="").read()
    for a, b, n in pairs:
        assert s.count(a) == n, (p, a, s.count(a))
        s = s.replace(a, b)
    open(p, "w", encoding="utf-8", newline="").write(s)
cut("sim/army/army.gd", ("if state[w] != AD.St.FIGHT or v < 0 or state[v] == AD.St.FREE:", "if state[w] != AD.St.FIGHT or v < 0:", 2),
    ("if v >= 0 and state[v] != AD.St.FREE:", "if v >= 0:", 1),
    ("if o != 0 and ((o >> 16) != fac + 1 or _mix.has(k)):", "if false:", 1))
cut("sim/citizens/choices.gd", ("if home_bid == 0 or (beds < want and not home_up):", "if home_bid == 0 or (beds < n_members and not home_up):", 1))
cut("sim/citizens/jobs.gd", ("func hire(c, aid: int, bid: int, w: int, day: int) -> void:", "func hire(c, aid: int, bid: int, w: int, day: int) -> void:\n\treturn", 1))
cut("sim/army/commands_army.gd", ("if not (int(army.cls[u]) in AD.CLIMBERS):", "if false:", 1))
cut("sim/colony_army.gd", ("if tw >= 0:", "if false:", 1), ("if tw >= 0 and CommandsArmy", "if false and CommandsArmy", 1),
    ('if why == "" and army.defences != null and', 'if false and', 1))
cut("sim/army/supply.gd", ("\t_forget_late()\n", "\tpass\n", 2))
cut("ui/army_screen.gd", ("w = CA.retrain_block(a, u, ci)", "pass", 1))
PY
for f in test_army_dead_target test_cit_grow test_citizens_jobs_balance test_army_tower_kinds test_army_supply; do
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$f timeout 1800 "$G" --headless --path . -s tests/run_tests.gd >"$OUT/$f.log" 2>&1
	grep -E "^ *(PASS|FAIL) |^  \[|good [0-9]+ of" "$OUT/$f.log" | cut -c1-330
done
n=0
for t in test_front_after_the_target_fell test_two_sides_on_one_tile test_the_first_one_there_falls \
	test_cit_grow_full_home_builds_then_has_a_child test_jobs_balance_town_hires \
		test_tower_takes_only_the_cards_kinds test_tower_mixed_order_takes_the_men_only test_tower_retrain_keeps_his_place \
		test_tower_retrain_to_a_kind_that_cannot_climb scene_test_tower_retrain_button_says_the_same \
		test_army_supply_empty_forgets_the_rows_of_the_gone; do
	if grep -qhE "^ *FAIL .*:$t " "$OUT"/test_*.log; then n=$((n + 1)); else echo "GREEN (bad): $t"; fi
done
echo "V031 JOIN RED PROOFS red=$n of 11, script errors $(cat "$OUT"/test_*.log | grep -cE 'SCRIPT ERROR|Parse Error|Error calling method')"
