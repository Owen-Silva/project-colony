extends RefCounted
## Lane cit-progress (QA 12-10: real-input play runs with citizens ON reached 0 techs in 180 min on seeds 1, 7 and 11).
## The stage 3 brain (S3Player, the one the play driver turns into real input) plays a citizens world on default
## settings. Quick (the suite): seed 7 Chill, 25 min: the start crew volunteers and the player's first public site is
## built. Full (COLONY_CIT_PROGRESS=1): seeds 1 Peaceful, 7 Chill, 11 Hard to 180 min (COLONY_CIT_PROGRESS_MIN),
## each must reach its first tech; CITPROG lines carry the milestones and a minute-by-minute trace every 15 min;
## then the Developed-town sandbox (QA F3) prints who staffs what for 60 min (CITSBX lines). COLONY_CIT_PROGRESS_SEED
## picks seeds (e.g. "1,11"; "sbx" = the sandbox trace); tools/qa/cloud_cit_progress.sh runs them in parallel.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const S3 = preload("res://tests/test_stage3_pacing.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const R = Defs.Res
const TPM := 1800

func _full() -> bool:
	return OS.get_environment("COLONY_CIT_PROGRESS") == "1"

static func _player(sd: int, diff: int):
	Sim.citizens_new_worlds = true
	var p = S3.S3Player.new(sd, diff)
	Sim.citizens_new_worlds = false
	return p

## Plays `minutes` game minutes a minute at a time; returns the milestones (game minutes) and the end state.
static func _play(p, minutes: int, tag: String, trace_every: int) -> Dictionary:
	var c = p.s.colony
	var mile := {}
	for m in minutes:
		p.run(TPM, "")
		var gm := m + 1
		var cr: Dictionary = UiApi.crew(p.s)
		if not mile.has("crew_1") and int(cr.get("hired", 0)) > 0:
			mile["crew_1"] = gm
		if not mile.has("crew_start") and int(cr.get("hired", 0)) >= HostColony.START_CREW:
			mile["crew_start"] = gm
		for b in c.buildings:
			if not b.done or int(b.get("own", 0)) != 0 or b.kind == "crate":
				continue
			if not mile.has("pub_built"):
				mile["pub_built"] = gm
			if b.kind == "research_hut" and not mile.has("hut"):
				mile["hut"] = gm
		if not mile.has("research"):
			for k in c.tech.points:
				if int(c.tech.points[k]) > 0:
					mile["research"] = gm
					break
		if not mile.has("first_tech") and not c.tech.done.is_empty():
			mile["first_tech"] = gm
			mile["first_tech_id"] = str(c.tech.done.keys()[0])
		if c.produced[R.PLANKS] > 0 and not mile.has("planks"):
			mile["planks"] = gm
		if c.produced[R.CLOTH] > 0 and not mile.has("cloth"):
			mile["cloth"] = gm
		if c.produced[R.IRON] > 0 and not mile.has("iron"):
			mile["iron"] = gm
		if trace_every > 0 and gm % trace_every == 0:
			print("CITPROG %s t=%d %s" % [tag, gm, _state(p)])
	return mile

static func _state(p) -> String:
	var c = p.s.colony
	var cr: Dictionary = UiApi.crew(p.s)
	var pub_done := []
	var pw := 0
	var pcap := 0
	for b in c.buildings:
		if int(b.get("own", 0)) != 0 or b.kind == "crate":
			continue
		if b.done:
			pub_done.append("%s:%d" % [b.kind, int(b.workers)])
			pw += int(b.workers)
			pcap += int(Defs.bdef(b.kind).get("cap", 0))
	var sites := []
	for st in UiApi.public_sites(p.s):
		var b = c.building(int(st.id))
		var dl := []
		for r in Defs.RES_COUNT:
			var need := int(Defs.bdef(b.kind).cost[r])
			if need > 0:
				dl.append("%d/%d" % [int(b.delivered[r]), need])
		sites.append("%s#%d[%s]p%d" % [st.kind, int(st.id), ",".join(dl), int(st.progress)])
	var fam_sites := 0
	for b in c.buildings:
		fam_sites += int(not b.done and int(b.get("own", 0)) != 0)
	var next := ""
	for i in S3.TB.PLAN.size():
		if not p.ids.has(i):
			next = String(S3.TB.PLAN[i][0])
			break
	return ("pop=%d crew=%d/%d pay=%d raises=%d pay_raises=%d crew_cuts=%d stores=%d pub_workers=%d/%d idle=%d food_pub=%d logs_pub=%d "
		+ "stone_pub=%d planks_pub=%d stock=%d/%d room_logs=%d fam_sites=%d next=%s techs=%s cur=%s pub=%s sites=%s why=%s") % [
		c.population(), int(cr.get("hired", 0)), int(cr.get("slots", 0)), int(cr.get("pay", 0)), int(p.crew_raises),
		int(p.pay_raises), int(p.crew_cuts), int(p.stores), pw, pcap,
		c.idle_count(), int(c.cit.held(0, R.FOOD)), int(c.cit.held(0, R.LOGS)), int(c.cit.held(0, R.STONE)),
		int(c.cit.held(0, R.PLANKS)), c.stock_total(), c.capacity(), c.room_for(R.LOGS), fam_sites, next,
		str(c.tech.done.keys()), String(c.tech.current), ",".join(pub_done), ";".join(sites), _crew_why(c)]

