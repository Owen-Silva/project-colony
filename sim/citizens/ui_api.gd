extends RefCounted
## Read-only views of the citizens layer for the UI (lane cit-ui: the Government screen, the People screen and the
## public-works picker). Static functions only; NOTHING here changes sim state (no writes, no RNG, no commands): the
## screens change things only through `cit_*` command dicts on the sim queue. Every number is the live state.
## `sim` may be null or a world with citizens off: then on() is false and every read returns an empty value.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Contract = preload("res://ui/contract.gd")   # MP-UI: MY colony / orders (player 0 in single player: the old reads)

## Laws the colony host applies (lane gov-laws: work_day scales work output DC.WORK_DAY_PCT, night_work "fires" keeps
## workers by a campfire working at night). A law marked false here shows "Coming" with its buttons disabled.
const LAW_APPLIED := {"rations": true, "levy": true, "shelter_grant": true, "work_day": true, "night_work": true}

## MY colony (Contract.colony: players[me].colony in multiplayer, sim.colony in single player), or null.
static func my_colony(sim):
	return Contract.colony(sim) if sim != null else null

## MY orders (Contract.orders), or null.
static func my_orders(sim):
	return Contract.orders(sim) if sim != null else null

static func on(sim) -> bool:
	var c = my_colony(sim)
	return c != null and c.cit != null

static func cit(sim):
	var c = my_colony(sim)
	return c.cit if c != null else null

## The current laws (a copy): rations "off"/"hungry"/"equal", levy bp, shelter_grant 0/1, work_day, night_work.
static func laws(sim) -> Dictionary:
	return (cit(sim).gov.laws as Dictionary).duplicate() if on(sim) else {}

## The works crew: places Owen opened, the pay in meals a day, the people who volunteered into them.
static func crew(sim) -> Dictionary:
	if not on(sim):
		return {}
	var c = cit(sim)
	return {"slots": int(c.gov.crew_slots), "pay": int(c.gov.crew_pay), "hired": c.crew_ids().size(),
		"max": DC.CREW_SLOTS_MAX, "places": int(c.crew_places())}

## Unfinished public sites (owner 0), ascending id: [{id, kind, x, y, progress, build}]. The crew and the hero are the
## only builders allowed on them (host site permission filter), so with no crew they wait for the hero.
static func public_sites(sim) -> Array:
	var out: Array = []
	if not on(sim):
		return out
	for b in my_colony(sim).buildings:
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
	for b in my_colony(sim).buildings:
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
	var mc = my_colony(sim)
	var hb = mc.building(int(d.home)) if int(d.home) > 0 else null
	if hb != null:
		d["home_kind"] = String(hb.kind)
		var o: Vector2i = mc.home
		d["home_dx"] = wrapi(int(hb.x) - o.x, -Defs.WORLD_W / 2, Defs.WORLD_W / 2)
		d["home_dy"] = int(hb.y) - o.y
	var owned := {}
	for bid in c.owned(hid):
		var b = mc.building(bid)
		if b != null:
			var k: String = String(b.kind) + ("" if b.done else " (site)")
			owned[k] = int(owned.get(k, 0)) + 1
	d["owned"] = owned
	return d

## Open petitions: [[crest, text, hid, granted]] ascending hid. granted = the game day Owen granted it (0 = not
## answered yet; always 0 before the sim keeps hh.pet_granted).
static func petitions(sim) -> Array:
	var out: Array = []
	if not on(sim):
		return out
	var c = cit(sim)
	var has_g := petitions_answerable(sim)
	for hid in c.household_ids():
		var p: String = c.hh.petition[hid]
		if p != "":
			out.append([int(c.hh.crest[hid]), p, hid, int(c.hh.pet_granted[hid]) if has_g else 0])
	return out

## True when the sim takes `cit_petition` grant / decline (it keeps hh.pet_granted). Older builds: the screen shows
## petitions without buttons.
static func petitions_answerable(sim) -> bool:
	return on(sim) and "pet_granted" in cit(sim).hh

## A citizens constant by name, or `fallback` when this build's defs_cit.gd does not have it (screens keep working
## before the sim lane that adds it is merged).
static func dc(name: String, fallback):
	# Untyped and loaded: the analyzer rejects DC.get_script_constant_map() ("non-static function on the class").
	var scr = load("res://sim/citizens/defs_cit.gd")
	return scr.get_script_constant_map().get(name, fallback)

