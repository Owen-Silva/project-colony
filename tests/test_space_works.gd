extends RefCounted
## Lane space-open: glassworks, cement works and (lane space-kiln) the kiln are a company's business. When the town has
## asked the market for glass, concrete or bricks for a day and none came, it may build ONE of its own, paid with its own
## goods like any building.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Commands = preload("res://sim/commands.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const PadT = preload("res://tests/test_space_pad.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const Inventory = preload("res://ui/inventory.gd")
const Levels = preload("res://sim/levels.gd")
const R = Defs.Res

const GOOD := {"glassworks": R.GLASS, "cement_works": R.CONCRETE, "kiln": R.BRICKS}

## A town that asks for the good `kind` makes, and has none in store: an electronics plant as a site asks for 5 glass and
## 10 concrete, a glassworks as a site for 20 bricks.
static func _asking(kind := "glassworks"):
	var s = PadT._sim()
	var c = s.colony
	for node in ["brickmaking", "electronics", "glassmaking", "cement"]:
		c.tech.done[node] = true
	var p := PadT._spot(s, 2, 2)
	c._add_building(c._new_building("glassworks" if kind == "kiln" else "electronics_plant", posmod(p.x, Defs.WORLD_W), p.y))
	for r: int in GOOD.values():
		c.stock[r] = 0
	return s

## A public sawmill on its way to level 3, which takes bricks. No plant, no pad, no site: any town after its charter.
static func _level_up(s) -> Dictionary:
	var c = s.colony
	c.tech.levels_switch_on()
	c.tech.done["brickmaking"] = true
	var p := PadT._spot(s, 7, 7)
	var b := PadT._add(s, "sawmill", p.x + 2, p.y + 2)
	b.lv = 2
	PadT._cmd(s, Commands.upgrade(s.tick, int(b.id), 3))
	return b

## The hourly look, `ticks` later (the asking began that much earlier: the town's clock is the sim's own).
static func _later(c, ticks: int) -> void:
	for kind in c.works_ask:
		c.works_ask[kind][0] = int(c.works_ask[kind][0]) - ticks
	c.econ_works_asked(c.econ_works_want())

static func _count(c, kind: String) -> int:
	return c.buildings.filter(func(b): return b.kind == kind).size()

func test_space_works_after_a_day(t) -> void:
	for kind: String in GOOD:
		var s = _asking(kind)
		var c = s.colony
		var p := PadT._spot(s, 2, 2)
		t.check(c.placement_error(kind, p.x, p.y).begins_with("companies build"), "%s: refused before the town ever asked: %s" % [kind, c.placement_error(kind, p.x, p.y)])
		_later(c, 0)
		_later(c, Defs.DAY_TICKS - 1)
		t.check(c.placement_error(kind, p.x, p.y).begins_with("companies build"), "%s: refused one tick before the day is over" % kind)
		t.check(int(c.works_ask[kind][2]) == 0, "%s: and nobody was told" % kind)
		_later(c, 1)
		t.check(c.placement_error(kind, p.x, p.y) == "", "%s: allowed after the day: %s" % [kind, c.placement_error(kind, p.x, p.y)])
		t.check(int(c.works_ask[kind][2]) == 1, "%s: and the player is told" % kind)

func test_space_works_some_came(t) -> void:
	for kind: String in GOOD:
		var s = _asking(kind)
		var c = s.colony
		_later(c, 0)
		_later(c, Defs.DAY_TICKS / 2)
		c.stock[GOOD[kind]] += 1
		_later(c, Defs.DAY_TICKS / 2)
		t.check(c.works_refused(kind) != "", "%s: one piece came, the day starts again" % kind)
		_later(c, Defs.DAY_TICKS)
		t.check(c.works_refused(kind) == "", "%s: and none for a day after it: %s" % [kind, c.works_refused(kind)])
		c.stock[GOOD[kind]] = 500
		_later(c, 1)
		t.check(not c.works_ask.has(kind) and c.works_refused(kind) != "", "%s: enough in store, nothing is asked" % kind)

