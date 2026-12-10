extends RefCounted
## Army defences tests (stage 5, lane A3b: sim/army/defences.gd + the walls.gd gate query). Turret ammo (own mode
## and a bound supply), target choice (nearest, ties to the lower unit id, deterministic), the PvP hook at damage
## time, watchtower garrison slots, gates vs the hostility table, colonist enclosure (gate = way out, gateless ring
## detected, closes_off), spike traps + restock jobs, save round-trip through JSON, and zero state when unused.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const Defences = preload("res://sim/army/defences.gd")

const BX := 1000
const BY := 5000

## Supply stand-in (sim/army/supply.gd turret API, duck-typed): counts rounds per key, logs calls.
class FakeSupply:
	extends RefCounted
	var rounds := {}
	var calls: Array = []
	func add_turret(key: int, _now: int, caps: Dictionary = {}, full: bool = true) -> void:
		rounds[key] = int(caps.get("ammo", 0)) if full else 0
		calls.append("add")
	func remove_turret(key: int) -> void:
		rounds.erase(key)
		calls.append("remove")
	func can_fire(key: int) -> bool:
		return int(rounds.get(key, 0)) > 0
	func fire(key: int, _now: int) -> bool:
		if int(rounds.get(key, 0)) <= 0:
			return false
		rounds[key] = int(rounds[key]) - 1
		calls.append("fire")
		return true
	func turret_amount(key: int, _res: String) -> int:
		return int(rounds.get(key, 0))

# --- Helpers --------------------------------------------------------------------------------------------

static func _arena():
	var w = World.new(77)
	for yy in range(-20, 21):
		for xx in range(-20, 21):
			w.set_tile(posmod(BX + xx, Defs.WORLD_W), BY + yy, Defs.Terrain.GRASS)
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = AD.Lod.HOT
	return a

static func _put(a, kind: String, fac: int, tx: int, ty: int) -> int:
	return a.spawn(kind, fac, posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2)

## A turret of player pid at (BX, BY) with `rounds` own-mode rounds, bound to army a.
static func _turret(a, pid: int, rounds: int) -> Defences:
	var w = Walls.new()
	w.place(BX, BY, Walls.TURRET, AD.player_faction(pid), pid)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	d.add_turret(BX, BY, pid, 0, false)
	d.set_turret_ammo(BX, BY, rounds)
	return d

## A square ring of palisades at Chebyshev distance r around (cx, cy), owned by fac/pid; gate at (cx + r, cy)
## when gate >= 0 (that kind), a gap there when gate == -2.
static func _ring(w, cx: int, cy: int, r: int, fac: int, pid: int, gate: int) -> void:
	for yy in range(-r, r + 1):
		for xx in range(-r, r + 1):
			if maxi(absi(xx), absi(yy)) != r:
				continue
			var k := 0
			if xx == r and yy == 0:
				if gate == -2:
					continue
				if gate >= 0:
					k = gate
			w.place(cx + xx, cy + yy, k, fac, pid)

static func _run(d, a, t0: int, t1: int) -> void:
	for now in range(t0, t1):
		a.now = now
		d.tick(now)

# --- Data -----------------------------------------------------------------------------------------------

func test_army_defences_data_rows(t) -> void:
	t.check(Walls.KINDS[Walls.GATE] == "gate" and Walls.KINDS[Walls.TOWER] == "tower", "old kind ids unchanged")
	t.check(Walls.KINDS[Walls.STONE_GATE] == "stone_gate" and Walls.KINDS[Walls.TURRET] == "gun_turret", "new kinds appended")
	t.check(AD.STRUCTS.has("stone_gate") and AD.STRUCTS.has("gun_turret"), "STRUCTS rows for the new pieces")
	t.check(Defences.T_CAP == 300 and Defences.T_RNG == 11 * AD.SUB and Defences.T_CD == 8, "gun stats from the gun_turret row")
	for kind in Defs.BUILD_ORDER_ARMY:
		t.check(Defs.BUILDINGS_ARMY.has(kind), "%s has a BUILDINGS_ARMY row" % kind)
		var row: Dictionary = Defs.BUILDINGS_ARMY[kind]
		t.check(row.cost.size() == Defs.RES_COUNT, "%s cost covers every resource" % kind)
		if String(row.piece) == "":
			continue
		var want: Array = Walls.cost(String(row.piece))
		t.check(want == row.cost, "%s menu cost == Walls.COSTS" % kind)

