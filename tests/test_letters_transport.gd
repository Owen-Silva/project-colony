extends RefCounted
## Lane v023-f (plan 2.6): letters and gifts by barge, ship or plane (sim/letters.gd "mode", sim/courier_route.gd
## pts_keys / vessel_cum). Covers the gift caps per mode (with the refusal texts), MAX_OUT shared by every mode, the
## matching-port rule (recipient with no port of the kind = the letter goes on foot, the sender is told why), arrival
## times from DT.LETTER_TPT against foot, the news lines, save / load mid-flight, a lockstep pair of clients on the
## same commands, and the rule that a foot letter (old saves included) keeps its old shape and is still delivered.
## Ports are made with transport.add_port (no building: geometry only, like the sim's checks) and the water validator
## is swapped for OpenWater (every leg is water, only the range counts), as tests/test_transport.gd does.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Letters = preload("res://sim/letters.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const Transport = preload("res://sim/transport/transport.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")

const GAP := 120     # tiles between the sender's berth and the recipient's berth (same row, east)
const LEAD := 60     # synthetic foot routes start with LEAD straight steps east (as tests/test_letters.gd)

## Every leg is water; only the vessel's range counts (Lines.R_FAR past it).
class OpenWater:
	extends RefCounted
	func validate(_world, pts: Array, _deep_ok: bool, max_len: int) -> int:
		for p in pts:
			if typeof(p) != TYPE_VECTOR2I:
				return Lines.R_TAMPERED
		return Lines.R_OK if Vessel.route_len(pts) <= max_len else Lines.R_FAR
	func length_of(_world, pts: Array) -> int:
		return Vessel.route_len(pts)

# ---------------------------------------------------------------------------------------------------- helpers

## A 2-player world: player 0 "Owen" from new_game, player 1 "Sam"; letters made up front; both foot routes dry.
static func _duo(t, seed: int):
	var s = Sim.new()
	s.new_game(seed)
	s.players[0].name = "Owen"
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "two players")
	if p == null:
		return null
	_dry(s)
	s.letters = Letters.new()
	return s

## Grass over every water tile on both synthetic foot routes (the v0.21 open-water gate sees an all-land road).
static func _dry(s) -> void:
	var w = s.world
	var ww: int = Defs.WORLD_W
	for pr in [[0, 1], [1, 0]]:
		var keys := _walk(s.players[pr[0]].colony.home, s.players[pr[1]].colony.home)
		var wet := CourierRoute.wet_of(w, keys)
		for i in keys.size():
			if wet[i] == 1:
				var x: int = keys[i] % ww
				var y: int = keys[i] / ww
				w.tile(x, y)
				w.set_tile(x, y, Defs.Terrain.GRASS)

## Synthetic foot route keys (as tests/test_letters.gd _walk): LEAD steps east, then diagonal, then straight.
static func _walk(from: Vector2i, to: Vector2i) -> PackedInt32Array:
	var out := PackedInt32Array()
	var x: int = from.x
	var y: int = from.y
	out.append(Defs.tkey(x, y))
	for i in LEAD:
		x += 1
		out.append(Defs.tkey(x, y))
	for i in CourierRoute.MAX_STEPS:
		var ddx: int = Defs.wrap_dx(to.x, posmod(x, Defs.WORLD_W))
		var ddy: int = to.y - y
		if ddx == 0 and ddy == 0:
			break
		x += signi(ddx)
		y += signi(ddy)
		out.append(Defs.tkey(x, y))
	return out

static func _route_for(s, by: int, to: int) -> String:
	return CourierRoute.encode(_walk(s.players[by].colony.home, s.players[to].colony.home))

## Player pid's berth: Owen's at his home + (2, 0), Sam's GAP tiles further east on the same row (x wrapped).
static func _berth(s, pid: int) -> Vector2i:
	var h: Vector2i = s.players[0].colony.home
	return Vector2i(posmod(h.x + 2 + (GAP if pid == 1 else 0), Defs.WORLD_W), h.y)

