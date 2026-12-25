extends RefCounted
## Citizens, read-only views for the game view (lane cit-view, plan phase 2 CIT-VIEW). Static, never writes the sim,
## never allocates on a per-frame path except where it returns a fresh list (callers use them at 4 Hz or on events).
## Everything here is safe with the flag off (`on()` false: every read returns its empty value).
## The view (game/citizen_view.gd, game/selection_layer.gd, game/command_mode.gd) reads the citizens layer only
## through this file, so lane cit-perf can reshape sim/citizens/* internals behind it.

const DC = preload("res://sim/citizens/defs_cit.gd")
const Defs = preload("res://sim/defs.gd")

## The facade (sim/citizens/citizens.gd) or null while citizens are off for this world.
static func cit(sim):
	if sim == null or sim.colony == null:
		return null
	return sim.colony.get("cit")

static func on(sim) -> bool:
	return cit(sim) != null

## An agent's household id (0 = none: the hero's party before landing, or citizens off).
static func hid_of(a: Dictionary) -> int:
	return int(a.get("hh", 0))

## Works crew (a government worker): the only people who take direct orders while citizens are on.
static func is_crew(a: Dictionary) -> bool:
	return int(a.get("gov", 0)) == 1

## The crest number a family is shown with: "Family N" and its colour (CitArt.color(N)) everywhere in the view.
## 0 = none (no household, or its family is gone). Citizens on: the household's crest (never reused). Citizens off
## (v0.2.1 arms2): there are no households, so a private building's owner id IS the family's number; it is what the
## building saves, so it is stable across save / load and the same on every client.
static func crest(sim, hid: int) -> int:
	if hid <= 0:
		return 0
	var c = cit(sim)
	if c == null:
		return hid if sim != null and sim.colony != null else 0
	if not c.hh.is_alive(hid):
		return 0
	return int(c.hh.crest[hid])

static func crest_of(sim, a: Dictionary) -> int:
	return crest(sim, hid_of(a))

## A crew member's job and place in plain words ("Farm (2/3 working)", "Building the Well", "Idle"), the same line
## the Government roster shows (lane crew-work). "" for anyone else or with citizens off.
static func crew_where(sim, a: Dictionary) -> String:
	if not on(sim) or not is_crew(a):
		return ""
	var U = load("res://sim/citizens/ui_api.gd")
	return U.where_text(U.where(sim, a))

static func crew_count(sim) -> int:
	var c = cit(sim)
	return c.crew_ids().size() if c != null else 0

static func job_name(a: Dictionary) -> String:
	var j := clampi(int(a.get("job", 0)), 0, DC.JOB_NAMES.size() - 1)
	return DC.JOB_NAMES[j]

## Open projects with a placed site (the intent ghosts): [{hid, crest, kind, state, site, why, where}], ascending hid.
## `why` = the household's reason; `where` = the planner's siting reason ("" until sited).
static func plans(sim) -> Array:
	var out: Array = []
	var c = cit(sim)
	if c == null:
		return out
	var hh = c.hh
	for hid in hh.ids():
		var st: int = hh.plan_state[hid]
		if st != DC.Plan.SUPPLYING and st != DC.Plan.BUILDING:
			continue
		var site: int = hh.plan_site[hid]
		if site <= 0:
			continue
		var full: String = hh.plan_reason[hid]
		var cut := full.find("; ")
		out.append({"hid": hid, "crest": int(hh.crest[hid]), "kind": String(hh.plan_kind[hid]),
			"state": DC.PLAN_NAMES[st], "site": site, "why": full if cut < 0 else full.substr(0, cut),
			"where": "" if cut < 0 else full.substr(cut + 2)})
	return out

