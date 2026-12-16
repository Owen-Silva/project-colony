extends RefCounted
## v0.2.3 outposts (lane v023-outport): a dock / harbour / airport inside an own outpost claim is an OUTPOST-side port
## (side 0, port key "ob") whose buffer is fed straight from that outpost's store (sim/transport/API.md 2a): every
## DT.OUTPOST_FEED_T ticks, up to DT.OUTPOST_FEED_N of each good a live line loads there, while the buffer has room.
## Arena (TH.arena plus): grass x+41..x+100; a claim river x+70..x+73 from y-10 to y+23; a channel y+20..y+23 joining
## it to the home river (x+12..x+15). Outpost at (x+78, y-1) (out of the home square, radius 64); claim dock C (2x3)
## at (x+68, y-1) berths on the claim river at (x+70, y); home dock A (2x3) at (x+10, y-1) by the crate, stock-side.
## A barge line C -> A carries the outpost's goods home: C.berth, (C.x, y+21), (A.x, y+21), A.berth (100 tiles).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Outposts = preload("res://sim/outposts.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const T = Defs.Terrain
const R = Defs.Res

# --- arena --------------------------------------------------------------------------------------------

## Frees home stock room for `n` of good `r` (the start crate is full): trims the biggest non-food, non-cost goods.
static func _room(c, r: int, n: int) -> void:
	for guard in 64:
		var short: int = n - int(c.room_for(r))
		if short <= 0:
			return
		var best := -1
		for g in Defs.RES_COUNT:
			if g == r or g == R.PLANKS or g == R.PARTS or g == R.STEEL or g == R.ENGINE or g == R.FUEL or c.is_food(g):
				continue
			if best < 0 or int(c.stock[g]) > int(c.stock[best]):
				best = g
		if best < 0 or int(c.stock[best]) <= 0:
			return
		c.stock[best] -= mini(short, int(c.stock[best]))

static func _done(c, kind: String, x: int, y: int) -> int:
	var id: int = c.place_checked(kind, x, y)
	if id > 0:
		c.debug_complete(id)
	return id

## [sim, colony, home, port A (home dock), port C (claim dock), bid A, bid C, outpost bid]; ports 0 when not built.
static func claim_docks(seed_v: int = 727272) -> Array:
	var a := TH.arena(seed_v)
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	var w = s.world
	c.tech.unlock("logistics")     # the outpost's lock (Owen 12-16)
	c.tech.unlock("boatbuilding")
	TH.paint(w, h.x + 41, h.y - 40, h.x + 100, h.y + 40, T.GRASS)
	TH.paint(w, h.x + 70, h.y - 10, h.x + 73, h.y + 23, T.WATER)
	TH.paint(w, h.x + 16, h.y + 20, h.x + 69, h.y + 23, T.WATER)
	var ob := _done(c, Outposts.KIND, h.x + 78, h.y - 1)
	var ida: int = c.place("dock", h.x + 10, h.y - 1)
	if ida > 0:
		c.debug_complete(ida)
	var idc := _done(c, "dock", h.x + 68, h.y - 1)
	c.stock[R.PLANKS] += 200
	c.stock[R.PARTS] += 20
	var room_id: int = c.place("storage", h.x + 6, h.y - 12)
	if room_id > 0:
		c.debug_complete(room_id)
	_room(c, R.IRON_ORE, 200)
	var pa := 0
	var pc := 0
	if s.transport != null:
		pa = s.transport.port_of_building(ida)
		pc = s.transport.port_of_building(idc)
	return [s, c, h, pa, pc, ida, idc, ob]

static func route(s, from: int, to: int) -> Array:
	var b: Vector2i = s.transport.port(from).berth
	var a: Vector2i = s.transport.port(to).berth
	var y: int = int(s.players[0].colony.home.y) + 21
	return [[b.x, b.y], [b.x, y], [a.x, y], [a.x, a.y]]