## Not twice, and it costs its goods: a town without them has a site that waits. A kiln's cost needs no other works.
func test_space_works_one_and_paid(t) -> void:
	for kind: String in GOOD:
		var s = _asking(kind)
		var c = s.colony
		_later(c, 0)
		_later(c, Defs.DAY_TICKS)
		var cost: Array = Defs.bdef(kind).cost
		if kind == "kiln":
			t.check(int(cost[R.LOGS]) == 10 and int(cost[R.STONE]) == 30 and int(cost[R.CUT_STONE]) == 10, "%s: its cost" % kind)
			for r in [R.BRICKS, R.CONCRETE, R.GLASS, R.STEEL, R.ELECTRONICS, R.ALLOY]:
				t.check(int(cost[r]) == 0, "%s: the first one needs no %s" % [kind, Defs.RES_NAMES[r]])
		else:
			t.check(int(cost[R.PLANKS]) == 20 and int(cost[R.IRON]) == 5 and int(cost[R.BRICKS]) == 20, "%s: its cost" % kind)
		for r in Defs.RES_COUNT:
			c.stock[r] = 300 if r == R.BREAD else 0
		var p := PadT._spot(s, 2, 2)
		PadT._cmd(s, Commands.place(s.tick, kind, p.x, p.y))
		t.check(_count(c, kind) == 1, "%s: the order is taken" % kind)
		var q := PadT._spot(s, 2, 2)
		t.check(c.placement_error(kind, q.x, q.y) == "the town has one already", "%s: a second is refused: %s" % [kind, c.placement_error(kind, q.x, q.y)])
		PadT._cmd(s, Commands.place(s.tick, kind, q.x, q.y))
		t.check(_count(c, kind) == 1, "%s: one stays one" % kind)
		PadT._run(s, 1500, func() -> bool: return false)
		for b in c.buildings:
			if b.kind == kind:
				t.check(not b.done, "%s: not built from nothing" % kind)
		var w: PackedInt64Array = c.econ_works_want()
		for r in Defs.RES_COUNT:
			t.check(w[r] >= int(cost[r]), "%s: the market is asked for its %s" % [kind, Defs.RES_NAMES[r]])

## A works of the town makes what is short, and asks for its stone and coal only as long as something is short.
func test_space_works_feeds_the_site(t) -> void:
	for kind: String in GOOD:
		var s = _asking(kind)
		var c = s.colony
		var p := PadT._spot(s, 2, 2)
		var b := PadT._add(s, kind, p.x, p.y)
		c.set_workers(int(b.id), 2)
		var w: PackedInt64Array = c.econ_works_want()
		for row in Defs.bdef(kind).craft.ins:
			t.check(w[int(row[0])] >= int(row[1]) * c.PLANT_CRAFTS, "%s: asks for its %s: %s" % [kind, Defs.RES_NAMES[row[0]], w])
		c.stock[GOOD[kind]] = 1000
		w = c.econ_works_want()
		for row in Defs.bdef(kind).craft.ins:
			t.check(w[int(row[0])] < int(row[1]) * c.PLANT_CRAFTS, "%s: enough made, no more %s: %s" % [kind, Defs.RES_NAMES[row[0]], w])

