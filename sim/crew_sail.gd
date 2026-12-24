extends RefCounted
## v0.2.3 crew boats (lane v023-crewsail): colonists SAIL to an island outpost's claim and back.
##
## Outposts rule 2 accepts an outpost with no land route from home when it is on a coast. Builders, workers and
## porters walk, so before this lane such an outpost was never built or staffed. Now a colonist whose next leg ends on
## the other side of the water (home <-> island claim) walks to the embark tile, sails a real water route in a small
## crew boat, lands and carries on with the same task. Goods in hand ride along.
##
## State (all optional keys, so worlds without island crews save and hash exactly as before):
##   agent "isle": bid of the island outpost the colonist stands on (absent = home side).
##   agent "sv":   the crossing under way: {"ph": 0 walking to the embark tile / 1 aboard, "op": island outpost bid,
##                 "bk": 0 out (home -> island) / 1 back, "e": [x, y] embark tile, and once aboard "p": flat waypoints
##                 [x0, y0, x1, y1, ...] (first = where it sets off), "t0": tick it set off, "tpt": ticks per tile,
##                 "k": vessel kind (the drawing), "l": [x, y] landing tile}.
##   outpost row "xg": the island's crossing, {"port": home port id, "p": flat waypoints from the port's berth to the
##                 water tile by the outpost, "l": [x, y] landing tile on the island, "tpt", "k", "deep": 0/1, "rng"}
##                 or {"f": tick} after a failed search (retried from that tick on).
## An island outpost = an outpost whose footprint the crate can't walk to (Colony._cut_off, memoised: the same test
## rule 2 uses). A bridge that joins it makes it home side again (and "isle" is dropped on the next leg).
## Lockstep: every decision is made inside the colony's agent tick from saved state; the route search
## (WaterRoute.plan) is integer-only with fixed tie-breaks and its result never depends on the planner's cache.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Outp = preload("res://sim/outposts.gd")
const Pathfind = preload("res://sim/pathfind.gd")

const RETRY := 300              # ticks (10 s) before a failed crossing search is tried again
const MAX_PLANS := 6            # route searches per attempt (ports x landing spots)
const MAX_PORTS := 4
const MAX_SPOTS := 3

# --- Sides -------------------------------------------------------------------------------------------------------

## True when outpost `op` is an island outpost: it exists and colonists can't walk to it from the crate.
static func isle_live(col, op: int) -> bool:
	var ob = col.building(op)
	if ob == null or String(ob.kind) != Outp.KIND:
		return false
	return col._cut_off(posmod(int(ob.x), Defs.WORLD_W), int(ob.y), Vector2i(int(ob.w), int(ob.h)))

## The island outpost whose claim holds building b (b itself when it is one), else 0. rc-review-sail 1: a claim
## (radius 42) can reach mainland shore, so a building in it counts as on the island only when its own footprint
## has no walk from the crate; one on walkable ground is walked to (no ferry to an island it isn't on).
static func isle_of_b(col, b) -> int:
	if b == null:
		return 0
	if String(b.kind) == Outp.KIND:
		return int(b.id) if isle_live(col, int(b.id)) else 0
	var op := int(col.claim_op(b))
	if op <= 0 or not isle_live(col, op):
		return 0
	return op if col._cut_off(posmod(int(b.x), Defs.WORLD_W), int(b.y), Vector2i(int(b.w), int(b.h))) else 0

## The island the current leg of a.task ends on (0 = home side). `my` = the island the colonist stands on.
static func target_isle(col, a: Dictionary, my: int) -> int:
	var t: Dictionary = a.task
	match String(t.get("k", "")):
		"haul":
			if t.s == "src" and int(t.from) == -2:   # a pile on the ground: the side its tile is on
				return _isle_at(col, Defs.key_tile(int(t.g)))
			var bid := int(t.from) if t.s == "src" else int(t.to)
			if bid == 0:
				return isle_of_b(col, col._nearest_storage(a))   # the store _go will walk to
			return 0 if bid < 0 else isle_of_b(col, col.building(bid))
		"wander":
			# rc-review-sail 8: a freight crew member's walk to its vessel's home port (HostColony._fr_post: a wander
			# to the port's ring tile t) ends on the island when that port is in an island claim; any other wander
			# stays on its own side as before.
			if a.has("fcv") and t.has("t"):
				return _isle_at(col, Defs.key_tile(int(t.t)))
			return 0
		"wupg", "arm", "shelter":
			return 0
	if t.has("b"):
		return isle_of_b(col, col.building(int(t.b)))
	return 0

