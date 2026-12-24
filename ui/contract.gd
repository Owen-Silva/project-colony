extends RefCounted
## The UI's view of the stage-2 sim contract: the hero's pack, the building catalog, cost text and
## the exact command dictionaries (same shapes as sim/commands.gd; kept here so screens build them
## in one place). Resource ids in commands are Defs.RES_IDS ("cut_stone").

const Defs = preload("res://sim/defs.gd")

const STORAGE_KINDS := ["storage", "warehouse", "crate"]
const CHEATS := ["time_set", "weather", "give", "tp", "spawn", "difficulty", "speed"]

# --- Me: whose colony and hero the UI shows (net/MP_CONTRACT.md sections 2 and 7) -------------------------------
## One source with game/me_view.gd (main.me): MY pid is the live session's `net.my_pid`, else 0. Single player and a
## world with one player read exactly today's compat fields. Hero values of pid 0 read the compat fields (players[0]
## .hero may lag them between steps); any other pid reads sim.players[pid].hero. Read-only: never write through here.

const Player = preload("res://sim/player.gd")
const Session = preload("res://net/session.gd")
const MeView = preload("res://game/me_view.gd")

static var _net: WeakRef = null   # the live session (net/session.gd), bound by the title once main creates it
static var me_override := -1      # tests and shot tools only: force MY pid without a session (-1 = off)

## Multiplayer shown in this build (the --no-mp kill switch). Every UI read of the gate goes through here.
static func mp_on() -> bool:
	return Session.mp_enabled()

static func bind_net(net) -> void:
	_net = weakref(net) if net != null else null

static func unbind_net() -> void:
	_net = null

## The live session node, or null (single player, or the session ended and was freed).
static func session():
	if _net == null:
		return null
	var n = _net.get_ref()
	if n == null or not is_instance_valid(n):
		_net = null
		return null
	return n

## MY pid with no sim at hand: net.my_pid while a session is live (client before its welcome: 0), else 0.
static func me_pid() -> int:
	if me_override >= 0:
		return me_override
	var n = session()
	return maxi(int(n.my_pid), 0) if n != null else 0

## MY pid in this sim: 0 when the sim is null or the pid is out of range.
static func me(sim) -> int:
	var p := me_pid()
	if p == 0 or sim == null or not ("players" in sim) or p >= sim.players.size():
		return 0
	return p

static func is_mp(sim) -> bool:
	return sim != null and "players" in sim and sim.players.size() > 1

## Single player counts as the host (cheats, kick and ban are the host's only).
static func is_host() -> bool:
	var n = session()
	return n == null or String(n.role) != "client"

static func player(sim):
	return sim.players[me(sim)] if sim != null and "players" in sim and not sim.players.is_empty() else null

static func colony(sim):
	return sim.colony if me(sim) == 0 else sim.players[me(sim)].colony

## The one line a screen about "my colony" shows a player who has none on this world (its buttons are hidden).
const NO_COLONY := "You have no colony on this world yet"

static func has_colony(sim) -> bool:
	return sim != null and colony(sim) != null

## The tile column my clock runs on: my colony's home, or where my hero stands when I have no colony.
static func clock_x(sim) -> int:
	var c = colony(sim)
	return int(c.home.x) if c != null else hero_tile(sim).x

static func explore(sim):
	return sim.explore if me(sim) == 0 else sim.players[me(sim)].explore

static func orders(sim):
	return sim.orders if me(sim) == 0 else sim.players[me(sim)].orders

static func trade(sim):
	return sim.trade if me(sim) == 0 else sim.players[me(sim)].trade

## Lane ui-words: how a civilization is named on every screen: its name once I have met it (players' colonies always),
## "A distant nation" before that. `tr` = the trade state that knows whom I met (default: mine).
const FAR_NATION := "A distant nation"
static func civ_title(sim, cid: int, tr = null) -> String:
	if tr == null:
		tr = trade(sim)
	if _unmet(sim, cid, tr):
		return FAR_NATION
	return tr.civ_name(sim, cid)

