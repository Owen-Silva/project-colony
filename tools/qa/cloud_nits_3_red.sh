#!/usr/bin/env bash
# Lane nits-3, cloud only: each test of tests/test_nits_3.gd must FAIL when its own screen's file is put back to the base
# commit. One file at a time (never commit the result). Needs --fetch-depth 0. Judge by "N3 RED PROOFS red=N of N": a pair
# counts only if the test is green on the whole tree and fails on a check of its own, with no script error.
# cloudtest --committed --detach --fetch-depth 0 --timeout 90 --setup "<SH>" -- "bash tools/qa/cloud_nits_3_red.sh"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
BASE=${BASE_SHA:-521ecde62}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git cat-file -e "$BASE^{commit}" || { echo "no base commit $BASE here"; exit 1; }
bash tools/godot_import.sh "$G" . import.log || exit 1
run() { XDG_DATA_HOME="$PWD/home_$1" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_nits_3 timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "red_$1.log"; }
run whole
echo "whole tree: $(grep -cE '^PASS ' red_whole.log) green, $(grep -cE '^FAIL ' red_whole.log) red, errors $(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' red_whole.log)"
grep -E '^  \[|SCRIPT ERROR|Parse Error|Error calling method' red_whole.log | cut -c1-420 | head -60
red=0; n=0
while read -r f x b; do              # b: another commit than the base, for a fault the lane made itself
	n=$((n + 1)); c=$(basename "$f" .gd)
	git show "${b:-$BASE}:$f" > "$f"
	run "$c"
	git checkout -q -- game ui
	e=$(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' "red_$c.log")
	if grep -qE "^PASS [a-z0-9_.]*:$x( |\$)" red_whole.log && grep -qE "^FAIL [a-z0-9_.]*:$x( |\$)" "red_$c.log" && [ "$e" = 0 ]; then
		red=$((red + 1)); echo "RED   $f${b:+ at $b} -> $x: $(grep -m1 -F ":$x]" "red_$c.log" | sed -E 's/^ *\[[^]]*\] *//' | cut -c1-220)"
	else
		echo "GREEN $f -> $x"
	fi
	echo "      all red: $(grep -oE "^FAIL [a-z0-9_.]*:[a-z0-9_]*" "red_$c.log" | sed 's/.*://' | tr '\n' ' ') errors=$e"
done <<'LIST'
ui/trade_screen.gd scene_test_n3_trade_stands_in_a_small_window
ui/trade_screen.gd scene_test_n3_trade_bar_covers_no_button 0d140877b
ui/army_screen.gd scene_test_n3_army_stands_in_a_small_window
ui/army_screen.gd scene_test_n3_army_bar_covers_no_button a481840bc
ui/tech_screen.gd scene_test_n3_research_stands_in_a_small_window
ui/people_screen.gd scene_test_n3_people_stand_in_a_small_window
ui/people_screen.gd scene_test_n3_people_show_every_line_on_a_phone 9bcb49fa2
ui/inventory.gd scene_test_n3_picker_stands_in_a_small_window
ui/storage_screen.gd scene_test_n3_storage_stands_in_a_small_window
game/map_view.gd scene_test_n3_map_key_stands_clear_of_the_bar
ui/colony_hud.gd scene_test_n3_site_title_breaks_between_words
game/waypoint_markers.gd scene_test_n3_pins_stand_clear_of_the_crew_bar
ui/diplo/civ_form.gd scene_test_n3_who_shares_is_not_cut
game/main.gd scene_test_n3_badge_never_over_the_away_card
LIST
echo "N3 RED PROOFS red=$red of $n"
