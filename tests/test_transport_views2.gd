extends RefCounted
## Lane v023-views2: trade caravans and letter couriers drawn by water and air (game/caravan_layer.gd,
## game/courier_layer.gd, their shared Rides pool). Every caravan / courier here comes from real sim calls
## (Trade.cmd_route + plan / _dispatch, the letter command with "mode" / "pts"), as tests/test_trade_sea.gd and
## tests/test_letters_transport.gd make them; only the water validator (open water) and the fog (all / no vision)
## are stubbed, as those tests and tests/test_trade_view.gd do.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const Commands = preload("res://sim/commands.gd")
const Letters = preload("res://sim/letters.gd")
const Transport = preload("res://sim/transport/transport.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const CaravanLayer = preload("res://game/caravan_layer.gd")
const CourierLayer = preload("res://game/courier_layer.gd")
const VesselArt = preload("res://game/art/vessel_art.gd")
const R = Defs.Res

const VP := Vector2(960, 540)
const SEED := 4242
const BID := 9001
const GAP := 40

class AllVision extends RefCounted:
	var version := 0             # trade's contact scan reads version + masks (contact comes from tr.meet here)
	var masks := {}
	func is_live(_tx: int, _ty: int) -> bool:
		return true

class NoVision extends RefCounted:
	var version := 0
	var masks := {}
	func is_live(_tx: int, _ty: int) -> bool:
		return false

## Every route is open water (tests/test_trade_sea.gd WaterOk / tests/test_letters_transport.gd OpenWater).
class OpenWater extends RefCounted:
	func validate(_world, pts: Array, _deep_ok: bool, max_len: int) -> int:
		for p in pts:
			if typeof(p) != TYPE_VECTOR2I:
				return Lines.R_TAMPERED
		return Lines.R_OK if Vessel.route_len(pts) <= max_len else Lines.R_FAR
	func length_of(_world, pts: Array) -> int:
		return Vessel.route_len(pts)

# ---------------------------------------------------------------------------------------------------- helpers

func _make(t, s, script, me := 0) -> Array:
	var holder := Node2D.new()
	t.root.add_child(holder)
	var layer = script.new()
	holder.add_child(layer)
	var ys := Node2D.new()
	ys.y_sort_enabled = true
	holder.add_child(ys)
	layer.sim = s
	layer.ysort = ys
	layer.me = me
	return [layer, ys, holder]

## Camera (unwrapped world px) on a tile position; floating origin snapped like main does.
func _go(layer, tile: Vector2) -> void:
	var cam := tile * float(Defs.TILE_PX)
	var cpx := float(Defs.CHUNK_SIZE * Defs.TILE_PX)
	layer.origin_x = snappedf(cam.x, cpx)
	layer.origin_y = snappedf(cam.y, cpx)
	layer.update_view(cam.x, cam.y, VP, 1.0)

func _done(m: Array) -> void:
	CourierLayer.letters_override = null
	(m[2] as Node).free()

static func _wrap(v: Vector2i) -> Vector2i:
	return Vector2i(posmod(v.x, Defs.WORLD_W), clampi(v.y, 1, Defs.WORLD_H - 2))

static func _near(s) -> int:
	var best := -1
	var bd := 1 << 30
	for cid in s.civs.civ_ids():
		var d: int = s.trade.dist_of(cid)
		if d >= 0 and d < bd and s.civs.life.civ[cid].alive:
			bd = d
			best = cid
	return best

static func _prime(s, cid: int) -> void:
	var c = s.civs.life.civ[cid]
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000
	s.colony.stock[R.LOGS] = 150
	s.colony.stock[R.FOOD] = 20
	s.colony.stock[R.STONE] = 10
	s.colony.stock[R.BREAD] = 60

## A plane carries light goods only (bread, wool, cloth, parts): the civ brings wool you lack, you give cloth.
static func _prime_air(s, cid: int) -> void:
	var c = s.civs.life.civ[cid]
	c.food = 0
	c.goods = maxi(int(c.gneed), 1) * 15     # goods surplus (above 5 days) and room (below 30 days) both
	c.wealth = 1000000
	s.colony.stock[R.LOGS] = 20
	s.colony.stock[R.WOOL] = 0                # you lack wool (tier 0: any civ offers it)
	s.colony.stock[R.CLOTH] = 100             # you give cloth (tier 1: any civ takes it)
	if s.colony.cit != null:
		s.colony.cit.pub[R.CLOTH] = 100

## A vision stub carrying the replaced explore's version (trade's contact scan then sees no change).
static func _vis(old, v):
	if old != null and old.get("version") != null:
		v.version = int(old.version)
	return v

## A sea (or air) caravan from the nearest civ to a port by your crate, dispatched now. Returns [cid, cv] or [].
func _caravan(t, s, mode: int) -> Array:
	var tr = s.trade
	var cid := _near(s)
	t.check(cid >= 0, "a civ to trade with")
	if cid < 0:
		return []
	tr.meet(s, cid, "explored")
	if mode == DT.M_PLANE:
		_prime_air(s, cid)
	else:
		_prime(s, cid)
	if s.transport == null:
		s.transport = Transport.new()
	s.transport.water = OpenWater.new()
	var home: Vector2i = s.colony.home
	var land: Vector2i = tr._entry_tile(s, _wrap(home + Vector2i(4, 0)))
	var kind := DT.P_AIRPORT if mode == DT.M_PLANE else DT.P_HARBOUR
	var port: int = s.transport.add_port(s, tr.pid, kind, BID, _wrap(home + Vector2i(6, 0)), land)
	var pts: Array = []
	if mode == DT.M_SHIP:
		pts = [_wrap(tr._capital(s, cid) + Vector2i(10, 0)), s.transport.port(port).berth]
	elif AirRoute.check(tr._capital(s, cid), s.transport.port(port).berth, DT.V_CARGO_PLANE) != 0:
		return []   # too far to fly from this seed: the plane cases skip (the sim test covers the refusal)
	s.enqueue(Trade.cmd_route(cid, mode, port, pts, true))
	s.apply_due()
	tr.far_ticks = 1
	var p: Dictionary = tr.plan(s, cid, s.tick)
	t.check(bool(p.ok) and int(p.get("mode", -1)) == mode, "a %d deal planned (%s)" % [mode, p])
	if not bool(p.ok):
		return []
	tr._dispatch(s, cid, p, s.tick)
	tr._update_due()
	return [cid, tr.caravans[0]]

static func _until_leg(s, leg: String, guard_max := 400000) -> bool:
	var tr = s.trade
	var guard := 0
	while (tr.caravans.is_empty() or String(tr.caravans[0].leg) != leg) and guard < guard_max:
		s.tick = maxi(s.tick, tr.next_due)
		tr.step(s)
		guard += 1
	return not tr.caravans.is_empty() and String(tr.caravans[0].leg) == leg

## Sim tick at fraction f of the caravan's current leg; camera on where it is then.
func _at_leg(s, layer, cv: Dictionary, f: float) -> Vector2:
	s.tick = int(cv.t0) + int(float(int(cv.t1) - int(cv.t0)) * f)
	var p: Vector2 = s.trade.pos_of(cv, float(s.tick))[0]
	_go(layer, p)
	return p

## The layer px the sim's tile position p maps to under the layer's last view (x on the copy nearest the camera).
static func _px(layer, p: Vector2) -> Vector2:
	var tpx := float(Defs.TILE_PX)
	var wpx := float(Defs.WORLD_W) * tpx
	var nx: float = layer._cam_ux + fposmod(p.x * tpx - layer._cam_ux + wpx * 0.5, wpx) - wpx * 0.5
	return Vector2(nx - layer.origin_x, p.y * tpx - layer.origin_y)

## Two players with dock + harbour + airport each, berths GAP tiles apart on one row; a letter by `mode` from 0 to 1.
func _letter(t, mode: int):
	var s = Sim.new()
	s.new_game(SEED)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "two players")
	if p == null:
		return null
	s.letters = Letters.new()
	s.transport = Transport.new()
	s.transport.water = OpenWater.new()
	var h0: Vector2i = s.players[0].colony.home
	var b0 := _wrap(h0 + Vector2i(2, 0))
	var b1 := _wrap(h0 + Vector2i(2 + GAP, 0))
	for k in [DT.P_DOCK, DT.P_HARBOUR, DT.P_AIRPORT]:
		s.transport.add_port(s, 0, int(k), 0, b0, b0)
		s.transport.add_port(s, 1, int(k), 0, b1, b1)
	var c := Commands.letter(s.tick, 1, "by " + str(mode), "", 0, "")
	c["mode"] = mode
	c["pts"] = [[b0.x, b0.y], [b1.x, b1.y]]
	c["by"] = 0
	# v0.2.3 wire: a plane letter burns Letters.plane_fuel at send (refused without it): Owen's store gets that much.
	var col0 = s.players[0].colony
	var fuel := Letters.plane_fuel([b0, b1]) if mode == DT.M_PLANE else 0
	if fuel > 0:
		t.check(col0.deposit_goods(R.FUEL, fuel) == fuel, "%d fuel for the plane in store" % fuel)
	var f0: int = int(col0.stock[R.FUEL])
	s.enqueue_net(c)
	s.apply_due()
	t.check(s.letters.couriers.size() == 1, "one courier out (mode %d)" % mode)
	t.check(int(col0.stock[R.FUEL]) == f0 - fuel, "the flight's fuel was spent (%d -> %d, plane %d)" % [f0,
		int(col0.stock[R.FUEL]), fuel])
	if s.letters.couriers.is_empty():
		return null
	t.check(int(s.letters.couriers[0].get("mode", 0)) == mode, "it goes by mode %d (%s)" % [mode, s.letters.couriers[0].get("mode", 0)])
	return s