## Ports of the given DT.P_* kinds for Owen (k0) and Sam (k1), all on each player's berth; transport made if needed,
## its water validator swapped for OpenWater.
static func _ports(s, k0: Array, k1: Array) -> void:
	if s.transport == null:
		s.transport = Transport.new()
	s.transport.water = OpenWater.new()
	for k in k0:
		s.transport.add_port(s, 0, int(k), 0, _berth(s, 0), _berth(s, 0))
	for k in k1:
		s.transport.add_port(s, 1, int(k), 0, _berth(s, 1), _berth(s, 1))
	# v0.2.3 (Owen 12-13): plane letters burn fuel (Letters.plane_fuel, paid at send): a player with an airport gets
	# 20 fuel to fly on (tests/test_letters_wire.gd covers the fuel rule itself).
	if k0.has(DT.P_AIRPORT):
		_give(s, 0, Defs.Res.FUEL, 20)
	if k1.has(DT.P_AIRPORT):
		_give(s, 1, Defs.Res.FUEL, 20)

const ALL := [DT.P_DOCK, DT.P_HARBOUR, DT.P_AIRPORT]

## The wire polyline [[x, y], ...] from by's berth to to's berth, with optional middle waypoints.
static func _wire(s, by: int, to: int, mid: Array = []) -> Array:
	var out: Array = []
	var a := _berth(s, by)
	out.append([a.x, a.y])
	for m in mid:
		out.append([int(m.x), int(m.y)])
	var b := _berth(s, to)
	out.append([b.x, b.y])
	return out

static func _vec(wire: Array) -> Array:
	var out: Array = []
	for p in wire:
		out.append(Vector2i(int(p[0]), int(p[1])))
	return out

## A letter command; mode < 0 = no "mode" key (an old client); pts null = the straight berth-to-berth line;
## route "*" = the synthetic foot route.
static func _cmd(s, by: int, to: int, mode: int, text: String, res := "", n := 0, pts = null, route := "", tick := -1) -> Dictionary:
	var rt: String = _route_for(s, by, to) if route == "*" else route
	var c := Commands.letter(s.tick if tick < 0 else tick, to, text, res, n, rt)
	if mode >= 0:
		c["mode"] = mode
		c["pts"] = _wire(s, by, to) if pts == null else pts
	c["by"] = by
	return c

static func _send(s, by: int, to: int, mode: int, text: String, res := "", n := 0, pts = null, route := "") -> void:
	s.enqueue_net(_cmd(s, by, to, mode, text, res, n, pts, route))
	s.apply_due()

## The letters-only gate (as tests/test_letters.gd _advance): tick by tick, letters.step whenever it is due.
static func _advance(s, until: int) -> void:
	while s.tick < until:
		if s.letters != null and s.tick >= s.letters.next_due:
			s.letters.step(s)
		s.tick += 1

## Stock for gift tests (no citizens in these worlds: straight into the store, past any room cap).
static func _give(s, pid: int, r: int, n: int) -> void:
	var col = s.players[pid].colony
	col.stock[r] = int(col.stock[r]) + n

static func _ev0(s) -> int:
	s.events.clear()
	s.event_to.clear()
	return 0

static func _events_for(s, pid: int) -> Array:
	var out: Array = []
	for i in s.events.size():
		var to := int(s.event_to[i]) if i < s.event_to.size() else -1
		if to == pid or to == -1:
			out.append(String(s.events[i]))
	return out

static func _news(s, kind: String) -> Array:
	var out: Array = []
	for e in s.letters.news:
		if String(e.kind) == kind:
			out.append(e)
	return out

static func _courier(s, letter_id: int) -> Dictionary:
	for c in s.letters.couriers:
		if int(c.letter) == letter_id:
			return c
	return {}

static func _copy(s):
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	return q if err == "" else null

## One refusal: nothing changes (hash, letters, couriers) and the sender's only event contains `want`.
static func _refused(t, s, c: Dictionary, want: String, what: String) -> void:
	_ev0(s)
	var h0: int = s.state_hash()
	var nl: int = s.letters.letters.size()
	var nc: int = s.letters.couriers.size()
	s.enqueue_net(c)
	s.apply_due()
	var ev := _events_for(s, int(c.by))
	t.check(s.state_hash() == h0 and s.letters.letters.size() == nl and s.letters.couriers.size() == nc
		and ev.size() == 1 and String(ev[0]).contains(want), "%s refused (%s): %s" % [what, want, ev])

# ---------------------------------------------------------------------------------------------------- tests

