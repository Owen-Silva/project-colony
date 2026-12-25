extends RefCounted
## Lane ore-way: iron ore runs out like coal (the same rule, tests/test_coal_way.gd: here only what is new). The town is
## warned below 200, a building that stands still for want of a good says so first on its card, an empty mine's card names
## the next step and the research it needs, and a mine nobody has built yet is told where one can stand.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Industry = preload("res://sim/industry.gd")
const CH = preload("res://ui/colony_hud.gd")
const T = preload("res://tests/test_coal_way.gd")
const TW = preload("res://tests/test_words_1222.gd")
const R := Defs.Res
const IRON := Defs.Deposit.IRON

const LOW := "Iron ore near home is running low: about "
const NO := "No iron ore in the store."
const HERE := " Build a mine at the iron ore near home."

static func _go(c) -> String:
	return T._cap(T._go(c, R.IRON_ORE)) + "."

static func _said(s) -> String:
	return " | ".join(s.events.filter(func(e): return String(e).contains("ron ore") or String(e).contains("deposit")))

## A finished smelter of a town whose store holds coal, no iron ore, and a mine on ore that is left.
static func _smelter(t, left := 500) -> Dictionary:
	var w := T._town(t, left, -1, 1, IRON)
	var b := TW._site(w.c, "smelter", 6)
	w.c.debug_complete(int(b.id))
	w["sm"] = b
	_store(w.c, 0, 9)
	return w

static func _store(c, ore: int, coal: int) -> void:
	TW._set_town(c, R.IRON_ORE, ore)
	TW._set_town(c, R.COAL, coal)

static func _card(w: Dictionary, b: Dictionary) -> Array:
	return CH.s3_lines(w.s, b, Defs.bdef(b.kind))

# --- 1: the warning ---

func test_warned_below_200(t) -> void:
	for left in [200, 199]:
		var w := T._town(t, left, -1, 1, IRON)
		T._day(t, w.s)
		T._day(t, w.s)
		t.check(T._count(w.s, LOW + "199 left. " + _go(w.c)) == int(left == 199) and T._count(w.s, LOW) == int(left == 199), "%d left: %s" % [left, _said(w.s)])
		t.check(w.c.ways.has("iron ore") == (left == 199), "%d left, the note: %s" % [left, w.c.ways])

func test_the_last_iron_ore_at_home_ends(t) -> void:
	var w := T._town(t, 0, -1, 1, IRON)
	w.c.deposit_ended(R.IRON_ORE)
	T._end(t, w.s)
	t.check(T._count(w.s, "A deposit of iron ore is used up: the mine has nothing left to dig. Hold left click on it to remove it (refund). " + _go(w.c)) == 1, "%s" % _said(w.s))
	t.check(T._count(w.s, "build on another deposit") == 0, "not the old words: %s" % _said(w.s))

func test_one_look_at_a_time_and_both_are_told(t) -> void:
	var w := T._town(t, 150, -1, 1, IRON)
	var c = w.c
	for d in T._coal(c, Defs.COLONY_RADIUS + 16):
		T._leave(c, d, 0)
	c._way_start(R.COAL, {})
	c._way_start(R.IRON_ORE, {})
	var both := 0
	var n := 0
	while n < 9000 and c.ways.values().any(func(x): return x.has("look")):
		var was: String = JSON.stringify(c.ways.coal)
		var ore: String = JSON.stringify(c.ways["iron ore"])
		w.s.step()
		both += int(JSON.stringify(c.ways.get("coal")) != was and JSON.stringify(c.ways.get("iron ore")) != ore)
		n += 1
	t.check(n < 9000 and both == 0, "ticks on which both looks went on: %d of %d" % [both, n])
	t.check(T._count(w.s, "There is no coal to dig near home.") == 1 and T._count(w.s, LOW + "150 left.") == 1, "%s %s" % [_said(w.s), T._said(w.s)])

func test_both_notes_are_saved_and_compared(t) -> void:
	var w := T._town(t, 150, -1, 1, IRON)
	T._day(t, w.s)
	var s2 = T._loaded(w.s)
	t.check(s2.colony.ways == w.c.ways and w.c.ways.has("iron ore"), "loaded %s, was %s" % [s2.colony.ways, w.c.ways])
	t.check(s2.state_hash() == w.s.state_hash(), "the same hash")
	T._steps(w.s, 1500)
	T._steps(s2, 1500)
	t.check(s2.state_hash() == w.s.state_hash(), "and two hours later")

# --- 2: what stands still for want of it ---