## In a town with an economy: the hour itself keeps the time, a company's works closes the door, companies may still found.
func test_space_works_a_company_has_one(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	t.check(e != null and e.chartered(), "setup: a town with its charter")
	c.tech.sandbox = false
	for kind: String in GOOD:
		t.check(c.econ_may_found(kind), "%s: companies may found one" % kind)
	t.check(not c.econ_may_found("electronics_plant") and not c.econ_may_found("alloy_foundry"), "and still not the two plants")
	c.tech.sandbox = true
	for node in ["electronics", "glassmaking", "cement"]:
		c.tech.done[node] = true
	var saw := _level_up(s)
	t.check(saw.has("up"), "setup: a level up that takes bricks")
	var p := PadT._spot(s, 2, 2)
	c._add_building(c._new_building("electronics_plant", posmod(p.x, Defs.WORLD_W), p.y))
	for r: int in GOOD.values():
		c.stock[r] = 0
		c.cit.pub[r] = 0
		e.market.withdraw(DE.ACC_GOV, DE.good_of_res(r), 1000000)
	e.sim = s
	e.gov._deliver_hour(e, c)
	e.sim = null
	t.check(c.works_ask.size() == GOOD.size(), "the economy's hour starts the time: %s" % [c.works_ask])
	var fm = e.firms
	for kind: String in GOOD:
		if not c.works_ask.has(kind):
			continue
		c.works_ask[kind][0] = c.tick - Defs.DAY_TICKS
		var had := []
		for f in fm.n:
			if fm.status[f] != DE.FS_FREE and String(DE.SECTORS[fm.kind[f]].kind) == kind:
				had.append([f, fm.status[f]])
				fm.status[f] = DE.FS_FREE
		t.check(c.works_refused(kind) == "", "%s: no company has one: %s" % [kind, c.works_refused(kind)])
		var si := -1
		for i in DE.SECTORS.size():
			if String(DE.SECTORS[i].kind) == kind:
				si = i
		t.check(si >= 0 and fm.n > 0, "setup: %s is a sector" % kind)
		if si < 0 or fm.n == 0:
			continue
		var k0: int = fm.kind[0]
		var s0: int = fm.status[0]
		fm.kind[0] = si
		for st: int in [DE.FS_BUILDING, DE.FS_ACTIVE, DE.FS_MOTHBALL, DE.FS_DISTRESS]:
			fm.status[0] = st
			t.check(c.works_refused(kind) == "a company has one", "%s: a company's closes the door (state %d)" % [kind, st])
		fm.status[0] = DE.FS_LIQUIDATING
		t.check(c.works_refused(kind) == "", "%s: one being wound up does not" % kind)
		fm.kind[0] = k0
		fm.status[0] = s0
		for row in had:
			fm.status[row[0]] = row[1]

## Lane space-kiln: a normal town, no plant and no pad. A level 3 building takes bricks, so the town asks for them, and
## after a day without any it may build its kiln. A town that raises nothing asks for nothing.
func test_space_works_a_level_up_asks(t) -> void:
	var s = PadT._sim()
	var c = s.colony
	c.stock[R.BRICKS] = 0
	var b := PadT._add(s, "sawmill", PadT._spot(s, 2, 2).x, PadT._spot(s, 2, 2).y)
	t.check(not b.is_empty() and c.econ_works_want().is_empty(), "nothing is raised: nothing is asked")
	_later(c, 0)
	t.check(c.works_ask.is_empty() and not c.to_dict().has("works_ask"), "and nothing is kept of it")
	b = _level_up(s)
	t.check(int(b.get("up", 0)) == 3, "setup: the level up is on its way")
	var step: Array = Levels.step_cost("sawmill", 3)
	t.check(int(step[R.BRICKS]) > 0, "setup: it takes bricks")
	var w: PackedInt64Array = c.econ_works_want()
	t.check(w.size() == Defs.RES_COUNT, "the town asks")
	if w.size() != Defs.RES_COUNT or not b.has("up"):
		return
	for r in Defs.RES_COUNT:
		t.check(w[r] == (int(step[r]) if r in GOOD.values() else 0), "for the bricks it takes and nothing else: %s %d" % [Defs.RES_NAMES[r], w[r]])
	var p := PadT._spot(s, 2, 2)
	_later(c, 0)
	_later(c, Defs.DAY_TICKS - 1)
	t.check(c.works_refused("kiln") != "" and c.placement_error("kiln", p.x, p.y) != "", "one tick before the day is over: refused")
	_later(c, 1)
	t.check(c.placement_error("kiln", p.x, p.y) == "", "after the day it may build a kiln: %s" % c.placement_error("kiln", p.x, p.y))
	t.check(c.works_refused("glassworks") != "" and c.works_refused("cement_works") != "", "and no works nobody asked for")
	b.up_dl[R.BRICKS] = int(step[R.BRICKS]) - 1
	t.check(c.econ_works_want()[R.BRICKS] == 1, "what was brought is not asked for again")
	b.up_dl[R.BRICKS] = int(step[R.BRICKS])
	t.check(c.econ_works_want().is_empty(), "all brought: nothing is asked")
	b.up_dl[R.BRICKS] = 0
	b["own"] = 5
	t.check(c.econ_works_want().is_empty(), "a family's own level up is not the town's")

## Bricks come out of it: stone and coal in, no power.
func test_space_works_kiln_burns(t) -> void:
	var s = PadT._sim()
	var c = s.colony
	c.tech.done["brickmaking"] = true
	var p := PadT._spot(s, 6, 7)
	var b := PadT._add(s, "kiln", p.x, p.y)
	PadT._add(s, "warehouse", p.x, p.y + 4)
	for r in Defs.RES_COUNT:
		c.stock[r] = 0
	c.stock[R.BREAD] = 300
	c.stock[R.STONE] = 20
	c.stock[R.COAL] = 10
	c.set_workers(int(b.id), 2)
	var n := PadT._run(s, 12000, func() -> bool: return int(c.stock[R.BRICKS]) >= 6)
	t.check(n >= 0, "six bricks reach the store: %d" % int(c.stock[R.BRICKS]))
	t.check(PadT._held(s, R.STONE) < 20 and PadT._held(s, R.COAL) < 10, "for stone and coal")

func test_space_works_saved(t) -> void:
	var s = _asking()
	var c = s.colony
	t.check(not c.to_dict().has("works_ask"), "a town that asked for nothing saves nothing of it")
	var h0: int = s.state_hash()
	_later(c, 0)
	t.check(s.state_hash() != h0, "the time is in the hash")
	c.works_ask["glassworks"][0] = int(c.works_ask["glassworks"][0]) - Defs.DAY_TICKS
	c.econ_works_asked(c.econ_works_want())
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), s2) == "", "the save loads")
	var c2 = s2.colony
	t.check(c2.works_ask == c.works_ask and s2.state_hash() == s.state_hash(), "the same after loading: %s, %s" % [c.works_ask, c2.works_ask])
	t.check(c2.works_refused("glassworks") == "" and c2.works_refused("cement_works") != "", "and the same is allowed")
	for i in 600:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "and it goes on the same")