func test_letters_transport_constants(t) -> void:
	t.check(CourierRoute.MODE_FOOT == DT.M_FOOT, "CourierRoute.MODE_FOOT mirrors DT.M_FOOT")
	t.check(Letters.gift_cap(DT.M_FOOT) == Letters.GIFT_CAP and Letters.GIFT_CAP == 20, "foot cap 20")
	t.check(Letters.gift_cap(DT.M_BARGE) == 40 and Letters.gift_cap(DT.M_SHIP) == 80 and Letters.gift_cap(DT.M_PLANE) == 40,
		"caps: barge 40, ship 80, plane 40")
	t.check(Letters.MAX_OUT == 3, "MAX_OUT stays 3")
	t.check(Letters.arrival_text(DT.M_SHIP, "Owen", DT.P_HARBOUR) == "A ship from Owen arrived at the harbour"
		and Letters.arrival_text(DT.M_BARGE, "Owen", DT.P_DOCK) == "A barge from Owen arrived at the dock"
		and Letters.arrival_text(DT.M_PLANE, "Owen", DT.P_AIRPORT) == "A plane from Owen landed at the airport",
		"arrival texts")
	var keys := CourierRoute.pts_keys([Vector2i(5, 5), Vector2i(Defs.WORLD_W + 15, 9)])
	t.check(keys.size() == 2 and keys[1] == Defs.tkey(15, 9), "pts_keys wraps x")
	t.check(CourierRoute.pts_keys([Vector2i(5, 5), [6, 6]]).is_empty(), "pts_keys: a non-Vector2i point = empty")
	var cum := CourierRoute.vessel_cum(PackedInt32Array([Defs.tkey(0, 0), Defs.tkey(10, 3), Defs.tkey(10, 9)]), 6)
	t.check(cum == PackedInt32Array([0, 60, 96]), "vessel_cum = leg_len x tpt (%s)" % [cum])

func test_letters_transport_caps_and_refusals(t) -> void:
	var s = _duo(t, 6101)
	if s == null:
		return
	var L := Defs.Res.LOGS
	var W := Defs.Res.WOOL
	_give(s, 0, L, 300)
	_give(s, 0, W, 100)
	# No transport at all: a vessel letter says what is missing; a foot letter is untouched (and makes no transport).
	_refused(t, s, _cmd(s, 0, 1, DT.M_SHIP, "hi"), "You have no harbour to send a ship from.", "no transport")
	t.check(s.transport == null, "a refused vessel letter does not make the transport")
	_ports(s, ALL, ALL)
	_refused(t, s, _cmd(s, 0, 1, DT.M_SHIP, "hi", "logs", 81), "A ship carries at most 80 of a gift.", "ship 81")
	_refused(t, s, _cmd(s, 0, 1, DT.M_BARGE, "hi", "logs", 41), "A barge carries at most 40 of a gift.", "barge 41")
	_refused(t, s, _cmd(s, 0, 1, DT.M_PLANE, "hi", "wool", 41), "A plane carries at most 40 of a gift.", "plane 41")
	_refused(t, s, _cmd(s, 0, 1, DT.M_SHIP, "hi", "logs", -1), "A ship carries at most 80 of a gift.", "ship -1")
	_refused(t, s, _cmd(s, 0, 1, -1, "hi", "logs", 21, null, "*"), "A courier carries at most 20 of a gift.", "foot 21")
	_refused(t, s, _cmd(s, 0, 1, DT.M_FOOT, "hi", "logs", 21, null, "*"), "A courier carries at most 20 of a gift.",
		"mode 0, 21")
	_refused(t, s, _cmd(s, 0, 1, DT.M_PLANE, "hi", "logs", 10), "light goods", "plane with logs")
	var bad := _cmd(s, 0, 1, DT.M_SHIP, "hi")
	bad["mode"] = 7
	_refused(t, s, bad, "isn't a way to send a letter", "mode 7")
	bad["mode"] = "ship"
	_refused(t, s, bad, "isn't a way to send a letter", "mode as text")
	var b0 := _berth(s, 0)
	_refused(t, s, _cmd(s, 0, 1, DT.M_SHIP, "hi", "", 0, [[b0.x, b0.y], [b0.x + 7, b0.y]]), "route is broken",
		"ship pts not ending at Sam's berth")
	# At the cap: accepted.
	var logs0: int = int(s.players[0].colony.stock[L])
	_send(s, 0, 1, DT.M_SHIP, "eighty logs", "logs", 80)
	_send(s, 0, 1, DT.M_BARGE, "forty logs", "logs", 40)
	_send(s, 0, 1, DT.M_PLANE, "forty wool", "wool", 40)
	t.check(s.letters.couriers.size() == 3, "three vessel letters at the cap went (%s)" % [_events_for(s, 0)])
	if s.letters.couriers.size() != 3:
		return
	var modes: Array = []
	for c in s.letters.couriers:
		modes.append(int(c.get("mode", 0)))
	t.check(modes == [DT.M_SHIP, DT.M_BARGE, DT.M_PLANE], "courier modes %s" % [modes])
	t.check(int(s.letters.couriers[0].n) == 80 and int(s.players[0].colony.stock[L]) == logs0 - 120, "120 logs left")
	t.check(int(s.letters.letters[0].get("mode", 0)) == DT.M_SHIP and int(_news(s, "sent")[0].get("mode", 0)) == DT.M_SHIP,
		"letter record and sent news carry the mode")

