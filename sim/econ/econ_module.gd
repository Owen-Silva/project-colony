extends RefCounted
## Base of every economy module (market, firms, government ...). Holds a WeakRef to the facade so the
## facade -> module -> facade link is not a RefCounted cycle (which would leak). Use econ() to reach the facade and
## its siblings (econ().ledger, econ().market ...); cache it in a local once per phase in hot loops.
## Every module overrides what it owns: reset, charter_init, to_dict/from_dict, snapshot_part, its phase hooks.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")

var _w: WeakRef = null

func bind(e) -> void:
	_w = weakref(e)

func econ():
	return _w.get_ref() if _w != null else null

## Fresh, unchartered state.
func reset() -> void:
	pass

## Charter-time initial state from the charter input (ECON_CONTRACT 3.1). Runs after reset().
func charter_init(_inp: Dictionary) -> void:
	pass

## Saved state (plain data: ints, Strings, Arrays, Dictionaries with String keys). No derived caches.
func to_dict() -> Dictionary:
	return {}

## Load. d has had its ints recast already. Rebuild any derived cache here.
func from_dict(_d: Dictionary) -> void:
	reset()

## Keep the old row width when the new cause has no counts.
func _save_cause_tallies(a: PackedInt64Array, rows: int = 1) -> Array:
	var out := F.unpack(a)
	for row in range(rows - 1, -1, -1):
		var i := row * DE.CAUSE_COUNT + DE.Cause.NO_DISTRICT
		if a[i] != 0:
			return F.unpack(a)
		out.remove_at(i)
	return out

## Older saves have fewer causes (35 before DEFICIT). Pad each class or event's row separately so the
## next row's first count stays with it. A partial row gives no stride: keep the cells in place.
func _load_cause_tallies(a, rows: int = 1) -> PackedInt64Array:
	var saved := F.pack(a)
	if saved.size() == rows * DE.CAUSE_COUNT:
		return saved
	if saved.size() % rows != 0:
		return F.pack(saved, rows * DE.CAUSE_COUNT)
	var out := F.zeros(rows * DE.CAUSE_COUNT)
	var width := saved.size() / rows
	for row in rows:
		for k in mini(width, DE.CAUSE_COUNT):
			out[row * DE.CAUSE_COUNT + k] = saved[row * width + k]
	return out

## Read-only data for the UI snapshot (rebuilt once per econ hour).
func snapshot_part() -> Dictionary:
	return {}