## The plan of one household: {kind, state, why, where} ({} when none).
static func plan_of(sim, hid: int) -> Dictionary:
	var c = cit(sim)
	if c == null or not c.hh.is_alive(hid):
		return {}
	var hh = c.hh
	var st: int = hh.plan_state[hid]
	if st == DC.Plan.NONE or String(hh.plan_kind[hid]) == "":
		return {}
	var full: String = hh.plan_reason[hid]
	var cut := full.find("; ")
	return {"kind": String(hh.plan_kind[hid]), "state": DC.PLAN_NAMES[st], "site": int(hh.plan_site[hid]),
		"why": full if cut < 0 else full.substr(0, cut), "where": "" if cut < 0 else full.substr(cut + 2)}

## Lane first-hour: what a family's site waits for and what the player can do about it. Before the charter the town store
## only sells a family's planned site what it can spare on market day, and lends a workshop what the family cannot pay
## (Citizens._store_sale); after it every site draws on the store. Goods that lie there but are held back: how much it keeps.
static func site_wait(sim, bid: int) -> String:
	var c = cit(sim)
	if c == null:
		return "Under construction"
	var lacks: Array = c.site_lacks(bid)
	var own: int = int(c.host.cit_building(bid).get("own", 0))
	var owed: int = int(c.hh.debt[own]) if not c.chartered and c.hh.is_alive(own) else 0
	if lacks.is_empty() and owed > 0:
		return "Under construction, all goods found. The town store lent this family goods; still owed: %s, paid from the loads it brings home." % DC.worth_words(owed)
	if lacks.is_empty():      # after the charter "found" counts the open town store, not only what the family holds
		return "Under construction: the goods are in the town store or on the way" if c.chartered else "Under construction, all goods found"
	var parts := PackedStringArray()
	var in_store := true
	var kept := PackedStringArray()      # goods the store has but may not sell
	for e in lacks:
		parts.append("%d %s" % [int(e[1]), Defs.RES_NAMES[int(e[0])]])
		if int(c.pub[int(e[0])]) < int(e[1]):
			in_store = false
	var head := "Waits for " + " and ".join(parts) + ". "
	if c.chartered or own <= 0:
		return head + "Make or buy more for the town store."
	if not c.hh.is_alive(own):      # nobody is left to buy for it; the open store feeds every site
		return head + "Its family is gone: with a town charter the town store can finish it."
	if in_store and int(c.hh.plan_site[own]) == bid:
		for e in lacks:
			var keep: int = c.store_keeps(int(e[0]))
			if int(c.pub[int(e[0])]) <= keep:
				kept.append("%d %s" % [keep, Defs.RES_NAMES[int(e[0])]])
		var keeps := "The town store keeps its first %s for the town" % " and ".join(kept)
		if not DC.is_business(String(c.hh.plan_kind[own])):
			if not kept.is_empty():
				return head + keeps + " and sells the rest on market day, for goods: make more, or sign the town charter."
			return head + "The town store sells what it can spare on market day, for goods: or sign the town charter to open it to families."
		if owed > 0:
			return head + "The family still owes the town store %s: no new loan before that is paid, so it must buy these on market day." % DC.worth_words(owed)
		if not kept.is_empty():
			return head + keeps + ". On market day it sells the rest and lends what the family cannot pay: make more, or sign the town charter."
		return head + "On market day the town store sells what it can spare and lends what the family cannot pay; the loads it brings home pay it back."
	if in_store:
		return head + "The town store has them: sign the town charter to open it to families."
	return head + "The family must make them or buy them on market day."

## Open petitions: [{hid, crest, text, home}] ascending hid (home = the family's home building id, 0 = none).
static func petitions(sim) -> Array:
	var out: Array = []
	var c = cit(sim)
	if c == null:
		return out
	var hh = c.hh
	for hid in hh.ids():
		var p: String = hh.petition[hid]
		if p != "":
			out.append({"hid": hid, "crest": int(hh.crest[hid]), "text": p, "home": int(hh.home[hid])})
	return out

static func petition_of(sim, hid: int) -> String:
	var c = cit(sim)
	if c == null or not c.hh.is_alive(hid):
		return ""
	return String(c.hh.petition[hid])

