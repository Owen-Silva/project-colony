extends RefCounted
## Direct orders (lane orders, 2026-12-05; DESIGN "Orders (direct control)").
## The player selects colonists (view only: game/selection_layer.gd) and right-clicks. That sends ONE command
## through sim.enqueue like every other input, so orders are deterministic and lockstep-safe:
##   {"type": "order", "tick": t, "op": "target" | "area" | "stop", "ids": [colonist ids], "x", "y", "x2", "y2"}
## (built by Commands.order). The Sim owns one Orders (sim.orders); Colony._think asks it first, after a
## colonist has dropped off what it carries (so gathered goods go to storage exactly as normal gathering does).
##
## ops
##   "target" (x, y): what is on that tile when the command applies decides the order:
##       construction site -> build it (fetch its missing materials first, then build; never builds unsupplied);
##       finished building -> a real job change if it has a free slot (old building -1, new +1, order cleared);
##           people who don't fit walk next to it;
##       tree / rock / boulder / berry bush / ripe crop -> gather it once, carry it to storage, then stop;
##       anything else -> walk there (several people get formation spots around the tile).
##   "area" (x, y)..(x2, y2): a work area, corners inclusive, x wraps (the shorter way round), at most AREA_MAX
##       per side. Every gatherable tile inside at that moment goes on its work list; members take the nearest
##       free one (one list scan per pick, never per tick), and when the list is empty they all stop.
##   "stop": clear these people's orders; they go back to their normal work (their building job if they have one).
## Per person, by_agent[id] = {"k": kind, ...}:
##   "gather" t (tile key), spot | "build" b (site id), spot | "walk" spot | "area" area (id) | "hold" spot.
##   "hold" = done: stand at `spot` (-1 = "where you are next time you think": after the last drop-off) with an
##   idle marker until a new order or Stop. A "walk" becomes "hold" on arrival.
## Ordered people KEEP their building job (a.b) and its slot (b.workers is unchanged): they just don't work it
## until Stop, then they go back to it. Night, storms and injuries still come first (Colony._tick_agent); the
## order resumes afterwards. Saved as the optional "orders" key of Sim.to_dict (no save version bump).
##
## Lane orders2 (2026-12-05):
##   Sliced path searches. Every walk an order starts (to a tree / rock / bush / crop, a site, a spot) first runs
##   its A* here, at most PROBE_EXPAND node expansions per tick for ALL ordered people together, continued next
##   tick (the person stands still meanwhile; the order holds "pr" = {task, at, n} so a save mid-search replays
##   the n expansions on load). Same algorithm and result as Pathfind.find; Colony._go takes the finished path
##   through path_for() instead of searching again. A target nobody can reach therefore costs ~1.6 ms/tick for
##   ~40 ticks instead of one ~64 ms tick. A failed search drops the target exactly like Colony._go's failure did.
##   Spread: several people ordered onto ONE tree / rock / bush / crop: the extras take the nearest free tile of
##   the same kind within SPREAD_RINGS of it (rock and boulder are one kind); none -> they wait by it as before.
##   A finished work area leaves its people holding with "done": "area" (panel: "Area cleared: N idle").
##   idle_count(colony) = the HUD's idle number (ordered people at work are not idle; holding people are).
##
## Lane command (2026-12-05; DESIGN "Orders", its "Command mode" part): work areas are standalone, typed jobs.
##   Area dict: id, x, y, w, h, left, members + "kind" (chop | mine | gather | clear: which gatherables it lists),
##   "prio" (0 low / 1 normal / 2 high, as the stage 3 building priorities), "paused" (0/1: nobody starts a new
##   tile there), "open" (1 = a standalone area made with command mode's area tool: free workers pick it up and it
##   stays until done or removed; 0 = the selection's area, the old right-drag: only its members work it and it is
##   dropped when they all leave, exactly as before), optional "full" (tick: free pickups skip it until then, every
##   listed tile being taken). Old saves: missing keys = clear / normal / running / the selection's area.
##   Free workers = idle colonists (Colony._think_idle: high areas right after the high-priority buildings, the
##   rest after all hauling) and workers whose own job has nothing to do (Colony._think). free_pick() gives them
##   ONE tile (nearest listed, PICK_VISITS budget); its walk is searched sliced like an order's while the person
##   waits in `free[id]` = {"k": "free", "area", "pr"} (saved); the task carries "ar" = the area id (members'
##   tasks too), so Remove / Change type find the people on it. One tile done, they think again as normal.
##   Ops on an area (cmd_edit): area_remove (members back to their jobs, searches and walks on it cancelled,
##   carried goods still delivered), area_pause (v 1/0), area_kind (rescan for the new kind; refused when the
##   rect holds none of it), area_prio, area_assign (ids work only there until done). tick() (once a second)
##   drops gone tiles off the front of each list (amortised: each tile once) and ends an area whose list ran out.

