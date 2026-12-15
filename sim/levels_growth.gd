extends RefCounted
## v0.2.4 LV-A: the desirability signal private buildings grow on (research/building-levels.md section 4). Static and
## pure: integers only, no RNG, no clock (tests/test_levels.gd scans this file). NOT live yet: nothing calls it until
## the growth paths land (barter before the charter, sim/econ after it).
##
## score = clamp(LAND + DEMAND + LEVER, 0, 100). For now LAND is a flat 50 (homes and commerce; 30 for industry, farms,
## gathering and mines, their cap) until the citizens land field exposes its parts (CIT-LAND); DEMAND and LEVER are 0
## until their inputs (household pressure, shortages, Owen's levers) are wired in LV-B / LV-C.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")

## Need to reach a level (index = the level grown to).
const GROW_AT := [0, 15, 30, 40, 55, 65, 75, 85]
const LAND_FLAT := 50
const LAND_CAP_HOMES := 60
const LAND_CAP_INDUSTRY := 30
## Services covering a home or commerce building a level needs (index = level).
const SVC_NEED := [0, 0, 0, 0, 1, 2, 3, 4]

## Cause ids (doc 4.2); "land" is the flat placeholder part until the land field's parts land.
const CAUSES := ["road", "no_road", "services", "few_services", "centre", "far", "industry_near", "crowded", "roomy",
	"short_output", "busy", "idle", "grant", "subsidy", "land_tax", "no_power", "low_power", "locked", "no_room",
	"burning", "abandoned", "land"]

static func _homes_like(kind: String) -> bool:
	var fam := Levels.family(kind)
	return fam == "homes" or fam == "commerce"

static func _land_parts(kind: String) -> Array:
	var cap := LAND_CAP_HOMES if _homes_like(kind) else LAND_CAP_INDUSTRY
	return [["land", mini(LAND_FLAT, cap)]]

static func _sort_parts(parts: Array) -> Array:
	parts.sort_custom(func(a, c):
		if int(a[1]) != int(c[1]):
			return int(a[1]) > int(c[1])
		return String(a[0]) < String(c[0]))
	return parts

static func _score(parts: Array) -> int:
	var s := 0
	for p in parts:
		s += int(p[1])
	return clampi(s, 0, 100)

static func need(to: int) -> int:
	return int(GROW_AT[to]) if to >= 0 and to < GROW_AT.size() else 0

## Desirability of growing a placed building one level: {"score", "need", "block", "parts"}.
static func desirability(colony, b: Dictionary) -> Dictionary:
	var kind := String(b.get("kind", ""))
	var lv := Levels.lv(b)
	var to := lv + 1
	var parts := _sort_parts(_land_parts(kind))
	var out := {"score": _score(parts), "need": need(to), "block": "", "parts": parts}
	out.block = _block(colony, b, kind, to)
	return out

## The same for an empty plot or lot (a building of `kind` at level `lv` there).
static func lot_desirability(colony, x: int, y: int, kind: String, lv: int) -> Dictionary:
	var parts := _sort_parts(_land_parts(kind))
	var block := ""
	if not Levels.valid_level(kind, lv) or Levels.level_unlocked(colony, kind, lv) != "":
		block = "locked"
	elif lv >= 3 and colony != null and colony.has_method("is_road"):
		var sz := Levels.size(kind, lv)
		if not _ring_has_road(colony, x, y, sz.x, sz.y):
			block = "no_road"
	return {"score": _score(parts), "need": need(lv), "block": block, "parts": parts}

## The first hard gate that stops the step to `to` ("" = none). Room (L1 -> L2) is checked by the upgrade itself (LV-B).
static func _block(colony, b: Dictionary, kind: String, to: int) -> String:
	if not Levels.valid_level(kind, to):
		return "locked"
	if int(b.get("fire", 0)) > 0:
		return "burning"
	if bool(b.get("abandoned", false)):
		return "abandoned"
	if not bool(b.get("done", false)) or b.has("up_to"):
		return "locked"
	if Levels.level_unlocked(colony, kind, to) != "":
		return "locked"
	if colony == null:
		return ""
	if to >= 3 and colony.has_method("is_road"):
		var x := int(b.get("x", 0))
		var y := int(b.get("y", 0))
		if not _ring_has_road(colony, x, y, int(b.get("w", 1)), int(b.get("h", 1))):
			return "no_road"
	if Levels.power_use(kind, to) > 0:
		var pw = colony.get("power")
		if pw == null or int(pw.ratio_of(b)) < 100:
			return "no_power"
	if _homes_like(kind) and services_covering(colony, b) < int(SVC_NEED[to]):
		return "few_services"
	return ""

## A road tile on the ring of tiles round a w x h rectangle at (x, y).
static func _ring_has_road(colony, x: int, y: int, w: int, h: int) -> bool:
	for i in range(-1, w + 1):
		if colony.is_road(x + i, y - 1) or colony.is_road(x + i, y + h):
			return true
	for j in h:
		if colony.is_road(x - 1, y + j) or colony.is_road(x + w, y + j):
			return true
	return false

## Finished service buildings ("svc" radius) whose radius reaches the building's centre.
static func services_covering(colony, b: Dictionary) -> int:
	var arr = colony.get("buildings") if colony != null else null
	if arr == null:
		return 0
	var c := Vector2i(int(b.get("x", 0)) + int(b.get("w", 1)) / 2, int(b.get("y", 0)) + int(b.get("h", 1)) / 2)
	var n := 0
	for s in arr:
		if s == null or not bool(s.get("done", false)):
			continue
		var r := Defs.svc_radius(String(s.get("kind", "")))
		if r <= 0:
			continue
		var sc := Vector2i(int(s.get("x", 0)) + int(s.get("w", 1)) / 2, int(s.get("y", 0)) + int(s.get("h", 1)) / 2)
		if Defs.tile_dist(sc, c) <= r:
			n += 1
	return n
