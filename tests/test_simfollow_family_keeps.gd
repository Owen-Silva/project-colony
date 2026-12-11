extends RefCounted
## Lane v021-simfollow: a family's private building is theirs (Owen's rule). With citizens' wage jobs on the SIM
## refuses to cancel or remove a building or site a living family owns, through every entry point (Colony.cancel,
## Colony.deconstruct, the "cancel" and "deconstruct" commands), the same rule as the UI's ColonyHud.family_keeps
## (OwnershipView.code > 0). Government buildings, a gone family's buildings, and every building with jobs off are
## removed as before; two identical jobs-on runs with refused commands hash the same. Also the two jobs text fixes in
## UiApi: an opening with no needs reads "No training needed", and a pupil's (seated or Job.STUDY) line names
## Learning, not their best skill. Auto-discovered.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const OwnershipView = preload("res://game/ownership_view.gd")

const SEED := 4242
const KINDS := ["farm", "woodcutter", "forager", "quarry"]

## A Chill world; citizens / jobs: the settings at landing (restored after). Landed (a few steps).
func _world(citizens: bool, jobs: bool):
	var was_c: bool = Sim.citizens_new_worlds
	var was_j: bool = HostColony.jobs_new_worlds
	Sim.citizens_new_worlds = citizens
	HostColony.jobs_new_worlds = jobs
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = was_c
	HostColony.jobs_new_worlds = was_j
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	_steps(s, 3)
	if citizens and jobs and not UiApi.jobs_on(s):
		HostColony.jobs_after_load(s, true)
	return s

func _steps(s, n: int) -> void:
	for _i in n:
		s.step()

## A living household (lowest id held by a landed agent), 0 = none.
func _family(s) -> int:
	var c = s.colony
	if c.cit == null:
		return 0
	var best := 0
	for a in c.agents:
		if a == null:
			continue
		var hid := int(a.get("hh", 0))
		if hid > 0 and c.cit.hh.is_alive(hid) and (best == 0 or hid < best):
			best = hid
	return best

## A household id that is not alive (a gone family): a dissolved slot, else the first id past the table (read-only use).
func _gone_family(s) -> int:
	var hh = s.colony.cit.hh
	for hid in range(1, int(hh.cap)):
		if not hh.is_alive(hid):
			return hid
	return int(hh.cap)

## The first of KINDS that fits near the landing, owned by `own` (0 = public); finished when `done`. 0 = none.
func _place(s, own: int, done: bool) -> int:
	var c = s.colony
	for kind in KINDS:
		for off: Vector2i in c._rings(16):
			if maxi(absi(off.x), absi(off.y)) < 3:
				continue
			var x: int = posmod(c.home.x + off.x, Defs.WORLD_W)
			var y: int = c.home.y + off.y
			if c.placement_error(kind, x, y) != "":
				continue
			var id: int = c.place_for(kind, x, y, own)
			if id > 0:
				if done:
					c.debug_complete(id)
				return id
	return 0

func _cmd(s, type: String, id: int) -> void:
	s.enqueue(Commands.cancel(s.tick, id) if type == "cancel" else Commands.deconstruct(s.tick, id))
	_steps(s, 2)