## True when the sim runs public bounties (`cit_bounty` post / cancel, c.bounty_rows()).
static func bounties_on(sim) -> bool:
	return on(sim) and cit(sim).has_method("bounty_rows")

## Open public bounties, ascending id: [{id, res, units, done, reward, paid, takers}] (reward = meals per 10 units,
## takers = families gathering for it). [] when citizens are off or the sim has no bounties.
static func bounty_rows(sim) -> Array:
	return cit(sim).bounty_rows() if bounties_on(sim) else []

static func approval(sim) -> int:
	return cit(sim).approval() if on(sim) else 0

## Per good: [r, public, families, total in stock]. Only goods with any stock (or any public share).
static func stock_rows(sim) -> Array:
	var out: Array = []
	if not on(sim):
		return out
	var c = cit(sim)
	var stock = my_colony(sim).stock
	for r in Defs.RES_COUNT:
		var total: int = int(stock[r])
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

# --- The crew roster (lane crew-work) -------------------------------------------------------------------------------

## The facts behind one crew member's "where" line, read straight off the agent (a.b, a.task, a.down) and their
## order (sim.orders): {down, shelter, order, site (the build order's site kind), area, area_kind, job (building kind,
## "" = none), jid, n, cap, pinned, task, res (good name), to (the haul / build target's kind, "" = stock),
## to_site}. where_text() turns it into words. {} when citizens are off or the person is gone.
static func where(sim, a) -> Dictionary:
	if not on(sim) or a == null:
		return {}
	var col = my_colony(sim)
	var w := {"down": bool(a.get("down", false)), "shelter": false, "order": "", "site": "", "area": 0,
		"area_kind": "", "job": "", "jid": 0, "n": 0, "cap": 0, "pinned": false, "task": "", "res": "", "to": "",
		"to_site": false}
	var jb = col.building(int(a.b)) if int(a.b) != 0 else null
	if jb != null:
		w.job = String(jb.kind)
		w.jid = int(jb.id)
		w.n = int(jb.workers)
		w.cap = int(Defs.bdef(jb.kind).get("cap", 0))
		w.pinned = col.cit_host != null and col.cit_host.pin_of(int(a.id)) == int(jb.id)
	var ord = my_orders(sim)
	var o: Dictionary = ord.get_order(int(a.id)) if ord != null else {}
	if not o.is_empty():
		w.order = String(o.get("k", ""))
		if w.order == "build":
			var sb = col.building(int(o.get("b", 0)))
			w.site = String(sb.kind) if sb != null else ""
		elif w.order == "area":
			w.area = int(o.get("area", 0))
			var ar = ord.areas.get(w.area)
			w.area_kind = String(ar.kind) if ar != null else ""
	var t: Dictionary = a.task
	w.task = String(t.get("k", ""))
	match w.task:
		"shelter":
			w.shelter = true
		"haul":
			w.res = String(Defs.RES_NAMES[int(t.get("r", 0))]) if int(t.get("r", 0)) < Defs.RES_NAMES.size() else ""
			var tb = col.building(int(t.get("to", 0))) if int(t.get("to", 0)) > 0 else null
			if tb != null:
				w.to = String(tb.kind)
				w.to_site = not tb.done
		"build":
			var bb = col.building(int(t.get("b", 0)))
			if bb != null:
				w.to = String(bb.kind)
				w.to_site = not bb.done
		"gather":
			var p := Defs.key_tile(int(t.get("t", 0)))
			match int(sim.world.tile(p.x, p.y)):
				Defs.Terrain.FOREST:
					w.res = "wood"
				Defs.Terrain.ROCK, Defs.Terrain.BOULDER:
					w.res = "stone"
				Defs.Terrain.BUSH:
					w.res = "berries"
				_:
					w.res = "food"
	return w

static func _kname(kind: String) -> String:
	return String(Defs.bdef(kind).get("name", kind)) if kind != "" else ""

