extends RefCounted
## Read-only views of the citizens layer for the UI (lane cit-ui: the Government screen, the People screen and the
## public-works picker). Static functions only; NOTHING here changes sim state (no writes, no RNG, no commands): the
## screens change things only through `cit_*` command dicts on the sim queue. Every number is the live state.
## `sim` may be null or a world with citizens off: then on() is false and every read returns an empty value.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")   # lane panel-1222: crew_max, a building's places at its level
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
	var out := {"slots": int(c.gov.crew_slots), "pay": int(c.gov.crew_pay), "hired": c.crew_ids().size(),
		"max": DC.CREW_SLOTS_MAX, "places": int(c.crew_places()), "money": bool(c.crew_money())}
	out["leaving"] = maxi(0, int(out.hired) - int(out.places)) if bool(out.money) else 0
	if bool(out.money):
		# Lane v021-crewwage: after the charter the economy pays the crew the public wage from the treasury. jobs =
		# the running public buildings' staff (pub_staff_jobs); cls = [[workers, wage mills]] per work class (the
		# state's headcount at its public wage); bill = their sum (WAGE_PUBLIC a day, arrears aside); posts = the
		# public jobs on the rows (the crew x scale after a sunrise); fmt = the economy's money format.
		out["jobs"] = int(c.host.pub_staff_jobs())
		var col = my_colony(sim)
		var e = col.econ if col != null else null
		if e != null and e.chartered():
			var wd: Dictionary = e.gov.crew_wage_day()
			out["bill"] = int(wd.bill)
			out["posts"] = int(wd.posts)
			out["heads"] = int(wd.heads)
			out["treasury"] = int(wd.treasury)
			out["cls"] = wd.cls
			out["fmt"] = Callable(e.currency, "format")
	return out

## Lane v021-crewwage: the running public buildings the works crew staffs (host_colony.pub_staff_rows), ascending id:
## [{id, kind, name, staff, cap, want, set}]; want 0 = stopped (Fire staff). Empty with citizens off.
static func pub_staff(sim) -> Array:
	if not on(sim):
		return []
	return cit(sim).host.pub_staff_rows()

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
		d["home_name"] = Levels.name_of(hb)   # at its own level: "Brick townhouse"
		var o: Vector2i = mc.home
		d["home_dx"] = wrapi(int(hb.x) - o.x, -Defs.WORLD_W / 2, Defs.WORLD_W / 2)
		d["home_dy"] = int(hb.y) - o.y
	var owned := {}
	for bid in c.owned(hid):
		var b = mc.building(bid)
		if b != null:
			var k: String = Levels.name_of(b) + ("" if b.done else " (site)")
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
		w.job_name = Levels.name_of(jb)   # at its own level; where_text
		w.jid = int(jb.id)
		w.n = int(jb.workers)
		w.cap = Levels.crew_max(jb)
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
				w.to_name = Levels.name_of(tb)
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
		var to := String(w.get("to_name", _kname(String(w.get("to", "")))))
		if task == "build" and to != "":
			now = "building the %s" % to
		elif task == "haul" and to != "" and bool(w.get("to_site", false)):
			now = "fetching %s for the %s" % [res, to]
		elif task == "haul":
			now = "hauling %s" % res if to == "" else "hauling %s to the %s" % [res, to]
		elif task == "gather":
			now = "gathering %s" % res
	if job != "":
		var jt := "%s (%d/%d working)" % [String(w.get("job_name", _kname(job))), int(w.get("n", 0)), int(w.get("cap", 0))]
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
	var host = col.cit.host if col.cit != null else null
	for b in col.buildings:
		if b == null or not b.done or int(b.get("own", 0)) != 0 or b.has("eo"):   # (a company staffs its own)
			continue
		var cap := Levels.crew_max(b)
		if cap <= 0:
			continue
		# Lane v021-govfix: the same qualification test cit_set_post refuses with (jobs-on worlds), so the picker can
		# grey out a post the sim would refuse and say why, instead of offering it ("why" = the refusal's own words).
		var ok: bool = a == null or host == null or not bool(col.cit_jobs) or int(b.id) == here \
			or host._post_ok(aid, String(b.kind))
		out.buildings.append({"id": int(b.id), "kind": String(b.kind), "n": int(b.workers), "cap": cap,
			"full": int(b.workers) >= cap and int(b.id) != here, "here": int(b.id) == here,
			"ok": ok, "why": "" if ok else String(host.qual_why(String(b.kind)))})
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