## The island outpost whose claim holds tile pt and whose ground there has no walk from the crate, else 0.
static func _isle_at(col, pt: Vector2i) -> int:
	var op := int(col.claim_op_at(pt))
	if op <= 0 or not isle_live(col, op):
		return 0
	return op if col._cut_off(posmod(pt.x, Defs.WORLD_W), pt.y, Vector2i(1, 1)) else 0   # rc-review-sail 1

## Colony._go hook (only called while the colony has an outpost): true = the leg is handled here (a crossing
## started, or a crew huddles on its island for the night); false = walk as usual.
static func divert(col, a: Dictionary) -> bool:
	var my := int(a.get("isle", 0))
	if my != 0 and not isle_live(col, my):
		if _gone(col, my):
			var at: Vector2i = col._agent_tile(a)
			if col._cut_off(posmod(at.x, Defs.WORLD_W), at.y, Vector2i(1, 1)):
				_relocate_home(col, a)  # rc-review-sail 2 (backstop; on_outpost_gone normally sails it home first)
				return true
		a.erase("isle")             # bridged since: home side again
		my = 0
	if my == 0 and not _any_isle(col):
		return false
	var t: Dictionary = a.task
	if my != 0 and String(t.get("k", "")) == "shelter":
		col.drop_bed(a)             # night on the island: huddle by the outpost, no trip home in the dark
		t.w = true
		return true
	var want := target_isle(col, a, my)
	if want == my:
		return false
	var op := my if my != 0 else want
	var x := crossing(col, op, false)
	if x.is_empty():
		return false                # no dock / no water route: the walk fails as before (unreachable, honest text)
	var e: Array
	if my == 0:
		e = _port_land(col, int(x.port))
		if e.is_empty():
			return false
	else:
		e = [int(x.l[0]), int(x.l[1])]
	a["sv"] = {"ph": 0, "op": op, "bk": 1 if my != 0 else 0, "e": e}
	a.path = []
	return true

static func _any_isle(col) -> bool:
	var c: PackedInt32Array = Outp._cache(col)
	var i := 0
	while i < c.size():
		if isle_live(col, c[i + 3]):
			return true
		i += Outp.STRIDE
	return false

# --- The crossing ------------------------------------------------------------------------------------------------

static func _tr(col):
	return col.port_host.transport if col.port_host != null else null

static func _port_land(col, port_id: int) -> Array:
	var tr = _tr(col)
	if tr == null:
		return []
	var pr: Dictionary = tr.port(port_id)
	if pr.is_empty():
		return []
	var l: Vector2i = pr.land
	return [posmod(l.x, Defs.WORLD_W), l.y]

## The island outpost op's crossing (see the file header), found when missing or (check) stale. {} = none.
static func crossing(col, op: int, check: bool) -> Dictionary:
	var ob = col.building(op)
	if ob == null:
		return {}
	var xg = ob.get("xg")
	if xg is Dictionary:
		if xg.has("p"):
			if not check or _still_ok(col, xg):
				return xg
		elif int(xg.get("f", 0)) > int(col.tick):
			return {}
	var nx := _find(col, ob)
	if nx.is_empty():
		ob["xg"] = {"f": int(col.tick) + RETRY}
		return {}
	ob["xg"] = nx
	return nx

## What the panel says (read only; never searches): {} = no crossing known yet.
static func known(col, op: int) -> Dictionary:
	var ob = col.building(op)
	if ob == null:
		return {}
	var xg = ob.get("xg")
	return xg if xg is Dictionary and xg.has("p") else {}

