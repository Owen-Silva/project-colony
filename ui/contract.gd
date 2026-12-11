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

static func explore(sim):
	return sim.explore if me(sim) == 0 else sim.players[me(sim)].explore

static func orders(sim):
	return sim.orders if me(sim) == 0 else sim.players[me(sim)].orders

static func trade(sim):
	return sim.trade if me(sim) == 0 else sim.players[me(sim)].trade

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
	return _entries.get(id, {})

## True for every kind the hand can hold: stage 1-2, stage 3, the road and the wage-jobs kinds (Defs.BUILD_ORDER_JOBS).
static func is_buildable(id: String) -> bool:
	return id != "" and (Defs.BUILD_ORDER.has(id) or Defs.BUILD_ORDER_S3.has(id) or Defs.BUILD_ORDER_JOBS.has(id)
		or id == ROAD)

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

## The tech node `id` still needs ("" = unlocked, or not a stage 3 item).
static func unlock_node(sim, id: String) -> String:
	var tech = sim.colony.tech if sim != null and sim.colony != null else null
	if id == ROAD:
		return "" if tech != null and tech.rule_unlocked("roads") else _rule_node("roads")
	if not Defs.is_s3_kind(id):
		return ""
	if tech != null and tech.kind_unlocked(id):
		return ""
	return String(Defs.bdef(id).get("tech", ""))

static func is_unlocked(sim, id: String) -> bool:
	return unlock_node(sim, id) == ""

## "Research Smelting first" for a locked item, else "".
static func locked_text(sim, id: String) -> String:
	var n := unlock_node(sim, id)
	if n == "":
		return ""
	for d in Tech.NODES:
		if d.id == n:
			return "Research %s first" % d.name
	return "Research %s first" % n

static func _rule_node(rule: String) -> String:
	for d in Tech.NODES:
		if d.rule == rule:
			return d.id
	return ""

## "15 logs, 4 stone" from a cost given as {res_id: n} (catalog) or a per-resource Array (Defs.BUILDINGS).
static func cost_text(cost) -> String:
	var parts: Array = []
	if cost is Dictionary:
		for k in cost:
			var r := Defs.res_index(k)
			if int(cost[k]) > 0:
				parts.append("%d %s" % [int(cost[k]), Defs.RES_NAMES[r] if r >= 0 else str(k)])
	elif cost is Array:
		for r in mini(cost.size(), Defs.RES_COUNT):
			if int(cost[r]) > 0:
				parts.append("%d %s" % [int(cost[r]), Defs.RES_NAMES[r]])
	return "free" if parts.is_empty() else ", ".join(parts)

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
	var b = colony(sim).building(id)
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