# --- Wage jobs, schools, houses (lane v021-J4; jobs-on worlds only) -------------------------------------------------
# Every read below is empty / 0 / "" unless the citizens' jobs system is on (cit.jobs_on), so jobs-off screens never
# call into Skills / Jobs / Schools / Housing (they are null then) and look exactly as before.

## The jobs system is on in my colony (wage jobs, skills, schools, the house market).
static func jobs_on(sim) -> bool:
	if not on(sim):
		return false
	var c = cit(sim)
	return bool(c.jobs_on) and c.jobs != null and c.sk != null

## The HUD people chip (plan 8, QA F2), one walk over the agents: [people, working, at school, looking for work,
## home/kids]. At school: seated at a school or university (children and adults). Home/kids: children not at school,
## the hurt, and elders with no job. Working: everyone else on a job (hired, family work, gathering, building, the
## works crew). Looking for work: able adults with no job and no seat. The four parts always sum to people.
static func people_parts(sim) -> PackedInt32Array:
	var out := PackedInt32Array([0, 0, 0, 0, 0])
	if not jobs_on(sim):
		return out
	var col = my_colony(sim)
	var sc = col.cit.schools
	for a in col.agents:
		if a == null:
			continue
		out[0] += 1
		var job := int(a.get("job", 0))
		var ls := int(a.get("ls", 0))
		if job == DC.Job.STUDY or (sc != null and sc.seat_of(int(a.id)) > 0):
			out[2] += 1
		elif ls == 1 or bool(a.get("down", false)):
			out[4] += 1
		elif job != DC.Job.NONE or int(a.get("gov", 0)) == 1 and int(a.b) != 0:
			out[1] += 1
		elif ls == 0:
			out[3] += 1
		else:
			out[4] += 1
	return out

## What a kind's job asks for, in words: "School", "Crafting 40 or School", "Learning 40 and School", "" = anyone.
static func needs_text(kind: String) -> String:
	var q: Array = DC.qual_of_kind(kind)
	if q.size() < 4 or int(q[3]) == 0:
		return ""
	var parts: Array = []
	if int(q[1]) > 0:
		parts.append("%s %d" % [DC.SKILL_NAMES[int(q[0])], int(q[1])])
	var creds: Array = []
	for i in DC.CRED_NAMES.size():
		if int(q[2]) & (1 << i):
			creds.append(DC.CRED_NAMES[i])
	if not creds.is_empty():
		parts.append(" or ".join(creds) if int(q[2]) != DC.CRED_DEGREE else "a degree")
	return (" or " if int(q[3]) == DC.QM_OR else " and ").join(parts)

## One worker's tail on a building's staff row: "Farming 62 Skilled", then for a hire a second line with the wage
## ("6 meals/day") and ", on notice" while on notice (its own line: one line wraps mid-phrase in the 1280 panel).
## "" with jobs off.
static func staff_tail(sim, aid: int, kind: String) -> String:
	if not jobs_on(sim):
		return ""
	var c = cit(sim)
	var s := DC.skill_of_kind(kind)
	var lv: int = c.sk.level(aid, s)
	var t := "%s %d %s" % [DC.SKILL_NAMES[s], lv, DC.skill_label(lv)]
	var w := ""
	if c.jobs.employer(aid) > 0:
		w = "%d meals/day" % c.jobs.wage_of(aid)
	if c.jobs.on_notice(aid):
		w += (", " if w != "" else "") + "on notice"
	return t + ("\n" + w if w != "" else "")

## Hired staff of building bid (ascending ids; empty with jobs off).
static func hires_of(sim, bid: int) -> PackedInt32Array:
	if not jobs_on(sim):
		return PackedInt32Array()
	return cit(sim).jobs.hires_of(bid)

const NO_NEEDS_TEXT := "No training needed"   # lane v021-simfollow: as ui/bldg_crew.gd NO_NEEDS (was "Anyone can start")
## The open slot lines: "1 opening: 6 meals/day" and "Needs School" / "No training needed" under it ("" = no opening,
## or jobs off).
static func opening_text(sim, bid: int, kind: String) -> String:
	if not jobs_on(sim):
		return ""
	var j = cit(sim).jobs
	var i: int = j.opening_index(bid)
	if i < 0:
		return ""
	var need := needs_text(kind)
	return "1 opening: %d meals/day\n%s" % [int(j.op_wage[i]), ("Needs " + need) if need != "" else NO_NEEDS_TEXT]

