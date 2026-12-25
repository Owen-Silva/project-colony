#!/usr/bin/env bash
# Lane space-small-2, cloud only: each test must FAIL with the old words or the old way back. Needs --fetch-depth 0.
# First the files put back to an older commit (space_small2_red.txt), then three single lines (never commit the result).
# Judge by "LEFT RED PROOFS red=5 of 5" and "CUT RED PROOFS red=3 of 3".
set -u
bash tools/qa/cloud_left_red.sh tools/qa/space_small2_red.txt || exit 1
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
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
		echo "GREEN $1 -> $5 errors=$e"
	fi
}
run() { XDG_DATA_HOME="$PWD/home_$1" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$2 timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "red_$1.log"; }
cut_red go_up game/space_ui.gd 's/^(\t+)_ask_up\(pad\)$/\1_go_up(pad, here())/' test_space_orders_ui scene_test_space_go_up_asks
cut_red send_up ui/orbit_view.gd 's/func\(\): up_wanted\.emit\(id, order\.bind\(up\)\)/order.bind(up)/' test_orbit_joined scene_test_joined_send_up_away_from_home
cut_red hint game/main.gd '/^\t*hud\.notice_off_banner\(\)/d' test_space_orders_ui scene_test_space_hint_off_the_red_line
echo "CUT RED PROOFS red=$red of $n"
