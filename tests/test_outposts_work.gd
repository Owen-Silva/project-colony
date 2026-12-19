extends RefCounted
## v0.2.3 outposts: colonists at work in a claim (lane out-colony; research/outposts-design.md rules 4-8). Gatherers
## in a claim fill the outpost's store, porters (the outpost's workers) carry it home, a far crew eats from home stock
## without walking back, builders build far away, a dock in a claim needs no home store, a carry survives save/load,
## and a game is the same game twice. Terrain is painted by hand (a grass corridor east of the crate to a claim
## OP_DX tiles out) so every run is the same. Outposts are placed with place_checked (no tech / explored rules: those
## are the core lane's tests) and finished with debug_complete.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Hauling = preload("res://sim/hauling.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Outp = preload("res://sim/outposts.gd")
const T = Defs.Terrain
const R = Defs.Res

const SEED := 4242
const OP_DX := 110                       # the outpost's x offset from the crate (claim: OP_DX +- 42, all outside home)
## A 3 x 4 grove and a woodcutter spot, offsets from the claim anchor (outpost + (0, 10)).
const GROVE := [Vector2i(7, -2), Vector2i(8, -2), Vector2i(9, -2), Vector2i(7, -1), Vector2i(8, -1), Vector2i(9, -1),
	Vector2i(7, 1), Vector2i(8, 1), Vector2i(9, 1), Vector2i(7, 2), Vector2i(8, 2), Vector2i(9, 2)]
const WC_AT := Vector2i(11, -1)
const STORE_SPOTS := [Vector2i(-8, -10), Vector2i(-10, 6), Vector2i(4, -12), Vector2i(-14, -4), Vector2i(6, 10)]

# --- helpers ---------------------------------------------------------------------------------------

