extends RefCounted
## Lane space-plants: the town builds its own electronics plant and alloy foundry, like a steel mill, and the market is
## asked for what they and the launch pad need.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Tech = preload("res://sim/tech.gd")
const Commands = preload("res://sim/commands.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const PadT = preload("res://tests/test_space_pad.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const OpenT = preload("res://tests/test_space_open.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const Inventory = preload("res://ui/inventory.gd")
const Contract = preload("res://ui/contract.gd")
const Art = preload("res://game/art/art.gd")
const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
const LevelsLadder = preload("res://game/art/levels_ladder.gd")
const Levels = preload("res://sim/levels.gd")
const Pad = preload("res://sim/space/pad.gd")
const R = Defs.Res

const PLANTS := {"electronics_plant": "electronics", "alloy_foundry": "space_alloys"}

## A plant with power, a storage and its crew; `made` bundles of its goods in storage.
static func _plant(kind: String, bundles: int):
	var s = PadT._sim()
	var c = s.colony
	var p := PadT._spot(s, 9, 9)
	var b := PadT._add(s, kind, p.x, p.y)
	PadT._add(s, "warehouse", p.x, p.y + 4)
	PadT._add(s, "power_pole", p.x + 3, p.y + 1)
	for i in 2:
		var g := PadT._add(s, "coal_generator", p.x + 5 + i * 2, p.y)
		g["fuel"] = 1000000
	for r in Defs.RES_COUNT:
		c.stock[r] = 0
	c.stock[R.BREAD] = 300
	for row in Defs.bdef(kind).craft.ins:
		c.stock[row[0]] = int(row[1]) * bundles
	c.set_workers(int(b.id), 2)
	return s

static func _of(s, kind: String) -> Dictionary:
	for b in s.colony.buildings:
		if b.kind == kind:
			return b
	return {}

# --- 1. In the menu, and built like any works -----------------------------------------------------------------------

func scene_test_space_plants_menu(t) -> void:
	for kind: String in PLANTS:
		var s = Sim.new()
		s.new_game(4242)
		var c = s.colony
		var tc = c.tech
		OpenT._tree(tc)
		var dock = BuildDock.new()
		var inv = Inventory.new()
		t.root.add_child(dock)
		t.root.add_child(inv)
		inv.open(s)
		var got: Array = []
		dock.picked.connect(func(id): got.append(id))
		inv.picked.connect(func(id): got.append(id))
		dock.refresh(s)
		inv.refresh(s)
		t.check(dock.rows.has(kind) and inv.tiles.has(kind), "%s: both menus know it" % kind)
		if not dock.rows.has(kind) or not inv.tiles.has(kind):
			continue
		t.check(not dock.rows[kind].visible and not inv.tiles[kind].visible, "%s: not shown before the charter" % kind)
		tc.chartered = true
		dock.refresh(s)
		inv.refresh(s)
		t.check(not dock.rows[kind].visible and not inv.tiles[kind].visible, "%s: not shown before its research" % kind)
		var p := PadT._spot(s, 2, 2)
		t.check(s.placement_error(kind, p.x, p.y).begins_with("locked"), "%s: and an order for it is refused: %s" % [kind, s.placement_error(kind, p.x, p.y)])
		tc.done[PLANTS[kind]] = true
		dock.refresh(s)
		inv.refresh(s)
		t.check(dock.rows[kind].visible and not dock.is_locked(kind), "%s: in the build menu after both" % kind)
		t.check(inv.tiles[kind].visible and not inv.is_locked(kind), "%s: and in the big one" % kind)
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = true
		dock.rows[kind].gui_input.emit(press)
		t.check(got == [kind], "%s: a click on its row takes it in hand: %s" % [kind, got])
		if not got.is_empty():
			PadT._cmd(s, Commands.place(s.tick, String(got[0]), p.x, p.y))
		var b := _of(s, kind)
		t.check(not b.is_empty() and not b.done, "%s: the site stands" % kind)
		dock.queue_free()
		inv.queue_free()

func test_space_plants_real_cost(t) -> void:
	for kind: String in PLANTS:
		var e := {}
		for x in Contract.picker_catalog():
			if String(x.id) == kind:
				e = x
		t.check(not e.is_empty() and String(e.category) == "Industry", "%s stands under Industry" % kind)
		var cost: Array = Defs.bdef(kind).cost
		t.check(cost.size() == Defs.RES_COUNT, "%s: a cost for every good" % kind)
		var n := 0
		for r in Defs.RES_COUNT:
			t.check(int(e.get("cost", {}).get(Defs.RES_IDS[r], 0)) == int(cost[r]), "%s: the menu shows its real %s" % [kind, Defs.RES_NAMES[r]])
			n += int(cost[r])
		t.check(n > 0, "%s is not free" % kind)
	t.check(PLANTS.keys() == Defs.SPACE_PLANTS, "these two are the town's alone: %s" % [Defs.SPACE_PLANTS])
	for kind in ["kiln", "cement_works", "glassworks"]:       # v0.3.1: the town's too, when no company sells their goods
		t.check(Defs.TOWN_MAKERS.has(kind) and Contract.is_buildable(kind) and not Defs.SPACE_PLANTS.has(kind), "%s stays open to companies" % kind)

## A site takes its goods and builders like any other, then works, and gives goods back when it is pulled down.
func test_space_plants_life(t) -> void:
	for kind: String in PLANTS:
		var s = PadT._sim()
		var c = s.colony
		c.tech.done[PLANTS[kind]] = true
		var p := PadT._spot(s, 6, 8)
		PadT._add(s, "warehouse", p.x, p.y + 4)
		for r in Defs.RES_COUNT:
			c.stock[r] = 0
		c.stock[R.BREAD] = 300
		var cost: Array = Defs.bdef(kind).cost
		for r in Defs.RES_COUNT:
			c.stock[r] += int(cost[r])
		PadT._cmd(s, Commands.place(s.tick, kind, p.x, p.y))
		var b := _of(s, kind)
		t.check(not b.is_empty(), "%s: placed" % kind)
		if b.is_empty():
			continue
		t.check(PadT._run(s, 40000, func() -> bool: return b.done) >= 0, "%s: hauled and built: %s" % [kind, b.delivered])
		for r in Defs.RES_COUNT:
			if r != R.BREAD and int(cost[r]) > 0:
				t.check(int(c.stock[r]) == 0, "%s: its %s are used" % [kind, Defs.RES_NAMES[r]])
		var bid := int(b.id)
		PadT._cmd(s, Commands.deconstruct(s.tick, bid))
		PadT._run(s, 3000, func() -> bool: return c.building(bid) == null)
		t.check(c.building(bid) == null and int(c.stock[R.STEEL]) > 0, "%s: pulled down, steel comes back: %d" % [kind, c.stock[R.STEEL]])

func test_space_plants_craft(t) -> void:
	for kind: String in PLANTS:
		var s = _plant(kind, 12)
		var c = s.colony
		var out: int = Defs.bdef(kind).craft.out
		var used := PadT._run(s, 30000, func() -> bool: return int(c.stock[out]) >= 10)
		t.check(used >= 0, "%s: goods hauled in, ten %s made: %d" % [kind, Defs.RES_NAMES[out], c.stock[out]])
		for row in Defs.bdef(kind).craft.ins:
			t.check(int(c.stock[row[0]]) <= int(row[1]) * 2, "%s: its %s went in: %d left" % [kind, Defs.RES_NAMES[row[0]], c.stock[row[0]]])

func test_space_plants_save_mid_craft(t) -> void:
	for kind: String in PLANTS:
		var s = _plant(kind, 12)
		var busy := func() -> bool:
			for a in s.colony.agents:
				if str(a.task.get("k", "")) == "craft" and a.work > 0:
					return true
			return false
		t.check(PadT._run(s, 12000, busy) >= 0, "%s: someone is at work" % kind)
		var s2 = Sim.new()
		t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), s2) == "", "%s: the save loads" % kind)
		t.check(s2.state_hash() == s.state_hash(), "%s: the loaded world is the same" % kind)
		for i in 2400:
			s.step()
			s2.step()
		var out: int = Defs.bdef(kind).craft.out
		t.check(s2.state_hash() == s.state_hash() and int(s2.colony.stock[out]) > 0, "%s: and stays the same while it makes goods: %d" % [kind, s2.colony.stock[out]])