func test_a_smelter_without_iron_ore_says_so_first(t) -> void:
	var w := _smelter(t, 150)
	var c = w.c
	var lines := _card(w, w.sm)
	t.check(lines[0] == NO, "before the look: %s" % [lines])
	T._day(t, w.s)
	_store(c, 0, 9)
	w.sm.inp[R.IRON_ORE] = 0
	lines = _card(w, w.sm)
	t.check(c._op_lock().begins_with(" Research ") and lines[0] == NO + " " + _go(c) + c._op_lock(), "with the way out and its research: %s" % [lines])
	c.tech.done[String(Defs.bdef(c.Outp.KIND).tech)] = true
	t.check(_card(w, w.sm)[0] == NO + " " + _go(c), "researched: %s" % [_card(w, w.sm)])
	w.sm["fire"] = 40
	lines = _card(w, w.sm)
	t.check(String(lines[0]).begins_with("ON FIRE") and not "\n".join(lines).contains(NO), "a fire is the reason then: %s" % [lines])

func test_no_ore_line_only_when_it_stands_still(t) -> void:
	var w := _smelter(t)
	var c = w.c
	var b: Dictionary = w.sm
	var said := func() -> bool: return "\n".join(_card(w, b)).contains(NO)
	t.check(said.call(), "none anywhere: %s" % [_card(w, b)])
	_store(c, 3, 9)
	t.check(not said.call(), "ore in the store: %s" % [_card(w, b)])
	_store(c, 0, 9)
	b.inp[R.IRON_ORE] = 1
	t.check(not said.call(), "ore in the smelter: %s" % [_card(w, b)])
	b.inp[R.IRON_ORE] = 0
	b.inp_inc[R.IRON_ORE] = 1
	t.check(not said.call(), "ore on the way: %s" % [_card(w, b)])
	b.inp_inc[R.IRON_ORE] = 0
	var was: Dictionary = c.agents[0].task
	c.agents[0].task = {"k": "craft", "s": "go", "b": b.id, "w": true}
	t.check(not said.call(), "the last batch is being made: %s" % [_card(w, b)])
	c.agents[0].task = was
	b.own = 7
	t.check(not said.call(), "a family's smelter buys its ore: %s" % [_card(w, b)])
	b.own = 0
	t.check(CH.no_ore_line(c, b, Defs.bdef("smelter"), "target reached") == "" and CH.no_ore_line(c, b, Defs.bdef("smelter"), "no power") == "", "something else stops it")
	b["wear"] = Defs.WEAR_REPAIR_AT
	var lines := _card(w, b)
	t.check(Industry.status(c, b) == "worn" and lines[0] == NO and lines.has("Status: worn"), "worn too: %s" % [lines])
	b["wear"] = 0
	_store(c, 9, 0)
	t.check(String(_card(w, b)[0]).begins_with("No coal in the store."), "the other good: %s" % [_card(w, b)])

func test_a_steel_mill_waits_for_coal(t) -> void:
	var w := _smelter(t)
	var c = w.c
	_store(c, 0, 0)
	TW._set_town(c, R.STONE, 0)
	for kind in ["steel_mill", "kiln"]:
		var d := Defs.bdef(kind)
		var b := TW._site(c, kind, 10)
		b.inp[R.IRON] = 9
		var want: String = "No coal in the store." if kind == "steel_mill" else "No stone in the store."
		t.check(CH.no_ore_line(c, b, d, "").begins_with(want), "%s: '%s'" % [kind, CH.no_ore_line(c, b, d, "")])
	var kinds: Array = ["powder_mill", "refinery"].filter(func(k): return Industry.uses_crafts(Defs.bdef(k)))
	t.check(not kinds.is_empty(), "a building with more than one thing to make")
	for kind in kinds:
		var d := Defs.bdef(kind)
		var b := TW._site(c, kind, 14)
		b["need"] = R.COAL
		t.check(CH.no_ore_line(c, b, d, "waiting for coal").begins_with("No coal in the store."), "%s waits for it: '%s'" % [kind, CH.no_ore_line(c, b, d, "waiting for coal")])
		t.check(CH.no_ore_line(c, b, d, "") == "", "%s waits for nothing" % kind)
		b["need"] = R.OIL
		t.check(CH.no_ore_line(c, b, d, "waiting for oil") == "", "%s waits for oil" % kind)

# --- 3: the empty mine ---

func test_the_card_of_an_empty_mine(t) -> void:
	var w := T._town(t, 0, -1, 1, IRON)
	var c = w.c
	t.check(_card(w, w.b)[0] == "Status: deposit used up - remove it (refund)", "nothing known yet: %s" % [_card(w, w.b)])
	T._day(t, w.s)
	var lines := _card(w, w.b)
	t.check(c._op_lock().begins_with(" Research ") and lines[0] == "Status: deposit used up. " + _go(c) + c._op_lock(), "the step and its research: %s" % [lines])
	c.tech.done[String(Defs.bdef(c.Outp.KIND).tech)] = true
	t.check(_card(w, w.b)[0] == "Status: deposit used up. " + _go(c), "researched: %s" % [_card(w, w.b)])

# --- 4: a mine nobody has built ---

