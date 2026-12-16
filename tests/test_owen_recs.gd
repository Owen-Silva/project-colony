extends RefCounted
## Lane owen-recs (Owen 12-16, "your recs for all"): E outposts unlock with Logistics, before Boatbuilding (docks stay
## on Boatbuilding); every place that names the outpost's tech agrees (row, sim lock, build-row lock line, tech card).
## F Add crew always takes someone while anyone is idle (tests below the E block).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")
const Outp = preload("res://sim/outposts.gd")
const Contract = preload("res://ui/contract.gd")
const TechScreen = preload("res://ui/tech_screen.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")

const SEED := 4242

var _keep: Array = []

# --- E. outposts on Logistics ------------------------------------------------------------------------------------

func test_owen_recs_outpost_on_logistics(t) -> void:
	t.check(String(Defs.bdef("outpost").tech) == "logistics", "the Outpost row's tech is Logistics")
	var lg := {}
	var bb := {}
	for n in Tech.NODES:
		if n.id == "logistics":
			lg = n
	for n in Tech.TRANSPORT_NODES:
		if n.id == "boatbuilding":
			bb = n
	t.check(not lg.is_empty() and not bb.is_empty(), "both nodes exist")
	t.check(Array(bb.req).has("logistics"), "Logistics comes before Boatbuilding (a req of it)")
	t.check(int(lg.cost) < int(bb.cost), "and costs less: %d < %d" % [int(lg.cost), int(bb.cost)])
	t.check(Array(bb.kinds) == ["dock"], "Boatbuilding still unlocks the Dock only")
	var s = Sim.new()
	s.new_game(SEED)
	var c = s.colony
	c.tech.done.erase("logistics")
	c.tech.done.erase("boatbuilding")
	var x: int = c.home.x
	var y: int = c.home.y
	t.check(not c.tech.kind_unlocked("outpost"), "locked before Logistics")
	t.check(Outp.outpost_error(null, c, x, y) == "locked: research Logistics first",
		"sim lock: '%s'" % Outp.outpost_error(null, c, x, y))
	t.check(Contract.locked_text(s, "outpost") == "Needs the Logistics tech: porters carry goods home from far camps",
		"build row: '%s'" % Contract.locked_text(s, "outpost"))
	c.tech.done["logistics"] = true
	t.check(c.tech.kind_unlocked("outpost"), "open with Logistics alone")
	t.check(Contract.locked_text(s, "outpost") == "", "no lock line with Logistics")
	t.check(not c.tech.kind_unlocked("dock"), "the dock still needs Boatbuilding")
	t.check(Contract.locked_text(s, "dock").contains("Boatbuilding"), "dock lock: '%s'" % Contract.locked_text(s, "dock"))
	c.tech.done["boatbuilding"] = true
	t.check(c.tech.kind_unlocked("dock"), "dock with Boatbuilding")

