extends RefCounted
## Freight round 4 (lane v023-freight4), Job A: freight crews are real jobs. In a chartered town with citizens a linked
## barge / cargo ship / cargo plane needs DT.freight_crew(kind) hired heads (1 / 3 / 2) before it sails; short of crew
## it waits at its berth and says so ("Waiting for crew: 0 of 1"), and its load counts as unmet freight at the home
## port. The line owner pays the hired heads' wages at the day close (town line: the town budget; company line: the
## company). Citizens-off worlds pay the old abstract crew; unchartered worlds are untouched (same JSON, same hash).
## Here the citizens host is a fake with the same fr_crew / fr_crew_count contract as sim/citizens/host_colony.gd.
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

## The citizens host's freight-crew contract: a pool of free adults; fr_crew(vid, need, bid) keeps up to need heads
## on vessel vid (releasing extras, hiring from the pool) and returns the count; need 0 releases them all.
class CrewHost extends RefCounted:
	var free := 0
	var hired := {}
	func fr_crew(vid: int, need: int, _bid: int) -> int:
		var h: int = int(hired.get(vid, 0))
		if h > need:
			free += h - need
			h = need
		var take: int = mini(need - h, free)
		h += take
		free -= take
		if h == 0:
			hired.erase(vid)
		else:
			hired[vid] = h
		return h
	func fr_crew_count(vid: int) -> int:
		return int(hired.get(vid, 0))

class CrewColony extends "res://tests/test_transport.gd".FakeColony:
	var econ = null
	var cit_host = null

## The one thing a payment asks the citizens: the town's own share. No family owns anything here: all of the stock.
class Cit extends RefCounted:
	var col: WeakRef
	func public_stock(r: int) -> int:
		return int(col.get_ref().stock[r])

## The test_transport river world, pid 0's colony = a CrewColony (citizens on when cit, chartered when charter).
## Returns [s, tr, a, b, e, host, crew] (e / host null without a charter, crew null without citizens).
func _world(charter: bool, cit: bool, free: int = 0) -> Array:
	var w: Array = TT._river()
	var s = w[0]
	var old = s.players[0].colony
	var c := CrewColony.new()
	c.stock = (old.stock as Array).duplicate()
	c.stock[Defs.Res.FUEL] = 1000
	s.players[0].colony = c
	var crew = null
	if cit:
		crew = CrewHost.new()
		crew.free = free
		c.cit = Cit.new()
		c.cit.col = weakref(c)
		c.cit_host = crew
	var e = null
	var host = null
	if charter:
		host = Host.new(11, 2000)
		e = Econ.new()
		e.debug_checks = true
		e.charter(host.colony.econ_charter_input(), 0)
		c.econ = e
	return [s, w[1], w[2], w[3], e, host, crew]

func _count(e, st: int) -> int:
	var n := 0
	var b: PackedInt64Array = e.freight.bk
	for i in range(0, b.size(), FR.BK):
		if b[i + 6] == st:
			n += 1
	return n

func _ok(t, e, what: String) -> void:
	var bad: Array = e.check_invariants()
	t.check(bad.is_empty(), "%s: econ invariants hold: %s" % [what, bad])
	var fb: Array = e.freight.check()
	t.check(fb.is_empty(), "%s: freight escrow = open bookings: %s" % [what, fb])

## One loaded barge line A -> B in world w; returns the vessel.
func _line(w: Array) -> Dictionary:
	var s = w[0]
	var tr = w[1]
	tr.apply_line(s, 0, TT._barge_cmd(w[2], w[3]))
	tr.buffer_add(s, w[2], Defs.Res.LOGS, 120)
	return tr.vessels_of(0)[0]

# ---------------------------------------------------------------------------------------------------- wait, hire, sail

func test_constants(t) -> void:
	t.check(DT.CREW_BARGE == 1 and DT.CREW_SHIP == 3 and DT.CREW_PLANE == 2, "crew per vessel: barge 1, ship 3, plane 2")
	t.check(DT.freight_crew(DT.V_BARGE) == 1 and DT.freight_crew(DT.V_SHIP) == 3 and DT.freight_crew(DT.V_CARGO_PLANE) == 2,
		"freight_crew maps the three freight kinds")
	t.check(Lines.crew_text(1, 3) == "Waiting for crew: 1 of 3", "plain words: '%s'" % Lines.crew_text(1, 3))