func test_a_mine_nobody_has_built(t) -> void:
	var s = Sim.new()
	s.new_game(1)
	var c = s.colony
	T._show(s, Defs.COLONY_RADIUS + 14)              # way-words: only what the town has seen is named
	var w := {"s": s, "c": c}
	var g := TW._site(c, "coal_generator", 6)
	var b := TW._site(c, "smelter", 10)
	c.debug_complete(int(g.id))
	c.debug_complete(int(b.id))
	_store(c, 0, 0)
	var tk := "Research %s first." % c.tech.name_of(String(Defs.bdef("mine").tech))
	t.check(_card(w, g)[0] == "No coal in the store. " + tk and _card(w, b)[0] == NO + " " + tk, "mines are not researched: %s %s" % [_card(w, g), _card(w, b)])
	c.tech.done["mining"] = true
	t.check(_card(w, g)[0] == "No coal in the store. Build a mine at the coal near home.", "the generator: %s" % [_card(w, g)])
	t.check(_card(w, b)[0] == NO + HERE, "the smelter: %s" % [_card(w, b)])
	var rows: Array = T._coal(c, Defs.COLONY_RADIUS, IRON).filter(func(d): return T._spot(c, d) != T.NONE)
	var m := T._mine(t, c, rows[0])
	_store(c, 0, 0)
	t.check(_card(w, b)[0] == NO, "a mine digs it: %s" % [_card(w, b)])
	t.check(_card(w, g)[0] == "No coal in the store. Build a mine at the coal near home.", "but no coal: %s" % [_card(w, g)])
	T._leave(c, rows[0], 0)
	t.check(int(m.dep) == int(rows[0].id) and _card(w, b)[0] == NO + (HERE if rows.size() > 1 else ""), "%d deposits, that one used up: %s" % [rows.size(), _card(w, b)])
	for d in rows:
		T._leave(c, d, 0)
	t.check(_card(w, b)[0] == NO, "nothing left at home: %s" % [_card(w, b)])

## The hint says what the build menu says, and with something on every tile it is not told.
func test_a_mine_nobody_can_build_is_not_told(t) -> void:
	for seed_n in [1, 2]:
		var s = Sim.new()
		s.new_game(seed_n)
		var c = s.colony
		c.tech.done["mining"] = true
		for r in [R.COAL, R.IRON_ORE]:
			var rows: Array = T._coal(c, Defs.COLONY_RADIUS + 16, int(c.WAYS[r].dep))
			var free: Array = rows.filter(func(d): return T._spot(c, d) != T.NONE)
			t.check(c._way_undug(r) == not free.is_empty(), "seed %d %s: %d deposits, %d free, told %s" % [seed_n, c.WAYS[r].what, rows.size(), free.size(), c._way_undug(r)])
			for d in rows:
				for q: Vector2i in d.tiles:
					s.world.blocked[Defs.tkey(q.x, q.y)] = 1
			t.check(not c._way_undug(r), "seed %d %s: every tile is taken" % [seed_n, c.WAYS[r].what])

## Open ground with ore in it, but a mountain wall round the crate: the build menu refuses a mine there ("colonists can't
## reach it"), so it is not told. Only placement_error knows that; the cheap look at the tiles finds nothing wrong.
func test_a_mine_behind_a_wall_is_not_told(t) -> void:
	var s = Sim.new()
	s.new_game(1)
	var c = s.colony
	c.tech.done["mining"] = true
	var o := Vector2i(int(c.buildings[0].x), int(c.buildings[0].y))
	for r in [R.COAL, R.IRON_ORE]:
		for d in T._coal(c, Defs.COLONY_RADIUS + 16, int(c.WAYS[r].dep)):
			if d.tiles.any(func(q): return Defs.tile_dist(q, o) <= 9):
				T._leave(c, d, 0)                    # inside the wall or under it: used up
		t.check(c._way_undug(r), "%s: told while the way is open" % c.WAYS[r].what)
	for y in range(-7, 8):
		for x in range(-7, 8):
			if maxi(absi(x), absi(y)) >= 6:
				s.world.set_tile(posmod(o.x + x, Defs.WORLD_W), o.y + y, Defs.Terrain.MOUNTAIN)
	c._reach_memo.clear()           # asked before the wall stood; in play the ground never changes like this
	for r in [R.COAL, R.IRON_ORE]:
		var open := 0
		var shut := 0
		for d in T._coal(c, Defs.COLONY_RADIUS, int(c.WAYS[r].dep)):
			for q: Vector2i in d.tiles:
				if c._way_clear(q, Vector2i(2, 2)):
					open += 1
					shut += int(c.placement_error("mine", q.x, q.y) == "colonists can't reach it")
		t.check(open > 0 and shut > 0, "%s: %d open places, %d of them out of reach" % [c.WAYS[r].what, open, shut])
		t.check(not c._way_undug(r), "%s: nobody gets there, so it is not told" % c.WAYS[r].what)
