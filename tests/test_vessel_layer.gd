extends RefCounted
## Lane v022-tr-views (transport plan lane H): game/vessel_layer.gd draws sim.transport's vessels (boats on the
## water in the y-sorted world, planes flying over it with a ground shadow, migrant ships sailing in) with a hover
## card. A real Transport (sim/transport/transport.gd) with ports added through add_port and vessel records made by
## Vessel.make and set sailing by hand, on a small fake sim (players + tick + transport), so no world generation.
## Covered: 50 vessels stepped with the pool reused and bounded, view culling, x wrap, fog (others only on live
## vision, mine always plus an x-ray copy under fog), boat facing, plane altitude / z / heading / shadow, migrant
## ships, the hover card (kind, owner, riders and cargo, destination, ETA; privacy for others), idle cost and the
## placeholder art contract (one look per kind).

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Transport = preload("res://sim/transport/transport.gd")
const VesselLayer = preload("res://game/vessel_layer.gd")
const VesselArt = preload("res://game/art/vessel_art.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const VP := Vector2(960, 540)            # view in world px (1920x1080 at 2x)
const BIG := Vector2(6000, 3000)

class AllVision extends RefCounted:
	func is_live(_tx: int, _ty: int) -> bool:
		return true
	func is_explored(_tx: int, _ty: int) -> bool:
		return true

class NoVision extends RefCounted:
	func is_live(_tx: int, _ty: int) -> bool:
		return false
	func is_explored(_tx: int, _ty: int) -> bool:
		return false

class FakePlayer extends RefCounted:
	var name := ""
	var color := 0
	var explore = null

class FakeSim extends RefCounted:
	var players: Array = []
	var tick := 3000
	var transport = null

static func _sim(vision = null) -> FakeSim:
	var s := FakeSim.new()
	for i in 3:
		var p := FakePlayer.new()
		p.name = ["Sam", "Jake", ""][i]
		p.color = i
		p.explore = vision if vision != null else AllVision.new()
		s.players.append(p)
	return s

## Ports: dock A (100,100), dock B (160,100), harbour H (100,130), airports C (100,160) and D (160,160).
static func _transport(s: FakeSim):
	var tr = Transport.new()
	s.transport = tr
	tr.add_port(s, 0, DT.P_DOCK, 1, Vector2i(100, 100), Vector2i(100, 99))
	tr.add_port(s, 0, DT.P_DOCK, 2, Vector2i(160, 100), Vector2i(160, 99))
	tr.add_port(s, 0, DT.P_HARBOUR, 3, Vector2i(100, 130), Vector2i(100, 129))
	tr.add_port(s, 0, DT.P_AIRPORT, 4, Vector2i(100, 160), Vector2i(100, 159))
	tr.add_port(s, 0, DT.P_AIRPORT, 5, Vector2i(160, 160), Vector2i(160, 159))
	return tr

static func _port(tr, kind: int, n: int = 0) -> int:
	var seen := 0
	for id in tr.ports:
		if int(tr.ports[id].kind) == kind:
			if seen == n:
				return int(id)
			seen += 1
	return 0

## A vessel sailing a -> b toward port `to`, `elapsed` ticks into the leg.
static func _sail(s: FakeSim, tr, pid: int, kind: int, a: Vector2i, b: Vector2i, to: int, elapsed: int) -> Dictionary:
	var v := Vessel.make(tr._new_id(), pid, kind, 0, 0, a, int(s.tick))
	v.pts = [a, b]
	v.st = Vessel.ST_SAILING
	v.to = to
	v.t0 = int(s.tick) - elapsed
	v.t1 = int(v.t0) + Vessel.leg_ticks(v)
	tr.vessels[int(v.id)] = v
	return v

## A vessel docked at port `at` (state st).
static func _dock(s: FakeSim, tr, pid: int, kind: int, at: int, st: int = Vessel.ST_SLEEPING) -> Dictionary:
	var v := Vessel.make(tr._new_id(), pid, kind, 0, at, tr.ports[at].berth, int(s.tick))
	v.st = st
	tr.vessels[int(v.id)] = v
	return v

## [layer, ysort, holder, shadows] under t.root; _done frees it.
func _make(t, s, me: int) -> Array:
	var holder := Node2D.new()
	t.root.add_child(holder)
	var sh := Node2D.new()
	holder.add_child(sh)
	var ys := Node2D.new()
	ys.y_sort_enabled = true
	holder.add_child(ys)
	var layer = VesselLayer.new()
	holder.add_child(layer)
	layer.sim = s
	layer.ysort = ys
	layer.shadows = sh
	layer.me = me
	return [layer, ys, holder, sh]

func _go(layer, tile: Vector2, vp: Vector2 = VP) -> Vector2:
	var cam := tile * float(Defs.TILE_PX)
	var cpx := float(Defs.CHUNK_SIZE * Defs.TILE_PX)
	layer.origin_x = snappedf(cam.x, cpx)
	layer.origin_y = snappedf(cam.y, cpx)
	layer.update_view(cam.x, cam.y, vp, 1.0)
	return cam

func _visible(n: Node) -> int:
	var k := 0
	for c in n.get_children():
		if c.visible:
			k += 1
	return k

func _done(m: Array) -> void:
	VesselLayer.transport_override = null
	(m[2] as Node).queue_free()

# --- tests ------------------------------------------------------------------------------------------------

func test_fifty_vessels_pool_and_culling(t) -> void:
	var s := _sim()
	var tr = _transport(s)
	var b := _port(tr, DT.P_DOCK, 1)
	var air_to := _port(tr, DT.P_AIRPORT, 1)
	for i in 50:
		var kind: int = [DT.V_BARGE, DT.V_SHIP, DT.V_CARGO_PLANE][i % 3]
		var a := Vector2i(100 + i, 100 + (i % 5) * 2)
		_sail(s, tr, i % 2, kind, a, a + Vector2i(40, 0), air_to if kind == DT.V_CARGO_PLANE else b, 30 + i)
	var m := _make(t, s, 0)
	var layer = m[0]
	for f in 20:
		s.tick += 3
		_go(layer, Vector2(125, 104), BIG)
		t.check(layer.shown_count == 50, "frame %d: all 50 vessels drawn (got %d)" % [f, layer.shown_count])
	t.check(layer.pool_size() == 50, "50 vessels use 50 pooled crafts (got %d)" % layer.pool_size())
	t.check(_visible(m[1]) == 34, "the 34 boats sit in the y-sorted world (got %d)" % _visible(m[1]))
	# culling: a 960 px view round x 125 holds only part of the 50
	_go(layer, Vector2(100, 104))
	var part: int = layer.shown_count
	t.check(part > 0 and part < 50, "a 960 px view culls: some, not all (got %d)" % part)
	t.check(layer.pool_size() == 50, "culling does not grow the pool")
	# far away: nothing drawn, nothing visible, pool kept
	_go(layer, Vector2(900, 600))
	t.check(layer.shown_count == 0, "nothing drawn far away")
	t.check(_visible(m[1]) == 0 and _visible(m[3]) == 0, "every pooled boat and shadow hidden")
	_go(layer, Vector2(125, 104), BIG)
	t.check(layer.shown_count == 50 and layer.pool_size() == 50, "back: 50 drawn from the same 50 crafts")
	# half the vessels gone: the pool keeps its size, half is drawn
	var ids: Array = tr.vessels.keys()
	for i in 25:
		tr.vessels.erase(ids[i])
	_go(layer, Vector2(125, 104), BIG)
	t.check(layer.shown_count == 25 and layer.pool_size() == 50, "25 left: 25 drawn, pool stays 50")
	# every vessel gone: the layer empties and then costs nothing
	tr.vessels.clear()
	_go(layer, Vector2(125, 104), BIG)
	t.check(layer.shown_count == 0 and _visible(m[1]) == 0, "no vessels: nothing drawn")
	var wf: int = layer.work_frames
	_go(layer, Vector2(125, 104), BIG)
	t.check(layer.work_frames == wf, "no vessels and nothing live: no work")
	_done(m)

func test_idle_without_transport(t) -> void:
	var s := _sim()
	var m := _make(t, s, 0)
	var layer = m[0]
	for i in 5:
		_go(layer, Vector2(100, 100))
	t.check(layer.work_frames == 0 and layer.pool_size() == 0, "no sim.transport: zero work, no nodes")
	_done(m)

func test_x_wrap(t) -> void:
	var s := _sim()
	var tr = _transport(s)
	var w := Defs.WORLD_W
	var v := _dock(s, tr, 0, DT.V_BARGE, _port(tr, DT.P_DOCK))
	v.pts = [Vector2i(w - 2, 100)]
	var m := _make(t, s, 0)
	var layer = m[0]
	var cam := _go(layer, Vector2(w + 1, 100))       # camera past the seam (unwrapped x)
	t.check(layer.shown(int(v.id)), "a vessel just west of the seam is drawn from east of it")
	var n: Node2D = layer.node_of(int(v.id))
	if n != null:
		var wx: float = n.position.x + layer.origin_x
		t.check(absf(wx - cam.x) < VP.x * 0.5, "drawn at the copy nearest the camera (dx %.0f px)" % (wx - cam.x))
	_done(m)

func test_fog_and_xray(t) -> void:
	var s := _sim(NoVision.new())
	var tr = _transport(s)
	var a := _port(tr, DT.P_DOCK)
	var mine := _dock(s, tr, 0, DT.V_BARGE, a)
	var theirs := _dock(s, tr, 1, DT.V_SHIP, _port(tr, DT.P_HARBOUR))
	var m := _make(t, s, 0)
	var layer = m[0]
	_go(layer, Vector2(100, 115), BIG)
	t.check(layer.shown(int(mine.id)), "my vessel shows under fog")
	t.check(not layer.shown(int(theirs.id)), "someone else's vessel is hidden off my live vision")
	var g: Node2D = layer.ghost_of(int(mine.id))
	t.check(g != null and g.visible and layer.ghost_count == 1, "my vessel under fog gets the x-ray copy")
	for p in s.players:
		p.explore = AllVision.new()
	_go(layer, Vector2(100, 115), BIG)
	t.check(layer.shown(int(theirs.id)), "someone else's vessel shows on my live vision")
	g = layer.ghost_of(int(mine.id))
	t.check(g != null and not g.visible and layer.ghost_count == 0, "no x-ray copy in plain sight")
	_done(m)

func test_boat_facing(t) -> void:
	var s := _sim()
	var tr = _transport(s)
	var v := _sail(s, tr, 0, DT.V_BARGE, Vector2i(150, 100), Vector2i(110, 100), _port(tr, DT.P_DOCK), 100)
	var m := _make(t, s, 0)
	var layer = m[0]
	_go(layer, Vector2(140, 100), BIG)
	# v0.2.3 art: 8 baked facings (VesselArt.facing_of), the node never mirrored or rotated
	var n: Node2D = layer.node_of(int(v.id))
	var c = layer._live.get(int(v.id))
	t.check(n != null and c != null and c.fi == 4 and n.scale == Vector2.ONE, "a barge sailing west faces west (facing %d)" % (c.fi if c != null else -9))
	if c == null:
		_done(m)
		return
	t.check(c.body.texture == VesselArt.textures(DT.V_BARGE)[4].body, "drawn with the west-facing art")
	v.pts = [Vector2i(110, 100), Vector2i(150, 100)]
	Vessel.forget(v)
	_go(layer, Vector2(140, 100), BIG)
	t.check(c.fi == 0 and c.body.texture == VesselArt.textures(DT.V_BARGE)[0].body, "and east when it turns east (facing %d)" % c.fi)
	v.st = Vessel.ST_UNLOADING
	_go(layer, Vector2(140, 100), BIG)
	t.check(c.fi == 0, "docked keeps the last facing")
	var sh: Sprite2D = layer.shadow_of(int(v.id))
	t.check(sh != null and sh.visible and sh.get_parent() == m[3], "a boat's water shadow is on the shadow layer")
	_done(m)

func test_plane_flight(t) -> void:
	var s := _sim()
	var tr = _transport(s)
	var c := _port(tr, DT.P_AIRPORT)
	var d := _port(tr, DT.P_AIRPORT, 1)
	# 60 tiles east, half way: cruising
	var v := _sail(s, tr, 0, DT.V_CARGO_PLANE, Vector2i(100, 160), Vector2i(160, 160), d, 30 * 3)
	var m := _make(t, s, 0)
	var layer = m[0]
	_go(layer, Vector2(130, 160))
	var n: Node2D = layer.node_of(int(v.id))
	var sh: Sprite2D = layer.shadow_of(int(v.id))
	t.check(n != null and n.z_index == VesselLayer.PLANE_Z, "a flying plane is drawn over the world")
	if n != null:
		var ground := Vessel.pos_of(v, float(s.tick)) * float(Defs.TILE_PX) - Vector2(layer.origin_x, layer.origin_y)
		t.check(absf(ground.y - n.position.y - VesselLayer.ALT_MAX) <= 1.0,
			"at cruise it flies ALT_MAX above its ground point (%.1f)" % (ground.y - n.position.y))
		var cr = layer._live.get(int(v.id))
		t.check(cr != null and cr.fi == 0 and n.rotation == 0.0, "flying east it is drawn facing east (facing %d)" % (cr.fi if cr != null else -9))
		t.check(sh.visible and sh.position.y > n.position.y + 20.0, "its shadow is on the ground below it")
	# just after take-off: low; on the ground: z 0
	v.t0 = int(s.tick) - 3
	_go(layer, Vector2(130, 160))
	var low: float = VesselLayer._alt_of(v, float(s.tick))
	t.check(low > 0.0 and low < VesselLayer.ALT_MAX * 0.2, "climbing just after take-off (alt %.1f)" % low)
	v.st = Vessel.ST_LOADING
	v.pts = [tr.ports[c].berth]
	Vessel.forget(v)
	_go(layer, Vector2(100, 160))
	t.check(n.z_index == 0, "a plane on the runway is drawn on the ground")
	_done(m)

func test_hover_card(t) -> void:
	var s := _sim()
	var tr = _transport(s)
	var h := _port(tr, DT.P_HARBOUR)
	var v := _sail(s, tr, 0, DT.V_SHIP, Vector2i(100, 120), Vector2i(100, 140), h, 10)
	v.hero = 1
	v.hold[Defs.Res.BREAD] = 40
	v.hold[Defs.Res.WOOL] = 20
	var o := _sail(s, tr, 1, DT.V_BARGE, Vector2i(130, 100), Vector2i(150, 100), _port(tr, DT.P_DOCK, 1), 10)
	o.hold[Defs.Res.LOGS] = 30
	var m := _make(t, s, 0)
	var layer = m[0]
	_go(layer, Vector2(110, 115), BIG)
	var n: Node2D = layer.node_of(int(v.id))
	layer.mouse_local = n.position + Vector2(0, -10)
	_go(layer, Vector2(110, 115), BIG)
	var txt: String = layer.hover_text()
	t.check(layer.hover_shown(), "hovering my ship opens the card")
	for want in ["Cargo ship", "Your colony", "your hero", "40 bread", "20 wool", "Sailing to the Harbour", "Arrives in"]:
		t.check(txt.contains(want), "my card says '%s' (got %s)" % [want, txt.replace("\n", " | ")])
	var on: Node2D = layer.node_of(int(o.id))
	layer.mouse_local = on.position + Vector2(0, -5)
	_go(layer, Vector2(110, 115), BIG)
	txt = layer.hover_text()
	t.check(txt.contains("River barge") and txt.contains("Jake's colony") and txt.contains("Sailing"),
		"someone else's card: kind, owner, moving (got %s)" % txt.replace("\n", " | "))
	t.check(not txt.contains("logs") and not txt.contains("Arrives"), "someone else's cargo and route stay private")
	layer.mouse_local = Vector2(-99999, -99999)
	_go(layer, Vector2(110, 115), BIG)
	t.check(not layer.hover_shown(), "off every vessel: no card")
	_done(m)

func test_hover_lines_docked(t) -> void:
	var s := _sim()
	var tr = _transport(s)
	var a := _port(tr, DT.P_DOCK)
	var v := _dock(s, tr, 0, DT.V_BARGE, a, Vessel.ST_LOADING)
	var txt := "\n".join(VesselLayer.hover_lines(s, tr, v, 0, int(s.tick), false))
	t.check(txt.contains("Loading at the Dock") and txt.contains("Empty"), "docked + loading + empty (got %s)" % txt.replace("\n", " | "))
	v.st = Vessel.ST_SLEEPING
	txt = "\n".join(VesselLayer.hover_lines(s, tr, v, 0, int(s.tick), false))
	t.check(txt.contains("Waiting at the Dock"), "sleeping reads as waiting")
	v.hero = 2
	txt = "\n".join(VesselLayer.hover_lines(s, tr, v, 0, int(s.tick), false))
	t.check(txt.contains("Jake's hero"), "another player's hero aboard is named")
	txt = "\n".join(VesselLayer.hover_lines(s, tr, v, 1, int(s.tick), false))
	t.check(txt.contains("Sam's colony") and txt.contains("Docked") and not txt.contains("hero"),
		"a stranger reads only kind, owner, docked (got %s)" % txt.replace("\n", " | "))
	t.check(VesselLayer.eta_text(Defs.DAY_TICKS / 8) == "about 3 hours" and VesselLayer.eta_text(-5) == "under half an hour",
		"ETA text in game hours (fs-final: the lines panel's words)")

func test_migrant_ship(t) -> void:
	var s := _sim()
	var tr = _transport(s)
	var h := _port(tr, DT.P_HARBOUR)
	tr.arrivals.append({"id": 900, "pid": 0, "n": 5, "port": h, "tile": tr.ports[h].land, "t1": int(s.tick) + DT.ARRIVE_TICKS / 2})
	var m := _make(t, s, 0)
	var layer = m[0]
	_go(layer, Vector2(100, 130), BIG)
	t.check(layer.shown(-900), "a migrant ship is drawn while it sails in")
	var n: Node2D = layer.node_of(-900)
	if n != null:
		var berth := (Vector2(tr.ports[h].berth) + Vector2(0.5, 0.5)) * float(Defs.TILE_PX) - Vector2(layer.origin_x, layer.origin_y)
		var dist := n.position.distance_to(berth) / float(Defs.TILE_PX)
		t.check(dist > 2.0 and dist < float(VesselLayer.ARRIVE_FROM) * 1.5, "half way in: off the berth (%.1f tiles)" % dist)
		layer.mouse_local = n.position + Vector2(0, -10)
		_go(layer, Vector2(100, 130), BIG)
		var txt: String = layer.hover_text()
		t.check(txt.contains("5 new arrivals") and txt.contains("Harbour") and txt.contains("Arrives in"),
			"its card: N new arrivals to the harbour (got %s)" % txt.replace("\n", " | "))
	tr.arrivals.clear()
	_go(layer, Vector2(100, 130), BIG)
	t.check(not layer.shown(-900), "landed: gone")
	_done(m)

func test_placeholder_art_contract(t) -> void:
	var looks := VesselArt.build()
	for kind in [DT.V_BARGE, DT.V_SHIP, DT.V_CARGO_PLANE, DT.V_PASSENGER_PLANE]:
		t.check(looks.has(kind), "a look for kind %d" % kind)
		if not looks.has(kind):
			continue
		var lk: Dictionary = looks[kind]
		var im: Image = lk.img
		var fl: Image = lk.flag
		var org: Vector2i = lk.org
		t.check(im.get_width() > 16 and im.get_size() == fl.get_size(), "kind %d: body and flag layers match" % kind)
		t.check(Rect2i(Vector2i.ZERO, im.get_size()).has_point(org), "kind %d: anchor inside the drawing" % kind)
		t.check(not im.is_invisible(), "kind %d: something drawn" % kind)
		# v0.2.3 art: 8 facings, each with its own body / flag / shadow, a hover box round the anchor
		var fs: Array = VesselArt.facings(kind)
		t.check(fs.size() == VesselArt.FACINGS, "kind %d: 8 facings (%d)" % [kind, fs.size()])
		for i in fs.size():
			var f: Dictionary = fs[i]
			var fim: Image = f.img
			t.check(fim.get_size() == (f.flag as Image).get_size() and not fim.is_invisible() and not (f.flag as Image).is_invisible(),
				"kind %d facing %d: body and family flag drawn, same size" % [kind, i])
			t.check(not (f.shadow as Image).is_invisible() and (f.hit as Rect2).size.x > 8.0 and (f.hit as Rect2).size.y > 4.0,
				"kind %d facing %d: a shadow and a hover box" % [kind, i])
		t.check((fs[0].img as Image).get_data() != (fs[4].img as Image).get_data(), "kind %d: east and west drawn apart" % kind)
		t.check((VesselArt.stack_of(kind, 0) != Vector2.ZERO) == (kind == DT.V_SHIP), "kind %d: a smokestack only on the ship" % kind)
	t.check(VesselArt.facing_of(Vector2(1, 0)) == 0 and VesselArt.facing_of(Vector2(0, 1)) == 2 and VesselArt.facing_of(Vector2(-1, -1)) == 5,
		"facing_of: east 0, south 2, north-west 5")
	t.check(VesselArt.facing_of(Vector2(1, 0.6), 0) == 0 and VesselArt.facing_of(Vector2(0, 1), 0) == 2,
		"facing_of keeps the shown facing near its sector edge, turns past it")
	t.check(VesselArt.facing_of(Vector2.ZERO, 3) == 3, "facing_of: no heading keeps the facing")

## v0.2.3 int (2a): the in-game path. A real Sim (new_game) owns the Transport on sim.transport (API.md 1); the layer
## reads it with no transport_override, sim.step() moves it, and an empty one leaves the hash and the save alone.
func test_real_sim_path(t) -> void:
	VesselLayer.transport_override = null
	var s = Sim.new()
	s.new_game(4242)
	var h0: int = s.state_hash()
	t.check(s.transport == null and VesselLayer.transport_of(s) == null, "new game: no sim.transport, the layer sees none")
	s.transport = Transport.new()
	t.check(s.state_hash() == h0 and not s.to_dict().has("transport"), "an empty sim.transport: same hash, no save key")
	var tr = s.transport
	var home: Vector2i = s.players[0].colony.home
	var a: int = tr.add_port(s, 0, DT.P_DOCK, 1, home + Vector2i(4, 0), home + Vector2i(3, 0))
	var b: int = tr.add_port(s, 0, DT.P_DOCK, 2, home + Vector2i(16, 0), home + Vector2i(15, 0))
	var hb: int = tr.add_port(s, 0, DT.P_HARBOUR, 3, home + Vector2i(4, 6), home + Vector2i(3, 6))
	t.check(s.state_hash() != h0 and s.to_dict().has("transport"), "a port: hashed and saved")
	var v := Vessel.make(tr._new_id(), 0, DT.V_BARGE, 0, a, tr.ports[a].berth, int(s.tick))
	v.pts = [tr.ports[a].berth, tr.ports[b].berth]
	v.st = Vessel.ST_SAILING
	v.to = b
	v.t0 = int(s.tick)
	v.t1 = int(v.t0) + Vessel.leg_ticks(v)
	tr.vessels[int(v.id)] = v
	var aid: int = tr._new_id()
	tr.arrivals.append({"id": aid, "pid": 0, "n": 3, "port": hb, "tile": tr.ports[hb].land, "t1": int(s.tick) + 30})
	tr._refresh_due()
	var m := _make(t, s, 0)
	var layer = m[0]
	_go(layer, Vector2(home) + Vector2(10, 3), BIG)
	t.check(VesselLayer.transport_of(s) == tr, "the layer reads sim.transport (no override)")
	t.check(layer.shown(int(v.id)), "a sailing barge on the real sim is drawn")
	t.check(layer.shown(-aid), "a migrant ship coming in on the real sim is drawn")
	var n0: Node2D = layer.node_of(int(v.id))
	var x0: float = n0.position.x if n0 != null else 0.0
	var pop0: int = s.players[0].colony.population()
	for i in 31:
		s.step()
	_go(layer, Vector2(home) + Vector2(10, 3), BIG)
	var n1: Node2D = layer.node_of(int(v.id))
	t.check(n1 != null and n1.position.x > x0 + float(Defs.TILE_PX), "sim.step sails the barge east (x %.0f -> %.0f)" % [
		x0, n1.position.x if n1 != null else -1.0])
	t.check(not layer.shown(-aid) and tr.arrivals.is_empty(), "sim.step lands the migrant ship (t1 reached)")
	# v0.2.3 lane D: sim.step drains the transport's sim events itself (API.md 5), so the landing shows up as the
	# colony's arrival event, and nothing is left in the queue.
	var mig := false
	for e in s.events:
		mig = mig or String(e).contains("3 people arrived by ship")
	var left := false
	for e in tr.take_sim_events():
		left = left or str(e.get("k", "")) == "migrants"
	t.check(mig and not left, "the landing raised the migrants sim event (sim drained it: arrival %s, still queued %s)" % [mig, left])
	var pop1: int = s.players[0].colony.population()
	t.check(pop1 == pop0 + 3, "the 3 migrants joined the colony via colony.ship_migrants (population %d -> %d)" % [pop0, pop1])
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	t.check(err == "" and q.transport != null and q.transport.vessels.size() == 1 and q.state_hash() == s.state_hash(),
		"save + load keeps sim.transport (err '%s', same hash)" % err)
	_done(m)