## claim_docks plus a barge line C -> A carrying `res`. Appends the line id (0 = refused).
static func claim_line(seed_v: int = 727272, res: Array = [R.IRON_ORE]) -> Array:
	var d := claim_docks(seed_v)
	var s = d[0]
	if int(d[3]) == 0 or int(d[4]) == 0 or int(d[7]) <= 0:
		d.append(0)
		return d
	var pts := route(s, int(d[4]), int(d[3]))
	if WaterRoute.validate(s.world, Lines.pts_from_cmd(pts), false, 400) != 0:
		s.transport.water = Lines.LegWater.new()
	s.enqueue(Commands.line(s.tick, int(d[4]), int(d[3]), DT.V_BARGE, res, 0, pts))
	s.step()
	var lid := 0
	for id in s.transport.lines:
		lid = int(id)
	d.append(lid)
	return d

static func _ok(t, d: Array, need_line: bool = true) -> bool:
	if int(d[7]) <= 0:
		t.check(false, "outpost built (core's outpost row + store needed)")
		return false
	if int(d[3]) == 0 or int(d[4]) == 0:
		t.check(false, "both docks built (A %d, C %d)" % [int(d[3]), int(d[4])])
		return false
	if need_line and int(d[8]) == 0:
		t.check(false, "line C -> A made: reason %d" % int(d[0].transport.last_reason))
		return false
	return true

static func _store(c, ob: int, r: int) -> int:
	return int(Outposts.store_of(c, ob).get(r, 0))

static func _held(s, r: int) -> int:
	var n := 0
	for v in s.transport.vessels_of(0):
		n += int(v.hold[r])
	return n

# --- tests --------------------------------------------------------------------------------------------

func test_outport_claim_dock_is_outpost_side(t) -> void:
	var d := claim_docks()
	if not _ok(t, d, false):
		return
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var tr = s.transport
	var pc: int = d[4]
	var ob: int = d[7]
	t.check(Outposts.outpost_at(c, tr.port(pc).berth + Vector2i(-2, 0)) == ob, "the claim dock stands in the outpost's claim")
	t.check(int(tr.port(pc).side) == 0, "a claim dock is outpost-side (side 0)")
	t.check(tr.outpost_of_port(pc) == ob, "outpost_of_port = the outpost bid")
	t.check(tr.outpost_of_port(int(d[3])) == 0, "the home dock has no outpost")
	tr.set_port_stock_side(pc, true)
	t.check(int(tr.port(pc).side) == 0, "a store nearby never makes a claim port stock-side")
	# a barge line so a haul could be live; a pile by the claim dock is never hauled into it
	s.transport.water = Lines.LegWater.new()
	s.enqueue(Commands.line(s.tick, pc, int(d[3]), DT.V_BARGE, [R.IRON_ORE], 0, route(s, pc, int(d[3]))))
	s.step()
	t.check(tr.lines.size() == 1, "line C -> A")
	t.check(tr.haul_target(s, 0, TH.wv(h.x + 66, h.y), R.IRON_ORE, -1) != pc, "haul_target never picks a claim port")
	var dd: Dictionary = tr.to_dict()
	var has_ob := false
	for p in dd.get("ports", []):
		if int(p.get("ob", 0)) == ob:
			has_ob = true
	t.check(has_ob, "the save carries the claim port's outpost")

func test_outport_goods_flow_home(t) -> void:
	var d := claim_line()
	if not _ok(t, d):
		return
	var s = d[0]
	var c = d[1]
	var pc: int = d[4]
	var ob: int = d[7]
	var before: int = int(c.stock[R.IRON_ORE])
	var put: int = Outposts.store_add(c, ob, R.IRON_ORE, 60)
	t.check(put == 60, "60 iron ore in the outpost store (%d)" % put)
	t.check(int(s.transport.buffer_of(pc)[R.IRON_ORE]) == 0, "not in the buffer yet")
	var fed := false
	var got := false
	for i in 8000:
		s.step()
		if not fed and int(s.transport.buffer_of(pc)[R.IRON_ORE]) + _held(s, R.IRON_ORE) > 0:
			fed = true
			t.check(_store(c, ob, R.IRON_ORE) == 60 - DT.OUTPOST_FEED_N, "the first feed moves %d (store %d)" % [DT.OUTPOST_FEED_N, _store(c, ob, R.IRON_ORE)])
		if int(c.stock[R.IRON_ORE]) >= before + 60:
			got = true
			break
	t.check(fed, "store -> buffer")
	t.check(got, "buffer -> barge -> home stock: +60 (stock %d, was %d, store %d, buffer %d, held %d)" % [int(c.stock[R.IRON_ORE]),
		before, _store(c, ob, R.IRON_ORE), int(s.transport.buffer_of(pc)[R.IRON_ORE]), _held(s, R.IRON_ORE)])
	t.check(_store(c, ob, R.IRON_ORE) == 0, "the outpost store is empty")

