extends RefCounted
## v023-simfix: (1) online, the lockstep stamps "by" = the sender's pid on every player command (net/lockstep.gd
## _run_bundle) and econ read it as an official's ROLE: a player's lever change was refused, or logged as an
## official's decision. Sandbox.econ_command now drops it at the econ boundary. (2) a migrant group by ship keeps its
## children and elders (the same ages the walking group gets). (3) a plane letter's fuel goes on transport.burned, so
## the fuel books (stock + buffers + holds + lost + burned) add up.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Families = preload("res://sim/families.gd")
const Letters = preload("res://sim/letters.gd")
const LT = preload("res://tests/test_letters_transport.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const Lines = preload("res://sim/transport/lines.gd")

const GOVERNOR := 0
const FINANCE := 1

# --- (1) econ "by" over lockstep ----------------------------------------------------------------------

## A command as the lockstep delivers it: through JSON (ints come back as floats), stamped "by" = the sender's pid.
static func _wire(c: Dictionary, by: int) -> Dictionary:
	var back = JSON.parse_string(JSON.stringify(c))
	back["by"] = by
	return back

static func _econ(s):
	return s.players[1].colony.econ

## Both peers get the same commands (fresh copies), both step once.
static func _both(a, b, cmds: Array) -> void:
	for c in cmds:
		a.enqueue_net(c.duplicate(true))
		b.enqueue_net(c.duplicate(true))
	a.step()
	b.step()

static func _kinds(e, seq0: int, kind: int) -> Array:
	var out: Array = []
	for n in e.news.since(seq0):
		if int(n.kind) == kind:
			out.append(n)
	return out

## RATE_CHANGE records (subject 0, cause, delta, a = old, b = new) that set the rate to bp.
static func _rate_to(e, seq0: int, bp: int) -> Array:
	var out: Array = []
	for n in _kinds(e, seq0, DE.NewsKind.RATE_CHANGE):
		if int(n.b) == bp:
			out.append(n)
	return out

## TAX_CHANGE records (subject = tax index, cause, a = new bp, b = class, -1 = not a class rate) for which/cls/bp.
static func _tax_to(e, seq0: int, which: String, cls: int, bp: int) -> Array:
	var out: Array = []
	for n in _kinds(e, seq0, DE.NewsKind.TAX_CHANGE):
		if int(n.subject) == DE.TAX_WHICH.find(which) and int(n.b) == cls and int(n.a) == bp:
			out.append(n)
	return out

## OFFICIAL_DECISION records for command type ty.
static func _decisions(e, seq0: int, ty: String) -> Array:
	var out: Array = []
	for n in _kinds(e, seq0, DE.NewsKind.OFFICIAL_DECISION):
		if int(n.a) == CE.TYPES.find(ty):
			out.append(n)
	return out

static func _cand(e, role: int) -> int:
	var list: Array = e.officials.candidates(role)
	return int(list[0].cand) if not list.is_empty() else -1

func test_simfix_econ_by_two_peers(t) -> void:
	var a = LT._duo(t, 6330)
	var b = LT._duo(t, 6330)
	if a == null or b == null:
		return
	_both(a, b, [Commands.cheat(a.tick, "charter", [], 1)])
	var ea = _econ(a)
	var eb = _econ(b)
	t.check(ea != null and eb != null and ea.chartered() and eb.chartered(), "player 1's town is chartered on both peers")
	if ea == null or eb == null:
		return
	t.check(a.state_hash() == b.state_hash(), "same hash after the charter")

	# A lever nobody runs (no finance minister yet): the player's change, cause PLAYER, no official decision.
	var seq: int = ea.news.next_seq
	_both(a, b, [_wire(CE.set_tax(a.tick, "income", 0, 1700), 1)])
	for e in [ea, eb]:
		var tx := _tax_to(e, seq, "income", 0, 1700)
		t.check(tx.size() == 1 and int(tx[0].cause) == DE.Cause.PLAYER,
			"unrun lever: the tax went to 17%% as the player's (%s)" % str(tx))
		t.check(_kinds(e, seq, DE.NewsKind.OFFICIAL_DECISION).is_empty(), "unrun lever: no official's decision in the news")
		t.check(e.refusals.is_empty(), "unrun lever: nothing refused")
	t.check(a.state_hash() == b.state_hash(), "unrun lever: same hash on both peers")

	# Hire a governor (role 0) and a finance minister (role 1): pid 1 is not role 0, and pid 1 IS role 1, the two
	# ways the old stamp went wrong (refused; taken as the finance minister's own decision).
	var cg := _cand(ea, GOVERNOR)
	t.check(cg >= 0 and cg == _cand(eb, GOVERNOR), "a governor candidate, the same on both peers")
	_both(a, b, [_wire(CE.hire_official(a.tick, "governor", cg), 1)])
	var cf := _cand(ea, FINANCE)
	t.check(cf >= 0 and cf == _cand(eb, FINANCE), "a finance candidate, the same on both peers")
	_both(a, b, [_wire(CE.hire_official(a.tick, "finance", cf), 1)])
	t.check(ea.officials.filled(GOVERNOR) and ea.officials.filled(FINANCE), "both officials hired")
	t.check(a.state_hash() == b.state_hash(), "same hash after the hires")

	# The governor's lever, set by player 1: goes through, cause PLAYER, the overrule remembered.
	var r0: int = int(ea.bank.rate)
	var r1: int = r0 + 50 if r0 + 50 <= DE.RATE_MAX_BP else r0 - 50
	seq = ea.news.next_seq
	_both(a, b, [_wire(CE.set_rate(a.tick, r1), 1)])
	for e in [ea, eb]:
		t.check(e.refusals.is_empty(), "governor's lever: not refused (%s)" % str(e.refusals))
		t.check(int(e.bank.rate) == r1, "governor's lever: rate %d -> %d (got %d)" % [r0, r1, int(e.bank.rate)])
		var rc := _rate_to(e, seq, r1)
		t.check(rc.size() == 1 and int(rc[0].cause) == DE.Cause.PLAYER, "governor's lever: cause PLAYER (%s)" % str(rc))
		t.check(_decisions(e, seq, "econ_set_rate").is_empty(), "governor's lever: no official's decision")
		t.check(_kinds(e, seq, DE.NewsKind.OFFICIAL_OVERRULED).size() == 1, "governor's lever: the overrule is in the news")
		t.check(e.officials.filled(GOVERNOR) and (e.officials.ovr[GOVERNOR] as Array).size() == 1
			and e.officials.is_held(GOVERNOR, "rate"), "governor's lever: the governor stays and remembers one overrule")
	t.check(a.state_hash() == b.state_hash(), "governor's lever: same hash on both peers")

	# The finance minister's lever, set by player 1 (pid 1 == role 1): still the player's, an overrule.
	seq = ea.news.next_seq
	_both(a, b, [_wire(CE.set_tax(a.tick, "income", 0, 1900), 1)])
	for e in [ea, eb]:
		t.check(e.refusals.is_empty(), "finance lever: not refused")
		var tx := _tax_to(e, seq, "income", 0, 1900)
		t.check(tx.size() == 1 and int(tx[0].cause) == DE.Cause.PLAYER,
			"finance lever: cause PLAYER (%s)" % str(tx))
		t.check(_decisions(e, seq, "econ_set_tax").is_empty(), "finance lever: not the minister's decision")
		t.check((e.officials.ovr[FINANCE] as Array).size() == 1 and e.officials.is_held(FINANCE, "tax:income:0"),
			"finance lever: the minister remembers one overrule, the setting is the player's")
	t.check(a.state_hash() == b.state_hash(), "finance lever: same hash on both peers")

	# An official's own decision (econ.apply_official) still logs as before.
	seq = ea.news.next_seq
	for e in [ea, eb]:
		var why: String = e.apply_official(FINANCE, CE.set_tax(0, "sales", 0, 1234))
		t.check(why == "", "the minister's own decision goes through ('%s')" % why)
		var od := _decisions(e, seq, "econ_set_tax")
		t.check(od.size() == 1 and int(od[0].subject) == FINANCE and int(od[0].cause) == DE.Cause.OFFICIAL,
			"OFFICIAL_DECISION by the finance minister (%s)" % str(od))
		var tx := _tax_to(e, seq, "sales", -1, 1234)   # only income has per-class rates: others log class -1
		t.check(tx.size() == 1 and int(tx[0].cause) == DE.Cause.OFFICIAL, "its tax change says OFFICIAL (%s)" % str(tx))
		t.check((e.officials.ovr[FINANCE] as Array).size() == 1, "no new overrule from the minister's own decision")
	a.step()
	b.step()
	t.check(a.state_hash() == b.state_hash(), "same hash after the minister's decision")

## Single player: a command with no "by" and the same command stamped by = 0 (what player 0 sends online) land the
## same: same news, same overrules, same hash (before, by = 0 read as the governor's own decision).
func test_simfix_econ_by_single_player_same(t) -> void:
	var sims: Array = []
	for k in 2:
		var s = Sim.new()
		s.new_game(6331)
		s.enqueue(Commands.cheat(s.tick, "charter"))
		s.step()
		var e = s.players[0].colony.econ
		t.check(e != null and e.chartered(), "run %d: chartered" % k)
		if e == null:
			return
		_send_sp(s, k, [CE.hire_official(s.tick, "governor", _cand(e, GOVERNOR))])
		s.step()
		var r1: int = int(e.bank.rate) + 50 if int(e.bank.rate) + 50 <= DE.RATE_MAX_BP else int(e.bank.rate) - 50
		_send_sp(s, k, [CE.set_rate(s.tick, r1), CE.set_tax(s.tick, "income", 0, 1600)])
		s.step()
		for i in 20:
			s.step()
		t.check(e.refusals.is_empty(), "run %d: nothing refused" % k)
		t.check((e.officials.ovr[GOVERNOR] as Array).size() == 1 and e.officials.is_held(GOVERNOR, "rate"),
			"run %d: the governor remembers the player's overrule" % k)
		var rc := _rate_to(e, 0, r1)
		t.check(rc.size() == 1 and int(rc[0].cause) == DE.Cause.PLAYER, "run %d: the rate change is the player's (%s)"
			% [k, str(rc)])
		sims.append(s)
	t.check(sims[0].state_hash() == sims[1].state_hash(), "no 'by' and by = 0: the same hash")

## Run 0: single player (sim.enqueue, no "by"). Run 1: the same command stamped by = 0, as player 0's online.
static func _send_sp(s, k: int, cmds: Array) -> void:
	for c in cmds:
		if k == 0:
			s.enqueue(c)
		else:
			s.enqueue_net(_stamp(c, 0))

static func _stamp(c: Dictionary, by: int) -> Dictionary:
	var d := c.duplicate(true)
	d["by"] = by
	return d

# --- (2) migrants by ship keep their ages -------------------------------------------------------------

## New agents after `top` (id order): [id, ls, born].
static func _newcomers(c, top: int) -> Array:
	var out: Array = []
	for ag in c.agents:
		if int(ag.id) > top:
			out.append([int(ag.id), int(ag.get("ls", 0)), int(ag.get("born", 0))])
	out.sort()
	return out

static func _top(c) -> int:
	var top := 0
	for ag in c.agents:
		top = maxi(top, int(ag.id))
	return top

## Beds for the walking group (accept_migrants' room rule), the same four shelters in every arena.
static func _beds(t, c, h: Vector2i) -> void:
	for x in [h.x + 17, h.x + 20, h.x + 23, h.x + 26]:
		var id: int = c.place("shelter", x, h.y - 20)
		t.check(id > 0, "shelter placed: '%s'" % c.placement_error("shelter", x, h.y - 20))
		if id > 0:
			c.debug_complete(id)
	if c.cit != null:
		c.cit.idle_mode &= ~256     # cit-idle4's bed rule would turn newcomers away (tests/test_cit_idle4.gd covers it)

## The same group (1 adult, 1 child, 1 elder) at the same tick: Colony.ship_migrants and the walking group
## (Families.accept_migrants with no harbour) make the same people: same ids, life stages and birth ticks.
func test_simfix_ship_migrants_ages_match_walking(t) -> void:
	var got: Array = []
	for k in 2:
		var a := TH.arena(616262)
		var s = a[0]
		var c = a[1]
		var h: Vector2i = a[2]
		_beds(t, c, h)
		t.check(c.families != null, "families on")
		if c.families == null:
			return
		c.families.policy = "open"
		var top := _top(c)
		var n := 0
		if k == 0:
			n = c.ship_migrants(3, Vector2i(h.x + 8, h.y + 6), 1, 1)
		else:
			t.check(s.transport == null or s.transport.ports.is_empty(), "no ports: the group walks")
			n = c.families.accept_migrants({"adults": 1, "children": 1, "elders": 1})
		t.check(n == 3, "%s: 3 arrived (%d)" % ["ship" if k == 0 else "walk", n])
		got.append(_newcomers(c, top))
	var stages: Array = []
	for r in got[0]:
		stages.append(int(r[1]))
	stages.sort()
	t.check(stages == [0, Families.CHILD, Families.ELDER], "by ship: one adult, one child, one elder (%s)" % str(got[0]))
	t.check(got[0] == got[1], "ship and walking groups match: %s vs %s" % [str(got[0]), str(got[1])])

## End to end: a group with a child and an elder offered to a town with a harbour comes by ship and lands as a
## child and an elder (Families -> Transport.migrant_ship -> the arrival event -> Colony.ship_migrants).
func test_simfix_ship_migrants_end_to_end(t) -> void:
	var a := TH.arena()
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	_beds(t, c, h)
	c.tech.unlock("boatbuilding")
	c.tech.unlock("seafaring")
	var id: int = c.place("harbour", h.x + 8, h.y + 10)
	t.check(id > 0, "harbour placed: '%s'" % c.placement_error("harbour", h.x + 8, h.y + 10))
	if id <= 0 or c.families == null:
		return
	c.debug_complete(id)
	c.families.policy = "open"
	var top := _top(c)
	s.events.clear()
	var n: int = c.families.accept_migrants({"adults": 1, "children": 1, "elders": 1})
	t.check(n == 3 and TH.has_event(s.events, "coming by ship"), "3 coming by ship (%d, %s)" % [n, str(s.events)])
	t.check(_newcomers(c, top).is_empty(), "nobody walked in")
	var t0: int = c.tick
	TH.run(s, DT.ARRIVE_TICKS + 10)
	var got := _newcomers(c, top)
	t.check(got.size() == 3 and TH.has_event(s.events, "3 people arrived by ship."), "3 stepped off (%s)" % str(got))
	if got.size() != 3:
		return
	# The landing tick is the tick the arrival was due: find the t where Families.migrant_age gives both their ages.
	var hit := -1
	for tt in range(t0, c.tick + 1):
		var ok := true
		for r in got:
			if int(r[1]) == 0:
				continue
			var d := {"id": r[0], "ls": 0, "born": 0}
			c.families.migrant_age(d, int(r[1]), tt)
			ok = ok and int(d.born) == int(r[2])
		if ok:
			hit = tt
			break
	var stages: Array = []
	for r in got:
		stages.append(int(r[1]))
	stages.sort()
	t.check(stages == [0, Families.CHILD, Families.ELDER], "one adult, one child, one elder (%s)" % str(got))
	t.check(hit >= 0, "their ages are the walking group's rule (Families.migrant_age at the landing tick)")

## Saved arrival: a ship group with ages survives save/load with the same hash (old arrivals without nc/ne load as
## before: adults only).
func test_simfix_ship_migrants_arrival_saves(t) -> void:
	var a := TH.arena()
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	c.tech.unlock("boatbuilding")
	c.tech.unlock("seafaring")
	var id: int = c.place("harbour", h.x + 8, h.y + 10)
	if id <= 0:
		t.check(false, "harbour placed")
		return
	c.debug_complete(id)
	t.check(s.transport.migrant_ship(s, 0, 3, 1, 1), "a ship group with a child and an elder")
	var dd: Dictionary = s.to_dict()
	var l = Sim.new()
	l.from_dict(JSON.parse_string(JSON.stringify(dd)))
	t.check(l.state_hash() == s.state_hash(), "same hash after load")
	if s.transport.water is Lines.LegWater:   # as tests/test_transport_hooks.gd: the test water is not saved
		l.transport.water = Lines.LegWater.new()
	TH.run(s, DT.ARRIVE_TICKS + 10)
	TH.run(l, DT.ARRIVE_TICKS + 10)
	t.check(l.state_hash() == s.state_hash(), "same hash after the landing")

# --- (3) plane letter fuel on the books ---------------------------------------------------------------

## Every fuel unit the books know: both players' stock, port buffers, vessel holds, lost, burned.
static func _fuel(s) -> int:
	var f := Defs.Res.FUEL
	var n := 0
	for pl in s.players:
		n += int(pl.colony.stock[f])
	var tr = s.transport
	for id in tr.ports:
		n += int(tr.ports[id].buf[f])
	for id in tr.vessels:
		n += int(tr.vessels[id].hold[f])
	return n + int(tr.lost[f]) + int(tr.burned)

func test_simfix_plane_letter_fuel_conserved(t) -> void:
	var s = LT._duo(t, 6340)
	if s == null:
		return
	LT._ports(s, [DT.P_AIRPORT], [])
	var b0: Vector2i = LT._berth(s, 0)
	var b1 := Vector2i(posmod(b0.x + 41, Defs.WORLD_W), b0.y)
	s.transport.add_port(s, 1, DT.P_AIRPORT, 0, b1, b1)
	LT._give(s, 0, Defs.Res.WOOL, 50)
	var c0 = s.players[0].colony
	var before := _fuel(s)
	var burned0: int = int(s.transport.burned)
	var fuel0: int = int(c0.stock[Defs.Res.FUEL])
	var want: int = Letters.plane_fuel([b0, b1])
	t.check(want > 0, "the flight costs fuel (%d)" % want)
	LT._ev0(s)
	LT._send(s, 0, 1, DT.M_PLANE, "by plane", "wool", 10)
	t.check(s.letters.couriers.size() == 1 and int(s.letters.couriers[0].get("mode", 0)) == DT.M_PLANE,
		"the plane letter went (%s)" % str(LT._events_for(s, 0)))
	t.check(int(c0.stock[Defs.Res.FUEL]) == fuel0 - want, "%d fuel out of stock (%d -> %d)" % [want, fuel0,
		int(c0.stock[Defs.Res.FUEL])])
	t.check(int(s.transport.burned) == burned0 + want, "...and onto transport.burned (%d -> %d)" % [burned0,
		int(s.transport.burned)])
	t.check(_fuel(s) == before, "fuel conserved at send (%d vs %d)" % [_fuel(s), before])
	LT._advance(s, s.tick + 4000)
	t.check(String(s.letters.letters[0].state) == "delivered", "delivered (%s)" % s.letters.letters[0].state)
	t.check(_fuel(s) == before, "fuel conserved after the round trip (%d vs %d)" % [_fuel(s), before])
