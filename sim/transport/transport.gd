extends RefCounted
## v0.2.2 transport core (lane v022-tr-core): ports (dock / harbour / airport), lines, vessels (barge / cargo ship /
## cargo plane / passenger plane), outpost buffers, migrant ships, ship letters and the firms seam. Frozen call list:
## sim/transport/API.md. Letters pattern: the object is null until the first port, one that never gave an id out is neither saved nor
## hashed, and step() runs only when tick >= next_due (it touches only the vessels that are due).
## Integers only; vessels move analytically (Vessel.sub_of / pos_of from t0 + their own leg polyline), so a save holds
## everything needed to put them back exactly.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Cargo = preload("res://sim/transport/cargo.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const Outposts = preload("res://sim/outposts.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const LegMemo = preload("res://sim/transport/leg_memo.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Freight = preload("res://sim/econ/freight.gd")
const Air = preload("res://sim/army/air.gd")   # navy-n11: an airport's berths hold freight and military planes together

const FAR := Vessel.FAR
const VIEW_CAP := 256
const LAND_R := 12               # a lost vessel's hero lands on the nearest land tile within this many tiles
const WAY_KEEP := 64              # routes of lines long gone that may stay remembered (_way_ok)
const WATER_ROUTE_PATH := "res://sim/transport/water_route.gd"

var next_id := 1
var next_due: int = FAR
var version := 0
var last_reason := 0
var ports := {}                  # id -> port record (API.md 2)
var lines := {}                  # id -> line record (API.md 4)
var vessels := {}                # id -> vessel record (API.md 4)
var arrivals: Array = []         # migrant ships coming in: {id, pid, n, port, tile, t1[, nc, ne]} (nc/ne: of n, children/elders)
var freight: Array = []          # delivered-freight log (firms seam): perf-late: only the newest delivery of each line
var fseq := 0                    # last freight seq handed out
var ftrim := 0                   # perf-late: the log's deliveries 1..ftrim were trimmed (freight_trim); the hash counts
                                 # fseq - ftrim deliveries, exactly what the full log held before it kept one per line
var chk_at: int = FAR            # next line re-validation tick (RECHECK)
var lost: Array = Defs.zeros()   # goods that had nowhere to go (a port destroyed with storage full)
var burned := 0                  # fuel planes burned, cargo planes and plane letters (conservation: stock + buffers + holds + lost + burned)
var water = null                 # the water validator seam (validate + length_of); tests replace it
var feed_at: int = FAR           # v0.2.3 outposts: next outpost-port feed tick (a DT.OUTPOST_FEED_T multiple); derived, never saved or hashed
var _open := {}                  # vessel id -> its t0: what is left of its way is open (_way_clear); derived, never saved or hashed
var _open_ver: Array = []        # the water _open belongs to (Lines.water_of)
var _way_ok := {}                # a ship line's points -> its check (line_check, Lines.check_kept); derived, never saved or hashed
var _way_seen: Array = []        # ... and the water it was made for
var _legs = LegMemo.new()   # the legs of ship routes and what each answered; derived, never saved or hashed
var _ahead: Array = []           # look_ahead: line ids, then -vessel ids still to follow, last first; derived, never saved or hashed
var _ahead_at := -1              # ... and the recheck they are for
var _sim_ev: Array = []
var _view_ev: Array = []

func _init() -> void:
	if ResourceLoader.exists(WATER_ROUTE_PATH):
		water = load(WATER_ROUTE_PATH)
	else:
		water = Lines.LegWater.new()

## An id once given out is state too: with the last port gone a loaded game would hand the same ids out again, another
## id than on the machine that played on, and an old trade route would take the new harbour over.
func has_state() -> bool:
	return next_id > 1 or not ports.is_empty() or not lines.is_empty() or not vessels.is_empty() \
		or not arrivals.is_empty() or not freight.is_empty()

# ---------------------------------------------------------------------------------------------------- helpers

func _new_id() -> int:
	var i := next_id
	next_id += 1
	return i

func _now(sim) -> int:
	return int(sim.tick)

func _view(e: Dictionary) -> void:
	_view_ev.append(e)
	if _view_ev.size() > VIEW_CAP:
		_view_ev.remove_at(0)

func take_sim_events() -> Array:
	var a := _sim_ev
	_sim_ev = []
	return a

func take_view_events() -> Array:
	var a := _view_ev
	_view_ev = []
	return a

func _sorted(d: Dictionary) -> Array:
	var k := d.keys()
	k.sort()
	return k

## The other end of a line from port `at`.
static func _other(l: Dictionary, at: int) -> int:
	return int(l.b) if at == int(l.a) else int(l.a)

## Does port `at` load goods on this line? (a one-way line loads only at its home end)
static func _loads_at(l: Dictionary, at: int) -> bool:
	var d := int(l.dir)
	if d == 2:
		return true
	return at == (int(l.b) if d == 1 else int(l.a))

static func _home_of(l: Dictionary) -> int:
	return int(l.b) if int(l.dir) == 1 else int(l.a)

func _based_at(port_id: int) -> int:
	var n := 0
	for id in vessels:
		if int(vessels[id].home) == port_id:
			n += 1
	return n

## navy-n11: the berths taken at port `port_id`: its freight vessels, plus at an airport the military planes based there
## (Air.based_at). One count both ways: a full field refuses a new freight plane (R_BERTHS) and a new military plane
## (Air.berth_refusal -> B.E_PORT_FULL). Docks and harbours count freight vessels only: warships are never based at a
## port (army.base stays 0 for ships; a ship squad is "in port" by any own dock or harbour, army.NAVY_HOME_R).
func berths_taken(sim, port_id: int) -> int:
	var n := _based_at(port_id)
	if sim != null and ports.has(port_id) and int(ports[port_id].kind) == DT.P_AIRPORT:
		var a = sim.get("army")
		if a != null:
			n += Air.based_at(a, port_id)
	return n

func _refresh_due() -> void:
	var due: int = FAR
	var sailing := false
	for id in vessels:
		var v: Dictionary = vessels[id]
		due = mini(due, int(v.t1))
		if int(v.st) == Vessel.ST_SAILING:
			sailing = true
	for a in arrivals:
		due = mini(due, int(a.t1))
	var blocked := false
	for id in lines:
		if int(lines[id].state) != Lines.ST_OK:
			blocked = true
			break
	if not (sailing or blocked):
		chk_at = FAR
	next_due = mini(mini(due, chk_at), feed_at)

## Lines need watching (a vessel left, a line blocked): the next RECHECK multiple after `now`.
func _arm_check(now: int) -> void:
	if chk_at >= FAR:
		chk_at = (now / DT.RECHECK + 1) * DT.RECHECK

# ---------------------------------------------------------------------------------------------------- ports

func add_port(sim, pid: int, kind: int, bid: int, berth: Vector2i, land: Vector2i, owner := 0, stock_side := true) -> int:
	var id := _new_id()
	ports[id] = {"id": id, "pid": pid, "kind": kind, "bid": bid, "berth": berth, "land": land, "owner": owner,
		"side": 1 if stock_side else 0, "buf": Defs.zeros(), "cap": int(DT.PORT_BUF.get(kind, 0)),
		"berths": int(DT.PORT_BERTHS.get(kind, 0))}
	var ob := _claim_of(sim, pid, bid)
	if ob > 0:                                  # v0.2.3 outposts: in an own claim = an outpost-side port, fed by its store
		ports[id]["ob"] = ob
		ports[id].side = 0
		_arm_feed((_now(sim) if sim != null else 0) - 1)     # this tick's step is still to come, as after a load
	version += 1
	_refresh_due()
	return id

## v0.2.3 outposts (lane v023-outport): the bid of the builder's own outpost whose claim holds building `bid`'s
## footprint, else 0. A footprint with any tile in the home square is an ordinary port (home ports are unchanged);
## otherwise the first footprint tile (row order) inside an own claim names the outpost. Called once, on add_port.
func _claim_of(sim, pid: int, bid: int) -> int:
	if sim == null or bid <= 0 or not ("players" in sim) or pid < 0 or pid >= sim.players.size():
		return 0
	var pl = sim.players[pid]
	if pl == null or not ("colony" in pl):   # test fakes: a player without a colony
		return 0
	var c = pl.colony
	if c == null or not c.has_method("building"):
		return 0
	var b = c.building(bid)
	if b == null:
		return 0
	var ob := 0
	for oy in int(b.h):
		for ox in int(b.w):
			var t := Vector2i(posmod(int(b.x) + ox, Defs.WORLD_W), int(b.y) + oy)
			if Defs.tile_dist(t, c.home) <= Defs.COLONY_RADIUS:
				return 0
			if ob == 0:
				var o: int = Outposts.outpost_at(c, t)
				if o > 0:
					ob = o
	return ob

## The outpost (building id) whose store feeds this port, 0 = an ordinary port.
func outpost_of_port(port_id: int) -> int:
	return int(ports.get(port_id, {}).get("ob", 0))

## Outpost ports exist and no feed is armed: the next feed is the first DT.OUTPOST_FEED_T multiple AFTER tick `after`
## (the last tick run or running). None left: never. Invariant (so a load can derive it): while outpost ports exist,
## feed_at is the first multiple after the last tick run.
func _arm_feed(after: int) -> void:
	var any := false
	for id in ports:
		if int(ports[id].get("ob", 0)) != 0:
			any = true
			break
	if not any:
		feed_at = FAR
	elif feed_at >= FAR:
		feed_at = after - posmod(after, DT.OUTPOST_FEED_T) + DT.OUTPOST_FEED_T

func port(port_id: int) -> Dictionary:
	return ports.get(port_id, {})

