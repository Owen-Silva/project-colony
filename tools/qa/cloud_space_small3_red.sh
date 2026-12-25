#!/usr/bin/env bash
# Lane space-small-3, cloud only: each test must FAIL with the old line back (never commit the result).
# Judge by "CUT RED PROOFS red=11 of 11".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 $G --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -q "PARSE GATE OK" parse.log || { grep -aE "PARSE|Parse Error" parse.log | head -20; echo "RED BAD (a script does not load)"; exit 1; }
red=0; n=0
cut_red() { # name, file, sed script, test file, test
	n=$((n + 1)); sed -i -E "$3" "$2"
	if git diff --quiet -- "$2"; then echo "GREEN $1: nothing cut"; return; fi
	[ -f "red_whole_$4.log" ] || { git diff -- "$2" > one.patch; git checkout -q -- "$2"; run "whole_$4" "$4"; git apply one.patch; }
	run "cut_$1" "$4"; git checkout -q -- "$2"
	e=$(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' "red_cut_$1.log")
	if grep -qE "^PASS [a-z0-9_.]*:$5( |\$)" "red_whole_$4.log" && grep -qE "^FAIL [a-z0-9_.]*:$5( |\$)" "red_cut_$1.log" && [ "$e" = 0 ]; then
		red=$((red + 1)); echo "RED   $1 -> $5: $(grep -m1 -F ":$5]" "red_cut_$1.log" | cut -c1-260)"
	else
		echo "GREEN $1 -> $5 errors=$e"; grep -hE "SCRIPT ERROR|Parse Error|Error calling method|^(PASS|FAIL) .*:$5( |\$)" -A 2 "red_whole_$4.log" "red_cut_$1.log" | cut -c1-240 | head -12
	fi
}
run() { XDG_DATA_HOME="$PWD/home_$1" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$2 timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "red_$1.log"; }
T=test_space_small3
cut_red ship_card ui/ship_card.gd 's/ \+ _hud\.badge_rects\(\)$/ + [_hud.badge_rect()]/' $T scene_test_small3_badges_off_the_cards
cut_red panel ui/colony_hud.gd 's/^(\tvar tops: Array = .*) \+ badge_rects\(\)$/\1 + [badge_rect()]/' $T scene_test_small3_badges_off_the_cards
cut_red tooltip ui/mp_confirm.gd '/GameTheme\.hide_tooltips/s/GameTheme.*/pass/' $T scene_test_small3_question_drops_the_tooltip
cut_red late_tooltip ui/mp_confirm.gd 's/^\t\ttip\.hide\(\).*/\t\tpass/' $T scene_test_small3_question_drops_the_tooltip
cut_red badge_row ui/hud.gd 's/^(\t\t\tif t\.has_area\(\)) and t\.intersects\(r\):$/\1 and false:/' $T scene_test_small3_badges_off_the_cards
cut_red narrower game/main.gd '/^\thud\.place_chips\(badge_moved\)$/d' $T scene_test_small3_badges_off_the_cards
cut_red line_badges ui/hud.gd '/^\tplace_chips\(_chip_moved\)$/d' $T scene_test_small3_badges_off_the_red_line
cut_red line_goals ui/goal_cards.gd 's/ or _line_rect\(\) != _line$//' $T scene_test_small3_badges_off_the_red_line
cut_red paused ui/hud.gd '/^\t\t\tkeep\.append\(status_label\.get_global_rect\(\)\)$/s/keep.*/pass/' $T scene_test_small3_hint_off_paused
cut_red close ui/diplo_screen.gd 's/^\t\t_slim_close\(\)$/\t\tpass/' $T scene_test_small3_diplomacy_head_is_flat
cut_red tabs ui/diplo_screen.gd 's/Control\.SIZE_SHRINK_CENTER if least > 0\.0 else Control\.SIZE_FILL/Control.SIZE_FILL/' $T scene_test_small3_diplomacy_head_is_flat
echo "CUT RED PROOFS red=$red of $n"
