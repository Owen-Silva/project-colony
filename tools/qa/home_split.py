"""Lane rock-home: what the search for the way home (Colony._way_home, not taken from the tick's searches) adds to a tick.
  python3 home_split.py patch <tree>                       a throwaway tree that notes each such search in Pathfind.home_log
  python3 home_split.py table <before tick> old1 old2 new1 new2   logs of idle_works.gd --homes=1 --ticks=1
"""
import sys
FIND = "\treturn Pathfind.find(world, at, _ring_goals(b), center(b), Pathfind.MAX_EXPAND * fw)"
HEAD = "func _way_home(at: Vector2i) -> bool:\n"
WRAP = HEAD + """	var n0 := Pathfind.expanded_total
	var c0 := Pathfind.calls
	var f0 := Pathfind.usec_total
	var d0 := Pathfind.diag_usec
	var u0 := Time.get_ticks_usec()
	var ok := _way_home_was(at)
	var us := Time.get_ticks_usec() - u0 - (Pathfind.diag_usec - d0)
	Pathfind.home_log.append([Pathfind.calls - c0, Pathfind.expanded_total - n0, Pathfind.usec_total - f0, us,
		[at, Pathfind.home_store, world.pass_ver, world.blocked.hash()]])
	return ok

"""


def patch(tree):
	p = tree + "/sim/colony.gd"
	s = open(p, encoding="utf-8", newline="").read()
	assert s.count(FIND) == 1 and s.count(HEAD) == 1
	s = s.replace(FIND, "\tPathfind.home_store = int(b.id)\n" + FIND)
	s = s.replace(HEAD, WRAP + HEAD.replace("_way_home", "_way_home_was"))
	open(p, "w", encoding="utf-8", newline="").write(s)
	p = tree + "/sim/pathfind.gd"
	s = open(p, encoding="utf-8", newline="").read()
	a = "static var expanded_total := 0\n"
	assert s.count(a) == 1
	open(p, "w", encoding="utf-8", newline="").write(s.replace(a, a + "static var home_log: Array = []\nstatic var home_store := 0\n"))


def rows(path):
	out = {}
	for line in open(path, encoding="utf-8", errors="replace"):
		w = line.split()
		if len(w) == 10 and w[0] == "HT":
			out[int(w[1])] = [int(x) for x in w[2:]]
	return out


def table(end, paths):
	every = [rows(p) for p in paths]
	o1, o2, n1, n2 = [{t: v for t, v in r.items() if t < end} for r in every]
	no = [0] * 8
	print("SPLIT ticks with a search before %d: old %d %d new %d %d" % (end, len(o1), len(o2), len(n1), len(n2)))
	ts = sorted(set(o1) | set(n1))
	print("SPLIT copies differ in nodes: old %d new %d ticks" % (sum(o1.get(t, no)[0] != o2.get(t, no)[0] for t in set(o1) | set(o2)),
		sum(n1.get(t, no)[0] != n2.get(t, no)[0] for t in set(n1) | set(n2))))
	d = [t for t in ts if n1.get(t, no)[0] - n1.get(t, no)[3] != o1.get(t, no)[0]]
	print("SPLIT ticks whose charged nodes are not the old nodes: %d, first %s, largest difference %d" % (len(d), d[:5],
		max([abs(n1.get(t, no)[0] - n1.get(t, no)[3] - o1.get(t, no)[0]) for t in d] or [0])))
	us = lambda a, b, t, i: min(a.get(t, no)[i], b.get(t, no)[i])

	def show(name, key):
		print("SPLIT busiest 20 ticks by %s (times in us: copy 1 / copy 2)" % name)
		print("  tick | old nodes | new nodes = charged + home (searches, repeats' nodes) | old us | new charged us | home search us | home whole us")
		for t in sorted(ts, key=key, reverse=True)[:20]:
			a, b, o, p = [r.get(t, no) for r in (n1, n2, o1, o2)]
			print("  %d | %d | %d = %d + %d (%d, %d) | %d / %d | %d / %d | %d / %d | %d / %d" % (t, o[0], a[0], a[0] - a[3], a[3], a[2], a[6],
				o[1], p[1], a[1] - a[4], b[1] - b[4], a[4], b[4], a[5], b[5]))
	show("new nodes", lambda t: n1.get(t, no)[0])
	show("old nodes", lambda t: o1.get(t, no)[0])
	show("new time", lambda t: us(n1, n2, t, 1))
	show("home time", lambda t: us(n1, n2, t, 5))
	for name, a, b in (("before", n1, n2), ("whole game", every[2], every[3])):
		cnt = {}
		for v in a.values():
			cnt[v[2]] = cnt.get(v[2], 0) + 1
		print("SPLIT %s: ticks by number of home searches %s; most nodes of one %d; most home nodes in a tick %d; most home whole us in a tick %d" % (name,
			sorted(cnt.items()), max(v[7] for v in a.values()), max(v[3] for v in a.values()), max(us(a, b, t, 5) for t in a)))
		print("SPLIT %s: home searches %d nodes %d, of these repeats %d nodes; most home nodes in a tick without repeats %d" % (name,
			sum(v[2] for v in a.values()), sum(v[3] for v in a.values()), sum(v[6] for v in a.values()), max(v[3] - v[6] for v in a.values())))
	print("SPLIT max of the tick: nodes old %d new %d; us (less of two copies) old %d new %d" % (max(v[0] for v in o1.values()),
		max(v[0] for v in n1.values()), max(us(o1, o2, t, 1) for t in o1), max(us(n1, n2, t, 1) for t in n1)))


if sys.argv[1] == "patch":
	patch(sys.argv[2])
else:
	table(int(sys.argv[2]), sys.argv[3:7])
