extends RefCounted
## v0.2.4 LV-CIT (research/building-levels.md 4.2, 4.3, 4.7): the citizens' side of building levels before the charter.
## - choices.gd's upgrade pass: a crowded household holding the step's goods grows its home one level; it never spends
##   past the 25 % keep; two runs choose the same (host stub; the stub's records carry a "desir" for the signal).
## - planner.gd: a levelled 2x2 sits at the NW of a free 3x3 plot, so Levels.grow_anchor's first try (grow SE) fits.
## - levels_growth.gd: LAND from the citizens land field, DEMAND and LEVER: a good lot reaches L4, a bad one stays low.
## - orders.gd _hire: set_workers' guard (family-owned, may_staff, children, the level cap).
## Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const Land = preload("res://sim/citizens/land.gd")
const Planner = preload("res://sim/citizens/planner.gd")
const Levels = preload("res://sim/levels.gd")
const LG = preload("res://sim/levels_growth.gd")
const Tech = preload("res://sim/tech.gd")
const Orders = preload("res://sim/orders.gd")

const PLANKS := Defs.Res.PLANKS
const WANTED := {"score": 60, "need": 15, "block": "", "parts": [["crowded", 30], ["centre", 20], ["road", 10]]}

# --- Upgrade trigger (choices.gd, doc 4.3) -------------------------------------------------------------------------

## A colony of one big family (6 adults, 2 children) living in a 4-bed shelter it owns; the shelter's record says the
## step is wanted (`desir`); the family holds `planks` planks. Returns [host, cit, hid, bid].
func _crowded(planks: int, desir: Dictionary) -> Array:
	var host = HostStub.new(7, 1, {"families": [[6, 2, 0]]})
	var cit = Citizens.new()
	cit.setup(host, 7, 1)
	host.attach(cit)
	cit.form_landing(host.landing_groups())
	var h: int = cit.hh.ids()[0]
	var p: Vector2i = host.free_spot("shelter", host.cit_center())
	var bid: int = host.place_done("shelter", p.x, p.y, 0)
	if bid == 0:
		return [host, cit, h, 0]
	cit._set_owner(bid, h)
	cit.hh.home[h] = bid
	for aid in cit.hh.members[h]:
		host.cit_set_home(int(aid), bid)
	host.cit_building(bid)["desir"] = desir
	var have: int = cit.hh.claim(h, PLANKS)
	if have > 0:
		cit.transfer(h, 0, PLANKS, have)
	if planks > 0:
		host.stock[PLANKS] += planks
		cit.redeposit(h, PLANKS, planks)
	return [host, cit, h, bid]

## The upgrade pass alone, on a fresh snapshot (as review() runs it). True = an upgrade started.
func _pass(cit, h: int, tick: int) -> bool:
	var ch = cit.ch
	ch._c = cit
	ch._snapshot(h)
	ch._needs(-1)
	ch._values()
	var ok: bool = ch._upgrade_pass(tick)
	ch._c = null
	return ok

func _step_planks() -> int:
	return int(Levels.upgrade_cost("shelter", 0, 1)[PLANKS])

func test_cit_levels_crowded_household_upgrades(t) -> void:
	var need := _step_planks()
	t.check(need > 0, "shelter -> house costs planks: %d" % need)
	var r := _crowded(need * 2, WANTED)
	var host = r[0]
	var cit = r[1]
	var h: int = r[2]
	var bid: int = r[3]
	t.check(bid != 0, "the shelter is placed")
	if bid == 0:
		return
	var ok := _pass(cit, h, 2000)
	var b: Dictionary = host.cit_building(bid)
	t.check(ok and int(b.get("up", 0)) == 1 and int(b.get("up_by", 0)) == h,
		"8 people in 4 beds with the planks: the shelter grows to level 1 (ok %s, up %d, by %d; log %s)"
		% [str(ok), int(b.get("up", 0)), int(b.get("up_by", 0)), str(cit.hh.reasons[h])])
	var said := false
	for line in cit.hh.reasons[h]:
		said = said or (str(line).contains("upgrades its shelter to level 1") and str(line).contains("crowded 30"))
	t.check(said, "the household says why (top parts): %s" % str(cit.hh.reasons[h]))
	t.check(not _pass(cit, h, 2001), "one upgrade at a time: the next review starts none")
	# Not wanted (score under need) or blocked: no upgrade.
	var r2 := _crowded(need * 2, {"score": 10, "need": 15, "block": "", "parts": [["far", 10]]})
	t.check(r2[3] != 0 and not _pass(r2[1], r2[2], 2000), "score under need: no upgrade")
	var r3 := _crowded(need * 2, {"score": 60, "need": 15, "block": "burning", "parts": []})
	t.check(r3[3] != 0 and not _pass(r3[1], r3[2], 2000), "blocked: no upgrade")
	# After the charter the econ side grows buildings, not the households.
	var r4 := _crowded(need * 2, WANTED)
	r4[1].chartered = true
	t.check(r4[3] != 0 and not _pass(r4[1], r4[2], 2000), "chartered: the household pass is off")