static func _unmet(sim, cid: int, tr) -> bool:
	return sim.civs != null and sim.civs.civs.has(cid) and (tr == null or not tr.is_met(cid))   # no trade desk (no colony) = nobody met

## A sentence from the sim with every civilization I have not met called "a distant nation" (whole names only, the
## longest name first, so a met name that contains an unmet one stays whole).
static func hide_unmet(sim, text: String, tr = null) -> String:
	if sim.civs == null or text == "":
		return text
	if tr == null:
		tr = trade(sim)
	var names: Array = []
	var any := false
	for cid in sim.civs.civs:
		var nm := String(sim.civs.civs[cid].name)
		if nm != "" and text.contains(nm):
			names.append([nm, _unmet(sim, int(cid), tr)])
			any = any or names.back()[1]
	if not any:
		return text
	names.sort_custom(func(a, b): return a[0].length() > b[0].length() or (a[0].length() == b[0].length() and a[0] < b[0]))
	var out := ""
	var i := 0
	while i < text.length():
		var hit = null
		if i == 0 or not _word_char(text[i - 1]):
			for n in names:
				var q: int = i + String(n[0]).length()
				if text.substr(i, q - i) == n[0] and (q >= text.length() or not _word_char(text[q])):
					hit = n
					break
		if hit == null:
			out += text[i]
			i += 1
			continue
		out += String(hit[0]) if not hit[1] else (FAR_NATION if out == "" else FAR_NATION.to_lower())
		i += String(hit[0]).length()
	return out

static func _word_char(ch: String) -> bool:
	return ch.to_lower() != ch.to_upper() or ch.is_valid_int()

static func families(sim):
	return sim.families if me(sim) == 0 else sim.players[me(sim)].families

static func color(sim) -> Color:
	var p = player(sim)
	var c := int(p.color) if p != null else 0
	return Player.COLORS[posmod(c, Player.COLORS.size())]

## Hard mode: MY colony is lost (was sim.game_over).
static func defeated(sim) -> bool:
	if sim == null:
		return false
	return bool(sim.game_over) if me(sim) == 0 else bool(sim.players[me(sim)].defeated)

## MY hero's field: pid 0 reads the compat field (`sim.hero_hp`), else `players[me].hero.<short>` ("hp").
static func hero_val(sim, compat: String, short: String):
	return sim.get(compat) if me(sim) == 0 else sim.players[me(sim)].hero.get(short)

static func hero_hp(sim) -> int:
	return int(hero_val(sim, "hero_hp", "hp"))

static func hero_cold(sim) -> int:
	return int(hero_val(sim, "hero_cold", "cold"))

static func hero_down(sim) -> int:
	return int(hero_val(sim, "hero_down", "down"))

static func hero_tile(sim) -> Vector2i:
	if MeView.eye.x >= 0:
		return MeView.eye   # SPACE: my hero is on another planet: here is where I look
	return sim.hero_tile() if me(sim) == 0 else sim.hero_tile_for(me(sim))

## Event i is mine to toast: its recipient is everyone (-1) or me (contract section 2 "Events").
static func event_is_mine(sim, i: int) -> bool:
	if sim == null or not ("event_to" in sim) or i < 0 or i >= sim.event_to.size():
		return true
	var to := int(sim.event_to[i])
	return to == -1 or to == me(sim)

## Every placeable building: Array of {id, name, category, cost: {res_id: n}, size, desc} (Defs.catalog()).
static func catalog() -> Array:
	return Defs.catalog()

static var _entries := {}   # id -> catalog_all() entry, built once (the catalog is static data); read-only

