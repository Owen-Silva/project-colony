extends RefCounted
## v0.2.3 transport hooks (lane v023-d): docks, harbours and airports as real buildings (tech gate, placement reasons,
## a port made on completion and gone with the building), the four transport commands through the real command path
## (accepted and refused, with the reason text), the outpost model (goods in a dock buffer are not stock until a barge
## delivers them), the haul hook, the hero riding a barge (guarded, then landing), migrants arriving by ship, a port
## destroyed under a sailing hero, save / load mid-voyage, determinism, and the no-dock game staying inert.
## Arena: grass east of the crate, a 4-wide river x+12..x+15 from y-40 to y+40, a 1-wide stream at x+30.
## Dock A (2x3) at (x+10, y-1) berths on the river at (x+12, y), lands at (x+9, y), near the crate: stock-side.
## Dock B (2x3) at (x+10, y+29) berths at (x+12, y+30), lands at (x+9, y+30), 30 tiles out: an outpost.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Tech = preload("res://sim/tech.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const T = Defs.Terrain
const R = Defs.Res

# --- arena --------------------------------------------------------------------------------------------

static func paint(w, x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			w.tile(Defs.wrap_x(x), y)   # load the chunk first: set_tile only edits cached chunks
			w.set_tile(Defs.wrap_x(x), y, terr)

static func arena(seed_v: int = 515151) -> Array:
	var s = Sim.new()
	s.new_game(seed_v)
	s.step()
	var c = s.players[0].colony
	var h: Vector2i = c.home
	var w = s.world
	paint(w, h.x + 5, h.y - 40, h.x + 40, h.y + 40, T.GRASS)
	paint(w, h.x + 12, h.y - 40, h.x + 15, h.y + 40, T.WATER)
	paint(w, h.x + 30, h.y - 40, h.x + 30, h.y + 40, T.WATER)
	return [s, c, h]

static func wv(x: int, y: int) -> Vector2i:
	return Vector2i(Defs.wrap_x(x), y)

static func has_event(list: Array, part: String) -> bool:
	for e in list:
		if String(e).contains(part):
			return true
	return false

## Both docks built and finished, barge money in stock: [sim, colony, home, port A, port B, bid A, bid B].
static func two_docks(seed_v: int = 515151) -> Array:
	var a := arena(seed_v)
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	c.tech.unlock("boatbuilding")
	var ida: int = c.place("dock", h.x + 10, h.y - 1)
	var idb: int = c.place("dock", h.x + 10, h.y + 29)
	if ida > 0:
		c.debug_complete(ida)
	if idb > 0:
		c.debug_complete(idb)
	c.stock[R.PLANKS] += 200
	c.stock[R.PARTS] += 20
	# Storage room: the start crate is full once the planks land, and a full store takes no hauls, no unloads and
	# lets no store be removed. A finished storage by home (far from B) plus a trim of non-food goods frees it.
	var room_id: int = c.place("storage", h.x + 6, h.y - 12)
	if room_id > 0:
		c.debug_complete(room_id)
	for guard in 64:
		var short: int = 200 - int(c.room_for(R.IRON_ORE))
		if short <= 0:
			break
		var best := -1
		for r in Defs.RES_COUNT:
			if r == R.PLANKS or r == R.PARTS or c.is_food(r):
				continue
			if best < 0 or int(c.stock[r]) > int(c.stock[best]):
				best = r
		if best < 0 or int(c.stock[best]) <= 0:
			break
		c.stock[best] -= mini(short, int(c.stock[best]))
	var pa := 0
	var pb := 0
	if s.transport != null:
		pa = s.transport.port_of_building(ida)
		pb = s.transport.port_of_building(idb)
	return [s, c, h, pa, pb, ida, idb]

## The straight river leg from port `from` to port `to` as command waypoints.
static func leg(s, from: int, to: int) -> Array:
	var a: Vector2i = s.transport.port(from).berth
	var b: Vector2i = s.transport.port(to).berth
	return [[a.x, a.y], [b.x, b.y]]

static func run(s, n: int) -> void:
	for i in n:
		s.step()

# --- tests --------------------------------------------------------------------------------------------

func test_transport_tech_rows(t) -> void:
	t.check(Tech.TRANSPORT_NODES.size() == DT.TECH_TRANSPORT.size(), "three transport nodes")
	for i in DT.TECH_TRANSPORT.size():
		var a: Dictionary = DT.TECH_TRANSPORT[i]
		var b: Dictionary = Tech.TRANSPORT_NODES[i]
		for k in ["id", "name", "cost", "req", "kinds", "desc"]:
			t.check(str(a[k]) == str(b[k]), "%s.%s matches defs_transport" % [a.id, k])
	var tech = Tech.new()
	var seen := {}
	var clash := ""
	for n in tech.nodes():
		var key := "%d,%d" % [int(n.get("col", -1)), int(n.get("row", -1))]
		if seen.has(key):
			clash += " %s/%s@%s" % [seen[key], n.id, key]
		seen[key] = n.id
	t.check(clash == "", "no two tech nodes share a grid cell:%s" % clash)
	t.check(tech.node("boatbuilding").get("kinds", []) == ["dock"], "node() finds boatbuilding")
	t.check(not tech.kind_unlocked("dock") and not tech.kind_unlocked("harbour") and not tech.kind_unlocked("airport"), "all locked at start")
	tech.unlock("boatbuilding")
	t.check(tech.kind_unlocked("dock") and not tech.kind_unlocked("harbour"), "boatbuilding unlocks the dock only")
	var l = Tech.new()
	l.from_dict(JSON.parse_string(JSON.stringify(tech.to_dict())))
	t.check(l.kind_unlocked("dock"), "the transport node survives save / load")

func test_transport_placement_reasons(t) -> void:
	var a := arena()
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	var e: String = c.placement_error("dock", h.x + 10, h.y - 1)
	t.check(e == "locked: research Boatbuilding first", "dock locked: '%s'" % e)
	e = c.placement_error("harbour", h.x + 8, h.y + 10)
	t.check(e == "locked: research Seafaring first", "harbour locked: '%s'" % e)
	e = c.placement_error("airport", h.x + 6, h.y - 30)
	t.check(e == "locked: research Aviation first", "airport locked: '%s'" % e)
	c.tech.unlock("boatbuilding")
	c.tech.unlock("seafaring")
	c.tech.unlock("aviation")
	e = c.placement_error("dock", h.x + 10, h.y - 1)
	t.check(e == "", "dock on the river bank: '%s'" % e)
	var ts: Dictionary = c.transport_site("dock", h.x + 10, h.y - 1)
	t.check(ts.berth == wv(h.x + 12, h.y) and ts.land == wv(h.x + 9, h.y), "dock berths east, lands west: %s" % str(ts))
	e = c.placement_error("dock", h.x + 20, h.y)
	t.check(e == "needs shoreline", "dock on dry land: '%s'" % e)
	s.world.decks[Defs.tkey(Defs.wrap_x(h.x + 12), h.y + 1)] = 1
	e = c.placement_error("dock", h.x + 10, h.y - 1)
	t.check(e == "too close to a bridge", "a deck beside the footprint: '%s'" % e)
	s.world.decks.erase(Defs.tkey(Defs.wrap_x(h.x + 12), h.y + 1))
	e = c.placement_error("harbour", h.x + 8, h.y + 10)
	t.check(e == "", "harbour on the 4-wide river: '%s'" % e)
	e = c.placement_error("harbour", h.x + 26, h.y - 20)
	t.check(e == "needs open water nearby", "harbour on a 1-wide stream: '%s'" % e)
	e = c.placement_error("harbour", h.x + 20, h.y)
	t.check(e == "needs open water nearby", "harbour on dry land: '%s'" % e)
	e = c.placement_error("airport", h.x + 6, h.y - 30)
	t.check(e == "", "airport on flat grass: '%s'" % e)
	paint(s.world, h.x + 7, h.y - 25, h.x + 7, h.y - 25, T.FOREST)
	e = c.placement_error("airport", h.x + 6, h.y - 30)
	t.check(e == "needs a flat runway", "a tree on the runway: '%s'" % e)
	t.check(s.transport == null, "placement checks make no transport state")

func test_transport_port_built_and_removed(t) -> void:
	var d := two_docks()
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var pa: int = d[3]
	var pb: int = d[4]
	t.check(int(d[5]) > 0 and int(d[6]) > 0, "both docks placed")
	t.check(s.transport != null and pa != 0 and pb != 0, "finishing a dock makes its port")
	if pa == 0 or pb == 0:
		return
	var A: Dictionary = s.transport.port(pa)
	var B: Dictionary = s.transport.port(pb)
	t.check(int(A.kind) == DT.P_DOCK and int(A.pid) == 0, "port A is player 0's dock")
	t.check(A.berth == wv(h.x + 12, h.y) and A.land == wv(h.x + 9, h.y), "A berth / land: %s %s" % [A.berth, A.land])
	t.check(B.berth == wv(h.x + 12, h.y + 30) and B.land == wv(h.x + 9, h.y + 30), "B berth / land: %s %s" % [B.berth, B.land])
	t.check(int(A.side) == 1, "A near the crate is stock-side")
	t.check(int(B.side) == 0, "B 30 tiles out is an outpost")
	# outpost model: goods in B's buffer are not stock
	var before: int = int(c.stock[R.IRON_ORE])
	var put: int = s.transport.buffer_add(s, pb, R.IRON_ORE, 30)
	t.check(put == 30 and int(s.transport.buffer_of(pb)[R.IRON_ORE]) == 30, "30 iron ore wait in B's buffer")
	t.check(int(c.stock[R.IRON_ORE]) == before, "buffered goods are not in stock")
	# a store finished near B makes it stock-side
	var sid: int = c.place("storage", h.x + 6, h.y + 27)
	if sid > 0:
		c.debug_complete(sid)
		t.check(int(s.transport.port(pb).side) == 1, "a store near B makes it stock-side")
		var ds: String = c.deconstruct(sid)
		t.check(ds == "" and int(s.transport.port(pb).side) == 0, "the store gone: B is an outpost again ('%s')" % ds)
	else:
		t.check(false, "storage near B placed: '%s'" % c.placement_error("storage", h.x + 6, h.y + 27))
	var er: String = c.deconstruct(int(d[6]))
	t.check(er == "", "dock B deconstructed: '%s'" % er)
	t.check(s.transport.port_of_building(int(d[6])) == 0 and not s.transport.ports.has(pb), "B's port went with it")
	t.check(int(c.stock[R.IRON_ORE]) == before + 30, "its buffer went to stock")
	t.check(s.transport.port_of_building(int(d[5])) == pa, "A stays")

func test_transport_line_commands(t) -> void:
	var d := two_docks()
	var s = d[0]
	var c = d[1]
	var pa: int = d[3]
	var pb: int = d[4]
	if pa == 0 or pb == 0:
		t.check(false, "docks built")
		return
	var pts := leg(s, pb, pa)
	var real: int = WaterRoute.validate(s.world, Lines.pts_from_cmd(pts), false, 400)
	t.check(real == 0, "the real water validator takes the straight river leg: %d" % real)
	if real != 0:
		s.transport.water = Lines.LegWater.new()
	t.check(Commands.scope_of("line") == Commands.PLAYER and Commands.scope_of("board") == Commands.PLAYER \
		and Commands.scope_of("line_del") == Commands.PLAYER and Commands.scope_of("vessel") == Commands.PLAYER
		and Commands.scope_of("vessel_del") == Commands.PLAYER, "PLAYER scope")
	# refused: same dock, missing dock, no money; nothing changes and the reason is said
	s.events.clear()
	s.enqueue(Commands.line(s.tick, pa, pa, DT.V_BARGE, [], 2, pts))
	s.step()
	t.check(s.transport.lines.is_empty() and has_event(s.events, Lines.reason_text(Lines.R_SAME, DT.V_BARGE)), "same dock refused: %s" % str(s.events))
	s.enqueue(Commands.line(s.tick, pb, 987654, DT.V_BARGE, [], 2, pts))
	s.step()
	t.check(s.transport.lines.is_empty() and has_event(s.events, Lines.reason_text(Lines.R_NO_PORT, DT.V_BARGE)), "missing dock refused")
	var planks: int = int(c.stock[R.PLANKS])
	c.stock[R.PLANKS] = 0
	s.events.clear()
	s.enqueue(Commands.line(s.tick, pb, pa, DT.V_BARGE, [R.IRON_ORE], 0, pts))
	s.step()
	t.check(s.transport.lines.is_empty() and has_event(s.events, Lines.reason_text(Lines.R_COST, DT.V_BARGE)), "no planks refused: %s" % str(s.events))
	c.stock[R.PLANKS] = planks
	s.enqueue({"type": "line", "tick": s.tick, "by": 5, "a": pb, "b": pa, "v": DT.V_BARGE, "res": [], "dir": 0, "pts": pts, "n": 1, "op": 0})
	s.step()
	t.check(s.transport.lines.is_empty(), "a command from an absent player is ignored")
	# accepted, sent the way the network sends it (JSON: ints come back as floats)
	var cmd: Dictionary = JSON.parse_string(JSON.stringify(Commands.line(s.tick, pb, pa, DT.V_BARGE, [R.IRON_ORE], 0, pts)))
	planks = int(c.stock[R.PLANKS])
	s.enqueue(cmd)
	s.step()
	t.check(s.transport.lines.size() == 1, "the line is made (reason %d)" % int(s.transport.last_reason))
	t.check(int(c.stock[R.PLANKS]) == planks - 40, "the barge cost 40 planks")
	t.check(s.transport.vessels.size() == 1, "one barge based at B")
	var lid: int = int(s.transport.lines.keys()[0])
	s.enqueue(Commands.vessel(s.tick, lid))
	s.step()
	t.check(s.transport.vessels.size() == 2, "a second barge on the line (B has 2 berths)")
	s.events.clear()
	s.enqueue(Commands.vessel(s.tick, lid))
	s.step()
	t.check(s.transport.vessels.size() == 2 and not s.events.is_empty(), "a third is refused with a reason: %s" % str(s.events))
	s.enqueue(Commands.line_del(s.tick, lid))
	s.step()
	t.check(s.transport.lines.is_empty(), "line_del removes the line")
	s.events.clear()
	s.enqueue(Commands.line_del(s.tick, lid))
	s.step()
	t.check(has_event(s.events, Lines.reason_text(Lines.R_NO_LINE, 0)), "deleting it twice says why: %s" % str(s.events))

func test_transport_barge_buffer_to_stock(t) -> void:
	var d := two_docks()
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var pa: int = d[3]
	var pb: int = d[4]
	if pa == 0 or pb == 0:
		t.check(false, "docks built")
		return
	if WaterRoute.validate(s.world, Lines.pts_from_cmd(leg(s, pb, pa)), false, 400) != 0:
		s.transport.water = Lines.LegWater.new()
	s.enqueue(Commands.line(s.tick, pb, pa, DT.V_BARGE, [R.IRON_ORE], 0, leg(s, pb, pa)))
	s.step()
	t.check(s.transport.lines.size() == 1, "line B -> A carrying iron ore")
	# the haul hook: a pile beside the outpost goes to B's buffer, one near the crate to storage
	var tk: int = c.ground.drop(c, R.IRON_ORE, 4, wv(h.x + 8, h.y + 31))
	var ag: Dictionary = c.agents[0]
	var ok: bool = c.ground.start_haul(c, ag, tk) if tk >= 0 else false
	t.check(ok and int(ag.task.get("port", 0)) == pb and int(ag.task.get("to", 0)) == int(d[6]), "a far pile is hauled to the outpost dock: %s" % str(ag.task))
	var tk2: int = c.ground.drop(c, R.IRON_ORE, 4, wv(h.x + 3, h.y + 3))
	var ag2: Dictionary = c.agents[1]
	var ok2: bool = c.ground.start_haul(c, ag2, tk2) if tk2 >= 0 else false
	t.check(ok2 and not ag2.task.has("port"), "a pile by the crate goes to storage: %s" % str(ag2.task))
	# the barge: 60 in B's buffer (half a hold) sail to A and land in stock
	var before: int = int(c.stock[R.IRON_ORE])
	s.transport.buffer_add(s, pb, R.IRON_ORE, 60)
	t.check(int(c.stock[R.IRON_ORE]) == before, "not stock yet")
	var got := false
	for i in 3000:
		s.step()
		if int(c.stock[R.IRON_ORE]) >= before + 60:
			got = true
			break
	t.check(got, "the barge delivered 60 iron ore to stock (stock %d, was %d, buffer %d)" % [int(c.stock[R.IRON_ORE]), before, int(s.transport.buffer_of(pb)[R.IRON_ORE])])

## Both docks, a line A -> B with a barge at A, the hero on A's landing. [d..., line id]
static func hero_setup(seed_v: int = 515151) -> Array:
	var d := two_docks(seed_v)
	var s = d[0]
	var pa: int = d[3]
	var pb: int = d[4]
	if pa == 0 or pb == 0:
		return d
	if WaterRoute.validate(s.world, Lines.pts_from_cmd(leg(s, pa, pb)), false, 400) != 0:
		s.transport.water = Lines.LegWater.new()
	s.enqueue(Commands.line(s.tick, pa, pb, DT.V_BARGE, [R.IRON_ORE], 0, leg(s, pa, pb)))
	s.step()
	var land: Vector2i = s.transport.port(pa).land
	s._set_hero(land.x * Defs.SUB + Defs.SUB / 2, land.y * Defs.SUB + Defs.SUB / 2)
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	s.step()
	return d

func test_transport_hero_rides(t) -> void:
	var d := hero_setup()
	var s = d[0]
	var pa: int = d[3]
	var pb: int = d[4]
	if pa == 0 or pb == 0 or s.transport.lines.is_empty():
		t.check(false, "docks and line built")
		return
	s.events.clear()
	s.enqueue(Commands.board(s.tick, pb, pa))
	s.step()
	t.check(s.transport.hero_aboard(0) == 0 and not s.events.is_empty(), "boarding at the far dock is refused: %s" % str(s.events))
	s.enqueue(Commands.board(s.tick, pa, pb))
	s.step()
	t.check(s.transport.hero_aboard(0) != 0 and s.hero_riding(0), "the hero boards at A")
	t.check(s.hero_guard == Sim.ABOARD_GUARD, "aboard = guarded")
	var hp: int = s.hero_hp
	s.hurt_hero(50, "a test")
	t.check(s.hero_hp == hp, "no damage while aboard")
	s.enqueue(Commands.board(s.tick, pa, pb))
	s.step()
	t.check(s.transport.last_reason == Lines.R_ABOARD, "boarding twice is refused (%d)" % int(s.transport.last_reason))
	var landed := false
	for i in 3000:
		s.step()
		if s.hero_guard < Sim.ABOARD_GUARD:
			landed = true
			break
	t.check(landed, "the hero lands")
	t.check(s.hero_tile() == s.transport.port(pb).land, "on B's landing: %s vs %s" % [s.hero_tile(), s.transport.port(pb).land])
	t.check(s.hero_guard == 0 and not s.hero_riding(0), "guard cleared on landing")

func test_transport_port_destroyed_under_hero(t) -> void:
	var d := hero_setup()
	var s = d[0]
	var c = d[1]
	var pa: int = d[3]
	var pb: int = d[4]
	if pa == 0 or pb == 0 or s.transport.lines.is_empty():
		t.check(false, "docks and line built")
		return
	s.enqueue(Commands.board(s.tick, pa, pb))
	run(s, 200)
	t.check(s.hero_riding(0), "sailing")
	var er: String = c.deconstruct(int(d[6]))
	t.check(er == "", "destination dock deconstructed: '%s'" % er)
	s.step()
	t.check(not s.hero_riding(0) and s.hero_guard < Sim.ABOARD_GUARD, "the hero is put ashore")
	var ht: Vector2i = s.hero_tile()
	t.check(s.world.passable(ht.x, ht.y), "on a land tile: %s" % ht)
	t.check(s.transport.lines.is_empty(), "the line went with the dock")

func test_transport_save_load_mid_voyage(t) -> void:
	var d := hero_setup()
	var s = d[0]
	var pa: int = d[3]
	var pb: int = d[4]
	if pa == 0 or pb == 0 or s.transport.lines.is_empty():
		t.check(false, "docks and line built")
		return
	s.enqueue(Commands.board(s.tick, pa, pb))
	run(s, 150)
	t.check(s.hero_riding(0), "mid-voyage")
	var dd = s.to_dict()
	t.check(dd.has("transport"), "the save carries transport")
	var l = Sim.new()
	l.from_dict(JSON.parse_string(JSON.stringify(dd)))
	t.check(l.state_hash() == s.state_hash(), "same hash after load")
	t.check(l.transport != null and l.hero_riding(0), "still aboard after load")
	t.check(l.players[0].colony.port_host == l, "the loaded colony hooks to the loaded sim")
	t.check(l.hero_guard == Sim.ABOARD_GUARD, "the guard is saved")
	if s.transport.water is Lines.LegWater:
		l.transport.water = Lines.LegWater.new()
	for i in 1500:
		s.step()
		l.step()
	t.check(l.state_hash() == s.state_hash(), "same hash 1500 ticks on")
	t.check(not l.hero_riding(0) and l.hero_tile() == l.transport.port(pb).land, "the loaded hero lands at B")

func test_transport_migrants_by_ship(t) -> void:
	var a := arena()
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	c.tech.unlock("boatbuilding")
	c.tech.unlock("seafaring")
	var id: int = c.place("harbour", h.x + 8, h.y + 10)
	t.check(id > 0, "harbour placed: '%s'" % c.placement_error("harbour", h.x + 8, h.y + 10))
	if id <= 0:
		return
	t.check(not (s.transport != null and s.transport.migrant_ship(s, 0, 3)), "no ship before the harbour is finished")
	c.debug_complete(id)
	var hp: int = s.transport.port_of_building(id)
	t.check(hp != 0 and int(s.transport.port(hp).kind) == DT.P_HARBOUR, "a harbour port")
	var top := 0
	for ag in c.agents:
		top = maxi(top, int(ag.id))
	s.events.clear()
	t.check(s.transport.migrant_ship(s, 0, 3), "a migrant ship is on its way")
	run(s, DT.ARRIVE_TICKS - 5)
	t.check(not has_event(s.events, "arrived by ship"), "not yet")
	run(s, 10)
	t.check(has_event(s.events, "3 people arrived by ship."), "3 people stepped off: %s" % str(s.events))
	var land: Vector2i = s.transport.port(hp).land
	var near := 0
	for ag in c.agents:
		if int(ag.id) <= top:
			continue
		var at := Vector2i(int(ag.x) / Defs.SUB, int(ag.y) / Defs.SUB)
		if Defs.tile_dist(at, land) <= 8:
			near += 1
	t.check(near == 3, "they arrive by the harbour (%d of 3)" % near)

func test_transport_determinism(t) -> void:
	var hs: Array = []
	for k in 2:
		var d := hero_setup(616161)
		var s = d[0]
		if int(d[3]) == 0 or s.transport.lines.is_empty():
			t.check(false, "docks and line built")
			return
		s.transport.buffer_add(s, int(d[4]), R.IRON_ORE, 70)
		s.enqueue(Commands.board(s.tick, int(d[3]), int(d[4])))
		run(s, 900)
		hs.append(s.state_hash())
	t.check(hs[0] == hs[1], "two runs, same hash")

func test_transport_no_dock_inert(t) -> void:
	var hs: Array = []
	for k in 2:
		var s = Sim.new()
		s.new_game(777)
		if k == 1:
			s.players[0].colony.port_host = null
		run(s, 400)
		t.check(s.transport == null, "no dock, no transport state")
		t.check(not s.to_dict().has("transport"), "no transport key in the save")
		hs.append(s.state_hash())
	t.check(hs[0] == hs[1], "the hooks change nothing without a dock")

## v023-leak: the colony's port_host back-ref is weak, so a dropped Sim (and its colony, world and scripts) is freed.
## A strong ref made a Sim <-> Colony cycle: every Sim outlived the game ("34 resources still in use at exit").
func test_transport_sim_freed(t) -> void:
	var s = Sim.new()
	s.new_game(777)
	var c = s.players[0].colony
	t.check(c.port_host == s, "the colony still reads its sim while the sim lives")
	var ws: WeakRef = weakref(s)
	var wc: WeakRef = weakref(c)
	c = null
	s = null
	t.check(ws.get_ref() == null, "a dropped Sim is freed (no Sim <-> Colony cycle)")
	t.check(wc.get_ref() == null, "its colony goes with it")