## A school / university / clinic's own lines ("" for other kinds or jobs off): staff, pupils here, the town's totals
## (Schools.enrolled_counts) and, for a clinic, what it does now (Schools.clinic_heal_hp / clinic_save_pct).
static func school_text(sim, bid: int, kind: String) -> String:
	if not jobs_on(sim) or cit(sim).schools == null:
		return ""
	var sc = cit(sim).schools
	var staff: int = sc.staff_of(bid)
	match kind:
		"school":
			var e: PackedInt32Array = sc.enrolled_counts()
			return ("Teachers: %d (each takes 8 children or 4 adults)\nPupils here: %d, seats free: %d\n"
				+ "In town: %d children and %d adults at school") % [staff, sc.enrolled(bid), sc.free_units(bid), e[0], e[1]]
		"university":
			var e: PackedInt32Array = sc.enrolled_counts()
			return "Lecturers: %d (each takes 4 students)\nStudents here: %d, seats free: %d\nIn town: %d at university" \
				% [staff, sc.enrolled(bid), sc.free_units(bid), e[2]]
		"clinic":
			var hp: int = sc.clinic_heal_hp()
			if hp <= 0:
				return "Nurses: %d\nNo nurse at work yet: it heals nobody" % staff
			return "Nurses: %d\nThe hurt heal %d more a day; %d%% of deaths are saved\n(a doctor with Medicine doubles both)" \
				% [staff, hp, sc.clinic_save_pct()]
	return ""

## The house market lines of house bid ("" when it is not on the market registry, or jobs off): owner, tenant, and
## its sale price / daily rent while listed. Read-only (the owner family sets them).
static func house_text(sim, bid: int) -> String:
	var hs = _housing(sim)
	if hs == null or not hs.has_house(bid):
		return ""
	var c = cit(sim)
	var lines: Array = []
	var o: int = hs.owner_of(bid)
	var tn: int = hs.tenant_of(bid)
	lines.append("Owner: Family %d" % crest_of(c, o) if o > 0 else "Owner: none")
	if tn > 0:
		lines.append("Tenant: Family %d, rent %s a day" % [crest_of(c, tn), _goods(hs.rent_of(bid))])
	if hs.for_sale(bid):
		lines.append("For sale: %s" % _goods(hs.price_of(bid)))
	if hs.for_rent(bid) and tn <= 0:
		lines.append("For rent: %s a day" % _goods(hs.rent_of(bid)))
	if lines.size() == 1 and tn <= 0:
		lines.append("Not on the market")
	return "\n".join(lines)

## A house price or rent (value points, paid in food then other goods): "3,240 in goods", the arms market's
## pre-charter wording.
static func _goods(vp: int) -> String:
	var d := str(maxi(vp, 0))
	var out := ""
	for i in d.length():
		if i > 0 and (d.length() - i) % 3 == 0:
			out += ","
		out += d[i]
	return out + " in goods"

## [for sale, for rent] across the town's market houses (Vector2i.ZERO with jobs off or no market yet).
static func houses_listed(sim) -> Vector2i:
	var hs = _housing(sim)
	if hs == null:
		return Vector2i.ZERO
	var out := Vector2i.ZERO
	for b in hs.houses():
		out.x += int(hs.for_sale(b))
		out.y += int(hs.for_rent(b) and hs.tenant_of(b) <= 0)
	return out

## Lane v022-storage: a store's rent lines ("" when it is not on the storage registry, or jobs off): owner, space
## used / rented out / free, the daily rent per 100 units while it is for rent, and who rents room in it.
static func store_text(sim, bid: int) -> String:
	var st = _stores(sim)
	if st == null or not st.has_store(bid):
		return ""
	var c = cit(sim)
	var o: int = st.owner_of(bid)
	var lines: Array = []
	lines.append("Owner: Family %d" % crest_of(c, o) if o > 0 else "Owner: the town (rent goes to the public stockpile)")
	var lt: int = st.let_of(bid)
	lines.append("Space: %d of %d used · %d rented out · %d free" % [st.used_of(c, bid), st.cap_of(bid), lt,
		st.free_of(c, bid)])
	if st.listed(bid):
		lines.append("For rent: %s a day per 100 units" % _goods(st.rate_of(bid) / 10))
	else:
		lines.append("Not for rent")
	var rs: Array = []
	for l in st.leases_of(bid):
		rs.append("Family %d (%d units)" % [crest_of(c, int(l[0])), int(l[1])])
	if not rs.is_empty():
		lines.append("Renters: %s, paying %s a day" % [", ".join(rs), _goods(st.day_rent_of(bid))])
	return "\n".join(lines)

