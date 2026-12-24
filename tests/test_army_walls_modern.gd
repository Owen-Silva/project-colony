extends RefCounted
## v0.2.1 modern defences (lane v021-L10: sim/army/walls.gd + sim/army/defences.gd). The new pieces (concrete_wall,
## bunker, mg_nest, at_gun) and their stats, upgrade in place (cost = difference, hp% kept, pending / finish /
## cancel), mg_nest and at_gun guns, the bunker garrison (4 slots, +4 tiles), landmines (vehicle vs foot, single
## use, re-armed with a LANDMINE), the SHOT-first / iron-fallback restock API, save round trips (old dicts load, the
## hash is unchanged without new state) and two identical runs giving the same hash.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const Defences = preload("res://sim/army/defences.gd")
const Arms = preload("res://sim/army/arms.gd")

const BX := 1000
const BY := 5000
const PF := AD.Faction.PLAYER       # player pid 0's faction

static func _arena():
	var w = World.new(77)
	for yy in range(-24, 25):
		for xx in range(-24, 25):
			w.set_tile(posmod(BX + xx, Defs.WORLD_W), BY + yy, Defs.Terrain.GRASS)
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = AD.Lod.HOT
	return a

static func _put(a, kind: String, fac: int, tx: int, ty: int) -> int:
	return a.spawn(kind, fac, posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2)

static func _run(d, a, t0: int, t1: int) -> void:
	for now in range(t0, t1):
		a.now = now
		d.tick(now)

## A gun piece of kind k for pid 0 at (BX, BY) with `rounds` own-mode rounds.
static func _gun(a, k: int, rounds: int) -> Defences:
	var w = Walls.new()
	w.place(BX, BY, k, PF, 0)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	d.add_turret(BX, BY, 0, 0, false)
	d.set_turret_ammo(BX, BY, rounds)
	return d

static func _stock(n: int) -> Array:
	var s: Array = []
	s.resize(Defs.RES_COUNT)
	s.fill(n)
	return s

# --- Kinds ----------------------------------------------------------------------------------------------

func test_walls_modern_kinds_and_stats(t) -> void:
	t.check(Walls.kind_id("concrete_wall") == Walls.CONCRETE and Walls.kind_id("bunker") == Walls.BUNKER, "new ids")
	t.check(Walls.kind_id("mg_nest") == Walls.MG_NEST and Walls.kind_id("at_gun") == Walls.AT_GUN, "gun ids")
	t.check(Walls.kind_name(Walls.TURRET) == "gun_turret" and Walls.kind_name(Walls.AT_GUN) == "at_gun", "names")
	t.check(Walls.kind_count() == Walls.KINDS.size() + Walls.KINDS_V021.size(), "kind_count covers both lists")
	t.check(Walls.is_gun(Walls.TURRET) and Walls.is_gun(Walls.MG_NEST) and Walls.is_gun(Walls.AT_GUN), "guns")
	t.check(not Walls.is_gun(Walls.BUNKER) and not Walls.is_gun(Walls.TOWER), "not guns")
	for nm in Walls.KINDS_V021:
		var c := Walls.cost(nm)
		var sum := 0
		for r in c:
			sum += int(r)
		t.check(c.size() == Defs.RES_COUNT and sum > 0, "%s has a cost" % nm)
	var w = Walls.new()
	t.check(w.place(BX, BY, "concrete_wall", PF, 0) == "" and w.place(BX + 1, BY, Walls.BUNKER, PF, 0) == "", "place")
	w.place(BX + 2, BY, Walls.MG_NEST, PF, 0)
	t.check(w.hpmax_at(BX, BY) == 2000 * AD.MILLI and w.hpmax_at(BX + 1, BY) == 2500 * AD.MILLI, "hp rows")
	t.check(w.cover_at(BX + 1, BY) == 9000 and w.blocks_los(BX, BY) and not w.blocks_los(BX + 2, BY), "cover / los")
	var ww = Walls.new()
	ww.place(BX, BY, 1, PF, 0)
	t.check(ww.hpmax_at(BX, BY) < 2000 * AD.MILLI, "concrete outlasts stone")

# --- Upgrade in place -----------------------------------------------------------------------------------

