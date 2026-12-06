extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file. STUB from L1: binding signatures, a plain tile -> zone store.
## Zones (model 7.2): where private projects may be sited. Lookup by tile key only; saved as sorted [cell, z] pairs
## (never an int-keyed Dictionary in the save, never iterated for logic).

const Defs = preload("res://sim/defs.gd")

var _zone := {}                      # tile key -> DE.Z_* (lookup only)

func reset() -> void:
	_zone = {}

## Paint zone z over the rectangle (x, y)..(x2, y2) inclusive; Z_NONE clears. The validator caps the area.
func paint(x: int, y: int, x2: int, y2: int, z: int) -> void:
	for ty in range(mini(y, y2), maxi(y, y2) + 1):
		for tx in range(mini(x, x2), maxi(x, x2) + 1):
			var k := Defs.tkey(tx, ty)
			if z == DE.Z_NONE:
				_zone.erase(k)
			else:
				_zone[k] = z

func zone_at(x: int, y: int) -> int:
	return int(_zone.get(Defs.tkey(x, y), DE.Z_NONE))

func to_dict() -> Dictionary:
	var keys: Array = _zone.keys()
	keys.sort()
	var pairs: Array = []
	for k in keys:
		pairs.append([k, _zone[k]])
	return {"zones": pairs}

func from_dict(d: Dictionary) -> void:
	reset()
	for p in d.get("zones", []):
		_zone[int(p[0])] = int(p[1])

func snapshot_part() -> Dictionary:
	return {"tiles": _zone.size()}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). STUB bodies; L3b fills them.
## A free site for a new firm of sector si (zone DE.SECTORS[si].zone): a cell key, or -1 = abstract (no map site;
## allowed only while the player has painted no zone of that type). Deterministic (ascending cell order).
func pick_site(_si: int) -> int:
	return -1

## A firm takes / gives back a site (pick_site never returns a claimed cell).
func claim(_cell: int) -> void:
	pass
func release(_cell: int) -> void:
	pass

## Painted tiles per zone, DE.Z_COUNT long.
func zone_counts() -> PackedInt64Array:
	return F.zeros(DE.Z_COUNT)
