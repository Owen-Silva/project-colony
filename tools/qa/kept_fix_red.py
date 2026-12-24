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
]
def body(s, fn):
	if fn is None:
		return 0, len(s)
	i = s.index("\nfunc %s(" % fn) + 1
	ends = [e for e in (s.find("\nfunc ", i), s.find("\nstatic func ", i), s.find("\n## ", i)) if e >= 0]
	return i, min(ends + [len(s)])
bad = 0
for name, test, edits in G:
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