## Any build-menu entry by id (stage 1-2, stage 3 or the road; catalog_all()), falling back to the wage-jobs
## kinds (Defs.catalog_jobs(): School, University, Clinic, which the build dock lists only in a jobs-on world);
## {} if unknown. Shared dict: read it, never write it.
static func entry(id: String) -> Dictionary:
	if _entries.is_empty():
		for e in catalog_all():
			_entries[String(e.get("id", ""))] = e
		for e in Defs.catalog_jobs():
			var k := String(e.get("id", ""))
			if not _entries.has(k):
				_entries[k] = e
		for e in catalog_defence() + catalog_modern() + Defs.catalog_town_plants() + catalog_bridges() + catalog_transport():   # lane v021-simp-build: the picker's Defence group + workshops
			var k := String(e.get("id", ""))
			if not _entries.has(k):
				_entries[k] = e
	return _entries.get(id, {})

## True for every kind the hand can hold: stage 1-2, stage 3, the road and the wage-jobs kinds (Defs.BUILD_ORDER_JOBS).
static func is_buildable(id: String) -> bool:
	return id != "" and (Defs.BUILD_ORDER.has(id) or Defs.BUILD_ORDER_S3.has(id) or Defs.BUILD_ORDER_JOBS.has(id)
		or Defs.BUILD_ORDER_MODERN.has(id) or id == ROAD or Defs.is_transport_kind(id)   # v0.2.3: dock, harbour, airport
		or Defs.BUILDINGS_OUTPOST.has(id) or Defs.BUILDINGS_SPACE.has(id) or Defs.is_town_plant(id))   # v0.2.3 outposts UI; SPACE pad, town plants

# --- Stage 3 (lane s3b): stage 3 kinds + the road tool in the build menu ----------------------
const Tech = preload("res://sim/tech.gd")
const ROAD := "road"   # hotbar/catalog pseudo-item: lays road tiles (Commands.road), not a building

## Every entry the build menu can show: catalog() + Defs.catalog_s3() (with "tech" = unlocking node id,
## "" = always) + the road ({"road": true, "tech": node with rule "roads"}). Locked ones are listed too.
static func catalog_all() -> Array:
	var out := catalog()
	out.append_array(Defs.catalog_s3())
	out.append({"id": ROAD, "name": "Road", "category": "Industry", "cost": {"stone": Defs.ROAD_COST},
		"size": Vector2i(1, 1), "tech": _rule_node("roads"), "road": true,
		"desc": "Paved tiles: everyone walks faster on them. 1 stone a tile (cut stone when out), refunded when removed."})
	return out

## The tech node `id` still needs in MY colony ("" = unlocked, or not a stage 3 item).
static func unlock_node(sim, id: String) -> String:
	var tech = _tech_of(sim)   # MY colony's research: sim.colony is always player 0's
	if id == ROAD:
		return "" if tech != null and tech.rule_unlocked("roads") else _rule_node("roads")
	if not Defs.is_s3_kind(id) and not Defs.is_modern_kind(id) and not Defs.BUILDINGS_ARMY.has(id) \
			and not Defs.is_bridge(id) and not Defs.BUILDINGS_OUTPOST.has(id) \
			and not Defs.BUILDINGS_SPACE.has(id) and not Defs.is_town_plant(id):   # v0.2.3: the outpost locks too; SPACE: the launch pad, the town plants
		return ""
	if tech != null and tech.kind_unlocked(id):
		return ""
	return String(Defs.bdef(id).get("tech", ""))

static func is_unlocked(sim, id: String) -> bool:
	return unlock_node(sim, id) == ""

## Lane simp-a (simplicity review item 2): a tech whose name doesn't say why a building needs it gets a plain reason
## (the Dock is behind a boat tech; Owen 12-16: the Outpost is behind Logistics, whose name doesn't say "far camps").
## Other locks keep "Research X first". Logistics locks no other building (its node's kinds is empty).
const TECH_WHY := {"boatbuilding": "it lets you travel to other coasts",
	"logistics": "porters carry goods home from far camps"}