func test_outport_full_buffer_leaves_rest(t) -> void:
	var d := claim_line()
	if not _ok(t, d):
		return
	var s = d[0]
	var c = d[1]
	var pc: int = d[4]
	var ob: int = d[7]
	var cap: int = int(s.transport.port(pc).cap)
	t.check(s.transport.buffer_add(s, pc, R.STONE, cap - 10) == cap - 10, "the buffer filled with stone to cap - 10")
	Outposts.store_add(c, ob, R.IRON_ORE, 50)
	Outposts.store_add(c, ob, R.LOGS, 30)
	var moved := false
	for i in 3 * DT.OUTPOST_FEED_T:
		s.step()
		if _store(c, ob, R.IRON_ORE) != 50:
			moved = true
			break
	t.check(moved, "a feed ran")
	t.check(_store(c, ob, R.IRON_ORE) == 40, "only the 10 of room moved; 40 stay in the store (%d)" % _store(c, ob, R.IRON_ORE))
	t.check(int(s.transport.buffer_of(pc)[R.IRON_ORE]) + _held(s, R.IRON_ORE) == 10, "10 in buffer + holds")
	t.check(_store(c, ob, R.LOGS) == 30 and int(s.transport.buffer_of(pc)[R.LOGS]) == 0, "logs (no line carries them) stay in the store")

func test_outport_home_dock_unchanged(t) -> void:
	var d := TH.two_docks()
	var s = d[0]
	var pa: int = d[3]
	var pb: int = d[4]
	if pa == 0 or pb == 0:
		t.check(false, "docks built")
		return
	var tr = s.transport
	t.check(int(tr.port(pa).side) == 1 and int(tr.port(pb).side) == 0, "home dock by the crate stock-side, far home dock outpost-side")
	t.check(not tr.port(pa).has("ob") and not tr.port(pb).has("ob"), "no claim key on home docks")
	t.check(tr.outpost_of_port(pa) == 0 and tr.outpost_of_port(pb) == 0, "outpost_of_port 0")
	t.check(int(tr.feed_at) == 1 << 50, "no feed armed without claim ports")
	tr.set_port_stock_side(pb, true)
	t.check(int(tr.port(pb).side) == 1, "a home port still turns stock-side")
	tr.set_port_stock_side(pb, false)
	t.check(int(tr.port(pb).side) == 0, "and back")
	for p in tr.to_dict().get("ports", []):
		t.check(not (p as Dictionary).has("ob"), "no ob in a home port's save")