func test_letters_transport_max_out_across_modes(t) -> void:
	var s = _duo(t, 6102)
	if s == null:
		return
	_ports(s, ALL, ALL)
	var n_ag: int = s.players[0].colony.agents.size()
	t.check(n_ag >= Letters.MAX_OUT + 1, "setup: %d colonists" % n_ag)
	_send(s, 0, 1, DT.M_FOOT, "on foot", "", 0, null, "*")
	_send(s, 0, 1, DT.M_SHIP, "by ship")
	_send(s, 0, 1, DT.M_PLANE, "by plane")
	t.check(s.letters.out_count(0) == 3, "foot + ship + plane = 3 out (%s)" % [_events_for(s, 0)])
	t.check(not s.letters.couriers[0].has("mode") and int(s.letters.couriers[1].mode) == DT.M_SHIP
		and int(s.letters.couriers[2].mode) == DT.M_PLANE, "a mode-0 letter keeps the old courier shape")
	_refused(t, s, _cmd(s, 0, 1, DT.M_BARGE, "by barge"), "All 3 of your couriers are already on the road.", "4th by barge")
	_refused(t, s, _cmd(s, 0, 1, -1, "on foot", "", 0, null, "*"), "All 3 of your couriers are already on the road.",
		"4th on foot")
	# Sam's own three are counted apart.
	_send(s, 1, 0, DT.M_BARGE, "Sam by barge")
	t.check(s.letters.out_count(1) == 1 and s.letters.out_count(0) == 3, "out_count per sender")

func test_letters_transport_fallback_to_foot(t) -> void:
	var s = _duo(t, 6103)
	if s == null:
		return
	var L := Defs.Res.LOGS
	_give(s, 0, L, 200)
	_ports(s, [DT.P_HARBOUR, DT.P_AIRPORT], [DT.P_DOCK])   # Sam: a dock only (barges yes; ships and planes no)
	var told := "Sam has no harbour, so the letter goes on foot."
	_refused(t, s, _cmd(s, 0, 1, DT.M_SHIP, "hi", "logs", 50, null, "*"),
		told + " A courier carries at most 20 of a gift.", "fallback with a ship-sized gift")
	_refused(t, s, _cmd(s, 0, 1, DT.M_SHIP, "hi"), told + " No land route to Sam's colony.", "fallback with no route")
	_ev0(s)
	_send(s, 0, 1, DT.M_SHIP, "falls back", "logs", 10, null, "*")
	t.check(s.letters.couriers.size() == 1, "the fallback letter went")
	if s.letters.couriers.is_empty():
		return
	var c: Dictionary = s.letters.couriers[0]
	t.check(not c.has("mode") and not c.has("fp") and not s.letters.letters[0].has("mode"), "it is a foot letter")
	t.check((c.path as PackedInt32Array) == _walk(s.players[0].colony.home, s.players[1].colony.home),
		"on the foot route")
	var ev := _events_for(s, 0)
	t.check(ev.has(told), "the sender is told why (%s)" % [ev])
	t.check(not _news(s, "sent")[0].has("mode"), "sent news without a mode")
	_refused(t, s, _cmd(s, 0, 1, DT.M_PLANE, "hi"), "Sam has no airport, so the letter goes on foot. No land route",
		"plane fallback told")
	# The sender without a port of the kind: refused (no fallback: they chose a vessel they don't have).
	_refused(t, s, _cmd(s, 1, 0, DT.M_SHIP, "hi", "", 0, null, "*"), "You have no harbour to send a ship from.",
		"Sam has no harbour")
	# A barge goes: Sam's dock and Owen's harbour both take barges.
	_send(s, 0, 1, DT.M_BARGE, "barge to the dock")
	t.check(s.letters.couriers.size() == 2 and int(s.letters.couriers[1].get("mode", 0)) == DT.M_BARGE,
		"barge to a dock goes (%s)" % [_events_for(s, 0)])