const Defs = preload("res://sim/defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Families = preload("res://sim/families.gd")
const Levels = preload("res://sim/levels.gd")
const Explore = preload("res://sim/explore.gd")   # lane integ3: areas only on explored land
const T = Defs.Terrain

const AREA_MAX := 64          # tiles per side of a work area (the scan at order time is at most 64 x 64)
const RECHECK := 30           # ticks between looks while waiting / standing
const SPOT_RINGS := 6         # formation spots come from this many rings around the target
const PROBE_EXPAND := 150     # orders2: A* expansions per tick for every ordered search together (~1.6 ms on the laptop)
const SPREAD_RINGS := 4       # orders2: extra people on one tree / rock take a free one of that kind this near
const PICK_VISITS := 1024     # orders2: listed tiles all area picks may go through per tick (the first pick always runs)
const SCAN_TILES := 2048      # lane integ3: rect tiles new areas may scan per tick (three 64 x 64 at once were one ~13 ms
                              # cloud tick even with the fast scan); the rest is listed over the next ticks (scan_more)
## Lane v021-qol2: "stumps" = dig stumps out (Defs.DIG). Not on the command-mode toolbar (game/area_style.gd KINDS):
## a granted stump petition opens one for the crew. "clear" still means every GATHERABLE tile (never stumps), so a
## cleared forest regrows as before. A target order on a stump digs it ("dig": 1 on the order and its task).
const KINDS := ["chop", "mine", "gather", "clear", "stumps"]          # lane command: area kinds
const KIND_TILES := {"chop": [T.FOREST], "mine": [T.ROCK, T.BOULDER], "gather": [T.BUSH, T.RIPE], "stumps": [T.STUMP]}   # clear = every gatherable
const KIND_VERB := {"chop": "chop", "mine": "mine", "gather": "gather", "clear": "gather", "stumps": "dig out"}

var by_agent := {}            # colonist id -> order Dictionary (see the header)
var areas := {}               # area id -> {"id", "x", "y", "w", "h", "left": Array of tile keys, "members": Array of ids, "kind", "prio", "paused", "open"}
var free := {}                # lane command: colonist id -> {"k": "free", "area", "pr"}: a free worker's sliced search for an open-area tile
var next_area := 1
var _ex = null                 # lane integ3: the Sim's explore (set by apply(); not saved) or null = all explored
var _open: Array = []         # lane command: open area ids, highest priority first, then oldest (derived, not saved)
var _open_dirty := true
var _open_dig := 0            # lane v021-qol2: open "stumps" areas among _open (derived, not saved)
var version := 0              # view only (not saved or hashed): bumped on every applied order command
var probe_spent := 0          # bench / tests only: expansions the sliced searches used in the last tick that ran one
var pick_spent := 0           # listed tiles the area picks went through this tick (PICK_VISITS caps it)
var scan_spent := 0           # lane integ3: rect tiles new areas scanned this tick (SCAN_TILES caps it)
var _scanning := false        # lane integ3: some area is still listing its tiles (an "sy" key; derived, not saved)
var _probes := {}             # id -> live search state (not saved: rebuilt from the order's "pr" on load)
var _probe_tick := -1
var _ready := {}              # id -> [start tile key, task, path]: a finished search, taken by Colony._go (path_for)

## Who the player may order. Everyone for now. After the economy's town charter (DESIGN "Population": the job
## market) orders apply to government workers only: the econ lane wires that rule here (apply() and the
## selection layer both call it). `colony` is passed so the rule can read buildings / jobs.
static func can_order(colonist: Dictionary, colony = null) -> bool:
	if colony != null and colony.get("cit") != null and int(colonist.get("gov", 0)) != 1:
		return false             # citizens (lane cit1): orders reach the works crew only; families can be encouraged
	return not colonist.is_empty() and can_work(colonist, colony)

## Lane command (for lane families: children who can't work): false for someone the colony's families say
## can't work. Safe before families lands (no `families` on the colony = everyone can work).
static func can_work(colonist: Dictionary, colony) -> bool:
	if colony == null:
		return true
	var fam = colony.get("families")
	return fam == null or not fam.has_method("can_work") or fam.can_work(colonist)

func is_empty() -> bool:
	return by_agent.is_empty() and areas.is_empty() and free.is_empty()

func has(id: int) -> bool:
	return by_agent.has(id)

func get_order(id: int) -> Dictionary:
	return by_agent.get(id, {})

## A tile someone can gather (what an area lists and a target order chops / mines / picks / harvests).
static func gatherable(c, tk: int) -> bool:
	var p := Defs.key_tile(tk)
	var cur: int = c.world.tile(p.x, p.y)
	return (Defs.GATHER.has(cur) or cur == T.RIPE) and not c.world.blocked.has(tk)

## Lane v021-qol2: a stump someone can dig out (only on purpose: never a building's gatherer).
static func diggable(c, tk: int) -> bool:
	var p := Defs.key_tile(tk)
	return Defs.DIG.has(c.world.tile(p.x, p.y)) and not c.world.blocked.has(tk)

## Gatherable, or diggable for a dig.
static func workable(c, tk: int, dig: bool) -> bool:
	return diggable(c, tk) if dig else gatherable(c, tk)

## Lane command: still gatherable AND of the area kind's terrain (the view counts "N left" with this).
static func fits(c, tk: int, kind: String) -> bool:
	if kind == "stumps":
		return diggable(c, tk)
	if not gatherable(c, tk):
		return false
	if not KIND_TILES.has(kind):
		return true                          # clear: everything gatherable
	var p := Defs.key_tile(tk)
	return KIND_TILES[kind].has(c.world.tile(p.x, p.y))

static func _kind(v) -> String:
	var k := String(v) if typeof(v) == TYPE_STRING or typeof(v) == TYPE_STRING_NAME else ""
	return k if KINDS.has(k) else "clear"

## Lane command: an open (standalone) area of `kind` from (x, y) to (x2, y2), corners inclusive. ids (may be
## empty) are assigned to it at once. Built here because sim/commands.gd belongs to another lane.
static func cmd_area(tick: int, kind: String, x: int, y: int, x2: int, y2: int, ids: Array = [], prio: int = 1) -> Dictionary:
	return {"type": "order", "tick": tick, "op": "area", "ids": ids.duplicate(), "x": x, "y": y, "x2": x2, "y2": y2,
		"kind": kind, "open": 1, "prio": prio}

## Lane command: an operation on area `area_id`: "area_remove", "area_pause" (v 1 pause / 0 resume),
## "area_kind" (v = kind), "area_prio" (v 0..2), "area_assign" (ids work only there until it is done).
static func cmd_edit(tick: int, op: String, area_id: int, v = 0, ids: Array = []) -> Dictionary:
	return {"type": "order", "tick": tick, "op": op, "ids": ids.duplicate(), "area": area_id, "v": v}

# --- Commands --------------------------------------------------------------------------------------

func apply(sim, cmd: Dictionary) -> void:
	var c = sim.colony
	_ex = sim.get("explore")
	_prune(c)
	var ids: Array = []
	var raw = cmd.get("ids", [])
	for v in (raw if raw is Array else []):      # (CmdCheck refuses anything else first; `for` over a number would count)
		var a = c.agent(int(v))
		if a != null and can_order(a, c) and not ids.has(int(a.id)):
			ids.append(int(a.id))
	ids.sort()
	var op := String(cmd.get("op", ""))
	if op.begins_with("area_"):                  # lane command: an operation on one area (nobody need be selected)
		_edit(c, op, int(cmd.get("area", 0)), cmd.get("v", 0), ids)
		version += 1
		return
	var open: bool = op == "area" and int(cmd.get("open", 0)) != 0
	if ids.is_empty() and not open:
		return
	var x := int(cmd.get("x", 0))
	var y := int(cmd.get("y", 0))
	match op:
		"stop":
			for id in ids:
				_stop(c, id)
		"target":
			_target(c, ids, x, y)
		"area":
			_area(c, ids, x, y, int(cmd.get("x2", x)), int(cmd.get("y2", y)), _kind(cmd.get("kind", "clear")), open,
				clampi(int(cmd.get("prio", 1)), 0, 2))
	version += 1

func _target(c, ids: Array, x: int, y: int) -> void:
	if y < 0 or y >= Defs.WORLD_H:
		return
	x = posmod(x, Defs.WORLD_W)
	var tk := Defs.tkey(x, y)
	var bid = c.world.blocked.get(tk)
	var b = c.building(int(bid)) if bid != null else null
	if b != null and not b.done:
		var spots := _ring_spots(c, b, ids.size())
		for i in ids.size():
			_assign(c, ids[i], {"k": "build", "b": int(b.id), "spot": spots[i]})
		return
	if b != null:
		var cap := Levels.crew_max(b)
		var walkers: Array = []
		for id in ids:
			var a = c.agent(id)
			if int(a.b) == int(b.id):
				_stop(c, id)               # already works there: just back to it
			elif cap > 0 and int(b.workers) < cap and _hire(c, a, b):
				pass
			else:
				walkers.append(id)
		if not walkers.is_empty():
			if cap > 0:
				c._event("No free job at the %s" % Levels.name_of(b).to_lower())
			var spots := _ring_spots(c, b, walkers.size())
			for i in walkers.size():
				_assign(c, walkers[i], {"k": "walk", "spot": spots[i]})
		return
	var spots := _spots(c, Vector2i(x, y), ids.size())
	var dig := diggable(c, tk)                 # lane v021-qol2: a stump: dig it out
	var kind := "gather" if gatherable(c, tk) or dig else "walk"
	if kind == "gather" and _civ_land(c, x, y):   # lane integ3: never on another civ's land (as placement)
		c._event("That land belongs to %s" % c.civs.civ_name(c.civs.owner_at(x, y)))
		return
	for i in ids.size():
		var o := {"k": kind, "spot": spots[i]}
		if kind == "gather":
			o["t"] = tk
			if dig:
				o["dig"] = 1
		_assign(c, ids[i], o)

func _area(c, ids: Array, x: int, y: int, x2: int, y2: int, kind := "clear", open := false, prio := 1) -> void:
	var dx := Defs.wrap_dx(x2, x)
	var x0 := x2 if dx < 0 else x
	var w := mini(absi(dx) + 1, AREA_MAX)
	var y0 := clampi(mini(y, y2), 0, Defs.WORLD_H - 1)
	var y1 := clampi(maxi(y, y2), 0, Defs.WORLD_H - 1)
	var h := mini(y1 - y0 + 1, AREA_MAX)
	x0 = posmod(x0, Defs.WORLD_W)
	var why := {}
	var rows := _scan_rows(c, w, h)            # lane integ3: a big area lists the rest of its rows in scan_more
	var left := _scan(c, x0, y0, w, rows, kind, _ex, why)
	if rows >= h and left.is_empty():
		c._event(_nothing_msg(c, kind, why))
		return
	var ar := {"id": next_area, "x": x0, "y": y0, "w": w, "h": h, "left": left, "members": [],
		"kind": kind, "prio": prio, "paused": 0, "open": 1 if open else 0}
	if rows < h:
		ar["sy"] = rows                        # next row offset to list (saved; absent = fully listed)
		ar["why"] = why
		_scanning = true
	elif why.has("fog"):
		c._event("Unexplored land left out of the area")
	areas[next_area] = ar
	next_area += 1
	_open_dirty = true
	for id in ids:
		_assign(c, id, {"k": "area", "area": int(ar.id)})
		ar.members.append(id)

## Lane integ3: rows of a w-wide rect this tick's scan budget allows (0 when spent; at most h).
func _scan_rows(c, w: int, h: int) -> int:
	_budget_tick(c)
	var rows := mini(h, maxi(0, SCAN_TILES - scan_spent) / maxi(1, w))
	scan_spent += rows * w
	return rows

## Lane integ3 (Sim.step, every tick after the commands): areas still listing their tiles go on, oldest first,
## within this tick's SCAN_TILES. When one is done: nothing listed = the message and the area goes (its people
## back to their jobs); unexplored tiles left out = a message. Deterministic (sorted ids, tick budget).
func scan_more(sim) -> void:
	if not _scanning:
		return
	var c = sim.colony
	_ex = sim.get("explore")
	var any := false
	for id in _sorted(areas):
		var ar = areas.get(id)
		if ar == null or not ar.has("sy"):
			continue
		var sy := int(ar.sy)
		var rows := _scan_rows(c, int(ar.w), int(ar.h) - sy)
		if rows <= 0:
			any = true
			break
		var why: Dictionary = ar.get("why", {})
		ar.left.append_array(_scan(c, int(ar.x), int(ar.y) + sy, int(ar.w), rows, String(ar.kind), _ex, why))
		if sy + rows < int(ar.h):
			ar.sy = sy + rows
			ar.why = why
			any = true
			continue
		ar.erase("sy")
		ar.erase("why")
		version += 1
		if ar.left.is_empty():
			c._event(_nothing_msg(c, String(ar.kind), why))
			_remove(c, ar)
		elif why.has("fog"):
			c._event("Unexplored land left out of the area")
	_scanning = any

## Every tile of the rect (x wraps across the seam) that fits the kind, in row order (the same list as calling
## fits() per tile). Perf (lane command bench: three 64 x 64 scans were one ~29 ms cloud tick): reads each chunk
## row run straight from World.get_chunk instead of World.tile + key_tile per tile.
## Lane integ3: tiles not yet explored (`ex` = sim/explore.gd; null = all explored) and tiles on another
## civilization's land (Civs.owner_at, as building placement) are left out; `why` gets "fog" = true and/or
## "civ" = the first owner id met, for the message.
static func _scan(c, x0: int, y0: int, w: int, h: int, kind: String, ex = null, why: Dictionary = {}) -> Array:
	var ok := {}
	if KIND_TILES.has(kind):
		for t in KIND_TILES[kind]:
			ok[t] = true
	else:
		for t in Defs.GATHER:
			ok[t] = true
		ok[T.RIPE] = true
	var world = c.world
	var blocked: Dictionary = world.blocked
	var civs = c.get("civs")
	var n := Defs.CHUNK_SIZE
	var cell := Explore.CELL
	var left: Array = []
	for yy in range(y0, y0 + h):
		if yy < 0 or yy >= Defs.WORLD_H:
			continue
		var row := (yy % n) * n
		var crow := ((yy % n) / cell) * Explore.CPC   # this row's cell bit offset inside its chunk
		var xx := x0
		var end := x0 + w
		while xx < end:
			var wx := posmod(xx, Defs.WORLD_W)
			var off := wx % n
			var run := mini(end - xx, n - off)
			var ch: PackedByteArray = world.get_chunk(wx / n, yy / n)
			var mask := -1                    # explored cell bits of this chunk (-1 = all)
			if ex != null:
				mask = Explore._mask(ex.masks.get((yy / n) * Defs.WORLD_WIDTH_CHUNKS + wx / n, 0))
			for i in run:
				if mask != -1 and mask & (1 << (crow + (off + i) / cell)) == 0:
					why["fog"] = true
					continue
				if ok.has(ch[row + off + i]):
					var k := Defs.tkey(wx + i, yy)
					if blocked.has(k):
						continue
					if civs != null:
						var who: int = civs.owner_at(wx + i, yy)
						if who >= 0:
							if not why.has("civ"):
								why["civ"] = who
							continue
					left.append(k)
			xx += run
	return left

## Lane integ3: why an area (or a new kind for one) lists nothing: another civ's land, unexplored land, or
## nothing of that kind there.
static func _nothing_msg(c, kind: String, why: Dictionary) -> String:
	if why.has("civ"):
		return "That land belongs to %s" % c.civs.civ_name(int(why.civ))
	if why.has("fog"):
		return "That land is not explored yet"
	return "Nothing to %s in that area" % KIND_VERB[kind]

# --- Area operations (lane command) ------------------------------------------------------------------

func _edit(c, op: String, aid: int, v, ids: Array) -> void:
	var ar = areas.get(aid)
	if ar == null:
		return
	match op:
		"area_remove":
			_remove(c, ar)
		"area_pause":
			ar.paused = 1 if int(v) != 0 else 0
		"area_prio":
			ar.prio = clampi(int(v), 0, 2)
			_open_dirty = true
		"area_kind":
			_set_kind(c, ar, _kind(v))
		"area_assign":
			for id in ids:
				if ar.members.has(id):
					continue
				_assign(c, id, {"k": "area", "area": aid})   # (their old area may end: never this one, they weren't on it)
				ar.members.append(id)

## Remove: assigned people go back to their normal work, searches and walks on it stop (what anyone carries is
## still delivered: Colony._think_carrying), the area is gone.
func _remove(c, ar: Dictionary) -> void:
	var aid := int(ar.id)
	for id in ar.members.duplicate():
		_stop(c, id)
	_cancel(c, ar, false)
	areas.erase(aid)
	_open_dirty = true

## Change type: the rect is listed again for the new kind; people on tiles of the old kind pick again.
func _set_kind(c, ar: Dictionary, kind: String) -> void:
	if kind == String(ar.kind):
		return
	var why := {}
	var left := _scan(c, int(ar.x), int(ar.y), int(ar.w), int(ar.h), kind, _ex, why)
	if left.is_empty():
		c._event(_nothing_msg(c, kind, why))
		return
	ar.kind = kind
	ar.left = left
	ar.erase("full")
	ar.erase("sy")                             # (lane integ3: the new kind's list is complete)
	ar.erase("why")
	_cancel(c, ar, true)

## Stop the searches and walks on this area (only those on tiles that no longer fit its kind when `misfits`).
## Deterministic: ids in sorted order, agents in list order.
func _cancel(c, ar: Dictionary, misfits: bool) -> void:
	var aid := int(ar.id)
	var kind := String(ar.kind)
	for id in _sorted(free):
		var f: Dictionary = free[id]
		if int(f.area) == aid and (not misfits or not f.has("pr") or not fits(c, int(f.pr.task.t), kind)):
			_drop_probe(c, id)
	for id in ar.members:
		var o: Dictionary = by_agent.get(id, {})
		if o.has("pr") and (not misfits or not fits(c, int(o.pr.task.get("t", -1)), kind)):
			_drop_probe(c, id)
	for a in c.agents:
		var t: Dictionary = a.task
		if int(t.get("ar", 0)) == aid and t.get("s", "") == "go" and (not misfits or not fits(c, int(t.t), kind)):
			c._release(a)
			a.wait = 0

## Open area ids, highest priority first, then oldest (free_pick's order).
func _rebuild_open() -> void:
	_open_dirty = false
	_open.clear()
	_open_dig = 0
	for id in _sorted(areas):
		if int(areas[id].get("open", 0)) != 0:
			_open.append(id)
			if String(areas[id].kind) == "stumps":
				_open_dig += 1
	_open.sort_custom(func(p, q):
		var pp := int(areas[p].prio)
		var qp := int(areas[q].prio)
		return pp > qp or (pp == qp and p < q))

## Give one person a new order: leave the old one, drop the current task now (what they carry they keep and
## drop off first), think again next tick.
func _assign(c, id: int, o: Dictionary) -> void:
	_drop_probe(c, id)
	_leave(id)
	by_agent[id] = o
	var a = c.agent(id)
	if a != null:
		c._release(a)
		a.wait = 0

func _stop(c, id: int) -> void:
	if not by_agent.has(id):
		return
	_drop_probe(c, id)
	_leave(id)
	by_agent.erase(id)
	var a = c.agent(id)
	if a != null:
		c._release(a)
		a.wait = 0

## Right-click on a building with a free slot: a real job change (like the panel's +/-, for this person).
## v0.2.4 LV-CIT: the same guard colony.set_workers has: with citizens on, a family's building is staffed by the family
## and only crew may take a public post (may_staff); children never take jobs; the level's cap (Levels.row) is the
## limit; an econ firm's building ("eo", after the charter) is its firm's. Refused -> false and nothing changes (the
## caller walks the person there instead).
func _hire(c, a: Dictionary, b: Dictionary) -> bool:
	if b.has("eo") or (c.cit_host != null and (int(b.get("own", 0)) != 0 or not c.cit_host.may_staff(a, b))):
		return false
	if not Families.can_work(a) or int(b.workers) >= Levels.crew_max(b):
		return false
	_drop_probe(c, int(a.id))
	_leave(int(a.id))
	by_agent.erase(int(a.id))
	c._release(a)
	a.wait = 0
	if int(a.b) != 0:
		var old = c.building(int(a.b))
		if old != null:
			old.workers -= 1
	a.b = int(b.id)
	b.workers += 1
	return true

## Leave an area (the selection's area is dropped when nobody works it any more; an open one stays).
func _leave(id: int) -> void:
	var o: Dictionary = by_agent.get(id, {})
	if String(o.get("k", "")) != "area":
		return
	var ar = areas.get(int(o.area))
	if ar == null:
		return
	ar.members.erase(id)
	if ar.members.is_empty() and int(ar.get("open", 0)) == 0:
		areas.erase(int(ar.id))
		_open_dirty = true

## Forget people who no longer exist (Hard: deaths). Deterministic: called at fixed points only.
func _prune(c) -> void:
	if is_empty():
		return
	var gone: Array = []
	for id in by_agent:
		if c.agent(int(id)) == null:
			gone.append(int(id))
	for id in free:
		if c.agent(int(id)) == null and not gone.has(int(id)):
			gone.append(int(id))
	for id in gone:
		_drop_probe(c, id)
		_leave(id)
		by_agent.erase(id)

## Once a second from Sim.step (cheap: nothing to do without orders). Lane command: gone tiles leave the front of
## each area's list (each tile once over the area's life), and an area whose list ran out ends here, so an open
## area nobody is assigned to still ends when its last tile is done.
func tick(c) -> void:
	if is_empty():
		return
	_prune(c)
	if areas.is_empty():
		return
	for id in _sorted(areas):
		var ar = areas.get(id)
		if ar == null:
			continue
		var left: Array = ar.left
		var dig: bool = String(ar.get("kind", "")) == "stumps"   # lane v021-qol2
		var i := 0
		while i < left.size() and not workable(c, left[i], dig):
			i += 1
		if i > 0:
			ar.left = left.slice(i)
		if ar.left.is_empty() and not ar.has("sy"):   # (lane integ3: not while it is still listing its tiles)
			_finish(c, ar)

# --- Deciding (Colony._think) -----------------------------------------------------------------------

## Called by Colony._think for a colonist with nothing in hand and no task. Returns true when the order
## decided (a task, or a wait); false = no order, the colony's normal job logic runs.
func think(c, a: Dictionary) -> bool:
	if by_agent.is_empty() and free.is_empty():
		return false
	if not free.is_empty() and free.has(int(a.id)):   # lane command: a free worker's search for an open-area tile
		if _resume(c, a, free[int(a.id)]):
			return true
		# (dropped: the tile went or they moved) normal thinking goes on; they may pick again
	var o = by_agent.get(int(a.id))
	if o == null:
		return false
	if o.has("pr") and _resume(c, a, o):
		return true                          # a sliced path search is still running (or just ended)
	match String(o.k):
		"gather":
			var tk := int(o.t)
			if workable(c, tk, o.has("dig")):
				if int(c.reserved.get(tk, a.id)) != int(a.id) or (not c.others.is_empty() and c.reserved_by_other(tk)):
					tk = _spread(c, tk)          # someone else is on it (MP-CORE: or another colony's): the nearest free one
					if tk >= 0:
						o.t = tk
				if tk >= 0:
					return _launch(c, a, o, _gather_task(c, tk))
				return _go_spot(c, a, o)      # nothing like it near: wait by it
			_done(o)
		"build":
			var b = c.building(int(o.b))
			if b != null and not b.done:
				if _build(c, a, o, b):
					return true
				return _go_spot(c, a, o)      # waiting for materials by the site
			_done(o)
		"area":
			var ar = areas.get(int(o.area))
			if ar != null:
				if int(ar.get("paused", 0)) != 0:
					a.wait = RECHECK             # lane command: paused: they stand by until it resumes
					return true
				_budget_tick(c)
				if pick_spent >= PICK_VISITS:
					return true                  # this tick's picks are used up (big area, many people): next tick
				var tk := _pick(c, a, ar)
				if tk >= 0:
					var task := _gather_task(c, tk)
					task["ar"] = int(ar.id)          # lane command: Remove / Change type find the people on it
					return _launch(c, a, o, task)
				if not ar.left.is_empty() or ar.has("sy"):   # the last ones are being worked by the others (or still listing)
					a.wait = RECHECK
					return true
				_finish(c, ar)
			else:
				_done(o)
	return _go_spot(c, a, by_agent[int(a.id)])

## Lane command, Colony hooks: a free worker (an idle colonist, or a worker whose own job has nothing to do)
## takes ONE tile of an open area: areas of priority >= min_prio, highest first then oldest, the nearest listed
## tile that is free; not paused ones, not ones whose every tile is taken (rechecked after RECHECK ticks), not
## while storage has no room for what it yields. The walk is searched sliced (free[id]; think() resumes it).
## True = they took work (they may stand for a few ticks while the path search runs).
## Lane integ3: `haul_d` >= 0 = a Normal area tile is taken only when it is nearer (tile distance) than the
## hauling job this colonist would do instead (see free_pick_vs_haul); a tie goes to hauling.
func free_pick(c, a: Dictionary, min_prio: int = 0, haul_d: int = -1, only: String = "") -> bool:
	if areas.is_empty():
		return false
	if _open_dirty:
		_rebuild_open()
	if _open.is_empty():
		return false
	var id := int(a.id)
	if by_agent.has(id) or free.has(id) or not can_work(a, c):
		return false
	if c.cit != null and int(a.get("gov", 0)) != 1:
		return false             # citizens (lane cit1): work areas are crew areas
	for aid in _open:
		var ar = areas.get(aid)
		if ar == null:
			continue
		if int(ar.prio) < min_prio:
			break
		if only != "" and String(ar.kind) != only:
			continue
		if int(ar.paused) != 0 or int(ar.get("full", 0)) > int(c.tick) or not _room(c, String(ar.kind)):
			continue
		_budget_tick(c)
		if pick_spent >= PICK_VISITS:
			return false                     # this tick's picks are used up: their normal work, try again later
		var tk := _pick(c, a, ar)
		if tk < 0:
			if not ar.left.is_empty():
				ar["full"] = int(c.tick) + RECHECK   # every listed tile is being worked (an empty list ends in tick())
			continue
		if haul_d >= 0 and Defs.tile_dist(Defs.key_tile(tk), _here_tile(a)) >= haul_d:
			continue                         # lane integ3: the hauling job is nearer (this area waits for later)
		var task := _gather_task(c, tk)
		task["ar"] = int(aid)
		a.wait = 0
		return _launch(c, a, {"k": "free", "area": int(aid)}, task)
	return false

## Lane v021-qol2: a granted stump petition (an open "stumps" area, sim/citizens/gov.gd _grant_stumps) is a promise
## to a family: the crew go dig before their own work, posts included (Colony._think). False at once while none is
## open, so nothing else changes.
func crew_dig(c, a: Dictionary) -> bool:
	if areas.is_empty():
		return false
	if _open_dirty:
		_rebuild_open()
	return _open_dig > 0 and free_pick(c, a, 0, -1, "stumps")

## Lane integ3 (lead's rule): High areas beat hauling (Colony._think_idle asks free_pick(.., 2) first), NORMAL
## areas compete with hauling, nearest job first, LOW areas come after hauling (the last free_pick). Called by
## Colony._think_idle just before its hauling steps with `best` = the building whose output it would empty (or
## null): the hauling job is there, else at the nearest ground pile it would carry (Hauling.find_haul), else at
## storage (feeding production starts there). True = they took a Normal area tile instead.
func free_pick_vs_haul(c, a: Dictionary, best) -> bool:
	if areas.is_empty():
		return false
	if _open_dirty:
		_rebuild_open()
	var any := false
	for aid in _open:
		var ar = areas.get(aid)
		if ar != null and int(ar.prio) == 1:
			any = true
			break
	if not any:
		return false
	var at := _here_tile(a)
	var d := Defs.tile_dist(c.home, at)
	if best != null:
		d = Defs.tile_dist(Vector2i(int(best.x), int(best.y)), at)
	else:
		var gk: int = c.ground.find_haul(c, a) if c.get("ground") != null else -1
		if gk >= 0:
			d = Defs.tile_dist(Defs.key_tile(gk), at)
	return free_pick(c, a, 1, d)

static func _here_tile(a: Dictionary) -> Vector2i:
	return Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)

