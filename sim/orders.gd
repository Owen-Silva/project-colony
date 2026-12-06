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

const Defs = preload("res://sim/defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const T = Defs.Terrain

const AREA_MAX := 64          # tiles per side of a work area (the scan at order time is at most 64 x 64)
const RECHECK := 30           # ticks between looks while waiting / standing
const SPOT_RINGS := 6         # formation spots come from this many rings around the target
const PROBE_EXPAND := 150     # orders2: A* expansions per tick for every ordered search together (~1.6 ms on the laptop)
const SPREAD_RINGS := 4       # orders2: extra people on one tree / rock take a free one of that kind this near
const PICK_VISITS := 1024     # orders2: listed tiles all area picks may go through per tick (the first pick always runs)

var by_agent := {}            # colonist id -> order Dictionary (see the header)
var areas := {}               # area id -> {"id", "x", "y", "w", "h", "left": Array of tile keys, "members": Array of ids}
var next_area := 1
var version := 0              # view only (not saved or hashed): bumped on every applied order command
var probe_spent := 0          # bench / tests only: expansions the sliced searches used in the last tick that ran one
var pick_spent := 0           # listed tiles the area picks went through this tick (PICK_VISITS caps it)
var _probes := {}             # id -> live search state (not saved: rebuilt from the order's "pr" on load)
var _probe_tick := -1
var _ready := {}              # id -> [start tile key, task, path]: a finished search, taken by Colony._go (path_for)

## Who the player may order. Everyone for now. After the economy's town charter (DESIGN "Population": the job
## market) orders apply to government workers only: the econ lane wires that rule here (apply() and the
## selection layer both call it). `colony` is passed so the rule can read buildings / jobs.
static func can_order(colonist: Dictionary, _colony = null) -> bool:
	return not colonist.is_empty()

func is_empty() -> bool:
	return by_agent.is_empty() and areas.is_empty()

func has(id: int) -> bool:
	return by_agent.has(id)

func get_order(id: int) -> Dictionary:
	return by_agent.get(id, {})

## A tile someone can gather (what an area lists and a target order chops / mines / picks / harvests).
static func gatherable(c, tk: int) -> bool:
	var p := Defs.key_tile(tk)
	var cur: int = c.world.tile(p.x, p.y)
	return (Defs.GATHER.has(cur) or cur == T.RIPE) and not c.world.blocked.has(tk)

# --- Commands --------------------------------------------------------------------------------------

func apply(sim, cmd: Dictionary) -> void:
	var c = sim.colony
	_prune(c)
	var ids: Array = []
	for v in cmd.get("ids", []):
		var a = c.agent(int(v))
		if a != null and can_order(a, c) and not ids.has(int(a.id)):
			ids.append(int(a.id))
	ids.sort()
	if ids.is_empty():
		return
	var x := int(cmd.get("x", 0))
	var y := int(cmd.get("y", 0))
	match String(cmd.get("op", "")):
		"stop":
			for id in ids:
				_stop(c, id)
		"target":
			_target(c, ids, x, y)
		"area":
			_area(c, ids, x, y, int(cmd.get("x2", x)), int(cmd.get("y2", y)))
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
		var cap := int(c.def(b.kind).cap)
		var walkers: Array = []
		for id in ids:
			var a = c.agent(id)
			if int(a.b) == int(b.id):
				_stop(c, id)               # already works there: just back to it
			elif cap > 0 and int(b.workers) < cap:
				_hire(c, a, b)
			else:
				walkers.append(id)
		if not walkers.is_empty():
			if cap > 0:
				c._event("No free job at the %s" % String(c.def(b.kind).get("name", b.kind)).to_lower())
			var spots := _ring_spots(c, b, walkers.size())
			for i in walkers.size():
				_assign(c, walkers[i], {"k": "walk", "spot": spots[i]})
		return
	var spots := _spots(c, Vector2i(x, y), ids.size())
	var kind := "gather" if gatherable(c, tk) else "walk"
	for i in ids.size():
		var o := {"k": kind, "spot": spots[i]}
		if kind == "gather":
			o["t"] = tk
		_assign(c, ids[i], o)

func _area(c, ids: Array, x: int, y: int, x2: int, y2: int) -> void:
	var dx := Defs.wrap_dx(x2, x)
	var x0 := x2 if dx < 0 else x
	var w := mini(absi(dx) + 1, AREA_MAX)
	var y0 := clampi(mini(y, y2), 0, Defs.WORLD_H - 1)
	var y1 := clampi(maxi(y, y2), 0, Defs.WORLD_H - 1)
	var h := mini(y1 - y0 + 1, AREA_MAX)
	x0 = posmod(x0, Defs.WORLD_W)
	var left: Array = []
	for yy in range(y0, y0 + h):
		for xx in range(x0, x0 + w):
			var k := Defs.tkey(xx, yy)     # wraps across the seam
			if gatherable(c, k):
				left.append(k)
	if left.is_empty():
		c._event("Nothing to gather in that area")
		return
	var ar := {"id": next_area, "x": x0, "y": y0, "w": w, "h": h, "left": left, "members": []}
	areas[next_area] = ar
	next_area += 1
	for id in ids:
		_assign(c, id, {"k": "area", "area": int(ar.id)})
		ar.members.append(id)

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
func _hire(c, a: Dictionary, b: Dictionary) -> void:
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

## Leave an area (an area nobody works any more is dropped).
func _leave(id: int) -> void:
	var o: Dictionary = by_agent.get(id, {})
	if String(o.get("k", "")) != "area":
		return
	var ar = areas.get(int(o.area))
	if ar == null:
		return
	ar.members.erase(id)
	if ar.members.is_empty():
		areas.erase(int(ar.id))

## Forget people who no longer exist (Hard: deaths). Deterministic: called at fixed points only.
func _prune(c) -> void:
	if is_empty():
		return
	var gone: Array = []
	for id in by_agent:
		if c.agent(int(id)) == null:
			gone.append(int(id))
	for id in gone:
		_drop_probe(c, id)
		_leave(id)
		by_agent.erase(id)

## Once a second from Sim.step (cheap: nothing to do without orders).
func tick(c) -> void:
	if not is_empty():
		_prune(c)

# --- Deciding (Colony._think) -----------------------------------------------------------------------

## Called by Colony._think for a colonist with nothing in hand and no task. Returns true when the order
## decided (a task, or a wait); false = no order, the colony's normal job logic runs.
func think(c, a: Dictionary) -> bool:
	if by_agent.is_empty():
		return false
	var o = by_agent.get(int(a.id))
	if o == null:
		return false
	if o.has("pr") and _resume(c, a, o):
		return true                          # a sliced path search is still running (or just ended)
	match String(o.k):
		"gather":
			var tk := int(o.t)
			if gatherable(c, tk):
				if int(c.reserved.get(tk, a.id)) != int(a.id):
					tk = _spread(c, tk)          # someone else is on it: the nearest free one of that kind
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
				_budget_tick(c)
				if pick_spent >= PICK_VISITS:
					return true                  # this tick's picks are used up (big area, many people): next tick
				var tk := _pick(c, a, ar)
				if tk >= 0:
					return _launch(c, a, o, _gather_task(c, tk))
				if not ar.left.is_empty():   # the last ones are being worked by the others
					a.wait = RECHECK
					return true
				_finish(c, ar)
			else:
				_done(o)
	return _go_spot(c, a, by_agent[int(a.id)])

static func _gather_task(c, tk: int) -> Dictionary:
	var p := Defs.key_tile(tk)
	if c.world.tile(p.x, p.y) == T.RIPE:
		return {"k": "farm", "s": "go", "b": 0, "t": tk, "op": "harvest"}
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
	for off: Vector2i in c._rings(SPREAD_RINGS):
		var y := p.y + off.y
		if off == Vector2i.ZERO or y < 0 or y >= Defs.WORLD_H:
			continue
		var k := Defs.tkey(p.x + off.x, y)
		if not c.reserved.has(k) and gatherable(c, k) and _kind_of(c, k) == kind:
			return k
	return -1

## An ordered builder: fetch the site's missing materials from storage (as idle colonists do), then build.
func _build(c, a: Dictionary, o: Dictionary, b: Dictionary) -> bool:
	if c._skip_unreachable(b):
		return false
	if c._supplied(b):
		return _launch(c, a, o, {"k": "build", "s": "go", "b": int(b.id)})
	var cost: Array = c.def(b.kind).cost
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
	for tk in ar.left:
		var p := Defs.key_tile(tk)
		var dx := absi(Defs.wrap_dx(p.x, at.x))
		var dy := absi(p.y - at.y)
		var d := maxi(dx, dy) * 10 + mini(dx, dy) * 4
		if d >= best_d:
			keep.append(tk)                  # not nearer: not checked now
			continue
		if not gatherable(c, tk):
			continue
		keep.append(tk)
		if int(c.reserved.get(tk, a.id)) != int(a.id):
			continue
		best_d = d
		best = tk
	ar.left = keep
	return best

## The work list is empty: everyone in the area stops (where they are after their last drop-off).
func _finish(c, ar: Dictionary) -> void:
	for id in ar.members:
		var o: Dictionary = by_agent.get(id, {})
		if String(o.get("k", "")) == "area" and int(o.area) == int(ar.id):
			o.erase("area")
			_done(o)
			o["done"] = "area"               # the panel and the idle marker say "Area cleared"
	areas.erase(int(ar.id))
	c._event("Work area cleared")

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

static func _here(a: Dictionary) -> int:
	return Defs.tkey(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)

## Start the walk for `task`: reserve its tile, then search for the way there in slices (_advance). The task is
## handed to the colonist only once a path is found. Always returns true (the order decided).
func _launch(c, a: Dictionary, o: Dictionary, task: Dictionary) -> bool:
	var id := int(a.id)
	_drop_probe(c, id)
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
			if not gatherable(c, tk) or int(c.reserved.get(tk, id)) != id:
				return false
			if String(o.k) == "gather":
				return int(o.t) == tk
			if String(o.k) == "area":
				var ar = areas.get(int(o.area))
				return ar != null and ar.left.has(tk)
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
	var o = by_agent.get(id)
	if o == null or not o.has("pr"):
		return
	var task: Dictionary = o.pr.task
	if (task.k == "gather" or task.k == "farm") and int(c.reserved.get(int(task.t), -1)) == id:
		c.reserved.erase(int(task.t))
	o.erase("pr")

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
		var o = by_agent.get(int(a.id))
		if o == null:
			if int(a.b) == 0:
				n += 1
		elif String(o.k) == "hold":
			n += 1
	return n

## Colony._go found no path for this colonist's current leg (hook). An ordered target nobody can reach is
## dropped: an area tile leaves the list, a one-target order stops, a walk ends where the colonist stands.
func unreachable(c, a: Dictionary) -> void:
	var o = by_agent.get(int(a.id))
	if o == null:
		return
	_unreach(c, a, o, a.task)

func _unreach(c, a: Dictionary, o: Dictionary, t: Dictionary) -> void:
	var k := String(t.get("k", ""))
	var mine: bool = (k == "gather" or k == "farm") and int(t.get("b", -1)) == 0 and t.get("s", "") == "go"
	match String(o.k):
		"area":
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
	for k in ar.left:
		if gatherable(c, k):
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

# --- Save / hash ------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var ag: Array = []
	for id in _sorted(by_agent):
		ag.append([id, by_agent[id].duplicate(true)])
	var ar: Array = []
	for id in _sorted(areas):
		ar.append(areas[id].duplicate(true))
	return {"agents": ag, "areas": ar, "next_area": next_area}

func from_dict(d) -> void:
	by_agent.clear()
	areas.clear()
	next_area = 1
	if typeof(d) != TYPE_DICTIONARY:
		return
	next_area = int(d.get("next_area", 1))
	for e in d.get("agents", []):
		by_agent[int(e[0])] = _ints(e[1])
	for e in d.get("areas", []):
		var ar: Dictionary = _ints(e)
		areas[int(ar.id)] = ar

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
