extends RefCounted
## Freight round 3 (lane v023-freight3): the transport sim drives freight money. A vessel of a chartered town links to
## a freight line at its first departure; each loaded departure books the trip (the town pays into escrow), arrival
## pays the carrier, a lost vessel or a trip turned back refunds it; barges and ships burn fuel from the owner town's
## store once chartered, and a vessel with no fuel stays and says why (the hover text = the sim's reason). Worlds with
## no charter run exactly as before. The four econ_freight_* commands go through the lockstep queue as PLAYER commands.
## Auto-discovered by run_tests.gd.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const FR = preload("res://sim/econ/freight.gd")
const TT = preload("res://tests/test_transport.gd")
const VL = preload("res://game/vessel_layer.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")

const LEN := 100                 # the test river: 100 tiles

## The transport fakes' colony with an economy slot (null = no charter), like the real Colony.
class EconColony extends "res://tests/test_transport.gd".FakeColony:
	var econ = null

## The test_transport river world with pid 0's colony swapped for an EconColony (same stock), chartered when asked.
## Returns [s, tr, a, b, e, host] (e / host null without a charter).
func _world(charter: bool, fuel: int = 1000) -> Array:
	var w: Array = TT._river()
	var s = w[0]
	var old = s.players[0].colony
	var c := EconColony.new()
	c.stock = (old.stock as Array).duplicate()
	c.stock[Defs.Res.FUEL] = fuel
	s.players[0].colony = c
	var e = null
	var host = null
	if charter:
		host = Host.new(11, 2000)
		e = Econ.new()
		e.debug_checks = true
		e.charter(host.colony.econ_charter_input(), 0)
		c.econ = e
	return [s, w[1], w[2], w[3], e, host]

func _set_price(e, p: int) -> void:
	var a: PackedInt64Array = e.market.prices
	a[DE.FREIGHT] = p
	e.market.prices = a

func _esc_bal(e) -> int:
	return e.ledger.bal(e.freight.esc) if e.freight.esc >= 0 else 0

## Open bookings in state st.
func _count(e, st: int) -> int:
	var n := 0
	var b: PackedInt64Array = e.freight.bk
	for i in range(0, b.size(), FR.BK):
		if b[i + 6] == st:
			n += 1
	return n

func _bk_state(e, id: int) -> int:
	var b: PackedInt64Array = e.freight.bk
	for i in range(0, b.size(), FR.BK):
		if b[i] == id:
			return int(b[i + 6])
	return -1

## Booking id's price (slots x price per slot), or -1.
func _bk_amt(e, id: int) -> int:
	var b: PackedInt64Array = e.freight.bk
	for i in range(0, b.size(), FR.BK):
		if b[i] == id:
			return int(b[i + 4] * b[i + 5])
	return -1

func _ok(t, e, what: String) -> void:
	var bad: Array = e.check_invariants()
	t.check(bad.is_empty(), "%s: econ invariants hold: %s" % [what, bad])
	var fb: Array = e.freight.check()
	t.check(fb.is_empty(), "%s: freight escrow = open bookings: %s" % [what, fb])

# ---------------------------------------------------------------------------------------------------- book, load, deliver