# --- Turret ---------------------------------------------------------------------------------------------

func test_army_defences_turret_fires_only_with_ammo(t) -> void:
	var a = _arena()
	var b := _put(a, "bandit_boss", AD.Faction.BANDIT, BX + 3, BY)
	var d := _turret(a, 0, 3)
	var hp0: int = a.hp[b]
	_run(d, a, 0, 1)
	t.check(a.hp[b] < hp0 and d.turret_ammo(BX, BY) == 2, "first tick: one round spent, the bandit is hit")
	_run(d, a, 1, 40)
	t.check(d.turret_ammo(BX, BY) == 0, "3 rounds = 3 shots, ammo stops at 0 (got %d)" % d.turret_ammo(BX, BY))
	var hp1: int = a.hp[b]
	t.check(hp1 > 0 and hp1 < hp0, "the boss took the hits and stands")
	_run(d, a, 40, 120)
	t.check(a.hp[b] == hp1 and d.turret_ammo(BX, BY) == 0, "no ammo: no more shots")
	t.check(d.turret_target(BX, BY) == -1, "an empty gun drops its target")
	d.set_turret_ammo(BX, BY, 1)
	_run(d, a, 120, 140)
	t.check(a.hp[b] < hp1 and d.turret_ammo(BX, BY) == 0, "reloaded: fires again")
	# an empty turret never shoots; a friendly player unit is never a target under the default table
	var a2 = _arena()
	var f := _put(a2, "militia", AD.player_faction(1), BX + 2, BY)
	var d2 := _turret(a2, 0, 0)
	var e := _put(a2, "bandit_thug", AD.Faction.BANDIT, BX + 4, BY)
	_run(d2, a2, 0, 60)
	t.check(a2.hp[e] == a2.hpmax[e] and d2.turret_ammo(BX, BY) == 0, "0 ammo: never fires")
	d2.set_turret_ammo(BX, BY, 50)
	_run(d2, a2, 60, 61)
	t.check(d2.turret_target(BX, BY) == e and a2.hp[f] == a2.hpmax[f], "skips the nearer non-hostile player unit")
	var a3 = _arena()
	var far := _put(a3, "bandit_thug", AD.Faction.BANDIT, BX + 12, BY)
	var d3 := _turret(a3, 0, 10)
	_run(d3, a3, 0, 30)
	t.check(a3.hp[far] == a3.hpmax[far] and d3.turret_ammo(BX, BY) == 10, "out of range (12 tiles > 11): no shot")

func test_army_defences_turret_target_ties_by_id(t) -> void:
	var a = _arena()
	var u0 := _put(a, "bandit_boss", AD.Faction.BANDIT, BX + 3, BY)
	var u1 := _put(a, "bandit_boss", AD.Faction.BANDIT, BX - 3, BY)
	var u2 := _put(a, "bandit_boss", AD.Faction.BANDIT, BX, BY + 3)
	var d := _turret(a, 0, 50)
	_run(d, a, 0, 1)
	t.check(d.turret_target(BX, BY) == mini(u0, mini(u1, u2)), "three at equal range: the lowest id")
	var b = _arena()
	var v0 := _put(b, "bandit_boss", AD.Faction.BANDIT, BX, BY + 3)
	var v1 := _put(b, "bandit_boss", AD.Faction.BANDIT, BX - 3, BY)
	var v2 := _put(b, "bandit_boss", AD.Faction.BANDIT, BX + 2, BY)
	var db := _turret(b, 0, 50)
	_run(db, b, 0, 1)
	t.check(db.turret_target(BX, BY) == v2 and v2 > v0 and v2 > v1, "a nearer unit wins over lower ids")
	# cached target is kept while valid; the scan runs on the RETARGET_TICKS schedule
	_run(db, b, 1, 9)
	t.check(db.turret_target(BX, BY) == v2, "target cached between shots")
	# two identical runs: identical state
	var runs: Array = []
	for r in 2:
		var c = _arena()
		for i in 5:
			_put(c, "bandit_thug", AD.Faction.BANDIT, BX + 2 + i, BY + (i % 3) - 1)
		var dc := _turret(c, 0, 40)
		_run(dc, c, 0, 200)
		runs.append([dc.canonical(), c.hp.duplicate()])
	t.check(runs[0][0] == runs[1][0] and runs[0][1] == runs[1][1], "deterministic: same state and hp after 200 ticks")

