extends RefCounted
## Citizens "answer A" (lane cit-bal3-ansa): in a self-running-citizens world the PLAYER still runs public works.
## The real Sim with citizens on, a Normal (Chill) landing of 6 families. Once the families have landed Owen, through
## player commands only (the ones the game's build menu, gov screen and building +/- send), places a public farm, a
## shelter and a workshop (sawmill) and hires a works crew (`cit_crew`); nothing else. The crew builds the three
## sites (public sites are the crew's: host_colony may_site), then takes the jobs on its own (lane cit-crew2:
## host_colony _staff_step fills open public jobs from free crew, like the old game's auto-assign). Owen's -
## (cit_staff) then holds the farm at 0 and his + puts it back to the cap. The hire is checked too: it calls every family
## to a review at once, and + with no free crew has a reason to show.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")

const KINDS := ["farm", "shelter", "sawmill"]
const STAFFED := ["farm", "sawmill"]
const CREW := 5                       # 2 farm + 2 sawmill jobs and one spare hand
const SPARE := 20                     # top-up margin per needed good (see the setup comment)
const HostColony = preload("res://sim/citizens/host_colony.gd")
const PLACE_TICK := 1800              # Owen places the three sites at minute 1
const LIMIT_MIN := 12                 # give up 12 game minutes after placing

## Top-left tile near `near` where `kind` fits with a free walkway ring around it (tests/test_qafix.gd _spot), not
## overlapping `taken` footprints (+ ring) of sites already chosen this tick.
func _spot(s, kind: String, near: Vector2i, taken: Array) -> Vector2i:
	var sz: Vector2i = Defs.BUILDINGS[kind].size
	for off: Vector2i in Colony._rings(24):
		var x: int = near.x + off.x
		var y: int = near.y + off.y
		if s.placement_error(kind, x, y) != "":
			continue
		var r := Rect2i(x - 1, y - 1, sz.x + 2, sz.y + 2)
		var ok := true
		for q: Rect2i in taken:
			if q.intersects(r):
				ok = false
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not s.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			taken.append(r)
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