## v0.2.3 (lane v023-wire, read helper for the view / UI lanes): a port's display name, "Harbour 2": the kind's name
## (DT.PORT_NAMES) and its number among its owner's ports of that kind, in id order (1 = the first one built; the
## numbers close up when one goes). A pid's only port of a kind is still "Dock 1", so names never change when a second
## is built. "" for an unknown id. Pure read.
func port_name(port_id: int) -> String:
	var p: Dictionary = ports.get(port_id, {})
	if p.is_empty():
		return ""
	var k := 0
	for id in _sorted(ports):
		var q: Dictionary = ports[id]
		if int(q.pid) == int(p.pid) and int(q.kind) == int(p.kind):
			k += 1
			if int(id) == port_id:
				break
	return "%s %d" % [String(DT.PORT_NAMES.get(int(p.kind), "Port")), k]

func port_of_building(bid: int) -> int:
	for id in ports:
		if int(ports[id].bid) == bid:
			return int(id)
	return 0

func ports_of(pid: int) -> Array:
	var out: Array = []
	for id in _sorted(ports):
		if int(ports[id].pid) == pid:
			out.append(ports[id])
	return out

func set_port_owner(port_id: int, owner: int) -> void:
	if ports.has(port_id):
		ports[port_id].owner = owner
		version += 1

func set_port_stock_side(port_id: int, on: bool) -> void:
	if ports.has(port_id) and int(ports[port_id].get("ob", 0)) != 0:
		return                                  # v0.2.3 outposts: a claim port stays outpost-side (no store needed)
	if ports.has(port_id):
		ports[port_id].side = 1 if on else 0
		version += 1

## Placement helper: any tile in or edge-adjacent to the footprint is a bridge deck (World.is_deck, the one predicate).
static func touches_deck(world, pos: Vector2i, size: Vector2i) -> bool:
	if world == null:
		return false
	var decks = world.get("decks")   # a world without the bridges table has no decks
	if typeof(decks) != TYPE_DICTIONARY or decks.is_empty():
		return false
	for y in range(pos.y - 1, pos.y + size.y + 1):
		for x in range(pos.x - 1, pos.x + size.x + 1):
			var cx := x < pos.x or x >= pos.x + size.x
			var cy := y < pos.y or y >= pos.y + size.y
			if cx and cy:
				continue           # corners are not edge-adjacent
			if world.is_deck(x, y):
				return true
	return false

func remove_port(sim, bid: int) -> void:
	var pid_ := port_of_building(bid)
	if pid_ == 0:
		return
	var p: Dictionary = ports[pid_]
	var now := _now(sim)
	var ob := int(p.get("ob", 0))
	if ob != 0:                                 # v0.2.3 outposts: a claim port's buffer goes back to its outpost first
		var c = Cargo.col(sim, int(p.pid))
		if c != null:
			for r in Defs.RES_COUNT:
				var n := int(p.buf[r])
				if n > 0:
					p.buf[r] = n - int(Outposts.store_add(c, ob, r, n))
	Cargo.to_stock(sim, int(p.pid), p.buf, lost)
	var dead_lines := {}
	for lid in lines:
		var l: Dictionary = lines[lid]
		if int(l.a) == pid_ or int(l.b) == pid_:
			dead_lines[int(lid)] = true
	for vid in _sorted(vessels):
		var v: Dictionary = vessels[vid]
		if v.has("go") and dead_lines.has(int(v.line)):
			v.erase("go")                                   # taken off the line already: the line's end is not its own
			_keep_from(v)
			v.line = 0
		var on_dead := dead_lines.has(int(v.line))
		var mine := on_dead or int(v.at) == pid_ or int(v.to) == pid_ or int(v.home) == pid_
		if not mine:
			continue
		var at := int(v.at)
		if at != 0 and at != pid_ and ports.has(at):
			_unload_and_remove(sim, v, ports[at])          # idle at the far end: unload there, removed
		else:
			_lose(sim, v, now)                              # docked here or underway: lost
	for lid in dead_lines:
		lines.erase(lid)
	ports.erase(pid_)
	if ob != 0:
		_arm_feed(now)
	version += 1
	_refresh_due()

## Its line goes while it is at sea: it keeps the port it left ("fp"), for _adrift_back. One already turned back needs none.
func _keep_from(v: Dictionary) -> void:
	if int(v.st) == Vessel.ST_SAILING and int(v.wait) == 0 and lines.has(int(v.line)):
		v["fp"] = _other(lines[int(v.line)], int(v.to))

## A vessel lost (its port destroyed): hold back to stock, a hero aboard lands nearby.
func _lose(sim, v: Dictionary, now: int) -> void:
	_fr_cancel(sim, v)                         # v023-freight3: the goods never arrived: the buyer is refunded
	_fr_retire(sim, v)
	Cargo.to_stock(sim, int(v.pid), v.hold, lost)
	if int(v.hero) != 0:
		var at := Vessel.tile_of(v, now)
		var land := _land_near(sim, at)
		if land.x < 0:
			var h: Dictionary = ports.get(int(v.home), {})
			land = h.land if not h.is_empty() else at
		_sim_ev.append({"k": "hero_land", "pid": int(v.hero) - 1, "tile": land})
		v.hero = 0
	_view({"k": "lost", "v": int(v.id), "tick": now})
	vessels.erase(int(v.id))

## Unload a docked vessel at port p (leftovers to stock or lost), its hero lands on the port, the vessel is removed.
func _unload_and_remove(sim, v: Dictionary, p: Dictionary) -> void:
	var n := Cargo.put(sim, p, v.hold)
	if n > 0:
		_log_freight(sim, v, n)
	Cargo.to_stock(sim, int(p.pid), v.hold, lost)
	_fr_deliver(sim, v)                        # v023-freight3: unloaded where it docked: the carrier is paid
	_fr_retire(sim, v)
	if int(v.hero) != 0:
		_sim_ev.append({"k": "hero_land", "pid": int(v.hero) - 1, "tile": p.land})
		v.hero = 0
	_view({"k": "lost", "v": int(v.id), "tick": int(sim.tick)})
	vessels.erase(int(v.id))

## Nearest non-water tile within LAND_R (ring by ring, fixed scan order), else (-1, -1). terrain_peek only.
func _land_near(sim, at: Vector2i) -> Vector2i:
	var w = sim.world
	if w == null:
		return Vector2i(-1, -1)
	for r in LAND_R + 1:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var y := at.y + dy
				if y < 0 or y >= Defs.WORLD_H:
					continue
				var x := posmod(at.x + dx, Defs.WORLD_W)
				if int(w.terrain_peek(x, y)) != Defs.Terrain.WATER:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

# ---------------------------------------------------------------------------------------------------- lines

func line(line_id: int) -> Dictionary:
	return lines.get(line_id, {})

func lines_of(pid: int) -> Array:
	var out: Array = []
	for id in _sorted(lines):
		if int(lines[id].pid) == pid:
			out.append(lines[id])
	return out

func vessel(id: int) -> Dictionary:
	return vessels.get(id, {})

func vessels_of(pid: int) -> Array:
	var out: Array = []
	for id in _sorted(vessels):
		if int(vessels[id].pid) == pid:
			out.append(vessels[id])
	return out

func buffer_of(port_id: int) -> Array:
	return ports[port_id].buf if ports.has(port_id) else Defs.zeros()

func hold_units(v: Dictionary) -> int:
	return Vessel.hold_units(v)

func hero_aboard(pid: int) -> int:
	for id in vessels:
		if int(vessels[id].hero) == pid + 1:
			return int(id)
	return 0

## Re-validate a line now: ports present, port kinds, route (water seam / air range). 0 = ok.
func line_check(sim, line_id: int) -> int:
	if not lines.has(line_id):
		return Lines.R_NO_LINE
	var l: Dictionary = lines[line_id]
	if not ports.has(int(l.a)) or not ports.has(int(l.b)):
		return Lines.R_NO_PORT
	var pk: Array = DT.vdef(int(l.v)).get("ports", [])
	if not pk.has(int(ports[int(l.a)].kind)) or not pk.has(int(ports[int(l.b)].kind)):
		return Lines.R_KIND
	return Lines.check_kept(sim.world, water, int(l.v), l.pts, _way_seen, _way_ok, WAY_KEEP + lines.size(), _legs)

func apply_line(sim, p: int, cmd: Dictionary) -> int:
	last_reason = _apply_line(sim, p, cmd)
	return last_reason

func _apply_line(sim, p: int, cmd: Dictionary) -> int:
	var a := int(cmd.get("a", 0))
	var b := int(cmd.get("b", 0))
	if not ports.has(a) or not ports.has(b):
		return Lines.R_NO_PORT
	var pa: Dictionary = ports[a]
	var pb: Dictionary = ports[b]
	if int(pa.pid) != p or int(pb.pid) != p:
		return Lines.R_NOT_YOURS
	if a == b:
		return Lines.R_SAME
	var vk := int(cmd.get("v", 0))
	var vd := DT.vdef(vk)
	if vd.is_empty():
		return Lines.R_KIND
	var pk: Array = vd.get("ports", [])
	if not pk.has(int(pa.kind)) or not pk.has(int(pb.kind)):
		return Lines.R_KIND
	if lines_of(p).size() >= DT.MAX_LINES:
		return Lines.R_LINES
	var dir := int(cmd.get("dir", 0))
	if dir < 0 or dir > 2:
		return Lines.R_TAMPERED
	var res: Array = []
	var raw_res = cmd.get("res", [])
	if typeof(raw_res) != TYPE_ARRAY or raw_res.size() > Defs.RES_COUNT:
		return Lines.R_TAMPERED
	for r in raw_res:
		if typeof(r) != TYPE_INT and typeof(r) != TYPE_FLOAT:
			return Lines.R_TAMPERED
		var ri := int(r)
		if ri < 0 or ri >= Defs.RES_COUNT:
			return Lines.R_TAMPERED
		if bool(vd.get("light_only", false)) and not DT.is_light(ri):
			return Lines.R_LIGHT
		if not res.has(ri):
			res.append(ri)
	res.sort()
	var n := int(cmd.get("n", 1))
	var home := b if dir == 1 else a
	if n < 1 or berths_taken(sim, home) + n > int(ports[home].berths):
		return Lines.R_BERTHS
	var pts: Array
	if bool(vd.get("air", false)):
		pts = AirRoute.route(pa.berth, pb.berth)
	else:
		pts = Lines.pts_from_cmd(cmd.get("pts", []))
		if pts.size() < 2 or pts[0] != pa.berth or pts[pts.size() - 1] != pb.berth:
			return Lines.R_TAMPERED
	var rc := Lines.check_route(sim.world, water, vk, pts)
	if rc != Lines.R_OK:
		return rc
	if not Cargo.pay(sim, p, vd.get("cost", []), n):
		return Lines.R_COST
	var id := _new_id()
	var l := Lines.make(id, p, a, b, vk, res, dir, pts, int(cmd.get("op", 0)))
	l.erase("chk")
	lines[id] = l
	for i in n:
		_spawn(sim, l, home)
	version += 1
	_refresh_due()
	return Lines.R_OK