## Own docks / harbours a crew may sail from (not claim ports), port id order.
static func home_ports(col) -> Array:
	var tr = _tr(col)
	var out: Array = []
	if tr == null:
		return out
	for pr in tr.ports_of(int(col.pid)):
		var k := int(pr.kind)
		if (k == DT.P_DOCK or k == DT.P_HARBOUR) and tr.outpost_of_port(int(pr.id)) == 0:
			out.append(pr)
	return out

static func _pts(flat: Array) -> Array:
	var out: Array = []
	var i := 0
	while i + 1 < flat.size():
		out.append(Vector2i(int(flat[i]), int(flat[i + 1])))
		i += 2
	return out

static func _flat(pts: Array) -> Array:
	var out: Array = []
	for p: Vector2i in pts:
		out.append(posmod(p.x, Defs.WORLD_W))
		out.append(p.y)
	return out

static func _still_ok(col, xg: Dictionary) -> bool:
	var tr = _tr(col)
	if tr == null:
		return false
	var pr: Dictionary = tr.port(int(xg.port))
	if pr.is_empty() or int(pr.pid) != int(col.pid) or tr.outpost_of_port(int(pr.id)) != 0:
		return false
	var pts := _pts(xg.p)
	if pts.size() < 2:
		return false
	var b: Vector2i = pr.berth
	if posmod(b.x, Defs.WORLD_W) != pts[0].x or b.y != pts[0].y:
		return false
	if not col.world.passable(int(xg.l[0]), int(xg.l[1])):
		return false
	return WaterRoute.validate(col.world, pts, int(xg.deep) == 1, int(xg.rng)) == WaterRoute.R_NONE

## Landing spots round the outpost's footprint: [water tile, land tile] pairs, ring order (y then x). The land tile is
## walkable and 4-joined to the water tile; it lies in the ring too, so it touches the outpost (island side).
static func spots(col, ob) -> Array:
	var w = col.world
	var x0 := posmod(int(ob.x), Defs.WORLD_W)
	var y0 := int(ob.y)
	var bw := int(ob.w)
	var bh := int(ob.h)
	var out: Array = []
	for oy in range(-1, bh + 1):
		for ox in range(-1, bw + 1):
			if ox >= 0 and ox < bw and oy >= 0 and oy < bh:
				continue
			var lx := x0 + ox
			var ly := y0 + oy
			if not w.passable(lx, ly):
				continue
			for d in 4:
				var wx: int = lx + int([1, -1, 0, 0][d])
				var wy: int = ly + int([0, 0, 1, -1][d])
				if w.tile(wx, wy) == Defs.Terrain.WATER:
					out.append([Vector2i(posmod(wx, Defs.WORLD_W), wy), Vector2i(posmod(lx, Defs.WORLD_W), ly)])
					break
	return out

## rc-review-sail 7: the searches that failed, per world (derived, never saved). A failed crossing is searched again
## every RETRY ticks, up to MAX_PLANS synchronous WaterRoute.plan calls inside the tick, and a failed search is the
## planner's dearest case (COARSE then RELAX). Its answer depends only on its arguments and on which tiles are WATER
## (the planner's classes: generated deep-ness is fixed; bridge decks only pick the failure's reason): so a search
## that failed fails again until some tile's WATER-ness changes, and _find skips it (counted as tried, so the spots
## tried, their order and the result are exactly what the searches would give). Memo = {"wr", "lv", "ev", "ws",
## "f", "bw"}: world weakref, its load_ver, chunk -> edit_ver seen, chunk -> water signature, failed search keys,
## tile -> generated WATER-ness. Each chunk whose edit_ver moved has its signature re-read: the tiles of its change
## layer whose WATER-ness differs
## from the generated terrain, sorted. Any change there drops every failure (farmland, stumps, cleared ground:
## land to land, so they keep the memo). A load (load_ver) starts afresh. Peers may hold different memos (one
## joined late): a hit only ever skips a search whose answer is known, so the sim never depends on it.
static var _memos := {}