## Storage has room for what an area of this kind yields (food keeps its own room; see Colony.room_for).
static func _room(c, kind: String) -> bool:
	match kind:
		"gather":
			return c.room_for(Defs.Res.FOOD) > 0
		"clear":
			return c.room_for(Defs.Res.FOOD) > 0 or c.room_for(Defs.Res.LOGS) > 0
	return c.room_for(Defs.Res.LOGS) > 0

## Lane integ3: (x, y) is a settlement site of another civilization (sim/civs; building placement refuses it too).
static func _civ_land(c, x: int, y: int) -> bool:
	var civs = c.get("civs")
	return civs != null and civs.owner_at(x, y) >= 0

static func _gather_task(c, tk: int) -> Dictionary:
	var p := Defs.key_tile(tk)
	if c.world.tile(p.x, p.y) == T.RIPE:
		return {"k": "farm", "s": "go", "b": 0, "t": tk, "op": "harvest"}
	if Defs.DIG.has(c.world.tile(p.x, p.y)):
		return {"k": "gather", "s": "go", "b": 0, "t": tk, "dig": 1}   # lane v021-qol2: dig a stump out
	return {"k": "gather", "s": "go", "b": 0, "t": tk}   # b 0 = ordered: the yield goes to storage

## Rock and boulder are one kind (both mined); everything else is its own terrain.
static func _kind_of(c, tk: int) -> int:
	var p := Defs.key_tile(tk)
	var cur: int = c.world.tile(p.x, p.y)
	return T.ROCK if cur == T.BOULDER else cur