func _spawn(sim, l: Dictionary, home: int) -> Dictionary:
	var now := _now(sim)
	var v := Vessel.make(_new_id(), int(l.pid), int(l.v), int(l.id), home, ports[home].berth, now)
	v.t1 = now + 1           # looks for cargo on the next tick
	vessels[int(v.id)] = v
	return v

func apply_vessel(sim, p: int, cmd: Dictionary) -> int:
	last_reason = _apply_vessel(sim, p, cmd)
	return last_reason

func _apply_vessel(sim, p: int, cmd: Dictionary) -> int:
	var lid := int(cmd.get("line", 0))
	if not lines.has(lid):
		return Lines.R_NO_LINE
	var l: Dictionary = lines[lid]
	if int(l.pid) != p:
		return Lines.R_NOT_YOURS
	var home := _home_of(l)
	if not ports.has(home):
		return Lines.R_NO_PORT
	if berths_taken(sim, home) + 1 > int(ports[home].berths):
		return Lines.R_BERTHS
	if not Cargo.pay(sim, p, DT.vdef(int(l.v)).get("cost", []), 1):
		return Lines.R_COST
	_spawn(sim, l, home)
	version += 1
	_refresh_due()
	return Lines.R_OK

func apply_line_del(sim, p: int, cmd: Dictionary) -> int:
	var lid := int(cmd.get("line", 0))
	if not lines.has(lid):
		last_reason = Lines.R_NO_LINE
		return last_reason
	if int(lines[lid].pid) != p:
		last_reason = Lines.R_NOT_YOURS
		return last_reason
	for vid in _sorted(vessels):
		var v: Dictionary = vessels[vid]
		if int(v.line) != lid:
			continue
		if int(v.st) == Vessel.ST_SAILING:
			_keep_from(v)
			v.line = 0                                 # finishes the leg, unloads, then goes
			v.erase("go")
		elif ports.has(int(v.at)):
			_unload_and_remove(sim, v, ports[int(v.at)])
	lines.erase(lid)
	version += 1
	_refresh_due()
	last_reason = Lines.R_OK
	return last_reason

## Does vessel v work on line `lid`? One that was taken off under way (v.go) keeps the line's id until it lands, so a new
## block turns it back like the others, but it no longer counts as the line's.
static func works_on(v: Dictionary, lid: int) -> bool:
	return int(v.line) == lid and not v.has("go")

## reach-3: may player p take one vessel off line `lid`? (the lines window asks the same function)
func vessel_del_code(p: int, lid: int) -> int:
	if not lines.has(lid):
		return Lines.R_NO_LINE
	if int(lines[lid].pid) != p:
		return Lines.R_NOT_YOURS
	var n := 0
	for vid in vessels:
		if works_on(vessels[vid], lid):
			n += 1
	return Lines.R_LAST if n <= 1 else Lines.R_OK

## The vessel that leaves line `lid`: a docked one (lowest id), else the one that gets home first: those bound for their
## home port by arrival, then those on the way out by arrival (they all still have the way back to go). 0 = none.
func vessel_to_go(lid: int) -> int:
	var best := 0
	var bh := 0
	var bt := 0
	for vid in _sorted(vessels):
		var v: Dictionary = vessels[vid]
		if not works_on(v, lid):
			continue
		if int(v.st) != Vessel.ST_SAILING:
			if ports.has(int(v.at)):
				return int(vid)
			continue
		var h := 0 if int(v.to) == int(v.home) else 1
		if best == 0 or h < bh or (h == bh and int(v.t1) < bt):
			best = int(vid)
			bh = h
			bt = int(v.t1)
	return best

## reach-3: one vessel off a line, treated as "Delete line" treats each of its vessels: a docked one unloads where it is
## and goes, one under way finishes its leg, unloads, then goes. Like there, nothing of its price comes back.
func apply_vessel_del(sim, p: int, cmd: Dictionary) -> int:
	var lid := int(cmd.get("line", 0))
	last_reason = vessel_del_code(p, lid)
	if last_reason != Lines.R_OK:
		return last_reason
	var vid := vessel_to_go(lid)
	if vid == 0:                                       # cannot happen: a vessel is under way or at a port
		last_reason = Lines.R_NO_PORT
		return last_reason
	var v: Dictionary = vessels[vid]
	if int(v.st) == Vessel.ST_SAILING:
		v["go"] = 1                                    # leaves the line when it lands (_arrive)
	else:
		_unload_and_remove(sim, v, ports[int(v.at)])
	version += 1
	_refresh_due()
	return last_reason

func set_line_operator(line_id: int, op: int) -> void:
	if lines.has(line_id):
		lines[line_id].op = op
		version += 1

func set_line_rate(line_id: int, rate: int) -> void:
	if lines.has(line_id):
		lines[line_id].rate = maxi(0, rate)
		version += 1

func freight_quote(line_id: int, units: int) -> int:
	if not lines.has(line_id) or units <= 0:
		return 0
	var l: Dictionary = lines[line_id]
	var u := (units + DT.LOAD_UNIT - 1) / DT.LOAD_UNIT
	var fee := int(l.rate) * u
	for e in [int(l.a), int(l.b)]:
		if ports.has(e) and int(ports[e].owner) != 0:
			fee += DT.PORT_FEE * u
	return fee

func freight_trim(upto_seq: int) -> void:
	var keep: Array = []
	for f in freight:
		if int(f.seq) > upto_seq:
			keep.append(f)
	freight = keep
	ftrim = clampi(upto_seq, ftrim, fseq)

## perf-late: deliveries in the log (seq ftrim+1..fseq). The full log grew by one entry per delivery for ever (7148
## entries, ~45% of a day-26 friends-server save); only the newest of each line was ever read (lines panel "Last
## shipment"), so the log keeps just that one, and this count stands in for the old freight.size().
## State hashes differ from builds with the full log all the same: canonical() also hashes each entry still in the log.
func freight_count() -> int:
	return fseq - ftrim

## perf-late: line lid's newest logged delivery ({} = none since the last trim).
func freight_last(lid: int) -> Dictionary:
	for i in range(freight.size() - 1, -1, -1):
		if int(freight[i].line) == lid:
			return freight[i]
	return {}

## perf-late: keeps only the newest entry of each line (entries stay in seq order).
static func _freight_compact(fl: Array) -> Array:
	var seen := {}
	var out: Array = []
	for i in range(fl.size() - 1, -1, -1):
		var l := int(fl[i].line)
		if not seen.has(l):
			seen[l] = true
			out.append(fl[i])
	out.reverse()
	return out

func _log_freight(sim, v: Dictionary, units: int) -> void:
	var lid := int(v.line)
	var op := int(lines[lid].op) if lines.has(lid) else 0
	fseq += 1
	for i in freight.size():
		if int(freight[i].line) == lid:
			freight.remove_at(i)   # perf-late: the line's older delivery leaves the log (one entry per line)
			break
	freight.append({"seq": fseq, "line": lid, "op": op, "pid": int(v.pid), "units": units,
		"fee": freight_quote(lid, units), "tick": int(sim.tick)})

# ---------------------------------------------------------------------------------------------------- hero

func apply_board(sim, p: int, cmd: Dictionary, hero_tile: Vector2i) -> int:
	last_reason = _apply_board(sim, p, cmd, hero_tile)
	return last_reason

func _apply_board(sim, p: int, cmd: Dictionary, hero_tile: Vector2i) -> int:
	var at := int(cmd.get("port", 0))
	var to := int(cmd.get("to", 0))
	if not ports.has(at) or not ports.has(to):
		return Lines.R_NO_PORT
	var pp: Dictionary = ports[at]
	if int(pp.pid) != p:
		return Lines.R_NOT_YOURS
	if hero_aboard(p) != 0:
		return Lines.R_ABOARD
	if Vessel.leg_len(hero_tile, pp.land) > DT.BOARD_R and Vessel.leg_len(hero_tile, pp.berth) > DT.BOARD_R:
		return Lines.R_HERO_FAR
	for vid in _sorted(vessels):
		var v: Dictionary = vessels[vid]
		if int(v.pid) != p or int(v.at) != at or int(v.hero) != 0 or int(v.st) == Vessel.ST_SAILING:
			continue
		if not lines.has(int(v.line)) or int(lines[int(v.line)].state) != Lines.ST_OK:
			continue
		var l: Dictionary = lines[int(v.line)]
		if _other(l, at) != to or int(DT.vdef(int(v.kind)).get("people", 0)) <= 0:
			continue
		v.hero = p + 1
		_sim_ev.append({"k": "hero_board", "pid": p, "v": int(v.id)})
		if int(v.st) == Vessel.ST_SLEEPING:
			v.t1 = _now(sim) + 1
		version += 1
		_refresh_due()
		return Lines.R_OK
	return Lines.R_NO_VESSEL