func test_cit_levels_keeps_a_quarter(t) -> void:
	var need := _step_planks()
	var edge: int = (need * 100 + 74) / 75     # smallest claim whose 75 % covers the step
	while edge * 75 / 100 < need:
		edge += 1
	var lo := _crowded(edge - 1, WANTED)
	t.check(lo[3] != 0 and not _pass(lo[1], lo[2], 2000),
		"%d planks held, step %d: spending it would leave under a quarter: no upgrade" % [edge - 1, need])
	var claim_lo: int = lo[1].hh.claim(lo[2], PLANKS)
	t.check(claim_lo == edge - 1, "nothing spent on a refusal: %d" % claim_lo)
	var hi := _crowded(edge, WANTED)
	t.check(hi[3] != 0 and _pass(hi[1], hi[2], 2000), "%d planks: 75 %% covers the step: it upgrades" % edge)
	var none := _crowded(0, WANTED)
	t.check(none[3] != 0 and not _pass(none[1], none[2], 2000), "no planks: no upgrade")

func test_cit_levels_same_choice_two_runs(t) -> void:
	var out: Array = []
	for run in 2:
		var r := _crowded(_step_planks() * 3, WANTED)
		var cit = r[1]
		var ok := _pass(cit, r[2], 3000)
		var b: Dictionary = r[0].cit_building(r[3])
		out.append([ok, r[3], int(b.get("up", 0)), str(cit.hh.reasons[r[2]]), JSON.stringify(cit.canonical()).sha256_text()])
	t.check(out[0] == out[1], "two runs choose the same: %s vs %s" % [str(out[0]).left(200), str(out[1]).left(200)])

# --- Plots (planner.gd, doc 4.7) -----------------------------------------------------------------------------------

func test_cit_levels_plots_leave_room_for_l2(t) -> void:
	var host = HostStub.new(3, 1, {"path": true})
	var land = Land.new()
	land.setup(host)
	var planner = Planner.new()
	planner.setup(host, land)
	var tick := 1000
	var placed: Array = []
	for i in 6:
		planner.request(1 + i, "house", host.cit_center(), tick)
		var r: Dictionary = {}
		for k in 5000:
			tick += 1
			planner.step(tick)
			r = planner.result(1 + i)
			if not r.is_empty():
				break
		if r.is_empty() or not bool(r.get("ok", false)):
			continue
		var bid: int = int(host.cit_place("house", int(r["x"]), int(r["y"]), 1 + i))
		if bid != 0:
			placed.append(bid)
	t.check(placed.size() >= 4, "houses placed: %d of 6" % placed.size())
	var l2: Vector2i = Levels.size("house", 2)
	t.check(l2 == Vector2i(3, 3), "house L2 is 3x3: %s" % str(l2))
	for bid in placed:
		var b: Dictionary = host.cit_building(bid)
		var x: int = int(b.x)
		var y: int = int(b.y)
		var bad := ""
		for oy in l2.y:
			for ox in l2.x:
				if ox < 2 and oy < 2:
					continue
				var v: int = int(host.cit_tile3(x + ox, y + oy))
				if (v & 4095) != 0 and bad == "":
					bad = "(%d,%d) holds %s" % [x + ox, y + oy, "a building" if (v & 1) != 0 else "a path"]
		t.check(bad == "", "house %d at (%d,%d): its 3x3 plot (grow SE) is free: %s" % [bid, x, y, bad])

# --- Land value (levels_growth.gd, doc 4.2) ------------------------------------------------------------------------

class FakeLand:
	var value := 20
	var centre := 20
	func value_at(_x: int, _y: int) -> int:
		return value
	func centre_at(_x: int, _y: int) -> int:
		return centre

class FakeHH:
	var home := {}
	var size := {}
	func ids() -> PackedInt32Array:
		var out := PackedInt32Array()
		for k in home.keys():
			out.append(int(k))
		out.sort()
		return out
	func size_of(h: int) -> int:
		return int(size.get(h, 0))

class FakeGov:
	var grants := false
	var bounties: Array = []
	func grants_on() -> bool:
		return grants

class FakeCit:
	var land = null
	var hh = null
	var gov = null
	var chartered := false
	var short_days := PackedInt32Array()

class FakePower:
	func ratio_of(_b: Dictionary) -> int:
		return 100

class FakeColony:
	var tech
	var buildings: Array = []
	var roads := {}
	var power = FakePower.new()
	var cit = null
	func is_road(x: int, y: int) -> bool:
		return roads.has("%d,%d" % [x, y])