static func _fail_memo(w) -> Dictionary:
	var id: int = w.get_instance_id()
	var m = _memos.get(id)
	if m == null or m.wr.get_ref() != w or int(m.lv) != int(w.load_ver):
		for k in _memos.keys():
			if _memos[k].wr.get_ref() == null:
				_memos.erase(k)
		m = {"wr": weakref(w), "lv": int(w.load_ver), "ev": {}, "ws": {}, "f": {}, "bw": {}}
		_memos[id] = m
	var ev: Dictionary = w.edit_ver
	var seen: Dictionary = m.ev
	for ck in ev:
		var v := int(ev[ck])
		if int(seen.get(ck, -1)) == v:
			continue
		seen[ck] = v
		var sig := _water_sig(w, int(ck), m.bw)
		if sig != m.ws.get(ck, PackedInt64Array()):
			m.ws[ck] = sig
			m.f.clear()
	return m.f

## A chunk's changed tiles whose WATER-ness differs from the generated terrain (tile keys, sorted).
## bw: tile key -> generated terrain is WATER (fixed for the world, so kept: base_tile is a noise sample).
static func _water_sig(w, ck: int, bw: Dictionary) -> PackedInt64Array:
	var out := PackedInt64Array()
	var d = w._diff_by_chunk.get(ck)
	if d == null:
		return out
	for tk in d:
		var p := Defs.key_tile(int(tk))
		var was = bw.get(tk)
		if was == null:
			was = w.base_tile(p.x, p.y) == Defs.Terrain.WATER
			bw[tk] = was
		if (w.terrain_peek(p.x, p.y) == Defs.Terrain.WATER) != bool(was):
			out.append(int(tk))
	out.sort()
	return out

## Tests / benches: forget every remembered failure (cold searches).
static func clear_fail_memo() -> void:
	_memos.clear()

static func _find(col, ob) -> Dictionary:
	var ports := home_ports(col)
	if ports.is_empty():
		return {}
	var sp := spots(col, ob)
	if sp.is_empty():
		return {}
	var plans := 0
	var np := 0
	var fails: Dictionary = _fail_memo(col.world)
	for pr in ports:
		if np >= MAX_PORTS or plans >= MAX_PLANS:
			break
		np += 1
		var harbour := int(pr.kind) == DT.P_HARBOUR
		var vk := DT.V_SHIP if harbour else DT.V_BARGE
		var vd: Dictionary = DT.vdef(vk)
		var deep: bool = bool(vd.get("deep", false))
		var rng := int(vd.get("range", 400))
		var berth: Vector2i = pr.berth
		berth = Vector2i(posmod(berth.x, Defs.WORLD_W), berth.y)
		var comp := WaterRoute.component_of(col.world, berth)
		if comp < 0:
			continue
		var tried := 0
		for s in sp:
			if tried >= MAX_SPOTS or plans >= MAX_PLANS:
				break
			var wt: Vector2i = s[0]
			if WaterRoute.component_of(col.world, wt) != comp:
				continue
			tried += 1
			plans += 1
			var fk := [berth.x, berth.y, wt.x, wt.y, 1 if deep else 0, rng]
			if fails.has(fk):
				continue                         # this very search failed on this water already: it fails again
			var p = WaterRoute.plan(col.world, berth, wt, deep, rng)
			if int(p.reason) != WaterRoute.R_NONE or p.result.size() < 2:
				fails[fk] = true
				continue
			var lt: Vector2i = s[1]
			return {"port": int(pr.id), "p": _flat(p.result), "l": [lt.x, lt.y], "tpt": int(vd.get("tpt", 14)),
				"k": vk, "deep": 1 if deep else 0, "rng": rng}
	return {}

# --- The voyage (Colony._tick_agent hook) -------------------------------------------------------------------------