func test_unstaffed_barge_waits_then_sails_when_hired(t) -> void:
	var w := _world(true, true, 0)
	var s = w[0]
	var tr = w[1]
	var a: int = w[2]
	var e = w[4]
	var crew = w[6]
	var v := _line(w)
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	TT._run_to(s, tr, 361)
	t.check(int(v.st) == Vessel.ST_SLEEPING and int(v.at) == a, "short of crew: stays at its berth")
	t.check(int(v.wait) == Lines.R_NO_CREW and int(v.t1) == 361 + DT.RETRY, "waits for crew, retries at %d" % (361 + DT.RETRY))
	t.check(v.has("fl") and e.freight.crew_of(int(v.fl)) == 0, "linked; the line has 0 hired heads")
	t.check(_count(e, FR.BK_SIGNED) + _count(e, FR.BK_LOADED) == 0 and e.ledger.bal(DE.ACC_GOV) == gov0,
		"nothing booked or paid")
	t.check(int(tr.burned) == 0 and int(v.hold[Defs.Res.LOGS]) == 120, "nothing burned; cargo still aboard")
	t.check(int(e.freight.pu_today.get(a, 0)) == Vessel.slots_for(120), "its load is unmet freight at the home port: %s"
		% [e.freight.pu_today])
	t.check(int(v.get("uw", -1)) == 361 / Defs.DAY_TICKS, "counted once today (uw = the day)")
	var txt := "Waiting for crew: 0 of 1"
	t.check(tr.wait_text(s, v) == txt, "the lines panel text: '%s'" % tr.wait_text(s, v))
	var hv: PackedStringArray = VL.hover_lines(s, tr, v, 0, s.tick, false)
	t.check(hv.has(txt), "the vessel card says it honestly: %s" % [hv])
	var rows: Array = tr.crew_rows(s, 0)
	t.check(rows.size() == 1 and int(rows[0].have) == 0 and int(rows[0].need) == 1 and int(rows[0].port) == a,
		"one crew job on the jobs board at the home port: %s" % [rows])
	TT._run_to(s, tr, 361 + DT.RETRY)
	t.check(int(e.freight.pu_today.get(a, 0)) == Vessel.slots_for(120), "the retry the same day does not count it twice")
	crew.free = 1
	TT._run_to(s, tr, 361 + 2 * DT.RETRY + 1)
	t.check(int(v.st) == Vessel.ST_SAILING and int(v.wait) == 0, "a hand hired: sails at the retry")
	t.check(e.freight.crew_of(int(v.fl)) == 1 and crew.fr_crew_count(int(v.id)) == 1, "the line has its 1 head")
	t.check(Vessel.manifest_bookings(v).size() == 1, "booked as it sails")
	t.check(tr.wait_text(s, v) == "", "no wait text once it sails")
	var hv2: PackedStringArray = VL.hover_lines(s, tr, v, 0, s.tick, false)
	t.check(not hv2.has(txt), "the card drops the crew line once it sails")
	_ok(t, e, "crew")

func test_retired_vessel_releases_its_crew(t) -> void:
	var w := _world(true, true, 1)
	var s = w[0]
	var tr = w[1]
	var crew = w[6]
	var v := _line(w)
	TT._run_to(s, tr, 361)
	t.check(int(v.st) == Vessel.ST_SAILING and crew.fr_crew_count(int(v.id)) == 1 and crew.free == 0, "hired and sailing")
	tr._fr_retire(s, v)
	t.check(crew.fr_crew_count(int(v.id)) == 0 and crew.free == 1, "retiring the vessel lets its crew go")

# ---------------------------------------------------------------------------------------------------- who pays

