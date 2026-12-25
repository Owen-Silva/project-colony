extends RefCounted
## v0.3.1 fault: level 3-5 of nearly every building takes bricks, concrete or glass, and only a company could found the
## works that make them. None ever did, the town never asked for them, and the orders waited for ever without a word.
## Now: before its charter the town builds its own at once; after it, once it has asked for a day and none came.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Commands = preload("res://sim/commands.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const Inventory = preload("res://ui/inventory.gd")
const Contract = preload("res://ui/contract.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const Levels = preload("res://sim/levels.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const R = Defs.Res

const SEED := 515
const GOOD := {"glassworks": R.GLASS, "cement_works": R.CONCRETE, "kiln": R.BRICKS}
const WORKS := 2          # the Works minister (sim/econ/officials.gd)
const TECHS := ["brickmaking", "cement", "glassmaking"]

# --- Helpers ---------------------------------------------------------------------------------------------------------

## A town before its charter, everything researched up to level 3's three goods.
static func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	s.difficulty = Defs.Difficulty.PEACEFUL
	s.colony.difficulty = Defs.Difficulty.PEACEFUL
	_techs(s.colony)
	return s

static func _techs(c) -> void:
	c.tech.levels_switch_on()
	c.tech.unlock_all(true)
	for node: String in TECHS:
		c.tech.done[node] = true

## A town with its charter, companies and families.
static func _chartered():
	var s = PayT._town_signed()
	_techs(s.colony)
	return s

static func _spot(s, w: int, h: int) -> Vector2i:
	var c = s.colony
	for r in range(6, 40):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var ok := true
				for oy in range(-1, h + 1):
					for ox in range(-1, w + 1):
						ok = ok and s.world.passable(posmod(c.home.x + dx + ox, Defs.WORLD_W), c.home.y + dy + oy)
				if ok:
					return Vector2i(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)
	return Vector2i(-1, -1)

static func _add(s, kind: String, p: Vector2i) -> Dictionary:
	var c = s.colony
	var b: Dictionary = c._new_building(kind, posmod(p.x, Defs.WORLD_W), p.y)
	c._add_building(b)
	c.debug_complete(int(b.id))
	return c.building(int(b.id))

static func _cmd(s, cmd: Dictionary) -> void:
	s.enqueue(cmd)
	s.step()

## Steps, always in daylight, until `until` says so. Returns the ticks used, or -1.
static func _run(s, most: int, until: Callable) -> int:
	for i in most:
		if until.call():
			return i
		s.step()
	return -1

## No bricks, concrete or glass anywhere: not in the store, not in the public's share, none bought and not brought.
static func _none(s) -> void:
	var c = s.colony
	for r: int in GOOD.values():
		c.stock[r] = 0
		if c.cit != null:
			c.cit.pub[r] = 0
		if c.econ != null and c.econ.chartered():
			c.econ.market.withdraw(DE.ACC_GOV, DE.good_of_res(r), 1000000)

static func _shut(s) -> void:      # every company that has a works is gone
	var fm = s.colony.econ.firms
	for f in fm.n:
		if fm.status[f] != DE.FS_FREE and GOOD.has(String(DE.SECTORS[fm.kind[f]].kind)):
			fm.status[f] = DE.FS_FREE

## A public sawmill on its way to level 3, which takes bricks.
static func _level_up(s) -> Dictionary:
	var b := _add(s, "sawmill", _spot(s, 2, 2))
	b.lv = 2
	_none(s)
	_cmd(s, Commands.upgrade(s.tick, int(b.id), 3))
	return b

## The hourly look, `ticks` later (the asking began that much earlier: the town's clock is the sim's own).
static func _later(c, ticks: int) -> void:
	for kind in c.works_ask:
		c.works_ask[kind][0] = int(c.works_ask[kind][0]) - ticks
	c.econ_works_asked(c.econ_works_want())

static func _asking():
	var s = _chartered()
	_shut(s)
	_level_up(s)
	_none(s)
	return s

static func _count(c, kind: String) -> int:
	return c.buildings.filter(func(b): return b.kind == kind).size()

# --- The rule --------------------------------------------------------------------------------------------------------

func test_bricks_before_the_charter(t) -> void:
	var s = _sim()
	var c = s.colony
	t.check(c.econ == null or not c.econ.chartered(), "setup: no charter")
	c.tech.sandbox = false
	c.tech.done.erase("brickmaking")
	var p := _spot(s, 2, 2)
	t.check(c.placement_error("kiln", p.x, p.y) != "", "not researched: refused")
	c.tech.done["brickmaking"] = true
	t.check(c.placement_error("kiln", p.x, p.y) == "", "no companies to wait for: at once: '%s'" % c.placement_error("kiln", p.x, p.y))
	c.stock[R.LOGS] = 50
	c.stock[R.STONE] = 60
	c.stock[R.CUT_STONE] = 20
	_cmd(s, Commands.place(s.tick, "kiln", p.x, p.y))
	t.check(_count(c, "kiln") == 1, "the order is taken")
	var q := _spot(s, 2, 2)
	t.check(c.placement_error("kiln", q.x, q.y) == "your town is building one already", "one of each: '%s'" % c.placement_error("kiln", q.x, q.y))

## It works there like the mason: a crew, stone and coal in, bricks out, no power and no market.
func test_bricks_a_kiln_burns(t) -> void:
	var s = _sim()
	var c = s.colony
	var p := _spot(s, 6, 7)
	var b := _add(s, "kiln", p)
	_add(s, "warehouse", p + Vector2i(0, 4))
	for r in Defs.RES_COUNT:
		c.stock[r] = 0
	c.stock[R.BREAD] = 300
	c.stock[R.STONE] = 20
	c.stock[R.COAL] = 10
	c.set_workers(int(b.id), 2)
	t.check(int(b.workers) == 2, "it takes a crew of two: %d" % int(b.workers))
	var n := _run(s, 20000, func() -> bool: return int(c.stock[R.BRICKS]) >= 6)
	t.check(n >= 0, "six bricks reach the store: %d, '%s'" % [int(c.stock[R.BRICKS]), c.building_status(b)])

## A kiln placed at level 3 takes bricks, and the town may have only this one: it would wait for itself for ever.
func test_bricks_never_out_of_itself(t) -> void:
	var s = _sim()
	var c = s.colony
	var p := _spot(s, 3, 3)
	for kind: String in GOOD:
		var good := int(Defs.bdef(kind).craft.out)
		for l in range(Levels.base_level(kind), Levels.max_level(kind) + 1):
			var own: bool = int(Levels.cost(kind, l)[good]) > 0
			var err := Levels.place_level_error(c, kind, l)
			if own:
				t.check(err != "" and Levels.needs_own_good(kind, l), "%s level %d takes its own good: '%s'" % [kind, l, err])
			else:                                     # only what refused it before: the research, the charter, the stage
				t.check(err == Levels.level_unlocked(c, kind, l) and not Levels.needs_own_good(kind, l), "%s level %d: '%s'" % [kind, l, err])
	t.check(int(Levels.cost("kiln", 3)[R.BRICKS]) > 0, "setup: a level 3 kiln takes bricks")
	var why := String(c.placement_error("kiln", p.x, p.y, 3))
	t.check(why == "it takes bricks to build. Place level 1 first, then level it up", "it says why: '%s'" % why)
	_cmd(s, Commands.place(s.tick, "kiln", p.x, p.y, 3))
	t.check(_count(c, "kiln") == 0, "not placed")
	t.check(Levels.place_level_error(c, "sawmill", 3) == "", "every other building as before")
	_cmd(s, Commands.place(s.tick, "kiln", p.x, p.y))
	t.check(_count(c, "kiln") == 1, "level 1 is")

## And it goes on burning while its own level up waits for the bricks.
func test_bricks_burns_for_itself(t) -> void:
	var s = _sim()
	var c = s.colony
	var p := _spot(s, 6, 7)
	var b := _add(s, "kiln", p)
	_add(s, "warehouse", p + Vector2i(0, 4))
	b.lv = 2
	for r in Defs.RES_COUNT:
		c.stock[r] = 0
	c.stock[R.BREAD] = 300
	c.stock[R.STONE] = 20
	c.stock[R.COAL] = 10
	_cmd(s, Commands.upgrade(s.tick, int(b.id), 3))
	t.check(int(b.get("up", 0)) == 3, "setup: the level up is ordered: %s" % [b.get("up", 0)])
	c.set_workers(int(b.id), 2)
	var bricks := func() -> int: return int(c.stock[R.BRICKS]) + (int(b.up_dl[R.BRICKS]) if b.has("up_dl") else 0)
	var n := _run(s, 20000, func() -> bool: return bricks.call() >= 4)
	t.check(n >= 0, "it burns bricks for itself: %d, '%s'" % [bricks.call(), c.building_status(b)])

func test_bricks_a_level_up_asks(t) -> void:
	var s = _chartered()
	var c = s.colony
	t.check(c.econ.chartered(), "setup: a charter")
	_shut(s)
	t.check(c.econ_works_want().is_empty(), "nothing is raised: nothing is asked")
	_later(c, 0)
	t.check(c.works_ask.is_empty() and not c.to_dict().has("works_ask"), "and nothing is kept of it")
	var b := _level_up(s)
	t.check(int(b.get("up", 0)) == 3, "setup: the level up is on its way")
	if not b.has("up"):
		return
	var step: Array = Levels.step_cost("sawmill", 3)
	var w: PackedInt64Array = c.econ_works_want()
	t.check(w.size() == Defs.RES_COUNT and int(step[R.BRICKS]) > 0 and w[R.BRICKS] == int(step[R.BRICKS]) - int(b.up_dl[R.BRICKS]), "the town asks for its bricks: %s" % [w])
	b.up_dl[R.BRICKS] = int(step[R.BRICKS]) - 1
	t.check(c.econ_works_want()[R.BRICKS] == 1, "what was brought is not asked for again")
	b.up_dl[R.BRICKS] = int(step[R.BRICKS])
	t.check(c.econ_works_want().is_empty(), "all brought: nothing is asked")
	b.up_dl[R.BRICKS] = 0
	b["own"] = 5
	t.check(c.econ_works_want().is_empty(), "a family's own level up is not the town's")

## The economy's own hour starts the time and really asks the market.
func test_bricks_the_hour_asks(t) -> void:
	var s = _asking()
	var c = s.colony
	var e = c.econ
	c.works_ask.clear()
	e.sim = s
	e.gov._deliver_hour(e, c)
	e.sim = null
	t.check(c.works_ask.keys() == ["kiln"], "the hour starts the time for bricks: %s" % [c.works_ask])
	t.check(e.gov._build_want(e, c, R.BRICKS) > 0, "and bricks are on the state's list")

func test_bricks_after_a_day(t) -> void:
	var s = _asking()
	var c = s.colony
	c.works_ask.clear()
	var p := _spot(s, 2, 2)
	t.check(c.works_state("kiln") == c.WORKS_ASK and c.placement_error("kiln", p.x, p.y).begins_with("companies build"), "refused before the town asked: '%s'" % c.placement_error("kiln", p.x, p.y))
	_later(c, 0)
	_later(c, Defs.DAY_TICKS - 1)
	t.check(c.works_refused("kiln") == "companies build these first. If none sells you bricks by tomorrow, you can build your own", "one tick before the day is over: '%s'" % c.works_refused("kiln"))
	t.check(int(c.works_ask["kiln"][2]) == 0, "and nobody was told")
	_later(c, 1)
	t.check(c.placement_error("kiln", p.x, p.y) == "", "allowed after the day: '%s'" % c.placement_error("kiln", p.x, p.y))
	t.check(int(c.works_ask["kiln"][2]) == 1, "and the player is told")
	t.check(c.works_refused("glassworks") != "" and c.works_refused("cement_works") != "", "and no works nobody asked for")
	t.check(int(Defs.bdef("kiln").cost[R.BRICKS]) == 0, "the first kiln needs no bricks")
	_cmd(s, Commands.place(s.tick, "kiln", p.x, p.y))
	t.check(_count(c, "kiln") == 1, "the order is taken")
	var q := _spot(s, 2, 2)
	_cmd(s, Commands.place(s.tick, "kiln", q.x, q.y))
	t.check(_count(c, "kiln") == 1 and c.placement_error("kiln", q.x, q.y).begins_with("your town"), "one stays one")
	var w: PackedInt64Array = c.econ_works_want()
	t.check(w[R.STONE] >= 30, "the market is asked for the kiln's own goods: %d stone" % w[R.STONE])

func test_bricks_some_came(t) -> void:
	var s = _asking()
	var c = s.colony
	_later(c, 0)
	_later(c, Defs.DAY_TICKS / 2)
	c.stock[R.BRICKS] = 1
	c.cit.pub[R.BRICKS] = 1
	_later(c, Defs.DAY_TICKS / 2)
	t.check(c.works_refused("kiln") != "", "one brick came, the day starts again")
	_later(c, Defs.DAY_TICKS)
	t.check(c.works_refused("kiln") == "", "and none for a day after it: '%s'" % c.works_refused("kiln"))
	var told := func() -> int: return str(s.events).count("Nobody sells the town any bricks")
	t.check(told.call() == 1, "setup: the player heard it: %d" % told.call())
	for n in [2, 3]:
		c.stock[R.BRICKS] = n
		c.cit.pub[R.BRICKS] = n
		_later(c, 0)
		_later(c, Defs.DAY_TICKS)
	t.check(c.works_refused("kiln") == "" and told.call() == 1, "a few bricks now and then: he hears it once, not every day: %d" % told.call())
	c.stock[R.BRICKS] = 500
	c.cit.pub[R.BRICKS] = 500
	_later(c, 1)
	t.check(not c.works_ask.has("kiln") and c.works_refused("kiln") != "", "enough in store, nothing is asked")

func test_bricks_a_company_has_one(t) -> void:
	var s = _asking()
	var c = s.colony
	var fm = c.econ.firms
	_later(c, 0)
	_later(c, Defs.DAY_TICKS)
	t.check(c.works_refused("kiln") == "", "setup: the town may")
	var si := -1
	for i in DE.SECTORS.size():
		if String(DE.SECTORS[i].kind) == "kiln":
			si = i
	t.check(si >= 0 and fm.n > 0, "setup: a kiln is a sector")
	if si < 0 or fm.n == 0:
		return
	fm.kind[0] = si
	for st: int in [DE.FS_BUILDING, DE.FS_ACTIVE, DE.FS_MOTHBALL, DE.FS_DISTRESS]:
		fm.status[0] = st
		t.check(c.works_refused("kiln") == "a company has one already. If it sells the town no bricks for 3 days, you can build your own", "state %d: '%s'" % [st, c.works_refused("kiln")])
	_later(c, Defs.DAY_TICKS * 2 - 1)
	t.check(c.works_state("kiln") == c.WORKS_FIRM, "one tick before the three days are over")
	_later(c, 1)
	t.check(c.works_refused("kiln") == "", "three days in vain: a company that only stands there stops nobody: '%s'" % c.works_refused("kiln"))
	c.stock[R.BRICKS] = 1
	c.cit.pub[R.BRICKS] = 1
	_later(c, 0)
	t.check(c.works_state("kiln") == c.WORKS_FIRM, "it sold one: the three days start again")
	_later(c, Defs.DAY_TICKS)
	fm.status[0] = DE.FS_LIQUIDATING
	t.check(c.works_refused("kiln") == "", "one being wound up does not count")
	var p := _spot(s, 2, 2)
	t.check(int(c.econ_place("kiln", p.y * Defs.WORLD_W + p.x, 1)) == 0, "a company's kiln stays off the map, as before")

## The town's own kiln asks for stone and coal only as long as bricks are short.
func test_bricks_feeds_the_kiln(t) -> void:
	var s = _asking()
	var c = s.colony
	var b := _add(s, "kiln", _spot(s, 2, 2))
	c.set_workers(int(b.id), 2)
	var w: PackedInt64Array = c.econ_works_want()
	for row in Defs.bdef("kiln").craft.ins:
		t.check(w[int(row[0])] == int(row[1]) * c.PLANT_CRAFTS, "asks for its %s: %d" % [Defs.RES_NAMES[row[0]], w[int(row[0])]])
	c.stock[R.BRICKS] = 1000
	c.cit.pub[R.BRICKS] = 1000
	w = c.econ_works_want()
	for row in Defs.bdef("kiln").craft.ins:
		t.check(w[int(row[0])] == 0, "enough made, no more %s: %d" % [Defs.RES_NAMES[row[0]], w[int(row[0])]])

## The town keeps the stone it had at its charter for building, so its workshops rest at that line. A kiln whose bricks a
## building waits for works past it (only the stone open sites wait for stays), or a town that signed with much stone
## would never burn a brick.
func test_bricks_past_the_reserve(t) -> void:
	var s = _asking()
	var c = s.colony
	var b := _add(s, "kiln", _spot(s, 2, 2))
	c.set_workers(int(b.id), 2)
	c.cit_host.held.erase(int(b.id))
	c.econ.gov.set_reserve(R.STONE, 200)           # lane reserve-cap: the player's own numbers count in full
	c.econ.gov.set_reserve(R.COAL, 50)
	var hold := func(r: int, n: int) -> void:
		c.stock[r] = n
		c.cit.pub[r] = n
	hold.call(R.STONE, 150)
	hold.call(R.COAL, 40)
	c.cit_host._need_tick = -1
	t.check(int(c.cit_host._site_need(0, R.STONE)) == 0 and int(c.cit_host._site_need(0, R.BRICKS)) > 0, "setup: bricks are waited for, stone is not")
	t.check(not c.cit_host.pub_stocked(b), "150 stone, 200 kept: it burns bricks for the order that waits")
	hold.call(R.BRICKS, int(c.cit_host._site_need(0, R.BRICKS)))
	t.check(c.cit_host.pub_stocked(b), "the order has its bricks: the kept stone stays")
	var says := "\n".join(ColonyHud.building_lines(s, b))
	t.check(says.contains("the town saves its stone") and not says.contains("has enough"), "and the panel says why: %s" % says)
	hold.call(R.BRICKS, 0)
	hold.call(R.STONE, 15)
	var site: Dictionary = c._new_building("barracks", posmod(c.home.x + 20, Defs.WORLD_W), c.home.y)
	c._add_building(site)
	c.cit_host._need_tick = -1
	t.check(int(c.cit_host._site_need(0, R.STONE)) >= 15 and c.cit_host.pub_stocked(b), "a site waits for the last stone: the kiln leaves it")
	t.check(Contract.maker_line(c, "kiln") == "Your kiln stands still: the town saves its stone for building.", "the building that waits says so: %s" % Contract.maker_line(c, "kiln"))

## The Works minister orders what the town may build and waits for, one of each, and says so; without one it is the
## player's to do.
func test_bricks_works_minister(t) -> void:
	var s = _asking()
	var c = s.colony
	var e = c.econ
	_later(c, 0)
	var day := func() -> void:
		e.sim = s
		if e.officials.filled(WORKS):
			e.officials._works_own(e)
		e.sim = null
	var cands: Array = e.officials.candidates(WORKS)
	t.check(not cands.is_empty(), "setup: somebody wants the post")
	if cands.is_empty():
		return
	_cmd(s, CE.hire_official(s.tick, "works", int(cands[0].cand)))
	t.check(e.officials.filled(WORKS), "setup: a Works minister")
	day.call()
	t.check(_count(c, "kiln") == 0, "companies come first for him too")
	_later(c, Defs.DAY_TICKS)
	t.check(_count(c, "kiln") == 0 and c.works_refused("kiln") == "", "setup: the town may, nothing stands: '%s'" % c.works_refused("kiln"))
	var gov: int = e.ledger.bal(DE.ACC_GOV)
	day.call()
	t.check(_count(c, "kiln") == 1, "he orders a kiln")
	t.check(_count(c, "cement_works") + _count(c, "glassworks") == 0, "and nothing that nobody waits for")
	t.check(e.ledger.bal(DE.ACC_GOV) == gov, "it costs its goods, like the player's")
	t.check(str(s.events).contains("The Works minister ordered a kiln"), "the player hears it: %s" % [s.events.slice(-3)])
	t.check(e.officials._why_line(e.officials.record[WORKS][-1]).contains("ordered a kiln: nobody sold the town any bricks"), "and it is in his record: %s" % e.officials._why_line(e.officials.record[WORKS][-1]))
	day.call()
	t.check(_count(c, "kiln") == 1, "one stays one")

## The whole way in a town below the stone it keeps: stone and coal are carried in, bricks are burnt and brought to the
## building that waits.
func test_bricks_all_the_way(t) -> void:
	var s = _asking()
	var c = s.colony
	var up: Dictionary = c.buildings.filter(func(q): return q.has("up"))[0]
	var p := _spot(s, 6, 7)
	var b := _add(s, "kiln", p)
	_add(s, "warehouse", p + Vector2i(0, 4))
	for i in 2:
		_add(s, "warehouse", _spot(s, 3, 3))
	for r in c.stock.size():                       # the test town starts with thousands of everything: no room for a brick
		var out: int = maxi(0, int(c.cit.pub[r]) - (100 if c.is_food(r) else 20))
		c.stock[r] -= out
		c.cit.pub[r] -= out
	c.set_workers(int(b.id), 2)
	for row in [[R.STONE, 150, 5000], [R.COAL, 75, 2000]]:     # in store, kept
		c.stock[row[0]] = row[1]
		c.cit.pub[row[0]] = row[1]
		c.econ.gov.set_reserve(row[0], row[2])
	c.cit_host._need_tick = -1
	t.check(int(c.cit_host._state_keep(R.STONE)) == 5000 and int(c.cit_host._site_need(0, R.BRICKS)) > 0, "setup: the town keeps more stone than it has, bricks are waited for")
	t.check(c.room_for(R.BRICKS) >= 20, "setup: the store has room for bricks: %d (%d of %d full, %d for food)" % [c.room_for(R.BRICKS), c.stock_total(), c.capacity(), c.food_room()])
	t.check(c.cit_host.avail_for(b, R.STONE) > 0 and c.cit_host.avail_for(b, R.COAL) > 0, "its stone and coal may be carried in: %d, %d" % [c.cit_host.avail_for(b, R.STONE), c.cit_host.avail_for(b, R.COAL)])
	var fed := _run(s, Defs.DAY_TICKS, func() -> bool: return int(b.inp[R.STONE]) > 0)
	t.check(fed >= 0, "stone comes to the kiln")
	var got := _run(s, Defs.DAY_TICKS * 2, func() -> bool: return not up.has("up") or int(up.up_dl[R.BRICKS]) > 0)
	t.check(got >= 0, "and its bricks to the sawmill: %s, in store %d, the kiln %s" % [up.get("up_dl", []), c.stock[R.BRICKS], c.building_status(b)])
	b["own"] = 5
	t.check(not c.cit_host.good_waited_for(b), "a family's kiln keeps to the line")

## The player took the town's kiln down, as a site or finished: the minister does not put it back while the same need
## lasts; the player may.
func test_bricks_minister_leaves_it(t) -> void:
	for done: bool in [false, true]:
		var what := "finished" if done else "a site"
		var s = _asking()
		var c = s.colony
		var e = c.econ
		var day := func() -> void:
			e.sim = s
			e.officials._works_own(e)
			e.sim = null
		_later(c, 0)
		_later(c, Defs.DAY_TICKS)
		day.call()
		t.check(_count(c, "kiln") == 1, "%s, setup: he ordered one" % what)
		if _count(c, "kiln") != 1:
			return
		var id := int(c.buildings.filter(func(q): return q.kind == "kiln")[0].id)
		if done:
			c.debug_complete(id)
			_cmd(s, Contract.deconstruct(s.tick, id))
		else:
			_cmd(s, Commands.cancel(s.tick, id))
		t.check(_count(c, "kiln") == 0, "%s, setup: the player took it down" % what)
		_none(s)
		for i in 3:
			_later(c, Defs.DAY_TICKS)
			day.call()
		t.check(_count(c, "kiln") == 0, "%s: it stays down: %s" % [what, c.works_ask])
		c.stock[R.BRICKS] = 1                         # one comes in: the day starts again, the mark stays
		c.cit.pub[R.BRICKS] = 1
		_later(c, 0)
		_later(c, Defs.DAY_TICKS)
		day.call()
		t.check(_count(c, "kiln") == 0 and int(c.works_ask["kiln"][2]) == c.ASK_TOLD + c.ASK_LEFT, "%s: after a brick too: %s" % [what, c.works_ask])
		var s2 = Sim.new()
		t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), s2) == "" and s2.colony.works_ask == c.works_ask and s2.state_hash() == s.state_hash(), "%s: and after loading: %s" % [what, s2.colony.works_ask])
		t.check(typeof(s2.colony.works_ask["kiln"][2]) == TYPE_INT, "%s: a whole number" % what)
		var p := _spot(s, 2, 2)
		t.check(c.placement_error("kiln", p.x, p.y) == "", "%s: the player may: '%s'" % [what, c.placement_error("kiln", p.x, p.y)])
		c.stock[R.BRICKS] = 500                       # the need ends, and a new one begins
		c.cit.pub[R.BRICKS] = 500
		_later(c, 0)
		t.check(not c.works_ask.has("kiln"), "%s: enough in store ends it" % what)
		_none(s)
		_later(c, 0)
		_later(c, Defs.DAY_TICKS)
		day.call()
		t.check(_count(c, "kiln") == 1, "%s: the next need is his again: %s" % [what, c.works_ask])