# ---------------------------------------------------------------------------------------------------- letters

static func letter_ticks(mode: int, pts: Array) -> int:
	return Vessel.route_len(pts) * int(DT.LETTER_TPT.get(mode, 10))

func _first_port(pid: int, kinds: Array) -> int:
	for id in _sorted(ports):
		var p: Dictionary = ports[id]
		if int(p.pid) == pid and kinds.has(int(p.kind)):
			return int(id)
	return 0

func _letter(sim, from: int, to: int, mode: int, n: int, raw_pts) -> Dictionary:
	var out := {"ok": false, "reason": 0, "from_port": 0, "to_port": 0, "ticks": 0, "cap": int(DT.GIFT_CAP.get(mode, 0))}
	if not DT.MODE_VESSEL.has(mode):
		out.reason = Lines.R_MODE
		return out
	var kinds := DT.mode_ports(mode)
	var fp := _first_port(from, kinds)
	if fp == 0:
		out.reason = Lines.R_NO_PORT
		return out
	var tp := _first_port(to, kinds)
	if tp == 0:
		out.reason = Lines.R_THEIR_PORT
		return out
	out.from_port = fp
	out.to_port = tp
	if n < 0 or n > int(out.cap):
		out.reason = Lines.R_GIFT
		return out
	var vk := int(DT.MODE_VESSEL[mode])
	var pts: Array
	if mode == DT.M_PLANE:
		pts = AirRoute.route(ports[fp].berth, ports[tp].berth)
	elif typeof(raw_pts) == TYPE_ARRAY and not raw_pts.is_empty() and typeof(raw_pts[0]) == TYPE_VECTOR2I:
		pts = raw_pts
	else:
		pts = Lines.pts_from_cmd(raw_pts)
	if pts.size() < 2 or pts[0] != ports[fp].berth or pts[pts.size() - 1] != ports[tp].berth:
		out.reason = Lines.R_TAMPERED
		return out
	var rc := Lines.check_route(sim.world, water, vk, pts)
	if rc != Lines.R_OK:
		out.reason = rc
		return out
	out.ok = true
	out.ticks = letter_ticks(mode, pts)
	return out

func apply_ship_letter(sim, p: int, cmd: Dictionary) -> Dictionary:
	var r := _letter(sim, p, int(cmd.get("to", -1)), int(cmd.get("mode", 0)), int(cmd.get("n", 0)), cmd.get("pts", []))
	last_reason = int(r.reason)
	return r

func ship_letter_ok(sim, from: int, to: int, mode: int, n: int, pts: Array) -> int:
	return int(_letter(sim, from, to, mode, n, pts).reason)

# ---------------------------------------------------------------------------------------------------- migrants

## nc, ne (v023-simfix): how many of the n are children and elders (they land as such); kept only when not both 0, so an
## all-adult group saves and hashes exactly as before.
func migrant_ship(sim, pid: int, n: int, nc: int = 0, ne: int = 0) -> bool:
	var hp := _first_port(pid, [DT.P_HARBOUR])
	if hp == 0 or n <= 0:
		return false
	var id := _new_id()
	var now := _now(sim)
	var r := {"id": id, "pid": pid, "n": n, "port": hp, "tile": ports[hp].land, "t1": now + DT.ARRIVE_TICKS}
	_ages_in(r, nc, ne)
	arrivals.append(r)
	_view({"k": "arrival", "id": id, "port": hp, "tick": now})
	version += 1
	_refresh_due()
	return true

# ---------------------------------------------------------------------------------------------------- hauling

func haul_target(_sim, pid: int, tile: Vector2i, res: int, storage_dist: int) -> int:
	var best := 0
	var bd := 1 << 30
	for id in _sorted(ports):
		var p: Dictionary = ports[id]
		if int(p.pid) != pid or int(p.side) != 0 or Cargo.buf_room(p) <= 0 or p.has("ob"):
			continue                            # v0.2.3: a claim port is fed by its outpost store, never hauled to
		var d := Vessel.leg_len(tile, p.land)
		if d > DT.HAUL_R or d >= bd:
			continue
		var live := false
		for lid in lines:
			var l: Dictionary = lines[lid]
			if int(l.state) == Lines.ST_OK and (int(l.a) == int(id) or int(l.b) == int(id)) \
					and _loads_at(l, int(id)) and Lines.carries(l, res):
				live = true
				break
		if live:
			best = int(id)
			bd = d
	if best == 0:
		return 0
	if storage_dist < 0 or storage_dist > 3 * bd:
		return best
	return 0

func buffer_add(sim, port_id: int, res: int, n: int) -> int:
	if not ports.has(port_id) or n <= 0 or res < 0 or res >= Defs.RES_COUNT:
		last_reason = Lines.R_NO_PORT if not ports.has(port_id) else Lines.R_OK
		return 0
	var p: Dictionary = ports[port_id]
	var k := mini(n, Cargo.buf_room(p))
	if k <= 0:
		last_reason = Lines.R_PORT_FULL
		return 0
	p.buf[res] = int(p.buf[res]) + k
	_wake_port(sim, port_id)
	version += 1
	last_reason = Lines.R_OK
	return k

func port_take(port_id: int, res: int, n: int) -> int:
	if not ports.has(port_id) or n <= 0 or res < 0 or res >= Defs.RES_COUNT:
		return 0
	var buf: Array = ports[port_id].buf
	var k := mini(n, int(buf[res]))
	buf[res] = int(buf[res]) - k
	if k > 0:
		version += 1
	return k

## Sleeping vessels docked on a line that touches this port look again next tick.
func _wake_port(sim, port_id: int) -> void:
	var t := _now(sim) + 1
	for vid in vessels:
		var v: Dictionary = vessels[vid]
		if int(v.st) != Vessel.ST_SLEEPING or int(v.at) == 0 or int(v.wait) != 0:
			continue
		var l: Dictionary = lines.get(int(v.line), {})
		if l.is_empty() or (int(l.a) != port_id and int(l.b) != port_id):
			continue
		if int(v.t1) > t:
			v.t1 = t
	_refresh_due()

# ---------------------------------------------------------------------------------------------------- step

func step(sim) -> void:
	var now := _now(sim)
	if not arrivals.is_empty():
		var keep: Array = []
		for a in arrivals:
			if int(a.t1) <= now:
				_sim_ev.append({"k": "migrants", "pid": int(a.pid), "n": int(a.n), "tile": a.tile,
					"nc": int(a.get("nc", 0)), "ne": int(a.get("ne", 0))})
				version += 1
			else:
				keep.append(a)
		arrivals = keep
	if feed_at <= now:
		_feed(sim, now)
		feed_at = (now / DT.OUTPOST_FEED_T + 1) * DT.OUTPOST_FEED_T
	for vid in vessels.keys():
		if not vessels.has(vid):
			continue
		var v: Dictionary = vessels[vid]
		var guard := 0
		while int(v.t1) <= now and guard < 8 and vessels.has(vid):
			_act(sim, v, now)
			guard += 1
	if chk_at <= now:
		_recheck(sim, now)
		chk_at = (now / DT.RECHECK + 1) * DT.RECHECK
	_refresh_due()

## v0.2.3 outposts (lane v023-outport): every claim port (id order) takes from its outpost's store up to
## DT.OUTPOST_FEED_N units of each good (good id order) that a live line loads there, while its buffer has room.
## Goods no line loads stay in the store (porters may walk them home). Docked sleepers wake when goods came.
func _feed(sim, _now_t: int) -> void:
	for id in _sorted(ports):
		var p: Dictionary = ports[id]
		var ob := int(p.get("ob", 0))
		if ob == 0:
			continue
		var room := Cargo.buf_room(p)
		if room <= 0:
			continue
		var live: Array = []
		for lid in _sorted(lines):
			var l: Dictionary = lines[lid]
			if int(l.state) == Lines.ST_OK and (int(l.a) == int(id) or int(l.b) == int(id)) and _loads_at(l, int(id)):
				live.append(l)
		if live.is_empty():
			continue
		var c = Cargo.col(sim, int(p.pid))
		if c == null:
			continue
		var st: Dictionary = Outposts.store_of(c, ob)
		if st.is_empty():
			continue
		var moved := 0
		for r in Defs.RES_COUNT:
			if room <= 0:
				break
			var have := int(st.get(r, 0))
			if have <= 0:
				continue
			var carried := false
			for l in live:
				if Lines.carries(l, r):
					carried = true
					break
			if not carried:
				continue
			var k: int = Outposts.store_take(c, ob, r, mini(mini(DT.OUTPOST_FEED_N, have), room))
			if k > 0:
				p.buf[r] = int(p.buf[r]) + k
				room -= k
				moved += k
		if moved > 0:
			version += 1
			_wake_port(sim, int(id))

func _act(sim, v: Dictionary, now: int) -> void:
	match int(v.st):
		Vessel.ST_SAILING:
			_arrive(sim, v, now)
		Vessel.ST_UNLOADING:
			_unload(sim, v, now)
		Vessel.ST_LOADING:
			_consider(sim, v, now)
		_:
			_begin(sim, v, now)