func test_town_line_books_loads_delivers(t) -> void:
	var w := _world(true)
	var s = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	var e = w[4]
	tr.apply_line(s, 0, TT._barge_cmd(a, b))
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	var v: Dictionary = tr.vessels_of(0)[0]
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var tot0 := TT._total(s, tr)
	var f := DT.trip_fuel(DT.V_BARGE, LEN)
	t.check(f == 2, "a 100-tile barge leg burns 2 fuel (1 per 60 tiles): %d" % f)
	TT._run_to(s, tr, 360)
	t.check(not v.has("fl"), "not linked before its first departure")
	TT._run_to(s, tr, 361)
	t.check(int(v.st) == Vessel.ST_SAILING, "departs at 361 as before")
	t.check(v.has("fl") and int(v.fl) >= 0, "linked to a freight line at its first departure")
	var ln := int(v.get("fl", -1))
	t.check(ln >= 0 and e.freight.ln_co[ln] == -1 and e.freight.ln_ext[ln] == int(tr.lines_of(0)[0].id),
		"a town line carrying this transport line's id")
	t.check(int(s.players[0].colony.stock[Defs.Res.FUEL]) == 1000 - f and int(tr.burned) == f,
		"the town store paid the leg's fuel: %d left, burned %d" % [s.players[0].colony.stock[Defs.Res.FUEL], tr.burned])
	t.check(TT._total(s, tr) == tot0, "goods conserved (fuel counted as burned)")
	t.check(_count(e, FR.BK_LOADED) == 1, "one booking, on board")
	var ids: Array = Vessel.manifest_bookings(v)
	t.check(ids.size() == 1, "the manifest carries the booking id: %s" % [ids])
	var amt: int = _bk_amt(e, int(ids[0])) if ids.size() == 1 else -1
	t.check(amt > 0 and _esc_bal(e) == amt, "escrow holds the trip's price: %d vs %d" % [_esc_bal(e), amt])
	t.check(e.ledger.bal(DE.ACC_GOV) == gov0 - amt, "the town paid it in")
	t.check(e.freight.ln_legs[ln] == 1, "one leg sailed")
	_ok(t, e, "underway")
	TT._run_to(s, tr, 2121)
	t.check(int(tr.buffer_of(b)[Defs.Res.LOGS]) == 120, "delivered at B")
	t.check(ids.size() == 1 and _bk_state(e, int(ids[0])) in [FR.BK_DONE, -1], "the booking is done")
	t.check(_esc_bal(e) == 0, "escrow paid out")
	t.check(e.ledger.bal(DE.ACC_GOV) == gov0, "its own town line: the town paid itself, nothing lost")
	t.check(Vessel.manifest_bookings(v).is_empty(), "manifest cleared")
	TT._run_to(s, tr, 2122)
	t.check(int(v.st) == Vessel.ST_SAILING and e.freight.ln_legs[ln] == 2, "the empty return leg sails and counts")
	t.check(int(tr.burned) == 2 * f and _count(e, FR.BK_SIGNED) + _count(e, FR.BK_LOADED) == 0,
		"the return burns fuel too, unbooked (empty)")
	_ok(t, e, "after delivery")

func test_company_line_is_paid_on_delivery(t) -> void:
	var w := _world(true)
	var s = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	var e = w[4]
	var host = w[5]
	tr.apply_line(s, 0, TT._barge_cmd(a, b))
	var v: Dictionary = tr.vessels_of(0)[0]
	var l: Dictionary = tr.lines_of(0)[0]
	var ln: int = tr._fr_line(e, v, l)
	t.check(ln >= 0 and int(v.fl) == ln, "pre-linked")
	t.check(e.apply_command(CE.freight_privatize(0, ln), host) == "", "the town sells the line to a family company")
	var co: int = e.freight.ln_co[ln]
	t.check(co >= 0, "a company runs it")
	_set_price(e, maxi(e.freight.unit_cost(ln) * 3, 50000))
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var ca: int = e.freight.co_acct[co]
	var co0: int = e.ledger.bal(ca)
	TT._run_to(s, tr, 361)
	t.check(int(v.st) == Vessel.ST_SAILING, "sails: the price covers its costs")
	var cids: Array = Vessel.manifest_bookings(v)
	var amt: int = _bk_amt(e, int(cids[0])) if cids.size() == 1 else -1
	t.check(amt > 0, "booked: %d" % amt)
	t.check(e.ledger.bal(DE.ACC_GOV) == gov0 - amt and _esc_bal(e) == amt, "the town paid %d into escrow" % amt)
	t.check(e.ledger.bal(ca) == co0, "the carrier is not paid before delivery")
	TT._run_to(s, tr, 2121)
	t.check(e.ledger.bal(ca) == co0 + amt, "the carrier is paid exactly the price on delivery: %d vs %d" % [e.ledger.bal(ca) - co0, amt])
	t.check(e.freight.co_rev_d[co] == amt, "counted as today's revenue")
	t.check(_esc_bal(e) == 0 and e.ledger.bal(DE.ACC_GOV) == gov0 - amt, "escrow empty; the town is down the price")
	_ok(t, e, "company delivery")

# ---------------------------------------------------------------------------------------------------- refunds