func test_letters_transport_arrival_times_and_news(t) -> void:
	var s = _duo(t, 6104)
	if s == null:
		return
	var L := Defs.Res.LOGS
	var W := Defs.Res.WOOL
	_give(s, 0, L, 200)
	_give(s, 0, W, 100)
	_ports(s, [DT.P_HARBOUR, DT.P_AIRPORT], [DT.P_HARBOUR, DT.P_AIRPORT])
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	var ag0: int = c0.agents.size()
	var b0 := _berth(s, 0)
	var mid := Vector2i(posmod(b0.x + GAP / 2, Defs.WORLD_W), b0.y + 4)
	var ship_pts := _wire(s, 0, 1, [mid])
	_send(s, 0, 1, DT.M_SHIP, "by ship", "logs", 30, ship_pts)
	_send(s, 0, 1, DT.M_PLANE, "by plane", "wool", 20)
	_send(s, 0, 1, DT.M_FOOT, "on foot", "", 0, null, "*")
	t.check(s.letters.couriers.size() == 3, "three out (%s)" % [_events_for(s, 0)])
	if s.letters.couriers.size() != 3:
		return
	var cs: Dictionary = s.letters.couriers[0]
	var cp: Dictionary = s.letters.couriers[1]
	var cf: Dictionary = s.letters.couriers[2]
	var t0: int = int(cs.t0)
	var ship_leg: int = s.letters.leg_end(cs) - t0
	var plane_leg: int = s.letters.leg_end(cp) - t0
	var foot_leg: int = s.letters.leg_end(cf) - t0
	var want_ship: int = s.transport.letter_ticks(DT.M_SHIP, _vec(ship_pts))
	t.check(ship_leg == want_ship and want_ship == Vessel.route_len(_vec(ship_pts)) * int(DT.LETTER_TPT[DT.M_SHIP]),
		"ship leg %d = transport.letter_ticks %d" % [ship_leg, want_ship])
	t.check(plane_leg == GAP * int(DT.LETTER_TPT[DT.M_PLANE]), "plane leg %d = %d tiles x %d" % [plane_leg, GAP,
		int(DT.LETTER_TPT[DT.M_PLANE])])
	t.check(plane_leg < ship_leg and ship_leg < GAP * Letters.STEP_T and foot_leg > ship_leg,
		"plane %d < ship %d < foot on the same line %d; foot route %d" % [plane_leg, ship_leg, GAP * Letters.STEP_T, foot_leg])
	t.check((cs.path as PackedInt32Array).size() == 3 and (cs.path as PackedInt32Array)[1] == Defs.tkey(mid.x, mid.y),
		"the ship sails the waypoints")
	var pos: Array = s.letters.courier_pos(cs, float(t0 + ship_leg / 2))
	t.check((pos[0] as Vector2).y > float(b0.y) + 0.5, "half way the ship is off the berth row (%s)" % [pos[0]])
	# The plane lands first.
	var w1: int = int(c1.stock[W])
	_advance(s, t0 + plane_leg + 1)
	var lp: Dictionary = s.letters.letter(int(cp.letter))
	t.check(String(lp.state) == "delivered" and int(c1.stock[W]) == w1 + int(lp.got) and int(lp.got) > 0,
		"plane letter delivered, %d wool in Sam's store" % int(lp.got))
	t.check(String(s.letters.letter(int(cs.letter)).state) == "road", "the ship is still at sea")
	var arr := _news(s, "arrived")
	t.check(arr.size() == 1 and int(arr[0].get("mode", 0)) == DT.M_PLANE and int(arr[0].get("port", 0)) == DT.P_AIRPORT
		and String(arr[0].get("line", "")) == "A plane from Owen landed at the airport", "plane news %s" % [arr])
	_advance(s, t0 + ship_leg + 1)
	arr = _news(s, "arrived")
	t.check(arr.size() == 2 and String(arr[1].get("line", "")) == "A ship from Owen arrived at the harbour"
		and int(arr[1].get("port", 0)) == DT.P_HARBOUR, "ship news %s" % [arr])
	t.check(String(s.letters.letter(int(cs.letter)).state) == "delivered", "ship letter delivered")
	# Home again: the colonists rejoin at home, news "home" carries the mode, the foot courier is unchanged.
	_advance(s, t0 + 2 * ship_leg + 2)
	t.check(s.letters.out_count(0) == 1 and c0.agents.size() == ag0 - 1, "ship and plane couriers home, foot still out")
	var home := _news(s, "home")
	t.check(home.size() == 2 and int(home[0].get("mode", 0)) == DT.M_PLANE and int(home[1].get("mode", 0)) == DT.M_SHIP
		and not home[0].has("line"), "home news %s" % [home])
	_advance(s, t0 + 2 * foot_leg + 2)
	t.check(s.letters.couriers.is_empty() and c0.agents.size() == ag0, "all home")
	t.check(not _news(s, "arrived")[2].has("mode"), "foot news unchanged")

