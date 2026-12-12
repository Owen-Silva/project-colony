extends RefCounted
## Lane v021-crewsim. On the chartered Chill citizens town of tests/test_crew_wage.gd (jobs on, crew paid in money):
##   the Labour lever econ_set_jobs sets a public building's staff count (the Works crew -/+ path) and it survives the
##   next sunrise (sync_crew_rows used to overwrite the rows it set), with the news naming who did it;
##   the player's set_jobs under a Labour minister holds "jobs:<bldg>" and the minister's own decision on it is HELD;
##   a research hut staffs once a qualified (schooled) idle grown-up exists: the sunrise hires them first;
##   the hut's reason (pub_staff_why) with no research chosen and with nobody qualified;
##   save/load keeps the count set and the lockstep across a sunrise (no new save fields: the count is the Works
##   crew's held map, saved already when not empty).

const Defs = preload("res://sim/defs.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const News = preload("res://sim/econ/news.gd")
const Officials = preload("res://sim/econ/officials.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const CW = preload("res://tests/test_crew_wage.gd")

const SEED := 43

## A public farm (2 jobs, open to all) placed and finished near home after the charter, then two staffing passes so
## free crew work it (the town's only other public building is the research hut, which needs a School credential).
## Its id, 0 = no spot.
static func _staffed(s) -> int:
	var c = s.colony
	var id := 0
	for r in range(4, 24):
		for dx in range(-r, r + 1):
			for dy in [-r, r]:
				if id == 0 and c.placement_error("farm", int(c.home.x) + dx, int(c.home.y) + dy) == "":
					id = int(c.place("farm", int(c.home.x) + dx, int(c.home.y) + dy))
					if id > 0:
						c.debug_complete(id)
	for i in HostColony.STAFF_TICKS * 2:
		s.step()
	return id

static func _jobs_news(e, seq0: int, bid: int) -> Array:
	var out: Array = []
	for n in e.news.since(seq0):
		if int(n.kind) == DE.NewsKind.POLICY_CHANGE and int(n.subject) == News.POL_JOBS and int(n.b) == bid:
			out.append(n)
	return out

static func _row_posts(e, bid: int) -> int:
	for row in e.gov.pub_jobs:
		if int(row[0]) == bid:
			return int(e.gov._row_jobs(row))
	return -1

static func _hut(s) -> int:
	var c = s.colony
	for b in c.buildings:
		if String(b.kind) == "research_hut" and b.done and int(b.get("own", 0)) == 0:
			return int(b.id)
	var p: Vector2i = Sandbox._spot(s, "research_hut", c.home)
	var id: int = c.place_checked("research_hut", p.x, p.y)
	if id != 0:
		c.debug_complete(id)
	return id

static func _pick_research(c) -> String:
	for nd in c.tech.nodes():
		var id := String(nd.get("id", "")) if nd is Dictionary else String(nd)
		if id != "" and not c.tech.has(id) and c.tech.set_current(id) == "":
			return id
	return ""

static func _free_crew(c) -> int:
	var n := 0
	for aid in c.cit.crew_ids():
		var a: Dictionary = c.cit_host.cit_agent(int(aid))
		if int(a.get("b", 0)) == 0:
			n += 1
	return n

func test_crewsim_set_jobs_survives_sunrise(t) -> void:
	var s = CW._town(SEED, true)
	var c = s.colony
	var e = c.econ
	t.check(c.cit.crew_money(), "a chartered town with jobs on (crew paid in money)")
	var bid := _staffed(s)
	t.check(bid != 0 and int(c.building(bid).workers) > 0, "a staffed public farm")
	if bid == 0:
		return
	var cap: int = int(Defs.bdef(c.building(bid).kind).cap)
	var w0: int = int(c.building(bid).workers)
	var seq0: int = e.news.seq()
	# The player cuts it to 0 (posts 0).
	CW._send(s, CE.set_jobs(s.tick, bid, 0))
	var w1: int = int(c.building(bid).workers)
	var want1: int = c.cit_host.pub_staff_want(bid)
	var nw: Array = _jobs_news(e, seq0, bid)
	CW._sunrise(s)
	var w2: int = int(c.building(bid).workers)
	var want2: int = c.cit_host.pub_staff_want(bid)
	var posts2 := _row_posts(e, bid)
	# Raise it to 6 posts (ceil(6 / 5) = 2 staff = its places: back on auto), then a sunrise and staffing passes.
	CW._send(s, CE.set_jobs(s.tick, bid, 6))
	var want3: int = c.cit_host.pub_staff_want(bid)
	CW._sunrise(s)
	for i in HostColony.STAFF_TICKS * 2:
		s.step()
	var want4: int = c.cit_host.pub_staff_want(bid)
	var w4: int = int(c.building(bid).workers)
	print("CREWSIM jobs: bid=%d cap=%d w0=%d w1=%d want1=%d news=%d w2=%d want2=%d posts2=%d want3=%d want4=%d w4=%d why=%s" % [
		bid, cap, w0, w1, want1, nw.size(), w2, want2, posts2, want3, want4, w4, c.cit_host.pub_staff_why(bid)])
	t.check(want1 == 0 and w1 == 0, "set_jobs 0: the building keeps 0 staff now (%d kept, %d at work)" % [want1, w1])
	t.check(w0 > 0 and nw.size() == 1, "the news says the jobs changed (%d)" % nw.size())
	if nw.size() > 0:
		t.check(int(nw[0].cause) == DE.Cause.PLAYER and int(nw[0].a) == 0, "news: by the player, to 0 posts")
	t.check(want2 == 0 and w2 == 0, "after the sunrise it still keeps 0 (%d kept, %d at work)" % [want2, w2])
	t.check(posts2 <= 0, "the sunrise's rows follow the crew: 0 posts there (%d)" % posts2)
	t.check(want3 == cap and want4 == cap, "set_jobs 6 posts = %d staff, kept through the sunrise (%d, %d)" % [cap, want3, want4])
	t.check(w4 == cap, "the sunrise hires to it and the crew fill it again (%d of %d)" % [w4, cap])

func test_crewsim_minister_and_overrule_hold(t) -> void:
	var s = CW._town(SEED, true)
	var c = s.colony
	var e = c.econ
	var bid := _staffed(s)
	t.check(bid != 0 and int(c.building(bid).workers) > 0, "a staffed public farm")
	var cands: Array = e.officials.candidates(Officials.R_LAB)
	t.check(not cands.is_empty(), "a Labour minister can be hired")
	if cands.is_empty() or bid == 0:
		return
	CW._send(s, CE.hire_official(s.tick, "labour", int(cands[0].cand)))
	t.check(e.officials.filled(Officials.R_LAB), "the Labour minister is in office")
	# The minister pulls the lever himself: it reaches the staff count, the news names an official.
	var seq0: int = e.news.seq()
	var oc: Dictionary = CE.set_jobs(s.tick, bid, 0)
	oc["by"] = Officials.R_LAB
	var r1: String = e.apply_command(oc, s)   # as apply_official mid-tick (the tick's sim is the host)
	var want1: int = c.cit_host.pub_staff_want(bid)
	var nw: Array = _jobs_news(e, seq0, bid)
	CW._sunrise(s)
	var want2: int = c.cit_host.pub_staff_want(bid)
	# The player overrules him on that building: the player's count, and the setting is held.
	CW._send(s, CE.set_jobs(s.tick, bid, 5))
	var key := Officials.setting_key(CE.set_jobs(0, bid, 0))
	var held: bool = e.officials.is_held(Officials.R_LAB, key)
	var want3: int = c.cit_host.pub_staff_want(bid)
	var dec: String = e.officials._decide(Officials.R_LAB, CE.set_jobs(s.tick, bid, 0), DE.Cause.OFFICIAL, 0, 0, 0, 0)
	var want4: int = c.cit_host.pub_staff_want(bid)
	CW._sunrise(s)
	var want5: int = c.cit_host.pub_staff_want(bid)
	print("CREWSIM minister: bid=%d r1='%s' want1=%d news=%d want2=%d held=%s key=%s want3=%d dec=%s want4=%d want5=%d" % [
		bid, r1, want1, nw.size(), want2, held, key, want3, dec, want4, want5])
	t.check(r1 == "" and want1 == 0 and want2 == 0, "the minister's set_jobs 0 holds through the sunrise ('%s', %d, %d)" % [r1, want1, want2])
	var by_off := false
	for n in nw:
		by_off = by_off or int(n.cause) == DE.Cause.OFFICIAL
	t.check(by_off, "the news says an official set it (%d records)" % nw.size())
	t.check(held and key == "jobs:%d" % bid, "the player's set_jobs holds %s" % key)
	t.check(want3 == 1, "the player's 5 posts = 1 staff (%d)" % want3)
	t.check(dec == Officials.HELD and want4 == 1 and want5 == 1, "the minister's own decision there is HELD (%s; %d, %d)" % [dec, want4, want5])
	# A building nobody works yet (the hut, no research chosen: 0 of 2): the minister setting it to 0 is still a lever
	# pulled, and the news says so (run 1: the news compared the new count with the staff at work, 0, and said nothing).
	var h := _hut(s)
	var hw0: int = int(c.building(h).workers) if h != 0 else -1
	var hwant0: int = c.cit_host.pub_staff_want(h) if h != 0 else -1
	var seq1: int = e.news.seq()
	var hc: Dictionary = CE.set_jobs(s.tick, h, 0)
	hc["by"] = Officials.R_LAB
	var hr: String = e.apply_command(hc, s) if h != 0 else "no hut"
	var hn: Array = _jobs_news(e, seq1, h)
	var hby := false
	for n in hn:
		hby = hby or int(n.cause) == DE.Cause.OFFICIAL
	print("CREWSIM idle lever: h=%d w0=%d want0=%d r='%s' want=%d news=%d by_off=%s" % [
		h, hw0, hwant0, hr, c.cit_host.pub_staff_want(h) if h != 0 else -1, hn.size(), hby])
	if hw0 == 0 and hwant0 > 0:
		t.check(hr == "" and hby and c.cit_host.pub_staff_want(h) == 0,
			"a 0-staff building set to 0 by the minister: news by an official (%d records)" % hn.size())

func test_crewsim_research_hut_staffs(t) -> void:
	var s = CW._town(SEED, true)
	var c = s.colony
	var h := _hut(s)
	t.check(h != 0, "a public research hut")
	if h == 0:
		return
	c.set_workers(h, 0)
	# No research chosen: the hut cannot work, and its reason says so.
	c.tech.current = ""
	var why0: String = c.cit_host.pub_staff_why(h)
	# A project chosen, nobody holding a School credential: the qualification is the reason.
	var rid := _pick_research(c)
	var sk = c.cit.jobs.sk
	for i in sk.cred.size():
		sk.cred[i] = 0
	var free1 := _free_crew(c)
	var why1: String = c.cit_host.pub_staff_why(h)
	var gaps1: Array = c.cit_host.crew_qual_gaps()
	# One idle grown-up gets a School credential: the sunrise hires them first, the staffing pass posts them.
	var idle: PackedInt32Array = c.cit_host.cit_idle_adults()
	var who: int = int(idle[idle.size() - 1]) if idle.size() > 0 else 0
	if who > 0:
		sk.give_cred(who, DC.CRED_SCHOOL)
	var why2: String = c.cit_host.pub_staff_why(h)
	var crew0: int = c.cit.crew_ids().size()
	CW._sunrise(s)
	var hired: bool = who > 0 and int(c.cit_host.cit_agent(who).get("gov", 0)) == 1
	var crew1: int = c.cit.crew_ids().size()
	for i in HostColony.STAFF_TICKS * 2:
		s.step()
	var w: int = int(c.building(h).workers)
	var at_hut: bool = who > 0 and int(c.cit_host.cit_agent(who).get("b", 0)) == h
	print("CREWSIM hut: h=%d rid=%s why0='%s' free1=%d why1='%s' gaps1=%s idle=%d who=%d why2='%s' crew %d->%d hired=%s w=%d at=%s why3='%s'" % [
		h, rid, why0, free1, why1, gaps1, idle.size(), who, why2, crew0, crew1, hired, w, at_hut, c.cit_host.pub_staff_why(h)])
	t.check(why0.begins_with("No research chosen"), "no research: the reason says so ('%s')" % why0)
	t.check(rid != "", "a research project can be chosen")
	if free1 > 0:
		t.check(why1.begins_with(HostColony.qual_why("research_hut")) and why1.ends_with("Nobody on the crew or out of work has it."),
			"nobody schooled: the qualification is the reason ('%s')" % why1)
	else:
		t.check(why1.begins_with("Every crew member is busy"), "nobody schooled, nobody free: busy ('%s')" % why1)
	var gap := false
	for g in gaps1:
		gap = gap or (int(g[0]) == h and int(g[2]) == 2)
	t.check(gap, "the hut's 2 posts are a qualified gap (%s)" % [gaps1])
	t.check(who > 0, "an idle grown-up to school (%d idle)" % idle.size())
	if free1 > 0:
		t.check(why2.ends_with("hires one who does at sunrise."), "schooled idle grown-up: hired at sunrise ('%s')" % why2)
	t.check(hired, "the sunrise hires the schooled grown-up (crew %d -> %d)" % [crew0, crew1])
	t.check(w > 0 and at_hut, "the hut is staffed by them (%d at work)" % w)

func test_crewsim_save_load(t) -> void:
	var s = CW._town(SEED, true)
	var c = s.colony
	var bid := _staffed(s)
	if bid == 0:
		t.check(false, "a public building with jobs")
		return
	CW._send(s, CE.set_jobs(s.tick, bid, 0))
	var s2 = CW._copy(s)
	t.check(s2.state_hash() == s.state_hash(), "save/load keeps the hash")
	t.check(s2.colony.cit_host.pub_staff_want(bid) == 0, "save/load keeps the count set")
	CW._sunrise(s)
	CW._sunrise(s2)
	t.check(s2.state_hash() == s.state_hash() and int(s2.tick) == int(s.tick), "lockstep across a sunrise after load")
	t.check(s2.colony.cit_host.pub_staff_want(bid) == 0, "the count set survives the sunrise after load")
