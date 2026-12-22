extends RefCounted
## Lane trailer: plans a town that looks lived in (streets that bend and stop, districts, yards, trees left standing)
## and hands it to the game as ordinary roads and buildings. plan() only thinks; build() puts it all up at once for a
## prepared scene; a time-lapse feeds the same list to the place command bit by bit.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const T = Defs.Terrain

## Street runs round home, tiles: [x1, y1, x2, y2]. In the order a town would lay them.
const STREETS := [
	[-9, 2, 11, 2], [-9, 2, -9, -8], [11, 2, 11, 12], [11, 2, 25, 2], [-9, 2, -23, 2],
	[-9, -8, 5, -8], [11, 11, -5, 11], [5, -8, 5, -14], [-5, 11, -5, 15], [16, 2, 16, -10],
	[-17, 2, -17, 12], [5, -8, 26, -8], [-9, -8, -25, -8], [11, 11, 27, 11], [-17, 11, -28, 11],
	[24, 11, 24, 16], [-25, -8, -25, -15],
]
## What stands where, nearest to home first. Houses fill the rest.
const CENTRE := ["town_hall", "stone_house", "bakery", "clinic", "stone_house", "school", "weaver", "university", "warehouse", "mason"]
const WEST := ["mill", "farm", "house", "farm", "ranch", "house", "farm", "sawmill", "house", "farm", "house", "house"]
const EAST := ["warehouse", "machine_shop", "house", "smelter", "stone_house", "storage", "steel_mill", "house", "engine_works",
	"coal_generator", "house", "vehicle_depot", "arms_factory", "house"]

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
func plan(streets := STREETS.size(), keep: Array = []) -> void:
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
	var qc := CENTRE.duplicate()
	var qw := WEST.duplicate()
	var qe := EAST.duplicate()
	for l in lots:
		var d: Vector2i = l[2]
		var n: int = maxi(absi(l[1].x - l[0].x), absi(l[1].y - l[0].y))
		for side in [-1, 1]:
			var i := rng.randi_range(0, 1)
			while i <= n:
				var on: Vector2i = l[0] + d * i
				var rel := on - home
				var q: Array = qw if rel.x < -13 else (qe if rel.x > 13 else qc)
				var kind := "house"
				if not q.is_empty() and rng.randf() < 0.72:
					kind = q[0]
				elif rng.randf() < 0.2:
					kind = "stone_house"
				var step := _lot(on, d, side, kind)
				if step == 0 and kind != "house":
					kind = "house"
					step = _lot(on, d, side, kind)
				if step == 0:
					i += 1
					continue
				if not q.is_empty() and q[0] == kind:
					q.pop_front()
				i += step + (0 if rng.randf() < 0.2 else (1 if rng.randf() < 0.7 else 2))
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

## Everything at once: the prepared town.
func build(people: int) -> void:
	clear_streets()
	for k in runs.size():
		lay_street(k)
	s.step()
	for site in sites:
		put(site)
	c.add_colonists(maxi(0, people - c.agents.size()))
	staff()

func staff() -> void:
	for b in c.buildings:
		var cap := int(Defs.bdef(b.kind).get("cap", 0))
		if b.done and cap > 0:
			c.set_workers(int(b.id), cap)
