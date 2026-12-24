import subprocess, sys
# lane kept-fix red proofs: take one repair (or one version bump) out, run the test that must turn red, put the file back.
# cloudtest --committed ... -- "python3 tools/qa/kept_fix_red.py"      (--check: only looks whether the lines are there)
C = "sim/colony.gd"; B = "_bld_changed()"
G = [  # name, test file, [(file, function or None for the whole file, old, new, how many)]
 ("bed: nobody can reach it", "test_bed_count", [(C, "_go", "drop_bed(a)", "a.sh = 0", 1)]),
 ("bed: night on the island", "test_crew_sail", [("sim/crew_sail.gd", None, "col.drop_bed(a)", "a.sh = 0", 1)]),
 ("load in place", "test_kept_answers", [(C, "from_dict", B, "pass", 2)]),
 ("order of the kept lists", "test_kept_answers", [(C, "_idle_lists", ".append(b)", ".push_front(b)", 6),
	(C, "_campfires", "out.append(", "out.push_front(", 1)]),
 ("the version goes up", "test_kept_writers", [(C, f, B, "pass", n) for f, n in
	(("_add_building", 1), ("set_lv", 1), ("complete", 1), ("_remove_building", 1), ("from_dict", 2), ("econ_place", 2))]
	+ [("sim/bridges.gd", None, "c." + B, "pass", 2), ("sim/levels.gd", None, "c." + B, "pass", 2), ("sim/automation.gd", None, "c." + B, "pass", 1)]),
 ("price of a land use box", "test_v031_orders", [("net/lockstep.gd", "cost_of", "return _zone_cost(cmd)", "return COST_OTHER", 1)]),
 ("road drag stops at its limit", "test_net_bounds", [("sim/industry.gd", "road_run", "mini(absi(dx) + 1, ROAD_RUN_MAX)", "absi(dx) + 1", 1),
	("sim/industry.gd", "road_run", "mini(absi(y2 - y), ROAD_RUN_MAX - out.size()) + 1", "absi(y2 - y) + 1", 1)]),
 ("an empty message costs", "test_net_bounds", [("net/lockstep.gd", None, "bytes + BYTES_MSG > room", "bytes > room", 1),
	("net/lockstep.gd", None, "room - bytes - BYTES_MSG", "room - bytes", 1)]),
 ("levels this world opens", "test_qa_rows", [("ui/build_dock.gd", None, ".visible = held or int(ch[2]) <= int(_fam_top.get(kid, Levels.MAX_LV))", ".visible = true", 1),
	("ui/inventory.gd", None, "b.visible = int(ch[2]) <= Contract.top_here(", "b.visible = true or int(ch[2]) <= Contract.top_here(", 1)]),
 ("phone thread at its newest", "test_qa_rows", [("ui/diplo_screen.gd", None, "phone.follow(view.list, fresh)", "true", 1)]),
 ("a jump goes on when the list is made again", "test_qa_rows", [("ui/diplo/desk_phone.gd", None, "fresh or going or end", "fresh or end", 1)]),
 ("a letter's place just after a scroll", "test_qa_rows", [("ui/diplo_screen.gd", None, "card.get_global_rect().end.y - top > end", "card.get_global_rect().end.y > _page().get_global_rect().end.y + GameTheme.px(6)", 1)]),
 ("an offer under the page", "test_qa_rows", [("ui/diplo/thread_view.gd", "card_of", "if deal != 0:", "if false:", 1)]),
 ("a lot moves off its claim", "test_claim_grow", [("sim/levels.gd", None, "c.claim_forget(b)", "pass", 2)]),
 ("beds: called off", "test_bed_count", [(C, "_release", "move_bed(a, 0 if cit_host == null else int(cit_host.home_bid(a)))", "a.sh = 0 if cit_host == null else int(cit_host.home_bid(a))", 1)]),
 ("beds: another house", "test_bed_count", [(C, "_go", "move_bed(a, int(b.id))", "a.sh = int(b.id)", 1),
	("sim/citizens/host_colony.gd", None, "c.move_bed(a, bid)", "a.sh = bid", 1), ("sim/families.gd", None, "c.move_bed(kid, int(home.id))", "kid.sh = int(home.id)", 1)]),
 ("empty again costs nothing", "test_net_bounds", [("net/lockstep.gd", "host_input", "if not again:", "if true:", 1), ("net/lockstep.gd", "host_input", "elif cmds.is_empty():", "elif false:", 1)]),
 ("a jump ends with its page", "test_qa_rows", [("ui/diplo/desk_phone.gd", None, "\t_jump_n = 0\n\t_end_n = 0\n", "", 1), ("ui/diplo/desk_phone.gd", None, "\t\t\t_end_n = 0\n", "", 1)]),
 ("a letter below the page", "test_qa_rows", [("ui/diplo_screen.gd", None, "if newest if phone.on else low:", "if true:", 1)]),
 ("what level 7 needs", "test_tower_district", [("sim/levels.gd", None, "it needs a tower district to reach level 7", "only homes can reach level 7 outside a tower district", 1)]),
]
def body(s, fn):
	if fn is None:
		return 0, len(s)
	i = s.index("func %s(" % fn)
	ends = [e for e in (s.find("\nfunc ", i), s.find("\nstatic func ", i), s.find("\n## ", i)) if e >= 0]
	return i, min(ends + [len(s)])
bad = 0
only = [q for x in sys.argv if x.startswith("--only=") for q in x[7:].split(",")]     # parts of group names
for name, test, edits in G:
	if only and not any(q in name for q in only):
		continue
	print("RED GROUP", name, flush=True)
	keep = {}
	for f, fn, old, new, n in edits:
		s = open(f, encoding="utf-8", newline="").read()
		keep.setdefault(f, s)
		i, j = body(s, fn)
		c = s[i:j].count(old)
		bad += c != n
		print("RED EDIT %s %s x%d %s" % (f, fn or "", c, "" if c == n else "WRONG COUNT"), flush=True)
		if "--check" not in sys.argv:
			open(f, "w", encoding="utf-8", newline="").write(s[:i] + s[i:j].replace(old, new) + s[j:])
	if "--check" not in sys.argv:
		subprocess.run(["bash", "tools/qa/cloud_tests_only.sh", test])
		for f, s in keep.items():
			open(f, "w", encoding="utf-8", newline="").write(s)
print("RED DONE, wrong counts:", bad)
sys.exit(bad)