func test_army_defences_turret_supply_mode(t) -> void:
	var a = _arena()
	var b := _put(a, "bandit_boss", AD.Faction.BANDIT, BX + 3, BY)
	var w = Walls.new()
	w.place(BX, BY, Walls.TURRET, AD.Faction.PLAYER, 0)
	var s := FakeSupply.new()
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	d.set_supply(s)
	t.check(d.add_turret(BX, BY, 0, 0, false) == "" and s.calls == ["add"], "add_turret registers with supply")
	var k := Defences.tkey(BX, BY)
	s.rounds[k] = 2
	_run(d, a, 0, 60)
	t.check(s.turret_amount(k, "ammo") == 0 and s.calls.count("fire") == 2 and a.hp[b] < a.hpmax[b], "supply rounds spent, stops at 0")
	t.check(d.turret_ammo(BX, BY) == 0, "turret_ammo reads supply")
	t.check(d.job_find(0) == -1, "bound: turret restock comes from supply, not job_find")
	t.check(d.remove_turret(BX, BY) and s.calls.back() == "remove" and d.is_empty(), "remove unregisters")
	t.check(d.add_turret(BX + 5, BY, 0, 0) != "", "no emplacement: refused")

func test_army_defences_pvp_hook_at_damage_time(t) -> void:
	var a = _arena()
	var pf := AD.player_faction(1)
	var v := _put(a, "militia", pf, BX + 3, BY)
	var d := _turret(a, 0, 20)
	_run(d, a, 0, 20)
	t.check(a.hp[v] == a.hpmax[v] and d.turret_ammo(BX, BY) == 20, "players not hostile by default: no fire")
	var tbl: PackedByteArray = Defences.HOS0.duplicate()
	tbl[AD.player_faction(0) * AD.FACTION_MAX + pf] = 1
	tbl[pf * AD.FACTION_MAX + AD.player_faction(0)] = 1
	d.set_hostility(tbl)
	var asked: Array = []
	var allow := [false]
	d.pvp_hit_fn = func(ap: int, bp: int, now: int) -> bool:
		asked.append([ap, bp, now])
		return allow[0]
	_run(d, a, 20, 31)   # next scan on the RETARGET_TICKS schedule: tick 30
	t.check(asked.size() == 1 and asked[0] == [0, 1, 30], "pvp_hit asked at damage time with (owner pid, target pid, tick)")
	t.check(a.hp[v] == a.hpmax[v] and d.turret_ammo(BX, BY) == 19, "pvp_hit false: the round is spent, no damage")
	allow[0] = true
	_run(d, a, 31, 50)
	t.check(a.hp[v] < a.hpmax[v], "pvp_hit true: damage lands")
	var peace := func(_a: int, _b: int, _hq: bool, _o: int, _dmg: int, _t: int) -> int:
		return 0
	t.check(Defences.pvp_building_milli(peace, pf, 0, false, 3, 500, 9) == 0,
		"player vs player building damage goes through building_damage")
	t.check(Defences.pvp_building_milli(peace, AD.Faction.BANDIT, 0, false, 3, 500, 9) == 500,
		"bandits are not gated by relations")

# --- Garrison -------------------------------------------------------------------------------------------