func test_lost_vessel_refunds(t) -> void:
	var w := _world(true)
	var s = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	var e = w[4]
	tr.apply_line(s, 0, TT._barge_cmd(a, b))
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	var v: Dictionary = tr.vessels_of(0)[0]
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	TT._run_to(s, tr, 800)
	var ln := int(v.get("fl", -1))
	var ids: Array = Vessel.manifest_bookings(v)
	t.check(int(v.st) == Vessel.ST_SAILING and ids.size() == 1 and _esc_bal(e) > 0, "underway, booked")
	tr.remove_port(s, 502)                       # the destination is destroyed: the barge is lost
	t.check(tr.vessels_of(0).is_empty(), "the barge is lost")
	t.check(ids.size() == 1 and _bk_state(e, int(ids[0])) in [FR.BK_REFUNDED, -1], "the booking is refunded")
	t.check(_esc_bal(e) == 0 and e.ledger.bal(DE.ACC_GOV) == gov0, "the town has all its money back")
	t.check(ln >= 0 and e.freight.ln_on[ln] == 0, "its freight line is retired")
	_ok(t, e, "lost")

func test_turned_back_trip_refunds_then_books_again(t) -> void:
	var w := _world(true)
	var s = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	var e = w[4]
	tr.apply_line(s, 0, TT._barge_cmd(a, b))
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	var v: Dictionary = tr.vessels_of(0)[0]
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var f := DT.trip_fuel(DT.V_BARGE, LEN)
	TT._run_to(s, tr, 500)
	var ids: Array = Vessel.manifest_bookings(v)
	t.check(ids.size() == 1 and _esc_bal(e) > 0, "booked and underway")
	s.world.decks[Defs.tkey(80, 100)] = true
	TT._run_to(s, tr, 1761)
	t.check(int(v.at) == a and int(v.hold[Defs.Res.LOGS]) == 120, "turned back home, cargo kept")
	t.check(ids.size() == 1 and _bk_state(e, int(ids[0])) in [FR.BK_REFUNDED, -1], "the trip is refunded")
	t.check(Vessel.manifest_bookings(v).is_empty(), "manifest cleared")
	t.check(_esc_bal(e) == 0 and e.ledger.bal(DE.ACC_GOV) == gov0, "the town has its money back")
	t.check(int(tr.burned) == f, "the fuel already burned stays burned")
	_ok(t, e, "turned back")
	TT._run_to(s, tr, 2000)
	s.world.decks.clear()
	TT._run_to(s, tr, 2401)
	t.check(int(v.st) == Vessel.ST_SAILING, "departs again at 2401")
	var ids2: Array = Vessel.manifest_bookings(v)
	t.check(ids2.size() == 1 and int(ids2[0]) != int(ids[0]), "booked again (a new booking)")
	t.check(int(tr.burned) == 2 * f, "fuel for the new leg")
	TT._run_to(s, tr, 4161)
	t.check(int(tr.buffer_of(b)[Defs.Res.LOGS]) == 120, "delivered at 4161")
	t.check(_esc_bal(e) == 0 and e.ledger.bal(DE.ACC_GOV) == gov0, "paid out (its own line: the town is level)")
	_ok(t, e, "redelivered")

# ---------------------------------------------------------------------------------------------------- no fuel