## Courier c at fraction f of its outbound trip: sets the tick, aims the camera, returns its tile position.
func _courier_at(s, layer, c: Dictionary, f: float) -> Vector2:
	var cum: PackedInt32Array = s.letters.cum_of(c)
	s.tick = int(c.t0) + int(float(cum[cum.size() - 1]) * f)
	var p: Vector2 = s.letters.courier_pos(c, float(s.tick))[0]
	_go(layer, p)
	return p

## The centre of a ride's drawn body in layer px: its sprite rect (offset + texture size) through the node's
## transform (position; v0.2.3 art: never mirrored or rotated). Not where the hit box says: where the pixels are.
static func _drawn_centre(ride) -> Vector2:
	var sp: Sprite2D = ride.body
	var rc := sp.get_rect()
	return (ride.node as Node2D).transform * (sp.transform * rc.get_center())

# ---------------------------------------------------------------------------------------------------- caravans

func test_views2_caravan_ship_at_sea(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.explore = _vis(s.explore, AllVision.new())
	var got := _caravan(t, s, DT.M_SHIP)
	if got.is_empty():
		return
	var cv: Dictionary = got[1]
	var id := int(cv.id)
	var m := _make(t, s, CaravanLayer)
	var layer = m[0]
	# out: walking to the shore, the cart and no ship
	s.tick = int(cv.t0) + maxi(1, (int(cv.t1) - int(cv.t0)) / 2)
	_go(layer, s.trade.pos_of(cv, float(s.tick))[0])
	t.check(String(cv.leg) == "out", "starts on the out leg (%s)" % cv.leg)
	t.check(layer.walkers_of(id) > 0 and layer.ride_of(id) == null, "out: the cart walks, no ship (%d walkers)" % layer.walkers_of(id))
	# sail: the ship on the route, the cart hidden, facing its heading
	t.check(_until_leg(s, "sail"), "reaches the sail leg")
	var p := _at_leg(s, layer, cv, 0.5)
	var r = layer.ride_of(id)
	t.check(r != null and r.visible, "sail: the ship is drawn")
	t.check(layer.walkers_of(id) == 0, "sail: the cart and walkers are hidden (%d)" % layer.walkers_of(id))
	t.check(layer.rides_shown == 1, "one ride shown (%d)" % layer.rides_shown)
	if r == null:
		_done(m)
		return
	t.check(r.position.distance_to(_px(layer, p).round()) <= 1.0, "on the sim's sea position (%s vs %s)" % [r.position, _px(layer, p)])
	var ride = layer._rides.live[id]
	t.check(int(ride.kind) == DT.V_SHIP and not ride.air, "a ship, not a plane (kind %d)" % int(ride.kind))
	var a: Vector2 = s.trade.pos_of(cv, float(s.tick))[0]
	var b: Vector2 = s.trade.pos_of(cv, float(s.tick) + 4.0)[0]
	var dx := fposmod(b.x - a.x + Defs.WORLD_W * 0.5, Defs.WORLD_W) - Defs.WORLD_W * 0.5
	var dy := b.y - a.y
	if absf(dx) + absf(dy) > 0.05:
		# v0.2.3 art: one of 8 baked facings (VesselArt.facing_of), never a mirrored or rotated node
		var off := absf(angle_difference(float(ride.fi) * PI / 4.0, Vector2(dx, dy).angle()))
		t.check(ride.fi >= 0 and off < PI * 0.5 and r.scale == Vector2.ONE, "faces its heading (facing %d, %.2f rad off)" % [ride.fi, off])
	t.check(r.get_parent() == m[1], "a boat sorts with the world (ysort child)")
	# x-wrap: the camera on the next copy of the world still draws it
	_go(layer, p + Vector2(Defs.WORLD_W, 0))
	t.check(layer.ride_of(id) != null and layer.ride_of(id).visible, "drawn across the x-wrap")
	# culling: camera far away = nothing
	_go(layer, p + Vector2(0, 200) if p.y < Defs.WORLD_H / 2 else p - Vector2(0, 200))
	t.check(layer.ride_of(id) == null and layer.rides_shown == 0, "culled off screen")
	# fog: no live vision = no ship
	s.explore = _vis(s.explore, NoVision.new())
	_go(layer, p)
	t.check(layer.ride_of(id) == null, "hidden in the fog")
	s.explore = _vis(s.explore, AllVision.new())
	# pool: many frames along the voyage, one ride node
	for i in 40:
		_at_leg(s, layer, cv, 0.1 + 0.02 * i)
	t.check(layer.ride_pool_size() == 1, "pool bounded (%d)" % layer.ride_pool_size())
	# in: docked at the berth while the column walks up from the port
	t.check(_until_leg(s, "in"), "reaches the in leg")
	s.tick = int(cv.t0) + maxi(1, (int(cv.t1) - int(cv.t0)) / 2)
	_go(layer, s.trade.pos_of(cv, float(s.tick))[0])
	t.check(layer.ride_of(id) != null, "in: the ship waits at the berth")
	# home: back on land, the cart again and no ship
	t.check(_until_leg(s, "home"), "reaches the home leg")
	_at_leg(s, layer, cv, 0.5)
	t.check(layer.walkers_of(id) > 0, "home: the cart walks again (%d)" % layer.walkers_of(id))
	t.check(layer.ride_of(id) == null, "home: no ship")
	t.check(layer.ride_pool_size() <= 1, "pool still bounded (%d)" % layer.ride_pool_size())
	layer.reset()
	t.check(layer.ride_of(id) == null, "reset clears the rides")
	_done(m)

func test_views2_caravan_plane_in_the_air(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.explore = _vis(s.explore, AllVision.new())
	var got := _caravan(t, s, DT.M_PLANE)
	if got.is_empty():
		return
	var cv: Dictionary = got[1]
	var id := int(cv.id)
	var m := _make(t, s, CaravanLayer)
	var layer = m[0]
	t.check(_until_leg(s, "sail"), "reaches the flight")
	var p := _at_leg(s, layer, cv, 0.5)
	var r = layer.ride_of(id)
	t.check(r != null and r.visible, "flight: the plane is drawn")
	t.check(layer.walkers_of(id) == 0, "flight: no cart (%d)" % layer.walkers_of(id))
	if r == null:
		_done(m)
		return
	var ride = layer._rides.live[id]
	t.check(ride.air and int(ride.kind) == DT.V_CARGO_PLANE, "a cargo plane (kind %d)" % int(ride.kind))
	t.check(ride.alt > 0.0 and r.z_index == 3, "airborne mid-flight over the world (alt %.1f, z %d)" % [ride.alt, r.z_index])
	t.check(r.get_parent() != m[1], "a flying plane is not y-sorted with the ground")
	var a: Vector2 = cv.sea[0]
	var b: Vector2 = cv.sea[cv.sea.size() - 1]
	var head := Vector2(fposmod(b.x - a.x + Defs.WORLD_W * 0.5, Defs.WORLD_W) - Defs.WORLD_W * 0.5, b.y - a.y)
	var off := absf(angle_difference(float(ride.fi) * PI / 4.0, head.angle()))
	t.check(off <= PI / 8.0 + 0.02 and r.rotation == 0.0, "nose on the straight line: the nearest of 8 facings (facing %d, %.2f rad off)" % [ride.fi, off])
	t.check(r.position.distance_to((_px(layer, p) - Vector2(0, ride.alt)).round()) <= 1.0, "drawn alt px above its ground point")
	# take-off: on the ground at the very start
	s.tick = int(cv.t0)
	_go(layer, s.trade.pos_of(cv, float(s.tick))[0])
	if layer.ride_of(id) != null:
		t.check(layer._rides.live[id].alt == 0.0 and layer.ride_of(id).z_index == 0, "on the runway at take-off")
	_done(m)

# ---------------------------------------------------------------------------------------------------- couriers

func _courier_case(t, mode: int, kind: int, word: String) -> void:
	var s = _letter(t, mode)
	if s == null:
		return
	var c: Dictionary = s.letters.couriers[0]
	var id := int(c.id)
	var m := _make(t, s, CourierLayer, 0)
	var layer = m[0]
	var p := _courier_at(s, layer, c, 0.5)
	t.check(layer.shown(id), "%s letter shown mid-trip" % word)
	t.check(not layer._live.has(id), "%s letter: the walker is hidden" % word)
	var r = layer.ride_of(id)
	t.check(r != null and r.visible, "%s letter: the vessel is drawn" % word)
	if r == null:
		_done(m)
		return
	var ride = layer._rides.live[id]
	t.check(int(ride.kind) == kind, "%s letter: vessel kind %d (%d)" % [word, kind, int(ride.kind)])
	t.check(ride.ghost != null, "%s letter: has an x-ray ghost" % word)
	if VesselArt.is_air(kind):
		t.check(ride.alt > 0.0 and r.z_index == 3 and not ride.ghost.visible, "plane airborne, no ghost (alt %.1f)" % ride.alt)
		t.check(ride.fi == 0 and r.rotation == 0.0, "plane faces east (facing %d)" % ride.fi)
	else:
		t.check(r.get_parent() == m[1] and cos(float(ride.fi) * PI / 4.0) > 0.1, "%s sails east, y-sorted (facing %d)" % [word, ride.fi])
		t.check(r.position.distance_to(_px(layer, p).round()) <= 1.0, "%s on the sim position" % word)
	var lines := CourierLayer.hover_lines(s, c, 0)
	t.check(lines.size() > 0 and lines[0].begins_with(word + " from "), "hover says %s (%s)" % [word, lines])
	# the name plate names the vessel (the hover card's word), not "Courier"
	t.check(layer.label_count() == 1 and layer.label_at(0) == word + " · " + CourierLayer.colony_name(s, 0),
		"%s plate names the vessel (%s)" % [word, layer.label_at(0) if layer.label_count() > 0 else "none"])
	# hit test where it is DRAWN: the centre of the body sprite's own rect (through the node transform),
	# through the layer's real hover path (mouse in layer px); a point well off the vessel finds nothing
	var drawn := _drawn_centre(ride)
	t.check(CaravanLayer.Rides.hits(ride, drawn), "%s: hits() finds it at its drawn centre %s (node %s)" % [word, drawn, r.position])
	layer.mouse_local = drawn
	_go(layer, p)
	t.check(layer.hover_text().begins_with(word + " from "), "%s: hover at the drawn spot names it (%s)" % [word, layer.hover_text()])
	layer.mouse_local = drawn + Vector2(0.0, 120.0)
	_go(layer, p)
	t.check(not layer.hover_shown(), "%s: no hover 120 px below it (%s)" % [word, layer.hover_text()])
	layer.mouse_local = Vector2.INF
	var back := c.duplicate()
	back["leg"] = 1
	var home := "flying home" if mode == DT.M_PLANE else "sailing home"
	t.check(" ".join(CourierLayer.hover_lines(s, back, 0)).contains(word + " " + home), "home line: %s %s" % [word, home])
	# wrap, fog (the recipient's view without vision), pool
	_go(layer, p + Vector2(Defs.WORLD_W, 0))
	t.check(layer.ride_of(id) != null, "%s drawn across the x-wrap" % word)
	layer.me = 1
	s.players[1].explore = _vis(s.players[1].explore, NoVision.new())
	_go(layer, p)
	t.check(layer.ride_of(id) == null and not layer.shown(id), "%s hidden in someone else's fog" % word)
	s.players[1].explore = _vis(s.players[1].explore, AllVision.new())
	_go(layer, p)
	t.check(layer.ride_of(id) != null, "%s shown where they see" % word)
	layer.me = 0
	for i in 30:
		_courier_at(s, layer, c, 0.2 + 0.02 * i)
	t.check(layer.ride_pool_size() == 1, "%s pool bounded (%d)" % [word, layer.ride_pool_size()])
	t.check(layer._all.size() == 0, "%s never took a walker (%d)" % [word, layer._all.size()])
	_done(m)

func test_views2_courier_ship(t) -> void:
	_courier_case(t, DT.M_SHIP, DT.V_SHIP, "Ship")

func test_views2_courier_barge(t) -> void:
	_courier_case(t, DT.M_BARGE, DT.V_BARGE, "Barge")

func test_views2_courier_plane(t) -> void:
	_courier_case(t, DT.M_PLANE, DT.V_CARGO_PLANE, "Plane")

## A foot letter keeps its walker (no ride taken).
func test_views2_courier_foot_unchanged(t) -> void:
	var s = _letter(t, DT.M_SHIP)
	if s == null:
		return
	var c: Dictionary = s.letters.couriers[0]
	var foot := c.duplicate()
	foot.erase("mode")
	t.check(CourierLayer.hover_lines(s, foot, 0)[0].begins_with("Courier from "), "foot hover unchanged")
	var cn := CourierLayer.colony_name(s, 0)
	t.check(CourierLayer.label_text(s, 0) == "Courier · " + cn and CourierLayer.label_text(s, 0, 0) == "Courier · " + cn,
		"foot plate keeps 'Courier' (%s)" % CourierLayer.label_text(s, 0))
	t.check(CourierLayer.label_text(s, 0, DT.M_SHIP) == "Ship · " + cn and CourierLayer.label_text(s, 0, DT.M_BARGE) == "Barge · " + cn
		and CourierLayer.label_text(s, 0, DT.M_PLANE) == "Plane · " + cn, "vessel plates: Ship / Barge / Plane")
	foot["leg"] = 1
	t.check(" ".join(CourierLayer.hover_lines(s, foot, 0)).contains("Courier walking home"), "foot home line unchanged")