## The minister's own day comes by itself.
func test_bricks_works_minister_day(t) -> void:
	var s = _asking()
	var c = s.colony
	var cands: Array = c.econ.officials.candidates(WORKS)
	if cands.is_empty():
		t.check(false, "setup: somebody wants the post")
		return
	_cmd(s, CE.hire_official(s.tick, "works", int(cands[0].cand)))
	var n := _run(s, Defs.DAY_TICKS * 5 / 2, func() -> bool: return _count(c, "kiln") > 0 or c.works_state("kiln") == c.WORKS_FIRM)
	t.check(n >= Defs.DAY_TICKS - 1000, "within two days and a half, not before the day of asking: %d, %s" % [n, c.works_ask])

## A town of 600 buildings: the look at all of them is short, and an hour of the state office takes one.
func test_bricks_big_town(t) -> void:
	var s = _asking()
	var c = s.colony
	var some: Array = c.buildings.filter(func(q): return q.done and not q.has("up"))
	var i := 0
	while c.buildings.size() < 600:
		c.buildings.append(some[i % some.size()])
		i += 1
	var t0 := Time.get_ticks_usec()
	for j in 50:
		c.econ_works_want()
	var want := (Time.get_ticks_usec() - t0) / 50
	t0 = Time.get_ticks_usec()
	for j in 50:
		c.works_state("kiln")
	var state := (Time.get_ticks_usec() - t0) / 50
	print("BRICKS 600 buildings: econ_works_want %d us (once an hour), works_state %d us" % [want, state])
	t.check(want < 5000 and state < 5000, "a third of a frame at most: %d us, %d us" % [want, state])
	var g = c.econ.gov
	g._ww_hour = PackedInt64Array()
	t.check(g._works_want(c).is_empty(), "inside the hour the first answer counts")
	g._ww_hour = null
	t.check(g._works_want(c)[R.BRICKS] > 0, "outside it is asked afresh")
	c.econ.sim = s
	g.hour(0)
	c.econ.sim = null
	t.check(g._ww_hour == null, "nothing is kept after the hour")