## The nearest free gatherable tile of the same kind as tk within SPREAD_RINGS of it (never tk), or -1.
func _spread(c, tk: int) -> int:
	var kind := _kind_of(c, tk)
	var p := Defs.key_tile(tk)
	var shared: bool = not c.others.is_empty()   # MP-CORE (plan bug 4): another colony's reserved tiles are taken
	for off: Vector2i in c._rings(SPREAD_RINGS):
		var y := p.y + off.y
		if off == Vector2i.ZERO or y < 0 or y >= Defs.WORLD_H:
			continue
		var k := Defs.tkey(p.x + off.x, y)
		if not c.reserved.has(k) and workable(c, k, kind == T.STUMP) and _kind_of(c, k) == kind and not _civ_land(c, p.x + off.x, y) \
				and not (shared and c.reserved_by_other(k)):
			return k
	return -1

## An ordered builder: fetch the site's missing materials from storage (as idle colonists do), then build.
func _build(c, a: Dictionary, o: Dictionary, b: Dictionary) -> bool:
	if c._skip_unreachable(b):
		return false
	if c._supplied(b):
		return _launch(c, a, o, {"k": "build", "s": "go", "b": int(b.id)})
	var cost: Array = Defs.cost_of(b)
	for r in Defs.RES_COUNT:
		var rem: int = cost[r] - b.delivered[r] - b.incoming[r]
		var avail: int = c.stock[r] - c.stock_reserved[r]
		if rem > 0 and avail > 0:
			var n := mini(Defs.CARRY_MAX, mini(rem, avail))
			c.stock_reserved[r] += n
			b.incoming[r] += n
			a.task = {"k": "haul", "s": "src", "from": 0, "to": int(b.id), "r": r, "n": n}
			return true
	return false

