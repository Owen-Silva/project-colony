extends RefCounted
## Navy N2: the shared ship test sea for tools/qa/ship_xplat.gd (2-peer lockstep + cross-OS hashes) and
## tools/qa/ship_bench.gd (40 sailing ships per tick). A painted world (integer only, no noise), so every OS builds
## the same tiles: grass 201 x 101 round (BX, BY), sea x BX-90..BX+90, y BY-40..BY+40, three islands, a south shore
## at y BY+41 for beaching. Ring routes: octagons (four diagonal legs) inset by `r`, clear of the islands.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const AD = preload("res://sim/army/army_defs.gd")

const BX := 1200
const BY := 5200
const P := AD.Faction.PLAYER

static func _rect(w, x0: int, y0: int, x1: int, y1: int, t: int) -> void:
	for yy in range(y0, y1 + 1):
		for xx in range(x0, x1 + 1):
			w.set_tile(posmod(BX + xx, Defs.WORLD_W), BY + yy, t)

static func world(sd: int = 77):
	var w = World.new(sd)
	_rect(w, -100, -50, 100, 50, Defs.Terrain.GRASS)
	_rect(w, -90, -40, 90, 40, Defs.Terrain.WATER)
	_rect(w, -30, -10, -20, 10, Defs.Terrain.GRASS)
	_rect(w, 20, -25, 35, -15, Defs.Terrain.SAND)
	_rect(w, 10, 15, 18, 25, Defs.Terrain.FOREST)
	return w

static func army(w):
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = AD.Lod.HOT
	return a

## Octagon ring r (0..9): corners cut 10 tiles, so four legs run diagonal. Closed back onto its first point's
## neighbour leg (an open polyline: first and last points differ).
static func ring(r: int, reverse: bool = false) -> Array:
	var x0 := BX - 85 + r
	var x1 := BX + 85 - r
	var y0 := BY - 37 + r
	var y1 := BY + 37 - r
	var pts := [Vector2i(x0, y0 + 10), Vector2i(x0 + 10, y0), Vector2i(x1 - 10, y0), Vector2i(x1, y0 + 10),
		Vector2i(x1, y1 - 10), Vector2i(x1 - 10, y1), Vector2i(x0 + 10, y1), Vector2i(x0, y1 - 10), Vector2i(x0, y0 + 11)]
	if reverse:
		pts.reverse()
	return pts

## Squad s (0..9) of 4 ships (patrol, destroyer, patrol, landing craft) on ring s's west leg. Returns the squad.
static func fleet(a, s: int, fac: int = P) -> int:
	var sq: int = a.squads.create(fac)
	var x0 := BX - 85 + s
	var kinds := ["patrol_boat", "destroyer", "patrol_boat", "landing_craft"]
	for j in 4:
		a.spawn_ship(kinds[j], fac, x0, BY - 6 + j * 4, sq)
	return sq

## FNV-1a 32 over an int array (the same on every OS: integer only).
static func fnv(arr: PackedInt32Array) -> int:
	var h := 2166136261
	for v in arr:
		h = ((h ^ (v & 0xffffffff)) * 16777619) & 0xffffffff
	return h