## Runs a colonist's crossing; true = this tick is spent on it.
static func tick(col, a: Dictionary) -> bool:
	var sv: Dictionary = a.sv
	if int(sv.ph) == 1:
		if int(sv.bk) == 0 and _gone(col, int(sv.op)):
			_turn_back(col, a, sv)      # rc-review-sail 2 (backstop; on_outpost_gone turns it at once)
		var flat: Array = sv.p
		var tot := _total(flat, int(sv.tpt))
		if int(col.tick) - int(sv.t0) >= tot:
			_land(col, a, sv)
			return true
		var s := sub_at(flat, int(sv.t0), int(sv.tpt), int(col.tick))
		a.x = s.x
		a.y = s.y
		return true
	# Walking to the embark tile. A dropped job or the night call ends the trip before it starts.
	var k := String(a.task.get("k", ""))
	if a.task.is_empty() or k == "shelter":
		a.erase("sv")
		a.path = []
		return false
	if not a.path.is_empty():
		col._move(a)
		return true
	var e := Vector2i(int(sv.e[0]), int(sv.e[1]))
	var at: Vector2i = col._agent_tile(a)
	if Defs.tile_dist(at, e) <= 1:
		_board(col, a, sv)
		return true
	var fw: int = col._far_weight(at, e)
	if fw > col._paths_left:
		return true                 # out of path budget this tick: next tick
	col._paths_left -= fw
	var path = Pathfind.find(col.world, at, col._tile_goals(e, true), e, Pathfind.MAX_EXPAND * fw)
	if path == null:
		_give_up(col, a)
		return true
	if path.is_empty():
		_board(col, a, sv)
	else:
		a.path = path
	return true

static func _give_up(col, a: Dictionary) -> void:
	a.erase("sv")
	a.path = []
	col._mark_unreachable(a)
	col._abort(a)
	a.wait = 30

static func _board(col, a: Dictionary, sv: Dictionary) -> void:
	var x := crossing(col, int(sv.op), true)
	if x.is_empty():
		_give_up(col, a)
		return
	var flat: Array = x.p.duplicate()
	var land: Array
	if int(sv.bk) == 1:
		flat = _rev(flat)
		land = _port_land(col, int(x.port))
		if land.is_empty():
			_give_up(col, a)
			return
	else:
		land = [int(x.l[0]), int(x.l[1])]
	sv.ph = 1
	sv.p = flat
	sv.t0 = int(col.tick)
	sv.tpt = int(x.tpt)
	sv.k = int(x.k)
	sv.l = land
	a.path = []
	var s := sub_at(flat, int(sv.t0), int(sv.tpt), int(col.tick))
	a.x = s.x
	a.y = s.y
	col.crew_trips += 1
	if int(sv.bk) == 0:
		var tb = col._target_building(a)
		if tb != null and int(tb.get("unreach", 0)) != 0:
			tb.unreach = 0          # a way there after all (by boat): clear the flag, as _go does on a path

static func _land(col, a: Dictionary, sv: Dictionary) -> void:
	var l := Vector2i(int(sv.l[0]), int(sv.l[1]))
	if not col.world.passable(l.x, l.y):
		# rc-review-sail 3: the landing tile was checked at boarding only; something built on it during the sail
		# would put the colonist inside a wall. Step ashore on the nearest open tile on the same side instead.
		var nl := _free_near(col, l, isle_live(col, int(sv.op)) if int(sv.bk) == 0 else false)
		if nl.x >= 0:
			l = nl
		elif int(sv.bk) == 0:
			_turn_back(col, a, sv)      # no open ground by the landing at all: sail home (the next board re-plans)
			if int(sv.bk) == 1:
				return
	a.x = l.x * Defs.SUB + Defs.SUB / 2
	a.y = l.y * Defs.SUB + Defs.SUB / 2
	a.px = a.x
	a.py = a.y
	if int(sv.bk) == 1:
		a.erase("isle")
	else:
		a["isle"] = int(sv.op)
	a.erase("sv")
	a.path = []
	if not a.task.is_empty():
		a.task.mv = false           # plan the task's leg again from the new shore

const FREE_R := 8               # rc-review-sail 3: how far round a blocked landing tile to look for open ground