## The nearest listed tile that is still gatherable and not taken by someone else (ties: list order).
## Tiles already gathered (or built over) drop off the list here: one pass per pick, never per tick.
## orders2: only tiles nearer than the best so far are checked (gatherable / taken), so a pick costs about one
## distance per listed tile; the same tile comes out as checking all of them. A tile found gone is dropped.
func _pick(c, a: Dictionary, ar: Dictionary) -> int:
	_budget_tick(c)
	pick_spent += ar.left.size()
	var at := Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)
	var keep: Array = []
	var best := -1
	var best_d := 1 << 30
	var shared: bool = not c.others.is_empty()   # MP-CORE (plan bug 4): another colony's reserved tiles are taken
	var dig: bool = String(ar.get("kind", "")) == "stumps"   # lane v021-qol2
	for tk in ar.left:
		var p := Defs.key_tile(tk)
		var dx := absi(Defs.wrap_dx(p.x, at.x))
		var dy := absi(p.y - at.y)
		var d := maxi(dx, dy) * 10 + mini(dx, dy) * 4
		if d >= best_d:
			keep.append(tk)                  # not nearer: not checked now
			continue
		if not workable(c, tk, dig):
			continue
		keep.append(tk)
		if int(c.reserved.get(tk, a.id)) != int(a.id):
			continue
		if shared and c.reserved_by_other(tk):
			continue
		best_d = d
		best = tk
	ar.left = keep
	return best