## The lock line for a kind behind tech node `node` (shown name `nm`): "Research Smelting first", or the plain reason.
static func lock_line(node: String, nm: String) -> String:
	if TECH_WHY.has(node):
		return "Needs the %s tech: %s" % [nm, TECH_WHY[node]]
	return "Research %s first" % nm

## The name on tech card `node` in the Research window, whichever list the card is in (lane ui-words: a list that was
## not searched showed the raw id, "Research Radar Aa first").
static func tech_name(node: String) -> String:
	for d in Tech.NODES + Tech.JOBS_NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES + Tech.SPACE_NODES + Tech.LEVELS_NODES:
		if String(d.id) == node:
			return String(d.name)
	return node.capitalize()

## "Research Smelting first" (or lock_line's plain reason) for a locked item, else "".
static func locked_text(sim, id: String) -> String:
	if Defs.is_transport_kind(id):
		return transport_locked_text(sim, id)
	var n := unlock_node(sim, id)
	if n == "":
		return ""
	for d in Tech.TRANSPORT_NODES:   # v0.2.3: a row whose tech is a transport node
		if d.id == n:
			return lock_line(n, d.name)
	for d in Tech.NODES + Tech.NAVY_NODES + Tech.SPACE_NODES + Tech.LEVELS_NODES:   # v0.2.10: the coastal gun, AA gun and radar post wait for a navy node
		if d.id == n:
			return lock_line(n, d.name)
	return lock_line(n, n)

# --- Lane v021-simp-build: defences and the v0.2.1 workshops in the Build picker ---------------------------
## The Build dock and the E picker show a "Defence" group: the Army -> Defences list (Defs.catalog_army(): walls,
## gates, towers, the spike trap, the barracks) and the armoury's landmine. Those are never held in the hand: a pick
## goes to the army placement tool (main._army_ui_place -> ui/map_overlays.gd start_place), so they go out as the
## very same commands Army -> Defences -> Place sends (wall / trap / place / mine). The v0.2.1 workshops
## (Defs.catalog_modern()) are ordinary held buildings (Commands.place, like any stage 3 kind): the arms workshops
## (category "Military") join the Defence group, the material works their own category (Industry). A workshop row
## shows from its era on: once its tech node is researched or can be researched now (modern_shown).
const DEFENCE := "Defence"
const LANDMINE := "landmine"     # == ui/map_overlays.gd MINE: placed from the armoury, no build cost

## v0.2.10 (lane hot-navy): the coast and air defences. The rules knew them but Defs.CATALOG_ORDER_ARMY does not list
## them, so no menu offered them and a player could never build one. Lane ui-words: the AT gun had the same gap. Lane
## ui-left: so had the concrete wall, the bunker and the MG nest (upgrades of a stone wall, a tower and a gun turret
## until now; the sim always took them as new pieces too, once Fortification is researched).
const NAVY_DEFENCES := ["concrete_wall", "bunker", "mg_nest", "at_gun", "coastal_gun", "aa_gun", "radar_post"]

static func catalog_navy_defences() -> Array:
	var out: Array = []
	for kind in NAVY_DEFENCES:
		var d: Dictionary = Defs.BUILDINGS_ARMY[kind]
		var cost := {}
		for r in mini(Defs.RES_COUNT, (d.cost as Array).size()):
			if int(d.cost[r]) > 0:
				cost[Defs.RES_IDS[r]] = int(d.cost[r])
		out.append({"id": kind, "name": d.name, "category": DEFENCE, "cost": cost, "size": d.size, "desc": d.desc,
			"tech": String(d.tech), "piece": d.piece})
	return out

static func catalog_defence() -> Array:
	var out: Array = []
	for e in Defs.catalog_army() + catalog_navy_defences():
		var d: Dictionary = e.duplicate()
		d["category"] = DEFENCE
		d["defence"] = true
		out.append(d)
	out.append({"id": LANDMINE, "name": "Landmine", "category": DEFENCE, "cost": {}, "size": Vector2i(1, 1),
		"tech": "", "defence": true, "desc": "Hidden from enemies until it goes off. One mine per tile, taken from the armoury."})
	return out

