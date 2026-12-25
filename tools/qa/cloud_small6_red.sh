#!/usr/bin/env bash
# Lane small-6, cloud only (it breaks the tree it runs in): every script parsed, the named tests ($1, commas), then one
# line of a repair taken out at a time: its test must fall. Judge by "TESTS GATE OK" and "S6 LINE PROOFS red=7 of 7".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/qa/cloud_left_parse.sh all 2>&1 | tail -15 | tee parse_tail.txt
grep -qE "PARSE CHECK files=[0-9]+ ok=[0-9]+ bad=0" parse_tail.txt || { echo "S6 RED BAD parse"; exit 1; }
[ -z "${1:-}" ] || bash tools/qa/cloud_space_tests.sh "$1"
red=0
line() { # <file> <sed> <test file> <test>; a test that falls on the whole tree too proves nothing
	grep -qE "^PASS [a-z0-9_.]*:$4( |\$)" "shots/tests/$3.log" || { echo "NO PROOF $1 -> $4: it does not pass on the whole tree"; return; }
	sed -i "$2" "$1"
	git diff --quiet -- "$1" && echo "S6 the line is not in $1"
	XDG_DATA_HOME="$PWD/home_line_$4" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$3 timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 >line.log
	git checkout -q -- sim ui
	if grep -qE "^FAIL [a-z0-9_.]*:$4( |\$)" line.log && ! grep -qE "SCRIPT ERROR|Parse Error" line.log; then
		red=$((red + 1)); echo "RED line $1 -> $4: $(grep -m1 -F ":$4]" line.log | cut -c1-260)"
	else
		echo "GREEN line $1 -> $4"; grep -E "SCRIPT ERROR|Parse Error" line.log | head -3
	fi
}
# the old line of news for Auto; its cause beside it; a reader that takes the older line; no arrows widened; the desk not looked at
line sim/econ/government.gd 's/News.POL_RESERVE_AUTO, cause,$/News.POL_RESERVE, cause,/' test_reserve_cap scene_test_rescap_auto_news_says_the_towns_rules
line ui/econ/econ_ui.gd 's/== News.POL_RESERVE_AUTO:/== -7:/' test_reserve_cap scene_test_rescap_auto_news_says_the_towns_rules
line sim/econ/government.gd 's/^\(\t*\)by.erase(int(news.ring\[j + 7\]))/\1pass/' test_reserve_cap test_rescap_auto_news_is_never_guessed_his
line sim/econ/government.gd 's/if was_own or old != reserve\[r\]:/if old != reserve[r]:/' test_reserve_cap test_rescap_auto_told_once
line ui/army_screen.gd 's/EconPhone.fingers(EconPhone.parts(picks))/pass/' test_army_ui_v021 scene_test_small6_class_arrows_fit_a_finger
line ui/hud.gd 's/if desk != null and _layer_of(desk) < layer:/if desk != null:/' test_phone_hud scene_test_small6_army_card_and_the_desk
line ui/army_screen.gd 's/ or (vp.x >= 320.0 and GameTheme.scale_for(vp) == 1)//' test_army_ui_v021 scene_test_small6_class_arrows_fit_a_finger
grep -ahE "^SAY small" shots/tests/*.log | cut -c1-260 | head -60
echo "S6 LINE PROOFS red=$red of 7"