func test_owen_recs_tech_card_lists_outpost(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var tech = s.colony.tech
	var lg := TechScreen.describe(tech, "logistics")
	t.check(lg.contains("Unlocks: Outpost."), "the Logistics card lists the Outpost: %s" % lg)
	var bb := TechScreen.describe(tech, "boatbuilding")
	t.check(bb.contains("Unlocks: Dock.") and not bb.contains("Outpost"), "the Boatbuilding card lists the Dock only: %s" % bb)
	var cv := TechScreen.describe(tech, "civics")
	t.check(cv.contains("Unlocks: Town Hall.") and not cv.contains("Outpost"), "other cards unchanged: %s" % cv)

# --- F. Add crew always takes any idle adult -----------------------------------------------------------------------

## A citizens world (jobs on or off), 30 ticks in, before the charter.
func _world(jobs: bool):
	var was_c: bool = Sim.citizens_new_worlds
	var was_j: bool = HostColony.jobs_new_worlds
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = jobs
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = was_c
	HostColony.jobs_new_worlds = was_j
	_keep.append(s)
	for _i in 30:
		s.step()
	return s

## A finished public building of `kind` near the hero (0 = no room).
static func _building(s, kind: String) -> int:
	var h: Vector2i = s.hero_tile()
	for dx in range(-14, 15):
		for dy in range(-14, 15):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if Defs.tile_dist(p, h) < 3 or s.colony.placement_error(kind, p.x, p.y) != "":
				continue
			var id: int = s.colony.place_for(kind, p.x, p.y, 0)
			if id > 0:
				s.colony.debug_complete(id)
			return id
	return 0

## The works crew emptied, then n landed adults with no job made crew (ascending id).
static func _crew(s, n: int) -> Array:
	var cit = s.colony.cit
	cit.gov.crew_slots = 0
	for aid in Array(cit.crew_ids()):
		cit.set_job(int(aid), DC.Job.NONE, 0)
	cit.gov.crew_slots = n
	var out: Array = []
	for a in s.colony.agents:
		if out.size() < n and int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0 and int(a.b) == 0:
			cit.set_job(int(a.id), DC.Job.CREW, 0)
			out.append(int(a.id))
	return out

static func _place_agent(s, aid: int, bid: int, tiles: int) -> void:
	var b = s.colony.building(bid)
	var a = s.colony.agent(aid)
	a.x = (int(b.x) * 2 + int(b.w)) * Defs.SUB / 2 + tiles * Defs.SUB
	a.y = (int(b.y) * 2 + int(b.h)) * Defs.SUB / 2

## Press Add crew on a panel crew section for bid (the real add_crew): [commands, toasts].
func _press_add(s, bid: int) -> Array:
	var cr = BldgCrew.new()
	cr._sim = s
	cr.building_id = bid
	cr._pub = true
	var cmds: Array = []
	var toasts: Array = []
	cr.command.connect(func(c): cmds.append(c))
	cr.toast.connect(func(x): toasts.append(x))
	cr.add_crew()
	cr.free()
	return [cmds, toasts]

func test_owen_recs_add_crew_sends_an_unqualified_member(t) -> void:
	var s = _world(true)
	var c = s.colony
	if c.cit == null or c.cit.jobs == null or not bool(c.cit_jobs):
		t.check(false, "setup: a citizens world with jobs on")
		return
	var hut := _building(s, "research_hut")
	var crew := _crew(s, 2)
	t.check(hut > 0 and crew.size() == 2, "setup: a research hut and two free crew (%d, %d)" % [hut, crew.size()])
	if hut <= 0 or crew.size() < 2:
		return
	var sk = c.cit.jobs.sk
	for aid in crew:
		if int(aid) < sk.cred.size():
			sk.cred[int(aid)] = 0
	_place_agent(s, crew[0], hut, 9)
	_place_agent(s, crew[1], hut, 2)
	var host = c.cit_host
	t.check(not host.cit_post_ok(crew[0], "research_hut") and not host.cit_post_ok(crew[1], "research_hut"),
		"setup: neither holds the School credential")
	# The Government roster's own cit_post keeps the skill rule.
	var no := String(c.cit.apply_command({"type": "cit_post", "tick": s.tick, "aid": crew[1], "bid": hut}))
	t.check(no == HostColony.qual_why("research_hut"), "the roster post still refuses the unqualified: '%s'" % no)
	var p := BldgCrew.add_pick(s, hut)
	t.check(int(p.aid) == crew[1] and bool(p.get("any", false)) and not bool(p.get("join", false)) and String(p.why) == "",
		"Add crew picks the nearest free member, qualified or not: %s (want %d)" % [p, crew[1]])
	t.check(BldgCrew.add_refusal(s, hut) == "", "Add crew is not greyed")
	var r := _press_add(s, hut)
	var cmds: Array = r[0]
	t.check(cmds.size() == 1 and String(cmds[0].type) == "cit_post" and int(cmds[0].aid) == crew[1]
		and int(cmds[0].bid) == hut and bool(cmds[0].get("any", false)) and (r[1] as Array).is_empty(),
		"the press sends cit_post any, no toast: %s %s" % [cmds, r[1]])
	if cmds.size() == 1:
		var ok := String(c.cit.apply_command(cmds[0]))
		t.check(ok == "" and int(c.agent(crew[1]).b) == hut and host.pin_of(crew[1]) == hut,
			"the sim accepts exactly that command: at the hut, kept ('%s')" % ok)

func test_owen_recs_add_crew_prefers_a_qualified_member(t) -> void:
	var s = _world(true)
	var c = s.colony
	if c.cit == null or c.cit.jobs == null or not bool(c.cit_jobs):
		t.check(false, "setup: a citizens world with jobs on")
		return
	var hut := _building(s, "research_hut")
	var crew := _crew(s, 2)
	if hut <= 0 or crew.size() < 2:
		t.check(false, "setup: a research hut and two free crew")
		return
	var sk = c.cit.jobs.sk
	if int(crew[1]) < sk.cred.size():
		sk.cred[int(crew[1])] = 0
	sk.give_cred(crew[0], DC.CRED_SCHOOL)
	_place_agent(s, crew[0], hut, 9)
	_place_agent(s, crew[1], hut, 2)
	var p := BldgCrew.add_pick(s, hut)
	t.check(int(p.aid) == crew[0] and not bool(p.get("any", false)),
		"the farther qualified member goes first, as a plain cit_post: %s (want %d)" % [p, crew[0]])

func test_owen_recs_add_crew_takes_an_idle_adult(t) -> void:
	for jobs in [false, true]:
		var s = _world(jobs)
		var c = s.colony
		if c.cit == null:
			t.check(false, "setup: a citizens world")
			return
		var farm := _building(s, "farm")
		var _none := _crew(s, 0)
		t.check(farm > 0 and c.cit.crew_ids().is_empty() and not c.cit.crew_money(),
			"jobs %s setup: a public farm, no crew, before the charter" % jobs)
		var idle: PackedInt32Array = c.cit_host.cit_idle_adults()
		t.check(not idle.is_empty(), "jobs %s setup: idle grown-ups (%d)" % [jobs, idle.size()])
		if farm <= 0 or idle.is_empty():
			return
		var p := BldgCrew.add_pick(s, farm)
		t.check(int(p.aid) != 0 and idle.has(int(p.aid)) and bool(p.get("any", false)) and bool(p.get("join", false)),
			"jobs %s: no crew at all, Add crew takes an idle grown-up: %s" % [jobs, p])
		t.check(BldgCrew.add_refusal(s, farm) == "", "jobs %s: Add crew is not greyed" % jobs)
		var r := _press_add(s, farm)
		var cmds: Array = r[0]
		var toasts: Array = r[1]
		t.check(cmds.size() == 1 and String(cmds[0].type) == "cit_post" and int(cmds[0].aid) == int(p.aid)
			and bool(cmds[0].get("any", false)), "jobs %s: the press sends cit_post any: %s" % [jobs, cmds])
		t.check(toasts.size() == 1 and String(toasts[0]).begins_with(BldgCrew.JOINS), "jobs %s: toast %s" % [jobs, toasts])
		if cmds.size() != 1:
			return
		var aid := int(p.aid)
		var ok := String(c.cit.apply_command(cmds[0]))
		t.check(ok == "", "jobs %s: the sim accepts it ('%s')" % [jobs, ok])
		t.check(c.cit.crew_ids().has(aid) and int(c.agent(aid).get("gov", 0)) == 1, "jobs %s: %d joined the crew" % [jobs, aid])
		t.check(int(c.agent(aid).b) == farm and c.cit_host.pin_of(aid) == farm, "jobs %s: %d works the farm, kept" % [jobs, aid])
		t.check(c.cit.crew_places() >= c.cit.crew_ids().size(), "jobs %s: a place for them (%d places, %d crew)" %
			[jobs, c.cit.crew_places(), c.cit.crew_ids().size()])
		# Same pick on a second world from the same seed (lockstep: every peer agrees).
		var s2 = _world(jobs)
		var farm2 := _building(s2, "farm")
		var _n2 := _crew(s2, 0)
		var p2 := BldgCrew.add_pick(s2, farm2)
		t.check(farm2 == farm and int(p2.aid) == aid, "jobs %s: the same pick on a twin world (%d vs %d)" % [jobs, int(p2.aid), aid])

func test_owen_recs_add_crew_refuses_only_with_nobody_idle(t) -> void:
	var s = _world(false)
	var c = s.colony
	if c.cit == null:
		t.check(false, "setup: a citizens world")
		return
	var farm := _building(s, "farm")
	var _none := _crew(s, 0)
	for a in c.agents:
		if int(a.get("hh", 0)) > 0 and int(a.b) == 0:
			a["down"] = true                       # every free grown-up hurt: nobody can work
	t.check(farm > 0 and c.cit_host.cit_idle_adults().is_empty(), "setup: a farm and nobody idle")
	var p := BldgCrew.add_pick(s, farm)
	t.check(int(p.aid) == 0 and String(p.why) == BldgCrew.NOBODY_IDLE, "nobody idle: %s" % [p])
	t.check(BldgCrew.add_refusal(s, farm) == BldgCrew.NOBODY_IDLE, "greyed with the plain reason")
	var r := _press_add(s, farm)
	t.check((r[0] as Array).is_empty() and r[1] == [BldgCrew.NOBODY_IDLE], "a press sends nothing, says why: %s" % [r])

func test_owen_recs_add_crew_after_charter_hires_at_sunrise(t) -> void:
	var s = _world(true)
	var c = s.colony
	if c.cit == null or not bool(c.cit.jobs_on):
		t.check(false, "setup: a citizens world with jobs on")
		return
	var farm := _building(s, "farm")
	var _none := _crew(s, 0)
	var idle: PackedInt32Array = c.cit_host.cit_idle_adults()
	if farm <= 0 or idle.is_empty():
		t.check(false, "setup: a farm and idle grown-ups")
		return
	c.cit.chartered = true                         # crew_money(): the state hires at sunrise
	var p := BldgCrew.add_pick(s, farm)
	t.check(int(p.aid) == 0 and String(p.why) == BldgCrew.NO_CREW, "after the charter nobody is taken directly: %s" % [p])
	var h := BldgCrew.hire_pick(s)
	var r := _press_add(s, farm)
	var cmds: Array = r[0]
	t.check(not h.is_empty() and cmds.size() == 1 and String(cmds[0].type) == "cit_crew"
		and r[1] == [BldgCrew.HIRE_DAWN % int(h.slots)], "the press takes one more place (hire_pick): %s %s" % [cmds, r[1]])
	var no := String(c.cit.apply_command({"type": "cit_post", "tick": s.tick, "aid": idle[0], "bid": farm, "any": true}))
	t.check(no == Citizens.POST_ANY_CHARTER and c.cit.crew_ids().is_empty(), "the sim takes no one directly: '%s'" % no)
	c.cit.chartered = false
