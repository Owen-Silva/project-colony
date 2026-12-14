extends RefCounted
## Lane v0.2.3 E (sim/trade.gd): trade caravans with a sea leg (and an air leg). ETA by sea vs land and the default
## pick, the ship's 400 hold, refusals with reason text, cargo credited on arrival, the caravan lost with its port,
## save / load mid-voyage, determinism, and a land caravan hashing and saving exactly as before.
## Ports are made through the Transport API directly; the water validator is a stub (the route tiles are not real
## water on the generated map), so these tests check trade's side, not water routing.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const Transport = preload("res://sim/transport/transport.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const R = Defs.Res

const SEED := 4242
const BID := 9001                     # the harbour's building id (no real building: the port record is enough)

## Water validator stub: every route is open water.
class WaterOk extends RefCounted:
	func validate(_world, _pts: Array, _deep_ok: bool, _max_len: int) -> int:
		return 0
	func length_of(pts: Array) -> int:
		return Vessel.route_len(pts)

class EconStub extends RefCounted:
	var cash := 1000000000
	var fx = FxStub.new()
	func trade_ready() -> bool:
		return true
	func trade_cash() -> int:
		return cash
	func trade_settle(_key: String, imp: int, exp: int, _memo: String) -> void:
		cash += exp - imp

class FxStub extends RefCounted:
	func convert(mills: int, _key: String) -> int:
		return mills

static func _game(seed: int = SEED):
	var s = Sim.new()
	s.new_game(seed)
	return s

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

static func _wrap(v: Vector2i) -> Vector2i:
	return Vector2i(posmod(v.x, Defs.WORLD_W), clampi(v.y, 1, Defs.WORLD_H - 2))

## A transport (stub water) and one port of `kind` next to your crate; returns its port id.
static func _port(s, kind: int = DT.P_HARBOUR) -> int:
	if s.transport == null:
		s.transport = Transport.new()
	s.transport.water = WaterOk.new()
	var home: Vector2i = s.colony.home
	var land: Vector2i = s.trade._entry_tile(s, _wrap(home + Vector2i(4, 0)))
	return s.transport.add_port(s, s.trade.pid, kind, BID, _wrap(home + Vector2i(6, 0)), land)

## A sea route for civ cid to port pid_: from a shore 10 tiles off its capital straight to the berth.
static func _pts(s, cid: int, port_id: int, off := Vector2i(10, 0)) -> Array:
	var cap: Vector2i = s.trade._capital(s, cid)
	return [_wrap(cap + off), s.transport.port(port_id).berth]

static func _route(s, cid: int, port_id: int, force := false, mode: int = DT.M_SHIP) -> void:
	var pts: Array = _pts(s, cid, port_id) if mode == DT.M_SHIP else []
	s.enqueue(Trade.cmd_route(cid, mode, port_id, pts, force))
	s.apply_due()

static func _until_leg(s, leg: String, guard_max := 400000) -> bool:
	var tr = s.trade
	var guard := 0
	while (tr.caravans.is_empty() or String(tr.caravans[0].leg) != leg) and guard < guard_max:
		s.tick = maxi(s.tick, tr.next_due)
		tr.step(s)
		guard += 1
	return not tr.caravans.is_empty() and String(tr.caravans[0].leg) == leg

static func _run_trade(s, until: int) -> void:
	var guard := 0
	while guard < 100000:
		guard += 1
		var due: int = s.trade.next_due
		if due > until:
			break
		s.tick = maxi(s.tick, due)
		s.trade.step(s)
	s.tick = maxi(s.tick, until)

static func _events_have(s, txt: String) -> bool:
	for e in s.events:
		if String(e).find(txt) >= 0:
			return true
	return false

static func _sum(m: Dictionary) -> int:
	var n := 0
	for r in m:
		n += int(m[r])
	return n

# --- ETA and the default pick --------------------------------------------------------------------

