class_name Outposts
extends RefCounted
## v0.2.3 outposts (lane out-core; design: research/outposts-design.md rules 1-10, API CONTRACT). STUB: every query
## answers as a world with no outposts (claims empty, claim_owner -1, land_owner = the home squares).

const Defs = preload("res://sim/defs.gd")

const KIND := "outpost"

## All claims, pid order then building id order; includes blueprints. Entry: {pid, bid, c: Vector2i, r, done}.
static func claims(sim) -> Array:
	return []

## The same entries for one colony (its pid).
static func claims_of(col) -> Array:
	return []

## pid whose claim holds t, else -1.
static func claim_owner(sim, t: Vector2i) -> int:
	return -1

## bid of THIS colony's outpost whose claim holds t, else -1.
static func outpost_at(col, t: Vector2i) -> int:
	return -1

## Home square OR claim (pid order); replaces Sim.land_owner's body.
static func land_owner(sim, t: Vector2i) -> int:
	var w := Vector2i(posmod(t.x, Defs.WORLD_W), t.y)
	for p in sim.players:
		if p.colony != null and Defs.tile_dist(w, p.colony.home) <= Defs.COLONY_RADIUS:
			return p.pid
	return -1

## Rule 4: kinds that may stand in an own claim.
static func allowed_in_claim(kind: String) -> bool:
	return false

## Rules 1-3 for placing the outpost itself at (x, y) (top-left); "" = ok. sim may be null (a bare colony).
static func outpost_error(sim, col, x: int, y: int) -> String:
	return "unknown building"

## The outpost's store {good_id -> amount} (read only; empty when none yet). Use store_add / store_take to change it.
static func store_of(col, bid: int) -> Dictionary:
	return {}

static func store_room(col, bid: int) -> int:
	return 0

static func store_add(col, bid: int, good: int, n: int) -> int:
	return 0

static func store_take(col, bid: int, good: int, n: int) -> int:
	return 0

# --- Extra hooks (not in the contract table; colony.gd / sim.gd call these) ----------------------------------------

## Colony.placement_error, per footprint tile OUTSIDE the home square (non-outpost kinds): "" when (tx, ty) is in an
## own claim and the kind may stand there.
static func claim_tile_error(col, kind: String, tx: int, ty: int) -> String:
	return "too far from the colony"

## Colony.placement_error for a site outside the home square (in a claim, or the outpost itself): the reach test that
## replaces the home rule (_enclosed / _cut_off).
static func site_reach_error(col, kind: String, x: int, y: int, s: Vector2i) -> String:
	if col._enclosed(posmod(x, Defs.WORLD_W), y, s) or col._cut_off(posmod(x, Defs.WORLD_W), y, s):
		return "colonists can't reach it"
	return ""

## Rule 8: why building b may not be removed / cancelled ("" = it may).
static func removal_error(col, b: Dictionary) -> String:
	return ""

## Colony hooks: an outpost row was added / completed / removed, or the colony loaded. Drop the claim cache.
static func on_change(col, b: Dictionary) -> void:
	col.ocl_ok = false

static func on_removed(col, b: Dictionary) -> void:
	col.ocl_ok = false

static func on_loaded(col) -> void:
	col.ocl_ok = false

## Home square or an own claim.
static func in_land(col, t: Vector2i) -> bool:
	return Defs.tile_dist(Vector2i(posmod(t.x, Defs.WORLD_W), t.y), col.home) <= Defs.COLONY_RADIUS