# --- Saves -----------------------------------------------------------------------------------------------------------

func test_bricks_saved(t) -> void:
	var s = _asking()
	var c = s.colony
	c.works_ask.clear()
	var h0: int = s.state_hash()
	_later(c, 0)
	t.check(s.state_hash() != h0, "the time is in the hash")
	var saved: Array = c.to_dict().keys()
	saved.sort()
	t.check(c.canonical_keys().has("works_ask") and c.canonical_keys() == PackedStringArray(saved), "and in the parts two games compare: %s" % [c.canonical_keys()])
	_later(c, Defs.DAY_TICKS)
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), s2) == "", "the save loads")
	var c2 = s2.colony
	t.check(c2.works_ask == c.works_ask and s2.state_hash() == s.state_hash(), "the same after loading: %s, %s" % [c.works_ask, c2.works_ask])
	t.check(int(c.works_ask["kiln"][2]) == 1, "setup: the player was told")
	for x in c2.works_ask["kiln"]:
		t.check(typeof(x) == TYPE_INT, "a whole number after loading too: %s" % [c2.works_ask])
	t.check(c2.canonical_part("works_ask") == c.canonical_part("works_ask"), "written the same: %s" % c2.canonical_part("works_ask"))
	t.check(c2.works_refused("kiln") == "", "and the same is allowed")
	for i in 600:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "and it goes on the same")