func test_letters_transport_save_load_mid_flight(t) -> void:
	var s = _duo(t, 6105)
	if s == null:
		return
	_give(s, 0, Defs.Res.LOGS, 200)
	_give(s, 1, Defs.Res.WOOL, 100)
	_ports(s, ALL, ALL)
	_send(s, 0, 1, DT.M_SHIP, "saved at sea", "logs", 60)
	_send(s, 1, 0, DT.M_PLANE, "saved in the air", "wool", 30)
	_send(s, 1, 0, DT.M_BARGE, "saved on the river")
	t.check(s.letters.couriers.size() == 3, "three out (%s / %s)" % [_events_for(s, 0), _events_for(s, 1)])
	for i in 150:
		s.step()
	var d: Dictionary = s.to_dict()
	var cl: Array = d["letters"]["couriers"]
	t.check(cl.size() == 3 and int(cl[0].get("mode", 0)) == DT.M_SHIP and int(cl[0].get("fp", 0)) > 0
		and int(cl[0].get("tp", 0)) > 0, "the save carries mode and ports")
	var q = _copy(s)
	t.check(q != null and q.letters != null, "loaded")
	if q == null or q.letters == null:
		return
	t.check(q.state_hash() == s.state_hash(), "hash right after load")
	var qc: Dictionary = q.letters.couriers[0]
	t.check(int(qc.mode) == DT.M_SHIP and q.letters.leg_end(qc) == s.letters.leg_end(s.letters.couriers[0]),
		"same leg end after load")
	var end: int = s.tick
	for c in s.letters.couriers:   # every courier is still on its way out: back home by t0 + 2 legs
		end = maxi(end, int(c.t0) + 2 * (s.letters.leg_end(c) - int(c.t0)) + 20)
	var ok := true
	while s.tick < end:
		s.step()
		q.step()
		if s.tick % 100 == 0 and s.state_hash() != q.state_hash():
			ok = false
			t.check(false, "hash diverged at tick %d" % s.tick)
			break
	t.check(ok and s.state_hash() == q.state_hash(), "save, load, continue = identical hashes")
	t.check(q.letters.couriers.is_empty() and String(q.letters.letter(1).state) == "delivered", "all delivered and home")