func _arrive(sim, v: Dictionary, now: int) -> void:
	var to := int(v.to)
	var pts: Array = v.pts
	v.pts = [pts[pts.size() - 1]]
	Vessel.forget(v)
	v.at = to
	v.to = 0
	v.t0 = now
	v.erase("fp")
	if v.has("go"):                            # taken off its line under way: from here it has none
		v.erase("go")
		v.line = 0
	if not ports.has(to):                      # cannot happen (remove_port loses vessels bound there); be safe
		_lose(sim, v, now)
		return
	_view({"k": "enter", "v": int(v.id), "port": to, "tick": now})
	version += 1
	if int(v.hero) != 0:
		_sim_ev.append({"k": "hero_land", "pid": int(v.hero) - 1, "tile": ports[to].land})
		v.hero = 0
	if int(v.wait) != 0:                       # turned back by a block: keep the cargo
		_fr_cancel(sim, v)                      # v023-freight3: the trip did not arrive: refund, book again next time
		Vessel.manifest_clear(v)
		var bl: Dictionary = lines.get(int(v.line), {})
		if not bl.is_empty() and int(bl.state) != Lines.ST_OK:
			v.st = Vessel.ST_SLEEPING           # wait for the line (the recheck wakes it)
			v.t1 = FAR
			return
		v.wait = 0                              # cleared while coming back (or the line went): carry on
		if bl.is_empty() and Vessel.hold_units(v) > 0:   # reach-3: no line any more: unload like any arrival, the
			v.st = Vessel.ST_UNLOADING                    # goods were lost with the vessel before
			v.t1 = now + Vessel.load_ticks(Vessel.hold_units(v))
			return
		v.st = Vessel.ST_SLEEPING
		_begin(sim, v, now)
		return
	var u := Vessel.hold_units(v)
	if u > 0:
		v.st = Vessel.ST_UNLOADING
		v.t1 = now + Vessel.load_ticks(u)
	else:
		_after_unload(sim, v, now)

func _unload(sim, v: Dictionary, now: int) -> void:
	var p: Dictionary = ports[int(v.at)]
	var n := Cargo.put(sim, p, v.hold)
	if n > 0:
		_log_freight(sim, v, n)
		version += 1
	if Vessel.hold_units(v) > 0:
		if not lines.has(int(v.line)):          # an orphan (line deleted) never waits: the rest goes to stock
			Cargo.to_stock(sim, int(p.pid), v.hold, lost)
			_after_unload(sim, v, now)
			return
		var why := Lines.R_STORE_FULL if int(p.side) == 1 else Lines.R_DEST_FULL
		if int(v.wait) != why:
			v.wait = why
			v.w0 = now
		v.t1 = now + DT.RETRY
		return
	v.wait = 0
	_after_unload(sim, v, now)

func _after_unload(sim, v: Dictionary, now: int) -> void:
	_fr_deliver(sim, v)                        # v023-freight3: the goods arrived: escrow pays the carrier
	Vessel.manifest_clear(v)                   # v023-freight1: the trip is over (no-op without a manifest)
	if not lines.has(int(v.line)):
		_fr_retire(sim, v)
		vessels.erase(int(v.id))
		version += 1
		return
	_begin(sim, v, now)

## Docked at a port with an empty-or-partial hold: start loading what is here, or decide.
func _begin(sim, v: Dictionary, now: int) -> void:
	if not lines.has(int(v.line)):
		_after_unload(sim, v, now)
		return
	var l: Dictionary = lines[int(v.line)]
	var at := int(v.at)
	if int(l.state) != Lines.ST_OK:
		v.st = Vessel.ST_SLEEPING
		v.wait = int(l.reason)
		v.t1 = FAR
		return
	if _loads_at(l, at):
		var u0 := Vessel.hold_units(v)
		var got := Cargo.take(sim, ports[at], l, Vessel.cap_of(v) - u0, v.hold)
		if got > 0:
			if u0 == 0:
				v.w0 = now                      # the departure wait counts from the first goods aboard
			v.st = Vessel.ST_LOADING
			v.t1 = now + Vessel.load_ticks(got)
			version += 1
			return
	_consider(sim, v, now)

## Loading finished (or nothing to load): top up, then depart or wait.
func _consider(sim, v: Dictionary, now: int) -> void:
	var l: Dictionary = lines[int(v.line)] if lines.has(int(v.line)) else {}
	if l.is_empty():
		_after_unload(sim, v, now)
		return
	var at := int(v.at)
	var loads := _loads_at(l, at)
	if loads and int(v.st) == Vessel.ST_LOADING:
		var more := Cargo.take(sim, ports[at], l, Vessel.cap_of(v) - Vessel.hold_units(v), v.hold)
		if more > 0:
			v.t1 = now + Vessel.load_ticks(more)
			version += 1
			return
	var u := Vessel.hold_units(v)
	var cap := Vessel.cap_of(v)
	var go := false
	if int(v.hero) != 0:
		go = true
	elif not loads:
		go = true                                   # the far end of a one-way line: home, empty or not
	elif cap > 0 and u * 100 >= cap * DT.DEPART_PCT:
		go = true
	elif u > 0 and now - int(v.w0) >= DT.DEPART_WAIT:
		go = true
	elif u == 0 and cap > 0 and int(l.dir) == 2 and Cargo.avail(sim, ports[_other(l, at)], l):
		go = true                                   # a two-way line: fetch what waits at the other end
	if go:
		_depart(sim, v, l, now)
		return
	v.st = Vessel.ST_SLEEPING
	v.wait = 0
	var t: int = FAR
	if u > 0:
		t = int(v.w0) + DT.DEPART_WAIT
	var poll := int(ports[at].side) == 1 or (int(l.dir) == 2 and ports.has(_other(l, at)) and int(ports[_other(l, at)].side) == 1)
	if poll:
		t = mini(t, now + DT.SLEEP_POLL)
	v.t1 = maxi(t, now + 1)

func _depart(sim, v: Dictionary, l: Dictionary, now: int) -> void:
	var at := int(v.at)
	var dest := _other(l, at)
	var rc := line_check(sim, int(l.id))
	if rc != Lines.R_OK:
		_block(sim, l, rc, now)
		v.st = Vessel.ST_SLEEPING
		v.wait = rc
		v.t1 = FAR
		return
	# Fuel: planes always burn it; barges and ships burn it once their town is chartered (v023-freight3: a town
	# without a charter runs boats as before). Paid from the owner town's stock (a claim airport's plane burns home
	# fuel). Then a linked vessel books its load with the freight economy; it sails only once both are settled.
	var e = _fr_econ(sim, int(v.pid))
	var ln := _fr_line(e, v, l)
	# v023-freight4: in a chartered citizens town a linked vessel's crew are real people (host_colony.fr_crew): short
	# of them it waits at its berth ("Waiting for crew: 1 of 3"), and the goods in its hold are unmet freight demand.
	if ln >= 0:
		var host = _fr_host(sim, int(v.pid))
		var need := DT.freight_crew(int(v.kind))
		if host != null and need > 0:
			var hp: Dictionary = ports.get(int(v.home), {})
			var have: int = host.fr_crew(int(v.id), need, int(hp.get("bid", 0)))
			e.freight.crew_set(ln, have)
			if have < need:
				_fr_wait(v, Lines.R_NO_CREW, now)
				_fr_unmet(sim, e, v, now)            # after the wait: v counts as a crew-short vessel at its port
				return
	var f := 0
	if bool(DT.vdef(int(v.kind)).get("air", false)):
		# Fuel always comes from the owner's home colony stock, also for an airport in an outpost claim (outposts store no fuel).
		f = AirRoute.fuel_for(int(l.len))
	elif ln >= 0:
		f = DT.trip_fuel(int(v.kind), int(l.len))
	var c = Cargo.col(sim, int(v.pid))
	if f > 0 and (c == null or Cargo.stock_free(c, Defs.Res.FUEL) < f):
		_fr_wait(v, Lines.R_NO_FUEL, now)
		return
	var bk := -1
	var u := Vessel.hold_units(v)
	if ln >= 0 and u > 0:
		bk = e.freight.book_line(DE.ACC_GOV, ln, Vessel.slots_for(u), DE.CAT_GOV)
		if bk < 0:
			var own: bool = e.freight._payee(ln) == DE.ACC_GOV
			if bk == Freight.BOOK_NO_CASH and own:
				bk = -1                             # the town ships its own goods on its own line: unbilled, it sails
			else:
				_fr_wait(v, _fr_reason(bk), now)
				return
	if f > 0 and not Cargo.pay(sim, int(v.pid), [[Defs.Res.FUEL, f]], 1):
		if bk >= 0:
			e.freight.cancel(bk)                    # only the citizens' share was there: no trip, no charge
		_fr_wait(v, Lines.R_NO_FUEL, now)
		return
	burned += f
	if ln >= 0:
		e.freight.sailed(ln)                        # the day close bills this leg's fuel, dues and crew
	if bk >= 0:
		e.freight.load(bk)
		if not Vessel.book(v, DE.ACC_GOV, _fr_main(v), u, bk):
			e.freight.cancel(bk)                    # cannot happen (u fits the hold); never leave money in escrow
	var pts: Array = (l.pts as Array).duplicate()
	if at != int(l.a):
		pts.reverse()
	v.pts = pts
	v.tpt = int(DT.vdef(int(v.kind)).get("tpt", 10))
	Vessel.forget(v)
	v.st = Vessel.ST_SAILING
	v.t0 = now
	v.t1 = now + maxi(1, Vessel.leg_ticks(v))
	v.at = 0
	v.to = dest
	v.wait = 0
	v.w0 = now
	_view({"k": "leave", "v": int(v.id), "port": at, "tick": now})
	version += 1
	_arm_check(now)

# ------------------------------------------------------------------------------------- v023-freight3: freight money
# A vessel of a chartered town is linked to one freight line of its town's economy (sim/econ/freight.gd, ext = this
# vessel's transport line id) at its first departure after the charter: v.fl = that line. The town books each loaded
# departure (buyer the town, category GOV), the booking rides in the manifest, and arrival pays the carrier; a lost
# vessel or a trip turned back refunds it. Worlds without a charter never link (no "fl", nothing changes).

