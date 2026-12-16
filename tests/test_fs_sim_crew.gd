extends RefCounted
## fs-sim (QA play-1216 Issues 4 + 15): "Add crew" on the research hut was accepted again and again (a crew member
## picked, no refusal) yet the hut stayed 0-1 of 2 for minutes with 4-8 idle (smoke4 g=120-130, smoke6 g=139-142).
## Cause: with jobs on, cit_post refuses a crew member who lacks the job's skill or credential (the research hut
## needs a School credential; HostColony._post_ok), but Add crew's pick (BldgCrew.add_pick) never asked, so every
## press sent the nearest unqualified crew member and the sim turned the command down: nothing moved, nothing said
## why. Now the pick skips anyone the sim would refuse, and with nobody qualified the button greys with the reason.
## Pure tests on the real Sim (citizens + jobs world).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")

const SEED := 4242

var _keep: Array = []

func _jobs_world():
	var was_c: bool = Sim.citizens_new_worlds
	var was_j: bool = HostColony.jobs_new_worlds
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = was_c
	HostColony.jobs_new_worlds = was_j
	_keep.append(s)
	for _i in 30:
		s.step()
	return s

## A finished public building of `kind` near the hero (0 = no room / refused: the error in out[1]).
static func _building(s, kind: String) -> Array:
	var h: Vector2i = s.hero_tile()
	var last := ""
	for dx in range(-14, 15):
		for dy in range(-14, 15):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if Defs.tile_dist(p, h) < 3:
				continue
			last = s.colony.placement_error(kind, p.x, p.y)
			if last == "":
				var id: int = s.colony.place_for(kind, p.x, p.y, 0)
				if id > 0:
					s.colony.debug_complete(id)
				return [id, ""]
	return [0, last]

## n landed adults with no job made works crew, ascending id (test_bldg_crew._crew on a bare sim).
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

static func _set_cred(s, aid: int, bits: int) -> void:
	var sk = s.colony.cit.jobs.sk
	if bits != 0:
		sk.give_cred(aid, bits)
	elif aid < sk.cred.size():
		sk.cred[aid] = 0

## Agent aid `tiles` tiles east of building bid's middle (the distance Add crew compares).
static func _place_agent(s, aid: int, bid: int, tiles: int) -> void:
	var b = s.colony.building(bid)
	var a = s.colony.agent(aid)
	a.x = (int(b.x) * 2 + int(b.w)) * Defs.SUB / 2 + tiles * Defs.SUB
	a.y = (int(b.y) * 2 + int(b.h)) * Defs.SUB / 2

func test_fs_sim_add_crew_picks_a_qualified_member(t) -> void:
	var s = _jobs_world()
	var c = s.colony
	t.check(c.cit != null and bool(c.cit.jobs_on) and bool(c.cit_jobs), "setup: a citizens world with jobs on")
	if c.cit == null or c.cit.jobs == null:
		return
	var r := _building(s, "research_hut")
	var hut: int = int(r[0])
	t.check(hut > 0, "setup: a finished public research hut (%s)" % r[1])
	if hut <= 0:
		return
	var crew := _crew(s, 2)
	t.check(crew.size() == 2, "setup: two free works crew members (%d)" % crew.size())
	if crew.size() < 2:
		return
	var near: int = crew[0]
	var far: int = crew[1]
	_place_agent(s, near, hut, 2)
	_place_agent(s, far, hut, 9)
	_set_cred(s, near, 0)
	_set_cred(s, far, DC.CRED_SCHOOL)
	var host = c.cit_host
	t.check(not host.cit_post_ok(near, "research_hut") and host.cit_post_ok(far, "research_hut"),
		"setup: the nearer member has no School credential, the farther one has")
	# The old pick: the nearest member, whom the sim refuses (the run's silent no-op).
	var no := String(c.cit.apply_command({"type": "cit_post", "tick": s.tick, "aid": near, "bid": hut}))
	t.check(no == HostColony.qual_why("research_hut"), "the sim refuses the unqualified member: '%s'" % no)
	t.check(int(c.building(hut).workers) == 0, "... and nobody went to the hut")
	var p := BldgCrew.add_pick(s, hut)
	t.check(int(p.aid) == far and String(p.why) == "",
		"Add crew picks the qualified member %d, not the nearer unqualified %d (got %s)" % [far, near, p])
	var ok := String(c.cit.apply_command({"type": "cit_post", "tick": s.tick, "aid": int(p.aid), "bid": hut}))
	t.check(ok == "" and int(c.building(hut).workers) == 1, "the pick is posted: hut 1 of 2 ('%s')" % ok)

func test_fs_sim_add_crew_sends_anyone_when_nobody_qualifies(t) -> void:
	var s = _jobs_world()
	var c = s.colony
	if c.cit == null or c.cit.jobs == null:
		t.check(false, "setup: a citizens world with jobs on")
		return
	var r := _building(s, "research_hut")
	var hut: int = int(r[0])
	var crew := _crew(s, 2)
	t.check(hut > 0 and crew.size() == 2, "setup: a research hut and two free crew (%s, %d)" % [r[1], crew.size()])
	if hut <= 0 or crew.size() < 2:
		return
	for aid in crew:
		_set_cred(s, int(aid), 0)
	# Lane owen-recs (Owen 12-16: "Add crew always takes any idle adult"): with nobody qualified, Add crew sends a
	# free member anyway (cit_post "any": the sim skips the skill test), never a greyed button.
	var p := BldgCrew.add_pick(s, hut)
	t.check(int(p.aid) != 0 and crew.has(int(p.aid)) and bool(p.get("any", false)) and String(p.why) == "",
		"nobody qualifies: Add crew still sends a free member (got %s)" % [p])
	t.check(BldgCrew.add_refusal(s, hut) == "", "Add crew is not greyed")
	var ok := String(c.cit.apply_command({"type": "cit_post", "tick": s.tick, "aid": int(p.aid), "bid": hut, "any": true}))
	t.check(ok == "" and int(c.building(hut).workers) == 1, "the sim accepts it: hut 1 of 2 ('%s')" % ok)
