extends RefCounted
## Lane kept-fix: a gatherer at the edge of the home square whose lot grows or shrinks (sim/levels.gd _grow, _shrink)
## can move out of an outpost's claim or back into it. Which outpost gets its goods (sim/colony.gd claim_op) is kept,
## so every computer must give the same answer: one that had asked before (the building's panel asks too), one that
## never did, and one that loads the game afterwards.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Outp = preload("res://sim/outposts.gd")
const Levels = preload("res://sim/levels.gd")
const Work = preload("res://tests/test_outposts_work.gd")
const Bed = preload("res://tests/test_bed_count.gd")
const T = Defs.Terrain
const LOGS := Defs.Res.LOGS

const OP_AT := 100                       # the outpost's claim starts inside the home square's east edge
const EDGE := Defs.COLONY_RADIUS         # a 2x2 lot here has its centre one tile outside; one tile west it is inside

## The same game every time: [sim, colony, outpost id, woodcutter id]. Water east of the woodcutter's lot, so it can
## only grow to the west. Nobody has asked for its claim yet.
static func _edge() -> Array:
	var s = Sim.new()
	s.new_game(Work.SEED)
	s.step()
	var c = s.players[0].colony
	c.tech.unlock_all()
	var h: Vector2i = c.home
	Work.paint(s.world, h.x + 2, h.y - 6, h.x + OP_AT + 20, h.y + 6, T.GRASS)
	for off in Work.STORE_SPOTS:
		var id: int = c.place("storage", Defs.wrap_x(h.x + off.x), h.y + off.y)
		if id > 0:
			c.debug_complete(id)
			break
	var op: int = c.place_checked(Outp.KIND, Defs.wrap_x(h.x + OP_AT), h.y)
	c.debug_complete(op)
	Work.paint(s.world, h.x + EDGE + 4, h.y - 2, h.x + EDGE + 7, h.y + 1, T.FOREST)
	var wc: int = c.place_checked("woodcutter", Defs.wrap_x(h.x + EDGE), h.y - 1)
	if wc > 0:
		c.debug_complete(wc)
	Work.paint(s.world, h.x + EDGE - 16, h.y - 16, h.x + EDGE + 18, h.y + 16, T.GRASS)      # nothing to fell: a trunk goes where it lies
	Work.paint(s.world, h.x + EDGE + 2, h.y - 1, h.x + EDGE + 2, h.y - 1, T.WATER)
	c._op_reset()
	return [s, c, op, wc]

static func _loaded(s) -> Array:
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	return [s2, s2.players[0].colony]

## Three computers, one game: the first asked before the lot moved, the second did not, the third loads it now. They
## agree on the claim, and stay the same game while its worker carries the finished wood out of the building. (Trunks on
## the ground go to the outpost whose land they lie on, whatever the building's claim: none are felled here.)
func _same(t, asked: Array, silent: Array, want: int, what: String) -> void:
	var wc := int(asked[3])
	var op := int(asked[2])
	for g in [asked, silent]:
		var c = g[1]
		c.set_workers(wc, 1)
		c.building(wc).out[LOGS] = Levels.out_cap(c.building(wc))
		for a in c.agents:
			if int(a.b) == wc:
				Bed.put(a, int(c.building(wc).x) - 1, int(c.building(wc).y))
	var all := [asked, silent, _loaded(silent[0])]
	var home0 := int(silent[1].stock[LOGS])
	var got: Array = []
	for g in all:
		got.append(int(g[1].claim_op(g[1].building(wc))))
	t.check(got == [want, want, want], "%s: its goods go to outpost %s, should be %d" % [what, got, want])
	for i in 60:
		for g in all:
			for k in 50:
				g[0].step()
		var hs := all.map(func(g): return g[0].state_hash())
		if hs[0] != hs[1] or hs[2] != hs[1]:
			t.check(false, "%s: the three games differ %d ticks later: %s" % [what, (i + 1) * 50, hs])
			break
	var there := int(Outp.store_of(silent[1], op).get(LOGS, 0))
	var home1 := int(silent[1].stock[LOGS])
	t.check(there > 0 if want == op else there == 0 and home1 > home0,
		"%s: wood at the outpost %d, at home %d -> %d, left in the building %d" % [what, there, home0, home1, int(silent[1].building(wc).out[LOGS])])

func _start(t) -> Array:
	var a := _edge()
	var b := _edge()
	t.check(a[2] > 0 and a[3] > 0, "an outpost (%d) and a woodcutter (%d)" % [a[2], a[3]])
	if a[2] <= 0 or a[3] <= 0:
		return []
	t.check(a[0].state_hash() == b[0].state_hash(), "the two start the same")
	t.check(int(a[1].claim_op(a[1].building(a[3]))) == int(a[2]), "it stands on the outpost's land")
	for g in [a, b]:
		var e: String = Levels.apply_upgrade(g[1], {"id": g[3], "to": 2})
		var w: Dictionary = g[1].building(g[3])
		t.check(e == "" and int(w.w) == 3, "it grows: '%s', %d wide" % [e, int(w.w)])
		t.check(Defs.tile_dist(g[1].center(w), g[1].home) == EDGE, "its centre is on home land now")
	return [a, b]

func test_claim_after_a_lot_grows(t) -> void:
	var g := _start(t)
	if g.is_empty():
		return
	for x in g:
		Levels.finish_upgrade(x[1], x[1].building(x[3]))
	_same(t, g[0], g[1], 0, "grown")

func test_claim_after_a_lot_shrinks_back(t) -> void:
	var g := _start(t)
	if g.is_empty():
		return
	g[0][1]._op_reset()
	t.check(int(g[0][1].claim_op(g[0][1].building(g[0][3]))) == 0, "grown, it is home land")
	for x in g:
		Levels.cancel_upgrade(x[1], x[1].building(x[3]))
	_same(t, g[0], g[1], int(g[0][2]), "cancelled")
