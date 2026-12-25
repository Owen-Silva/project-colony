#!/usr/bin/env bash
# Are the tests of the space screen repairs worth anything? Takes each repair out of the game, one at a time, each
# in a copy of the tree (nothing cut is ever committed), and runs tests/test_space_orders_ui.gd (or the file named last in
# the cut): every cut must turn ITS OWN test RED. "none tallfade" as $1 = only those. Cloud only. Judge by the closing "SCREENS RED GATE OK|BAD".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
ROOT=$PWD
mkdir -p shots/red
cat > red_cut.py <<'P'
import io, sys
# name: (the test that must be red, file, old text, new text[, test file]); the old text must be there exactly once
COL = ("scene_test_landing_colours_are_the_planets_own", "ui/landing_picker.gd")
CUTS = {
	"home": ("scene_test_space_home_from_a_pad", "ui/pad_panel.gd", "not always and not bool(f.on)", "not always"),
	"unload": ("scene_test_space_unload_on_the_pad", "game/space_ui.gd", "main._enqueue_ui_command(Commands.space_unload(main.sim.tick, pad))", "pass"),
	"squads": ("scene_test_space_squad_goes_along", "ui/load_screen.gd", 'want["squads"] = plan.squads.duplicate()', "pass"),
	"hero": ("scene_test_space_squad_goes_along", "ui/load_screen.gd", "if not aboard_now and at != _uni.id_of(_sim):", "if false:"),
	"hints": ("scene_test_space_hints_once", "game/space_ui.gd", 'cf.set_value("hints", key, true)', "pass"),
	"words": ("test_space_refusals_say_what_to_do", "sim/space/manifest.gd", '"You are not on this planet. Fly there first, or leave your hero off."', '"You are not on this planet."'),
	"place": ("scene_test_space_change_place", "game/space_ui.gd", "if int(r.phase) == 1:", "if false:"),
	"rename": ("scene_test_space_rename_ship", "ui/waypoint_dialog.gd", "_named.call(nm)", "pass"),
	"strip": ("scene_test_space_strip_knows_the_panel", "game/main.gd", "squad_chips.beside.append(hud_colony.panel)", "pass"),
	"ahead": ("scene_test_space_change_place", "game/space_ui.gd", "Bake.begin_for(world)", "pass"),
	"own": COL + ("_look = BiomeBake.plan_for(_search.world)", "_look = BiomeBake.current()", "test_landing_colours"),
	"deep": COL + ("if deep[y * N + x] != 0:", "if false:", "test_landing_colours"),
	"news": ("scene_test_space_news_waits_for_the_screen", "game/space_ui.gd", "main.hud.more_screens = [load_screen, space_map, picker, route_screen]", "pass"),
	"hintwait": ("scene_test_space_hints_once", "game/space_ui.gd", "main.selected_id != 0 or card.is_open()", "false"),
	"hintgone": ("scene_test_space_hints_once", "game/space_ui.gd", "main.hud.drop_notice(HINTS[_hint_up][0])", "pass"),
	"packbar": ("scene_test_space_pad_panel_off_the_pack_bar", "ui/colony_hud.gd", "elif pad_row != null and pad_row.visible and", "elif false and"),
	"hintline": ("scene_test_space_hint_off_the_red_line", "game/main.gd", "hud.notice_off_banner()", "pass"),
	"tip": ("scene_test_space_rename_ship", "game/space_ui.gd", 'card.title.tooltip_text = ""', "pass"),
	"stay": ("scene_test_space_stay_behind", "game/space_ui.gd", "if not _left_behind(id, body, to):", "if true:"),
	"short": ("scene_test_space_pack_says_short", "ui/load_screen.gd", "_short = short_line(plan)", '_short = ""'),
	"phone": ("scene_test_space_load_on_a_phone", "ui/load_screen.gd", "	if _fit_phone(vp):", "	if false:"),
	"wide": ("scene_test_space_load_on_a_phone", "ui/load_screen.gd", "_side.size_flags_horizontal = _grid.size_flags_horizontal", "pass"),
	"twolines": ("scene_test_space_load_on_a_phone", "ui/load_screen.gd", "		_two_lines(true)", "		pass"),
	"twowide": ("scene_test_space_load_on_a_phone", "ui/load_screen.gd", "two.size_flags_horizontal = Control.SIZE_EXPAND_FILL", "pass"),
	"pagebar": ("scene_test_space_load_on_a_phone", "ui/load_screen.gd", 'override(&"margin_right", PAGE_BAR * GT.ui_scale)', 'override(&"margin_right", 0)'),
	"padlost": ("test_flights_a_lost_pad_leaves_the_way_home", "sim/space/flights.gd", 'if b == null and int(r.get("fuel", 0)) > 0:', "if false:", "test_space_flights"),
	"guide": ("test_helper_guide_tells_who_stays_behind", "tools/helper_guide_text.gd", "without your hero, the game asks first", "without your hero", "test_helper_guide"),
	"tallfade": ("scene_test_prewarm_draws_the_tall_fade", "game/prewarm.gd", 'if parts.contains("f"):', "if false:", "test_prewarm"),
	"stale": COL + ("_stale[c] = true", "pass", "test_landing_colours"),
}
what = sys.argv[1]
if what == "names":
	print("none " + " ".join(CUTS))