## Player pid's chartered economy, else null.
func _fr_econ(sim, pid: int):
	var c = Cargo.col(sim, pid)
	if c == null or not ("econ" in c) or c.econ == null or not c.econ.chartered():
		return null
	return c.econ

## The vessel's freight line, linking it now if it has none (-1: no economy, or a vessel that carries no freight).
func _fr_line(e, v: Dictionary, l: Dictionary) -> int:
	if e == null:
		return -1
	if v.has("fl"):
		var fl := int(v.fl)
		if fl >= 0 and fl < e.freight.ln_on.size() and e.freight.ln_on[fl] == 1:
			return fl
		v.erase("fl")                                # retired by the economy: a fresh line below
	var fk := _fr_kind(int(v.kind))
	if fk < 0:
		return -1
	var ln: int = e.freight.add_line(-1, fk, _fr_legs(v, l), int(l.len), true, int(l.id))
	if ln >= 0:
		v["fl"] = ln
	return ln

## v023-freight4: player pid's citizens host when the town has citizens (c.cit set), else null (crew stay abstract).
func _fr_host(sim, pid: int):
	var c = Cargo.col(sim, pid)
	if c == null or c.get("cit") == null or c.get("cit_host") == null or not c.cit_host.has_method("fr_crew"):
		return null
	return c.cit_host

## v023-freight4: a vessel that cannot sail for want of crew: the slots its hold needs are unmet demand, once a day
## per vessel (v.uw = the day last counted; saved). The freight economy also counts them at the home port.
func _fr_unmet(sim, e, v: Dictionary, now: int) -> void:
	var u := Vessel.hold_units(v)
	if u <= 0:
		return
	var d := now / Defs.DAY_TICKS
	if int(v.get("uw", -1)) == d:
		return
	v["uw"] = d
	var sl := Vessel.slots_for(u)
	e.market.freight_want(sl, DE.CAT_GOV)
	e.freight.port_unmet(int(v.home), sl)
	_fr_found(sim, e, v)

## v023-freight4 Job B: a family founds a freight company at v's home port when the economy says the port may
## (freight.found_ok: 3 day closes of unmet freight, the price pays the route, the caps). The company buys a real
## vessel the way the player does (a berth free, the vessel's goods: what the town store has is sold to it, the rest
## bought abroad, all at the national price) and puts it on the busiest unmet route at the port (the line with the
## most goods waiting for crew; ties: lowest line id). Runs inside the tick, fixed order: lockstep-safe.
func _fr_found(sim, e, v: Dictionary) -> void:
	var port := int(v.home)
	if not ports.has(port) or not e.freight.found_ok(port, int(v.get("fl", -1))):
		return
	var per := {}
	for id in _sorted(vessels):
		var w: Dictionary = vessels[id]
		if int(w.pid) == int(v.pid) and int(w.home) == port and int(w.st) == Vessel.ST_SLEEPING \
				and int(w.wait) == Lines.R_NO_CREW:
			per[int(w.line)] = int(per.get(int(w.line), 0)) + Vessel.hold_units(w)
	var best := -1
	var bu := 0
	for lid in _sorted(per):
		if int(per[lid]) > bu and lines.has(lid):
			bu = int(per[lid])
			best = int(lid)
	if best < 0 or berths_taken(sim, port) + 1 > int(ports[port].berths):
		return
	var l: Dictionary = lines[best]
	var kind := int(l.v)
	var fk := _fr_kind(kind)
	if fk < 0:
		return
	# fix13: the line must open before anything is founded, paid or spawned (add_line refusing it would leave a
	# company that paid for a vessel with no line, and a vessel with no "fl"). Same legs as the spawned vessel's.
	var legs := _fr_legs({"kind": kind}, l)
	if not e.freight.line_ok(fk, legs, int(l.len)):
		return
	var cost: Array = DT.vdef(kind).get("cost", [])
	var price: int = e.freight.vessel_price(cost)
	var c: int = e.freight.found_at(port, int(ports[port].kind), fk, e.freight.found_need(fk, price))
	if c < 0:
		return
	var col = Cargo.col(sim, int(v.pid))
	var town_m := 0
	for it in cost:
		var r := int(it[0])
		var got := 0
		if col != null:
			got = int(col.hand_out(r, mini(int(it[1]), Cargo.stock_free(col, r))))
		town_m += got * int(e.freight.goods_price(r))
	e.freight.pay_vessel(c, town_m, price - town_m)
	var nv := _spawn(sim, l, port)
	var ln: int = e.freight.add_line(c, fk, legs, int(l.len), true, int(l.id), price)
	if ln >= 0:
		nv["fl"] = ln
	else:
		push_error("Transport._fr_found: line refused after the checks (port %d, line %d)" % [port, int(l.id)])
	version += 1

## The freight economy's vessel kind for transport kind (barge 0, ship 1, plane 2; -1 = not a freight vessel).
static func _fr_kind(kind: int) -> int:
	match kind:
		DT.V_BARGE:
			return 0
		DT.V_SHIP:
			return 1
		DT.V_CARGO_PLANE:
			return 2
	return -1

## Legs a day vessel v sails on line l (the freight line's schedule).
static func _fr_legs(v: Dictionary, l: Dictionary) -> int:
	var kind := int(v.kind)
	var round_trip := 2 * (int(l.len) * int(DT.vdef(kind).get("tpt", 10)) + Vessel.load_ticks(Vessel.cap_of(v)))
	return clampi(2 * Defs.DAY_TICKS / maxi(1, round_trip), 1, 48)

## v023-freight4: the line a docked vessel's wait shows on the lines panel ("" = not waiting on its own): for now
## only the crew wait, with the live count.
func wait_text(sim, v: Dictionary) -> String:
	if int(v.st) != Vessel.ST_SLEEPING or int(v.wait) != Lines.R_NO_CREW:
		return ""
	var host = _fr_host(sim, int(v.pid))
	var have: int = host.fr_crew_count(int(v.id)) if host != null else 0
	return Lines.crew_text(have, DT.freight_crew(int(v.kind)))

## v023-freight4: the crew jobs of player pid's freight vessels, for the jobs board: [{v, kind, port, have, need}],
## ascending vessel id. Only linked vessels of a citizens town have crew jobs.
func crew_rows(sim, pid: int) -> Array:
	var out: Array = []
	var host = _fr_host(sim, pid)
	if host == null:
		return out
	for id in _sorted(vessels):
		var v: Dictionary = vessels[id]
		if int(v.pid) != pid or not v.has("fl"):
			continue
		var need := DT.freight_crew(int(v.kind))
		if need <= 0:
			continue
		out.append({"v": int(v.id), "kind": int(v.kind), "port": int(v.home), "have": host.fr_crew_count(int(v.id)),
			"need": need})
	return out

func _fr_wait(v: Dictionary, why: int, now: int) -> void:
	v.st = Vessel.ST_SLEEPING
	v.wait = why
	v.t1 = now + DT.RETRY

static func _fr_reason(bk: int) -> int:
	match bk:
		-1 - Freight.WHY_CAP:
			return Lines.R_FREIGHT_CAP
		-1 - Freight.WHY_COST:
			return Lines.R_FREIGHT_COST
		-1 - Freight.WHY_COVER:
			return Lines.R_FREIGHT_COVER
		Freight.BOOK_NO_CASH:
			return Lines.R_FREIGHT_UNPAID
	return Lines.R_NO_LINE

## The good the booking names: the largest in the hold (the lowest id on a tie).
static func _fr_main(v: Dictionary) -> int:
	var best := 0
	var hold: Array = v.hold
	for r in hold.size():
		if int(hold[r]) > int(hold[best]):
			best = r
	return best

func _fr_deliver(sim, v: Dictionary) -> void:
	var ids := Vessel.manifest_bookings(v)
	if ids.is_empty():
		return
	var e = _fr_econ(sim, int(v.pid))
	if e == null:
		return
	for id in ids:
		e.freight.deliver(int(id))

func _fr_cancel(sim, v: Dictionary) -> void:
	var ids := Vessel.manifest_bookings(v)
	if ids.is_empty():
		return
	var e = _fr_econ(sim, int(v.pid))
	if e == null:
		return
	for id in ids:
		e.freight.cancel(int(id))

## The vessel leaves service (lost, or its line gone): its freight line retires with it (v023-freight4: and its
## crew are free again).
func _fr_retire(sim, v: Dictionary) -> void:
	# fix13: crew are released by vessel id ("fcv" == vid), whether or not the vessel still has its line: a vessel
	# whose line link was dropped (_fr_line) keeps no crew on the books. With none hired this changes nothing.
	var host = _fr_host(sim, int(v.pid))
	if host != null:
		host.fr_crew(int(v.id), 0, 0)
	if not v.has("fl"):
		return
	var e = _fr_econ(sim, int(v.pid))
	if e != null:
		e.freight.retire_line(int(v.fl))
	v.erase("fl")

func _block(_sim, l: Dictionary, rc: int, now: int) -> void:
	if int(l.state) != Lines.ST_BLOCKED or int(l.reason) != rc:
		l.state = Lines.ST_BLOCKED
		l.reason = rc
		version += 1
	_arm_check(now)