## The work list is empty: everyone in the area stops (where they are after their last drop-off).
## Lane command: free workers still searching for a tile of it stop searching; the event names the kind.
func _finish(c, ar: Dictionary) -> void:
	for id in ar.members:
		var o: Dictionary = by_agent.get(id, {})
		if String(o.get("k", "")) == "area" and int(o.area) == int(ar.id):
			_drop_probe(c, id)
			o.erase("area")
			_done(o)
			o["done"] = "area"               # the panel and the idle marker say "Area cleared"
	for id in _sorted(free):
		if int(free[id].area) == int(ar.id):
			_drop_probe(c, id)
	areas.erase(int(ar.id))
	_open_dirty = true
	version += 1
	var kind := String(ar.get("kind", "clear"))
	c._event("Work area cleared" if kind == "clear" else ("Stumps cleared" if kind == "stumps" else "%s area cleared" % String(kind).capitalize()))

static func _done(o: Dictionary) -> void:
	o.k = "hold"
	o.spot = -1

## Walk to the order's spot, or stand there (an idle marker in the view for "hold").
func _go_spot(c, a: Dictionary, o: Dictionary) -> bool:
	var at := Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)
	var here := Defs.tkey(at.x, at.y)
	var sp := int(o.get("spot", -1))
	if sp >= 0:
		var p := Defs.key_tile(sp)
		if not c.world.passable(p.x, p.y):
			sp = -1                          # built over since: stand where you are
	if sp < 0:
		sp = here
		o.spot = here
	if sp == here:
		if String(o.k) == "walk":
			o.k = "hold"
		a.wait = RECHECK
		return true
	return _launch(c, a, o, {"k": "wander", "s": "go", "t": sp})

# --- Sliced path searches (orders2) ------------------------------------------------------------------

## A new tick: the per-tick budgets start again (not saved: a save sits between ticks).
func _budget_tick(c) -> void:
	if _probe_tick != int(c.tick):
		_probe_tick = int(c.tick)
		probe_spent = 0
		pick_spent = 0
		scan_spent = 0

func forget_tick() -> void:
	_probe_tick = -1

static func _here(a: Dictionary) -> int:
	return Defs.tkey(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)

## Start the walk for `task`: reserve its tile, then search for the way there in slices (_advance). The task is
## handed to the colonist only once a path is found. Always returns true (the order decided).
func _launch(c, a: Dictionary, o: Dictionary, task: Dictionary) -> bool:
	var id := int(a.id)
	_drop_probe(c, id)
	if String(o.k) == "free":
		free[id] = o                         # lane command: a free worker's search lives in free[id]
	if task.k == "gather" or task.k == "farm":
		c.reserved[int(task.t)] = id
	var here := _here(a)
	o["pr"] = {"task": task, "at": here, "n": 0}
	_probes[id] = _search_new(c, here, task)
	return _advance(c, a, o)

## Continue a search saved in the order, if it still fits (same spot, same target, still wanted).
## False = dropped (the caller decides afresh).
func _resume(c, a: Dictionary, o: Dictionary) -> bool:
	var id := int(a.id)
	var pr: Dictionary = o.pr
	if int(pr.at) != _here(a) or not _wanted(c, id, o, pr.task):
		_drop_probe(c, id)
		return false
	if not _probes.has(id):              # loaded mid-search: replay the expansions already done (one-off)
		var st := _search_new(c, int(pr.at), pr.task)
		_search_run(st, c.world, int(pr.n))
		_probes[id] = st
	return _advance(c, a, o)

## Is the task of a running search still what the order wants?
func _wanted(c, id: int, o: Dictionary, task: Dictionary) -> bool:
	match String(task.k):
		"gather", "farm":
			var tk := int(task.t)
			if not workable(c, tk, task.has("dig")) or int(c.reserved.get(tk, id)) != id:
				return false
			if String(o.k) == "gather":
				return int(o.t) == tk
			if String(o.k) == "area":
				var ar = areas.get(int(o.area))
				return ar != null and ar.left.has(tk)
			if String(o.k) == "free":            # lane command: the area is still there and the tile still its kind
				var ar = areas.get(int(o.area))
				return ar != null and fits(c, tk, String(ar.kind))
			return false
		"build":
			var b = c.building(int(task.b))
			return String(o.k) == "build" and int(o.b) == int(task.b) and b != null and not b.done and c._supplied(b)
		"wander":
			var p := Defs.key_tile(int(task.t))
			return int(o.get("spot", -1)) == int(task.t) and c.world.passable(p.x, p.y)
	return false