## One crew member's job and place in plain words (pure: the facts come from where()). Their job comes first
## ("Farm (2/3 working)"; ", kept here" when Owen put them there), then what takes them away from it right now
## ("Building the Well", "Work area 2: clear", "Fetching logs for the Well", "Sheltering"). No job and nothing to
## do: "Idle".
static func where_text(w: Dictionary) -> String:
	if w.is_empty():
		return ""
	var job := String(w.get("job", ""))
	var now := ""
	var order := String(w.get("order", ""))
	if bool(w.get("down", false)):
		now = "hurt, can't work till healed"
	elif order == "build":
		now = "building the %s" % _kname(String(w.get("site", ""))) if String(w.get("site", "")) != "" else "building (your order)"
	elif order == "area":
		now = "work area %d: %s" % [int(w.get("area", 0)), String(w.get("area_kind", ""))]
	elif order == "gather":
		now = "gathering (your order)"
	elif order == "walk":
		now = "walking where you sent them"
	elif order == "hold":
		now = "waiting where you sent them"
	elif bool(w.get("shelter", false)):
		now = "sheltering (night or storm)"
	elif job == "":
		var task := String(w.get("task", ""))
		var res := String(w.get("res", ""))
		var to := _kname(String(w.get("to", "")))
		if task == "build" and to != "":
			now = "building the %s" % to
		elif task == "haul" and to != "" and bool(w.get("to_site", false)):
			now = "fetching %s for the %s" % [res, to]
		elif task == "haul":
			now = "hauling %s" % res if to == "" else "hauling %s to the %s" % [res, to]
		elif task == "gather":
			now = "gathering %s" % res
	if job != "":
		var jt := "%s (%d/%d working)" % [_kname(job), int(w.get("n", 0)), int(w.get("cap", 0))]
		if bool(w.get("pinned", false)):
			jt += ", kept here"
		return jt if now == "" else "%s - %s" % [jt, now]
	if now == "":
		return "Idle"
	return now.substr(0, 1).to_upper() + now.substr(1)

## The roster: one row per crew member, ascending id: {aid, hid, crest, text, b (job building id, 0 = none),
## gx, gy (integer world px of their workplace, else of the person)}.
static func crew_rows(sim) -> Array:
	var out: Array = []
	if not on(sim):
		return out
	var col = my_colony(sim)
	for aid in cit(sim).crew_ids():
		var a = col.agent(int(aid))
		if a == null:
			continue
		var hid := int(a.get("hh", 0))
		var cr := int(cit(sim).hh.crest[hid]) if cit(sim).hh.is_alive(hid) else 0
		var jb = col.building(int(a.b)) if int(a.b) != 0 else null
		var gx := int(a.x) * Defs.TILE_PX / Defs.SUB      # integer world px (sim/citizens stays integer)
		var gy := int(a.y) * Defs.TILE_PX / Defs.SUB
		if jb != null:
			gx = (int(jb.x) * 2 + int(jb.w)) * Defs.TILE_PX / 2
			gy = (int(jb.y) * 2 + int(jb.h)) * Defs.TILE_PX / 2
		out.append({"aid": int(aid), "hid": hid, "crest": cr, "text": where_text(where(sim, a)),
			"b": int(a.b) if jb != null else 0, "gx": gx, "gy": gy})
	return out

## What the Move picker offers one crew member: {buildings: [{id, kind, n, cap, full, here}] (finished public
## buildings with jobs, ascending id), sites: public_sites(), areas: [{id, kind, left, paused, x, y}] (work areas
## with tiles left, ascending id)}.
static func post_options(sim, aid: int) -> Dictionary:
	var out := {"buildings": [], "sites": [], "areas": []}
	if not on(sim):
		return out
	var col = my_colony(sim)
	var a = col.agent(aid)
	var here: int = int(a.b) if a != null else 0
	for b in col.buildings:
		if b == null or not b.done or int(b.get("own", 0)) != 0:
			continue
		var cap := int(Defs.bdef(b.kind).get("cap", 0))
		if cap <= 0:
			continue
		out.buildings.append({"id": int(b.id), "kind": String(b.kind), "n": int(b.workers), "cap": cap,
			"full": int(b.workers) >= cap and int(b.id) != here, "here": int(b.id) == here})
	out.buildings.sort_custom(func(p, q): return int(p.id) < int(q.id))
	out.sites = public_sites(sim)
	var ord = my_orders(sim)
	if ord != null:
		var ids: Array = ord.areas.keys()
		ids.sort()
		for id in ids:
			var ar: Dictionary = ord.areas[id]
			if (ar.left as Array).is_empty():
				continue
			out.areas.append({"id": int(id), "kind": String(ar.kind), "left": (ar.left as Array).size(),
				"paused": int(ar.get("paused", 0)) != 0, "x": int(ar.x), "y": int(ar.y)})
	return out