## Defs.catalog_modern() with the picker's group: arms workshops and the vehicle depot (Military) under Defence.
static func catalog_modern() -> Array:
	var out: Array = []
	for e in Defs.catalog_modern():
		var d: Dictionary = e.duplicate()
		if String(d.get("category", "")) == "Military":
			d["category"] = DEFENCE
		out.append(d)
	return out

## The list the Build dock and E's picker show, in order: catalog_all(), the material works (Industry), then the
## Defence group (walls, gates, towers, trap, barracks, the arms workshops and vehicle depot, the landmine).
static func picker_catalog() -> Array:
	var out := catalog_all()
	var defence: Array = catalog_defence()
	var at := defence.size() - 1                 # arms workshops after the barracks, before the landmine
	for e in catalog_modern():
		if String(e.category) == DEFENCE:
			defence.insert(at, e)
			at += 1
		else:
			out.append(e)
	out.append_array(Defs.catalog_town_plants())   # Industry, after the material works
	out.append_array(catalog_bridges())
	out.append_array(defence)
	return out

## v0.2.2: the three bridges, a "Transport" group in the Build dock and the E picker. Like the Defence group they are
## never held: a pick starts the bridge tool (ui/map_overlays.gd start_place: drag bank to bank, Commands.bridge).
## "cost" is per deck tile; the tool's label shows the whole price of a drag.
const TRANSPORT := "Transport"

static func catalog_bridges() -> Array:
	var out: Array = []
	for kind in Defs.BRIDGE_KINDS:
		var d: Dictionary = Defs.BUILDINGS_BRIDGE[kind]
		var cost := {}
		for r in mini(Defs.RES_COUNT, d.cost.size()):
			if int(d.cost[r]) > 0:
				cost[Defs.RES_IDS[r]] = int(d.cost[r])
		out.append({"id": kind, "name": d.name, "category": TRANSPORT, "cost": cost, "size": Vector2i(1, 1),
			"tech": String(d.tech), "bridge": true, "per_tile": true,
			"desc": "%s Spans up to %d tiles of water; the price is per tile. Drag from one bank to the other." % [d.desc, int(d.span)]})
	return out

## v0.2.3 (lane v023-j1): the ports (dock, harbour, airport) in the Build dock's Transport group, after the bridges.
## Held in the hand like any building (Commands.place); placement refusals come from Colony.placement_error
## (transport_site) through the usual ghost tip and toast. Not in picker_catalog: the E picker keeps its fit.
static func catalog_transport() -> Array:
	var out: Array = []
	var rows: Dictionary = Defs.transport_rows()
	for kind in ["dock", "harbour", "airport"]:
		if not rows.has(kind):
			continue
		var d: Dictionary = rows[kind]
		var cost := {}
		for r in mini(Defs.RES_COUNT, (d.cost as Array).size()):
			if int(d.cost[r]) > 0:
				cost[Defs.RES_IDS[r]] = int(d.cost[r])
		out.append({"id": kind, "name": d.name, "category": TRANSPORT, "cost": cost, "size": d.size,
			"tech": String(d.tech), "transport": true, "desc": d.desc})
	if Defs.BUILDINGS_OUTPOST.has("outpost"):   # v0.2.3 outposts UI: held like any building; its claim ring follows the ghost
		var o: Dictionary = Defs.BUILDINGS_OUTPOST["outpost"]
		var oc := {}
		for r in mini(Defs.RES_COUNT, (o.cost as Array).size()):
			if int(o.cost[r]) > 0:
				oc[Defs.RES_IDS[r]] = int(o.cost[r])
		out.append({"id": "outpost", "name": o.name, "category": TRANSPORT, "cost": oc, "size": o.size,
			"tech": String(o.tech), "desc": "%s Claims the land within %d tiles of it." % [o.desc, Defs.OUTPOST_R]})
	for k in Defs.BUILDINGS_SPACE:   # SPACE: the launch pad, held like any building
		var p: Dictionary = Defs.BUILDINGS_SPACE[k]
		var pc := {}
		for r in Defs.RES_COUNT:
			if int(p.cost[r]) > 0:
				pc[Defs.RES_IDS[r]] = int(p.cost[r])
		out.append({"id": k, "name": p.name, "category": TRANSPORT, "cost": pc, "size": p.size,
			"tech": String(p.tech), "transport": true, "desc": p.desc})
	return out