func test_outport_claim_airport_plane(t) -> void:
	var d := claim_docks()
	if int(d[7]) <= 0:
		t.check(false, "outpost built (core's outpost row + store needed)")
		return
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var ob: int = d[7]
	c.tech.unlock("aviation")
	var idh := _done(c, "airport", h.x + 20, h.y - 30)
	var idc := _done(c, "airport", h.x + 84, h.y - 20)
	var ph: int = s.transport.port_of_building(idh)
	var pc: int = s.transport.port_of_building(idc)
	if ph == 0 or pc == 0:
		t.check(false, "both airports built (home %d, claim %d)" % [ph, pc])
		return
	t.check(int(s.transport.port(pc).side) == 0 and s.transport.outpost_of_port(pc) == ob, "a claim airport is outpost-side")
	c.stock[R.STEEL] += 40
	c.stock[R.PARTS] += 15
	c.stock[R.ENGINE] += 2
	c.stock[R.FUEL] += 60
	_room(c, R.CLOTH, 60)
	s.enqueue(Commands.line(s.tick, pc, ph, DT.V_CARGO_PLANE, [R.CLOTH], 0, []))
	s.step()
	t.check(s.transport.lines.size() == 1, "plane line made: reason %d" % int(s.transport.last_reason))
	var before: int = int(c.stock[R.CLOTH]) + int(s.transport.buffer_of(ph)[R.CLOTH])
	Outposts.store_add(c, ob, R.CLOTH, 40)
	var got := false
	for i in 5000:
		s.step()
		if int(c.stock[R.CLOTH]) + int(s.transport.buffer_of(ph)[R.CLOTH]) >= before + 40:
			got = true
			break
	t.check(got, "a cargo plane flew 40 cloth from the claim airport home (store %d, claim buffer %d, held %d)" % [
		_store(c, ob, R.CLOTH), int(s.transport.buffer_of(pc)[R.CLOTH]), _held(s, R.CLOTH)])

func test_outport_save_load_mid_trip(t) -> void:
	var d := claim_line()
	if not _ok(t, d):
		return
	var s = d[0]
	var c = d[1]
	var pc: int = d[4]
	var ob: int = d[7]
	var before: int = int(c.stock[R.IRON_ORE])
	Outposts.store_add(c, ob, R.IRON_ORE, 60)
	var loaded := false
	for i in 3000:
		s.step()
		if _held(s, R.IRON_ORE) >= 60:
			loaded = true
			break
	t.check(loaded, "a barge loaded 60 from the fed buffer")
	TH.run(s, 300)
	t.check(int(c.stock[R.IRON_ORE]) < before + 60 and _held(s, R.IRON_ORE) > 0, "mid-trip: aboard, not home yet")
	var l = Sim.new()
	l.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(l.state_hash() == s.state_hash(), "same hash after load")
	t.check(l.transport.outpost_of_port(pc) == ob and int(l.transport.port(pc).side) == 0, "the loaded claim port keeps its outpost")
	t.check(l.transport.feed_at == s.transport.feed_at and l.transport.next_due == s.transport.next_due, "same feed tick (%d / %d)" % [l.transport.feed_at, s.transport.feed_at])
	if s.transport.water is Lines.LegWater:
		l.transport.water = Lines.LegWater.new()
	for i in 2500:
		s.step()
		l.step()
	t.check(l.state_hash() == s.state_hash(), "same hash 2500 ticks on")
	var lc = l.players[0].colony
	t.check(int(lc.stock[R.IRON_ORE]) >= before + 60, "the loaded run delivered all 60 (stock %d, was %d, store %d)" % [int(lc.stock[R.IRON_ORE]), before, _store(lc, ob, R.IRON_ORE)])

func test_outport_same_seed_same_hash(t) -> void:
	var hs: Array = []
	for k in 2:
		var d := claim_line(818181)
		if not _ok(t, d):
			return
		var s = d[0]
		Outposts.store_add(d[1], int(d[7]), R.IRON_ORE, 80)
		Outposts.store_add(d[1], int(d[7]), R.STONE, 30)
		TH.run(s, 1500)
		hs.append(s.state_hash())
	t.check(hs[0] == hs[1], "two runs, same hash")

func test_outport_removed_outpost_keeps_buffer(t) -> void:
	var d := claim_line()
	if not _ok(t, d):
		return
	var s = d[0]
	var c = d[1]
	var pc: int = d[4]
	var ob: int = d[7]
	s.transport.buffer_add(s, pc, R.STONE, 30)
	var b = c.building(ob)
	if b == null or not c.has_method("_remove_building"):
		t.check(false, "outpost removable")
		return
	c._remove_building(b)
	t.check(c.building(ob) == null, "outpost gone")
	t.check(int(s.transport.buffer_of(pc)[R.STONE]) == 30, "the goods in the port's buffer stay with the port")
	TH.run(s, 2 * DT.OUTPOST_FEED_T)
	t.check(int(s.transport.buffer_of(pc)[R.STONE]) == 30, "still there two feed periods on (no line carries stone)")
