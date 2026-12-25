extends RefCounted
## Counts every person, unit, item and coin on a planet and in a ship, to prove that a trip loses and doubles nothing
## (lane space-ship). Read only; a check for tests and tools, never called by the game itself.
##   of_sim(sim)     {what: count} of one planet, all players
##   of_load(load)   the same names for what a ship carries
##   add(a, b)       both together
##   diff(a, b)      [] when equal, else one line per count that differs
##   books(sim)      "" or the first town whose own books do not add up
## Sums of ages, health and experience are counted too, so a person swapped for another shows as well.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const AD = preload("res://sim/army/army_defs.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")
const Arms = preload("res://sim/army/arms.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Pad = preload("res://sim/space/pad.gd")
const Supply = preload("res://sim/army/supply.gd")

static func _n(d: Dictionary, k: String, n: int) -> void:
	if n != 0:
		d[k] = int(d.get(k, 0)) + n
		if d[k] == 0:
			d.erase(k)

static func _good(d: Dictionary, r: int, n: int) -> void:
	if n != 0:
		_n(d, "good " + String(Defs.RES_IDS[r]), n)

static func add(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := a.duplicate()
	for k in b:
		_n(out, k, int(b[k]))
	return out

static func diff(a: Dictionary, b: Dictionary) -> Array:
	var ks := {}
	for k in a:
		ks[k] = true
	for k in b:
		ks[k] = true
	var names: Array = ks.keys()
	names.sort()
	var out: Array = []
	for k in names:
		if int(a.get(k, 0)) != int(b.get(k, 0)):
			out.append("%s: %d, now %d" % [k, int(a.get(k, 0)), int(b.get(k, 0))])
	return out

## A colonist as Manifest._person gives it.
static func _person(d: Dictionary, e: Dictionary) -> void:
	_n(d, "people", 1)
	_n(d, "children", 1 if int(e.a.get("ls", 0)) == 1 else 0)
	_n(d, "people age", int(e.age))
	_n(d, "people hp", int(e.a.hp))
	_n(d, "people hunger", int(e.a.get("hun", 0)))
	if int(e.a.get("amt", 0)) > 0:
		_good(d, int(e.a.carry), int(e.a.amt))
	if e.has("baby"):
		_n(d, "expecting", 1)
		_n(d, "expecting ticks", int(e.baby))
	if e.has("sk"):
		for f in Manifest.SK_ROWS:
			for v in e.sk[f]:
				_n(d, "skill " + f, int(v))
		_n(d, "skill cred", int(e.sk.cred))

static func _soldier(d: Dictionary, kind: int, cls: int, kit: Array, unit: Dictionary) -> void:
	_n(d, "units", 1)
	_n(d, "unit kind %d class %d" % [kind, cls], 1)
	for i in range(0, kit.size() - 1, 2):
		_n(d, "arms %d grade %d" % [int(kit[i]), int(kit[i + 1])], 1)
	for f in Manifest.UNIT_ROWS:
		_n(d, "unit " + f, int(unit[f]))

## What a squad carries of one supply row. Rounds are the same things as the rounds in the armoury (a squad that leaves
## home takes them from there, one for one), so both count under one name.
static func _pack(d: Dictionary, id: String, n: int, room: int) -> void:
	var g := Supply.reg_index(id)
	var src: int = Supply.REG[g][1] if g >= 0 else Supply.SRC_NONE
	_n(d, "arms %d grade 0" % (src - Supply.SRC_ARMS) if src >= Supply.SRC_ARMS else "supply " + id, n)
	_n(d, "supply room " + id, room)

static func of_load(load_: Dictionary) -> Dictionary:
	var d := {}
	if load_.has("hero"):
		_n(d, "heroes", 1)
		_n(d, "hero hp", int(load_.hero.hp))
		for g in load_.hero.pack:
			_good(d, int(g[0]), int(g[1]))
	for e in load_.get("people", []):
		_person(d, e)
	for s in load_.get("squads", []):
		_n(d, "squads", 1)
		for v in s.men:
			_person(d, v.who)
			_soldier(d, int(v.unit.kind), int(v.cls), v.kit, v.unit)
			_n(d, "training", int(v.left) if int(v.left) > 0 else 0)
		for row in s.food:
			_pack(d, String(row[0]), int(row[1]), int(row[2]))
	for g in load_.get("goods", []):
		_good(d, int(g[0]), int(g[1]))
	return d

static func of_sim(sim) -> Dictionary:
	var d := {}
	sim._flush_hero()
	for p in sim.players:
		if p.present:
			_n(d, "heroes", 1)
			_n(d, "hero hp", int(p.hero.hp))
		for r in p.hero.pack:                     # an absent hero's bag too: lift empties it
			if r is String and Defs.RES_IDS.has(r):
				_good(d, Defs.RES_IDS.find(r), int(p.hero.pack[r]))
			else:
				_n(d, "unknown in a bag: %s" % str(r), int(p.hero.pack[r]))
		if p.colony != null:
			_town(d, sim, p.colony, int(p.pid))
	return d

static func _town(d: Dictionary, sim, c, pid: int) -> void:
	for a in c.agents:
		_person(d, Manifest._person(sim, c, a))
		_in_task(d, c, a)
	for r in Defs.RES_COUNT:
		_good(d, r, int(c.stock[r]))
	for b in c.buildings:
		for r in Defs.RES_COUNT:
			_good(d, r, int(b.delivered[r]) + int(b.out[r]) + int(b.inp[r]))
	if c.get("arms") != null:
		for i in Arms.ARMS_COUNT:
			for g in Arms.GRADES:
				_n(d, "arms %d grade %d" % [i, g], int(c.arms.count(i, g)))
	if c.econ != null and c.econ.get("ledger") != null:
		_n(d, "coins", int(c.econ.ledger.money_supply()))
	var A = sim.army
	if c.mil != null:
		for u in c.mil.sol:
			var r: Array = c.mil.sol[u]
			_person(d, Manifest._person(sim, c, r[ColonyArmy.R_AGENT]))
			for a in ColonyArmy._crew_of(r):
				_person(d, Manifest._person(sim, c, a))
			var unit := {}
			for f in Manifest.UNIT_ROWS:
				unit[f] = int(A.get(f)[u])
			_soldier(d, int(A.kind[u]), int(r[ColonyArmy.R_CLS]), ColonyArmy._kit_of(r), unit)
			_n(d, "training", maxi(0, int(r[ColonyArmy.R_GRAD]) - int(sim.tick)) if int(r[ColonyArmy.R_GRAD]) >= 0 else 0)
	if A != null:
		for s in A.squads.faction.size():
			if A.squads.is_live(s) and int(A.squads.faction[s]) == AD.player_faction(pid) and A.squads.size(s) > 0:
				_n(d, "squads", 1)
				# a squad at home fills its packs only when it leaves: its room is what it would pack then
				var home: bool = not A.supply.is_away(s)
				var fit: PackedInt32Array = Supply.fit_caps(A, s) if home else PackedInt32Array()
				for g in Supply.REG.size():
					var id := String(Supply.REG[g][0])
					var room: int = A.supply.cap_of(s, id)
					if home and g >= 2:
						room = fit[g] if not fit.is_empty() else 0
					_pack(d, id, int(A.supply.amount(s, id, int(sim.tick))), room)

## Goods a worker has taken out of a building and not yet turned into something (colony._release gives them back).
static func _in_task(d: Dictionary, c, a: Dictionary) -> void:
	var t: Dictionary = a.get("task", {})
	match String(t.get("k", "")):
		"mill":
			var b = c.building(int(t.b))
			if t.get("w", false) and b != null:
				var rc: Dictionary = c.def(b.kind).recipe
				_good(d, int(rc["in"]), int(rc.in_n) * int(t.get("bt", 1)))
		"craft":
			var b = c.building(int(t.b))
			if not t.get("w", false) or b == null:
				return
			if b.kind == Pad.KIND:                # a pad has no recipe of its own: the bundle of the step its rocket is in
				if Pad.state(b) != Pad.EMPTY and Pad.state(b) != Pad.READY:
					for e in Pad.steps_of(b)[int(b.rk.s)]["in"]:
						_good(d, int(e[0]), int(e[1]))
				return
			if t.has("rc"):
				for e in Defs.bdef(b.kind).crafts[int(t.rc)]["in"]:
					_good(d, int(e[0]), int(e[1]))
				for g in t.get("ai", []):
					_n(d, "arms %d grade %d" % [int(g[0]), int(g[1])], int(g[2]))
			else:
				var rc: Dictionary = Levels.row(b).craft
				for e in rc.ins + (rc.opt if t.get("opt", false) else []):
					_good(d, int(e[0]), int(e[1]) * int(t.get("bt", 1)))
		"arm":
			if t.has("it") and String(t.s) == "dst":
				_n(d, "arms %d grade %d" % [int(t.it), int(t.get("g", 0))], int(t.n))

static func books(sim) -> String:
	for p in sim.players:
		var c = p.colony
		if c == null:
			continue
		if c.cit != null:
			var why: String = c.cit.check_ledger()
			if why != "":
				return "player %d: %s" % [p.pid, why]
		if c.econ != null and c.econ.get("ledger") != null:
			var bad: Array = c.econ.ledger.check()
			if not bad.is_empty():
				return "player %d: %s" % [p.pid, str(bad[0])]
		var staff := {}
		for a in c.agents:
			staff[int(a.b)] = int(staff.get(int(a.b), 0)) + 1
		for b in c.buildings:
			if int(b.workers) != int(staff.get(int(b.id), 0)):
				return "player %d: building %d has %d workers, %d people work there" % [p.pid, b.id, b.workers,
					int(staff.get(int(b.id), 0))]
		for r in Defs.RES_COUNT:
			if int(c.stock[r]) < 0 or int(c.stock_reserved[r]) < 0:
				return "player %d: %s stock %d, claimed %d" % [p.pid, Defs.RES_IDS[r], c.stock[r], c.stock_reserved[r]]
	return ""