## An L3 house (3x3 at (10, 10), id 5) with a road on its ring and a well in range, every level's tech unlocked;
## `value` / `centre` = the land field there, `people` live in it, grants on or off.
func _lot(value: int, centre: int, people: int, grants: bool) -> Array:
	var c := FakeColony.new()
	c.tech = Tech.new()
	c.tech.levels_switch_on()
	c.tech.unlock_all(true)
	for n in Tech.LEVELS_NODES:          # every stage's level techs (unlock_all opens only the open stages)
		c.tech.done[n.id] = true
	c.roads["13,11"] = true
	c.buildings = [{"kind": "well", "x": 12, "y": 14, "w": 1, "h": 1, "done": true}]
	var cit := FakeCit.new()
	var land := FakeLand.new()
	land.value = value
	land.centre = centre
	cit.land = land
	var hh := FakeHH.new()
	hh.home[1] = 5
	hh.size[1] = people
	cit.hh = hh
	var gov := FakeGov.new()
	gov.grants = grants
	cit.gov = gov
	cit.short_days.resize(Defs.RES_COUNT)
	c.cit = cit
	var b := {"id": 5, "kind": "house", "lv": 3, "x": 10, "y": 10, "w": 3, "h": 3, "done": true}
	return [c, b]

func test_cit_levels_land_value_reaches_l4_on_a_good_lot(t) -> void:
	var good := _lot(100, 50, 40, true)        # centre, roads and services all round, 40 people in 24 beds, grants on
	var d: Dictionary = LG.desirability(good[0], good[1])
	t.check(d.need == LG.need(4) and d.block == "" and int(d.score) >= int(d.need),
		"good lot: L3 -> L4 wanted: %s" % str(d))
	var names: Array = []
	for p in d.parts:
		names.append(p[0])
		t.check(LG.CAUSES.has(p[0]), "part %s is a known cause" % str(p[0]))
	t.check(names.has("centre") and names.has("crowded") and names.has("grant"), "good lot parts: %s" % str(d.parts))
	var bad := _lot(20, 20, 2, false)           # the edge of the radius, nothing near, 2 people in 24 beds, no grants
	var e: Dictionary = LG.desirability(bad[0], bad[1])
	t.check(int(e.score) < int(e.need) and int(e.score) < LG.need(2), "bad lot stays low (under L2's %d): %s"
		% [LG.need(2), str(e)])
	var names2: Array = []
	for p in e.parts:
		names2.append(p[0])
	t.check(names2.has("far") and names2.has("roomy"), "bad lot parts: %s" % str(e.parts))
	# Same inputs, same answer (integers, sorted parts).
	t.check(LG.desirability(good[0], good[1]) == d, "desirability is a pure function of its inputs")
	# The empty-lot form reads the same land field.
	var lot: Dictionary = LG.lot_desirability(good[0], 10, 10, "house", 4)
	t.check(int(lot.score) > int(LG.lot_desirability(bad[0], 10, 10, "house", 4).score), "lot: good > bad: %s" % str(lot))
	# No land field (old FakeColony shape): the flat value stays.
	var flat := _lot(100, 50, 40, true)
	flat[0].cit = null
	var f: Dictionary = LG.desirability(flat[0], flat[1])
	t.check(f.parts == [["land", LG.LAND_FLAT]], "no citizens: flat land: %s" % str(f))

# --- _hire guard (orders.gd) ---------------------------------------------------------------------------------------

class FakeCitHost:
	var allow := true
	func may_staff(_a: Dictionary, _b: Dictionary) -> bool:
		return allow

class HireColony:
	var cit_host = null
	var by_id := {}
	func building(id: int):
		return by_id.get(id)
	func _release(_a: Dictionary) -> void:
		pass

func test_cit_levels_hire_guard(t) -> void:
	var o = Orders.new()
	var c := HireColony.new()
	var cap: int = int(Levels.row({"kind": "woodcutter", "done": true}).cap)
	t.check(cap > 0, "a woodcutter has crew places: %d" % cap)
	var b := {"id": 9, "kind": "woodcutter", "done": true, "workers": 0, "own": 0}
	c.by_id[9] = b
	var a := {"id": 1, "b": 0, "ls": 0, "wait": 0}
	t.check(o._hire(c, a, b) and int(b.workers) == 1 and int(a.b) == 9, "public, no citizens host: hired")
	b.workers = cap
	var a2 := {"id": 2, "b": 0, "ls": 0, "wait": 0}
	t.check(not o._hire(c, a2, b) and int(b.workers) == cap and int(a2.b) == 0, "full at its level cap: refused")
	b.workers = 0
	var kid := {"id": 3, "b": 0, "ls": 1, "wait": 0}
	t.check(not o._hire(c, kid, b) and int(b.workers) == 0, "a child: refused")
	c.cit_host = FakeCitHost.new()
	var fam := {"id": 10, "kind": "woodcutter", "done": true, "workers": 0, "own": 4}
	t.check(not o._hire(c, {"id": 4, "b": 0, "ls": 0, "wait": 0}, fam) and int(fam.workers) == 0,
		"a family-owned building: refused")
	c.cit_host.allow = false
	t.check(not o._hire(c, {"id": 5, "b": 0, "ls": 0, "wait": 0}, b) and int(b.workers) == 0, "may_staff no: refused")
	c.cit_host.allow = true
	t.check(o._hire(c, {"id": 6, "b": 0, "ls": 0, "wait": 0}, b) and int(b.workers) == 1, "may_staff yes: hired")
