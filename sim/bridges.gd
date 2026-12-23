extends RefCounted
## v0.2.2 bridges (lane v022-bridges). A bridge is one building spanning the water tiles strictly between two banks
## in a straight row or column (b.w x b.h = the span, "ax" 0 = east-west, 1 = north-south). Three kinds (Defs
## .BUILDINGS_BRIDGE): a wooden footbridge (level 1), a stone bridge (level 2, carts and wheels), a steel road bridge
## (level 3, motor vehicles); upgraded in place.
##
## Life cycle:
## - site: the span is in world.blocked like any footprint (it is water: nobody walks there anyway); builders work
##   from the bank ends (Colony._ring_goals). Cost and build time are per tile x span, on the building ("cost",
##   "bt": Defs.cost_of / build_of).
## - done: the deck tiles become GRAVEL terrain (passable: every pathfinder, the hero, the army and the courier read
##   terrain, so they all cross at no extra cost) and leave world.blocked; world.decks (derived, never saved: the
##   terrain diff is) maps each deck tile to the bridge's level. The renderer draws a deck tile as water and the
##   bridge sprite over it. Decks count as road for walking speed.
## - upgrade: the bridge becomes a site of the next kind ("was" = the old kind); the deck stays open at the old
##   level until it is done.
## - removed (deconstructed, cancelled upgrade's old bridge, broken by an army): the deck turns back into water at
##   once; colonists on it step off to the nearer bank (every colony: world.fell, Bridges.rescue); the hero and
##   soldiers on it fall in and follow the usual swim rules; paths re-plan by themselves (Colony._move).
## Sim-only: never touches nodes.