func test_walls_modern_upgrade_chain(t) -> void:
	t.check(Walls.upgrade_to(0) == 1 and Walls.upgrade_to(1) == Walls.CONCRETE, "palisade -> stone -> concrete")
	t.check(Walls.upgrade_to(Walls.GATE) == Walls.STONE_GATE and Walls.upgrade_to(Walls.TOWER) == Walls.BUNKER, "gate/tower")
	t.check(Walls.upgrade_to(Walls.TURRET) == Walls.MG_NEST and Walls.upgrade_to(Walls.CONCRETE) == -1, "turret; concrete is top")
	var c := Walls.upgrade_cost_kinds(0, 1)
	var a: Array = Walls.cost(0)
	var b: Array = Walls.cost(1)
	var ok := true
	for r in Defs.RES_COUNT:
		ok = ok and int(c[r]) == maxi(0, int(b[r]) - int(a[r]))
	t.check(ok, "cost = per-resource difference, floored at 0")

func test_walls_modern_upgrade_order_finish_cancel(t) -> void:
	var w = Walls.new()
	w.place(BX, BY, 0, PF, 0)
	w.damage(BX, BY, w.hpmax_at(BX, BY) / 2)
	var hp0: int = w.hp_at(BX, BY)
	var max0: int = w.hpmax_at(BX, BY)
	t.check(w.can_upgrade(BX, BY, Walls.CONCRETE, 0) != "", "palisade cannot skip to concrete")
	t.check(w.can_upgrade(BX, BY, 1, 3) == "not your wall", "owner only")
	var st := _stock(0)
	t.check(w.upgrade_order(st, BX, BY, 1, 0).begins_with("not enough"), "needs the difference in stock")
	st = _stock(100)
	var cost := w.upgrade_cost(BX, BY)
	t.check(w.upgrade_order(st, BX, BY, 1, 0) == "" and w.upgrade_pending_at(BX, BY) == 1, "ordered, pending stone")
	var paid := true
	for r in Defs.RES_COUNT:
		paid = paid and int(st[r]) == 100 - int(cost[r])
	t.check(paid, "paid the difference")
	t.check(w.kind_at(BX, BY) == 0, "still a palisade until the crew finishes")
	t.check(w.can_upgrade(BX, BY, 1, 0) == "already being upgraded", "one order at a time")
	t.check(w.upgrade_cancel(st, BX, BY, 0) == "" and st == _stock(100) and w.upgrade_pending_at(BX, BY) == -1, "cancel refunds")
	w.upgrade_order(st, BX, BY, "stone_wall", 0)
	var nv: int = w.nav_version
	t.check(w.upgrade_finish(BX, BY) and w.kind_at(BX, BY) == 1, "finish: stone wall on the same tile")
	t.check(w.hp_at(BX, BY) == maxi(1, hp0 * w.hpmax_at(BX, BY) / max0), "hp% kept")
	t.check(w.nav_version != nv and w.upgrade_pending_at(BX, BY) == -1 and not w.upgrade_finish(BX, BY), "nav bumped, done")
	t.check(w.upgrade(BX, BY, Walls.CONCRETE) and w.kind_at(BX, BY) == Walls.CONCRETE, "instant upgrade to concrete")

func test_walls_modern_upgrade_save_round_trip(t) -> void:
	var w = Walls.new()
	w.place(BX, BY, Walls.TOWER, PF, 0)
	w.place(BX + 1, BY, Walls.BUNKER, PF, 0)
	w.place(BX + 2, BY, Walls.AT_GUN, PF, 0)
	var st := _stock(100)
	w.upgrade_order(st, BX, BY, Walls.BUNKER, 0)
	var back = JSON.parse_string(JSON.stringify(w.to_dict()))
	var e = Walls.from_dict(back)
	t.check(e.canonical() == w.canonical(), "walls JSON round trip, hash equal")
	t.check(e.upgrade_pending_at(BX, BY) == Walls.BUNKER and e.kind_at(BX + 2, BY) == Walls.AT_GUN, "pending + new kinds kept")
	var o = Walls.new()
	o.place(BX, BY, 0, PF, 0)
	var o2 = Walls.from_dict(JSON.parse_string(JSON.stringify(o.to_dict())))
	t.check(o2.canonical() == o.canonical() and o2.to_dict() == o.to_dict(), "old-kind walls unchanged")

# --- Guns -----------------------------------------------------------------------------------------------