## A v0.3.0 save: the level 3 order waits, nothing of the asking is in it. It comes loose by itself.
func test_bricks_old_save_comes_loose(t) -> void:
	var s = _asking()
	s.colony.works_ask.clear()
	var text: String = SaveSystem.to_json(s, 1)
	t.check(not text.contains("works_ask"), "setup: a save without the key")
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(text, s2) == "", "it loads")
	var c = s2.colony
	var asked := _run(s2, Defs.DAY_TICKS / 6, func() -> bool: return c.works_ask.has("kiln"))
	t.check(asked >= 0, "within hours the town asks: %s" % [c.works_ask])
	var may := _run(s2, Defs.DAY_TICKS + Defs.DAY_TICKS / 6, func() -> bool: return c.works_state("kiln") == c.WORKS_MAY or c.works_state("kiln") == c.WORKS_FIRM)
	t.check(may >= 0, "and a day later there is a way: state %d, %s" % [c.works_state("kiln"), c.works_ask])

# --- What the player sees --------------------------------------------------------------------------------------------

## Both build menus: the row stands from the research on, grey with its reason, and changes by itself.
func scene_test_bricks_menus(t) -> void:
	var s = _asking()
	var c = s.colony
	var fm = c.econ.firms
	c.works_ask.clear()
	_later(c, 0)
	var dock = BuildDock.new()
	var inv = Inventory.new()
	t.root.add_child(dock)
	t.root.add_child(inv)
	inv.open(s)
	var look := func() -> void:
		s.tick += Defs.TICK_RATE          # a second on: nothing else tells the menus
		c.tick = s.tick
		dock.refresh(s)
		inv.refresh(s)
	look.call()
	for kind: String in GOOD:
		t.check(dock.rows.has(kind) and inv.tiles.has(kind), "%s: both menus know it" % kind)
		if not dock.rows.has(kind) or not inv.tiles.has(kind):
			dock.queue_free()
			inv.queue_free()
			return
		t.check(dock.rows[kind].visible and inv.tiles[kind].visible, "%s: shown once researched" % kind)
		t.check(dock.is_locked(kind) and inv.is_locked(kind), "%s: grey" % kind)
		t.check(Contract.locked_text(s, kind).begins_with("Companies build these first."), "%s: '%s'" % [kind, Contract.locked_text(s, kind)])
		t.check(Inventory.icon(kind) != null, "%s: has a picture" % kind)
	_later(c, Defs.DAY_TICKS)
	look.call()
	t.check(not dock.is_locked("kiln") and not inv.is_locked("kiln"), "the day is over: open in both, by themselves")
	t.check(Contract.locked_text(s, "kiln") == "", "and no reason is left")
	t.check(dock.is_locked("glassworks") and inv.is_locked("glassworks"), "the others stay grey")
	var got: Array = []
	dock.picked.connect(func(id): got.append(id))
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	dock.rows["kiln"].gui_input.emit(press)
	t.check(got == ["kiln"], "a click on its row takes it in hand: %s" % [got])
	t.check(dock.level_of_pick("kiln") == -1, "and at level 1, which takes no bricks: %d" % dock.level_of_pick("kiln"))
	var k0: int = fm.kind[0]
	var s0: int = fm.status[0]
	for i in DE.SECTORS.size():
		if String(DE.SECTORS[i].kind) == "kiln":
			fm.kind[0] = i
	fm.status[0] = DE.FS_ACTIVE
	look.call()
	t.check(dock.is_locked("kiln") and inv.is_locked("kiln"), "a company opened one: grey again in both")
	t.check(Contract.locked_text(s, "kiln") == "A company has one already. If it sells the town no bricks for 3 days, you can build your own.", "'%s'" % Contract.locked_text(s, "kiln"))
	fm.kind[0] = k0
	fm.status[0] = s0
	look.call()
	t.check(not dock.is_locked("kiln") and not inv.is_locked("kiln"), "it closed: open again")
	c.stock[R.BRICKS] = 500
	c.cit.pub[R.BRICKS] = 500
	_later(c, 1)
	look.call()
	t.check(dock.is_locked("kiln") and inv.is_locked("kiln"), "enough bricks: the need is over, grey again")
	c.tech.sandbox = false
	c.tech.done.erase("brickmaking")
	look.call()
	t.check(not dock.rows["kiln"].visible and not inv.tiles["kiln"].visible, "not researched: not in the menus")
	dock.queue_free()
	inv.queue_free()

