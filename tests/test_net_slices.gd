extends RefCounted
## rel-fix-net 5: the live checkpoints cover deals, agreements with civs and pacts. The slice list is the same on every
## machine with none or many of them, a difference in one is found and named, and the reload repairs it.

const Lockstep = preload("res://net/lockstep.gd")
const Deals = preload("res://sim/deals.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Rel = preload("res://sim/army/relations.gd")
const TLS = preload("res://tests/test_lockstep.gd")
const NEW := ["w:deals", "w:diplo", "w:relations"]

## n answered deals between colonies 0 and 1 (kept in the list of both).
static func _deals(s, n: int) -> void:
	var ds: Array = []
	for i in n:
		ds.append({"id": i + 1, "state": "done", "made": 5, "at": 9, "until": 9, "letter": 0, "prev": 0, "next": 0,
			"mode": 0, "route": "", "pts": [], "parties": [
				{"pid": 0, "res": 0, "n": 10, "map": false, "goods": "none", "letter": 0, "got": 10},
				{"pid": 1, "res": 1, "n": 10, "map": false, "goods": "none", "letter": 0, "got": 10}]})
	s.deals = Deals.new()
	s.deals.from_dict({"next_id": n + 1, "deals": ds})

## n closed papers between a civ and colony 0.
static func _papers(s, n: int) -> void:
	var cid := int(s.civs.civ_ids()[0])
	var ps: Array = []
	for i in n:
		ps.append({"id": i + 1, "civ": cid, "pid": 0, "state": "declined", "by": 0, "made": 5, "at": 9, "until": 9,
			"start": 0, "days": 0, "renew": 0, "round": 0, "why": "", "soon": 0, "prev": 0, "next": 0, "terms": [[0, 0, 0, 0]]})
	s.diplo = Diplo.new()
	s.diplo.from_dict(s, {"next_id": n + 1, "opened": 1, "papers": ps, "rows": []})

static func _hashes(s) -> Array:
	return NEW.map(func(k): return Lockstep.slice_hash(s, k))

func test_net_slices_same_list(t) -> void:
	var L := TLS.Loop.new(99)
	L.join()
	L.run(20)
	var a = L.host.sim
	var b = L.cl.sim
	t.check(b != null, "the client is in")
	if b == null:
		L.dispose()
		return
	var names: Array = Lockstep.slice_names(a)
	t.check(NEW.all(func(k): return names.has(k)) and Lockstep.slice_names(b) == names, "the three are in both lists")
	t.check(_hashes(a) == [0, 0, 0] and _hashes(b) == [0, 0, 0], "nothing agreed yet: %s %s" % [_hashes(a), _hashes(b)])
	b.deals = Deals.new()            # an empty table made by a refused first command is the same as none
	b.diplo = Diplo.new()
	t.check(_hashes(b) == [0, 0, 0], "empty = none: %s" % [_hashes(b)])
	_deals(b, 6)
	_papers(b, 4)
	b.relations.set_pvp(true, -1, b.tick)
	var got: Dictionary = b.relations.pact(0, 1, "offer", Rel.PACT_PEACE, b.tick)
	t.check(not got.has("err"), "peace offered: %s" % [got])
	t.check(not _hashes(b).has(0), "all three show: %s" % [_hashes(b)])
	t.check(Lockstep.slice_names(b) == names, "the list is the same with deals, papers and a pact")
	var same := true
	for u in names.size() * 2:
		same = same and Lockstep.slice_pick(a, u) == names[u % names.size()] and Lockstep.slice_pick(b, u) == names[u % names.size()]
	t.check(same, "and each turn takes the same slice on both")
	# What it costs, all three with full lists (20 deals and 12 papers are kept per player).
	_deals(b, 20)
	_papers(b, 12)
	var us := []
	for k in NEW:
		var t0 := Time.get_ticks_usec()
		for i in 200:
			Lockstep.slice_hash(b, k)
		us.append((Time.get_ticks_usec() - t0) / 200.0)
	print("NET SLICES us per hash: deals %.1f, diplo %.1f, relations %.1f; %d slices, so %.2f us a turn on average" % [us[0], us[1],
		us[2], names.size(), (us[0] + us[1] + us[2]) / names.size()])
	L.dispose()

func test_net_slices_found_and_repaired(t) -> void:
	var L := TLS.Loop.new(99)
	L.join()
	L.run(20)
	if L.cl.sim == null:
		t.check(false, "the client is in")
		L.dispose()
		return
	var now: int = L.host.sim.tick       # one tick for both: the client may be a turn behind
	for s in [L.host.sim, L.cl.sim]:
		_deals(s, 3)
		_papers(s, 2)
		s.relations.set_pvp(true, -1, now)
		s.relations.pact(0, 1, "offer", Rel.PACT_PEACE, now)
		s.relations.pact(1, 0, "accept", Rel.PACT_PEACE, now)
		t.check(s.relations.pact_of(0, 1) == Rel.PACT_PEACE, "peace on both")
	var span: int = Lockstep.slice_names(L.host.sim).size() + Lockstep.HASH_EVERY * 2
	L.run(span)
	t.check(L.desyncs.is_empty(), "the same on both: no desync: %s" % [L.desyncs])
	var harm := {
		"w:deals": func(s): s.deals.deals[1].parties[0].got = 3,
		"w:diplo": func(s): s.diplo.papers[0].at = 4,
		"w:relations": func(s): s.relations.pact(0, 1, "break", Rel.PACT_PEACE, s.tick),
	}
	for k: String in harm:
		L.desyncs.clear()
		var n := L.reloads
		harm[k].call(L.cl.sim)
		t.check(Lockstep.slice_hash(L.cl.sim, k) != Lockstep.slice_hash(L.host.sim, k), k + ": the slice shows the difference")
		L.run(span)
		t.check(not L.desyncs.is_empty(), k + ": a checkpoint finds it")
		t.check(L.reloads == n + 1, "%s: one reload (%d)" % [k, L.reloads - n])
		t.check(Lockstep.slice_hash(L.cl.sim, k) == Lockstep.slice_hash(L.host.sim, k) and L.cl.out_of_step == "", k + ": repaired")
		L.desyncs.clear()
		L.run(span)
		t.check(L.desyncs.is_empty(), k + ": and stays the same: %s" % [L.desyncs])
	L.dispose()
