"""Lane rock-path, cloud only (tools/qa/cloud_rock_red.sh): puts one old rule back in the tree $1. $2 = its name, "list" = names + tests."""
import sys
C, A, H, U = "sim/colony.gd", "sim/automation.gd", "sim/citizens/host_colony.gd", "ui/gov_screen.gd"
RED = {
	"no_mark": (C, "if _town_quarry(b) and _all_skipped(b):", "if false:", "test_rock_path_marked_said_once_and_crew_free"),
	"crew_sent_back": (A, 'int(b.get("dry", 0)) == c.DRY_FAR or ', "", "test_rock_path_new_buildings_do_not_bring_the_crew_back"),
	"look_is_a_way": (C, 'if int(b.get("dry", 0)) != DRY_FAR or not _town_quarry(b):', "if true:", "test_rock_path_a_look_is_not_a_way"),
	"said_each_time": (C, 'if not b.has("noway"):\n\t\t_event', "if true:\n\t\t_event", "test_rock_path_one_try_a_day_and_one_line"),
	"try_each_hour": (C, "if not more and tick - int(e[0]) < Defs.DAY_TICKS:", "if false:", "test_rock_path_new_buildings_do_not_bring_the_crew_back"),
	"never_tries": (C, "\t\t\t\t\t_try_rock(b)\n", "\t\t\t\t\tpass\n", "test_rock_path_one_try_a_day_and_one_line"),
	"open_ground_unseen": (C, "var more := open > int(e[1])", "var more := false", "test_rock_path_river_opens"),
	"try_not_searched": (C, "if path == null or not _way_home(Defs.key_tile(at if path.is_empty() else int(path[0]))):", "if false:", "test_rock_path_river_opens"),
	"note_never_ends": (C, 'pit.erase("noway")', "pass", "test_rock_path_river_opens"),
	"every_gatherer": (C, 'return b.kind == "quarry" and b.done', "return b.done", "test_rock_path_only_the_towns_quarries"),
	"family_quarry": (C, 'and (cit_host == null or int(b.get("own", 0)) == 0)\n\n## The tiles', "and true\n\n## The tiles", "test_rock_path_only_the_towns_quarries"),
	"home_unasked": (C, 'if path != null and t.k == "gather" and t.s == "go" and not _rock_home(a, path):', "if false:", "test_rock_home_no_way_back_is_marked"),
	"home_try_unasked": (C, "if path == null or not _way_home(Defs.key_tile(at if path.is_empty() else int(path[0]))):", "if path == null:", "test_rock_home_daily_try_asks_the_way_back"),
	"home_tile_kept": (C, "\t\tpath = null              # rock-home", "\t\treturn              # rock-home", "test_rock_home_refused_tile_leaves_nothing"),
	"home_not_paid": (C, "_paths_left -= fw                        # may", "pass # may", "test_rock_home_one_search_more_and_only_for_the_towns_quarry"),
	"home_every_quarry": (C, "if q == null or not _town_quarry(q):", "if q == null:", "test_rock_home_one_search_more_and_only_for_the_towns_quarry"),
	"home_two_searches": (C, "\t_paths_left -= fw                        # may", "\tPathfind.find(world, at, _ring_goals(b), center(b))\n\t_paths_left -= fw                        # may", "test_rock_home_one_search_more_and_only_for_the_towns_quarry"),
	"places_not_told": (H, '"places": 0 if b.kind == "quarry" and int(b.get("dry", 0)) != 0 else ', '"places": ', "test_rock_rows_add_up_to_the_places"),
	"row_says_count": (U, "if _pub_no_places(r):\n\t\treturn PUB_NO_PLACES", "if false:\n\t\treturn PUB_NO_PLACES", "test_rock_rows_add_up_to_the_places"),
}
if sys.argv[1] == "list":
	print("\n".join("%s %s" % (k, v[3]) for k, v in RED.items()))
	sys.exit()
f, old, new, _ = RED[sys.argv[2]]
p = sys.argv[1] + "/" + f
t = open(p, encoding="utf-8", newline="").read()
if t.count(old) != 1:
	sys.exit("%s: found %d times" % (sys.argv[2], t.count(old)))
open(p, "w", encoding="utf-8", newline="").write(t.replace(old, new))