## The building's own panel: what it waits for, and what to do.
func test_bricks_the_panel_says_it(t) -> void:
	var s = _asking()
	var c = s.colony
	var b: Dictionary = c.buildings.filter(func(q): return q.has("up"))[0]
	_later(c, 0)
	var says := func() -> String: return "\n".join(ColonyHud.building_lines(s, b))
	var need := int(Levels.step_cost("sawmill", 3)[R.BRICKS])
	t.check(String(says.call()).contains("Level 3 waits for") and String(says.call()).contains("%d bricks" % need), "what: %s" % says.call())
	t.check(String(says.call()).contains("Nobody makes bricks yet. If none is for sale by tomorrow, you can build a kiln."), "before the day is over: %s" % says.call())
	_later(c, Defs.DAY_TICKS)
	t.check(String(says.call()).contains("Nobody makes bricks yet. Build a kiln (Industry)."), "after it: %s" % says.call())
	var p := _spot(s, 2, 2)
	c._add_building(c._new_building("kiln", posmod(p.x, Defs.WORLD_W), p.y))
	t.check(String(says.call()).contains("Your kiln is being built."), "while it is built: %s" % says.call())
	c.stock[R.BRICKS] = 500
	c.cit.pub[R.BRICKS] = 500
	t.check(not String(says.call()).contains("bricks yet") and not String(says.call()).contains("Your kiln"), "bricks are there: no word of it: %s" % says.call())
	b["up_by"] = 5
	_none(s)
	t.check(not String(says.call()).contains("Level 3 waits"), "a family raises its own: not the town's worry")