const Defs = preload("res://sim/defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Outposts = preload("res://sim/outposts.gd")   # v0.2.3: bridges may span water on an own outpost claim
const T = Defs.Terrain

const DECK := T.GRAVEL

## The tiles of a straight drag from (x, y) to (x2, y2) along its longer axis (the other coordinate stays the
## start's), both ends included, x wrapped east-west. [] for a run longer than limit tiles.
static func line(x: int, y: int, x2: int, y2: int, limit: int = 64) -> Array:
	var dx := Defs.wrap_dx(x2, x)
	var dy := y2 - y
	var out: Array = []
	if absi(dx) >= absi(dy):
		var s := 1 if dx >= 0 else -1
		if absi(dx) + 1 > limit:
			return out
		for i in absi(dx) + 1:
			out.append(Vector2i(posmod(x + i * s, Defs.WORLD_W), y))
	else:
		var s := 1 if dy >= 0 else -1
		if absi(dy) + 1 > limit:
			return out
		for i in absi(dy) + 1:
			out.append(Vector2i(posmod(x, Defs.WORLD_W), y + i * s))
	return out

static func level_of(kind: String) -> int:
	return int(Defs.BUILDINGS_BRIDGE[kind].level) if Defs.BUILDINGS_BRIDGE.has(kind) else 0

static func kind_of_level(lv: int) -> String:
	for k in Defs.BRIDGE_KINDS:
		if level_of(k) == lv:
			return k
	return ""

## The span a drag makes: {"x", "y", "w", "h", "ax", "n", "a" (bank Vector2i), "b" (bank)} or {"err": reason}.
## The drag may start and end further inland: the water stretch is the first to the last water tile of the line.
static func span(world, x: int, y: int, x2: int, y2: int) -> Dictionary:
	var ln := line(x, y, x2, y2)
	if ln.is_empty():
		return {"err": "too long"}
	var i0 := -1
	var i1 := -1
	for i in ln.size():
		if _water(world, ln[i]):
			if i0 < 0:
				i0 = i
			i1 = i
	if i0 < 0:
		return {"err": "no water to cross"}
	if i0 == 0 or i1 == ln.size() - 1:
		return {"err": "not bank to bank: start and end on dry land"}
	for i in range(i0, i1 + 1):
		if not _water(world, ln[i]):
			return {"err": "not bank to bank: land in the middle"}
	var a: Vector2i = ln[i0 - 1]
	var b: Vector2i = ln[i1 + 1]
	var p0: Vector2i = ln[i0]
	var p1: Vector2i = ln[i1]
	var ax := 0 if a.y == b.y else 1
	var n := i1 - i0 + 1
	var tl := p0
	if ax == 0:
		if Defs.wrap_dx(p1.x, p0.x) < 0:
			tl = p1
	elif p1.y < p0.y:
		tl = p1
	return {"x": tl.x, "y": tl.y, "w": n if ax == 0 else 1, "h": 1 if ax == 0 else n, "ax": ax, "n": n, "a": a, "b": b}

## A water tile with no bridge on it (a done deck is GRAVEL terrain, so it is not water).
static func _water(world, p: Vector2i) -> bool:
	return world.tile(p.x, p.y) == T.WATER

## "" if colony c may start a `kind` bridge over the drag (x, y) -> (x2, y2), else the reason in plain words.
static func error(c, kind: String, x: int, y: int, x2: int, y2: int) -> String:
	if not Defs.BUILDINGS_BRIDGE.has(kind):
		return "unknown bridge"
	var d: Dictionary = Defs.BUILDINGS_BRIDGE[kind]
	if not c.tech.kind_unlocked(kind):
		return "locked: research %s first" % c.tech.name_of(String(d.tech))
	var sp := span(c.world, x, y, x2, y2)
	if sp.has("err"):
		return String(sp.err)
	return _span_error(c, kind, sp)

static func _span_error(c, kind: String, sp: Dictionary) -> String:
	var d: Dictionary = Defs.BUILDINGS_BRIDGE[kind]
	if int(sp.n) > int(d.span):
		return "too long: %d tiles of water (a %s spans at most %d)" % [int(sp.n), String(d.name).to_lower(), int(d.span)]
	var w = c.world
	for p: Vector2i in [sp.a, sp.b]:
		if not w.passable(p.x, p.y):
			return "blocked: the bank at one end is not open ground"
	for i in int(sp.n):
		var p := Vector2i(posmod(int(sp.x) + (i if int(sp.ax) == 0 else 0), Defs.WORLD_W), int(sp.y) + (i if int(sp.ax) == 1 else 0))
		var tk := Defs.tkey(p.x, p.y)
		if w.blocked.has(tk):
			return "blocked: another bridge is being built there"
		if not Outposts.in_land(c, p):   # home square or an own outpost claim
			return Outposts.E_TOO_FAR
		if c.civs != null and c.civs.owner_at(p.x, p.y) >= 0:
			return "belongs to %s" % c.civs.civ_name(c.civs.owner_at(p.x, p.y))
	return ""

## Starts a `kind` bridge site over the drag (the caller ran error() first). Returns the building id (0 = refused).
static func place(c, kind: String, x: int, y: int, x2: int, y2: int, owner: int = 0) -> int:
	if error(c, kind, x, y, x2, y2) != "":
		return 0
	var sp := span(c.world, x, y, x2, y2)
	var b: Dictionary = c._new_building(kind, int(sp.x), int(sp.y))
	b.w = int(sp.w)
	b.h = int(sp.h)
	b["ax"] = int(sp.ax)
	_price(b, kind)
	if owner != 0:
		b["own"] = owner
	c._add_building(b)
	# QA-1 as Colony.place_checked: no way from the crate to either bank: placed but flagged unreachable.
	if c.buildings.size() > 1:
		var start := Vector2i(-1, -1)
		for k in c._ring_goals(c.buildings[0]):
			start = Defs.key_tile(k)
			break
		if start.x >= 0 and Pathfind.find(c.world, start, c._ring_goals(b), c.center(b), Pathfind.MAX_EXPAND, false, true) == null:
			b.unreach = c.tick + Defs.UNREACH_RETRY_TICKS
			c._event("Colonists can't find a way to that %s." % String(Defs.BUILDINGS_BRIDGE[kind].name).to_lower())
	return int(b.id)

## A bridge's own cost and build time: per tile x span.
static func _price(b: Dictionary, kind: String) -> void:
	var d: Dictionary = Defs.BUILDINGS_BRIDGE[kind]
	var n := span_len(b)
	var cost := Defs.zeros()
	for r in mini(d.cost.size(), Defs.RES_COUNT):
		cost[r] = int(d.cost[r]) * n
	b["cost"] = cost
	b["bt"] = int(d.build) * n

static func span_len(b: Dictionary) -> int:
	return maxi(int(b.w), int(b.h))

## The two bank tiles at the ends of a bridge.
static func banks(b: Dictionary) -> Array:
	if int(b.get("ax", 0 if int(b.w) >= int(b.h) else 1)) == 0:
		return [Vector2i(posmod(int(b.x) - 1, Defs.WORLD_W), int(b.y)), Vector2i(posmod(int(b.x) + int(b.w), Defs.WORLD_W), int(b.y))]
	return [Vector2i(int(b.x), int(b.y) - 1), Vector2i(int(b.x), int(b.y) + int(b.h))]

## False for a bridge whose deck is down (done, or being upgraded): it is not in world.blocked.
static func occupies(b: Dictionary) -> bool:
	return not Defs.BUILDINGS_BRIDGE.has(String(b.kind)) or not (b.done or b.has("was"))

## The level people cross a bridge at now: its own when done, the old kind's while an upgrade is building, 0 for a site.
static func deck_level(b: Dictionary) -> int:
	if b.done:
		return level_of(String(b.kind))
	if b.has("was"):
		return level_of(String(b.was))
	return 0

## Load / rebuild: a bridge's deck tiles into world.decks.
static func mark(world, b: Dictionary, footprint: Array) -> void:
	var lv := deck_level(b)
	if lv <= 0:
		return
	for t in footprint:
		world.decks[t] = lv

## Colony.complete hook: the deck opens (or, after an upgrade, rises to the new level).
static func on_complete(c, b: Dictionary) -> void:
	var crate0 = c.buildings[0] if not c.buildings.is_empty() else null
	var lv := level_of(String(b.kind))
	var fp: Array = c.footprint(b)
	var opened := not b.has("was")
	b.erase("was")
	for t in fp:
		if int(c.world.blocked.get(t, 0)) == int(b.id):
			c.world.blocked.erase(t)
		var p := Defs.key_tile(t)
		if c.world.tile(p.x, p.y) != DECK:
			c.world.set_tile(p.x, p.y, DECK)
		c.world.decks[t] = lv
	if opened:
		c._note_change(b, true, false, crate0)   # the reach memos: new open ground joins two banks

## Colony._remove_building hook (before the footprint leaves world.blocked): a deck goes back to water and anyone
## on it steps off. Returns true if a deck was there.
static func on_remove(c, b: Dictionary) -> bool:
	if deck_level(b) <= 0:
		return false
	var fp: Array = c.footprint(b)
	var gone := {}
	for t in fp:
		c.world.decks.erase(t)
		var p := Defs.key_tile(t)
		if c.world.tile(p.x, p.y) == DECK:
			c.world.set_tile(p.x, p.y, T.WATER)
		gone[t] = true
	var bk := banks(b)
	c.world.fell.append([gone, bk[0], bk[1]])
	rescue_agents(c.agents, gone, bk[0], bk[1])
	return true

## Colonists on (or stepping onto) a fallen deck: the ones on it go to the nearer bank's centre; every path through
## it is dropped (planned again next tick). Deterministic: agents in list order.
static func rescue_agents(agents: Array, gone: Dictionary, a: Vector2i, b: Vector2i) -> void:
	for ag in agents:
		var tx: int = posmod(int(ag.x), Defs.WORLD_W * Defs.SUB) / Defs.SUB
		var ty: int = int(ag.y) / Defs.SUB
		var tk := Defs.tkey(tx, ty)
		var hit: bool = gone.has(tk)
		if not hit:
			for k in ag.path:
				if gone.has(int(k)):
					hit = true
					break
		if not hit:
			continue
		ag.path.clear()
		if not ag.task.is_empty() and ag.task.has("mv"):
			ag.task.mv = false
		if gone.has(tk):
			var here := Vector2i(tx, ty)
			var to: Vector2i = a if Defs.tile_dist(here, a) <= Defs.tile_dist(here, b) else b
			ag.x = to.x * Defs.SUB + Defs.SUB / 2
			ag.y = to.y * Defs.SUB + Defs.SUB / 2

## Sim hook, once a step: colonists of every colony step off decks that fell (world.fell), then the list clears.
static func rescue(sim) -> void:
	var fell: Array = sim.world.fell
	if fell.is_empty():
		return
	for e in fell:
		for pl in sim.players:
			if pl.colony != null:
				rescue_agents(pl.colony.agents, e[0], e[1], e[2])
	fell.clear()

## "" if bridge `id` of colony c can be upgraded to `to`, else why not.
static func upgrade_error(c, id: int, to: String) -> String:
	var b = c.building(id)
	if b == null or not Defs.BUILDINGS_BRIDGE.has(String(b.kind)):
		return "no such bridge"
	if not b.done:
		return "finish building it first"
	if not Defs.BUILDINGS_BRIDGE.has(to) or level_of(to) <= level_of(String(b.kind)):
		return "it is already that good"
	if not c.tech.kind_unlocked(to):
		return "locked: research %s first" % c.tech.name_of(String(Defs.BUILDINGS_BRIDGE[to].tech))
	if span_len(b) > int(Defs.BUILDINGS_BRIDGE[to].span):
		return "too long for a %s (max %d)" % [String(Defs.BUILDINGS_BRIDGE[to].name).to_lower(), int(Defs.BUILDINGS_BRIDGE[to].span)]
	return ""

## The next kind up for a bridge ("" at the top).
static func next_kind(kind: String) -> String:
	return kind_of_level(level_of(kind) + 1)

## Upgrade in place: the bridge becomes a `to` site; the old deck stays open until it is done. "" or the reason.
static func upgrade(c, id: int, to: String) -> String:
	var e := upgrade_error(c, id, to)
	if e != "":
		return e
	var b: Dictionary = c.building(id)
	b["was"] = String(b.kind)
	b.kind = to
	b.done = false
	b.progress = 0
	b.delivered = Defs.zeros()
	b.incoming = Defs.zeros()
	b.erase("unreach")
	_price(b, to)
	c._bld_changed()     # lane late-fast: kind and done
	return ""

## Colony.cancel hook for an upgrade site: it goes back to the finished old bridge; what was delivered is refunded by
## the caller. True if it was an upgrade (the building stays).
static func cancel_upgrade(c, b: Dictionary) -> bool:
	if not b.has("was"):
		return false
	var old := String(b.was)
	b.erase("was")
	b.kind = old
	_price(b, old)
	b.delivered = Defs.zeros()
	b.incoming = Defs.zeros()
	b.done = true
	b.progress = Defs.build_of(b) * 100
	c._bld_changed()     # lane late-fast: kind and done
	return true

## Hit points of a bridge (per tile x span); other buildings use Relations.building_hp.
static func hp_of(b: Dictionary) -> int:
	return int(Defs.BUILDINGS_BRIDGE[String(b.kind)].hp) * span_len(b)

## The id of colony c's bridge (or bridge site) covering tile (tx, ty), else 0. A scan of c's buildings: for clicks.
static func at(c, tx: int, ty: int) -> int:
	if c == null:
		return 0
	for b in c.buildings:
		if b.has("ax") and ty >= int(b.y) and ty < int(b.y) + int(b.h) and posmod(tx - int(b.x), Defs.WORLD_W) < int(b.w):
			return int(b.id)
	return 0

## The level of the deck at tile key tk (0 = not a deck). O(1).
static func level_at(world, tk: int) -> int:
	return int(world.decks.get(tk, 0))