static func _transport_node(id: String) -> Dictionary:
	var n := String(Defs.transport_rows().get(id, {}).get("tech", ""))
	for d in Tech.TRANSPORT_NODES:
		if d.id == n:
			return d
	return {}

static func _tech_of(sim):
	var col = colony(sim) if sim != null else null
	return col.tech if col != null and ("tech" in col) else null

## "Needs the Boatbuilding tech: ..." (lock_line) for a port whose node is not researched yet, else "".
static func transport_locked_text(sim, id: String) -> String:
	var tech = _tech_of(sim)
	if tech != null and tech.kind_unlocked(id):
		return ""
	var d := _transport_node(id)
	return lock_line(String(d.get("id", "")), String(d.get("name", d.get("id", "?"))))

## A port row shows from its stage on: its node is researched or can be researched now (every prerequisite done).
static func transport_shown(sim, id: String) -> bool:
	var tech = _tech_of(sim)
	if tech == null:
		return false
	var n := String(Defs.transport_rows().get(id, Defs.BUILDINGS_SPACE.get(id, {})).get("tech", ""))
	return n == "" or tech.kind_unlocked(id) or tech.available(n)

## True for a Defence-group kind placed with the army tool (not held): a Defs.BUILDINGS_ARMY kind or the landmine.
static func is_defence(id: String) -> bool:
	return id == LANDMINE or Defs.BUILDINGS_ARMY.has(id) or Defs.is_bridge(id)   # v0.2.2: bridges use the same tool

## True if workshop `id` (a Defs.BUILDINGS_MODERN kind) belongs in the picker now: its tech node is researched or
## researchable (every prerequisite done). A town plant shows once the town may build it. Other kinds: always true.
static func modern_shown(sim, id: String) -> bool:
	if Defs.TOWN_MAKERS.has(id):                 # a company's first: shown while the town may build its own
		var mc = colony(sim) if sim != null else null
		if mc == null or not ("works_ask" in mc) or mc.works_refused(id) != "":
			return false
	if Defs.is_town_plant(id):
		return is_unlocked(sim, id)
	if not Defs.is_modern_kind(id):
		return true
	var col = colony(sim) if sim != null else null
	var tech = col.tech if col != null and ("tech" in col) else null
	if tech == null:
		return false
	var n := String(Defs.BUILDINGS_MODERN[id].get("tech", ""))
	return n == "" or tech.unlocked(n) or tech.available(n)

## Landmines in MY armoury (0 without one).
static func mines_in_armoury(sim) -> int:
	var col = colony(sim) if sim != null else null
	var ar = _CA.arms_of(col) if col != null else null
	return int(ar.total(_Arms.Arms.LANDMINE)) if ar != null else 0

## A Defence row's extra block ("" = none): the landmine needs mines in the armoury first.
static func defence_block(sim, id: String) -> String:
	if id == LANDMINE and mines_in_armoury(sim) <= 0:
		return "Order landmines in the Arms tab first"
	return ""

const _CA = preload("res://sim/colony_army.gd")
const _Arms = preload("res://sim/army/arms.gd")

static func _rule_node(rule: String) -> String:
	for d in Tech.NODES:
		if d.rule == rule:
			return d.id
	return ""

