extends RefCounted
## v0.2.1 lane L17: the bench scenes, shared by tools/l17_bench.gd (timed) and tests/test_l17_bench.gd (two-run
## hashes, market save round trip). Builders only: nothing here times or judges anything.
##   modern(s, plan)   -> 260 units on one field next to a 60-person colony: per side 80 trooper + 20 machine_gunner
##                        (infantry 100), 10 light_tank + 10 heavy_tank, 10 artillery; ENGAGE / AGGRESSIVE.
##                        Total 200 infantry + 40 tanks + 20 artillery (research/army-modern.md 9.3).
##   market_sim(seed)  -> a citizens Sim (Chill) with 12 family arms shops (6 smithy + 6 arsenal, owned by real
##                        household ids), 32 deals and 8 open requests (research/army-modern.md 3.6.13).
## The army scenes go through the Sim's own command path (army_spawn / army_focus); the market scene through the
## real ArmsHost with one bench override (BenchHost.am_staffed: a shop with no worker yet counts as 1, so bids and
## deals form on day 0 instead of waiting for the families to staff their new shops).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/colony_army.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const Compat = preload("res://tools/l17_compat.gd")
const A = ArmsScr.Arms

const SQ := 12
const SHOPS := 12
const REQUESTS := 8
const DEALS := 32

class BenchHost extends CA.ArmsHost:
	func am_staffed(bid: int) -> int:
		var b = _b(bid)
		return 0 if b == null else maxi(1, int(b.get("workers", 0)))

## --- Modern scene ---------------------------------------------------------------------------------------------

## Per side, in spawn order: [kind, count, squad size, rows back from the front]. Artillery 10 tiles behind.
const MODERN_SIDE := [["trooper", 80, 12, 0], ["machine_gunner", 20, 12, 0], ["light_tank", 10, 5, 4],
	["heavy_tank", 10, 5, 4], ["artillery", 10, 5, 10]]
const FRONT_GAP := 8        # tiles from the centre to each side's front row

## Spawns both sides through the Sim's queue (applied on the next step). Returns the squad plan for orders().
static func modern(s) -> Dictionary:
	var c = s.colony
	var cx := posmod(int(c.home.x) + 160, Defs.WORLD_W)
	var cy := int(c.home.y)
	var as_scr = load("res://tools/army_scenarios.gd")
	as_scr.arena(s.world, cx, cy, 40, 40)
	var plan: Array = []
	var want := 0
	for side in 2:
		var fac: int = AD.Faction.PLAYER if side == 0 else AD.Faction.BANDIT
		var dir := 1 if side == 0 else -1          # side 0 south of the centre, side 1 north
		var slot := 0
		for row: Array in MODERN_SIDE:
			var left: int = row[1]
			want += left
			while left > 0:
				var here := mini(int(row[2]), left)
				left -= here
				var x0 := cx - 25 + (slot % 10) * 5
				var back: int = int(row[3]) + (slot / 10) * 4
				var y0 := cy + dir * (FRONT_GAP + back) - (2 if dir < 0 else 0)
				s.enqueue({"type": "army_spawn", "tick": s.tick, "kind": String(row[0]), "faction": fac,
					"x": posmod(x0, Defs.WORLD_W), "y": y0, "n": here, "squad": -2})
				plan.append([fac, cx, cy])
				slot += 1
			slot = ((slot + 9) / 10) * 10   # next kind group starts a new row of blocks
	s.enqueue({"type": "army_focus", "tick": s.tick, "points": [[cx, cy]]})
	return {"plan": plan, "units": want, "cx": cx, "cy": cy}

## ENGAGE orders on every squad toward the centre (call after the spawn step).
static func orders(s, plan: Array) -> void:
	var as_scr = load("res://tools/army_scenarios.gd")
	for sq in plan.size():
		var p: Array = plan[sq]
		as_scr.order(s.army, sq, AD.Op.ENGAGE, int(p[1]), int(p[2]), AD.Stance.AGGRESSIVE)

## The modern scene on the 60-person colony; `army` (optional) replaces the Sim's army first (a timed subclass).
## Returns {"sim", "units", "spawned"} after the spawn step and the orders.
static func modern_sim(army = null, seed: int = 77) -> Dictionary:
	var s = Compat.colony60(seed)
	if army != null:
		army.attach(s)
		army.sim = null
		s.army = army
	for i in 600:
		s.step()
	var m := modern(s)
	s.step()
	orders(s, m.plan)
	return {"sim": s, "units": m.units, "spawned": int(s.army.live), "squads": m.plan.size()}

## --- Arms market scene ----------------------------------------------------------------------------------------

## A citizens Sim (Chill) with the arms market scene. `market` (optional): an arms_market instance to install
## (a timed subclass); else the colony's own. Returns {"sim", "market", "shops", "why"} (why != "" = setup failed).
static func market_sim(seed: int = 1, market = null) -> Dictionary:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	s.step()
	var c = s.colony
	if c.get("cit") == null:
		return {"sim": s, "market": null, "shops": [], "why": "no citizens facade"}
	c.tech.unlock_all(true)
	var host := BenchHost.new(c)
	c.arms_host = host
	var m = market if market != null else MarketScr.new(host)
	m.attach(host)
	c.arms_market = m
	var hids: PackedInt32Array = c.cit.household_ids()
	if hids.is_empty():
		return {"sim": s, "market": m, "shops": [], "why": "no households"}
	var shops: Array = []
	for i in SHOPS:
		var kind := "smithy" if i % 2 == 0 else "arsenal"
		var id := place_owned(c, kind, hids[i % hids.size()])
		if id <= 0 and kind != "smithy":
			id = place_owned(c, "smithy", hids[i % hids.size()])
		if id > 0:
			shops.append(id)
			m.add_maker(id)
	s.step()
	fill(s, m, shops)
	return {"sim": s, "market": m, "shops": shops, "why": "" if shops.size() == SHOPS else "only %d shops placed" % shops.size()}

## Place + finish one family workshop (own set before it completes, so the citizens see it as the family's).
static func place_owned(c, kind: String, hid: int) -> int:
	for off: Vector2i in c._rings(30):
		if maxi(absi(off.x), absi(off.y)) < 4 or posmod(off.x, 4) != 0 or posmod(off.y, 4) != 0:
			continue
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.building(id)["own"] = hid
				c.debug_complete(id)
				return id
	return 0

## Tops the market up to 32 deals (requests picked into deals) and 8 open requests. Deterministic: depends only on
## the sim state. Returns how many deals it added.
## What the harness orders: smithy items (spear, arrows) and arsenal items (musket, shot), so both shop kinds take deals
## (each maker holds at most MAKER_DEALS_MAX = 4; 6 smithies alone stop at 24).
const ITEMS := [A.SPEAR, A.MUSKET, A.ARROWS, A.SHOT]

static func fill(s, m, shops: Array) -> int:
	var day: int = int(s.tick) / Defs.DAY_TICKS
	var added := 0
	var guard := 0
	while m.deals_n() < DEALS and guard < 160:
		guard += 1
		var rid: int = m.post(ITEMS[guard % ITEMS.size()], 2, day + 12, 0, false)
		if rid < 0:
			break
		for bid in shops:
			m.maker_review(bid)
		if m.pick(rid, 0):
			added += 1
		m.cancel(rid)
	var k := 0
	while m.requests_n() < REQUESTS and k < 16:
		if m.post(ITEMS[k % ITEMS.size()], 5 + k % 4, day + 12, 0, false) < 0:
			break
		k += 1
	return added
