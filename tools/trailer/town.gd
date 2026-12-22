extends RefCounted
## Lane trailer: plans a town that looks lived in (streets that bend and stop, districts, yards, trees left standing)
## and hands it to the game as ordinary roads and buildings. plan() only thinks; build() puts it all up at once for a
## prepared scene; a time-lapse feeds the same list to the place command bit by bit.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const T = Defs.Terrain

## Street runs round home, tiles: [x1, y1, x2, y2]. In the order a town would lay them. Short pieces are bends.
const STREETS := [
	[-8, 2, 4, 2], [4, 2, 4, 4], [4, 4, 13, 4], [-8, 2, -8, -5], [-8, -5, -10, -5], [-10, -5, -10, -10],
	[13, 4, 13, 10], [13, 10, 11, 10], [11, 10, 11, 15], [-8, 2, -15, 2], [-15, 2, -15, 4], [-15, 4, -25, 4],
	[-10, -10, 2, -10], [2, -10, 2, -8], [2, -8, 9, -8], [13, 4, 13, 1], [13, 1, 27, 1], [-4, 3, -4, 13],
	[11, 15, -1, 15], [-1, 15, -1, 13], [-1, 13, -12, 13], [15, 1, 15, -6], [15, -6, 27, -6], [-18, 4, -18, 12],
	[-18, 12, -28, 12], [-10, -10, -21, -10], [9, -8, 9, -15], [11, 15, 25, 15], [-21, -10, -21, -16], [23, 1, 23, 8],
]
## What stands where, nearest to home first. Homes of all kinds, wells and trees left standing fill the rest.
const CENTRE := ["town_hall", "bakery", "clinic", "school", "well", "weaver", "university", "warehouse", "mason"]
const WEST := ["mill", "farm", "farm", "ranch", "farm", "sawmill", "farm", "well", "farm", "storage", "farm"]
const EAST := ["warehouse", "machine_shop", "smelter", "storage", "well", "mason", "farm", "farm"]
const EAST_LATE := ["steel_mill", "engine_works", "coal_generator", "vehicle_depot", "arms_factory"]
const HOMES := ["shelter", "house", "house", "house", "stone_house", "stone_house", "well"]

var s
var c
var home: Vector2i
var occ := {}                # footprints planned so far
var road := {}               # street tiles planned
var runs: Array = []         # [Vector2i a, Vector2i b] world tiles, street order
var sites: Array = []        # {kind, at: Vector2i, d: float}, nearest first
var rng := RandomNumberGenerator.new()
var missed := 0
var ports: Array = []          # footprints of port()
var port_ids := {}             # kind -> building id
var fires := 0                # camp fires at street corners (the game's warmest light)
var later: Array = []         # sites held back by hold(): built on camera by the colonists
var port_a := 0               # shot 6: the port the camera watches

func _init(sim, at: Vector2i, sd := 7) -> void:
	s = sim
	c = sim.colony
	home = at
	rng.seed = sd

func dry(p: Vector2i) -> bool:
	return Defs.is_passable(s.world.tile(posmod(p.x, Defs.WORLD_W), p.y))

func open_at(p: Vector2i) -> bool:
	return dry(p) and not occ.has(p) and not road.has(p) and not s.world.blocked.has(Defs.tkey(posmod(p.x, Defs.WORLD_W), p.y))

func fits(at: Vector2i, sz: Vector2i) -> bool:
	for y in sz.y:
		for x in sz.x:
			if not open_at(at + Vector2i(x, y)):
				return false
	return true

## The port site (dock / harbour / airport) nearest to `near` the game accepts, built or only kept free. (-1, -1) = none.
func port(kind: String, near: Vector2i, r: int, build_it := true, gap := 0) -> Vector2i:
	var sz: Vector2i = c.def(kind).size
	var best := Vector2i(-1, -1)
	var bd := INF
	for y in range(near.y - r, near.y + r + 1):
		for x in range(near.x - r, near.x + r + 1):
			var at := Vector2i(x, y)
			var d := Vector2(at + sz / 2 - near).length()
			if d >= bd or d > r or Rect2i(home - Vector2i(6, 5), Vector2i(13, 10)).intersects(Rect2i(at, sz)):
				continue
			if gap > 0 and not _clear_of_ports(Rect2i(at, sz).grow(gap)):
				continue
			if c.placement_error(kind, posmod(x, Defs.WORLD_W), y) == "":
				best = at
				bd = d
	if bd == INF:
		return best
	for y in sz.y:
		for x in sz.x:
			occ[best + Vector2i(x, y)] = true
	ports.append(Rect2i(best, sz))
	if build_it:
		var id := put({"kind": kind, "at": best})
		port_ids[kind] = id
	return best

func _clear_of_ports(r: Rect2i) -> bool:
	return ports.all(func(q): return not r.intersects(q))

