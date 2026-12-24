extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file.
## Zones (model 7.2): where private projects may be sited. Lookup by tile key only; saved as sorted [cell, z] pairs
## (never an int-keyed Dictionary in the save, never iterated for logic: the per-zone cell lists are rebuilt sorted).
## pick_site(si): the sector's zone has no painted tile -> -1 (abstract site, the firm exists without a map cell);
## else the lowest free 3x3 lot of that zone (its NW tile), or -2 when no lot is free (entry skips: the player must zone
## more land). Claimed cells stay claimed while a firm (or a vacant asset) holds them; a claim anywhere in a lot blocks it.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const SEA_ONLY := "That is open sea. You can't zone there."

var _zone := {}                      # tile key -> DE.Z_* (lookup only)
var _district := {}                  # tower district tile keys
var _claimed := {}                   # tile key -> 1 (lookup only)

# Derived (rebuilt when dirty, never saved).
var _count := PackedInt64Array()     # painted tiles per zone
var _cells: Array = []               # per zone: PackedInt64Array of its tile keys, ascending
var _dirty := true

func reset() -> void:
	_zone = {}
	_district = {}
	_claimed = {}
	_dirty = true

## Paint zone z over the rectangle (x, y)..(x2, y2) inclusive; Z_NONE clears. The validator caps the area of one box, not
## how many boxes: the rows above and below the world are cut off here, so _zone never holds more than the world's tiles.
## Lane left-ui: open sea is left out (old paint on it can still be cleared); a box of nothing else is refused: the reason.
func paint(x: int, y: int, x2: int, y2: int, z: int) -> String:
	var top := maxi(mini(y, y2), 0)
	var bottom := mini(maxi(y, y2), Defs.WORLD_H - 1)
	var wide := absi(x2 - x) + 1
	var e = econ() if z != DE.Z_NONE else null
	var h = e.host() if e != null else null
	var sea := sea_in(h.get("world") if h != null else null, mini(x, x2), top, wide, bottom - top + 1)
	if not sea.is_empty() and sea.size() == mini(wide, Defs.WORLD_W) * (bottom - top + 1):
		return SEA_ONLY
	for ty in range(top, bottom + 1):
		for tx in range(mini(x, x2), maxi(x, x2) + 1):
			var k := Defs.tkey(tx, ty)
			if z == DE.Z_NONE:
				_zone.erase(k)
			elif not sea.has(k):
				_zone[k] = z
	_dirty = true
	return ""

## The open sea tiles of a box of land (x may run past the seam), tile key -> 1: WorldGen.is_ocean's answer, from the
## world's plan alone, so it is the same on every computer and makes no chunk. The sea's edge is a slope between the
## corners of a 64 tile cell, so a part of a cell whose four corners are all land (or all sea) needs no look at its tiles.
## The rows of the polar ice are left alone. The zone tool draws and counts with this too (game/zone_tool.gd).
static func sea_in(world, x: int, y: int, w: int, h: int) -> Dictionary:
	var out := {}
	if world == null or int(world.gen_ver) < 2 or w <= 0:
		return out
	var g = world.gen
	var x1 := x + w - 1
	var y0 := maxi(y, Defs.POLAR_BAND + 64)
	var y1 := mini(y + h, Defs.WORLD_H - Defs.POLAR_BAND - 64) - 1
	const SEA := WorldGen.OC_SEA
	const EK := WorldGen.OC_EK
	for j in range(y0 >> 6, (y1 >> 6) + 1):
		var ya := maxi(y0, j << 6)
		var yb := mini(y1, (j << 6) + 63)
		for i in range(x >> 6, (x1 >> 6) + 1):
			var xa := maxi(x, i << 6)
			var xb := mini(x1, (i << 6) + 63)
			var a: int = g.cont_c(xa, ya)
			var b: int = g.cont_c(xb, ya)
			var c: int = g.cont_c(xa, yb)
			var d: int = g.cont_c(xb, yb)
			if mini(mini(a, b), mini(c, d)) - EK >= SEA:
				continue
			var all := maxi(maxi(a, b), maxi(c, d)) + EK < SEA
			for ty in range(ya, yb + 1):
				for tx in range(xa, xb + 1):
					if all or g.cont_c(tx, ty) + (clampi(int(g.elevation_at(tx, ty) * 65536.0), -WorldGen.OC_EB, WorldGen.OC_EB) >> 2) < SEA:
						out[Defs.tkey(tx, ty)] = 1
	return out

func zone_at(x: int, y: int) -> int:
	return int(_zone.get(Defs.tkey(x, y), DE.Z_NONE))

