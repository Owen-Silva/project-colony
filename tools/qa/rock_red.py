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
	"try_not_searched": (C, "goals, spots[day % spots.size()]) == null:", "goals, spots[day % spots.size()]) == null and false:", "test_rock_path_river_opens"),
	"far_stone_fills_it": (C, "tick if _town_quarry(b) else 1 << 60", "1 << 60", "test_rock_path_stone_out_of_reach_does_not_fill_it"),
	"note_never_ends": (C, 'pit.erase("noway")', "pass", "test_rock_path_river_opens"),
	"every_gatherer": (C, 'return b.kind == "quarry" and b.done', "return b.done", "test_rock_path_only_the_towns_quarries"),
	"family_quarry": (C, 'and (cit_host == null or int(b.get("own", 0)) == 0)\n\n## The tiles', "and true\n\n## The tiles", "test_rock_path_only_the_towns_quarries"),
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