func test_citizens_answer_a_public_works(t) -> void:
	var keep: Array = []
	var t_start := Time.get_ticks_msec()
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	keep.append(s)
	s.new_game(1)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	var cit = s.colony.cit
	while cit.household_ids().size() == 0 and s.tick < 1800:   # the landing party arrives
		s.step()
	t.check(cit.household_ids().size() > 0, "the families landed by tick %d" % s.tick)
	# Owen hires the works crew as the families land (gov screen: Works crew), then lets the first minute run: the
	# shelter grants (law on by default) pay the first family shelters out of the public stock.
	t.check(HostColony.no_crew_reason(s.colony) == HostColony.NO_CREW, "+ with no crew hired says why: '%s'" %
		HostColony.no_crew_reason(s.colony))
	var hire_tick: int = s.tick
	s.enqueue({"type": "cit_crew", "tick": s.tick, "slots": CREW, "pay": DC.CREW_PAY_DEFAULT})
	s.step()
	# Lane cit-crew2: posting places calls every family to a review now (citizens _crew_call), not at its next 2-minute
	# clock review: all but the one already reviewed this tick are queued.
	t.check(cit._evq.size() + 1 >= cit.household_ids().size(), "the hire queued a review for every family: %s of %d" % [
		cit._evq, cit.household_ids().size()])
	var crew_full_at := -1
	while s.tick < PLACE_TICK:
		s.step()
		if crew_full_at < 0 and cit.crew_ids().size() >= CREW:
			crew_full_at = s.tick
	# Measured, not asserted at the landing: the families' own first shelters and food by hand are worth more to them
	# than 5 meals a day (their notes), so the places fill as those finish (see the main loop's crew_full_at).
	print("CITANSA crew hired at tick %d: %d of %d by minute 1" % [hire_tick, cit.crew_ids().size(), CREW])
	# Setup by hand (the only one): by minute 1 the shelter grants have spent most of the landing's public logs, so the
	# public stockpile is topped up to what the three sites cost plus SPARE of each (a later grant can still draw on it
	# before the crew has hauled it all); the test is about the crew, not the landing's purse. Same ledger move as
	# sandbox.top_up (stock + a public claim).
	var need := []
	need.resize(Defs.RES_COUNT)
	need.fill(0)
	for k in KINDS:
		var cost: Array = Defs.bdef(k).cost
		for r in mini(cost.size(), Defs.RES_COUNT):
			need[r] += int(cost[r]) + (SPARE if int(cost[r]) > 0 and need[r] == 0 else 0)
	var topped := {}
	for r in Defs.RES_COUNT:
		var have: int = int(cit.pub[r])
		if have < int(need[r]):
			cit.deposit(0, r, int(need[r]) - have)
			s.colony.stock[r] += int(need[r]) - have
			topped[Defs.RES_NAMES[r]] = int(need[r]) - have
	print("CITANSA topped up the public stock: %s" % topped)
	# Owen's commands: the three public sites.
	var taken: Array = []
	var ids := {}
	for k in KINDS:
		var p := _spot(s, k, s.colony.home, taken)
		t.check(p.x != -1, "a spot for the %s" % k)
		var before: int = s.colony.next_id
		s.enqueue(Commands.place(s.tick, k, p.x, p.y))
		s.step()
		var b = s.colony.building(before)
		t.check(b != null and String(b.kind) == k, "the %s was placed at %s" % [k, p])
		if b != null:
			ids[k] = int(b.id)
	var end: int = s.tick + LIMIT_MIN * 60 * Defs.TICK_RATE
	var done_at := {}
	var staffed_at := {}                 # the crew staffed it on its own (no + pressed)
	var held := {}                       # Owen's - on the farm: tick, then the workers seen while held
	var held_max := -1
	var refill_at := -1
	var idle_from := -1                  # free crew past the keep beside an open public job, since this tick
	var idle_most := 0
	while s.tick < end:
		s.step()
		if s.tick % 30 != 0:
			continue
		var n: int = cit.crew_ids().size()
		if crew_full_at < 0 and n >= CREW:
			crew_full_at = s.tick
		var free := 0
		for aid in cit.crew_ids():
			var ca = s.colony.agent(int(aid))
			if ca != null and HostColony._free_crew(ca):
				free += 1
		var open_job := false
		for b in s.colony.buildings:
			if b.done and int(b.get("own", 0)) == 0 and int(b.workers) < int(s.colony.cit_host.held.get(int(b.id),
					int(Defs.bdef(b.kind).cap))):
				open_job = true
		if free > s.colony.cit_host.staff_keep() and open_job:
			if idle_from < 0:
				idle_from = s.tick
			idle_most = maxi(idle_most, s.tick - idle_from)
		else:
			idle_from = -1
		if s.tick % 1800 == 0 and OS.get_environment("CIT_CREW_PROBE") == "1":
			var rows: Array = []
			for h in cit.hh.ids():
				var on := 0
				for aid in cit.crew_ids():
					if int(cit.host.cit_agent(aid).get("hh", 0)) == h:
						on += 1
				rows.append("h%d:st%d/%s/crew%d" % [h, cit.hh.plan_state[h], cit.hh.plan_kind[h], on])
			print("CITANSA probe t=%d crew=%d active=%d %s" % [s.tick, n, cit.active_projects(), " ".join(rows)])
		var all_ok := n == CREW and refill_at >= 0
		for k in KINDS:
			var b = s.colony.building(int(ids.get(k, 0)))
			if b == null:
				all_ok = false
				continue
			if b.done and not done_at.has(k):
				done_at[k] = s.tick
			if STAFFED.has(k):
				var cap := int(Defs.bdef(k).cap)
				if b.done and not staffed_at.has(k) and int(b.workers) >= cap:
					staffed_at[k] = s.tick
				if int(b.workers) < cap:
					all_ok = false
			elif not b.done:
				all_ok = false
		# Owen's -: once the farm is staffed, he sets it to 0 for 30 s (auto must not refill it), then + to the cap.
		var fb = s.colony.building(int(ids.get("farm", 0)))
		if fb != null and staffed_at.has("farm") and held.is_empty():
			s.enqueue({"type": "cit_staff", "tick": s.tick, "id": int(fb.id), "n": 0})
			held["at"] = s.tick
		elif not held.is_empty() and refill_at < 0:
			if s.tick > int(held.at) + 30:
				held_max = maxi(held_max, int(fb.workers))
			if s.tick >= int(held.at) + 900:
				s.enqueue({"type": "cit_staff", "tick": s.tick, "id": int(fb.id), "n": int(Defs.bdef("farm").cap)})
				refill_at = s.tick
		if all_ok:
			break
	var secs := float(s.tick) / Defs.TICK_RATE
	print("CITANSA crew first full at tick %d (%.1f game min after the hire)" % [crew_full_at,
		float(crew_full_at - hire_tick) / (60 * Defs.TICK_RATE) if crew_full_at >= 0 else -1.0])
	print("CITANSA t=%.0fs done %s staffed by the crew on its own at %s, farm held at 0 from %s (most seen %d), + at %d" % [
		secs, done_at, staffed_at, held.get("at", -1), held_max, refill_at])
	for k in STAFFED:
		t.check(staffed_at.has(k), "the crew staffed the public %s on its own: done %s, full %s" % [k,
			done_at.get(k, "never"), staffed_at.get(k, "never")])
	t.check(idle_most <= 2 * HostColony.STAFF_TICKS + 30, "free crew never waited over 10 s beside an open public job: %d ticks" % idle_most)
	t.check(held_max == 0, "Owen's - holds the farm at 0 (auto never refilled it): most seen %d" % held_max)
	t.check(refill_at >= 0, "Owen's + put the farm back to its cap")
	var crew_ids: PackedInt32Array = cit.crew_ids()
	for k in KINDS:
		var b = s.colony.building(int(ids.get(k, 0)))
		t.check(b != null and b.done, "the public %s is finished: %s" % [k, done_at.get(k, "never")])
		t.check(b != null and int(b.get("own", 0)) == 0, "the %s is public (own %s)" % [k,
			b.get("own", 0) if b != null else "-"])
	t.check(crew_ids.size() == CREW and cit.gov.crew_slots == CREW, "the crew is the %d hired: %d (slots %d)" % [CREW,
		crew_ids.size(), cit.gov.crew_slots])
	for k in STAFFED:
		var b = s.colony.building(int(ids.get(k, 0)))
		var on := 0
		var crew_on := 0
		for a in s.colony.agents:
			if b != null and int(a.b) == int(b.id):
				on += 1
				if crew_ids.has(int(a.id)) and int(a.get("gov", 0)) == 1:
					crew_on += 1
		t.check(b != null and on > 0 and crew_on == on and int(b.workers) == on,
			"the %s is staffed by the crew: %d of %d workers are crew (b.workers %d)" % [k, crew_on, on,
			int(b.workers) if b != null else -1])
	t.check(cit.check_ledger() == "", "claims ledger: %s" % cit.check_ledger())
	# Lane cit-crew2: a public site the public stock cannot pay for. Owen places a storage (40 logs) once the public
	# logs are short of it; free crew gathers the shortfall (host_colony _crew_gather) and builds it.
	var logs_have: int = mini(int(s.colony.stock[Defs.Res.LOGS]) - int(s.colony.stock_reserved[Defs.Res.LOGS]),
		cit.held(0, Defs.Res.LOGS))
	var logs_cost: int = int(Defs.bdef("storage").cost[Defs.Res.LOGS])
	t.check(logs_have < logs_cost, "the public logs (%d) are short of a storage (%d)" % [logs_have, logs_cost])
	var sp := _spot(s, "storage", s.colony.home, taken)
	var sid: int = s.colony.next_id
	s.enqueue(Commands.place(s.tick, "storage", sp.x, sp.y))
	s.step()
	var placed_at: int = s.tick
	var short_done := -1
	var trace := []
	while s.tick < placed_at + 8 * 60 * Defs.TICK_RATE:
		s.step()
		var sb = s.colony.building(sid)
		if sb != null and sb.done:
			short_done = s.tick
			break
		if (s.tick - placed_at) % (60 * Defs.TICK_RATE) == 0 and sb != null:
			var kinds := {}
			for aid in cit.crew_ids():
				var ca = s.colony.agent(int(aid))
				if ca != null:
					var kk := "%s%s" % [String(ca.task.get("k", "-")), "@" if int(ca.b) != 0 else ""]
					kinds[kk] = int(kinds.get(kk, 0)) + 1
			trace.append("pub %d del %d inc %d crew %s" % [cit.held(0, Defs.Res.LOGS), int(sb.delivered[Defs.Res.LOGS]),
				int(sb.incoming[Defs.Res.LOGS]), str(kinds)])
	print("CITANSA short site trace: %s" % str(trace))
	var sb2 = s.colony.building(sid)
	print("CITANSA short site: storage placed at %d with %d public logs, done at %d (delivered %s)" % [placed_at,
		logs_have, short_done, int(sb2.delivered[Defs.Res.LOGS]) if sb2 != null else -1])
	var free_crew := 0
	for aid in cit.crew_ids():
		var ca = s.colony.agent(int(aid))
		if ca != null and HostColony._free_crew(ca):
			free_crew += 1
	print("CITANSA short site end: room_for logs %d, storage free %d of %d, crew %d free %d keep %d, crew_gather %d" % [
		s.colony.room_for(Defs.Res.LOGS), s.colony.storage_free(), s.colony.capacity(), cit.crew_ids().size(), free_crew,
		s.colony.cit_host.staff_keep(), s.colony.cit_host._crew_gather()])
	# Measured, not a speed bar: lane cit-crew2 saw 21 of 40 logs in 8 minutes (half the crew free, gathering by hand).
	t.check(sb2 != null and int(sb2.get("own", 0)) == 0 and int(sb2.delivered[Defs.Res.LOGS]) > logs_have,
		"the crew gathered logs the public did not have for the short storage: delivered %d, public had %d" % [
		int(sb2.delivered[Defs.Res.LOGS]) if sb2 != null else -1, logs_have])
	t.check(cit.check_ledger() == "", "claims ledger after the short site: %s" % cit.check_ledger())
	print("CITANSA wall %d ms" % (Time.get_ticks_msec() - t_start))