func test_trade_sea_eta_vs_land_and_pick(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	var pid_ := _port(s)
	_route(s, cid, pid_)
	t.check(tr.last_reason == 0 and tr.routes.has(cid), "route accepted (reason %d)" % tr.last_reason)
	var r: Dictionary = tr.routes.get(cid, {})
	if r.is_empty():
		return
	var cap: Vector2i = tr._capital(s, cid)
	var home: Vector2i = s.colony.home
	var p: Dictionary = s.transport.port(pid_)
	var d := Trade.road_tiles(cap, home)
	var d0: int = tr.dist_of(cid)
	var near := mini(Trade.APPROACH_R, d)
	tr.far_ticks = Trade.FAR_TICKS_PER_TILE
	var land_eta: int = tr.eta_of(s, cid, DT.M_FOOT)
	var sea_eta: int = tr.eta_of(s, cid, DT.M_SHIP)
	var voyage := maxi(1, Vessel.route_len(r.pts) * int(DT.vdef(DT.V_SHIP).tpt))
	var want_sea: int = Trade.road_tiles(cap, r.pts[0]) * tr.far_ticks + voyage + Trade.road_tiles(p.land, home) * Trade.NEAR_TICKS_PER_TILE
	t.check(land_eta == (d - near) * tr.far_ticks + near * Trade.NEAR_TICKS_PER_TILE, "land ETA = the long road + the approach (%d, %d tiles)" % [land_eta, d])
	t.check(sea_eta == want_sea, "sea ETA = walk to the shore + the voyage (ship ticks per tile) + the walk from your port (%d / %d)" % [sea_eta, want_sea])
	t.check(sea_eta * 100 < land_eta * Trade.SEA_PICK_PCT and tr.mode_for(s, cid) == DT.M_SHIP,
		"the ship is much faster than the slow road: picked by default (sea %d vs land %d)" % [sea_eta, land_eta])
	t.check(tr.eta_of(s, cid, DT.M_PLANE) == 1 << 30, "no air route: air ETA unusable")
	# a fast road: the ship is not 40 % faster -> land, unless the route is forced
	tr.far_ticks = 1
	land_eta = tr.eta_of(s, cid, DT.M_FOOT)
	sea_eta = tr.eta_of(s, cid, DT.M_SHIP)
	var pick_sea := sea_eta * 100 < land_eta * Trade.SEA_PICK_PCT
	t.check(tr.mode_for(s, cid) == (DT.M_SHIP if pick_sea else DT.M_FOOT), "the pick follows the 60 %% rule (sea %d, land %d)" % [sea_eta, land_eta])
	t.check(d < 200 or not pick_sea, "a %d-tile fast road beats the ship" % d)
	r.force = true
	t.check(tr.mode_for(s, cid) == DT.M_SHIP, "a forced route always sails")
	r.force = false
	tr._dist[cid] = Trade.CARAVAN_RANGE + 1                # land impossible: sea even when slower
	t.check(tr.mode_for(s, cid) == DT.M_SHIP, "land out of reach: the route is taken")
	t.check(tr.in_reach(cid), "a civ with a route stays in reach past the land range")
	s.transport.remove_port(s, BID)
	t.check(tr.mode_for(s, cid) == -1, "land out of reach and the harbour gone: no caravan")
	tr._dist[cid] = d0

# --- The ship's hold --------------------------------------------------------------------------------

func test_trade_sea_ship_cap_400(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	var c = s.civs.life.civ[cid]
	c.tech = 3                                          # coin: the budget never binds, only the hold does
	c.food = 100000000
	c.goods = 0
	c.wealth = 100000000
	tr.econ_stub = EconStub.new()
	s.colony.sandbox = true                             # storage never fills: only the hold limits the load
	for r in Defs.RES_COUNT:
		var food: bool = s.colony.is_food(r)
		s.enqueue(Trade.cmd_policy(r, 3000 if food else 0, false, food))
		if food:
			s.colony.stock[r] = 0
	s.apply_due()
	var land_cap := Trade.capacity_of(tr._crew(s, cid))
	var lp: Dictionary = tr.plan(s, cid, s.tick)
	t.check(bool(lp.ok) and not lp.has("mode"), "land plan (no route): no mode key (%s)" % [lp])
	t.check(_sum(lp.load) <= land_cap, "land load within packs and carts (%d <= %d)" % [_sum(lp.load), land_cap])
	var pid_ := _port(s)
	_route(s, cid, pid_, true)
	var sp: Dictionary = tr.plan(s, cid, s.tick)
	t.check(bool(sp.ok) and int(sp.get("mode", -1)) == DT.M_SHIP, "sea plan: by ship (%s)" % [sp])
	t.check(Trade.cap_of({"mode": DT.M_SHIP}) == 400 and int(DT.vdef(DT.V_SHIP).cap) == 400, "a cargo ship holds 400")
	t.check(_sum(sp.load) > land_cap and _sum(sp.load) <= 400, "sea load uses the hold: %d (land cap %d, ship 400)" % [_sum(sp.load), land_cap])
	tr._dispatch(s, cid, sp, s.tick)
	var cv: Dictionary = tr.caravans[0]
	t.check(Trade.cap_of(cv) == 400 and int(cv.mode) == DT.M_SHIP and int(cv.sp) == pid_, "the caravan carries a ship's hold")

# --- Refusals -----------------------------------------------------------------------------------------

func test_trade_sea_refused_without_harbour(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	var cap: Vector2i = tr._capital(s, cid)
	s.enqueue(Trade.cmd_route(cid, DT.M_SHIP, 7, [_wrap(cap + Vector2i(5, 0)), s.colony.home]))
	s.apply_due()
	t.check(tr.last_reason == Lines.R_NO_PORT and tr.routes.is_empty(), "no transport yet: refused R_NO_PORT (%d)" % tr.last_reason)
	t.check(_events_have(s, "trade by sea needs a harbour"), "toast says why: %s" % [s.events])
	t.check(Trade.route_reason_text(Lines.R_NO_PORT, DT.M_PLANE) == "trade by air needs an airport", "air reason text")
	var dock := _port(s, DT.P_DOCK)
	_route(s, cid, dock)
	t.check(tr.last_reason == Lines.R_KIND and tr.routes.is_empty(), "a dock is too small: R_KIND (%d)" % tr.last_reason)
	t.check(_events_have(s, "a dock is too small for cargo ships"), "dock reason text")
	var hb := _port(s)
	s.enqueue(Trade.cmd_route(cid, DT.M_SHIP, hb, _pts(s, cid, hb, Vector2i(Trade.COAST_R + 30, 0))))
	s.apply_due()
	t.check(tr.last_reason == Trade.R_NOT_COASTAL and tr.routes.is_empty(), "a route starting far inland: R_NOT_COASTAL (%d)" % tr.last_reason)
	var bad: Array = _pts(s, cid, hb)
	bad[1] = _wrap(bad[1] + Vector2i(0, 3))
	s.enqueue(Trade.cmd_route(cid, DT.M_SHIP, hb, bad))
	s.apply_due()
	t.check(tr.last_reason == Lines.R_TAMPERED and tr.routes.is_empty(), "a route not ending at the berth: R_TAMPERED (%d)" % tr.last_reason)
	var other := -1
	for k in s.civs.civ_ids():
		if not tr.is_met(k):
			other = k
			break
	if other >= 0:
		s.enqueue(Trade.cmd_route(other, DT.M_SHIP, hb, _pts(s, other, hb)))
		s.apply_due()
		t.check(tr.last_reason == Trade.R_NOT_MET and tr.routes.is_empty(), "an unmet civ: R_NOT_MET (%d)" % tr.last_reason)
	_route(s, cid, hb)
	t.check(tr.last_reason == 0 and tr.routes.has(cid), "a harbour and a shore route: accepted")
	s.enqueue(Trade.cmd_route(cid, DT.M_FOOT))
	s.apply_due()
	t.check(tr.routes.is_empty() and not tr.to_save().has("routes"), "back to land: the route and its save key are gone")

# --- A whole voyage -------------------------------------------------------------------------------------

func test_trade_sea_cargo_credited_on_arrival(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime(s, cid)
	var pid_ := _port(s)
	_route(s, cid, pid_, true)
	tr.far_ticks = 1
	var p: Dictionary = tr.plan(s, cid, s.tick)
	t.check(bool(p.ok) and int(p.get("mode", -1)) == DT.M_SHIP, "a sea deal planned (%s)" % [p])
	if not bool(p.ok):
		return
	tr._dispatch(s, cid, p, s.tick)
	tr._update_due()
	var cv: Dictionary = tr.caravans[0]
	var port: Dictionary = s.transport.port(pid_)
	t.check(Vector2i(int(cv.entry[0]), int(cv.entry[1])) == port.land, "lands at your port's land tile")
	t.check(_until_leg(s, "sail"), "walked to the shore, now at sea")
	var mid: int = (int(cv.t0) + int(cv.t1)) / 2
	var at: Array = tr.pos_of(cv, float(mid))
	var a: Vector2i = cv.sea[0]
	var b: Vector2i = cv.sea[cv.sea.size() - 1]
	t.check(Trade.vessel_mode(cv) == DT.M_SHIP, "the view sees a ship")
	t.check(Vessel.leg_len(a, Vector2i(int((at[0] as Vector2).x), int((at[0] as Vector2).y))) <= Vessel.leg_len(a, b),
		"mid-voyage the ship is on its route (%s, %s -> %s)" % [at[0], a, b])
	var before: Dictionary = {}
	for r in p.load:
		before[r] = int(s.colony.stock[r])
	t.check(_until_leg(s, "trade"), "sailed in, walked to your storage, swapped")
	t.check(tr.deals.size() == 1, "one deal (%d)" % tr.deals.size())
	if tr.deals.is_empty():
		return
	var d: Dictionary = tr.deals[0]
	t.check(not (d.got as Dictionary).is_empty(), "you got goods: %s" % [d.got])
	for r in d.got:
		t.check(int(s.colony.stock[r]) == int(before.get(r, 0)) + int(d.got[r]), "credited: %s %d -> %d (+%d)" % [r, int(before.get(r, 0)), int(s.colony.stock[r]), int(d.got[r])])
	t.check(_until_leg(s, "sailb"), "sails home")
	_run_trade(s, int(tr.caravans[0].t1) + 400)
	t.check(tr.caravans.is_empty() or int(tr.caravans[0].id) != int(cv.id), "home and done")

func test_trade_sea_caravan_lost_with_port(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime(s, cid)
	var pid_ := _port(s)
	_route(s, cid, pid_, true)
	tr.far_ticks = 1
	var p: Dictionary = tr.plan(s, cid, s.tick)
	if not bool(p.ok):
		t.check(false, "no sea deal planned (%s)" % [p])
		return
	tr._dispatch(s, cid, p, s.tick)
	tr._update_due()
	var id0 := int(tr.caravans[0].id)
	var stock0: String = JSON.stringify(s.colony.stock)
	t.check(_until_leg(s, "sail"), "at sea")
	s.transport.remove_port(s, BID)                      # your harbour is destroyed under the ship
	var end := int(tr.caravans[0].t1)
	_run_trade(s, end)
	var still := false
	for cv in tr.caravans:
		if int(cv.id) == id0:
			still = true
	t.check(not still, "the ship and its caravan are gone")
	t.check(tr.deals.is_empty(), "no deal")
	t.check(JSON.stringify(s.colony.stock) == stock0, "nothing credited")
	var lost := false
	for n in tr.news:
		if String(n.text).find("was lost") >= 0 and String(n.text).find("harbour is gone") >= 0:
			lost = true
	t.check(lost, "news: the trading ship was lost (%s)" % [tr.news.back() if not tr.news.is_empty() else "none"])
	t.check(_events_have(s, "was lost"), "toast: lost")

# --- Save / load, determinism, old caravans ---------------------------------------------------------

func test_trade_sea_save_load_mid_voyage(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime(s, cid)
	var pid_ := _port(s)
	_route(s, cid, pid_, true)
	tr.far_ticks = 2
	t.check(_until_leg(s, "sail"), "a caravan at sea")
	if tr.caravans.is_empty():
		return
	var c1: Dictionary = tr.caravans[0]
	s.tick = (int(c1.t0) + int(c1.t1)) / 2
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	s2.trade.far_ticks = 2
	if s2.transport != null:
		s2.transport.water = WaterOk.new()
	t.check(JSON.stringify(s2.trade.canonical()) == JSON.stringify(tr.canonical()), "trade state identical after the JSON round trip")
	t.check(s2.trade.routes.has(cid) and int(s2.trade.routes[cid].mode) == DT.M_SHIP and bool(s2.trade.routes[cid].force), "the route survives")
	var c2: Dictionary = s2.trade.caravans[0] if not s2.trade.caravans.is_empty() else {}
	t.check(String(c2.get("leg", "")) == "sail" and int(c2.get("mode", -1)) == DT.M_SHIP and int(c2.get("sp", -1)) == pid_
		and JSON.stringify(c2.get("sea", [])) == JSON.stringify(c1.sea) and int(c2.get("t1", -1)) == int(c1.t1), "the ship loads mid-voyage")
	var tf := float(s.tick)
	if not c2.is_empty():
		t.check(str(s2.trade.pos_of(c2, tf)) == str(tr.pos_of(c1, tf)), "same spot on the water (%s)" % [tr.pos_of(c1, tf)])
	# next_due is a wake-up hint (its warm lead is time only) and s's was worked out before the test moved s.tick by
	# hand: step both at the same tick, then the hint must match.
	tr.step(s)
	s2.tick = s.tick
	s2.trade.step(s2)
	t.check(s2.trade.next_due == tr.next_due, "same next_due after one step (%d vs %d)" % [s2.trade.next_due, tr.next_due])
	var until: int = s.tick + 3 * LC.DAY_TICKS
	_run_trade(s, until)
	_run_trade(s2, until)
	t.check(tr.deals.size() >= 1 and JSON.stringify(s2.trade.canonical()) == JSON.stringify(tr.canonical()), "after the swap and the voyage home: identical (%d deals)" % tr.deals.size())
	t.check(JSON.stringify(s2.colony.stock) == JSON.stringify(s.colony.stock), "same stock")

func test_trade_sea_deterministic_full_sim(t) -> void:
	var a = _game(77)
	var b = _game(77)
	for s in [a, b]:
		var cid := _near(s)
		s.trade.meet(s, cid, "explored")
		s.trade.far_ticks = 1
		_prime(s, cid)
		var pid_ := _port(s)
		_route(s, cid, pid_, true)
		s.trade._check_at[cid] = s.tick + 5
		s.trade._update_due()
	for i in 2500:
		a.step()
		b.step()
	var sea := false
	for cv in a.trade.caravans:
		if cv.has("mode"):
			sea = true
	t.check(sea or a.trade.deals.size() >= 1, "a sea caravan sailed in the full sim (%d deals)" % a.trade.deals.size())
	t.check(a.state_hash() == b.state_hash(), "same seed + same inputs: same state hash")
	t.check(JSON.stringify(a.trade.canonical()) == JSON.stringify(b.trade.canonical()), "same trade state")

func test_trade_sea_old_caravan_unchanged(t) -> void:
	var a = _game()
	var b = _game()
	for s in [a, b]:
		var cid := _near(s)
		s.trade.meet(s, cid, "explored")
		_prime(s, cid)
	_port(b)                                            # b has a harbour but no route: land trade as before
	var ca := _near(a)
	var pa: Dictionary = a.trade.plan(a, ca, a.tick)
	var pb: Dictionary = b.trade.plan(b, ca, b.tick)
	t.check(JSON.stringify(pa) == JSON.stringify(pb) and not pa.has("mode"), "same land plan, no mode key")
	if not bool(pa.ok):
		return
	a.trade._dispatch(a, ca, pa, a.tick)
	b.trade._dispatch(b, ca, pb, b.tick)
	var cv: Dictionary = a.trade.caravans[0]
	t.check(not cv.has("mode") and not cv.has("sp") and not cv.has("sea"), "a land caravan has no sea fields")
	t.check(Trade._cv_out(cv).size() == 15, "its saved row keeps 15 fields (%d)" % Trade._cv_out(cv).size())
	t.check(JSON.stringify(a.trade.canonical()) == JSON.stringify(b.trade.canonical()), "same canonical with a harbour and no route")
	t.check(not a.trade.to_save().has("routes"), "no routes key in the save")
	var back: Dictionary = Trade._cv_in(Trade._cv_out(cv))
	t.check(not back.has("mode") and JSON.stringify(Trade._cv_out(back)) == JSON.stringify(Trade._cv_out(cv)), "an old row loads back as a land caravan")
	t.check(Trade.cap_of(cv) == Trade.capacity_of(cv.crew), "land capacity unchanged")
	t.check(Trade.carries(cv, R.STONE), "a land caravan carries anything")

# --- Air (tier 2, same leg type) ------------------------------------------------------------------------

func test_trade_air_light_goods_only(t) -> void:
	var s = _game()
	var tr = s.trade
	var cid := _near(s)
	tr.meet(s, cid, "explored")
	_prime(s, cid)
	var ap := _port(s, DT.P_AIRPORT)
	var hb_cap := Trade.cap_of({"mode": DT.M_PLANE})
	t.check(hb_cap == int(DT.vdef(DT.V_CARGO_PLANE).cap), "a plane holds its def's cap (%d)" % hb_cap)
	s.enqueue(Trade.cmd_route(cid, DT.M_PLANE, ap, [], true))
	s.apply_due()
	var r: Dictionary = tr.routes.get(cid, {})
	var fly: int = AirRoute.check(tr._capital(s, cid), s.transport.port(ap).berth, DT.V_CARGO_PLANE)
	if fly != 0:
		t.check(tr.last_reason == fly and r.is_empty(), "too far to fly: refused (%d)" % tr.last_reason)
		return
	t.check(tr.last_reason == 0 and not r.is_empty(), "air route accepted (%d)" % tr.last_reason)
	if r.is_empty():
		return
	t.check(r.pts.size() == 2 and r.pts[0] == tr._capital(s, cid) and r.pts[1] == s.transport.port(ap).berth, "flies capital -> runway")
	t.check(not Trade.carries({"mode": DT.M_PLANE}, R.STONE) and Trade.carries({"mode": DT.M_PLANE}, R.BREAD), "planes carry light goods only")
	var p: Dictionary = tr.plan(s, cid, s.tick)
	for k in p.load:
		t.check(DT.is_light(int(k)), "air load is light: %s" % [k])
	t.check(_sum(p.load) <= hb_cap, "air load within the plane's hold")
