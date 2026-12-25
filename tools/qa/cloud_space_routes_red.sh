#!/usr/bin/env bash
# Are the cargo route tests worth anything? Takes each rule out of the game, one at a time, each in a copy of the tree
# (nothing cut is ever committed), and runs the tests: every cut must turn ITS OWN test RED.
# Which rules, by the first argument (each group is one cloud run):
#   flights  the hooks in sim/space/flights.gd, one by one and all together, with every test
#   routes   the rules in sim/space/routes.gd and in the files round it; without the 200 trips, which take minutes
#   line2    the repairs after a second reader looked (saves that only read, one pad one route, waiting for ground)
#   cost     a ship on a route is looked at every Routes.STEP ticks: each cut and the whole game three times, one by one
#   screens  tools/qa/space_routes_qa.gd at 1920x1080 (cloudtest --display)
# Cloud only. Judge by the closing "RED GATE OK|BAD <group>".
set -u
GROUP=${1:-flights}
if [ "$GROUP" = screens ] && [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
ROOT=$PWD
mkdir -p shots/red
cat > red_cut.py <<'P'
import io, sys
FL, RT = "sim/space/flights.gd", "sim/space/routes.gd"
# group: {name: (the test that must be red, [(file, old text, new text)])}; the old text must be there exactly once
CUTS = {
"flights": {
	"busy": ("broken_orders", [(FL, "if (body >= 0 and Routes.on(", "if (false and Routes.on(")]),
	"busy_above": ("no_sending_back_by_hand", [(FL, 'or (ty == "space_launch" and Routes.on(', 'or (false and Routes.on(')]),
	"order": ("there_and_back", [(FL, "why = Routes.order(u, pid, cmd)", "pass")]),
	"keeps": ("there_and_back", [(FL, " or Routes.keeps(u, r):", ":")]),
	"launch_empty": ("every_n_days", [(FL, "((r.load as Dictionary).is_empty() and not Routes.on(r))", "(r.load as Dictionary).is_empty()")]),
	"place_empty": ("the_pad_is_lost", [(FL, "\t\tload_ = Routes.BARE", "\t\tpass")]),
	"news_launch": ("there_and_back", [(FL, "\tif not Routes.on(r):  ", "\tif true:  ")]),
	"step": ("there_and_back", [(FL, "Routes.step(u, r)", "pass")]),
	"holds": ("there_and_back", [(FL, ' and not (r.has("route") and Routes.holds(u, r)):', ":")]),
	"near_town": ("an_empty_ship_without_a_pad", [(FL, "out if not out.is_empty() else Routes.BARE", "out")]),
	"land_empty": ("an_empty_ship_without_a_pad", [(FL, "\telif out.is_empty():", "\telif false:")]),
	"news_land": ("there_and_back", [(FL, "sure | (Manifest.QUIET if Routes.on(r) else 0)", "sure")]),
	"land_hand": ("no_landing_by_hand", [(FL, "\tif Routes.on(r):\n\t\treturn Routes.E_BUSY", "\tpass")]),
	"refused": ("a_refused_landing", [(FL, '(" Stop its route to pick a place." if Routes.on(r) else ', '(" Pick another place for your ship: open the map, then Space map." if Routes.on(r) else ')]),
	"news_pad": ("the_rocket_is_news_again", [(FL, "\t\tif Routes.on(r):", "\t\tif false:")]),
},
"routes": {
	"who_stands": ("the_ship_on_the_pad_has_a_name", [(RT, "return _stuck(_who_stands(u, pid, to, pad))", 'return _stuck("pad is taken")')]),
	"no_place_words": ("no_free_place", [(RT, ". Stop the route to pick one", "")]),
	"full_words": ("full_storage_on_a_planet_asleep", [(RT, "if u.tick < int(rt.nx) and int(u.naps[here].wake) < 0:", "if int(rt.w) != 0:")]),
	"full_called": ("full_storage_on_a_planet_asleep", [(RT, "if u.tick < int(rt.nx) and int(u.naps[here].wake) < 0:", "if u.tick < int(rt.nx):")]),
	"full_waits": ("full_storage_on_a_planet_asleep", [(RT, ' if int(rt.w) == 0 else _stuck("it looks for room in the storage")', "")]),
	"short_kept": ("goods_short_on_a_planet_asleep", [(RT, '\t\tif int(rt.w) == 0:\n\t\t\treturn ["Loading" if', '\t\tif true:\n\t\t\treturn ["Loading" if')]),
	"short_call": ("goods_short_on_a_planet_asleep", [(RT, "st[1] == GO or st.size() > 3 or not", "st[1] == GO or not")]),
	"short_words": ("goods_short_on_a_planet_asleep", [(RT, "if u.tick >= int(rt.nx) or int(u.naps[here].wake) >= 0:", "if false:")]),
	"short_fuel": ("goods_short_on_a_planet_asleep", [(RT, '"not enough goods" if int(r.get("fuel", 0)) != 0 else "goods or fuel are missing"', '"not enough goods"')]),
	"stop_all": ("its_player_is_banned", [(RT, "if int(r.pid) == pid and on(r):", "if false:")]),
	"ban_hook": ("its_player_is_banned", [("sim/space/universe.gd", "Rest.Routes.stop_all(self, pid)", "pass")]),
	"loud": ("the_rocket_is_news_again", [(RT, 'b.rk.erase("q")', "pass")]),
	"quiet_pad": ("the_rocket_is_news_again", [("sim/space/pad.gd", ' and not b.rk.has("q")', "")]),
	"keep_back": ("there_and_back", [(RT, "have - int(e[2])", "have")]),
	"wait_for_all": ("there_and_back", [(RT, '\t\t\tif not some:\n\t\t\t\treturn [short, []]\n', ""), (RT, 'if short == "" or not (must and out.is_empty()):', "if true:")]),
	"days": ("every_n_days", [(RT, "if left > 0:", "if false:")]),
	"never_empty": ("every_n_days", [(RT, 'if short == "" or not (must and out.is_empty()):', "if true:")]),
	"people": ("broken_orders", [(RT, "elif _people(r.load):", "elif false:")]),
	"whose_ship": ("broken_orders", [(RT, "var no: String = Manifest.ship_error(u.fleet, id, pid, -1)", 'var no := ""')]),
	"one_on_a_pad": ("says_why_it_waits", [(RT, ' and not b.has("rk") else Vector2i(-1, -1)', " else Vector2i(-1, -1)"),
		(FL, "\t\t\twhy = for_kind(int(r.kind), Manifest.put_error(s, pid, Routes.BARE, at, sure | Manifest.ROOM))", "\t\t\tpass")]),      # two guards for one rule
	"pad_kept": ("flying_the_ship_away_frees_the_pad", [("sim/space/pad.gd", '\tif e == "":\n\t\tb.erase("rk")\n', "")]),
	"near": ("an_empty_ship_without_a_pad", [(RT, "else ground(u, r, s, BARE)", "else at")]),
	"call": ("a_planet_asleep", [(RT, "_call(u, r, here)", "pass")]),
	"call_once_a_day": ("full_storage_on_a_planet_asleep", [(RT, "if u.tick < int(r.route.nx) or int(n.wake) >= 0", "if int(n.wake) >= 0")]),
	"short_wake": ("a_planet_asleep", [("sim/space/rest.gd", "Routes.LEAD if Routes.on(r) else SOON", "SOON")]),
	"one_line_a_day": ("one_line_a_day_when_stuck", [(RT, "(int(rt.told) == 0 or u.tick - int(rt.told) >= Defs.DAY_TICKS)", "true")]),
	"after_a_day": ("one_line_a_day_when_stuck", [(RT, "u.tick - int(rt.w) >= Defs.DAY_TICKS", "true")]),
	"only_online": ("its_player_leaves", [(RT, "u.online(int(r.pid))", "true")]),
	"never_wakes": ("a_planet_that_never_wakes", [(RT, 'return not u.bodies.has(id) and u.naps.has(id) and u.naps[id].has("bad")', "return false")]),
	"busy_home": ("too_many_planets", [(RT, 'if _flights().cap_error(u, pid, there if home else here, false) != "":', "if false:")]),
	"busy_there": ("too_many_planets", [(RT, 'if _flights().cap_error(u, pid, here, false) != "":', "if false:")]),
	"town_there": ("need_a_town_there", [(RT, "\t\treturn E_NO_TOWN", "\t\tpass")]),
	"town_lost": ("the_town_is_lost", [(RT, "if u.population(pid, to) < 0:", "if false:")]),
	"over": ("the_pad_is_lost", [(RT, "_flights().tell(u, int(r.pid), int(r.from), OVER % ship_name(r))", "pass")]),
	"left_stays": ("changed_in_flight", [(RT, 'rt["left"] = int(r.route.left) if r.has("route") else -1', 'rt["left"] = -1')]),
	"save_shape": ("bad_saves", [(RT, "return clean(d) != null", "return true")]),
	"save_hook": ("bad_saves", [("sim/save_system.gd", ' \\\n\t\t\t\tor (r.has("route") and not load("res://sim/space/routes.gd").sound(r.route)):', ":")]),
	"most_goods": ("broken_orders", [(RT, "return out if sum <= Manifest.MAX_GOODS else null", "return out")]),
	"most_days": ("broken_orders", [(RT, "int(out.days) > DAYS_MAX or ", "")]),
	"most_kinds": ("broken_orders", [(RT, " or v.size() > KINDS", "")]),
	"kind_twice": ("broken_orders", [(RT, "seen.has(g) or ", "")]),
	"most_kept": ("broken_orders", [(RT, " or keep > KEEP_MAX", "")]),
	"no_home_pad": ("a_refusal_says_why", [(RT, "return E_HOME_PAD", "pass")]),
	"no_other_pad": ("a_refusal_says_why", [(RT, "return E_OTHER_PAD", "pass")]),
	"no_away_pad": ("a_refusal_says_why", [(RT, "return E_AWAY_PAD", "pass")]),
},
"line2": {
	"save_moves": ("a_town_falls_after_a_save", [
		("sim/space/rest.gd", "static func canonical(u) -> Array:\n", "static func canonical(u) -> Array:\n\tgather(u)\n"),
		("sim/space/rest.gd", "static func to_save(u, sp: Dictionary) -> void:\n", "static func to_save(u, sp: Dictionary) -> void:\n\tgather(u)\n"),
		("sim/space/universe.gd", "\t_share_research()\n\tRest.gather(self)\n", "\t_share_research()\n"),
		("sim/space/universe.gd", "\t\t\t\tRest.wake(self, id)\n\tRest.gather(self)\n", "\t\t\t\tRest.wake(self, id)\n"),
	]),
	"old_place": ("on_again_forgets_the_place", [(RT, "\t\tr.at = []                        # a place picked", "\t\tpass                             # a place picked")]),
	"no_call": ("short_by_the_books", [(RT, " + ([true] if s == null else [])", "")]),
	"same_pad": ("one_pad_one_route", [(RT, "if int(o.route.a) == int(rt.a):", "if false:")]),
	"same_pad_there": ("one_pad_one_route", [(RT, "if int(rt.b) > 0 and int(o.route.b) == int(rt.b):", "if false:")]),
	"chosen_pad": ("passes_by_a_chosen_pad", [(RT, "Manifest.pad_at(s, pid, taken)", "Manifest.pad_at(s, pid)")]),
	"on_a_house": ("an_empty_ship_on_a_built_place", [(FL, "\t\t\twhy = for_kind(int(r.kind), Manifest.put_error(s, pid, Routes.BARE, at, sure | Manifest.ROOM))", "\t\t\tpass")]),
	"no_wait": ("waits_for_ground", [(RT, "\tvar g: Array = r.get(\"gnd\", [0, 0])\n", "\tif true:\n\t\treturn Manifest.near_town(s, int(r.pid), load_)\n\tvar g: Array = r.get(\"gnd\", [0, 0])\n")]),
	"wait_stays": ("finds_ground_again", [(RT, '\tr["route"] = rt\n\tr.erase("gnd")\n', '\tr["route"] = rt\n')]),
	"any_wait": ("finds_ground_again", [("sim/space/ship.gd", 'if r.has("gnd") and not (g is Array', "if false and not (g is Array")]),
	"reach_last": ("crowd_cost", [("sim/space/manifest.gd", "if walk and not p.colony.crate_reach(q, NEAR):", "if false:")]),
	"gate": ("plans_at_the_gate", [("sim/cmd_check.gd", 'load("res://sim/space/routes.gd").clean(rt) == null:', "false:")]),
},
"cost": {
	# test_routes_cost holds a fixed limit, so it can only see what costs a lot. The small savings of 8a47f7d83 are about
	# 1 us of 12 (measured): no limit that holds on every cloud machine sees them, so no cut here claims it does.
	"no_skip": ("cost", [(FL, 'if (tick + id) % Routes.STEP != 0 and r.has("route"):', 'if false and r.has("route"):')]),
	"every_tick": ("cost", [
		(FL, 'if (tick + id) % Routes.STEP != 0 and r.has("route"):', 'if false and r.has("route"):'),
		(RT, "\treturn (u.tick + int(r.id)) % STEP == 0\n", "\treturn true\n"),
	]),
},
"screens": {
	"esc_tooltip": ("Esc closes it, also with that open", [("game/main.gd", "or (space_ui != null and space_ui.drop_tooltip())", "or false")]),
	"save_same": ("Save waits for a change", [("ui/route_screen.gd", "\t\treturn E_SAME", "\t\treturn \"\"")]),
},
}
def die(m):
	sys.exit("CUT BAD " + m)
what, group = sys.argv[1], sys.argv[2]
cuts = CUTS[group]
if what == "names":
	print("none " + " ".join(cuts) + (" all" if group == "flights" else ""))
	sys.exit()
name = sys.argv[3]
if what == "test":
	print(cuts[name][0] if name in cuts else "")
	sys.exit()
todo = [c for k in cuts if name in (k, "all") for c in cuts[k][1]]
if name != "none" and not todo:
	die("no such cut: " + name)
for path, a, b in todo:
	s = io.open(path, encoding="utf-8", newline="").read()
	if s.count(a) != 1:
		die("%s in %s: found %d times" % (name, path, s.count(a)))
	io.open(path, "w", encoding="utf-8", newline="").write(s.replace(a, b))
if group in ("routes", "line2", "cost"):
	# The 200 trips are proven by the "flights" group and take most of the time.
	p = "tests/test_space_routes.gd"
	s = io.open(p, encoding="utf-8", newline="").read()
	a = "func test_routes_two_hundred_trips_with_three_players("
	if s.count(a) != 1:
		die("the 200 trips have another name")
	io.open(p, "w", encoding="utf-8", newline="").write(s.replace(a, "func _not_now("))
P
one() {
	local k=$1 n=${2:-} d=/tmp/red_$1${2:-} log=$ROOT/shots/red/$1${2:-}.log own sum fails v
	own=$(python3 "$ROOT/red_cut.py" test "$GROUP" "$k")
	rm -rf "$d"
	mkdir -p "$d/home" && cp -r "$ROOT/." "$d/tree" && cd "$d/tree" || exit 1
	python3 "$ROOT/red_cut.py" cut "$GROUP" "$k" || { echo "== $k: BAD (not cut)"; return; }
	if [ "$GROUP" = screens ]; then
		mkdir -p shots/one
		timeout 900 "$G" --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/qa/space_routes_qa.gd \
			--no-title -- --out=shots/one > "$log" 2>&1
		sum=$(grep -a "FLYQA GATE" "$log" | tail -1)
		fails=$(grep -a "FLYQA FAIL" "$log" | cut -c1-150 | tr '\n' ';')
	else
		XDG_DATA_HOME=$d/home COLONY_TEST_ONLY=test_space_routes timeout 900 "$G" --headless --path . -s tests/run_tests.gd > "$log" 2>&1
		sum=$(grep -aE '^[0-9]+ passed' "$log" | tail -1)
		fails=$(grep -aE '^FAIL' "$log" | sed -E 's/.*:(test_[a-z_]+).*/\1/' | sort -u)
		if [ "$GROUP" = cost ] && [ -n "$sum" ]; then
			sum="$sum | $(grep -a 'SPACEROUTES cost' "$log" | tail -1)"
		elif [ "$GROUP" != cost ]; then
			fails=$(echo "$fails" | grep -v test_routes_cost)          # copies run side by side
		fi
		fails=$(echo "$fails" | tr '\n' ' ')
		[ -n "$own" ] && own=test_routes_$own
	fi
	v=GREEN
	[ -n "${fails// /}" ] && v=RED
	if [ $v = RED ] && [ -n "$own" ]; then
		case "$GROUP: $fails " in
			screens*"$own"*|*" $own "*) ;;
			*) v="WRONG (its own test stayed green)" ;;
		esac
	fi
	{ [ -z "$sum" ] || grep -aqE "Parse Error|Compile Error" "$log"; } && v="BAD (did not run)"
	echo "== $k$n: $v | wants ${own:-nothing} | ${sum:-no summary} | script errors $(grep -ac 'SCRIPT ERROR' "$log") | $fails"
	cd "$ROOT" && rm -rf "$d"
}
export -f one
export G ROOT GROUP
NAMES=$(python3 red_cut.py names "$GROUP") || exit 1
case "$GROUP" in
	cost) for i in 1 2 3; do for k in $NAMES; do one "$k" "$i"; done; done | tee shots/red/result.txt ;;
	screens) for k in $NAMES; do one "$k"; done | tee shots/red/result.txt ;;
	*) echo "$NAMES" | tr ' ' '\n' | xargs -P 3 -I{} bash -c 'one {}' | tee shots/red/result.txt ;;
esac
bad=0
want=$(($(echo "$NAMES" | wc -w) - 1))
[ "$GROUP" = cost ] && want=$((want * 3))
green=1
[ "$GROUP" = cost ] && green=3
[ "$(grep -cE '^== none[0-9]*: GREEN' shots/red/result.txt)" = $green ] || bad=1
[ "$(grep -c ': RED' shots/red/result.txt)" = $want ] || bad=1
echo "red as they should be: $(grep -c ': RED' shots/red/result.txt) of $want"
echo "RED GATE $([ $bad = 0 ] && echo OK || echo BAD) $GROUP"