func test_walls_modern_gun_caps_and_range(t) -> void:
	var a = _arena()
	var dm := _gun(a, Walls.MG_NEST, 9999)
	t.check(dm.turret_ammo(BX, BY) == 400 and dm.gun_cap(BX, BY) == 400, "mg nest cap 400")
	var a2 = _arena()
	var da := _gun(a2, Walls.AT_GUN, 9999)
	t.check(da.turret_ammo(BX, BY) == 40, "at gun cap 40")
	# 15 tiles: past the gun turret's 11, inside the mg nest's 18
	var a3 = _arena()
	var b3 := _put(a3, "bandit_boss", AD.Faction.BANDIT, BX + 15, BY)
	var dt := _gun(a3, Walls.TURRET, 10)
	_run(dt, a3, 0, 20)
	t.check(a3.hp[b3] == a3.hpmax[b3] and dt.turret_ammo(BX, BY) == 10, "gun turret: 15 tiles out of reach")
	var a4 = _arena()
	var b4 := _put(a4, "bandit_boss", AD.Faction.BANDIT, BX + 15, BY)
	var dn := _gun(a4, Walls.MG_NEST, 10)
	_run(dn, a4, 0, 1)
	t.check(a4.hp[b4] < a4.hpmax[b4] and dn.turret_ammo(BX, BY) == 9, "mg nest: 15 tiles in reach")

func test_walls_modern_gun_damage_and_cooldown(t) -> void:
	var hit := []
	for k in [Walls.TURRET, Walls.MG_NEST, Walls.AT_GUN]:
		var a0 = _arena()
		var b0 := _put(a0, "bandit_boss", AD.Faction.BANDIT, BX + 3, BY)
		var d0 := _gun(a0, k, 5)
		_run(d0, a0, 0, 1)
		hit.append(a0.hpmax[b0] - a0.hp[b0])
	t.check(hit[0] > 0 and hit[1] > hit[0] and hit[2] > hit[1], "one round: turret < mg nest < at gun")
	var a = _arena()
	_put(a, "bandit_boss", AD.Faction.BANDIT, BX + 3, BY)
	var d := _gun(a, Walls.AT_GUN, 5)
	_run(d, a, 0, 149)
	t.check(d.turret_ammo(BX, BY) == 4, "at gun: one shot per 150 ticks")
	_run(d, a, 149, 151)
	t.check(d.turret_ammo(BX, BY) == 3, "at gun: second shot at tick 150")

func test_walls_modern_turret_upgrades_to_mg_nest(t) -> void:
	var a = _arena()
	var b := _put(a, "bandit_boss", AD.Faction.BANDIT, BX + 15, BY)
	var d := _gun(a, Walls.TURRET, 50)
	_run(d, a, 0, 20)
	t.check(a.hp[b] == a.hpmax[b], "turret: no reach at 15 tiles")
	t.check(d.walls.upgrade(BX, BY, Walls.MG_NEST), "upgrade in place")
	_run(d, a, 20, 40)
	t.check(d.has_turret(BX, BY) and a.hp[b] < a.hpmax[b] and d.gun_cap(BX, BY) == 400, "same gun row, now an mg nest")

# --- Bunker ---------------------------------------------------------------------------------------------

func test_walls_modern_bunker_garrison(t) -> void:
	var a = _arena()
	var w = Walls.new()
	w.place(BX, BY, Walls.BUNKER, PF, 0)
	w.place(BX - 4, BY, Walls.TOWER, PF, 0)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	var us := []
	for n in 6:
		us.append(_put(a, "militia", PF, BX - 1, BY + n))
	for n in 4:
		t.check(d.garrison_add(BX, BY, us[n], PF), "bunker slot %d" % n)
	t.check(not d.garrison_add(BX, BY, us[4], PF), "bunker full at 4")
	t.check(d.garrison_slots_at(BX, BY) == 4 and d.garrison_slots_at(BX - 4, BY) == 2, "slots")
	t.check(d.garrison_range_at(BX, BY) == 4 * AD.SUB and d.garrison_reach(us[0]) == Defences.BUNKER_RANGE, "+4 tiles")
	t.check(d.garrison_add(BX - 4, BY, us[4], PF) and d.garrison_reach(us[4]) == Defences.GARRISON_RANGE, "tower +3")
	t.check(d.garrison_remove(us[0]) and d.garrison_reach(us[0]) == 0, "leave: no reach")
	# a tower upgraded to a bunker keeps its member (and the reach it entered with)
	w.upgrade(BX - 4, BY, Walls.BUNKER)
	_run(d, a, 0, 16)
	t.check(d.garrison_tower(us[4]) == Defences.tkey(BX - 4, BY) and d.garrison_reach(us[4]) == Defences.GARRISON_RANGE, "kept")
	t.check(d.garrison_add(BX - 4, BY, us[5], PF) and d.garrison_reach(us[5]) == Defences.BUNKER_RANGE, "new member +4")
	w.remove(BX, BY)
	_run(d, a, 16, 31)
	t.check(d.evicted.size() == 3 and d.evicted_big.size() == 3 and d.garrison_count(BX, BY) == 0, "bunker gone: evicted, big")
	d.evicted.clear()
	w.remove(BX - 4, BY)
	_run(d, a, 31, 46)
	t.check(d.evicted == PackedInt32Array([us[4], us[5]]) and d.evicted_big == PackedInt32Array([us[5]]), "evicted_big = bunker entrants")