## Every RECHECK: lines with a vessel at sea or a block are validated again. A block turns back the sailing vessels whose
## way ahead it closes (_turn_back: to the port they left, cargo kept), the others arrive; a
## cleared block wakes the line. Vessels whose line is gone (their last leg) are asked for their own way.
func _recheck(sim, now: int) -> void:
	var busy := {}
	for vid in vessels:
		var v: Dictionary = vessels[vid]
		if int(v.st) == Vessel.ST_SAILING and int(v.wait) == 0:
			busy[int(v.line)] = true
	for lid in _sorted(lines):
		var l: Dictionary = lines[lid]
		if int(l.state) == Lines.ST_OK and not busy.has(int(lid)):
			continue
		var rc := line_check(sim, int(lid))
		if int(l.state) != Lines.ST_OK:
			if rc == Lines.R_OK:
				l.state = Lines.ST_OK
				l.reason = Lines.R_OK
				version += 1
				for vid in vessels:
					var v: Dictionary = vessels[vid]
					if int(v.line) == int(lid) and int(v.st) == Vessel.ST_SLEEPING:
						v.wait = 0
						v.t1 = now + 1
			else:
				l.reason = rc
				# _depart may have found the block first: whoever still sails towards it turns back now
				for vid in _sorted(vessels):
					var v: Dictionary = vessels[vid]
					if int(v.line) == int(lid) and int(v.st) == Vessel.ST_SAILING and int(v.wait) == 0 and not _way_clear(sim, v, l, now):
						_turn_back(sim, v, l, rc, now)
			continue
		if rc == Lines.R_OK:
			continue
		_block(sim, l, rc, now)
		for vid in _sorted(vessels):
			var v: Dictionary = vessels[vid]
			if int(v.line) == int(lid) and int(v.st) == Vessel.ST_SAILING and int(v.wait) == 0 and not _way_clear(sim, v, l, now):
				_turn_back(sim, v, l, rc, now)
	for vid in _sorted(vessels):
		var v: Dictionary = vessels[vid]
		if _adrift(v) and not _way_clear(sim, v, {"v": v.kind}, now):
			_adrift_back(sim, v, now)

## At sea on its last leg, its line gone.
func _adrift(v: Dictionary) -> bool:
	return int(v.st) == Vessel.ST_SAILING and int(v.wait) == 0 and not lines.has(int(v.line))

## The way of a vessel without a line is closed: back to the port it left; that one gone too = lost, cargo to stock.
## (An older save does not say which: the first of its player's at that berth.)
func _adrift_back(sim, v: Dictionary, now: int) -> void:
	var from := int(v.get("fp", 0))
	for id in _sorted(ports):
		var p: Dictionary = ports[id]
		if int(id) != int(v.to) and int(p.pid) == int(v.pid) and p.berth == v.pts[0] and (from == 0 or int(id) == from):
			_turn_back(sim, v, {"a": int(id), "b": int(v.to), "v": v.kind}, Lines.R_BLOCKED, now)
			return
	_lose(sim, v, now)
	version += 1

## Is what is left of this vessel's way still open (the block lies behind it)? The leg it is on is read tile by tile as
## it was planned: a new straight line from where it is now could cut a corner of the shore. An open way stays open until
## a tile turns to or from water, so it is read once per such change (_open; without it the answer is the same).
func _way_clear(sim, v: Dictionary, l: Dictionary, now: int) -> bool:
	if bool(DT.vdef(int(l.v)).get("air", false)):
		return true
	if _way_known(sim, v):
		return true
	if v.pts.size() < 2:
		return true
	var k := maxi(1, Vessel.next_wp(v, now))
	var rest: Array = v.pts.slice(k)
	if rest.size() >= 2 and Lines.check_legs(sim.world, water, int(l.v), rest, _legs) != Lines.R_OK:
		return false
	var a: Vector2i = v.pts[k - 1]
	var b: Vector2i = v.pts[k]
	if Lines.check_legs(sim.world, water, int(l.v), [a, b], _legs) == Lines.R_OK:   # the whole leg is open
		_open[int(v.id)] = int(v.t0)
		return true
	var leg := _leg_ahead(v, k, now)
	if _open_tiles(sim, int(l.v), leg) < leg.size():
		return false
	_open[int(v.id)] = int(v.t0)
	return true

## The tiles of the leg to waypoint k as it was planned, from the one the vessel is on.
func _leg_ahead(v: Dictionary, k: int, now: int) -> Array:
	var a: Vector2i = v.pts[k - 1]
	var b: Vector2i = v.pts[k]
	var at := Vessel.tile_of(v, now)
	var leg: Array = []
	for t: int in WaterRoute._raster(a.x, a.y, b.x, b.y):
		leg.append(Vector2i(t % Defs.WORLD_W, t / Defs.WORLD_W))
	return leg.slice(absi(Defs.wrap_dx(at.x, a.x)) + absi(at.y - a.y))

## How many of these tiles can be sailed one after the other before the way is closed (all = it is open). The first,
## where the vessel is, always counts.
func _open_tiles(sim, vkind: int, leg: Array) -> int:
	for i in range(0, leg.size() - 1, 32):
		if Lines.check_route(sim.world, water, vkind, leg.slice(i, i + 33)) == Lines.R_OK:
			continue
		for j in range(i, mini(i + 32, leg.size() - 1)):
			if Lines.check_route(sim.world, water, vkind, leg.slice(j, j + 2)) != Lines.R_OK:
				return j + 1
		return i + 1                               # (closed as a whole only: no further than what was open before it)
	return leg.size()

func _way_known(sim, v: Dictionary) -> bool:
	var ver := Lines.water_of(sim.world)
	if ver != _open_ver:
		_open_ver = ver
		_open.clear()
	return not ver.is_empty() and _open.get(int(v.id), -1) == int(v.t0)

## Every tick: in the last ticks before a recheck follow the ship routes it will ask for, one a tick, so that it finds
## them remembered after a water change. Only _way_ok, _legs and _open are written: the recheck asks the same questions on the
## same tick and gets the same answers with or without this (a peer that joined late has other things remembered).
func look_ahead(sim) -> void:
	var left := chk_at - _now(sim)
	if left <= 0 or left > lines.size() + vessels.size() or water != WaterRoute:
		return
	if _ahead_at != chk_at:
		_ahead_at = chk_at
		_ahead = _ahead_list()
	if left > _ahead.size():
		return
	while not _ahead.is_empty():
		var id: int = _ahead.pop_back()
		var v: Dictionary = vessels.get(-id, {})
		var lid: int = id if id > 0 else int(v.get("line", 0))
		if not lines.has(lid):
			if id < 0 and not v.is_empty() and _adrift(v) and not _way_known(sim, v):
				_way_clear(sim, v, {"v": v.kind}, _now(sim))
				return
			continue
		var l: Dictionary = lines[lid]
		if _way_seen != Lines.water_of(sim.world) or not _way_ok.has(l.pts):
			line_check(sim, lid)
			return
		if id < 0 and int(v.st) == Vessel.ST_SAILING and int(v.wait) == 0 and not _way_known(sim, v) \
				and line_check(sim, lid) != Lines.R_OK:
			_way_clear(sim, v, l, _now(sim))
			return

## What _recheck will follow: ship lines with a ship at sea or a block, then the ships at sea on a blocked line or none.
func _ahead_list() -> Array:
	var busy := {}
	var ships: Array = []
	for vid in _sorted(vessels):
		var v: Dictionary = vessels[vid]
		if int(v.kind) == DT.V_SHIP and _adrift(v):
			ships.append(-int(vid))
		elif int(v.kind) == DT.V_SHIP and int(v.st) == Vessel.ST_SAILING and int(v.wait) == 0:
			busy[int(v.line)] = true
			if int(lines[int(v.line)].state) != Lines.ST_OK:
				ships.append(-int(vid))
	var out: Array = []
	for lid in _sorted(lines):
		if int(lines[lid].v) == DT.V_SHIP and (busy.has(int(lid)) or int(lines[lid].state) != Lines.ST_OK):
			out.append(int(lid))
	out.append_array(ships)
	out.reverse()
	return out

## Back to the port it left. The leg it is on is open: at its next waypoint. Closed ahead: on the last open tile before the
## block that lies exactly on the leg's straight line (its place now stays the same to the last digit); no such tile ahead:
## where it is now, by taking the leg the other way round and moving t0 so that it is at this place at this tick.
func _turn_back(sim, v: Dictionary, l: Dictionary, rc: int, now: int) -> void:
	var k := maxi(1, Vessel.next_wp(v, now))
	var np: Array = v.pts.slice(0, k)
	var back := np.duplicate()
	back.reverse()
	var b: Vector2i = v.pts[k]
	var leg: Array = [] if bool(DT.vdef(int(l.v)).get("air", false)) else _leg_ahead(v, k, now)
	var open := _open_tiles(sim, int(l.v), leg)
	if open == leg.size():
		np.append(b)
	else:
		var a: Vector2i = v.pts[k - 1]
		var cum := Vessel.cum_of(v)
		var gone := now - int(v.t0) - cum[k - 1]
		while open > 0:
			open -= 1
			var c: Vector2i = leg[open]
			if Defs.wrap_dx(c.x, a.x) * (b.y - a.y) == Defs.wrap_dx(b.x, a.x) * (c.y - a.y):
				if Vessel.leg_len(a, c) * int(v.tpt) > gone:
					np.append(c)
				break                              # (the ones before it are nearer still)
		if np.size() == k:
			np = [b]
			v.t0 = now - (cum[k] - cum[k - 1] - gone)
	np.append_array(back)
	v.pts = np
	Vessel.forget(v)
	v.t1 = maxi(now + 1, int(v.t0) + Vessel.leg_ticks(v))
	v.to = _other(l, int(v.to))
	v.wait = rc
	version += 1

# ---------------------------------------------------------------------------------------------------- hashing / saving