func test_army_defences_tower_garrison_limit(t) -> void:
	var a = _arena()
	var w = Walls.new()
	var me := AD.Faction.PLAYER
	w.place(BX, BY, Walls.TOWER, me, 0)
	w.place(BX + 2, BY, Walls.TOWER, AD.player_faction(1), 1)
	w.place(BX + 4, BY, 0, me, 0)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	var u: Array = []
	for i in 4:
		u.append(_put(a, "militia", me, BX - 1, BY + i))
	t.check(d.garrison_add(BX, BY, u[0], me) and d.garrison_add(BX, BY, u[1], me), "two soldiers fit")
	t.check(not d.garrison_add(BX, BY, u[2], me) and d.garrison_count(BX, BY) == Defences.GARRISON_SLOTS, "a third is refused")
	t.check(not d.garrison_add(BX + 2, BY, u[2], me), "not into another player's tower")
	t.check(not d.garrison_add(BX + 4, BY, u[2], me) and not d.garrison_add(BX + 6, BY, u[2], me), "only towers hold a garrison")
	t.check(d.garrison_tower(u[1]) == Defences.tkey(BX, BY) and d.garrison_units(BX, BY) == PackedInt32Array([u[0], u[1]]), "who is where")
	t.check(d.garrison_remove(u[0]) and d.garrison_add(BX, BY, u[2], me), "leaving frees a slot")
	t.check(not d.garrison_add(BX, BY, u[2], me), "already inside")
	w.remove(BX, BY)
	_run(d, a, 1, 16)
	t.check(d.garrison_count(BX, BY) == 0 and d.evicted == PackedInt32Array([mini(u[1], u[2]), maxi(u[1], u[2])]),
		"tower gone: garrison evicted (ascending ids) for the wire")
	t.check(d.is_empty(), "nothing left: back to empty")

# --- Gates ----------------------------------------------------------------------------------------------

func test_army_defences_gate_follows_hostility(t) -> void:
	var w = Walls.new()
	var me := AD.Faction.PLAYER
	var ally := AD.player_faction(1)
	w.place(BX, BY, Walls.GATE, me, 0)
	w.place(BX + 1, BY, Walls.STONE_GATE, me, 0)
	w.place(BX + 2, BY, 0, me, 0)
	var d := Defences.new()
	d.set_walls(w)
	for gx in [BX, BX + 1]:
		t.check(d.gate_passes(gx, BY, me), "gate passes its owner")
		t.check(not d.gate_passes(gx, BY, AD.Faction.BANDIT) and not d.gate_passes(gx, BY, AD.Faction.BEAST), "gate shuts on bandits and beasts")
		t.check(d.gate_passes(gx, BY, ally), "default table: another player (not hostile) passes")
	t.check(not d.gate_passes(BX + 2, BY, me) and d.gate_passes(BX + 3, BY, AD.Faction.BANDIT), "a wall blocks its owner; open ground is open")
	t.check(w.is_gate(BX + 1, BY) and not w.is_gate(BX + 2, BY), "stone gate is a gate")
	var tbl: PackedByteArray = Defences.HOS0.duplicate()
	tbl[me * AD.FACTION_MAX + ally] = 1
	tbl[ally * AD.FACTION_MAX + me] = 1
	d.set_hostility(tbl)
	t.check(not d.gate_passes(BX, BY, ally) and d.gate_passes(BX, BY, me), "at war: the gate shuts on that player")
	t.check(not w.passable(BX, BY, ally) and w.passable(BX, BY, me), "no table given: owner only")
	w.set_locked(BX, BY, true)
	t.check(not d.gate_passes(BX, BY, me), "locked gate shuts on its owner too")
	t.check(w.blocks_move(BX + 1, BY, AD.Faction.BANDIT) and not w.blocks_move(BX + 1, BY, me), "blocks_move treats stone gates as gates")

# --- Enclosure ------------------------------------------------------------------------------------------

