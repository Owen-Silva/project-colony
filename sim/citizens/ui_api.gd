extends RefCounted
## Read-only views of the citizens layer for the UI (lane cit-ui: the Government screen, the People screen and the
## public-works picker). Static functions only; NOTHING here changes sim state (no writes, no RNG, no commands): the
## screens change things only through `cit_*` command dicts on the sim queue. Every number is the live state.
## `sim` may be null or a world with citizens off: then on() is false and every read returns an empty value.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

## Laws the colony host applies today (CITIZENS_CONTRACT 8: "Not wired yet: ... the work_day / night_work laws").
## The families' choices read work_day when they value a job, but output and hours do not change yet.
const LAW_APPLIED := {"rations": true, "levy": true, "shelter_grant": true, "work_day": false, "night_work": false}

static func on(sim) -> bool:
	return sim != null and sim.colony != null and sim.colony.cit != null

static func cit(sim):
	return sim.colony.cit if on(sim) else null

## The current laws (a copy): rations "off"/"hungry"/"equal", levy bp, shelter_grant 0/1, work_day, night_work.
static func laws(sim) -> Dictionary:
	return (cit(sim).gov.laws as Dictionary).duplicate() if on(sim) else {}

## The works crew: places Owen opened, the pay in meals a day, the people who volunteered into them.
static func crew(sim) -> Dictionary:
	if not on(sim):
		return {}
	var c = cit(sim)
	return {"slots": int(c.gov.crew_slots), "pay": int(c.gov.crew_pay), "hired": c.crew_ids().size(),
		"max": DC.CREW_SLOTS_MAX}

## Unfinished public sites (owner 0), ascending id: [{id, kind, x, y, progress, build}]. The crew and the hero are the
## only builders allowed on them (host site permission filter), so with no crew they wait for the hero.
static func public_sites(sim) -> Array:
	var out: Array = []
	if not on(sim):
		return out
	for b in sim.colony.buildings:
		if b == null or b.done or int(b.get("own", 0)) != 0 or b.kind == "crate":
			continue
		out.append({"id": int(b.id), "kind": String(b.kind), "x": int(b.x), "y": int(b.y),
			"progress": int(b.progress), "build": int(Defs.bdef(b.kind).get("build", 0))})
	return out

## Finished public buildings (owner 0) that have a haul priority to set (they make or take goods): [{id, kind, prio}].
static func public_buildings(sim) -> Array:
	var out: Array = []
	if not on(sim):
		return out
	for b in sim.colony.buildings:
		if b == null or not b.done or int(b.get("own", 0)) != 0:
			continue
		var d: Dictionary = Defs.bdef(b.kind)
		if not (d.has("recipe") or d.has("craft") or int(d.get("cap", 0)) > 0):
			continue
		out.append({"id": int(b.id), "kind": String(b.kind), "prio": int(b.get("prio", 1))})
	return out

## Who builds a kind under citizens: "dual" (families build it too; Owen may place it as a public work), "private"
## (families plan and build it on their own; placed by Owen it is state-owned = public) or "public" (everything else:
## only Owen places it and only the works crew or the hero build it). Families never plan a kind outside
## DC.PRIVATE_KINDS (choices.gd), and the sim accepts every kind from the player as public (CITIZENS_CONTRACT 8).
static func kind_role(kind: String) -> String:
	if DC.DUAL_KINDS.has(kind):
		return "dual"
	if DC.PRIVATE_KINDS.has(kind):
		return "private"
	return "public"

## Household ids, ascending.
static func family_ids(sim) -> PackedInt32Array:
	return cit(sim).household_ids() if on(sim) else PackedInt32Array()

## One family's card (CITIZENS_CONTRACT 2 card()) plus view extras: size, home_kind ("" = none), home_dx / home_dy
## (tiles from the landing crate, wrapped), owned {kind: n}. {} when the family is gone.
static func family(sim, hid: int) -> Dictionary:
	if not on(sim):
		return {}
	var c = cit(sim)
	var d: Dictionary = c.card(hid)
	if d.is_empty():
		return d
	d["size"] = int(d.adults) + int(d.children) + int(d.elders)
	d["home_kind"] = ""
	var hb = sim.colony.building(int(d.home)) if int(d.home) > 0 else null
	if hb != null:
		d["home_kind"] = String(hb.kind)
		var o: Vector2i = sim.colony.home
		d["home_dx"] = wrapi(int(hb.x) - o.x, -Defs.WORLD_W / 2, Defs.WORLD_W / 2)
		d["home_dy"] = int(hb.y) - o.y
	var owned := {}
	for bid in c.owned(hid):
		var b = sim.colony.building(bid)
		if b != null:
			var k: String = String(b.kind) + ("" if b.done else " (site)")
			owned[k] = int(owned.get(k, 0)) + 1
	d["owned"] = owned
	return d

## Open petitions: [[crest, text, hid]] ascending hid.
static func petitions(sim) -> Array:
	var out: Array = []
	if not on(sim):
		return out
	var c = cit(sim)
	for hid in c.household_ids():
		var p: String = c.hh.petition[hid]
		if p != "":
			out.append([int(c.hh.crest[hid]), p, hid])
	return out

static func approval(sim) -> int:
	return cit(sim).approval() if on(sim) else 0

## Per good: [r, public, families, total in stock]. Only goods with any stock (or any public share).
static func stock_rows(sim) -> Array:
	var out: Array = []
	if not on(sim):
		return out
	var c = cit(sim)
	for r in Defs.RES_COUNT:
		var total: int = int(sim.colony.stock[r])
		var pub: int = c.public_stock(r)
		if total == 0 and pub == 0:
			continue
		out.append([r, pub, total - pub, total])
	return out

static func town_log(sim, n: int) -> Array:
	return cit(sim).town_log(n) if on(sim) else []

## Last market day's shortage list [[r, wanted, offered], ...].
static func shortage(sim) -> Array:
	return cit(sim).shortage() if on(sim) else []

static func people(sim) -> int:
	if not on(sim):
		return 0
	var n := 0
	var c = cit(sim)
	for hid in c.household_ids():
		n += c.hh.size_of(hid)
	return n