func test_no_fuel_barge_stays_and_says_why(t) -> void:
	var w := _world(true, 0)
	var s = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	var e = w[4]
	tr.apply_line(s, 0, TT._barge_cmd(a, b))
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	var v: Dictionary = tr.vessels_of(0)[0]
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	TT._run_to(s, tr, 361)
	t.check(int(v.st) == Vessel.ST_SLEEPING and int(v.at) == a, "stays at the dock")
	t.check(int(v.wait) == Lines.R_NO_FUEL and int(v.t1) == 361 + DT.RETRY, "waits for fuel, retries at %d" % (361 + DT.RETRY))
	t.check(_count(e, FR.BK_SIGNED) + _count(e, FR.BK_LOADED) == 0 and e.ledger.bal(DE.ACC_GOV) == gov0, "nothing booked or paid")
	t.check(int(tr.burned) == 0 and int(v.hold[Defs.Res.LOGS]) == 120, "nothing burned; cargo still aboard")
	var why := Lines.reason_text(Lines.R_NO_FUEL, DT.V_BARGE)
	t.check(why == "No fuel in the town store: a refinery makes it", "plain words: '%s'" % why)
	var hv: PackedStringArray = VL.hover_lines(s, tr, v, 0, s.tick, false)
	t.check(hv.has("Waiting at the %s" % VL.port_name(tr, a)) and hv.has(why), "the hover card says the sim's reason: %s" % [hv])
	s.players[0].colony.stock[Defs.Res.FUEL] = 10
	TT._run_to(s, tr, 361 + DT.RETRY + 1)
	t.check(int(v.st) == Vessel.ST_SAILING and int(v.wait) == 0, "fuel arrived: sails at the retry")
	t.check(int(s.players[0].colony.stock[Defs.Res.FUEL]) == 10 - DT.trip_fuel(DT.V_BARGE, LEN), "and burns it")
	t.check(Vessel.manifest_bookings(v).size() == 1, "booked as it sails")
	var hv2: PackedStringArray = VL.hover_lines(s, tr, v, 0, s.tick, false)
	t.check(not hv2.has(why), "the hover card drops the reason once it sails")
	_ok(t, e, "no fuel")

# ---------------------------------------------------------------------------------------------------- unchanged worlds, saves

## A world with no charter: same JSON, same canonical state as the plain fakes, no "fl", boats burn nothing.
func test_unchartered_world_unchanged(t) -> void:
	var outs: Array = []
	for mode in 2:
		var s
		var tr
		var a: int
		var b: int
		if mode == 0:
			var w0: Array = TT._river()
			s = w0[0]
			tr = w0[1]
			a = w0[2]
			b = w0[3]
		else:
			var w1 := _world(false, 0)
			s = w1[0]
			tr = w1[1]
			a = w1[2]
			b = w1[3]
		tr.apply_line(s, 0, TT._barge_cmd(a, b))
		tr.buffer_add(s, a, Defs.Res.LOGS, 120)
		TT._run_to(s, tr, 4000)
		var v: Dictionary = tr.vessels_of(0)[0]
		t.check(not v.has("fl") and not TT._js(tr).contains("\"fl\""), "mode %d: never linked" % mode)
		t.check(int(tr.burned) == 0, "mode %d: barges burn no fuel without a charter" % mode)
		outs.append([TT._js(tr), str(tr.canonical()), int(tr.buffer_of(b)[Defs.Res.LOGS])])
	t.check(outs[0][0] == outs[1][0], "same save JSON")
	t.check(outs[0][1] == outs[1][1], "same canonical (hash) state")
	t.check(int(outs[1][2]) == 120, "delivered without fuel")

func test_linked_vessel_save_load_mid_trip(t) -> void:
	var w := _world(true)
	var s = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	tr.apply_line(s, 0, TT._barge_cmd(a, b))
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	TT._run_to(s, tr, 800)
	var t2 = TT._reload(tr)
	t.check(TT._js(t2) == TT._js(tr), "JSON round trip equal")
	t.check(str(t2.canonical()) == str(tr.canonical()), "canonical equal after load")
	var v2: Dictionary = t2.vessels_of(0)[0]
	var v: Dictionary = tr.vessels_of(0)[0]
	t.check(v2.has("fl") and int(v2.fl) == int(v.fl), "the freight link survives the save")
	t.check(Vessel.manifest_bookings(v2) == Vessel.manifest_bookings(v), "the manifest booking survives the save")
	var c1 := str(tr.canonical())
	var fl = v.fl
	v.erase("fl")
	t.check(str(tr.canonical()) != c1, "the link is part of the hash")
	v["fl"] = fl

# ---------------------------------------------------------------------------------------------------- lockstep