func test_army_defences_no_trapped_colonists(t) -> void:
	var me := AD.Faction.PLAYER
	var hos := Defences.HOS0
	var anchor := Defences.tkey(BX, BY)
	var w = Walls.new()
	_ring(w, BX, BY, 3, me, 0, Walls.GATE)
	t.check(not Defences.enclosed(w, BX, BY, me, hos, 8), "walled yard with a gate: colonists can leave")
	t.check(not Defences.enclosed(w, BX, BY, me, hos), "same at the default radius")
	t.check(Defences.enclosed(w, BX, BY, AD.Faction.BANDIT, hos, 8), "the same ring keeps bandits out")
	t.check(Defences.gateless(w, me, PackedInt32Array([anchor]), hos, 8).is_empty(), "no gateless report")
	w.set_locked(BX + 3, BY, true)
	t.check(Defences.gateless(w, me, PackedInt32Array([anchor]), hos, 8) == PackedInt32Array([anchor]), "locked shut: reported")
	var g = Walls.new()
	_ring(g, BX, BY, 3, me, 0, -1)
	t.check(Defences.gateless(g, me, PackedInt32Array([anchor, Defences.tkey(BX + 6, BY)]), hos, 8) == PackedInt32Array([anchor]),
		"gateless ring: the anchor inside is reported, the one outside is not")
	var o = Walls.new()
	_ring(o, BX, BY, 3, me, 0, -2)
	t.check(Defences.gateless(o, me, PackedInt32Array([anchor]), hos, 8).is_empty(), "ring with a gap: open")
	t.check(Defences.closes_off(o, BX + 3, BY, me, PackedInt32Array([anchor]), hos, 8) == anchor, "walling the gap is caught")
	t.check(Defences.closes_off(o, BX + 9, BY, me, PackedInt32Array([anchor]), hos, 8) == -1, "a wall elsewhere is fine")
	t.check(Defences.closes_off(o, BX - 6, BY - 6, me, PackedInt32Array(), hos, 8) == -1, "no anchors: nothing to close off")
	# someone else's gate does not count as a way out for me unless the table says we are friends
	var f = Walls.new()
	_ring(f, BX, BY, 3, AD.player_faction(1), 1, Walls.GATE)
	t.check(not Defences.enclosed(f, BX, BY, me, hos, 8), "a friendly player's gate lets me through")
	t.check(Defences.enclosed(f, BX, BY, me, PackedByteArray(), 8), "no table: a foreign gate is shut")

# --- Traps + restock jobs -------------------------------------------------------------------------------

func test_army_defences_spike_trap_and_jobs(t) -> void:
	var a = _arena()
	var w = Walls.new()
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	w.place(BX - 3, BY, 0, AD.Faction.PLAYER, 0)
	t.check(d.add_trap(BX - 3, BY, 0, 0) != "", "no trap on a wall")
	t.check(d.add_trap(BX + 1, BY, 0, 0) == "" and d.add_trap(BX + 1, BY, 0, 0) != "", "one trap per tile")
	t.check(d.avoids(BX + 1, BY, AD.Faction.BANDIT) and not d.avoids(BX + 1, BY, AD.Faction.BEAST)
		and not d.avoids(BX + 1, BY, AD.Faction.PLAYER), "bandits path around armed traps; beasts and the owner do not")
	var b := _put(a, "bandit_thug", AD.Faction.BANDIT, BX + 1, BY)
	_run(d, a, 0, 1)
	t.check(not d.trap_armed(BX + 1, BY) and a.hp[b] < a.hpmax[b], "stepping on it springs it and hurts")
	t.check(d.has_slows() and d.speed_pct(b, 1) == Defences.TRAP_SLOW_PCT, "the victim is slowed")
	_run(d, a, 1, Defences.TRAP_SLOW_TICKS + 1)
	t.check(not d.has_slows() and d.speed_pct(b, Defences.TRAP_SLOW_TICKS + 1) == 100, "slow wears off")
	var k := Defences.tkey(BX + 1, BY)
	t.check(d.job_find(0) == k and d.job_want(k) == ["iron", Defences.TRAP_REARM_IRON], "sprung trap = restock job (1 iron)")
	t.check(d.job_find(1) == -1, "not another player's job")
	t.check(d.job_claim(k, 7, 5) == 1 and d.job_claim(k, 8, 5) == 0 and d.job_find(0) == -1, "claimed by one colonist")
	d.job_unclaim_by(7)
	t.check(d.job_find(0) == k and d.job_claim(k, 8, 6) == 1, "unclaim on death frees it")
	t.check(d.job_deliver(k, 1, 8, 200) == 1 and d.trap_armed(BX + 1, BY) and d.job_find(0) == -1, "iron delivered: re-armed")
	# turret restock, own mode
	w.place(BX, BY + 4, Walls.TURRET, AD.Faction.PLAYER, 0)
	t.check(d.add_turret(BX, BY + 4, 0, 0, false) == "", "turret added empty")
	var tk := Defences.tkey(BX, BY + 4)
	d.set_turret_ammo(BX, BY + 4, 200)
	t.check(d.job_find(0) == -1, "above 50%: no job")
	d.set_turret_ammo(BX, BY + 4, 100)
	t.check(d.job_find(0) == tk and d.job_want(tk) == ["ammo", 20], "at 1/3: 20 crates wanted")
	t.check(d.job_claim(tk, 3, 9) == 20 and d.job_deliver(tk, 25, 3, 9) == 20, "delivers what fits, rest goes back")
	t.check(d.turret_ammo(BX, BY + 4) == Defences.T_CAP and d.job_find(0) == -1, "full again")
	t.check(d.damage_trap(BX + 1, BY, 30 * AD.MILLI, AD.Faction.BANDIT, 5, 10) == false and d.has_trap(BX + 1, BY), "a hit")
	t.check(d.damage_trap(BX + 1, BY, 60 * AD.MILLI, AD.Faction.BANDIT, 5, 10) and not d.has_trap(BX + 1, BY), "broken")

