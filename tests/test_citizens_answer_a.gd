extends RefCounted
## Citizens "answer A" (lane cit-bal3-ansa): in a self-running-citizens world the PLAYER still runs public works.
## The real Sim with citizens on, a Normal (Chill) landing of 6 families. Once the families have landed Owen, through
## player commands only (the ones the game's build menu, gov screen and building +/- send), places a public farm, a
## shelter and a workshop (sawmill), hires a works crew (`cit_crew`), and staffs the farm and the sawmill with the
## `workers` command (the +/- button). The crew builds the three sites (public sites are the crew's: host_colony
## may_site), then takes the jobs (set_workers hands public jobs to the crew only: host_colony may_staff). Nothing
## staffs a finished public building on its own (only set_workers does: the +/- or researched auto-assign), so the
## printed "auto" workers 10 s after each finish are expected to be 0 and Owen's +/- is part of the answer.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")

const KINDS := ["farm", "shelter", "sawmill"]
const STAFFED := ["farm", "sawmill"]
const CREW := 5                       # 2 farm + 2 sawmill jobs and one spare hand
const SPARE := 20                     # top-up margin per needed good (see the setup comment)
const PRESS_EVERY := 900              # Owen presses + again every 30 s while a public building is short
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
	s.enqueue({"type": "cit_crew", "tick": s.tick, "slots": CREW, "pay": DC.CREW_PAY_DEFAULT})
	while s.tick < PLACE_TICK:
		s.step()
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
	var sent := {}
	var auto_workers := {}               # workers at a public building before Owen's +/- (staffing is his)
	var crew_full_at := -1
	while s.tick < end:
		s.step()
		if s.tick % 30 != 0:
			continue
		var n: int = cit.crew_ids().size()
		if s.tick % 1800 == 0 and OS.get_environment("CIT_CREW_PROBE") == "1":
			var rows: Array = []
			for h in cit.hh.ids():
				var on := 0
				for aid in cit.crew_ids():
					if int(cit.host.cit_agent(aid).get("hh", 0)) == h:
						on += 1
				rows.append("h%d:st%d/%s%s/crew%d" % [h, cit.hh.plan_state[h], cit.hh.plan_kind[h],
					"/STALL" if cit.stalled(h) else "", on])
			print("CITANSA probe t=%d crew=%d active=%d %s" % [s.tick, n, cit.active_projects(), " ".join(rows)])
		if crew_full_at < 0 and n >= CREW:
			crew_full_at = s.tick
		var all_ok := n == CREW
		for k in KINDS:
			var b = s.colony.building(int(ids.get(k, 0)))
			if b == null:
				all_ok = false
				continue
			if b.done and not done_at.has(k):
				done_at[k] = s.tick
			if STAFFED.has(k):
				# Owen presses + 10 s after the finish, and again every PRESS_EVERY while it is short (the + only hands
				# the job to a crew member free at that moment; one who leaves the crew leaves the job).
				var cap := int(Defs.bdef(k).cap)
				if b.done and not sent.has(k) and s.tick >= int(done_at[k]) + 300:
					auto_workers[k] = int(b.workers)
					sent[k] = []
				if sent.has(k) and int(b.workers) < cap and (sent[k].is_empty() or s.tick >= int(sent[k][-1]) + PRESS_EVERY):
					s.enqueue(Commands.set_workers(s.tick, int(b.id), cap))   # the + button
					sent[k].append(s.tick)
				if int(b.workers) < int(Defs.bdef(k).cap):
					all_ok = false
			elif not b.done:
				all_ok = false
		if all_ok:
			break
	var secs := float(s.tick) / Defs.TICK_RATE
	print("CITANSA t=%.0fs done %s crew first full at %s, + pressed at %s, workers before the first + %s" % [secs,
		done_at, crew_full_at, sent, auto_workers])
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
	print("CITANSA wall %d ms" % (Time.get_ticks_msec() - t_start))