## The newest decision line of a household ("" = none yet).
static func last_reason(sim, hid: int) -> String:
	var c = cit(sim)
	if c == null or not c.hh.is_alive(hid):
		return ""
	var r: PackedStringArray = c.hh.reasons[hid]
	return r[r.size() - 1] if r.size() > 0 else ""

static func members(sim, hid: int) -> PackedInt32Array:
	var c = cit(sim)
	if c == null or not c.hh.is_alive(hid):
		return PackedInt32Array()
	return c.hh.members[hid]

static func home_of(sim, hid: int) -> int:
	var c = cit(sim)
	if c == null or not c.hh.is_alive(hid):
		return 0
	return int(c.hh.home[hid])

## The last finished market day: {"day": d, "swaps": [{hid, crest, gave: [[r, n]...], got: [[r, n]...]}]}, largest
## first per side. {"day": 0} while none has finished (or one is still clearing). Called on change only.
static func market(sim) -> Dictionary:
	var c = cit(sim)
	if c == null:
		return {"day": 0, "swaps": []}
	var day: int = int(c.get("_mk_day"))
	var b = c.get("barter")
	if day <= 0 or int(c.get("_mk_state")) != 0 or b == null or int(b.get("_day")) != day:
		return {"day": 0, "swaps": []}
	var ids: PackedInt32Array = b.get("_ids")
	var d: PackedInt64Array = b.get("_d")
	var res: int = DC.RES
	var swaps: Array = []
	if d.size() < ids.size() * res:
		return {"day": day, "swaps": swaps}
	for i in ids.size():
		var hid: int = ids[i]
		if hid <= 0 or not c.hh.is_alive(hid):
			continue
		var gave: Array = []
		var got: Array = []
		for r in res:
			var v: int = d[i * res + r]
			if v > 0:
				got.append([r, v])
			elif v < 0:
				gave.append([r, -v])
		if gave.is_empty() and got.is_empty():
			continue
		gave.sort_custom(func(x, y): return x[1] > y[1] or (x[1] == y[1] and x[0] < y[0]))
		got.sort_custom(func(x, y): return x[1] > y[1] or (x[1] == y[1] and x[0] < y[0]))
		swaps.append({"hid": hid, "crest": int(c.hh.crest[hid]), "gave": gave, "got": got})
	return {"day": day, "swaps": swaps}

## A key that changes when a market day finishes (cheap; polled at 4 Hz).
static func market_key(sim) -> int:
	var c = cit(sim)
	if c == null:
		return 0
	return int(c.get("_mk_day")) * 4 + int(c.get("_mk_state"))

## Is the sim able to post bounties? (plan 3 `cit_bounty`; false until a phase 3 lane adds it.)
static func has_bounties(sim) -> bool:
	var c = cit(sim)
	return c != null and c.has_method("bounties")

## Lane v022-storage: stores with room for rent now, {bid: owner's crest (0 = the town's)} ({} with jobs off or
## none listed). The view hangs a "For rent" sign on each.
static func stores_for_rent(sim) -> Dictionary:
	var c = cit(sim)
	if c == null or not c.jobs_on or c.hh.stores == null:
		return {}
	var st = c.hh.stores
	var out := {}
	for b in st.stores():
		if st.for_rent(c, b):
			var o: int = st.owner_of(b)
			out[int(b)] = int(c.hh.crest[o]) if o > 0 and c.hh.is_alive(o) else 0
	return out

## A store's tooltip line while it has room for rent ("" otherwise): "For rent: 2 a day per 100 units, 120 free".
static func store_rent_line(sim, bid: int) -> String:
	var c = cit(sim)
	if c == null or not c.jobs_on or c.hh.stores == null or not c.hh.stores.for_rent(c, bid):
		return ""
	var st = c.hh.stores
	return "For rent: %d in goods a day per 100 units, %d free" % [st.rate_of(bid) / 10, st.free_of(c, bid)]