# --- Landmines ------------------------------------------------------------------------------------------

func test_walls_modern_landmine(t) -> void:
	var a = _arena()
	var d := Defences.new()
	d.set_walls(Walls.new())
	d.set_army(a)
	t.check(d.add_trap(BX + 2, BY, 0, 0, Defences.TRAP_MINE) == "" and d.add_trap(BX + 2, BY + 3, 0, 0, Defences.TRAP_MINE) == "", "mines")
	t.check(d.trap_kind(BX + 2, BY) == Defences.TRAP_MINE and not d.avoids(BX + 2, BY, AD.Faction.BANDIT), "hidden")
	var veh := _put(a, "apc", AD.Faction.BANDIT, BX + 2, BY)
	var foot := _put(a, "bandit_thug", AD.Faction.BANDIT, BX + 2, BY + 3)
	t.check((a.flags[veh] & AD.F_VEHICLE) != 0 and (a.flags[foot] & AD.F_VEHICLE) == 0, "fixture: vehicle and foot")
	_run(d, a, 0, 5)
	var lv: int = a.hpmax[veh] - a.hp[veh]
	var lf: int = a.hpmax[foot] - a.hp[foot]
	t.check(lv > 0 and lf > 0 and lv > lf, "blast: vehicle loses more than foot (%d vs %d)" % [lv, lf])
	t.check(not d.trap_armed(BX + 2, BY) and d.speed_pct(veh, 5) == 100 and d.has_trap(BX + 2, BY), "single use, no slow")
	var hv: int = a.hp[veh]
	_run(d, a, 5, 40)
	t.check(a.hp[veh] == hv, "sprung mine does nothing more")
	var k := Defences.tkey(BX + 2, BY)
	t.check(d.job_find(0) == -1 and d.job_want(k).is_empty(), "old restock API ignores mines")
	t.check(d.job_want_v021(k) == ["landmine", 1] and d.trap_refund(BX + 2, BY) == _stock(0), "re-arm with a landmine; no salvage")
	t.check(d.job_deliver_v021(k, "iron", 1, 7, 40) == 0 and not d.trap_armed(BX + 2, BY), "iron does not re-arm a mine")
	t.check(d.job_deliver_v021(k, "landmine", 3, 7, 40) == 1 and d.trap_armed(BX + 2, BY), "1 landmine re-arms")

# --- Restock (SHOT first, iron fallback) ----------------------------------------------------------------

func test_walls_modern_restock_shot_and_iron(t) -> void:
	t.check(Defences.AMMO_ITEM == [Arms.Arms.SHOT, Arms.Arms.CARTRIDGES, Arms.Arms.SHELLS, Arms.Arms.CARTRIDGES, Arms.Arms.SHELLS,
			Arms.Arms.SHELLS], "ammo item ids pinned to arms.gd (navy-n4: AA cartridges, coastal shells; orbit: launcher shells)")
	t.check(Defences.ammo_item_of("shot") == Arms.Arms.SHOT and Defences.ammo_item_of("landmine") == Arms.Arms.LANDMINE, "items")
	t.check(Defences.rounds_per("ammo") == 10 and Defences.rounds_per("iron") == 10 and Defences.rounds_per("shot") == 1, "rounds")
	t.check(Defences.restock_good(Defences.GUN_TURRET, 3) == "shot" and Defences.restock_good(Defences.GUN_TURRET, 0) == "ammo", "shot first")
	var a = _arena()
	var d := _gun(a, Walls.TURRET, 0)
	var k := Defences.tkey(BX, BY)
	t.check(d.job_find_v021(0) == k and d.job_find(0) == k, "empty turret: both APIs find it")
	t.check(d.job_want_v021(k, 5) == ["shot", 300] and d.job_want_v021(k, 0) == ["ammo", 30], "shot first, iron fallback")
	t.check(d.job_want(k) == ["ammo", 30], "old API unchanged")
	t.check(d.job_claim_v021(k, 7, 0, 5) == ["shot", 300] and d.job_claim_v021(k, 8, 0, 5).is_empty(), "claimed once")
	t.check(d.job_deliver_v021(k, "shot", 50, 7, 0) == 50 and d.turret_ammo(BX, BY) == 50, "50 shot = 50 rounds")
	t.check(d.job_deliver_v021(k, "ammo", 3, 7, 0) == 3 and d.turret_ammo(BX, BY) == 80, "3 iron crates = 30 rounds")
	t.check(d.job_deliver_v021(k, "cartridges", 9, 7, 0) == 0 and d.turret_ammo(BX, BY) == 80, "wrong ammo refused")
	t.check(d.job_deliver_v021(k, "iron", 99, 7, 0) == 22 and d.turret_ammo(BX, BY) == 300, "fills to the cap, rest back")
	var a2 = _arena()
	var dm := _gun(a2, Walls.MG_NEST, 0)
	var km := Defences.tkey(BX, BY)
	t.check(dm.job_want_v021(km, 5) == ["cartridges", 400] and dm.job_want(km).is_empty() and dm.job_find(0) == -1, "mg nest: cartridges only, v021 API")
	t.check(dm.job_deliver_v021(km, "cartridges", 120, 1, 0) == 120 and dm.turret_ammo(BX, BY) == 120, "cartridges load")
	var a3 = _arena()
	var da := _gun(a3, Walls.AT_GUN, 0)
	t.check(da.job_want_v021(Defences.tkey(BX, BY)) == ["shells", 40], "at gun: shells")