## The tests/test_goals_mp.gd loopback (every message through JSON), host world = the sandbox town (chartered).
class Loop extends RefCounted:
	var host = Lockstep.new()
	var cl = Lockstep.new()
	var to_cl: Array = []
	var to_host: Array = []
	var desyncs: Array = []
	func _init(s) -> void:
		host.pace = false
		cl.pace = false
		host.start_host(s, "Host")
		host.bundle_out.connect(func(tt): to_cl.append(["b", tt]))
		host.snapshot_out.connect(func(_slots, u, text): to_cl.append(["snap", [u, text, host.roster.duplicate(true)]]))
		host.desynced.connect(func(i): desyncs.append(i))
		cl.desynced.connect(func(i): desyncs.append(i))
		cl.to_host.connect(func(m): to_host.append(JSON.stringify(m)))
	func dispose() -> void:
		for o in [host, cl]:
			o.stop()
			for sg in o.get_signal_list():
				for c in o.get_signal_connection_list(sg.name):
					o.disconnect(sg.name, c.callable)
	func join() -> int:
		return host.host_add_player(1, "Guest")
	func pump() -> void:
		for m in to_cl:
			if m[0] == "b":
				if cl.sim != null:
					cl.client_bundle(JSON.parse_string(m[1]))
			else:
				var s2 = Sim.new()
				SaveSystem.from_json(m[1][1], s2)
				var r = JSON.parse_string(JSON.stringify(m[1][2]))
				if cl.sim != null:
					cl.client_snap(s2, m[1][0], r)
				else:
					cl.start_client(s2, 1, m[1][0], r)
		to_cl.clear()
		for tt in to_host:
			var m = JSON.parse_string(tt)
			if m.t == "in":
				host.host_input(1, int(m.u), m.c)
			elif m.t == "hash":
				host.host_hash(1, int(m.u), int(m.h), int(m.tick))
			elif m.t == "desync_seen":
				host.host_resync(1, int(m.info.turn))
		to_host.clear()
	func run(n: int) -> void:
		for i in n:
			if host.ready():
				host.run_next()
			pump()
			if cl.sim != null and cl.ready():
				cl.run_next()
			pump()
	func settle() -> void:
		var guard := 0
		while cl.sim != null and cl.turn < host.turn and guard < 60:
			pump()
			if cl.ready():
				cl.run_next()
			pump()
			guard += 1

func test_freight_commands_through_lockstep(t) -> void:
	var s = Sim.new()
	s.new_game(6161)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, "town", true)
	var L := Loop.new(s)
	L.run(30)
	L.join()
	L.run(60)
	t.check(L.cl.sim != null, "the client got the world")
	if L.cl.sim == null:
		L.dispose()
		return
	var hs = L.host.sim
	var cs = L.cl.sim
	var he = hs.players[0].colony.econ
	t.check(he != null and he.chartered(), "the host's town is chartered")
	if he == null:
		L.dispose()
		return
	t.check(cs.players[1].colony.econ == null, "the guest's new colony has no charter")
	t.check(Commands.scope_of("econ_set_freight_cap") == Commands.scope_of("econ_freight_privatize"),
		"the freight commands share one scope")
	var cap := 123456
	hs.enqueue(CE.set_freight_cap(hs.tick, cap))
	hs.enqueue(CE.freight_cover(hs.tick, true))
	hs.enqueue(CE.freight_privatize(hs.tick, 999))      # no such line: refused the same way on both machines
	cs.enqueue(CE.set_freight_cap(cs.tick, 7))          # the guest's own (unchartered) colony: refused, never the host's
	cs.enqueue(CE.freight_nationalize(cs.tick, 0))
	t.check(he.freight.cap != cap, "queued, not applied at once")
	L.run(Lockstep.INPUT_DELAY + 20)
	L.settle()
	for pair in [["host", hs], ["client", cs]]:
		var e2 = pair[1].players[0].colony.econ
		t.check(e2 != null and e2.freight.cap == cap and e2.freight.cover, "%s: the host's cap and cover applied" % pair[0])
		t.check(e2 != null and e2.freight.cap != 7, "%s: the guest's command never touched the host's town" % pair[0])
		t.check(pair[1].players[1].colony.econ == null, "%s: the guest still has no charter" % pair[0])
	t.check(L.cl.turn == L.host.turn, "same turn: %d vs %d" % [L.cl.turn, L.host.turn])
	t.check(L.desyncs.is_empty() and Lockstep.state_hash(cs) == Lockstep.state_hash(hs), "equal state hashes, no desync: %s" % [L.desyncs])
	var copy = Sim.new()
	var err := SaveSystem.from_json(SaveSystem.to_json(hs, L.host.settings_version), copy)
	t.check(err == "" and copy.players[0].colony.econ.freight.cap == cap, "the cap is in the save: '%s'" % err)
	L.dispose()