func test_space_plants_two_machines(t) -> void:
	var a = _plant("electronics_plant", 12)
	var b = _plant("electronics_plant", 12)
	var bad := 0
	for i in 6000:
		for s in [a, b]:
			var c = s.colony
			if i == 100:
				var p := PadT._spot(s, 2, 2)
				for r in Defs.RES_COUNT:
					c.stock[r] += int(Defs.bdef("alloy_foundry").cost[r])
				s.enqueue(Commands.place(s.tick, "alloy_foundry", p.x, p.y))
			elif i == 2500:
				s.enqueue(Commands.set_workers(s.tick, int(_of(s, "electronics_plant").id), 0))
			s.step()
		if i % 100 == 0 and a.state_hash() != b.state_hash():
			bad += 1
	t.check(bad == 0 and a.state_hash() == b.state_hash(), "two machines, one world: %d differences" % bad)
	t.check(not _of(a, "alloy_foundry").is_empty() and int(a.colony.stock[R.ELECTRONICS]) + 1 > 0, "and both plants are in it")

# --- Pictures: nothing without one -----------------------------------------------------------------------------------

func scene_test_space_plants_pictures(t) -> void:
	var art = Art.get_set()
	var at = LevelsAtlas.new(art)
	for kind: String in PLANTS:
		var tex := Inventory.icon(kind)
		var im: Image = LevelsLadder.image_for(LevelsLadder.sprite_name(Levels.look({"kind": kind, "lv": 1}), kind))
		t.check(im != null and tex != null and tex.get_size() == Vector2(im.get_size()) and tex.get_image().get_data() == im.get_data(),
			"%s: its own picture in the menu, not the plain box: %s" % [kind, tex.get_size() if tex != null else null])
		var name: String = at.resolve("works", 1, kind)
		t.check(art.has(name), "%s: its picture on the map exists: %s" % [kind, name])

