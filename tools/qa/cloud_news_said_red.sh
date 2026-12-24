#!/usr/bin/env bash
# Lane news-said, cloud only: each new test must FAIL when its own repair is taken out. One repair at a time: break this
# checkout (never commit the result), run tests/test_news_said.gd, list the tests that went red, put the file back.
# Judge by "NEWS RED PROOFS red=N of N". A pair counts only if its test is green on the whole tree and fails on a check of
# its own (its message is printed), not on a script error.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import.log || exit 1
cat > /tmp/cut.py <<'PY'
import sys
CUTS = {
 "newest_only": ("game/main.gd", "\tfor i in sim.events.size():\n\t\tif mp and not MeView.event_is_mine(sim, i, me):\n\t\t\tcontinue\n\t\tvar raw",
    "\tfor i in range(maxi(0, sim.events.size() - 1), sim.events.size()):\n\t\tif mp and not MeView.event_is_mine(sim, i, me):\n\t\t\tcontinue\n\t\tvar raw"),
 "no_collapse": ("ui/hud.gd", "\t\tif w[0] == msg:\n\t\t\tw[3]", "\t\tif false:\n\t\t\tw[3]"),
 "no_limit": ("ui/hud.gd", "\twhile _say.size() > SAY_MAX:", "\twhile false:"),
 "answers_wait": ("game/main.gd", "if not answered and ANSWERS.any(func(a): return raw.begins_with(a)):", "if false:"),
 "no_unsay": ("ui/hud.gd", "func drop_toast(msg: String) -> void:\n\t_unsay(msg)", "func drop_toast(msg: String) -> void:"),
 "old_world_talks": ("game/main.gd", "\t\thud.clear_news()", "\t\tpass"),
 "no_war_cards": ("game/alerts.gd", "\tvar war := _new_war(s)", "\tvar war: Array = []"),
 "cards_do_not_wait": ("ui/hud.gd", "\tif _notice_until > 0 and now < _notice_until and now - _notice_from < CARD_MIN_MS:\n\t\treturn", "\tpass"),
 "load_not_silent": ("game/alerts.gd", "\t_notice.clear()\n\t_new_war(s)", "\t_notice.clear()"),
 "all_players_wars": ("game/alerts.gd", "\t\tif key % 8 != me:\n\t\t\tcontinue\n\t\tvar cid", "\t\tif false:\n\t\t\tcontinue\n\t\tvar cid"),
 "no_papers": ("game/alerts.gd", "\t_papers(s, out)\n", ""),
 "no_outposts": ("game/alerts.gd", "\t_outposts(s, out)\n", ""),
 "no_pacts": ("game/alerts.gd", "\t_pacts(s, out)\n", ""),
 "dead_button": ("ui/hud.gd", "\tif act.is_valid():\n\t\tact.call()", "\tpass"),
 "stage_cuts_in": ("game/alerts.gd", "\t\tmain.hud.card(\"Stage %d reached\"", "\t\tmain.hud.notice(\"Stage %d reached\""),
 "stage_needs_a_line": ("ui/hud.gd", "\t\tif line != \"\" or not c.line is Callable:", "\t\tif line != \"\":"),
 "map_not_centred": ("game/main.gd", "\t\tpress_menu(menus.slot_of(\"map\"))\n\t_army_ui_look(tx, ty)", "\t\tpress_menu(menus.slot_of(\"map\"))"),
}
p, a, b = CUTS[sys.argv[1]]
s = open(p, encoding="utf-8", newline="").read()
assert s.count(a) == 1, (sys.argv[1], p, s.count(a))
open(p, "w", encoding="utf-8", newline="").write(s.replace(a, b))
PY
run() { XDG_DATA_HOME="$PWD/home_$1" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_news_said timeout 300 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "red_$1.log"; }
run whole
echo "whole tree: $(grep -cE '^PASS ' red_whole.log) green, $(grep -cE '^FAIL ' red_whole.log) red"
red=0; n=0
while read -r c t; do
	n=$((n + 1))
	python3 /tmp/cut.py "$c" || { echo "GREEN $t ($c: the cut did not fit)"; continue; }
	run "$c"
	git checkout -q -- game ui
	if grep -qE "^PASS [a-z0-9_.]*:$t( |\$)" red_whole.log && grep -qE "^FAIL [a-z0-9_.]*:$t( |\$)" "red_$c.log" && grep -qF ":$t]" "red_$c.log" && ! grep -qE "Parse Error|SCRIPT ERROR" "red_$c.log"; then
		red=$((red + 1)); echo "RED   $c -> $t: $(grep -m1 -F ":$t]" "red_$c.log" | sed -E 's/^ *\[[^]]*\] *//' | cut -c1-170)"
	else
		echo "GREEN $c -> $t"
	fi
	echo "      all red: $(grep -oE "^FAIL [a-z0-9_.]*:[a-z0-9_]*" "red_$c.log" | sed 's/.*://' | tr '\n' ' ') errors=$(grep -cE 'SCRIPT ERROR|Parse Error' "red_$c.log")"
done <<'LIST'
newest_only scene_test_news_batch_of_four_is_all_seen
no_collapse scene_test_news_same_words_are_one_message
no_limit scene_test_news_crowd_drops_the_oldest_unimportant
answers_wait scene_test_news_a_refusal_shows_at_once
no_unsay scene_test_news_dropped_words_do_not_come_back
old_world_talks scene_test_news_of_the_last_world_is_over
no_war_cards scene_test_news_war_each_step_is_one_card
cards_do_not_wait scene_test_news_war_cards_wait_for_each_other
cards_do_not_wait scene_test_news_fire_and_robbery_both
load_not_silent scene_test_news_war_load_is_silent
all_players_wars scene_test_news_war_guest_sees_his_own
no_papers scene_test_news_war_ends_and_losses
no_outposts scene_test_news_war_ends_and_losses
no_pacts scene_test_news_war_guest_sees_his_own
dead_button scene_test_news_war_button_opens_the_desk
map_not_centred scene_test_news_war_button_shows_the_army
stage_cuts_in scene_test_news_stage_card_waits_in_the_same_line
stage_needs_a_line scene_test_news_stage_card_waits_in_the_same_line
LIST
echo "NEWS RED PROOFS red=$red of $n"
[ "$red" = "$n" ]