## streets: how many of STREETS to use; keep: tiles (Rect2i, world) left empty, e.g. a square or a harbour.
## late: the age of steel (factories, a vehicle depot).
func plan(streets := STREETS.size(), keep: Array = [], late := false) -> void:
	for r: Rect2i in keep:
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				occ[Vector2i(x, y)] = true
	# the square round the crate
	for y in range(-2, 2):
		for x in range(-3, 4):
			occ[home + Vector2i(x, y)] = true
	var lots: Array = []
	for k in mini(streets, STREETS.size()):
		var r: Array = STREETS[k]
		var a := home + Vector2i(r[0], r[1])
		var b := home + Vector2i(r[2], r[3])
		var d := (b - a).sign()
		var p := a
		var from := a
		var open := false
		while true:                     # a street stops at water and rock, it does not jump them
			var ok := dry(p) and not occ.has(p)
			if ok:
				road[p] = true
				open = true
			if not ok or p == b:
				if open:
					runs.append([from, p if ok else p - d])
				open = false
				from = p + d
				if not ok and p != a:
					break
			if p == b:
				break
			p += d
		lots.append([a, b, d])
	var left := fires
	for l in lots:                  # a fire on the corner, off the street
		for q in [Vector2i(-1, -1), Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1)]:
			var p: Vector2i = l[0] + q
			if left > 0 and open_at(p) and road.has(l[0]) and not sites.any(func(o): return Vector2(o.at - p).length() < 6.0):
				occ[p] = true
				sites.append({"kind": "campfire", "at": p, "d": Vector2(p - home).length()})
				left -= 1
				break
	var qc := CENTRE.duplicate()
	var qw := WEST.duplicate()
	var qe := EAST.duplicate()
	if late:
		qe = EAST_LATE + qe
	for l in lots:
		var d: Vector2i = l[2]
		var n: int = maxi(absi(l[1].x - l[0].x), absi(l[1].y - l[0].y))
		if n < 4:                       # a bend: no lots on it
			continue
		for side in [-1, 1]:
			var i := rng.randi_range(0, 2)
			while i <= n:
				var on: Vector2i = l[0] + d * i
				var rel := on - home
				var q: Array = qw if rel.x < -13 else (qe if rel.x > 13 else qc)
				if rng.randf() < 0.14:                 # nobody built here: the trees stay
					i += rng.randi_range(2, 4)
					continue
				var kind: String = HOMES[rng.randi_range(0, HOMES.size() - 1)]
				if not q.is_empty() and rng.randf() < 0.5:
					kind = q[0]
				var step := _lot(on, d, side, kind)
				if step == 0 and kind != "house":
					kind = "house"
					step = _lot(on, d, side, kind)
				if step == 0:
					i += 1
					continue
				if not q.is_empty() and q[0] == kind:
					q.pop_front()
				i += step + (0 if rng.randf() < 0.3 else (1 if rng.randf() < 0.7 else 2))
	sites.sort_custom(func(a, b): return a.d < b.d)

## Try `kind` on the lot at street tile `on`, side -1 / 1. The street length it takes, 0 = no room.
func _lot(on: Vector2i, d: Vector2i, side: int, kind: String) -> int:
	var sz: Vector2i = c.def(kind).size
	var at: Vector2i
	if d.y == 0:      # an east-west street: north side stands on the street, south side one tile back (its roof is tall)
		at = Vector2i(on.x if d.x > 0 else on.x - sz.x + 1, on.y - sz.y if side < 0 else on.y + 2)
	else:
		at = Vector2i(on.x - sz.x if side < 0 else on.x + 1, on.y if d.y > 0 else on.y - sz.y + 1)
	if not fits(at, sz):
		return 0
	for y in sz.y:
		for x in sz.x:
			occ[at + Vector2i(x, y)] = true
	sites.append({"kind": kind, "at": at, "d": Vector2(at + sz / 2 - home).length() + rng.randf() * 3.0})
	return sz.x if d.y == 0 else sz.y

## Trees, bushes and boulders off the street lines (a prepared scene; the game's road tool wants clear ground).
func clear_streets() -> void:
	for p: Vector2i in road:
		var x := posmod(p.x, Defs.WORLD_W)
		if s.world.tile(x, p.y) in [T.FOREST, T.BUSH, T.BUSH_PICKED, T.BOULDER, T.STUMP]:
			s.world.set_tile(x, p.y, T.GRASS)

func lay_street(k: int) -> void:
	var r: Array = runs[k]
	s.enqueue(Commands.road(s.tick, posmod(r[0].x, Defs.WORLD_W), r[0].y, posmod(r[1].x, Defs.WORLD_W), r[1].y))

## One site through the game's own check. 0 = refused.
func put(site: Dictionary, done := true) -> int:
	var id: int = c.place_checked(site.kind, posmod(site.at.x, Defs.WORLD_W), site.at.y)
	if id == 0:
		missed += 1
	elif done:
		c.debug_complete(id)
	return id

## Keep the `n` homes nearest to `near` out of build(): open_later() places them as real building sites.
func hold(n: int, near: Vector2, from := 3.0) -> void:
	var q: Array = sites.filter(func(e): return e.kind in ["house", "stone_house", "shelter"] and Vector2(e.at).distance_to(near) >= from)
	q.sort_custom(func(a, b): return Vector2(a.at).distance_to(near) < Vector2(b.at).distance_to(near))
	later = q.slice(0, n)
	sites = sites.filter(func(e): return not e in later)

func open_later() -> void:
	for e in later:
		put(e, false)

## Every job in the town as planned.
func jobs() -> int:
	var n := 0
	for b in c.buildings:
		n += int(Defs.bdef(b.kind).get("cap", 0)) if b.done else 0
	return n

## Everything at once: the prepared town. people 0: one for every job, a crew for every held-back site, a few spare.
func build(people: int) -> void:
	clear_streets()
	for k in runs.size():
		lay_street(k)
	s.step()
	for site in sites:
		put(site)
	if people <= 0:
		people = jobs() + later.size() * 3 + 6
	c.add_colonists(maxi(0, people - c.agents.size()))
	staff()

func staff() -> void:
	for b in c.buildings:
		var cap := int(Defs.bdef(b.kind).get("cap", 0))
		if b.done and cap > 0:
			c.set_workers(int(b.id), cap)