## The open tile nearest to blocked landing tile l (Chebyshev rings 1..FREE_R, each ring in y then x order: the same
## tile on every peer) on the wanted side of the water: `side` = Colony._cut_off of the tile (true = the island, no
## walk from the crate; false = home side). (-1, -1) = none.
static func _free_near(col, l: Vector2i, side: bool) -> Vector2i:
	var w = col.world
	for r in range(1, FREE_R + 1):
		for dy in range(-r, r + 1):
			var y := l.y + dy
			if y < 0 or y >= Defs.WORLD_H:
				continue
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var x := posmod(l.x + dx, Defs.WORLD_W)
				if w.passable(x, y) and col._cut_off(x, y, Vector2i(1, 1)) == side:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

## Flat waypoints in the other direction.
static func _rev(flat: Array) -> Array:
	var n := flat.size() / 2
	var out: Array = []
	for i in n:
		out.append(int(flat[(n - 1 - i) * 2]))
		out.append(int(flat[(n - 1 - i) * 2 + 1]))
	return out

# --- The outpost goes (rc-review-sail 2) ---------------------------------------------------------------------------

## True when outpost op is no longer there (removed, cancelled, burnt); a bridged one is still there.
static func _gone(col, op: int) -> bool:
	var ob = col.building(op)
	return ob == null or String(ob.kind) != Outp.KIND

## A home-side land tile [x, y] to put a crew ashore: the land tile of the own home port whose berth is `berth`
## ([x, y], or [] for any), else of the first home port (port id order), else the crate's first ring tile. [] = none.
static func _home_land(col, berth: Array) -> Array:
	var first: Array = []
	for pr in home_ports(col):
		var l: Vector2i = pr.land
		var land := [posmod(l.x, Defs.WORLD_W), l.y]
		if first.is_empty():
			first = land
		if berth.size() >= 2:
			var b: Vector2i = pr.berth
			if posmod(b.x, Defs.WORLD_W) == int(berth[0]) and b.y == int(berth[1]):
				return land
	if not first.is_empty():
		return first
	if col.buildings.is_empty():
		return []
	for k in col._ring_goals(col.buildings[0]):
		var p: Vector2i = Defs.key_tile(int(k))
		return [posmod(p.x, Defs.WORLD_W), p.y]
	return []

## Colony._remove_building hook, right after outpost b left the building list. Nobody stays bound for or on its
## island: a crew sailing out turns back where it is; one still walking to the home dock drops the trip; a colonist on
## the island (or walking to its landing) boards at the landing and sails home on b's crossing, or with none known is
## put ashore at a home port. A crew already sailing home carries on. Agents in list order (lockstep).
static func on_outpost_gone(col, b: Dictionary) -> void:
	var op := int(b.id)
	for a in col.agents:
		var sv = a.get("sv")
		if sv is Dictionary and int(sv.get("op", 0)) == op:
			if int(sv.bk) == 0:
				if int(sv.ph) == 1:
					_turn_back(col, a, sv)
				else:
					a.erase("sv")
					a.path = []
					if not a.task.is_empty():
						a.task.mv = false
				continue
			if int(sv.ph) == 1:
				continue
		if int(a.get("isle", 0)) == op:
			_evacuate(col, a, b)

## A crew aboard on the way out sails back from where it is now along the same route and lands at its home port.
static func _turn_back(col, a: Dictionary, sv: Dictionary) -> void:
	var flat: Array = sv.p
	if flat.size() < 4:
		return
	var land := _home_land(col, [int(flat[0]), int(flat[1])])
	if land.is_empty():
		return
	var tpt := int(sv.tpt)
	var tot := _total(flat, tpt)
	var done := clampi(int(col.tick) - int(sv.t0), 0, tot)
	sv.bk = 1
	sv.p = _rev(flat)
	sv.t0 = int(col.tick) - (tot - done)
	sv.l = land
	a.path = []
	var s := sub_at(sv.p, int(sv.t0), tpt, int(col.tick))
	a.x = s.x
	a.y = s.y