## Jobs on: a living family's finished building and site stay through every entry point; the sim agrees with the UI
## rule (OwnershipView.code > 0) on each of them.
func test_simfollow_family_keeps_jobs_on(t) -> void:
	var s = _world(true, true)
	t.check(UiApi.jobs_on(s), "jobs on")
	var c = s.colony
	var hid := _family(s)
	t.check(hid > 0, "a living family (%d)" % hid)
	if hid <= 0:
		return
	var pb := _place(s, hid, true)
	var ps := _place(s, hid, false)
	t.check(pb > 0 and ps > 0, "a private building %d and a private site %d" % [pb, ps])
	if pb <= 0 or ps <= 0:
		return
	for id in [pb, ps]:
		var b = c.building(id)
		t.check(c.family_keeps(b), "sim family_keeps(%d)" % id)
		t.check(c.family_keeps(b) == (OwnershipView.code(s, b) > 0), "sim and UI rule agree on %d" % id)
	# direct calls
	t.check(c.deconstruct(pb) == Colony.FAMILY_KEEPS_REASON, "deconstruct refuses the private building")
	t.check(c.building(pb) != null, "the private building still stands")
	t.check(not c.cancel(ps), "cancel refuses the private site")
	t.check(c.events.size() > 0 and String(c.events[-1]).find(Colony.FAMILY_KEEPS_REASON) >= 0,
		"the refusal is said in the events ('%s')" % (String(c.events[-1]) if c.events.size() > 0 else ""))
	t.check(c.building(ps) != null, "the private site still stands (cancel)")
	t.check(c.deconstruct(ps) == Colony.FAMILY_KEEPS_REASON, "deconstruct refuses the private site")
	t.check(c.building(ps) != null, "the private site still stands (deconstruct)")
	# commands (the path a helper, a script or a multiplayer peer takes)
	_cmd(s, "deconstruct", pb)
	t.check(c.building(pb) != null, "the deconstruct command leaves the private building")
	_cmd(s, "cancel", ps)
	t.check(c.building(ps) != null, "the cancel command leaves the private site")
	_cmd(s, "deconstruct", ps)
	t.check(c.building(ps) != null, "the deconstruct command leaves the private site")

## Jobs on: government buildings and sites are removed as before; a gone family's building is not kept.
func test_simfollow_public_and_gone_removable(t) -> void:
	var s = _world(true, true)
	var c = s.colony
	var gb := _place(s, 0, true)
	var gs := _place(s, 0, false)
	t.check(gb > 0 and gs > 0, "a public building %d and site %d" % [gb, gs])
	if gb > 0:
		t.check(not c.family_keeps(c.building(gb)), "public: not kept")
		t.check(c.deconstruct(gb) == "", "public building removed")
		t.check(c.building(gb) == null, "public building gone")
	if gs > 0:
		t.check(c.cancel(gs), "public site cancelled")
		t.check(c.building(gs) == null, "public site gone")
	var gs2 := _place(s, 0, false)
	if gs2 > 0:
		_cmd(s, "cancel", gs2)
		t.check(c.building(gs2) == null, "the cancel command removes a public site")
	var gb2 := _place(s, 0, true)
	if gb2 > 0:
		_cmd(s, "deconstruct", gb2)
		t.check(c.building(gb2) == null, "the deconstruct command removes a public building")
	var gone := _gone_family(s)
	t.check(gone > 0, "a gone household id (%d)" % gone)
	if gone > 0:
		# a read-only row (placing / completing one with an id past the household table indexes out of bounds in
		# Citizens.on_building_done): both rules read only "own" and the household table
		var ob := {"id": 0, "kind": "farm", "done": true, "own": gone}
		t.check(not c.family_keeps(ob) and OwnershipView.code(s, ob) == 0, "a gone family's building: not kept (UI 0)")

## Jobs off (citizens on), and citizens off: a private building / site is removed as before.
func test_simfollow_jobs_off_unchanged(t) -> void:
	var s = _world(true, false)
	t.check(not UiApi.jobs_on(s), "jobs off")
	var c = s.colony
	var hid := _family(s)
	if hid > 0:
		var pb := _place(s, hid, true)
		var ps := _place(s, hid, false)
		t.check(pb > 0 and ps > 0, "jobs off: private building %d, site %d" % [pb, ps])
		if pb > 0:
			t.check(not c.family_keeps(c.building(pb)), "jobs off: not kept")
			_cmd(s, "deconstruct", pb)
			t.check(c.building(pb) == null, "jobs off: the deconstruct command removes a private building")
		if ps > 0:
			_cmd(s, "cancel", ps)
			t.check(c.building(ps) == null, "jobs off: the cancel command removes a private site")
	else:
		t.check(false, "jobs off: a living family")
	var s2 = _world(false, false)
	var c2 = s2.colony
	var ob := _place(s2, 3, true)                  # citizens off: own = a family number (arms2), still removable
	t.check(ob > 0, "citizens off: an owned building %d" % ob)
	if ob > 0:
		t.check(not c2.family_keeps(c2.building(ob)), "citizens off: not kept")
		t.check(c2.deconstruct(ob) == "" and c2.building(ob) == null, "citizens off: removed")