# --- Save / hash ----------------------------------------------------------------------------------------

func test_walls_modern_defences_save_round_trip(t) -> void:
	var a = _arena()
	var w = Walls.new()
	w.place(BX, BY, Walls.BUNKER, PF, 0)
	w.place(BX + 6, BY, Walls.MG_NEST, PF, 0)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	d.add_turret(BX + 6, BY, 0, 0, true)
	d.add_trap(BX + 2, BY, 0, 0)
	d.add_trap(BX + 3, BY, 0, 0, Defences.TRAP_MINE)
	var g := _put(a, "militia", PF, BX - 1, BY)
	d.garrison_add(BX, BY, g, PF)
	var dd := d.to_dict()
	t.check(dd.has("rk") and dd.has("gb"), "new keys written when used")
	var e := Defences.new()
	e.load_dict(JSON.parse_string(JSON.stringify(dd)))
	t.check(e.canonical() == d.canonical() and e.to_dict() == dd, "JSON round trip keeps mines and bunker members")
	t.check(e.trap_kind(BX + 3, BY) == Defences.TRAP_MINE and e.trap_kind(BX + 2, BY) == Defences.TRAP_SPIKE, "kinds")
	e.set_walls(w)
	t.check(e.garrison_reach(g) == Defences.BUNKER_RANGE, "bunker reach survives")
	# old-shape state: no new keys, no new hash block
	var o := Defences.new()
	o.add_trap(BX + 2, BY, 0, 0)
	var od := o.to_dict()
	t.check(not od.has("rk") and not od.has("gb") and not o.canonical().has(Defences._CANON_V021), "old shape unchanged")
	var o2 := Defences.new()
	o2.load_dict({"v": 1, "t": [], "r": od["r"], "g": [], "s": []})
	t.check(o2.canonical() == o.canonical() and o2.trap_kind(BX + 2, BY) == Defences.TRAP_SPIKE, "old dict loads as spikes")

static func _scenario() -> PackedInt32Array:
	var a = _arena()
	var w = Walls.new()
	w.place(BX, BY, Walls.MG_NEST, PF, 0)
	w.place(BX, BY + 2, Walls.AT_GUN, PF, 0)
	w.place(BX, BY - 2, Walls.TURRET, PF, 0)
	w.place(BX - 2, BY, Walls.BUNKER, PF, 0)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	d.add_turret(BX, BY, 0, 0, true)
	d.add_turret(BX, BY + 2, 0, 0, true)
	d.add_turret(BX, BY - 2, 0, 0, true)
	d.add_trap(BX + 4, BY, 0, 0, Defences.TRAP_MINE)
	d.add_trap(BX + 4, BY + 1, 0, 0)
	for n in 3:
		d.garrison_add(BX - 2, BY, _put(a, "militia", PF, BX - 3, BY + n), PF)
	_put(a, "apc", AD.Faction.BANDIT, BX + 4, BY)
	_put(a, "bandit_thug", AD.Faction.BANDIT, BX + 4, BY + 1)
	_put(a, "bandit_boss", AD.Faction.BANDIT, BX + 12, BY + 3)
	_run(d, a, 0, 200)
	var out := d.canonical()
	out.append_array(w.canonical())
	return out

func test_walls_modern_two_runs_same_hash(t) -> void:
	var h1 := _scenario()
	var h2 := _scenario()
	t.check(h1.size() > 20 and h1 == h2, "two runs, same canonical (%d ints)" % h1.size())
