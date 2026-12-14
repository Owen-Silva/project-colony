extends RefCounted
## Lane v023-wire: migrants by ship (families.accept_migrants tries Transport.migrant_ship first) and the transport read
## helpers for the UI (Transport.port_name, Vessel.riders, a pure Vessel.cum_of).
## A colony with a harbour gets an accepted group as a queued arrival (landed later by Colony.ship_migrants, "N people
## arrived by ship."); no harbour (no transport at all, an empty transport, only a dock) and the group walks in exactly
## as before: the same state hash as a world without any transport.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Transport = preload("res://sim/transport/transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const DT = preload("res://sim/transport/defs_transport.gd")

const SEED := 6330
const GROUP := {"adults": 2, "children": 1, "reason": "war"}

static func _world():
	var s = Sim.new()
	s.new_game(SEED)
	s.families.policy = "open"
	var c = s.colony
	if c.cit != null:
		c.cit.idle_mode &= ~256
	for i in 4:   # beds for the group (open borders take housing + MIGRANT_OVERFLOW - population)
		if int(c.housing_capacity()) - int(c.population()) >= GROUP_N + 2 or _build(s, "house") == 0:
			break
	return s

const GROUP_N := 3

## A finished building of `kind` near the landing (as tests/test_cit_idle4.gd); its id, 0 = none.
static func _build(s, kind: String) -> int:
	var h: Vector2i = s.colony.home
	for r in range(4, 30):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.colony.placement_error(kind, p.x, p.y) == "":
					var id: int = s.colony.place(kind, p.x, p.y)
					if id > 0:
						s.colony.debug_complete(id)
						return id
	return 0

static func _room(s) -> String:
	var c = s.colony
	return "pop %d, housing %d, policy %s" % [c.population(), c.housing_capacity(), s.families.policy]

static func _cid(s) -> int:
	return s.civs.civ_ids()[0] if s.civs != null and not s.civs.civ_ids().is_empty() else -1

static func _group(s) -> Dictionary:
	var g := GROUP.duplicate()
	g["from"] = _cid(s)
	return g

static func _has_event(s, part: String) -> bool:
	for e in s.events + s.colony.events:   # the colony's own queue and the sim's (whichever holds it this tick)
		if String(e).contains(part):
			return true
	return false

func test_wire_transport_migrants_walk_without_harbour(t) -> void:
	var hs: Array = []
	var ns: Array = []
	var rooms: Array = []
	var walked := true
	for way in 3:   # 0: no transport, 1: an empty transport, 2: a dock but no harbour
		var s = _world()
		if way >= 1:
			s.transport = Transport.new()
		if way == 2:
			var h: Vector2i = s.colony.home
			s.transport.add_port(s, 0, DT.P_DOCK, 0, h + Vector2i(4, 0), h + Vector2i(3, 0))
		var pop0: int = s.colony.population()
		rooms.append(_room(s))
		var n: int = s.families.accept_migrants(_group(s))
		ns.append(n)
		walked = walked and n > 0 and s.colony.population() == pop0 + n and not _has_event(s, "by ship") \
			and (s.transport == null or s.transport.arrivals.is_empty())
		if way < 2:
			hs.append(s.state_hash())
	t.check(walked, "no harbour: the group walks in at once, no arrival queued (accepted %s; %s)" % [ns, rooms])
	t.check(ns[0] == 3 and ns[1] == ns[0] and ns[2] == ns[0], "all 3 accepted every way (%s)" % [ns])
	t.check(hs.size() == 2 and hs[0] == hs[1], "no transport vs an empty one: the same hash after the walk-in (%s)" % [hs])