func test_letters_transport_lockstep_two_clients(t) -> void:
	var a = _duo(t, 6106)
	var b = _duo(t, 6106)
	if a == null or b == null:
		return
	for s in [a, b]:
		_give(s, 0, Defs.Res.LOGS, 200)
		_ports(s, [DT.P_HARBOUR, DT.P_AIRPORT], [DT.P_HARBOUR])
	t.check(a.state_hash() == b.state_hash(), "same start")
	# The same commands reach both clients (built once, deep-copied: the wire gives each peer its own copy).
	var cmds: Array = [
		_cmd(a, 0, 1, DT.M_SHIP, "ship, logs", "logs", 70, null, "", 5),
		_cmd(a, 0, 1, DT.M_PLANE, "plane falls back to foot", "", 0, null, "*", 9),
		_cmd(a, 1, 0, DT.M_SHIP, "ship back", "", 0, null, "", 14),
		_cmd(a, 1, 0, DT.M_SHIP, "over the cap", "logs", 81, null, "", 20),
		_cmd(a, 0, 1, DT.M_BARGE, "barge, harbour to harbour", "", 0, null, "", 30),
	]
	for c in cmds:
		a.enqueue_net(c.duplicate(true))
		b.enqueue_net(c.duplicate(true))
	var ok := true
	for i in 1800:
		a.step()
		b.step()
		if a.tick % 50 == 0 and a.state_hash() != b.state_hash():
			ok = false
			t.check(false, "clients diverged at tick %d" % a.tick)
			break
	t.check(ok and a.state_hash() == b.state_hash(), "same hash on both clients after %d ticks" % a.tick)
	t.check(a.letters != null and a.letters.letters.size() == 4, "four letters went, the over-cap one did not (%d)"
		% (a.letters.letters.size() if a.letters != null else -1))
	if a.letters == null or a.letters.letters.size() != 4:
		return
	var modes: Array = []
	for l in a.letters.letters:
		modes.append(int(l.get("mode", 0)))
	t.check(modes == [DT.M_SHIP, DT.M_FOOT, DT.M_SHIP, DT.M_BARGE], "modes %s (the plane went on foot)" % [modes])
	t.check(String(a.letters.letters[0].state) == "delivered" and String(a.letters.letters[2].state) == "delivered"
		and String(a.letters.letters[3].state) == "delivered", "vessel letters delivered")
	t.check(JSON.stringify(a.letters.to_dict()) == JSON.stringify(b.letters.to_dict()), "same letters save on both")

func test_letters_transport_old_save_letter(t) -> void:
	var s = _duo(t, 6107)
	if s == null:
		return
	_give(s, 0, Defs.Res.LOGS, 50)
	_send(s, 0, 1, -1, "an old client's letter", "logs", 12, null, "*")
	t.check(s.letters.couriers.size() == 1 and s.transport == null, "a foot letter: one courier, no transport made")
	if s.letters.couriers.is_empty():
		return
	# The save keeps the pre-v0.2.3 shape: exactly the old keys on the courier and the letter, no mode / fp / tp.
	var d: Dictionary = s.letters.to_dict()
	var ck: Array = (d["couriers"][0] as Dictionary).keys()
	var lk: Array = (d["letters"][0] as Dictionary).keys()
	ck.sort()
	lk.sort()
	t.check(ck == ["agent", "id", "leg", "letter", "lost", "n", "path", "pid", "res", "t0", "to"], "courier keys %s" % [ck])
	t.check(lk == ["at", "from", "got", "id", "n", "read", "res", "sent", "state", "text", "to"], "letter keys %s" % [lk])
	# An old save (no mode keys anywhere) loads into a fresh Letters and hashes the same.
	var l2 = Letters.new()
	l2.from_dict(s, JSON.parse_string(JSON.stringify(d)))
	t.check(l2.canonical() == s.letters.canonical(), "old letters save loads and hashes the same")
	# A twin sent with "mode": 0 is the same letter, byte for byte.
	var s2 = _duo(t, 6107)
	_give(s2, 0, Defs.Res.LOGS, 50)
	_send(s2, 0, 1, DT.M_FOOT, "an old client's letter", "logs", 12, null, "*")
	t.check(s2.letters.canonical() == s.letters.canonical() and s2.state_hash() == s.state_hash(),
		"mode 0 = no mode: same hash")
	# Ports appear after the save (a world upgraded mid-trip): the old letter is still delivered on foot.
	var q = _copy(s)
	t.check(q != null and q.letters != null, "loaded")
	if q == null or q.letters == null:
		return
	_ports(q, ALL, ALL)
	var c: Dictionary = q.letters.couriers[0]
	var leg: int = q.letters.leg_end(c) - int(c.t0)
	var got0: int = int(q.players[1].colony.stock[Defs.Res.LOGS])
	_advance(q, int(c.t0) + leg + 1)
	var l: Dictionary = q.letters.letter(int(c.letter))
	t.check(String(l.state) == "delivered" and int(q.players[1].colony.stock[Defs.Res.LOGS]) == got0 + int(l.got),
		"the old letter is delivered (%s)" % String(l.state))
	var arr := _news(q, "arrived")
	t.check(arr.size() == 1 and not arr[0].has("mode") and not arr[0].has("line"), "old-style arrival news")
	_advance(q, int(c.t0) + 2 * leg + 2)
	t.check(q.letters.couriers.is_empty(), "and the courier walks home")
