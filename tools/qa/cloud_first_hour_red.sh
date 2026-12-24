#!/usr/bin/env bash
# Lane first-hour, cloud only: every main new test of the lane must FAIL when its repair is taken out. Breaks this
# checkout (never commit the result), runs the six test files and lists each expected test as RED (good) or GREEN (bad).
# Judge by "FIRST HOUR RED PROOFS red=21 of 21".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
python3 - <<'PY' || exit 1
def cut(p, *pairs):
    s = open(p, encoding="utf-8", newline="").read()
    for a, b in pairs:
        assert s.count(a) == 1, (p, a, s.count(a))
        s = s.replace(a, b)
    open(p, "w", encoding="utf-8", newline="").write(s)
def off(head, give=""):
    return (head, head + "\n\treturn" + (" " + give if give else ""))
cut("sim/goals.gd", off("static func can_get(c, r: int, need: int, cnt: Dictionary) -> bool:", "true"),
    ('for id: String in ["charter", "company"]:', "for id: String in []:"))
cut("sim/citizens/citizens.gd", off("func _gift_news() -> void:"), ("return keep > 0 and int(pub", "return false and int(pub"))
cut("sim/citizens/view_api.gd", ("\tif lacks.is_empty():", "\tif false:"), ("if not c.hh.is_alive(own):", "if false:"),
    ("\tif in_store:", "\tif false:"))
cut("game/main.gd", off('func refusal_words(err: String, pre := "") -> String:', "pre + err"),
    ("and not settings.join_told:", "and false:"))
cut("game/sleep.gd", ("if n >= TELL_NIGHTS:", "if n >= 99:"))
cut("ui/diplo_screen.gd", ("\tpact_why.text = say\n\tpact_why.visible = say != \"\"",
    "\tpact_why.text = say if say != \"\" else no\n\tpact_why.visible = pact_why.text != \"\""))
cut("ui/survival_hud.gd", ('"Cold! Health %d" % hp if cold', '"Cold! %d/%d" % [hp, Defs.HERO_HP] if cold'),
    off("func _bar_follow() -> void:"), ("\tclock_label.tooltip_text = DAY_TIP", "\tpass"))
cut("game/citizen_view.gd", ("\tif sl != null:", "\tif false:"), ("out.append_array(wm.mark_rects())", "pass"))
cut("ui/hud.gd", ("\t\t\t_notice_between(keep, bars, view)", "\t\t\tbox.visible = false"))
cut("ui/title_menu.gd", ("\tWholeRows.watch(mo)", "\tpass"))
cut("game/landing_cover.gd", ("\tbg.add_child(note(sz))", "\tpass"))
s = open("ui/inventory.gd", encoding="utf-8", newline="").read()
assert s.count("press 1 twice") == 2
open("ui/inventory.gd", "w", encoding="utf-8", newline="").write(s.replace("press 1 twice", "press 1"))
cut("game/alerts.gd", ("var hot := _new_fires(c)", 'var hot := ""'), ("var lost := _new_robberies(s)", "var lost := 0"),
    ("\tif n <= stage:", "\tif true:"))
cut("sim/hazards.gd", ('if bolt else "Fire!', 'if false else "Fire!'))
print("RED: every repair is taken out")
PY
git diff --stat | tail -1
export G OUT
run() {
	XDG_DATA_HOME="$OUT/home_$1" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY="$1" timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 >"$OUT/$1.log"
}
export -f run
printf '%s\n' test_first_hour test_goals test_mp_view_ui test_qol test_diplo_screen test_playfix_1222 | xargs -P 4 -I{} bash -c 'run {}'
red=0; n=0
while read -r t; do
	n=$((n + 1))
	if cat "$OUT"/*.log | grep -qE "^FAIL [a-z0-9_.]*:$t( |\$)"; then
		red=$((red + 1)); echo "RED   $t: $(cat "$OUT"/*.log | grep -m1 -F ":$t]" | sed -E 's/^ *\[[^]]*\] *//' | cut -c1-170)"
	else
		echo "GREEN $t $(cat "$OUT"/*.log | grep -m1 -E "^PASS [a-z0-9_.]*:$t( |\$)" || echo '(did not run)')"
	fi
done <<'LIST'
test_goals_offer_only_what_the_town_can_make
test_goals_charter_and_company_when_ready
test_landing_logs_go_to_the_first_shelters
test_first_woodcutter_stays_affordable
test_waiting_family_site_says_what_helps
test_site_words_after_the_charter_and_for_a_gone_family
scene_test_too_far_says_the_rule_and_the_way_home
scene_test_mp_view_ui_first_join_tells_the_land_rule
scene_test_qol_sleep_says_why_not
scene_test_couriers_line_only_by_its_buttons
scene_test_health_words_keep_off_the_heart
scene_test_goods_bar_follows_a_wider_clock_card
scene_test_site_words_keep_off_the_sleep_card_and_markers
scene_test_card_fits_between_the_goals_and_the_map
scene_test_more_options_shows_whole_rows
scene_test_loading_cover_says_what_goes_on
scene_test_clock_tells_when_a_day_starts
scene_test_picker_note_is_what_the_keys_do
scene_test_fire_card_comes_once_and_names_the_cause
scene_test_robbery_card_tells_the_loss_once
scene_test_stage_cards_come_once
LIST
echo "== other tests that failed"
cat "$OUT"/*.log | grep -E "^FAIL" | cut -c1-140
cat "$OUT"/*.log | grep -hE "passed, [0-9]+ failed"
echo "parse errors: $(cat "$OUT"/*.log | grep -c 'Parse Error')"
echo "FIRST HOUR RED PROOFS red=$red of $n"
[ "$red" = "$n" ]