## [stores for rent with room, units rented out, rent paid a day (value points)] across the town (zeros with jobs off
## or no registry yet).
static func stores_listed(sim) -> Vector3i:
	var st = _stores(sim)
	if st == null:
		return Vector3i.ZERO
	var c = cit(sim)
	var out := Vector3i.ZERO
	for b in st.stores():
		out.x += int(st.for_rent(c, b))
		out.y += st.let_of(b)
	out.z = st.day_rent_total()
	return out

## "Storage: 2 for rent · 60 units rented · 3 in goods a day" (the line beside "Houses"; "" with jobs off).
static func storage_line(sim) -> String:
	if not jobs_on(sim):
		return ""
	var sl := stores_listed(sim)
	return "Storage: %d for rent · %d units rented · %s a day" % [sl.x, sl.y, _goods(sl.z)]

static func _stores(sim):
	if not jobs_on(sim):
		return null
	return cit(sim).hh.stores

static func _housing(sim):
	if not jobs_on(sim):
		return null
	return cit(sim).hh.housing

static func crest_of(c, hid: int) -> int:
	return int(c.hh.crest[hid]) if hid > 0 and c.hh.is_alive(hid) else 0

## One member's jobs line for the family card: "hired at the sawmill (6 meals/day), Crafting 41 Trained, School"
## / "at school: day 1 of 2" / "looking for work" ... "" with jobs off.
static func member_jobs(sim, a: Dictionary) -> String:
	if not jobs_on(sim) or a.is_empty():
		return ""
	var c = cit(sim)
	var aid := int(a.id)
	var mc = my_colony(sim)
	var parts: Array = []
	var seat: int = c.schools.seat_of(aid) if c.schools != null else 0
	var emp: int = c.jobs.employer(aid)
	if seat > 0:
		var sb = mc.building(seat)
		parts.append("at the %s: day %d of %d" % [Levels.name_of(sb).to_lower() if sb != null else "school",
			c.schools.days_done(aid), c.schools.days_need(c, aid)])
	elif emp > 0:
		var eb = mc.building(emp)
		var who := ""
		if eb != null and int(eb.get("own", 0)) > 0:
			who = " (Family %d's)" % crest_of(c, int(eb.own))
		parts.append("hired at the %s%s, %d meals/day%s" % [Levels.name_of(eb).to_lower() if eb != null else "?",
			who, c.jobs.wage_of(aid), ", on notice" if c.jobs.on_notice(aid) else ""])
	elif int(a.get("ls", 0)) == 0 and int(a.get("job", 0)) == DC.Job.NONE and not bool(a.get("down", false)):
		parts.append("looking for work")
	var top: int = c.sk.top_skill(aid)
	if seat > 0 or int(a.get("job", 0)) == DC.Job.STUDY:
		top = DC.SK_LEARN   # lane v021-simfollow: a pupil (seated, or Job.STUDY on the way) is Learning, not their best skill
	elif emp > 0 and mc.building(emp) != null:
		top = DC.skill_of_kind(String(mc.building(emp).kind))   # a hand's line names the skill their job uses
	if top >= 0:
		var lv: int = c.sk.level(aid, top)
		if lv > 0:
			parts.append("%s %d %s" % [DC.SKILL_NAMES[top], lv, DC.skill_label(lv)])
	var cr: int = c.sk.cred_of(aid)
	var creds: Array = []
	for i in DC.CRED_NAMES.size():
		if cr & (1 << i):
			creds.append(DC.CRED_NAMES[i])
	if not creds.is_empty():
		parts.append(" + ".join(creds))
	return ", ".join(parts)