## Two identical jobs-on runs with refused and accepted removal commands hash the same (lockstep).
func test_simfollow_refusal_deterministic(t) -> void:
	var hs: Array = []
	for run in 2:
		var s = _world(true, true)
		var hid := _family(s)
		var pb := _place(s, hid, true) if hid > 0 else 0
		var ps := _place(s, hid, false) if hid > 0 else 0
		var gb := _place(s, 0, true)
		_cmd(s, "deconstruct", pb)
		_cmd(s, "cancel", ps)
		_cmd(s, "deconstruct", gb)
		_steps(s, 30)
		hs.append([s.state_hash(), JSON.stringify(s.to_dict()).length(), pb, ps, gb])
	t.check(hs[0] == hs[1], "two runs agree (%s vs %s)" % [str(hs[0]), str(hs[1])])

## UiApi text fixes: "No training needed" for an opening with no needs; a pupil's line names Learning.
func test_simfollow_jobs_texts(t) -> void:
	var s = _world(true, true)
	if not UiApi.jobs_on(s):
		t.check(false, "jobs on")
		return
	var c = s.colony.cit
	var pf := _place(s, 0, true)
	t.check(pf > 0, "a public farm-like building %d" % pf)
	if pf > 0:
		var kind := String(s.colony.building(pf).kind)
		var j = c.jobs
		if j.opening_index(pf) < 0:                # test setup: an open job here
			var at: int = j.op_bid.bsearch(pf)
			j.op_bid.insert(at, pf)
			j.op_wage.insert(at, 6)
			j.op_day.insert(at, int(c.host.cit_day()))
			j.op_skill.insert(at, DC.skill_of_kind(kind))
		var txt := UiApi.opening_text(s, pf, kind)
		if UiApi.needs_text(kind) == "":
			t.check(txt.ends_with("\nNo training needed") and txt.find("Anyone can start") < 0,
				"no-needs opening reads 'No training needed' ('%s')" % txt)
		t.check(txt.find("Anyone can start") < 0, "never 'Anyone can start' ('%s')" % txt)
	# a Job.STUDY child (no seat row): Learning, not Farming
	var kid := 0
	for a in s.colony.agents:
		if a != null and int(a.get("ls", 0)) == 1 and int(a.get("hh", 0)) != 0:
			kid = int(a.id)
			break
	t.check(kid > 0, "a landed child")
	if kid <= 0:
		return
	var day := int(c.host.cit_day())
	c.sk.set_level(kid, DC.SK_FARM, 40, day)
	c.sk.set_level(kid, DC.SK_LEARN, 9, day)
	var a2: Dictionary = s.colony.agent(kid)
	var job0 := int(a2.get("job", 0))
	a2.job = DC.Job.STUDY
	var ln := UiApi.member_jobs(s, a2)
	t.check(ln.find("Learning 9") >= 0 and ln.find("Farming") < 0, "Job.STUDY: Learning ('%s')" % ln)
	a2.job = job0
	# seated at a school
	s.colony.tech.unlock("writing")
	var sc = c.schools
	var sch := 0
	for off: Vector2i in s.colony._rings(16):
		if maxi(absi(off.x), absi(off.y)) < 3:
			continue
		var x: int = posmod(s.colony.home.x + off.x, Defs.WORLD_W)
		var y: int = s.colony.home.y + off.y
		if s.colony.placement_error("school", x, y) == "":
			sch = s.colony.place_for("school", x, y, 0)
			if sch > 0:
				s.colony.debug_complete(sch)
				break
	t.check(sch > 0 and sc != null, "a school %d" % sch)
	if sch <= 0 or sc == null:
		return
	if sc._row(sch) < 0:
		sc.on_building_done(c, sch, "school")
	var i: int = sc._row(sch)
	if i >= 0:
		sc.staff[i] = 2                               # test setup: two teachers at the last sunrise
	if i >= 0 and sc.free_units(sch) > 0:
		sc._seat(c, kid, i, DC.CRED_SCHOOL, true, day)
		var ln2 := UiApi.member_jobs(s, s.colony.agent(kid))
		t.check(ln2.begins_with("at the school") and ln2.find("Learning 9") >= 0 and ln2.find("Farming") < 0,
			"seated: Learning ('%s')" % ln2)
	else:
		t.check(false, "the school has a row and room (row %d, free %d)" % [i, sc.free_units(sch)])