## A colonist on the removed outpost's island boards at its landing and sails home (its "isle" goes on landing).
static func _evacuate(col, a: Dictionary, b: Dictionary) -> void:
	a.erase("sv")
	a.path = []
	var xg = b.get("xg")
	if xg is Dictionary and xg.has("p") and (xg.p as Array).size() >= 4:
		var flat := _rev(xg.p)
		var land := _port_land(col, int(xg.port))
		if land.is_empty():
			land = _home_land(col, [int(xg.p[0]), int(xg.p[1])])
		if not land.is_empty():
			a["sv"] = {"ph": 1, "op": int(b.id), "bk": 1, "e": [int(xg.l[0]), int(xg.l[1])], "p": flat,
				"t0": int(col.tick), "tpt": int(xg.tpt), "k": int(xg.k), "l": land}
			var s := sub_at(flat, int(col.tick), int(xg.tpt), int(col.tick))
			a.x = s.x
			a.y = s.y
			a.px = a.x
			a.py = a.y
			col.crew_trips += 1
			return
	_relocate_home(col, a)

## No crossing to sail: put the colonist ashore home side (a home port, else by the crate).
static func _relocate_home(col, a: Dictionary) -> void:
	a.erase("sv")
	a.path = []
	var land := _home_land(col, [])
	if land.is_empty():
		return
	a.erase("isle")
	a.x = int(land[0]) * Defs.SUB + Defs.SUB / 2
	a.y = int(land[1]) * Defs.SUB + Defs.SUB / 2
	a.px = a.x
	a.py = a.y
	if not a.task.is_empty():
		a.task.mv = false

# --- Position along the route (integers; the same path as Vessel.sub_of) --------------------------------------------

static func _leg(ax: int, ay: int, bx: int, by: int) -> int:
	return maxi(absi(Defs.wrap_dx(bx, ax)), absi(by - ay))

static func _total(flat: Array, tpt: int) -> int:
	var n := 0
	var i := 2
	while i + 1 < flat.size():
		n += _leg(int(flat[i - 2]), int(flat[i - 1]), int(flat[i]), int(flat[i + 1])) * tpt
		i += 2
	return n

## Ticks a crossing takes (route length x ticks per tile).
static func ticks_of(xg: Dictionary) -> int:
	return _total(xg.p, int(xg.tpt))

## SUB position at `tick` of a boat that set off at t0 along flat waypoints (x wrapped to [0, WORLD_W_SUB)).
static func sub_at(flat: Array, t0: int, tpt: int, tick: int) -> Vector2i:
	var dt := maxi(0, tick - t0)
	var i := 2
	while i + 1 < flat.size():
		var ax := int(flat[i - 2])
		var ay := int(flat[i - 1])
		var bx := int(flat[i])
		var by := int(flat[i + 1])
		var den := _leg(ax, ay, bx, by) * tpt
		if dt <= den or i + 3 >= flat.size():
			var num := mini(dt, den)
			var x := ax * Defs.SUB + Defs.SUB / 2
			var y := ay * Defs.SUB + Defs.SUB / 2
			if den > 0:
				x += Defs.wrap_dx(bx, ax) * Defs.SUB * num / den
				y += (by - ay) * Defs.SUB * num / den
			return Vector2i(posmod(x, Defs.WORLD_W_SUB), y)
		dt -= den
		i += 2
	if flat.size() >= 2:
		return Vector2i(int(flat[0]) * Defs.SUB + Defs.SUB / 2, int(flat[1]) * Defs.SUB + Defs.SUB / 2)
	return Vector2i.ZERO

## For the view: a vessel-like record of a sailing colonist (Vessel.pos_of / heading_of read it). {} = not aboard.
static func view_rec(a: Dictionary, pid: int) -> Dictionary:
	var sv = a.get("sv")
	if not (sv is Dictionary) or int(sv.get("ph", 0)) != 1:
		return {}
	return {"id": int(a.id), "pid": pid, "kind": int(sv.get("k", DT.V_BARGE)), "pts": _pts(sv.p), "t0": int(sv.t0),
		"tpt": int(sv.tpt), "st": 2, "t1": int(sv.t0) + _total(sv.p, int(sv.tpt)), "crew": 1}