## Town line: the town budget pays the hired heads (0 while nobody is hired), not the abstract crew.
func test_town_line_pays_hired_heads(t) -> void:
	var w := _world(true, true, 0)
	var s = w[0]
	var tr = w[1]
	var e = w[4]
	var v := _line(w)
	TT._run_to(s, tr, 361)
	var ln := int(v.fl)
	var w0: int = e.labor.wage(0)
	t.check(w0 > 0, "a positive wage: %d" % w0)
	var g0: int = e.ledger.bal(DE.ACC_GOV)
	e.freight.day_close(1)
	t.check(e.ledger.bal(DE.ACC_GOV) == g0, "nobody hired: the town pays no crew wage (%d)" % (e.ledger.bal(DE.ACC_GOV) - g0))
	e.freight.crew_set(ln, 1)
	var g1: int = e.ledger.bal(DE.ACC_GOV)
	e.freight.day_close(2)
	t.check(e.ledger.bal(DE.ACC_GOV) == g1 - w0, "one hired head: the town pays one wage (%d vs %d)"
		% [e.ledger.bal(DE.ACC_GOV) - g1, -w0])
	_ok(t, e, "town pays")

## Company line: the company pays the hired heads (a cargo ship's crew of 3 = 3 wages).
func test_company_line_pays_hired_heads(t) -> void:
	var w := _world(true, true, 0)
	var s = w[0]
	var tr = w[1]
	var e = w[4]
	var host = w[5]
	var v := _line(w)
	TT._run_to(s, tr, 361)
	var ln := int(v.fl)
	t.check(e.apply_command(CE.freight_privatize(0, ln), host) == "", "the town sells the line to a family company")
	var co: int = e.freight.ln_co[ln]
	t.check(co >= 0, "a company runs it")
	var w0: int = e.labor.wage(0)
	var c0: int = e.freight.co_cost[co]
	e.freight.crew_set(ln, 0)
	e.freight.day_close(1)
	t.check(e.freight.co_cost[co] == c0, "nobody hired, no legs: the company's day costs nothing (%d)" % (e.freight.co_cost[co] - c0))
	e.freight.crew_set(ln, 1)
	var c1: int = e.freight.co_cost[co]
	var g1: int = e.ledger.bal(DE.ACC_GOV)
	e.freight.day_close(2)
	t.check(e.freight.co_cost[co] == c1 + w0, "one hired head: the company pays one wage (%d vs %d)"
		% [e.freight.co_cost[co] - c1, w0])
	t.check(e.ledger.bal(DE.ACC_GOV) >= g1, "not the town: the town budget pays no crew wage for a company line")
	_ok(t, e, "company pays")

# ---------------------------------------------------------------------------------------------------- unchanged worlds

## Citizens off: the vessel sails with no hire and the line pays the abstract DE.FV_CREW, nothing new saved.
func test_citizens_off_keeps_abstract_crew(t) -> void:
	var w := _world(true, false)
	var s = w[0]
	var tr = w[1]
	var e = w[4]
	var v := _line(w)
	TT._run_to(s, tr, 361)
	t.check(int(v.st) == Vessel.ST_SAILING, "sails at 361 as before")
	var ln := int(v.fl)
	t.check(e.freight.crew_of(ln) == -1, "no hired-crew count: the abstract crew")
	t.check(not JSON.stringify(e.freight.to_dict()).contains("\"hand\""), "no hand key saved")
	t.check(not v.has("uw") and tr.crew_rows(s, 0).is_empty(), "no unmet mark, no crew jobs")
	var g0: int = e.ledger.bal(DE.ACC_GOV)
	e.freight.day_close(1)
	t.check(e.ledger.bal(DE.ACC_GOV) == g0 - int(DE.FV_CREW[e.freight.ln_kind[ln]]) * e.labor.wage(0),
		"the town pays the abstract crew as before (%d)" % (e.ledger.bal(DE.ACC_GOV) - g0))

