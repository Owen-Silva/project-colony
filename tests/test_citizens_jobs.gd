extends RefCounted
## v0.2.1 jobs, lane J6 (soak tooling): the jobs invariant checker (tools/qa/cit_jobs_check.gd) that the cloud soak
## (tools/qa/cloud_cit_jobs.sh -> tools/cit_jobs_measure.gd) runs once a game day. A healthy jobs-on world passes;
## each broken state (negative food, a hire at a missing building, a student who is also hired, a school over its
## seats, a float in the jobs state, a landlord who does not own the house, jobs keys in a jobs-off world) is caught
## under its own name. A short jobs-on save round trip keeps the hash and runs on identically (checker clean after the
## load); a jobs-off world is the plain game byte for byte. Auto-discovered.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Check = preload("res://tools/qa/cit_jobs_check.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const SEED := 21
const RUN := 1200      # past the landing (~900 ticks): jobs objects exist, families housed
const MORE := 600

var _base_json := ""   # the jobs-on world at RUN, shared (each break loads its own copy)

func _world(seed: int, jobs: bool, set_jobs := true):
	var was_c: bool = Sim.citizens_new_worlds
	var was_j: bool = HostColony.jobs_new_worlds
	Sim.citizens_new_worlds = true
	if set_jobs:
		HostColony.jobs_new_worlds = jobs
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = was_c
	HostColony.jobs_new_worlds = was_j
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	return s

func _steps(s, n: int) -> void:
	for _i in n:
		s.step()

func _json(s) -> String:
	return JSON.stringify(s.to_dict())

func _copy():
	if _base_json == "":
		var s = _world(SEED, true)
		_steps(s, RUN)
		_base_json = _json(s)
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(_base_json))
	return s2

func _names(s) -> PackedStringArray:
	return Check.names_of(Check.check(s))

## An adult agent id (ls 0, not a governor), ascending; 0 = none.
func _adult(s, skip := 0) -> int:
	var ids: Array = []
	for a in s.colony.agents:
		if int(a.get("ls", 1)) == 0 and int(a.get("gov", 0)) == 0 and int(a.id) != skip:
			ids.append(int(a.id))
	ids.sort()
	return ids[0] if not ids.is_empty() else 0

