#!/usr/bin/env bash
# ships-1224, cloud only: each repair taken out by itself, tests/test_ships_1224.gd must then fail in its own tests and in
# no other. Breaks this checkout while it runs (never commit the result).
# Judge by "SHIPS 1224 RED PROOFS good=9 of 9" and the script errors on that line.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/ships_red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
cat >"$OUT/cut.py" <<'PY'
import sys
CUTS = {
    "b2": ("sim/transport/transport.gd", "if _adrift(v) and not _way_clear(", "if false and not _way_clear("),
    "b4": ("sim/transport/transport.gd", "_arm_feed((_now(sim) if sim != null else 0) - 1)", "_arm_feed(_now(sim) if sim != null else 0)"),
    "b5": ("sim/transport/leg_memo.gd", "if e[2] != sum:", "if e[3] != wv:"),
    "b5near": ("sim/transport/leg_memo.gd", "const NEAR := 3 ", "const NEAR := 0 "),
    "b5keep": ("sim/transport/leg_memo.gd", "if e[2] != sum:", "if e[2] < 0:"),
    "b6": ("sim/trade.gd", "\t\t\tif _way_shut(sim, cv):", "\t\t\tif false:"),
    "b6b": ("sim/trade.gd", "\t\t\t\telif _way_shut(sim, cv):", "\t\t\t\telif false:"),
    "b7": ("sim/cmd_check.gd", "whole(e, -MAX_IN_LIST, MAX_IN_LIST - 1)", "whole(e, -MAX_NUM, MAX_NUM)"),
    "c2": ("ui/transport/lines_panel.gd", "func _check_through() -> void:\n", "func _check_through() -> void:\n\t_check_ver = TradeWay._ver_of(sim.world)\n"),
}
p, a, b = CUTS[sys.argv[1]]
s = open(p, encoding="utf-8", newline="").read()
assert s.count(a) == 1, (p, a, s.count(a))
open(p, "w", encoding="utf-8", newline="").write(s.replace(a, b))
print(p)
PY
run() {
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_ships_1224 timeout 900 "$G" --headless --path . -s tests/run_tests.gd >"$OUT/$1.log" 2>&1
	grep -oE "^ *FAIL .*:[a-z0-9_]+ " "$OUT/$1.log" | sed 's/.*://; s/ *$//' | sort | tr '\n' ' ' | sed 's/ $//'
}
good=0
whole=$(run whole)
echo "whole: failed=[$whole] $(grep -E '[0-9]+ passed, [0-9]+ failed' "$OUT/whole.log" | tail -1)"
while IFS='|' read -r k want; do
	p=$(python3 "$OUT/cut.py" "$k") || { echo "$k: CUT BAD"; continue; }
	got=$(run "$k")
	git checkout -q -- "$p"
	if [ "$got" = "$want" ]; then good=$((good + 1)); r=ok; else r="BAD, wanted [$want]"; fi
	echo "$k out: failed=[$got] $r"
done <<'LIST'
b2|test_b2_far_port_gone test_b2_line_deleted test_b2_look_ahead_same
b4|test_b4_paused_save_at_120
b5|test_b5_cost
b5near|test_b5_same_answers
b5keep|test_b2_look_ahead_same test_b5_same_answers
b6|test_b6_closed_way
b6b|test_b6_closed_at_your_harbour
b7|test_b7_ids_above_32_bits
c2|scene_test_c2_land_behind_the_check
LIST
echo "SHIPS 1224 RED PROOFS good=$good of 9, whole failed=[$whole], script errors $(cat "$OUT"/*.log | grep -cE 'SCRIPT ERROR|Parse Error|Error calling method')"