func test_wire_transport_migrants_by_ship(t) -> void:
	var s = _world()
	s.transport = Transport.new()
	var tr = s.transport
	var h: Vector2i = s.colony.home
	var hb: int = tr.add_port(s, 0, DT.P_HARBOUR, 0, h + Vector2i(4, 6), h + Vector2i(3, 6))
	var f = s.families
	var pop0: int = s.colony.population()
	var tot0: int = int(f.migrants_total)
	var yr0: int = int(f.migrants_year)
	s.events.clear()
	s.colony.events.clear()
	s.colony.event_to.clear()
	var n: int = f.accept_migrants(_group(s))
	t.check(n == 3, "the group of 3 is accepted (%d; %s)" % [n, _room(s)])
	t.check(tr.arrivals.size() == 1 and int(tr.arrivals[0].n) == n and int(tr.arrivals[0].port) == hb
		and int(tr.arrivals[0].pid) == 0, "a ship arrival for %d is queued at the harbour (%s)" % [n, tr.arrivals])
	t.check(s.colony.population() == pop0, "nobody is in town yet (%d)" % s.colony.population())
	t.check(int(f.migrants_total) == tot0 + n and int(f.migrants_year) == yr0 + n, "counted as migrants at once")
	t.check(_has_event(s, "%d people from" % n) and _has_event(s, "coming by ship"),
		"told they come by ship: %s" % [s.events + s.colony.events])
	if tr.arrivals.size() != 1:
		return
	tr.arrivals[0].t1 = int(s.tick) + 5   # the test does not wait DT.ARRIVE_TICKS
	tr._refresh_due()
	for i in 8:
		s.step()
	t.check(tr.arrivals.is_empty() and _has_event(s, "%d people arrived by ship" % n),
		"landed: '%d people arrived by ship' (%d left queued)" % [n, tr.arrivals.size()])
	t.check(s.colony.population() == pop0 + n, "they joined the colony (population %d -> %d)" % [pop0,
		s.colony.population()])
	# Closed borders: nobody comes, by ship or on foot.
	f.policy = "closed"
	t.check(f.accept_migrants(_group(s)) == 0 and tr.arrivals.is_empty(), "closed: nobody, no ship")

func test_wire_transport_read_helpers(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.transport = Transport.new()
	var tr = s.transport
	var h: Vector2i = s.colony.home
	var d1: int = tr.add_port(s, 0, DT.P_DOCK, 0, h + Vector2i(4, 0), h + Vector2i(3, 0))
	var hb: int = tr.add_port(s, 0, DT.P_HARBOUR, 0, h + Vector2i(4, 6), h + Vector2i(3, 6))
	var d2: int = tr.add_port(s, 0, DT.P_DOCK, 0, h + Vector2i(16, 0), h + Vector2i(15, 0))
	var other: int = tr.add_port(s, 1, DT.P_DOCK, 0, h + Vector2i(40, 0), h + Vector2i(39, 0))
	var ap: int = tr.add_port(s, 0, DT.P_AIRPORT, 0, h + Vector2i(8, 8), h + Vector2i(8, 8))
	var h0: int = s.state_hash()
	var names: Array = [tr.port_name(d1), tr.port_name(hb), tr.port_name(d2), tr.port_name(other), tr.port_name(ap),
		tr.port_name(999999)]
	t.check(names == ["Dock 1", "Harbour 1", "Dock 2", "Dock 1", "Airport 1", ""],
		"port names numbered per player and kind: %s" % [names])
	t.check(s.state_hash() == h0, "port_name reads only")
	t.check(Vessel.riders({}) == 0 and Vessel.riders({"hero": 7}) == 1 and Vessel.riders({"hero": 7, "people": 3}) == 4
		and Vessel.riders({"people": 5}) == 5 and Vessel.riders({"hero": 0, "people": -2}) == 0,
		"riders: the hero counts 1, plus the people aboard")
	var v := Vessel.make(1, 0, DT.V_BARGE, 0, d1, Vector2i(10, 10), 0)
	v.pts = [Vector2i(10, 10), Vector2i(20, 10), Vector2i(20, 25)]
	var c := Vessel.cum_of(v)
	t.check(not v.has("_cum") and c.size() == 3, "cum_of is pure: no _cum cache written (%s)" % [c])
	var lt: int = Vessel.leg_ticks(v)
	t.check(v.has("_cum") and Vessel.cum_of(v) == c and lt > 0, "the sim's own reads still cache it, same values")
	Vessel.forget(v)
	t.check(not v.has("_cum") and Vessel.cum_of(v) == c, "forget drops it; cum_of gives the same again")
