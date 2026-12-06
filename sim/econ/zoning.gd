extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file.
## Zones (model 7.2): where private projects may be sited. Lookup by tile key only; saved as sorted [cell, z] pairs
## (never an int-keyed Dictionary in the save, never iterated for logic: the per-zone cell lists are rebuilt sorted).
## pick_site(si): the sector's zone has no painted tile -> -1 (abstract site, the firm exists without a map cell);
## else the lowest unclaimed tile of that zone, or -2 when every tile of it is taken (entry skips: the player must zone
## more land). Claimed cells stay claimed while a firm (or a vacant asset) holds them.

const Defs = preload("res://sim/defs.gd")

var _zone := {}                      # tile key -> DE.Z_* (lookup only)
var _claimed := {}                   # tile key -> 1 (lookup only)

# Derived (rebuilt when dirty, never saved).
var _count := PackedInt64Array()     # painted tiles per zone
var _cells: Array = []               # per zone: PackedInt64Array of its tile keys, ascending
var _dirty := true

func reset() -> void:
	_zone = {}
	_claimed = {}
	_dirty = true

## Paint zone z over the rectangle (x, y)..(x2, y2) inclusive; Z_NONE clears. The validator caps the area.
func paint(x: int, y: int, x2: int, y2: int, z: int) -> void:
	for ty in range(mini(y, y2), maxi(y, y2) + 1):
		for tx in range(mini(x, x2), maxi(x, x2) + 1):
			var k := Defs.tkey(tx, ty)
			if z == DE.Z_NONE:
				_zone.erase(k)
			else:
				_zone[k] = z
	_dirty = true

func zone_at(x: int, y: int) -> int:
	return int(_zone.get(Defs.tkey(x, y), DE.Z_NONE))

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
	return {"zones": pairs, "claimed": claimed}

func from_dict(d: Dictionary) -> void:
	reset()
	for p in d.get("zones", []):
		_zone[int(p[0])] = int(p[1])
	for k in d.get("claimed", []):
		_claimed[int(k)] = 1

func snapshot_part() -> Dictionary:
	if _dirty:
		_rebuild()
	return {"tiles": _zone.size(), "counts": _count.duplicate(), "claimed": _claimed.size()}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). L3b.
## A free site for a new firm of sector si (zone DE.SECTORS[si].zone): a cell key, or -1 = abstract (no map site;
## allowed only while the player has painted no zone of that type), or -2 = zoned but every tile is claimed.
## Deterministic (ascending cell order).
func pick_site(si: int) -> int:
	if si < 0 or si >= DE.SECTORS.size():
		return -1
	if _dirty:
		_rebuild()
	var z: int = int(DE.SECTORS[si].zone)
	if z <= DE.Z_NONE or z >= DE.Z_COUNT or _count[z] == 0:
		return -1
	var a: PackedInt64Array = _cells[z]
	for k in a:
		if not _claimed.has(k):
			return k
	return -2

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