## Run this tick's slice. Found: the colonist gets the task, Colony._go takes the path (path_for). Failed: the
## target is dropped as Colony._go's failure would (unreachable). Pending: stand still, go on next tick.
func _advance(c, a: Dictionary, o: Dictionary) -> bool:
	var id := int(a.id)
	_budget_tick(c)
	var st: Dictionary = _probes[id]
	var room := PROBE_EXPAND - probe_spent
	if room <= 0:
		return true                          # this tick's budget is used: on next tick
	var before := int(st.n)
	var r := _search_run(st, c.world, before + room)
	probe_spent += int(st.n) - before
	o.pr.n = int(st.n)
	if r == 0:
		return true
	var task: Dictionary = o.pr.task.duplicate()
	var at := int(o.pr.at)
	o.erase("pr")
	_probes.erase(id)
	if String(o.k) == "free":
		free.erase(id)                       # lane command: search over: the task (or the failure) takes it from here
	if r == 1:
		a.task = task
		_ready[id] = [at, task, st.path]
		if task.k == "build":
			var b = c.building(int(task.b))
			if b != null and int(b.get("unreach", 0)) != 0:
				b.unreach = 0                  # a way there again (as Colony._go does)
		return true
	if task.k == "gather" or task.k == "farm":
		if int(c.reserved.get(int(task.t), -1)) == id:
			c.reserved.erase(int(task.t))
	elif task.k == "build":
		var b = c.building(int(task.b))
		if b != null:
			b.unreach = int(c.tick) + Defs.UNREACH_RETRY_TICKS   # as Colony._mark_unreachable
	_unreach(c, a, o, task)
	a.wait = 30
	return true

## Forget a running search (and its tile reservation) and any finished path not yet taken.
func _drop_probe(c, id: int) -> void:
	_probes.erase(id)
	_ready.erase(id)
	var f = free.get(id)                     # lane command: a free worker's search goes with its entry
	if f != null:
		free.erase(id)
		if f.has("pr"):
			_unreserve(c, id, f.pr.task)
	var o = by_agent.get(id)
	if o == null or not o.has("pr"):
		return
	_unreserve(c, id, o.pr.task)
	o.erase("pr")

static func _unreserve(c, id: int, task: Dictionary) -> void:
	if (task.k == "gather" or task.k == "farm") and int(c.reserved.get(int(task.t), -1)) == id:
		c.reserved.erase(int(task.t))

## Colony._go hook: the path this colonist's finished search found for its current task (same start tile),
## else a normal search.
func path_for(c, a: Dictionary, goals: Dictionary, aim: Vector2i):
	if not _ready.is_empty():
		var r = _ready.get(int(a.id))
		if r != null:
			_ready.erase(int(a.id))
			if is_same(r[1], a.task) and int(r[0]) == _here(a):
				return r[2]
	return Pathfind.find(c.world, Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB), goals, aim)

## Goals + aim of a task's walk (as Colony._go builds them).
static func _goals(c, task: Dictionary) -> Array:
	match String(task.k):
		"gather", "farm":
			var p := Defs.key_tile(int(task.t))
			return [c._tile_goals(p, task.k == "farm"), p]
		"wander":
			var p := Defs.key_tile(int(task.t))
			return [{int(task.t): true} if c.world.passable(p.x, p.y) else {}, p]
		"build":
			var b = c.building(int(task.b))
			if b != null:
				return [c._ring_goals(b), c.center(b)]
	return [{}, Vector2i.ZERO]

## A resumable copy of Pathfind.find (same order of work, same result): state for a search from tile `at`.
static func _search_new(c, at: int, task: Dictionary) -> Dictionary:
	var start := Defs.key_tile(at)
	var ga := _goals(c, task)
	var aim: Vector2i = ga[1]
	var ax := Defs.wrap_dx(aim.x, start.x)
	var ay := aim.y - start.y
	var n0 := Pathfind._node(0, 0)
	var st := {"start": start, "goals": ga[0], "ax": ax, "ay": ay, "n0": n0, "g": {n0: 0}, "parent": {},
		"closed": {}, "heap": [], "seq": PackedInt64Array([n0]), "n": 0, "path": null}
	Pathfind._push(st.heap, (Pathfind._h(0, 0, ax, ay) << 24) | 0)
	return st

## Runs the search until `stop_at` expansions in total. 0 = not done yet, 1 = found (st.path, reversed as
## Pathfind.find returns it), 2 = no path (or over Pathfind.MAX_EXPAND).
static func _search_run(st: Dictionary, world, stop_at: int) -> int:
	var goals: Dictionary = st.goals
	if goals.is_empty():
		return 2
	var start: Vector2i = st.start
	var ax: int = st.ax
	var ay: int = st.ay
	var g: Dictionary = st.g
	var parent: Dictionary = st.parent
	var closed: Dictionary = st.closed
	var heap: Array = st.heap
	var seq: PackedInt64Array = st.seq
	var expanded: int = st.n
	var r := 0
	while true:
		if heap.is_empty():
			r = 2
			break
		if expanded >= stop_at:
			break
		var key: int = Pathfind._pop(heap)
		var node: int = seq[key & 0xffffff]
		if closed.has(node):
			continue
		closed[node] = true
		var dx := (node >> 16) - Pathfind.OFF
		var dy := (node & 0xffff) - Pathfind.OFF
		if goals.has(Defs.tkey(start.x + dx, start.y + dy)):
			st.path = Pathfind._unwind(parent, node, int(st.n0), start)
			r = 1
			break
		expanded += 1
		if expanded > Pathfind.MAX_EXPAND:
			r = 2
			break
		var gc: int = g[node]
		for i in 8:
			var d: Vector2i = Pathfind.DIRS[i]
			var nx := dx + d.x
			var ny := dy + d.y
			var nn := Pathfind._node(nx, ny)
			if closed.has(nn):
				continue
			if not world.passable(start.x + nx, start.y + ny):
				continue
			if i >= 4 and (not world.passable(start.x + nx, start.y + dy) or not world.passable(start.x + dx, start.y + ny)):
				continue
			var ng := gc + (14 if i >= 4 else 10)
			if g.has(nn) and g[nn] <= ng:
				continue
			g[nn] = ng
			parent[nn] = node
			seq.append(nn)
			Pathfind._push(heap, ((ng + Pathfind._h(nx, ny, ax, ay)) << 24) | (seq.size() - 1))
	st.n = expanded
	st.seq = seq
	return r

# --- HUD ----------------------------------------------------------------------------------------------

## The HUD's "(N idle)": jobless people without an order, plus people holding after an order is done. People
## working an order are busy. (Colony.idle_count() stays the jobless count: the automation uses it.)
func idle_count(c) -> int:
	var n := 0
	for a in c.agents:
		if not can_work(a, c):
			continue                             # (lane command / families: children are not idle workers)
		var o = by_agent.get(int(a.id))
		if o == null:
			if int(a.b) == 0 and int(a.task.get("ar", 0)) == 0 and not free.has(int(a.id)):
				n += 1                           # (lane command: a jobless free worker on an open area is busy)
		elif String(o.k) == "hold":
			n += 1
	return n

## Colony._go found no path for this colonist's current leg (hook). An ordered target nobody can reach is
## dropped: an area tile leaves the list, a one-target order stops, a walk ends where the colonist stands.
func unreachable(c, a: Dictionary) -> void:
	var o = by_agent.get(int(a.id))
	if o == null:
		if int(a.task.get("ar", 0)) != 0:    # lane command: a free worker's open-area tile (a re-plan that failed)
			_unreach(c, a, {"k": "free", "area": int(a.task.ar)}, a.task)
		return
	_unreach(c, a, o, a.task)