# --- 2. The market is asked ----------------------------------------------------------------------------------------

## The sandbox town starts with 9999 of everything and its storage is full: two warehouses and 20 of each good.
static func _roomy(s) -> void:
	var c = s.colony
	for i in 2:
		var p := PadT._spot(s, 3, 3)
		PadT._add(s, "warehouse", p.x, p.y)
	for r in Defs.RES_COUNT:
		c.stock[r] = 20
		c.cit.pub[r] = 20

## The state office by its own clock: every good gets its hour of the day, also the ones numbered above 23.
func test_space_plants_office_hours(t) -> void:
	t.check(R.GLASS >= DE.HOURS_PER_DAY, "setup: glass is numbered above the hours of a day: %d" % R.GLASS)
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	_roomy(s)
	var p := PadT._spot(s, 2, 2)
	PadT._add(s, "electronics_plant", p.x, p.y)
	for r: int in [R.GLASS, R.ELECTRONICS]:
		c.stock[r] = 0
		c.cit.pub[r] = 0
		e.market.withdraw(DE.ACC_GOV, DE.good_of_res(r), 1000000)
	e.market.supply_add(DE.ACC_FOREIGN, DE.good_of_res(R.GLASS), 200)
	t.check(c.econ_room(R.GLASS) >= c.PLANT_CRAFTS and c.econ_works_want()[R.GLASS] == c.PLANT_CRAFTS, "setup: a plant that wants glass and room for it: %d" % c.econ_room(R.GLASS))
	for h in DE.HOURS_PER_DAY + 1:
		e.gov.arrears_on = 0                         # a state that pays its bills
		e.hour(s)
	t.check(c.econ_stock(R.GLASS) == c.PLANT_CRAFTS, "a day later the glass on sale is in the store: %d (room %d, treasury %d)" % [c.econ_stock(R.GLASS), c.econ_room(R.GLASS), e.ledger.bal(DE.ACC_GOV)])