elif what == "test":
	print(CUTS[sys.argv[2]][0] if sys.argv[2] in CUTS else "")
elif what == "file":
	print((CUTS.get(sys.argv[2], ()) + ("",) * 5)[4] or "test_space_orders_ui")
elif sys.argv[2] != "none":
	_own, path, a, b = CUTS[sys.argv[2]][:4]
	s = io.open(path, encoding="utf-8", newline="").read()
	if s.count(a) != 1:
		sys.exit("CUT BAD %s in %s: found %d times" % (sys.argv[2], path, s.count(a)))
	io.open(path, "w", encoding="utf-8", newline="").write(s.replace(a, b))
P
one() {
	local k=$1 d=/tmp/red_$1 log=$ROOT/shots/red/$1.log own file sum fails v
	own=$(python3 "$ROOT/red_cut.py" test "$k")
	file=$(python3 "$ROOT/red_cut.py" file "$k")
	rm -rf "$d"
	mkdir -p "$d/home" && cp -r "$ROOT/." "$d/tree" && cd "$d/tree" || exit 1
	python3 "$ROOT/red_cut.py" cut "$k" || { echo "== $k: BAD (not cut)"; return; }
	XDG_DATA_HOME=$d/home COLONY_TEST_ONLY=$file timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "$log"
	sum=$(grep -aE '^[0-9]+ passed' "$log" | tail -1)
	fails=$(grep -aE '^FAIL' "$log" | sed -E 's/.*:((scene_)?test_[a-z0-9_]+).*/\1/' | sort -u | tr '\n' ' ')
	v=GREEN
	[ -n "${fails// /}" ] && v=RED
	if [ $v = RED ] && [ -n "$own" ]; then
		case " $fails" in *" $own "*) ;; *) v="WRONG (its own test stayed green)" ;; esac
	fi
	{ [ -z "$sum" ] || grep -aqE "Parse Error|Compile Error" "$log"; } && v="BAD (did not run)"
	echo "== $k: $v | wants ${own:-nothing} | ${sum:-no summary} | script errors $(grep -ac 'SCRIPT ERROR' "$log") | $fails"
	cd "$ROOT" && rm -rf "$d"
}
export -f one
export G ROOT
NAMES=${1:-$(python3 red_cut.py names)} || exit 1
echo "$NAMES" | tr ' ' '\n' | xargs -P 3 -I{} bash -c 'one {}' | tee shots/red/result.txt
want=$(($(echo "$NAMES" | wc -w) - 1))
red=$(grep -c ': RED' shots/red/result.txt)
echo "red as they should be: $red of $want"
echo "SCREENS RED GATE $(grep -q '^== none: GREEN' shots/red/result.txt && [ "$red" = "$want" ] && echo OK || echo BAD)"