# --- Save / hash ----------------------------------------------------------------------------------------

func test_army_defences_save_round_trip(t) -> void:
	var a = _arena()
	var w = Walls.new()
	w.place(BX, BY, Walls.TURRET, AD.Faction.PLAYER, 0)
	w.place(BX - 2, BY, Walls.TOWER, AD.Faction.PLAYER, 0)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	d.add_turret(BX, BY, 0, 0, true)
	d.add_trap(BX + 2, BY, 0, 0)
	d.add_trap(BX + 5, BY + 1, 0, 0)
	var g := _put(a, "militia", AD.Faction.PLAYER, BX - 2, BY)
	d.garrison_add(BX - 2, BY, g, AD.Faction.PLAYER)
	_put(a, "bandit_boss", AD.Faction.BANDIT, BX + 2, BY)
	_run(d, a, 0, 5)
	d.job_claim(Defences.tkey(BX + 2, BY), 4, 5)
	var dd := d.to_dict()
	var back = JSON.parse_string(JSON.stringify(dd))
	var e := Defences.new()
	e.load_dict(back)
	t.check(e.canonical() == d.canonical() and e.to_dict() == dd, "JSON round trip keeps every field")
	t.check(d.canonical().size() > 4 and e.has_slows() and e.garrison_count(BX - 2, BY) == 1, "state survives (slow, garrison)")
	e.load_dict({})
	t.check(e.is_empty(), "loading {} (an old save) clears")
	var f = Defences.from_dict(dd)
	t.check(f.canonical() == d.canonical(), "from_dict")

func test_army_defences_empty_when_unused(t) -> void:
	var d := Defences.new()
	t.check(d.is_empty() and d.canonical().is_empty() and d.to_dict().is_empty(), "unused: no hash input, no save key")
	d.tick(30)
	t.check(d.is_empty(), "tick without bindings is harmless")
	var w = Walls.new()
	w.place(BX, BY, Walls.TURRET, AD.Faction.PLAYER, 0)
	d.set_walls(w)
	d.add_turret(BX, BY, 0, 0)
	t.check(not d.is_empty() and not d.canonical().is_empty(), "a turret makes it non-empty")
	d.remove_turret(BX, BY)
	t.check(d.is_empty() and d.canonical().is_empty() and d.to_dict().is_empty(), "removed: empty again")
	t.check(d.add_turret(BX, BY, 1, 0) != "", "another player's emplacement is refused")