func test_checker_passes_a_healthy_world_and_catches_each_break(t) -> void:
	var s = _copy()
	var c = s.colony
	t.check(c.cit != null and c.cit.jobs_on, "the jobs-on world landed with jobs on")
	if c.cit == null or not c.cit.jobs_on:
		return
	var clean: PackedStringArray = Check.check(s)
	t.check(clean.is_empty(), "healthy jobs-on world passes the checker: %s" % " | ".join(clean))
	t.check(Check.NAMES.size() == 10, "ten invariant names")

	# food: the public food below zero (the claims ledger breaks with it)
	s = _copy()
	s.colony.cit.pub[Defs.Res.FOOD] = -5
	var n := _names(s)
	t.check(n.has("food"), "negative public food is caught as food: %s" % ",".join(n))
	t.check(n.has("ledger"), "and the claims ledger no longer adds up: %s" % ",".join(n))

	# stock: a family claim on planks below zero
	s = _copy()
	var cit = s.colony.cit
	var h: int = cit.hh.ids()[0]
	cit.hh.claims[h * DC.RES + Defs.Res.PLANKS] = -3
	n = _names(s)
	t.check(n.has("stock"), "a negative family claim is caught as stock: %s" % ",".join(n))

	# hired: an employment record at a building that does not exist
	s = _copy()
	cit = s.colony.cit
	var aid := _adult(s)
	t.check(aid > 0, "an adult to break")
	cit.jobs._ga(aid)
	cit.jobs.emp[aid] = 999999
	n = _names(s)
	t.check(n.has("hired"), "a hire at a missing building is caught as hired: %s" % ",".join(n))
	# ... and a HIRED agent whose employer building is gone
	s = _copy()
	aid = _adult(s)
	s.colony.agent(aid)["job"] = Check.JOB_HIRED
	s.colony.agent(aid)["jt"] = 999998
	n = _names(s)
	t.check(n.has("hired"), "a HIRED agent at a missing building is caught as hired: %s" % ",".join(n))

	# study: a student who is also employed
	s = _copy()
	cit = s.colony.cit
	aid = _adult(s)
	var bid: int = int(s.colony.buildings[0].id)
	s.colony.agent(aid)["job"] = Check.JOB_STUDY
	cit.jobs._ga(aid)
	cit.jobs.emp[aid] = bid
	n = _names(s)
	t.check(n.has("study"), "studying and hired at once is caught as study: %s" % ",".join(n))

	# seats: a school with no teachers (capacity 0) holding 3 seat units
	s = _copy()
	var sc = s.colony.cit.schools
	sc.bids.append(2000000000)
	sc.bk.append(0)
	sc.staff.append(0)
	sc.doc.append(0)
	sc.used.append(3)
	n = _names(s)
	t.check(n.has("seats"), "seats over capacity are caught as seats: %s" % ",".join(n))

	# ints: a float in an agent's worked-ticks field and in the skills save
	s = _copy()
	aid = _adult(s)
	s.colony.agent(aid)["wk"] = 1.5
	n = _names(s)
	t.check(n.has("ints"), "a float a.wk is caught as ints: %s" % ",".join(n))
	t.check(Check._float_in({"a": [1, 2, {"b": 0.5}]}, "x") != "", "a nested float is found")
	t.check(Check._float_in({"a": [1, 2, {"b": 5}], "p": PackedInt32Array([1])}, "x") == "", "ints only = clean")

	# landlord: a let house whose registry landlord is not the owner on the map
	s = _copy()
	cit = s.colony.cit
	var ids: PackedInt32Array = cit.hh.ids()
	var h1: int = ids[0]
	var h2: int = ids[ids.size() - 1]
	var home: int = int(cit.hh.home[h1])
	if home <= 0:
		for b in s.colony.buildings:
			if int(cit.host.cit_building(int(b.id)).get("own", 0)) > 0:
				home = int(b.id)
				break
	t.check(home > 0, "a family-owned building to let")
	if cit.hh.housing == null:
		cit.hh.housing = load("res://sim/citizens/housing.gd").new()
	var hs = cit.hh.housing
	var own: int = int(cit.host.cit_building(home).get("own", 0))
	hs._add(home, own + 1000, 1, 100, 0, 0, 1)
	hs.tenant[hs._find(home)] = h2
	n = _names(s)
	t.check(n.has("landlord"), "a landlord who does not own the house is caught as landlord: %s" % ",".join(n))

## Save at RUN, load, run both MORE ticks: same hash at each point, jobs still on, checker clean after the load.
func test_jobs_on_save_round_trip(t) -> void:
	var a = _world(SEED + 1, true)
	_steps(a, RUN)
	var b = Sim.new()
	b.from_dict(JSON.parse_string(_json(a)))
	t.check(b.state_hash() == a.state_hash(), "same hash right after the load")
	t.check(b.colony.cit != null and b.colony.cit.jobs_on, "jobs still on after the load")
	t.check(b.colony.cit.to_save().has("jobs"), "the loaded world saves the jobs key")
	var after: PackedStringArray = Check.check(b)
	t.check(after.is_empty(), "the loaded world passes the checker: %s" % " | ".join(after))
	_steps(a, MORE)
	_steps(b, MORE)
	t.check(b.state_hash() == a.state_hash(), "same hash %d ticks after the load" % MORE)
	t.check(_json(b) == _json(a), "same save %d ticks after the load" % MORE)
	after = Check.check(b)
	t.check(after.is_empty(), "the loaded world still passes the checker: %s" % " | ".join(after))

## Jobs off (the setting left alone vs set off): the same game byte for byte, no jobs traces, checker clean.
func test_jobs_off_is_byte_identical(t) -> void:
	var plain = _world(SEED + 2, false, false)
	var off = _world(SEED + 2, false)
	_steps(plain, RUN)
	_steps(off, RUN)
	t.check(off.state_hash() == plain.state_hash(), "jobs off hashes like the plain game")
	var jp := _json(plain)
	t.check(_json(off) == jp, "jobs off saves byte for byte like the plain game")
	t.check(not off.colony.cit.to_save().has("jobs"), "no jobs save key with jobs off")
	var f: PackedStringArray = Check.check(off)
	t.check(f.is_empty(), "jobs-off world passes the checker: %s" % " | ".join(f))
	# ... and the checker catches a jobs trace in a jobs-off world
	off.colony.agents[0]["wk"] = 0
	t.check(_names(off).has("jobs_off"), "an a.wk in a jobs-off world is caught as jobs_off")