## The People screen's jobs summary (one line, "" with jobs off): hires, openings, the going wage per skill and how
## many hold a certificate / degree.
static func jobs_summary(sim) -> String:
	if not jobs_on(sim):
		return ""
	var c = cit(sim)
	var j = c.jobs
	var hired := 0
	var schooled := 0
	var degreed := 0
	for a in my_colony(sim).agents:
		if a == null:
			continue
		var aid := int(a.id)
		hired += int(j.employer(aid) > 0)
		var cr: int = c.sk.cred_of(aid)
		schooled += int(cr & DC.CRED_SCHOOL != 0)
		degreed += int(cr & DC.CRED_DEGREE != 0)
	var wages: Array = []
	for s in mini(j.going.size(), DC.SKILL_NAMES.size()):
		if int(j.going[s]) > 0:
			wages.append("%s %d" % [DC.SKILL_NAMES[s], int(j.going[s])])
	var t := "%d hired, %d opening%s. %d with School, %d with a degree." % [hired, j.op_bid.size(),
		"" if j.op_bid.size() == 1 else "s", schooled, degreed]
	var hl := houses_listed(sim)
	t += "   Houses: %d for sale · %d for rent" % [hl.x, hl.y]
	t += "   " + storage_line(sim)   # lane v022-storage: storage rent beside house rent
	if not wages.is_empty():
		t += "\nGoing wage (meals/day): " + ", ".join(wages)
	return t

## Lane v021-J4: the family card's Work row, one line per member with something to show ("" with jobs off):
## "Adult: hired at the sawmill (Family 4's), 6 meals/day, Farming 62 Skilled, School" / "Child: at the school: day 2 of 4".
const STAGE_WORDS := ["Adult", "Child", "Elder"]
static func family_work(sim, hid: int) -> String:
	if not jobs_on(sim):
		return ""
	var c = cit(sim)
	if not c.hh.is_alive(hid):
		return ""
	var mc = my_colony(sim)
	var lines: Array = []
	for aid in c.hh.members[hid]:
		var a = mc.agent(int(aid))
		if a == null:
			continue
		var t := member_jobs(sim, a)
		if t != "":
			lines.append("%s: %s" % [STAGE_WORDS[clampi(int(a.get("ls", 0)), 0, 2)], t])
	return "\n".join(lines)

## Lane v021-J4: how the family holds its home, for the front of the card's Home row ("" with no housing market):
## "Rents from Family 3 (4 a day)" / "Owns it" / "Owns it, for sale". Its spare houses go on the Owns row
## (houses_note), so the Home row stays one line at 1280.
static func home_tenure(sim, hid: int) -> String:
	var hs = _housing(sim)
	if hs == null:
		return ""
	var c = cit(sim)
	if not c.hh.is_alive(hid):
		return ""
	var rb: int = hs.rented_by(hid)
	if rb > 0:
		var o: int = hs.owner_of(rb)
		return "Rents from %s (%d a day)" % [("Family %d" % crest_of(c, o)) if o > 0 else "the market", hs.rent_of(rb)]
	var home: int = int(c.hh.home[hid])
	var t := ""
	if home > 0:
		t = "Owns it"
		if hs.has_house(home) and hs.owner_of(home) == hid and hs.for_sale(home):
			t += ", for sale"
	return t

## Lane v021-J4: the family's spare houses on the market, for the end of the card's Owns row ("" with none):
## " (houses: 1 for sale, 1 let to Family 2)". Their own home is not one of them.
static func houses_note(sim, hid: int) -> String:
	var hs = _housing(sim)
	if hs == null:
		return ""
	var c = cit(sim)
	if not c.hh.is_alive(hid):
		return ""
	var home: int = int(c.hh.home[hid])
	var sale := 0
	var free := 0
	var idle := 0
	var lets: Array = []
	for i in hs.bid.size():
		if int(hs.owner[i]) != hid or int(hs.bid[i]) == home:
			continue
		if int(hs.tenant[i]) > 0:
			lets.append("1 let to Family %d" % crest_of(c, int(hs.tenant[i])))
		elif int(hs.mode[i]) == 1:                     # housing.gd Mode.SALE
			sale += 1
		elif int(hs.mode[i]) == 2:                     # Mode.RENT
			free += 1
		else:
			idle += 1
	var parts: Array = []
	if sale > 0:
		parts.append("%d for sale" % sale)
	if free > 0:
		parts.append("%d for rent" % free)
	parts.append_array(lets)
	if idle > 0:
		parts.append("%d empty" % idle)
	return (" (houses: %s)" % ", ".join(parts)) if not parts.is_empty() else ""