func test_space_plants_town_asks(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	t.check(e != null and e.chartered(), "setup: a town with its charter")
	_roomy(s)
	t.check(c.econ_works_want().is_empty(), "no plant, no pad: the town asks for nothing")
	var g: int = DE.good_of_res(R.GLASS)
	t.check(e.gov._build_want(e, c, R.GLASS) == 0, "and the state office buys no glass")
	var p := PadT._spot(s, 2, 2)
	var b: Dictionary = c._new_building("electronics_plant", posmod(p.x, Defs.WORLD_W), p.y)
	c._add_building(b)
	var w: PackedInt64Array = c.econ_works_want()
	t.check(not w.is_empty() and w[R.GLASS] == 5 and w[R.CONCRETE] >= 10, "a site asks for its own goods: %s" % [w])
	c.debug_complete(int(b.id))
	c.stock[R.ELECTRONICS] = 0
	c.cit.pub[R.ELECTRONICS] = 0
	w = c.econ_works_want()
	t.check(w[R.GLASS] == c.PLANT_CRAFTS and w[R.PARTS] >= c.PLANT_CRAFTS, "a standing plant for a small stock: %s" % [w])
	t.check(e.gov._build_want(e, c, R.GLASS) == c.PLANT_CRAFTS, "the state office wants the glass")
	# A company has glass to sell: it comes into storage, paid by the treasury.
	c.stock[R.GLASS] = 0
	c.cit.pub[R.GLASS] = 0
	for own: int in [g, DE.good_of_res(R.ELECTRONICS)]:      # what the state itself has on sale it would only take back
		e.market.withdraw(DE.ACC_GOV, own, 1000000)
	e.market.supply_add(DE.ACC_FOREIGN, g, 200)
	var state := ("sandbox %s, room %d, arrears %d (owed %d), tenders open %d, reserve %d, treasury %d" % [c.sandbox, c.econ_room(R.GLASS),
		e.gov.arrears_on, e.gov.arrears_owed(), e.contracts.state_pending(g), e.gov.reserve[R.GLASS], e.ledger.bal(DE.ACC_GOV)])
	e.gov.arrears_on = 0                             # a state that pays its bills: one in arrears buys nothing, on purpose
	t.check(c.econ_room(R.GLASS) >= c.PLANT_CRAFTS, "setup: room in the store: %d" % c.econ_room(R.GLASS))
	t.check(e.contracts.state_pending(g) == 0, "setup: no tender for glass is open: %d" % e.contracts.state_pending(g))
	var paid0: int = e.ledger.flow(DE.Tag.SALE_GOV, DE.PER_DAY) + e.ledger.flow(DE.Tag.SALE_GOV, DE.PER_PREV_DAY)
	e.sim = s
	var bids0: int = e.market.bq.size()
	e.gov._state_office(e, c, R.GLASS)
	t.check(e.market.bq.size() > bids0, "the state office bids for the glass on offer (%s)" % state)
	for h in 3:
		e.market.clear_b2b_hour(h)
		e.gov._deliver_hour(e, c)
	e.sim = null
	var paid: int = e.ledger.flow(DE.Tag.SALE_GOV, DE.PER_DAY) + e.ledger.flow(DE.Tag.SALE_GOV, DE.PER_PREV_DAY) - paid0
	t.check(c.econ_stock(R.GLASS) == c.PLANT_CRAFTS, "glass on sale reaches the store: %d" % c.econ_stock(R.GLASS))
	t.check(paid > 0, "and the treasury paid for it: %d" % paid)
	# What it makes stays for the rocket.
	c.stock[R.ELECTRONICS] = 40
	c.cit.pub[R.ELECTRONICS] = 40
	e.gov._state_office(e, c, R.ELECTRONICS)
	t.check(c.econ_stock(R.ELECTRONICS) == 40, "the town does not sell the electronics its rocket needs: %d" % c.econ_stock(R.ELECTRONICS))
	c.stock[R.ELECTRONICS] = 100
	c.cit.pub[R.ELECTRONICS] = 100
	t.check(c.econ_works_want()[R.GLASS] == 0, "enough for a pad and a rocket: no more glass is asked for")
	c.stock[R.ELECTRONICS] = 0
	c.cit.pub[R.ELECTRONICS] = 0
	c.cit_host.held[int(b.id)] = 0
	c.set_workers(int(b.id), 0)
	t.check(c.econ_works_want()[R.GLASS] == 0, "a plant the player emptied asks for nothing")

## Two rules for one store: the town keeps the goods of its one rocket (Colony._space_want), and the state office never sells
## into the reserve (Government._sells_to). The bigger number holds, also on Auto, where the reserve of a building material
## is what the public store held.
func test_space_plants_rocket_and_reserve(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	_roomy(s)
	for k in ["space_alloys", "rocketry", "space_flight"]:   # (no rocket is ordered before it is known)
		c.tech.done[k] = true
	var p := PadT._spot(s, 9, 9)
	var b := PadT._add(s, "launch_pad", p.x, p.y)
	c.tech.done[Pad.TECH] = true          # no rocket is ordered without it
	PadT._cmd(s, Commands.space_rocket(s.tick, int(b.id), true))
	t.check(Pad.busy(b), "setup: a rocket is on order")
	var r: int = R.STEEL
	t.check(c.econ_works_want()[r] == 48, "setup: a rocket on order wants 48 steel: %s" % [c.econ_works_want()])
	# [reserve, store, what the office may still sell]
	for row in [[10, 48, 0], [10, 90, 42], [300, 300, 0], [300, 320, 0], [300, 400, 100]]:
		e.gov.set_reserve(r, row[0])
		t.check(_office(s, r, row[1]) == row[2], "reserve %d, %d in store: %d may go, not %d" % [row[0], row[1], row[2], _office(s, r, row[1])])
		var left := _left(s, r, row[1])
		t.check(left >= maxi(48, row[0]) and (left < int(row[1])) == (int(row[2]) > 0), "and of %d the office leaves %d (reserve %d)" % [row[1], left, row[0]])
	_office(s, r, 200)
	e.gov.auto_reserve(r)
	var auto: int = e.gov.reserve[r]
	t.check(_office(s, r, maxi(48, auto)) == 0 and _left(s, r, maxi(48, auto)) == maxi(48, auto), "on Auto (%d) nothing under it is sold" % auto)

## `n` of good r in the public store: how much of it the office may sell.
static func _office(s, r: int, n: int) -> int:
	var c = s.colony
	c.stock[r] = n
	c.cit.pub[r] = n
	c.cit_host._need_tick = -1
	return c.econ.gov.office_above(c.econ, c, r)

## The same store after twelve rounds of the office at twice the usual price, all it offered bought each time.
static func _left(s, r: int, n: int) -> int:
	var c = s.colony
	var e = c.econ
	var g: int = DE.good_of_res(r)
	e.market.withdraw(DE.ACC_GOV, g, 1000000)
	_office(s, r, n)
	e.gov.arrears_on = 0
	e.market.prices[g] = maxi(int(e.market.prices[g]), int(e.market.ref_cost[g]) * 2)
	for i in 12:
		e.gov._state_office(e, c, r)
		e.market.withdraw(DE.ACC_GOV, g, 1000000)
	return c.econ_stock(r)

## The pad's concrete and steel, and the goods of a rocket once one is ordered.
func test_space_plants_pad_asks(t) -> void:
	var s = PadT._town(0)
	var c = s.colony
	var b := PadT._pad(s)
	t.check(c.econ_works_want()[R.STEEL] == 0, "a pad with no rocket ordered buys nothing")
	PadT._cmd(s, Commands.space_rocket(s.tick, int(b.id), true))
	var w: PackedInt64Array = c.econ_works_want()
	t.check(w[R.STEEL] == 48 and w[R.ALLOY] == 40 and w[R.ELECTRONICS] == 24, "a rocket on order asks for its goods: %s" % [w])
	b.done = false
	b.delivered = Defs.zeros()
	w = c.econ_works_want()
	t.check(w[R.CONCRETE] == 120 and w[R.STEEL] == 60, "a pad site for its concrete and steel: %s" % [w])

## The plants beside a pad make the goods of the ship on order, not of a rocket nobody wants. None on order: a rocket's.
func test_space_plants_make_for_the_kind_on_order(t) -> void:
	var s = PadT._town(0)
	var c = s.colony
	var pad := int(PadT._pad(s).id)
	for k: String in PLANTS:
		var at := PadT._spot(s, 3, 3)
		PadT._add(s, k, at.x, at.y)
	var none: PackedInt64Array = c.econ_works_want()
	t.check(none[R.ALLOY] >= 40 and none[R.ELECTRONICS] >= 24, "setup: with none on order a rocket's goods: %s" % [none])
	for row in [[0, 0, 0], [1, 24 - 40, 32 - 24], [2, 70 - 40, 60 - 24]]:
		PadT._cmd(s, Commands.space_rocket(s.tick, pad, true, 0, row[0]))
		t.check(Pad.busy(c.building(pad)) and Pad.kind_of(c.building(pad)) == row[0], "setup: kind %d is on order" % row[0])
		var w: PackedInt64Array = c.econ_works_want()
		t.check(w[R.ALLOY] - none[R.ALLOY] == row[1] and w[R.ELECTRONICS] - none[R.ELECTRONICS] == row[2],
			"kind %d: alloy %+d (%+d), electronics %+d (%+d)" % [row[0], w[R.ALLOY] - none[R.ALLOY], row[1], w[R.ELECTRONICS] - none[R.ELECTRONICS], row[2]])
		PadT._cmd(s, Commands.space_rocket(s.tick, pad, false))
		t.check(c.econ_works_want() == none, "called off: as before")

## Computer towns and companies: neither starts one.
func test_space_plants_only_the_player(t) -> void:
	for kind: String in PLANTS:
		for l in [Defs.BUILD_ORDER, Defs.BUILD_ORDER_S3, Defs.BUILD_ORDER_MODERN]:
			t.check(not l.has(kind), "%s is in no computer town's list" % kind)
	var s = PadT._sim()
	var c = s.colony
	var p := PadT._spot(s, 3, 3)
	for kind: String in PLANTS:
		c.tech.done[PLANTS[kind]] = true
		t.check(c.placement_error(kind, p.x, p.y) == "", "%s: the town may build one here: %s" % [kind, c.placement_error(kind, p.x, p.y)])
		t.check(c.econ_place(kind, Defs.tkey(p.x, p.y), DE.ACC_FIRM, 1) == 0, "%s: a company's puts no building on the map" % kind)