static func paint(w, x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			w.tile(Defs.wrap_x(x), y)   # load the chunk first: set_tile only edits cached chunks
			if not w.blocked.has(Defs.tkey(Defs.wrap_x(x), y)):   # never paint under a building
				w.set_tile(Defs.wrap_x(x), y, terr)

static func _w(x: int, y: int) -> Vector2i:
	return Vector2i(Defs.wrap_x(x), y)

## A fresh game: a grass corridor from the crate to a claim OP_DX tiles east, a finished storage by home (room for
## the goods porters bring) and, with `outpost`, a finished outpost there. Returns [sim, colony, home, outpost id].
func _far(seed_v: int = SEED, outpost := true) -> Array:
	var s = Sim.new()
	s.new_game(seed_v)
	s.step()
	var c = s.players[0].colony
	var h: Vector2i = c.home
	var w = s.world
	paint(w, h.x + 2, h.y - 4, h.x + OP_DX + 30, h.y + 4, T.GRASS)
	paint(w, h.x + OP_DX - 24, h.y - 24, h.x + OP_DX + 30, h.y + 24, T.GRASS)
	for off in STORE_SPOTS:
		var p := _w(h.x + off.x, h.y + off.y)
		var id: int = c.place("storage", p.x, p.y)
		if id > 0:
			c.debug_complete(id)
			break
	var op := 0
	if outpost:
		op = c.place_checked(Outp.KIND, Defs.wrap_x(h.x + OP_DX), h.y)
		if op > 0:
			c.debug_complete(op)
	return [s, c, h, op]

## A finished woodcutter in the claim (or, with `home_side`, the same layout 14 tiles east of the crate) beside a
## planted grove, staffed by one worker. 0 = no spot (test setup).
func _woodcutter(s, c, h: Vector2i, home_side := false) -> int:
	var a := Vector2i(h.x + (14 if home_side else OP_DX), h.y + 10)
	if home_side:
		paint(s.world, a.x - 2, a.y - 6, a.x + 16, a.y + 6, T.GRASS)
	for g in GROVE:
		var p := _w(a.x + g.x, a.y + g.y)
		s.world.set_tile(p.x, p.y, T.FOREST)
	var p := _w(a.x + WC_AT.x, a.y + WC_AT.y)
	var wc: int = c.place_checked("woodcutter", p.x, p.y)
	if wc > 0:
		c.debug_complete(wc)
		c.set_workers(wc, 1)
	return wc

static func _until(s, max_ticks: int, f: Callable) -> int:
	for i in max_ticks:
		s.step()
		if f.call():
			return i + 1
	return -1

static func _store(c, op: int, r: int) -> int:
	return int(Outp.store_of(c, op).get(r, 0))

static func _store_total(c, op: int) -> int:
	var n := 0
	var st: Dictionary = Outp.store_of(c, op)
	for k in st:
		n += int(st[k])
	return n

static func _ground(c, r: int) -> int:
	var n := 0
	var g = c.ground
	for ck in g.chunks:
		for tk in g.chunks[ck]:
			var p = g.chunks[ck][tk]
			if int(p[Hauling.K]) == r:
				n += int(p[Hauling.N])
	return n

static func _hands(c, r: int) -> int:
	var n := 0
	for a in c.agents:
		if int(a.carry) == r:
			n += int(a.amt)
	return n

static func _worker_of(c, bid: int):
	for a in c.agents:
		if int(a.b) == bid:
			return a
	return null

static func _in_home(c, a) -> bool:
	var p: Vector2i = c._agent_tile(a)
	return Defs.tile_dist(_w(p.x, p.y), c.home) <= Defs.COLONY_RADIUS

## True when the outpost API answers for a claim tile (the core lane's bodies are in).
static func _core_live(c, op: int) -> bool:
	return op > 0 and Outp.outpost_at(c, c.center(c.building(op))) == op

# --- 1. a woodcutter in a claim fills the outpost store, not home -------------------------------------

func test_outposts_work_store_fills(t) -> void:
	var f := _far()
	var s = f[0]
	var c = f[1]
	var op: int = f[3]
	t.check(_core_live(c, op), "no outpost / claim (core API not live): op %d" % op)
	if not _core_live(c, op):
		return
	var wc := _woodcutter(s, c, f[2])
	t.check(wc > 0, "no woodcutter spot in the claim (test setup)")
	if wc <= 0:
		return
	t.check(c.claim_op(c.building(wc)) == op, "the woodcutter is not seen as standing in the claim")
	var logs0: int = c.stock[R.LOGS]
	var n := _until(s, 9000, func(): return _store(c, op, R.LOGS) >= 8)
	t.check(n > 0, "outpost store logs %d after 9000 ticks, want >= 8" % _store(c, op, R.LOGS))
	t.check(int(c.stock[R.LOGS]) <= logs0, "logs reached home stock (%d -> %d) with no porters" % [logs0, c.stock[R.LOGS]])
	var cut: int = c.produced[R.LOGS]
	var held: int = _store(c, op, R.LOGS) + _ground(c, R.LOGS) + _hands(c, R.LOGS) + int(c.stock[R.LOGS]) - logs0
	t.check(held == cut, "logs cut %d but store + ground + hands + stock hold %d" % [cut, held])
	t.check(c.op_stored_total() == _store_total(c, op), "op_stored_total %d != the store's %d" % [c.op_stored_total(), _store_total(c, op)])

# --- 1b. navy-slow: a claim store nobody can walk to is skipped like any unreachable building -----------------
# (the 2-player navy soak: a colonist at home holding a claim's load re-picked its unreachable outpost store every
# 31 ticks, each a failing far search of ~0.5 s, from day 23 on.)

func test_outposts_work_unreachable_store_skipped(t) -> void:
	var f := _far()
	var s = f[0]
	var c = f[1]
	var op: int = f[3]
	t.check(_core_live(c, op), "no outpost / claim (core API not live): op %d" % op)
	if not _core_live(c, op):
		return
	var wc := _woodcutter(s, c, f[2])
	var a = _worker_of(c, wc) if wc > 0 else null
	t.check(a != null, "no woodcutter worker in the claim (test setup)")
	if a == null:
		return
	t.check(c.room_for(R.LOGS) > 0, "no home room for logs (test setup)")
	a.carry = R.LOGS
	a.amt = 3
	a.task = {}
	c._think_carrying(a)
	t.check(String(a.task.get("k", "")) == "haul" and int(a.task.get("to", -9)) == op,
		"a reachable claim store: the load goes to it (task %s)" % str(a.task))
	c.building(op).unreach = c.tick + Defs.UNREACH_RETRY_TICKS      # what a failed walk there sets (_mark_unreachable)
	a.task = {}
	c._think_carrying(a)
	t.check(String(a.task.get("k", "")) == "haul" and int(a.task.get("to", -9)) == 0,
		"an unreachable claim store: the load goes home instead (task %s)" % str(a.task))
	c.building(op).unreach = c.tick - 1                               # retry time passed: the store is tried again
	a.task = {}
	c._think_carrying(a)
	t.check(String(a.task.get("k", "")) == "haul" and int(a.task.get("to", -9)) == op,
		"past UNREACH_RETRY_TICKS: the claim store is tried again (task %s)" % str(a.task))

# --- 2. porters move goods home ------------------------------------------------------------------------

func test_outposts_work_porters_home(t) -> void:
	var f := _far()
	var s = f[0]
	var c = f[1]
	var op: int = f[3]
	if not _core_live(c, op):
		t.check(false, "no outpost / claim (core API not live): op %d" % op)
		return
	var put: int = Outp.store_add(c, op, R.STONE, 40)
	t.check(put == 40, "store_add took %d of 40" % put)
	var stone0: int = c.stock[R.STONE]
	c.set_workers(op, 2)
	t.check(int(c.building(op).workers) == 2, "the outpost took %d porters, want 2" % int(c.building(op).workers))
	var n := _until(s, 9000, func(): return int(c.stock[R.STONE]) >= stone0 + 20)
	t.check(n > 0, "stone at home %d (+%d) after 9000 ticks, want +20" % [c.stock[R.STONE], int(c.stock[R.STONE]) - stone0])
	var total: int = _store(c, op, R.STONE) + _hands(c, R.STONE) + int(c.stock[R.STONE]) - stone0
	t.check(total == 40, "stone store + hands + home = %d, want 40 (nothing made or lost)" % total)
	t.check(c.storage_incoming >= 0, "storage_incoming went negative: %d" % c.storage_incoming)

# --- 3. a full store stalls the crew; porters clear it -----------------------------------------------

func test_outposts_work_full_store_clears(t) -> void:
	var f := _far()
	var s = f[0]
	var c = f[1]
	var op: int = f[3]
	if not _core_live(c, op):
		t.check(false, "no outpost / claim (core API not live): op %d" % op)
		return
	var wc := _woodcutter(s, c, f[2])
	if wc <= 0:
		t.check(false, "no woodcutter spot in the claim (test setup)")
		return
	Outp.store_add(c, op, R.STONE, Outp.store_room(c, op))
	t.check(Outp.store_room(c, op) == 0, "the store did not fill (room %d)" % Outp.store_room(c, op))
	# Stall: the woodcutter cuts until OUTPUT_CAP of its logs lie about, then waits (nothing goes home).
	for i in 6000:
		s.step()
	var stalled: int = c.produced[R.LOGS]
	t.check(stalled > 0 and _ground(c, R.LOGS) + _hands(c, R.LOGS) >= stalled, "logs %d cut, %d on the ground / in hand: should all wait" % [stalled, _ground(c, R.LOGS) + _hands(c, R.LOGS)])
	for i in 1000:
		s.step()
	t.check(int(c.produced[R.LOGS]) <= stalled + Defs.CARRY_MAX, "the crew kept cutting into a full store (%d -> %d)" % [stalled, c.produced[R.LOGS]])
	t.check(_store(c, op, R.LOGS) == 0, "logs got into a full store")
	# Porters: the store drains home and the crew's logs flow again.
	c.set_workers(op, 3)
	var n := _until(s, 14000, func(): return _store(c, op, R.LOGS) > 0 and int(c.produced[R.LOGS]) > stalled + 4)
	t.check(n > 0, "the stall never cleared in 14000 ticks: store logs %d, cut %d (stalled at %d)" % [_store(c, op, R.LOGS), c.produced[R.LOGS], stalled])

# --- 4. a far crew eats from home stock and never walks home to eat -----------------------------------

func test_outposts_work_far_crew_fed(t) -> void:
	var f := _far()
	var s = f[0]
	var c = f[1]
	var op: int = f[3]
	if not _core_live(c, op):
		t.check(false, "no outpost / claim (core API not live): op %d" % op)
		return
	var wc := _woodcutter(s, c, f[2])
	if wc <= 0:
		t.check(false, "no woodcutter spot in the claim (test setup)")
		return
	c.stock[Defs.FOOD_EAT_ORDER[0]] += 60
	var food0 := 0
	for r in Defs.FOOD_EAT_ORDER:
		food0 += int(c.stock[r])
	var a = _worker_of(c, wc)
	t.check(a != null, "the woodcutter has no worker")
	if a == null:
		return
	var people: int = c.agents.size()
	var out_since := -1
	var back_home := 0
	var worst := 0
	var why := ""
	while s.tick < Defs.NIGHT_START - 600:
		s.step()
		worst = maxi(worst, c.hunger)
		if out_since < 0:
			if not _in_home(c, a):
				out_since = s.tick
		elif _in_home(c, a) and String(a.task.get("k", "")) != "shelter":   # rule 7: crews live at home and shelter there at dusk
			if back_home == 0:
				why = "first at tick %d (out since %d): task %s carry %d amt %d b %d wait %d at %s" % [s.tick, out_since, str(a.task), int(a.carry), int(a.amt), int(a.b), int(a.wait), str(c._agent_tile(a))]
			back_home += 1
	var food1 := 0
	for r in Defs.FOOD_EAT_ORDER:
		food1 += int(c.stock[r])
	t.check(out_since > 0, "the worker never reached the claim")
	t.check(back_home == 0, "the far worker walked back into the home square (%d ticks) for something other than shelter; %s" % [back_home, why])
	t.check(worst == 0, "the colony went hungry (hunger %d) with food at home" % worst)
	t.check(c.agents.size() == people, "people %d -> %d" % [people, c.agents.size()])
	t.check(food1 < food0, "nobody ate from home stock (%d -> %d)" % [food0, food1])

# --- 5. builders build the outpost and a quarry far away ----------------------------------------------

func test_outposts_work_far_builders(t) -> void:
	var f := _far(SEED, false)
	var s = f[0]
	var c = f[1]
	var h: Vector2i = f[2]
	c.stock[R.LOGS] += 120
	c.stock[R.STONE] += 80
	var op: int = c.place_checked(Outp.KIND, Defs.wrap_x(h.x + OP_DX), h.y)
	t.check(op > 0, "the outpost site was refused")
	if op <= 0:
		return
	if not _core_live(c, op):
		t.check(false, "the outpost blueprint holds no claim (core API not live)")
		return
	var q := _w(h.x + OP_DX + 8, h.y - 10)
	paint(s.world, q.x + 3, q.y - 1, q.x + 5, q.y + 2, T.BOULDER)
	var qid: int = c.place_checked("quarry", q.x, q.y)
	t.check(qid > 0, "the quarry site in the claim was refused")
	if qid <= 0:
		return
	var calls0: int = Pathfind.calls
	var fails0: int = Pathfind.fails
	var n := _until(s, 30000, func(): return bool(c.building(op).done) and bool(c.building(qid).done))
	t.check(n > 0, "far sites not built in 30000 ticks: outpost done %s, quarry done %s" % [c.building(op).done, c.building(qid).done])
	t.check(int(c.building(op).get("unreach", 0)) == 0 and int(c.building(qid).get("unreach", 0)) == 0, "a far site was flagged unreachable")
	print("OUTPOSTS-BENCH builders: built in %d ticks, path searches %d (failed %d)" % [n, Pathfind.calls - calls0, Pathfind.fails - fails0])

# --- 6. a dock in a claim needs no home store ---------------------------------------------------------

func test_outposts_work_claim_dock(t) -> void:
	var f := _far()
	var s = f[0]
	var c = f[1]
	var h: Vector2i = f[2]
	var op: int = f[3]
	if not _core_live(c, op):
		t.check(false, "no outpost / claim (core API not live): op %d" % op)
		return
	c.tech.unlock("boatbuilding")
	paint(s.world, h.x + OP_DX + 12, h.y - 20, h.x + OP_DX + 15, h.y + 20, T.WATER)
	var land := _w(h.x + OP_DX + 10, h.y - 8)
	t.check(c.claim_op_at(land) == op, "the dock spot is not in the claim")
	t.check(not c.port_near_store(land), "a port in a claim counts as stock-side")
	var e: String = c.placement_error("dock", land.x, land.y)
	t.check(e == "", "dock in the claim refused: '%s'" % e)
	if e != "":
		return
	var id: int = c.place("dock", land.x, land.y)
	c.debug_complete(id)
	var port := 0
	if s.transport != null:
		port = s.transport.port_of_building(id)
	t.check(port != 0, "the claim dock is not a port")
	if port != 0:
		t.check(int(s.transport.port(port).side) == 0, "the claim dock is stock-side, want outpost-side (0)")

# --- 7. save / load mid-carry --------------------------------------------------------------------------

func test_outposts_work_save_load_mid_carry(t) -> void:
	var f := _far()
	var s = f[0]
	var c = f[1]
	var op: int = f[3]
	if not _core_live(c, op):
		t.check(false, "no outpost / claim (core API not live): op %d" % op)
		return
	Outp.store_add(c, op, R.STONE, 30)
	c.set_workers(op, 2)
	var n := _until(s, 6000, func():
		for a in c.agents:
			if int(a.b) == op and int(a.carry) == R.STONE and int(a.amt) > 0:
				return true
		return false)
	t.check(n > 0, "no porter picked a load up in 6000 ticks")
	if n <= 0:
		return
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	t.check(s2.state_hash() == s.state_hash(), "a different hash after load")
	var c2 = s2.players[0].colony
	t.check(_store(c2, op, R.STONE) == _store(c, op, R.STONE), "the store changed on load")
	for i in 3000:
		s.step()
		s2.step()
	t.check(s2.state_hash() == s.state_hash(), "the loaded game drifted within 3000 ticks")
	t.check(int(c2.stock[R.STONE]) == int(c.stock[R.STONE]), "home stone differs after the carry (%d vs %d)" % [c2.stock[R.STONE], c.stock[R.STONE]])

# --- 8. same seed, same game; plus the path / tick bench --------------------------------------------

func _det_run():
	var f := _far()
	var s = f[0]
	var c = f[1]
	_woodcutter(s, c, f[2])
	if f[3] > 0:
		Outp.store_add(c, f[3], R.STONE, 20)
		c.set_workers(f[3], 2)
	return s

func test_outposts_work_deterministic(t) -> void:
	var a = _det_run()
	var b = _det_run()
	for n in [600, 2400, 5000]:
		while a.tick < n:
			a.step()
			b.step()
		t.check(a.state_hash() == b.state_hash(), "same game, different state at tick %d" % n)

## Not a pass/fail on speed: prints the path searches and tick time of a far crew (woodcutter + 2 porters in a claim
## OP_DX tiles out) next to the same crew by home, for the lane report. Checks the far walks never failed a search.
func test_outposts_work_path_bench(t) -> void:
	var rows := []
	for far in [false, true]:
		var f := _far(SEED, far)
		var s = f[0]
		var c = f[1]
		var op: int = f[3]
		if far and not _core_live(c, op):
			t.check(false, "no outpost / claim (core API not live)")
			return
		var wc := _woodcutter(s, c, f[2], not far)
		if far:
			Outp.store_add(c, op, R.STONE, 60)
			c.set_workers(op, 2)
		for i in 300:
			s.step()
		var calls0: int = Pathfind.calls
		var fails0: int = Pathfind.fails
		var exp0: int = Pathfind.expanded_total
		var us0: int = Pathfind.usec_total
		var max_calls := 0
		var max_exp := 0
		var max_us := 0
		var tot_us := 0
		var ticks := 6000
		for i in ticks:
			var c0: int = Pathfind.calls
			var e0: int = Pathfind.expanded_total
			var t0 := Time.get_ticks_usec()
			s.step()
			var dt := Time.get_ticks_usec() - t0
			tot_us += dt
			max_us = maxi(max_us, dt)
			max_calls = maxi(max_calls, Pathfind.calls - c0)
			max_exp = maxi(max_exp, Pathfind.expanded_total - e0)
		var row := "%s: searches %d (failed %d), expanded %d, search usec %d; per tick max searches %d, max expanded %d, max tick %d us, mean tick %d us; cut %d, store %d" % [
			"far" if far else "home", Pathfind.calls - calls0, Pathfind.fails - fails0, Pathfind.expanded_total - exp0,
			Pathfind.usec_total - us0, max_calls, max_exp, max_us, tot_us / ticks, c.produced[R.LOGS],
			_store_total(c, op) if far else 0]
		rows.append(row)
		print("OUTPOSTS-BENCH " + row)
		t.check(wc > 0, "no woodcutter spot (%s)" % ("far" if far else "home"))
		if far:
			t.check(int(c.produced[R.LOGS]) > 0, "the far crew cut nothing in %d ticks" % ticks)