## The newest family note that weighed the works crew (lowest family id first): why places sit empty.
static func _crew_why(c) -> String:
	var hh = c.cit.hh
	for hid in hh.ids():
		var q: PackedStringArray = hh.reasons[hid]
		for i in range(q.size() - 1, -1, -1):
			if q[i].contains("works crew"):
				return "F%d:%s" % [hid, q[i]]
	return "-"

# --- Tests ---------------------------------------------------------------------------------------

func test_cit_progress_quick(t) -> void:
	var p = _player(7, Defs.Difficulty.CHILL)
	var c = p.s.colony
	t.check(c.cit != null and int(UiApi.crew(p.s).slots) == HostColony.START_CREW,
		"a new citizens world opens with %d crew places: %s" % [HostColony.START_CREW, str(UiApi.crew(p.s))])
	var mile := _play(p, 25, "quick s7 Chill", 0)
	print("CITPROG quick s7 Chill 25m %s | %s" % [mile, _state(p)])
	t.check(mile.has("crew_1"), "seed 7 Chill: a family member joins the works crew within 25 min")
	t.check(mile.has("pub_built"), "seed 7 Chill: the player's first public site is built within 25 min")

## Item (b): the crew emptying says so in the town log (the public buildings stop and nothing else tells the player).
func test_cit_progress_crew_empty_logged(t) -> void:
	var p = _player(1, Defs.Difficulty.CHILL)
	var s = p.s
	var cit = s.colony.cit
	while cit.household_ids().size() == 0 and s.tick < 600:
		s.step()
	var aid := -1
	for a in s.colony.agents:
		if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0:
			aid = int(a.id)
			break
	t.check(aid > 0 and int(cit.gov.crew_slots) > 0, "a landing adult (%d) and crew places (%d)" % [aid, int(cit.gov.crew_slots)])
	if aid <= 0:
		return
	for x in Array(cit.crew_ids()):
		cit.set_job(int(x), DC.Job.NONE, 0)
	cit.set_job(aid, DC.Job.CREW, 0)
	cit.set_job(aid, DC.Job.NONE, 0)
	var said := false
	for line in cit.town_log(DC.LOG_KEPT):
		said = said or String(line).contains("works crew is empty")
	t.check(said and cit.crew_ids().is_empty(), "the last crew member leaving logs 'works crew is empty': %s" % str(cit.town_log(3)))

func test_cit_progress_full(t) -> void:
	if not _full():
		print("SKIP test_cit_progress.gd:test_cit_progress_full (COLONY_CIT_PROGRESS=1 runs it)")
		return
	var minutes := int(OS.get_environment("COLONY_CIT_PROGRESS_MIN"))
	if minutes <= 0:
		minutes = 180
	var runs := [[1, Defs.Difficulty.PEACEFUL, "Peaceful"], [7, Defs.Difficulty.CHILL, "Chill"], [11, Defs.Difficulty.HARD, "Hard"]]
	var only := OS.get_environment("COLONY_CIT_PROGRESS_SEED")
	for r in runs:
		if only != "" and not Array(only.split(",")).has(str(r[0])):
			continue
		var t0 := Time.get_ticks_msec()
		var p = _player(int(r[0]), int(r[1]))
		var tag := "s%d %s" % [int(r[0]), String(r[2])]
		var mile := _play(p, minutes, tag, 15)
		print("CITPROG END %s %dm cpu=%ds deaths=%d miles=%s | %s" % [tag, minutes, (Time.get_ticks_msec() - t0) / 1000,
			int(p.deaths), mile, _state(p)])
		t.check(mile.has("first_tech"), "%s: first tech within %d min (miles %s)" % [tag, minutes, mile])
	if only == "" or Array(only.split(",")).has("sbx"):
		_sandbox_f3()

## QA F3 (sandbox Developed town, citizens ON, s7: the woodcutter and sawmill "Nobody works here yet" with a crew of
## 4): who staffs what, with no player, over 60 min.
func _sandbox_f3() -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(7)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	var c = s.colony
	for m in 61:
		if m % 15 == 0:
			var jobs := {}
			for a in c.agents:
				var k := "j%d%s" % [int(a.get("job", 0)), "w" if int(a.b) != 0 else ""]
				jobs[k] = int(jobs.get(k, 0)) + 1
			var pub := []
			var fam := []
			for b in c.buildings:
				var cap := int(Defs.bdef(b.kind).get("cap", 0))
				if not b.done or cap <= 0:
					continue
				var e := "%s#%d:%d/%d" % [b.kind, int(b.id), int(b.workers), cap]
				if int(b.get("own", 0)) == 0:
					pub.append(e)
				else:
					fam.append(e + "o%d" % int(b.get("own", 0)))
			print("CITSBX t=%d pop=%d idle=%d crew=%s keep=%d jobs=%s pub=%s fam=%s" % [m, c.population(), c.idle_count(),
				str(UiApi.crew(s)), int(c.cit_host.staff_keep()), jobs, ",".join(pub), ",".join(fam)])
		for i in TPM:
			s.step()