## "12 planks", "1 plank": n of good r (a Defs.Res index) as every price and load says it (Defs.amount).
static func amount(n: int, r: int) -> String:
	return Defs.amount(n, r)

## "15 logs, 4 stone" from a cost given as {res_id: n} (catalog) or a per-resource Array (Defs.BUILDINGS).
static func cost_text(cost) -> String:
	var parts: Array = []
	if cost is Dictionary:
		for k in cost:
			var r := Defs.res_index(k)
			if int(cost[k]) > 0:
				parts.append(amount(int(cost[k]), r) if r >= 0 else "%d %s" % [int(cost[k]), str(k)])
	elif cost is Array:
		for r in mini(cost.size(), Defs.RES_COUNT):
			if int(cost[r]) > 0:
				parts.append(amount(int(cost[r]), r))
	return "free" if parts.is_empty() else ", ".join(parts)

## A span of ticks in the game's own time, never less than what is left: "14 game hours", "1 day", "3 days",
## "1 day 6 hours". Every line about time left says it with this (pacts, offers, deals, wars), so a game span never
## reads like the real "1 min ago" beside it.
static func game_span(ticks: int) -> String:
	var h := maxi(1, ceili(float(ticks) * 24.0 / float(Defs.DAY_TICKS)))
	if h < 24:
		return "1 game hour" if h == 1 else "%d game hours" % h
	var out := "1 day" if h / 24 == 1 else "%d days" % (h / 24)
	if h % 24 > 0 and h < 240:
		out += " 1 hour" if h % 24 == 1 else " %d hours" % (h % 24)
	return out

# --- The hero's pack (Hero carrying; sim.pack is keyed by Defs.RES_IDS) --------------------

static func has_pack(sim) -> bool:
	return sim != null and "pack" in sim

static func pack(sim) -> Dictionary:
	if not has_pack(sim):
		return {}
	return sim.pack if me(sim) == 0 else sim.players[me(sim)].hero.pack

static func pack_total(sim) -> int:
	if not has_pack(sim):
		return 0
	return int(sim.pack_total()) if me(sim) == 0 else int(sim.pack_total_for(me(sim)))

static func pack_limit(sim) -> int:
	if not has_pack(sim):
		return 0
	return int(sim.pack_limit()) if me(sim) == 0 else int(sim.pack_limit_for(me(sim)))

## Amount of a resource in the pack; res = id ("cut_stone"), display name or index.
static func pack_amount(sim, res) -> int:
	var r := Defs.res_index(res)
	if not has_pack(sim) or r < 0:
		return 0
	return int(pack(sim).get(Defs.RES_IDS[r], 0))   # MY pack (sim.pack when me == 0)

static func is_storage(sim, id: int) -> bool:
	if sim == null or id == 0:
		return false
	var c = colony(sim)
	var b = c.building(id) if c != null else null
	return b != null and STORAGE_KINDS.has(String(b.kind)) and bool(b.get("done", true))

# --- Command dictionaries (exact shapes, as sim/commands.gd) --------------------------------

## res "" = everything in the pack (n ignored); n -1 = all of that resource. res = a Defs.RES_IDS id.
static func pack_deposit(tick: int, storage_id: int, res: String = "", n: int = -1) -> Dictionary:
	return {"type": "pack_deposit", "tick": tick, "storage_id": storage_id, "res": res, "n": n}

## n -1 = as much as fits.
static func pack_withdraw(tick: int, storage_id: int, res: String, n: int) -> Dictionary:
	return {"type": "pack_withdraw", "tick": tick, "storage_id": storage_id, "res": res, "n": n}

static func deconstruct(tick: int, id: int) -> Dictionary:
	return {"type": "deconstruct", "tick": tick, "id": id}

static func cheat(tick: int, name: String, args: Array) -> Dictionary:
	return {"type": "cheat", "tick": tick, "name": name, "args": args}