## The rows of the box above or below the world are cut off (x wraps, y does not): nothing is there to paint, and they
## must not count against the limit.
func paint_district(x: int, y: int, x2: int, y2: int, on: bool) -> String:
	var top := maxi(mini(y, y2), 0)
	var bottom := mini(maxi(y, y2), Defs.WORLD_H - 1)
	if top > bottom:
		return "That area is outside the world."
	var added := {}
	for ty in range(top, bottom + 1):
		for tx in range(mini(x, x2), maxi(x, x2) + 1):
			var k := Defs.tkey(tx, ty)
			if not on:
				_district.erase(k)
			elif not _district.has(k):
				added[k] = 1
				if _district.size() + added.size() > DE.DISTRICT_MAX:
					return "A tower district can cover at most %d tiles." % DE.DISTRICT_MAX
	_district.merge(added)
	return ""

func in_district(x: int, y: int) -> bool:
	return _district.has(Defs.tkey(x, y))

func _rebuild() -> void:
	_count = F.zeros(DE.Z_COUNT)
	_cells = []
	for z in DE.Z_COUNT:
		_cells.append(PackedInt64Array())
	var keys: Array = _zone.keys()
	keys.sort()
	for k in keys:
		var z: int = int(_zone[k])
		if z <= DE.Z_NONE or z >= DE.Z_COUNT:
			continue
		_count[z] += 1
		var a: PackedInt64Array = _cells[z]
		a.append(int(k))
		_cells[z] = a
	_dirty = false

func to_dict() -> Dictionary:
	var keys: Array = _zone.keys()
	keys.sort()
	var pairs: Array = []
	for k in keys:
		pairs.append([int(k), int(_zone[k])])
	var cl: Array = _claimed.keys()
	cl.sort()
	var claimed: Array = []
	for k in cl:
		claimed.append(int(k))
	var d := {"zones": pairs, "claimed": claimed}
	if not _district.is_empty():
		var tiles := _district.keys()
		tiles.sort()
		d["district"] = tiles
	return d

func from_dict(d: Dictionary) -> void:
	reset()
	for p in d.get("zones", []):
		if int(p[0]) >= 0 and int(p[0]) < Defs.WORLD_W * Defs.WORLD_H:   # (an older save may hold tiles outside the world)
			_zone[int(p[0])] = int(p[1])
	for k in d.get("claimed", []):
		_claimed[int(k)] = 1
	for k in d.get("district", []):
		if _district.size() >= DE.DISTRICT_MAX:
			break
		if int(k) >= 0 and int(k) < Defs.WORLD_W * Defs.WORLD_H:
			_district[int(k)] = 1

func snapshot_part() -> Dictionary:
	if _dirty:
		_rebuild()
	return {"tiles": _zone.size(), "counts": _count.duplicate(), "claimed": _claimed.size()}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). L3b.
## A free site for a new firm of sector si (zone DE.SECTORS[si].zone): a cell key, or -1 = abstract (no map site;
## allowed only while the player has painted no zone of that type), or -2 = zoned but no free lot is left.
## v0.2.4 LV-C: sites are 3x3 lots on a grid anchored at the host's home tile (ZERO without a host). The site is the
## lot's NW tile; all nine tiles must be of the zone and unclaimed, and the host's econ_lot_free(cell) (open, unbuilt
## ground) must agree when it has one. Deterministic (ascending NW cell order; zone strips narrower than a lot give none).
func pick_site(si: int) -> int:
	if si < 0 or si >= DE.SECTORS.size():
		return -1
	if _dirty:
		_rebuild()
	var z: int = int(DE.SECTORS[si].zone)
	if z <= DE.Z_NONE or z >= DE.Z_COUNT or _count[z] == 0:
		return -1
	var e = econ()
	var h = e.host() if e != null else null
	var ho := Vector2i.ZERO
	if h != null:
		var hv = h.get("home")
		if hv is Vector2i:
			ho = hv
	var lot_ok: bool = h != null and h.has_method("econ_lot_free")
	var a: PackedInt64Array = _cells[z]
	for k in a:
		var p := Defs.key_tile(k)
		if posmod(p.x - ho.x, LOT) != 0 or posmod(p.y - ho.y, LOT) != 0 or p.x + LOT > Defs.WORLD_W:
			continue
		if _lot_open(p, z) and (not lot_ok or bool(h.econ_lot_free(k))):
			return k
	return -2

const LOT := 3

func _lot_open(p: Vector2i, z: int) -> bool:
	for oy in LOT:
		for ox in LOT:
			var k := Defs.tkey(p.x + ox, p.y + oy)
			if int(_zone.get(k, DE.Z_NONE)) != z or _claimed.has(k):
				return false
	return true

## A firm takes / gives back a site (pick_site never returns a claimed cell).
func claim(cell: int) -> void:
	if cell >= 0:
		_claimed[cell] = 1

func release(cell: int) -> void:
	if cell >= 0:
		_claimed.erase(cell)

func is_claimed(cell: int) -> bool:
	return _claimed.has(cell)

## Painted tiles per zone, DE.Z_COUNT long.
func zone_counts() -> PackedInt64Array:
	if _dirty:
		_rebuild()
	return _count.duplicate()