func canonical() -> Array:
	var a: Array = [next_id, next_due, chk_at, fseq, burned, ports.size(), lines.size(), vessels.size(),
		arrivals.size(), freight_count()]
	a.append_array(lost)
	for id in _sorted(ports):
		var p: Dictionary = ports[id]
		a.append_array([int(p.id), int(p.pid), int(p.kind), int(p.bid), p.berth.x, p.berth.y, p.land.x, p.land.y,
			int(p.owner), int(p.side), int(p.cap), int(p.berths)])
		a.append_array(p.buf)
		if p.has("ob"):
			a.append_array([-3, int(p.ob)])           # v0.2.3 outposts: a claim port (never in worlds without outposts)
	for id in _sorted(lines):
		var l: Dictionary = lines[id]
		a.append_array([int(l.id), int(l.pid), int(l.a), int(l.b), int(l.v), int(l.dir), int(l.len), int(l.state),
			int(l.reason), int(l.op), int(l.rate), (l.res as Array).size()])
		a.append_array(l.res)
		_pts_in(a, l.pts)
	for id in _sorted(vessels):
		var v: Dictionary = vessels[id]
		a.append_array([int(v.id), int(v.pid), int(v.kind), int(v.line), int(v.home), int(v.at), int(v.to),
			int(v.st), int(v.t0), int(v.t1), int(v.tpt), int(v.hero), int(v.wait), int(v.w0)])
		a.append_array(v.hold)
		_pts_in(a, v.pts)
		if v.has("mf") and not (v.mf as Array).is_empty():
			a.append(-2)                              # v023-freight1: a booked manifest (never in old worlds)
			a.append((v.mf as Array).size())
			a.append_array(v.mf)
		if v.has("uw"):
			a.append(-3)                              # v023-freight4: the day a crew wait last counted (never in old worlds)
			a.append(int(v.uw))
		if v.has("fl"):
			a.append_array([-4, int(v.fl)])           # v023-freight3: its freight line (only in chartered towns)
		if v.has("go"):
			a.append(-5)                              # taken off its line, still under way (else never there)
		if v.has("fp"):
			a.append_array([-6, int(v.fp)])           # its line gone under way: the port it left (else never there)
	for r in arrivals:
		a.append_array([int(r.id), int(r.pid), int(r.n), int(r.port), r.tile.x, r.tile.y, int(r.t1)])
		if r.has("nc"):
			a.append_array([-1, int(r.nc), int(r.ne)])   # v023-simfix: children/elders aboard (never in old worlds)
	for f in freight:
		a.append_array([int(f.seq), int(f.line), int(f.op), int(f.pid), int(f.units), int(f.fee), int(f.tick)])
	return a

## v023-simfix: children / elders of an arrival's n (clamped to n); no keys at all when both are 0 (old shape).
static func _ages_in(r: Dictionary, nc: int, ne: int) -> void:
	var n := int(r.n)
	nc = clampi(nc, 0, n)
	ne = clampi(ne, 0, n - nc)
	if nc > 0 or ne > 0:
		r["nc"] = nc
		r["ne"] = ne

static func _pts_in(a: Array, pts: Array) -> void:
	a.append(pts.size())
	for q in pts:
		a.append(q.x)
		a.append(q.y)

static func _pts_out(pts: Array) -> Array:
	var o: Array = []
	for q in pts:
		o.append([q.x, q.y])
	return o

static func _pts_back(raw) -> Array:
	var o: Array = []
	if typeof(raw) == TYPE_ARRAY:
		for q in raw:
			o.append(Vector2i(int(q[0]), int(q[1])))
	return o

static func _ints(raw, size := -1) -> Array:
	var o: Array = []
	if typeof(raw) == TYPE_ARRAY:
		for x in raw:
			o.append(int(x))
	if size >= 0:
		o.resize(size)
		for i in size:
			if o[i] == null:
				o[i] = 0
	return o

func to_dict() -> Dictionary:
	var ps: Array = []
	for id in _sorted(ports):
		var p: Dictionary = ports[id]
		ps.append({"id": p.id, "pid": p.pid, "kind": p.kind, "bid": p.bid, "berth": [p.berth.x, p.berth.y],
			"land": [p.land.x, p.land.y], "owner": p.owner, "side": p.side, "buf": (p.buf as Array).duplicate(),
			"cap": p.cap, "berths": p.berths})
		if p.has("ob"):
			ps[ps.size() - 1]["ob"] = p.ob           # v0.2.3 outposts: absent for ordinary ports (old shape)
	var ls: Array = []
	for id in _sorted(lines):
		var l: Dictionary = lines[id]
		ls.append({"id": l.id, "pid": l.pid, "a": l.a, "b": l.b, "v": l.v, "res": (l.res as Array).duplicate(),
			"dir": l.dir, "pts": _pts_out(l.pts), "len": l.len, "state": l.state, "reason": l.reason, "op": l.op,
			"rate": l.rate})
	var vs: Array = []
	for id in _sorted(vessels):
		var v: Dictionary = vessels[id]
		vs.append({"id": v.id, "pid": v.pid, "kind": v.kind, "line": v.line, "home": v.home, "at": v.at,
			"to": v.to, "st": v.st, "t0": v.t0, "t1": v.t1, "pts": _pts_out(v.pts), "tpt": v.tpt,
			"hold": (v.hold as Array).duplicate(), "hero": v.hero, "wait": v.wait, "w0": v.w0})
		if v.has("mf") and not (v.mf as Array).is_empty():
			vs[vs.size() - 1]["mf"] = (v.mf as Array).duplicate()   # v023-freight1: absent when empty (old shape)
		if v.has("fl"):
			vs[vs.size() - 1]["fl"] = v.fl          # v023-freight3: absent until linked (old shape)
		if v.has("uw"):
			vs[vs.size() - 1]["uw"] = v.uw          # v023-freight4: absent until a crew wait counted unmet demand
		if v.has("go"):
			vs[vs.size() - 1]["go"] = 1             # absent unless taken off its line under way
		if v.has("fp"):
			vs[vs.size() - 1]["fp"] = v.fp          # absent unless its line went under way
	var ar: Array = []
	for r in arrivals:
		var rd := {"id": r.id, "pid": r.pid, "n": r.n, "port": r.port, "tile": [r.tile.x, r.tile.y], "t1": r.t1}
		if r.has("nc"):
			rd["nc"] = r.nc
			rd["ne"] = r.ne
		ar.append(rd)
	return {"next_id": next_id, "next_due": next_due, "chk_at": chk_at, "fseq": fseq, "burned": burned,
		"lost": lost.duplicate(), "ports": ps, "lines": ls, "vessels": vs, "arrivals": ar,
		"freight": freight.duplicate(true), "version": version, "ftrim": ftrim}

func from_dict(_sim, d: Dictionary) -> void:
	next_id = int(d.get("next_id", 1))
	next_due = int(d.get("next_due", FAR))
	chk_at = int(d.get("chk_at", FAR))
	fseq = int(d.get("fseq", 0))
	burned = int(d.get("burned", 0))
	version = int(d.get("version", 0))
	lost = _ints(d.get("lost", []), Defs.RES_COUNT)
	ports = {}
	for p in d.get("ports", []):
		var b := _ints(p.berth)
		var la := _ints(p.land)
		var id := int(p.id)
		ports[id] = {"id": id, "pid": int(p.pid), "kind": int(p.kind), "bid": int(p.bid),
			"berth": Vector2i(b[0], b[1]), "land": Vector2i(la[0], la[1]), "owner": int(p.owner),
			"side": int(p.side), "buf": _ints(p.buf, Defs.RES_COUNT), "cap": int(p.cap), "berths": int(p.berths)}
		if int(p.get("ob", 0)) > 0:
			ports[id]["ob"] = int(p.ob)
	lines = {}
	for l in d.get("lines", []):
		var id := int(l.id)
		lines[id] = {"id": id, "pid": int(l.pid), "a": int(l.a), "b": int(l.b), "v": int(l.v), "res": _ints(l.res),
			"dir": int(l.dir), "pts": _pts_back(l.pts), "len": int(l.len), "state": int(l.state),
			"reason": int(l.reason), "op": int(l.op), "rate": int(l.rate)}
	vessels = {}
	for v in d.get("vessels", []):
		var id := int(v.id)
		vessels[id] = {"id": id, "pid": int(v.pid), "kind": int(v.kind), "line": int(v.line), "home": int(v.home),
			"at": int(v.at), "to": int(v.to), "st": int(v.st), "t0": int(v.t0), "t1": int(v.t1),
			"pts": _pts_back(v.pts), "tpt": int(v.tpt), "hold": _ints(v.hold, Defs.RES_COUNT), "hero": int(v.hero),
			"wait": int(v.wait), "w0": int(v.w0)}
		var mf: Array = Vessel.mf_upgrade(_ints(v.get("mf", [])))
		if not mf.is_empty():
			vessels[id]["mf"] = mf
		if v.has("fl") and int(v.fl) >= 0:
			vessels[id]["fl"] = int(v.fl)
		if v.has("uw"):
			vessels[id]["uw"] = int(v.uw)
		if v.has("go"):
			vessels[id]["go"] = 1
		if v.has("fp"):
			vessels[id]["fp"] = int(v.fp)
	arrivals = []
	for r in d.get("arrivals", []):
		var t := _ints(r.tile)
		var rb := {"id": int(r.id), "pid": int(r.pid), "n": int(r.n), "port": int(r.port),
			"tile": Vector2i(t[0], t[1]), "t1": int(r.t1)}
		_ages_in(rb, int(r.get("nc", 0)), int(r.get("ne", 0)))
		arrivals.append(rb)
	freight = []
	for f in d.get("freight", []):
		freight.append({"seq": int(f.seq), "line": int(f.line), "op": int(f.op), "pid": int(f.pid),
			"units": int(f.units), "fee": int(f.fee), "tick": int(f.tick)})
	# perf-late: an older save holds the full log (fseq - its size were trimmed); keep the newest entry of each line
	ftrim = int(d["ftrim"]) if d.has("ftrim") else fseq - freight.size()
	freight = _freight_compact(freight)
	# v0.2.3 outposts: the feed tick is derived (the first OUTPOST_FEED_T multiple after the last tick run),
	# exactly what the saving run held; next_due was saved and already counts it.
	feed_at = FAR
	_arm_feed((int(_sim.tick) if _sim != null else 0) - 1)