func _unreach(c, a: Dictionary, o: Dictionary, t: Dictionary) -> void:
	var k := String(t.get("k", ""))
	var mine: bool = (k == "gather" or k == "farm") and int(t.get("b", -1)) == 0 and t.get("s", "") == "go"
	match String(o.k):
		"area", "free":
			if mine:
				var ar = areas.get(int(o.area))
				if ar != null:
					_drop_cluster(c, ar, int(t.t))
					c._event("Part of that work area can't be reached")
		"gather":
			if mine or k == "wander":          # the target, or the spot to wait by it
				_done(o)
				c._event("Can't reach that")
		"build":
			if k == "build" or k == "wander":  # (a fetch leg that fails is the colony's normal unreachable logic)
				_done(o)
				c._event("Can't reach that site")
		"walk", "hold":
			if k == "wander":
				o.k = "hold"
				o.spot = Defs.tkey(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)

## One failed path to an area tile drops every listed tile 8-connected to it (the same patch: past the same
## river or wall, or beyond the path search), so an unreachable patch costs ONE failed search, not one per tile.
## Only tiles still gatherable link the patch (orders2: picks no longer check every listed tile, so gone ones
## can still be listed; they must not join a reachable patch to an unreachable one).
static func _drop_cluster(c, ar: Dictionary, tk: int) -> void:
	var listed := {}
	var dig: bool = String(ar.get("kind", "")) == "stumps"   # lane v021-qol2
	for k in ar.left:
		if workable(c, k, dig):
			listed[k] = true
	var gone := {tk: true}
	var todo: Array = [tk]
	while not todo.is_empty():
		var p := Defs.key_tile(todo.pop_back())
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				var y := p.y + oy
				if y < 0 or y >= Defs.WORLD_H:
					continue
				var n := Defs.tkey(p.x + ox, y)
				if listed.has(n) and not gone.has(n):
					gone[n] = true
					todo.append(n)
	var keep: Array = []
	for k in ar.left:
		if not gone.has(k):
			keep.append(k)
	ar.left = keep

# --- Spots ------------------------------------------------------------------------------------------

## n formation spots (tile keys): open tiles nearest the centre, the centre first.
func _spots(c, centre: Vector2i, n: int) -> Array:
	var out: Array = []
	for off: Vector2i in c._rings(SPOT_RINGS):
		var x := posmod(centre.x + off.x, Defs.WORLD_W)
		var y := centre.y + off.y
		if c.world.passable(x, y):
			out.append(Defs.tkey(x, y))
			if out.size() >= n:
				break
	while out.size() < n:
		out.append(out[0] if not out.is_empty() else Defs.tkey(centre.x, centre.y))
	return out

## n spots on the open tiles touching a building (repeats when there are fewer).
func _ring_spots(c, b: Dictionary, n: int) -> Array:
	var ring: Array = c._ring_goals(b).keys()
	if ring.is_empty():
		return _spots(c, c.center(b), n)
	var out: Array = []
	for i in n:
		out.append(int(ring[i % ring.size()]))
	return out

# --- View queries (lane command) -----------------------------------------------------------------------

## The newest area whose rect holds tile (tx, ty) (x wraps), 0 = none.
func area_at(tx: int, ty: int) -> int:
	var best := 0
	for id in areas:
		var ar: Dictionary = areas[id]
		if posmod(tx - int(ar.x), Defs.WORLD_W) < int(ar.w) and ty >= int(ar.y) and ty < int(ar.y) + int(ar.h):
			best = maxi(best, int(id))
	return best

## Lane qol-zones: ids of every area whose rect shares a tile with the rect (x, y, w, h) (x wraps the short way;
## both rects are at most AREA_MAX wide), sorted (the erase tool sends one area_remove per id, in this order).
func areas_touching(x: int, y: int, w: int, h: int) -> Array:
	var out: Array = []
	for id in areas:
		var ar: Dictionary = areas[id]
		var ax := int(ar.x)
		var ay := int(ar.y)
		if ay >= y + h or y >= ay + int(ar.h):
			continue
		if posmod(ax - x, Defs.WORLD_W) < w or posmod(x - ax, Defs.WORLD_W) < int(ar.w):
			out.append(int(id))
	out.sort()
	return out

## Area id -> Array of the colonist ids working it: assigned members not done yet, free workers searching for,
## walking to or working one of its tiles. One pass over the colonists (the view calls it a few times a second).
func workers_by_area(c) -> Dictionary:
	var out := {}
	if areas.is_empty():
		return out
	for a in c.agents:
		var id := int(a.id)
		var aid := 0
		var o = by_agent.get(id)
		if o != null:
			if String(o.k) == "area":
				aid = int(o.area)
		elif free.has(id):
			aid = int(free[id].area)
		else:
			aid = int(a.task.get("ar", 0))
		if aid != 0 and areas.has(aid):
			if not out.has(aid):
				out[aid] = []
			out[aid].append(id)
	return out

# --- Save / hash ------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var ag: Array = []
	for id in _sorted(by_agent):
		ag.append([id, by_agent[id].duplicate(true)])
	var ar: Array = []
	for id in _sorted(areas):
		ar.append(areas[id].duplicate(true))
	var d := {"agents": ag, "areas": ar, "next_area": next_area}
	if not free.is_empty():                  # lane command: optional (older saves and games without it: no key)
		var fr: Array = []
		for id in _sorted(free):
			fr.append([id, free[id].duplicate(true)])
		d["free"] = fr
	return d

func from_dict(d) -> void:
	by_agent.clear()
	areas.clear()
	free.clear()
	_open_dirty = true
	next_area = 1
	if typeof(d) != TYPE_DICTIONARY:
		return
	next_area = int(d.get("next_area", 1))
	for e in d.get("agents", []):
		by_agent[int(e[0])] = _ints(e[1])
	for e in d.get("areas", []):
		var ar: Dictionary = _ints(e)
		# lane command: areas saved before typed areas are the selection's "clear" areas, normal priority, running
		ar["kind"] = _kind(ar.get("kind", "clear"))
		ar["prio"] = clampi(int(ar.get("prio", 1)), 0, 2)
		ar["paused"] = int(ar.get("paused", 0))
		ar["open"] = int(ar.get("open", 0))
		areas[int(ar.id)] = ar
	for e in d.get("free", []):
		free[int(e[0])] = _ints(e[1])
	_scanning = false
	for id in areas:
		_scanning = _scanning or areas[id].has("sy")

func canonical() -> String:
	return JSON.stringify(to_dict(), "", true)

static func _sorted(d: Dictionary) -> Array:
	var k: Array = d.keys()
	k.sort()
	return k

## JSON numbers come back as floats: whole numbers back to ints (strings stay strings).
static func _ints(v):
	match typeof(v):
		TYPE_FLOAT:
			return int(v)
		TYPE_ARRAY:
			var out: Array = []
			for e in v:
				out.append(_ints(e))
			return out
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				out[k] = _ints(v[k])
			return out
	return v