## Unchartered: a citizens town with no charter runs exactly as the plain fakes (same JSON, same canonical).
func test_unchartered_world_identical(t) -> void:
	var outs: Array = []
	for mode in 3:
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
			var w1 := _world(false, mode == 2, 0)
			s = w1[0]
			tr = w1[1]
			a = w1[2]
			b = w1[3]
			s.players[0].colony.stock[Defs.Res.FUEL] = 0
		tr.apply_line(s, 0, TT._barge_cmd(a, b))
		tr.buffer_add(s, a, Defs.Res.LOGS, 120)
		TT._run_to(s, tr, 4000)
		var js := TT._js(tr)
		t.check(not js.contains("\"fl\"") and not js.contains("\"uw\""), "mode %d: never linked, never waits for crew" % mode)
		outs.append([js, str(tr.canonical()), int(tr.buffer_of(b)[Defs.Res.LOGS])])
	t.check(outs[0][0] == outs[1][0] and outs[0][0] == outs[2][0], "same save JSON")
	t.check(outs[0][1] == outs[1][1] and outs[0][1] == outs[2][1], "same canonical (hash) state")
	t.check(int(outs[2][2]) == 120, "delivered with no crew hire")

# ---------------------------------------------------------------------------------------------------- saves, unmet run, determinism

func test_save_load_mid_wait(t) -> void:
	var w := _world(true, true, 0)
	var s = w[0]
	var tr = w[1]
	var a: int = w[2]
	var e = w[4]
	var crew = w[6]
	var v := _line(w)
	TT._run_to(s, tr, 400)
	var t2 = TT._reload(tr)
	t.check(TT._js(t2) == TT._js(tr), "transport JSON round trip equal")
	t.check(str(t2.canonical()) == str(tr.canonical()), "canonical equal after load")
	var v2: Dictionary = t2.vessels_of(0)[0]
	t.check(int(v2.wait) == Lines.R_NO_CREW and int(v2.get("uw", -9)) == int(v.uw), "the crew wait + unmet mark survive")
	var c1 := str(tr.canonical())
	var uw = v.uw
	v.erase("uw")
	t.check(str(tr.canonical()) != c1, "the unmet mark is part of the hash")
	v["uw"] = uw
	var fd: Dictionary = e.freight.to_dict()
	t.check(fd.has("hand") and fd.has("pu"), "freight saves the crew count and the unmet tally: %s" % [fd.keys()])
	var f2 = FR.new()
	f2.from_dict(JSON.parse_string(JSON.stringify(fd)))
	t.check(JSON.stringify(f2.to_dict()) == JSON.stringify(fd), "freight JSON round trip equal")
	t.check(f2.crew_of(int(v.fl)) == 0 and int(f2.pu_today.get(a, 0)) == Vessel.slots_for(120), "values survive")
	crew.free = 1
	TT._run_to(s, tr, 361 + 2 * DT.RETRY + 1)
	t.check(int(v.st) == Vessel.ST_SAILING, "and sails once hired after the load")

## The run of day closes in a row with unmet freight at a port (Job B's trigger), and its end.
func test_unmet_run_counts_days_in_a_row(t) -> void:
	var w := _world(true, true, 0)
	var s = w[0]
	var tr = w[1]
	var a: int = w[2]
	var e = w[4]
	var crew = w[6]
	_line(w)
	for d in 3:
		TT._run_to(s, tr, (d + 1) * Defs.DAY_TICKS - 1)
		e.freight.day_close(d + 1)
		t.check(e.freight.unmet_run(a) == d + 1, "day %d: run %d" % [d + 1, e.freight.unmet_run(a)])
	crew.free = 1
	TT._run_to(s, tr, 4 * Defs.DAY_TICKS - 1)
	e.freight.day_close(4)
	t.check(e.freight.unmet_run(a) == 0 and not JSON.stringify(e.freight.to_dict()).contains("\"ps\""),
		"crew hired: the run ends and nothing is saved for it")

func test_same_seed_same_hash(t) -> void:
	var outs: Array = []
	for i in 2:
		var w := _world(true, true, 0)
		var s = w[0]
		var tr = w[1]
		var e = w[4]
		var crew = w[6]
		_line(w)
		TT._run_to(s, tr, 1000)
		crew.free = 1
		TT._run_to(s, tr, 2500)
		e.freight.day_close(1)
		outs.append([str(tr.canonical()), JSON.stringify(e.freight.to_dict())])
	t.check(outs[0][0] == outs[1][0], "same transport canonical")
	t.check(outs[0][1] == outs[1][1], "same freight state")