## The real row in the build menu: hidden, then there, then a click on it places the works.
func scene_test_space_works_menu(t) -> void:
	for kind: String in GOOD:
		var s = _asking(kind)
		var c = s.colony
		c.tech.chartered = true
		var dock = BuildDock.new()
		var inv = Inventory.new()
		t.root.add_child(dock)
		t.root.add_child(inv)
		inv.open(s)
		var got: Array = []
		dock.picked.connect(func(id): got.append(id))
		dock.refresh(s)
		inv.refresh(s)
		t.check(dock.rows.has(kind) and inv.tiles.has(kind), "%s: both menus know it" % kind)
		if not dock.rows.has(kind) or not inv.tiles.has(kind):
			continue
		t.check(not dock.rows[kind].visible and not inv.tiles[kind].visible, "%s: not shown while companies may still make it" % kind)
		_later(c, 0)
		_later(c, Defs.DAY_TICKS)
		dock.refresh(s)
		inv.refresh(s)
		t.check(dock.rows[kind].visible and not dock.is_locked(kind), "%s: in the build menu after the day" % kind)
		t.check(inv.tiles[kind].visible and not inv.is_locked(kind), "%s: and in the big one" % kind)
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = true
		dock.rows[kind].gui_input.emit(press)
		t.check(got == [kind], "%s: a click on its row takes it in hand: %s" % [kind, got])
		var p := PadT._spot(s, 2, 2)
		if not got.is_empty():
			PadT._cmd(s, Commands.place(s.tick, String(got[0]), p.x, p.y))
		t.check(_count(c, kind) == 1, "%s: the site stands" % kind)
		dock.refresh(s)
		inv.refresh(s)
		t.check(not dock.rows[kind].visible and not inv.tiles[kind].visible, "%s: one is all: gone from the menus" % kind)
		dock.queue_free()
		inv.queue_free()
