extends RefCounted
## Stage 3 pacing (DESIGN "Pacing targets", Chill, a new game), measured with a scripted good player at human pace:
## first iron within about 25 min of starting stage 3 research, the first powered machine shop part at about 60-90 min
## of total play, then 10 game min hands-off where the targets keep the chain running.
## The player is test_balance.gd's human-paced Player (PLAN, think loop, hand gathering, deposits) for stages 1-2; once
## the cloth chain runs it starts stage 3 with real commands only (no cheats, no debug_complete): a research hut, the
## queue mining -> smelting -> power -> machining (+ work orders, logistics), mines on the nearest iron and coal
## deposits, a smelter, a coal generator + pole + machine shop, staffed; targets / restock / auto-assign once researched.
## Like a human it then also runs the workforce: stage 1-2 buildings whose goods pile up lend their worker to stage 3
## (LEND), miners come off by hand before targets exist (HAND_PARK), another storage goes up when space runs out, and
## the hero stops chopping by hand once logs pile up. Stage 1-2 numbers are the balance lane's; only the stage 3 block
## of defs.gd / tech.gd costs are this lane's to tune.
## Quick run (default, < 5 s): seed 1 Chill, the first few minutes with the stage 3 player plugged in, and the deposits
## it would mine. Full run (seeds 1-3 on Chill, about 2 game hours each): COLONY_S3PACE=1, or tools/cloud_s3pacing.sh
## through cloudtest. One "S3PACE ..." line per run. Tuning env: COLONY_S3PACE_SEED (seeds, e.g. 1,3), COLONY_S3PACE_TRACE
## (timeline row every N game min), COLONY_S3PACE_CAP (stop stage 3 after N game min).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const TB = preload("res://tests/test_balance.gd")
const Power = preload("res://sim/power.gd")
const Automation = preload("res://sim/automation.gd")
const R = Defs.Res

## Target windows (game minutes; DESIGN stage 3 pacing).
const IRON_AFTER_MAX := 25.0           # first iron, minutes after research starts
const SHOP_WIN := [60.0, 90.0]         # first part from a powered machine shop, minutes of total play
const HANDS_OFF_TICKS := 30 * 60 * 10
const CAP_TICKS := 30 * 60 * 150       # give up on stage 3 after this much total play

## Stage 3 build order: [name, kind, workers]. Mines go on the nearest deposit of their kind; the pole goes where it
## reaches both the generator and the machine shop.
const PLAN3 := [
	["hut", "research_hut", 2], ["mine_iron", "mine", 2], ["mine_coal", "mine", 2], ["smelter", "smelter", 2],
	["gen", "coal_generator", 1], ["shop", "machine_shop", 2], ["pole", "power_pole", 0],
]
const STAFF_ORDER := ["hut", "mine_coal", "mine_iron", "smelter", "gen", "shop"]
const RESEARCH := ["smelting", "work_orders", "machining", "logistics"]   # queue_add pulls in mining, power
## A human running stage 3 moves workers off stage 1-2 buildings whose goods are piled up: kind -> [res, lend at or
## above, take back below] (meals for food kinds). One worker per think, only while a stage 3 building is short.
const LEND := {"woodcutter": [R.LOGS, 80, 40], "forager": [-1, 12, 6], "quarry": [R.STONE, 60, 15],
	"mason": [R.CUT_STONE, 30, 8], "sawmill": [R.PLANKS, 60, 25], "mill": [-1, 15, 8], "bakery": [-1, 15, 8],
	"farm": [-1, 15, 8]}
const LEND_ORDER := ["woodcutter", "mill", "bakery", "forager", "farm", "quarry", "mason", "sawmill"]   # never the cloth chain
## Before Work orders (no targets yet) a human takes miners / smelters off by hand once their goods pile up:
## [park at or above, restaff below].
const HAND_PARK := [80, 40]
const STORE_SLACK := 60                 # build another storage when free space drops under this
const HOARD_LOGS := 150                 # past this the hero stops chopping by hand (stone, or rests)

## Targets once Work orders is in: building name -> storage amount of its output.
const TARGETS := {"mine_iron": 40, "mine_coal": 60, "smelter": 40}
const UiApi = preload("res://sim/citizens/ui_api.gd")
const CREW_EVERY := 900                 # citizens: at most one more works crew place a half game minute
const CREW_SITE_HANDS := 2              # citizens: crew places kept for the public sites on top of the public jobs
const CREW_WAIT := 7200                 # citizens: places left empty this long (2 family review rounds) -> raise the pay
const CREW_PAY_STEP := 2                # citizens: meals a day added per raise (the screen's + button, clicked twice)
const CREW_PAY_DAYS := 3                # citizens: raise only while the public food pays the whole crew this many days
## Lane cit-progress-2 (diag run 3: s7 pay 13 x 8 crew = 104 meals a day against ~33 a day of public farm + forager
## output; the public food ran 279 -> 8 in 45 min, the crew could no longer be paid and left, and with no public food
## nobody rejoins at any pay: choices.gd _crew_pay_can caps the pay at public food / crew). What a player does when the
## sunrise pay drains the stock: cut the pay back toward the default, then cut places, before it runs out.
const CREW_LOW_DAYS := 2                # citizens: public food under this many days of the crew's pay -> cut back
const CREW_CUT_WAIT := 3600             # citizens: at most one cut every 2 game minutes (a fifth of a day: see it bite)
const CREW_PAY_FLOOR := 5               # citizens: never below the default pay (defs_cit.gd CREW_PAY_DEFAULT)
const CREW_SLOTS_FLOOR := 3             # citizens: never below the starting crew (host_colony.gd START_CREW)

func _quick_only() -> bool:
	return OS.get_environment("COLONY_S3PACE") != "1"

# --- Tests ---------------------------------------------------------------------------------------

func test_s3pace_quick(t) -> void:
	var p := S3Player.new(1, Defs.Difficulty.CHILL)
	p.run(30 * 60 * 3, "")
	var iron: Dictionary = p.nearest_deposit(Defs.Deposit.IRON)
	var coal: Dictionary = p.nearest_deposit(Defs.Deposit.COAL)
	print("S3PACE quick seed=1 t=%.1fm iron_dep=%s coal_dep=%s" % [p.s.tick / 1800.0, iron.get("id", -1), coal.get("id", -1)])
	t.check(not iron.is_empty() and not coal.is_empty(), "seed 1: iron and coal deposits within the colony radius")
	t.check(p.deaths == 0, "seed 1 Chill: %d deaths in the first 3 min" % p.deaths)
	t.check(p.s.colony.tech.current == "", "no research before the cloth chain")

func test_s3pace_full(t) -> void:
	if _quick_only():
		print("SKIP test_stage3_pacing.gd:test_s3pace_full (COLONY_S3PACE=1 or tools/cloud_s3pacing.sh runs it)")
		return
	var seeds: Array = [1, 2, 3]
	var only := OS.get_environment("COLONY_S3PACE_SEED")
	if only != "":
		seeds = Array(only.split(",")).map(func(x): return int(x))
	for sd in seeds:
		var t0 := Time.get_ticks_msec()
		var p := S3Player.new(sd, Defs.Difficulty.CHILL)
		p.trace_every = int(OS.get_environment("COLONY_S3PACE_TRACE")) * 1800
		var m: Dictionary = p.play()
		m["cpu_s"] = (Time.get_ticks_msec() - t0) / 1000
		print("S3PACE seed=%d diff=Chill research_start=%sm first_iron=%sm (+%sm) powered_shop=%sm hands_off_parts=%s hands_off_iron=%s total=%sm | %s" % [
			sd, m.research_start, m.first_iron, m.iron_after, m.powered_shop, m.hands_off_parts, m.hands_off_iron, m.total, m])
		var tag := "seed %d Chill" % sd
		if m.cloth is String:
			t.check(false, "%s: no cloth in %s min (the research hut needs it), so stage 3 never starts" % [tag, m.total])
			continue
		t.check(m.first_iron is float and m.iron_after <= IRON_AFTER_MAX, "%s: first iron %s min after research start, want <= %s" % [tag, m.iron_after, IRON_AFTER_MAX])
		t.check(m.powered_shop is float and m.powered_shop >= SHOP_WIN[0] and m.powered_shop <= SHOP_WIN[1],
			"%s: first powered part at %s min, want %s" % [tag, m.powered_shop, SHOP_WIN])
		t.check(m.hands_off_parts > 0 and m.hands_off_late_parts > 0, "%s: hands-off parts %s (last 5 min %s)" % [tag, m.hands_off_parts, m.hands_off_late_parts])
		t.check(m.hands_off_iron > 0, "%s: hands-off iron %s" % [tag, m.hands_off_iron])
		t.check(m.deaths == 0, "%s: %d deaths" % [tag, m.deaths])

# --- The stage 3 player --------------------------------------------------------------------------

class S3Player extends TB.Player:
	var ids3 := {}               # PLAN3 name -> building id
	var staffed3 := {}
	var queued := false
	var rules := {}              # rule tag -> true once sent
	var hands_off := false
	var hero_us := 0            # CPU spent in the scripted hero (trace: is the player or the sim slow?)
	var stores := 0              # extra storages the stage 3 player built
	var hand_parked := {}        # PLAN3 name -> true: workers taken off by hand (no targets yet)
	var s3_events: Array = []
	var crew_at := -CREW_EVERY   # citizens: tick of the last works crew order
	var crew_raises := 0
	var pay_raises := 0          # citizens: crew pay raises (places sat empty: the screen's hint says raise the pay)
	var crew_open_at := -1       # citizens: tick the crew was first seen short of its places (-1 = full)
	var pay_cuts := 0            # citizens: pay cut back / places cut while the public food ran low (lane cit-progress-2)
	var cut_at := -CREW_CUT_WAIT

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)

	## Stages 1-2 until the cloth chain, stage 3 until a powered part, then 10 min hands-off. Returns the metrics.
	func play() -> Dictionary:
		var cap := int(OS.get_environment("COLONY_S3PACE_CAP"))   # game minutes (tuning runs); 0 = CAP_TICKS
		run(cap * 1800 if cap > 0 else CAP_TICKS, "parts")
		var out := {}
		var p0: int = s.colony.produced[R.PARTS]
		var i0: int = s.colony.produced[R.IRON]
		var mid := -1
		if first.has("parts"):
			hands_off = true
			if s.colony.tech.rule_unlocked("logistics"):
				s.enqueue(Commands.auto_assign(s.tick, true))
			run(HANDS_OFF_TICKS / 2, "")
			mid = s.colony.produced[R.PARTS]
			run(HANDS_OFF_TICKS / 2, "")
		var m := metrics()
		for k in ["s3_begin", "research_start", "first_iron", "parts"]:
			m[k] = snappedf(first[k] / 1800.0, 0.1) if first.has(k) else "never"
		m["powered_shop"] = m.parts
		m["iron_after"] = snappedf((first.first_iron - first.research_start) / 1800.0, 0.1) \
			if first.has("first_iron") and first.has("research_start") else 999.0
		m["hands_off_parts"] = s.colony.produced[R.PARTS] - p0 if mid >= 0 else 0
		m["hands_off_late_parts"] = s.colony.produced[R.PARTS] - mid if mid >= 0 else 0
		m["hands_off_iron"] = s.colony.produced[R.IRON] - i0 if mid >= 0 else 0
		m["total"] = snappedf(s.tick / 1800.0, 0.1)
		m["parts_stock"] = s.colony.stock[R.PARTS]
		m["stores"] = stores
		m["tech"] = s.colony.tech.current
		var st := []
		for name in PLAN3:
			var b = s.colony.building(ids3.get(name[0], 0))
			if b != null:
				st.append("%s:%s/%d" % [name[0], s.colony.building_status(b), int(b.workers)])
		m["s3"] = st
		return m

	func _note() -> void:
		super._note()
		var c = s.colony
		if not first.has("first_iron") and c.produced[R.IRON] > 0:
			first["first_iron"] = s.tick
		if not first.has("parts") and c.produced[R.PARTS] > 0:
			var shop = c.building(ids3.get("shop", 0))
			if shop != null and int(shop.get("pw", 0)) > 0:
				first["parts"] = s.tick
		if trace_every > 0:
			for e in s.events:
				var line := str(e)
				if line.contains("locked") or line.contains("Research") or line.contains("deposit") or line.contains("can't"):
					if not s3_events.has(line):
						s3_events.append(line)
						print("    ev t=%.1f %s" % [s.tick / 1800.0, line])

	func _trace() -> void:
		super._trace()
		var c = s.colony
		var st := ""
		for name in PLAN3:
			var b = c.building(ids3.get(name[0], 0))
			if b != null:
				st += " %s[%s w%d]" % [name[0], c.building_status(b) if b.done else "site", int(b.workers)]
		var w12 := ""
		for i in TB.PLAN.size():
			var pb = c.building(ids.get(i, 0))
			if pb != null and pb.done and int(Defs.bdef(pb.kind).cap) > 0:
				w12 += " %s%d%s" % [pb.kind.substr(0, 2), int(pb.workers), "" if not parked.has(i) else ("p" if parked[i] is bool else str(parked[i]).substr(0, 1))]
		for b in c.buildings:
			if b.kind == "ranch" and b.done:
				w12 += " ranch[%s herd=%d]" % [c.building_status(b), int(b.get("herd", 0))]
		print("      w12%s wool=%d ms=%d hero_ms=%d" % [w12, c.stock[R.WOOL], Time.get_ticks_msec(), hero_us / 1000])
		print("      s3 tech=%s(%d) ore=%d coal=%d iron=%d parts=%d cloth=%d idle=%d%s" % [c.tech.current, c.tech.progress(c.tech.current),
			c.stock[R.IRON_ORE], c.stock[R.COAL], c.stock[R.IRON], c.stock[R.PARTS], c.stock[R.CLOTH], c.idle_count(), st])

	# --- Decisions ---

	func _hero() -> void:
		if not hands_off:
			var t0 := Time.get_ticks_usec()
			super._hero()
			hero_us += Time.get_ticks_usec() - t0
			return
		if s.hero_down > 0:
			return
		if s.shelter_call():
			_walk_to_goals(_warm_goals())
		else:
			_move(Vector2i.ZERO)

	func _think() -> void:
		if hands_off:
			return
		if s.colony.cit != null:
			_cit_store()
			_cit_crew()
		if first.has("cloth"):
			# From here the stage 3 player staffs: Player only re-staffs a parked quarry / sawmill when stone or
			# planks run low (PARK); buildings it hasn't staffed yet wait for _lend's rules.
			for i in TB.PLAN.size():
				if ids.has(i) and not staffed.has(i) and not parked.has(i):
					parked[i] = "hold"
			_forget_refused()
			if _place3():
				return
		super._think()
		if first.has("cloth"):
			_lend()
			_staff3()
			_rules3()

	## Lane cit-progress, citizens worlds: another storage as soon as free room runs low, whatever else is open
	## (families stop gathering by hand when storage is full: host_colony _commons_task), one storage site at a time.
	func _cit_store() -> void:
		var c = s.colony
		if c.room_for(R.LOGS) >= STORE_SLACK:
			return
		var cost: Array = Defs.bdef("storage").cost
		for r in Defs.RES_COUNT:
			if _have(r) < int(cost[r]):
				return
		for b in c.buildings:
			if not b.done and b.kind == "storage" and _mine(b):
				return
		var sp := _spot3("storage", c.home)
		if sp.x >= 0:
			stores += 1
			s.enqueue(Commands.place(s.tick, "storage", sp.x, sp.y))

	## Lane cit-progress, citizens worlds: keep a works crew big enough for the public side (Government screen, Works
	## crew). Every place filled, and fewer places than the public buildings' jobs plus a couple of hands for the
	## public sites: one more place, while a day of crew pay is in the public food. Capped at a third of the people
	## (the families need hands too).
	func _cit_crew() -> void:
		var c = s.colony
		if s.tick - crew_at < CREW_EVERY:
			return
		var cr: Dictionary = UiApi.crew(s)
		if cr.is_empty():
			return
		var slots := int(cr.slots)
		var pay := int(cr.pay)
		var bill: int = maxi(1, int(cr.hired)) * pay       # meals a day the sunrise pay takes from the public food
		if _pub_food() < bill * CREW_LOW_DAYS:
			# Lane cit-progress-2: the pay drains the public food faster than the public farms refill it. Cut the pay back
			# toward the default first, then a place; never raise anything while it is low.
			if s.tick - cut_at < CREW_CUT_WAIT:
				return
			if pay > CREW_PAY_FLOOR:
				cut_at = s.tick
				crew_at = s.tick
				crew_open_at = -1
				pay_cuts += 1
				s.enqueue({"type": "cit_crew", "tick": s.tick, "slots": slots, "pay": maxi(CREW_PAY_FLOOR, pay - CREW_PAY_STEP)})
			elif slots > CREW_SLOTS_FLOOR and _pub_food() < bill:
				cut_at = s.tick
				crew_at = s.tick
				pay_cuts += 1
				s.enqueue({"type": "cit_crew", "tick": s.tick, "slots": slots - 1, "pay": pay})
			return
		if int(cr.hired) < slots:
			# Places sit empty: families judged the pay below what they make themselves (the gov screen's hint: "raise
			# the pay if the places stay empty"). Wait two review rounds, then raise it while the public food can pay.
			if crew_open_at < 0:
				crew_open_at = s.tick
			elif s.tick - crew_open_at >= CREW_WAIT and pay + CREW_PAY_STEP <= 20 \
					and _pub_food() >= slots * (pay + CREW_PAY_STEP) * CREW_PAY_DAYS:
				crew_open_at = s.tick
				crew_at = s.tick
				pay_raises += 1
				s.enqueue({"type": "cit_crew", "tick": s.tick, "slots": slots, "pay": pay + CREW_PAY_STEP})
			return
		crew_open_at = -1
		if slots >= mini(int(cr.max), maxi(3, c.population() / 3)):
			return
		var need := 0
		var site := false
		for b in c.buildings:
			if int(b.get("own", 0)) != 0:
				continue
			if not b.done:
				site = site or b.kind != "crate"
			else:
				need += int(Defs.bdef(b.kind).get("cap", 0))
		if site:
			need += CREW_SITE_HANDS
		if slots >= need or _pub_food() < (slots + 1) * pay * CREW_PAY_DAYS:   # cit-progress-2: 3 days, was 1
			return
		crew_at = s.tick
		crew_raises += 1
		s.enqueue({"type": "cit_crew", "tick": s.tick, "slots": slots + 1, "pay": pay})

	## Public meals in stock (what pays the crew: food, meat, bread).
	func _pub_food() -> int:
		var n := 0
		for r in Defs.FOOD_EAT_ORDER:
			n += int(s.colony.cit.held(0, r))
		return n

	## A placement the sim refused (the id never appeared): try again next think.
	func _forget_refused() -> void:
		for name in ids3.keys():
			if s.colony.building(ids3[name]) == null and s.colony.next_id > ids3[name]:
				ids3.erase(name)

	## Places the next stage 3 building (one open site at a time, stage 3 before the rest of PLAN). True if placed.
	func _place3() -> bool:
		var c = s.colony
		for b in c.buildings:
			if not b.done and _mine(b):
				return false
		if c.capacity() - c.stock_total() < STORE_SLACK and _have(R.LOGS) >= int(Defs.bdef("storage").cost[R.LOGS]):
			var sp := _spot3("storage", c.home)
			if sp.x >= 0:
				stores += 1
				s.enqueue(Commands.place(s.tick, "storage", sp.x, sp.y))
				return true
		var owed: Array = Defs.zeros()
		for e in PLAN3:
			var name: String = e[0]
			var kind: String = e[1]
			if ids3.has(name):
				continue
			if not c.tech.kind_unlocked(kind):
				return false
			var cost: Array = Defs.bdef(kind).cost
			for r in Defs.RES_COUNT:
				if _have(r) - owed[r] < int(cost[r]):
					return false
			var p := _where(name, kind)
			if p.x < 0:
				return false
			ids3[name] = c.next_id
			s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
			if name == "hut":
				first["s3_begin"] = s.tick
				if not queued:
					queued = true
					for node in RESEARCH:
						s.enqueue(Commands.research_queue(s.tick, node, "add"))
			return true
		return false

	func _where(name: String, kind: String) -> Vector2i:
		var c = s.colony
		match name:
			"mine_iron":
				return _mine_spot(Defs.Deposit.IRON)
			"mine_coal":
				return _mine_spot(Defs.Deposit.COAL)
			"shop":
				var g = c.building(ids3.get("gen", 0))
				return _spot3(kind, Vector2i(g.x, g.y) if g != null else c.home)
			"pole":
				return _pole_spot()
		return _spot3(kind, c.home)

	## Workers a stage 3 building should have now: none for the hut once research is done or for a building parked by
	## hand; one while its goods sit near its target (a human moves the rest to where they're short).
	func _want3(name: String, b) -> int:
		var c = s.colony
		var base := 0
		for e in PLAN3:
			if e[0] == name:
				base = e[2]
		if (name == "hut" and staffed3.has("hut_done")) or hand_parked.has(name):
			return 0
		var tg := int(b.get("target", 0))
		var r := Automation.output_res(c, b)
		if tg > 0 and r >= 0 and int(c.stock[r]) * 4 >= tg * 3:
			return mini(base, 1)
		return base

	## Staffs stage 3 buildings in STAFF_ORDER from idle colonists (keeping one idle for hauling and building, two while
	## a site is open), and takes surplus workers off buildings that need fewer.
	func _staff3() -> void:
		var c = s.colony
		var free: int = c.idle_count() - _keep_idle()
		for name in STAFF_ORDER:
			var b = c.building(ids3.get(name, 0))
			if b == null or not b.done:
				continue
			var want := _want3(name, b)
			if int(b.workers) > want:
				s.enqueue(Commands.set_workers(s.tick, b.id, want))
				free += int(b.workers) - want
		for name in STAFF_ORDER:
			var b = c.building(ids3.get(name, 0))
			if b == null or not b.done or free <= 0:
				continue
			var want := _want3(name, b)
			if int(b.workers) >= want:
				continue
			var n := mini(want, int(b.workers) + free)
			free -= n - int(b.workers)
			s.enqueue(Commands.set_workers(s.tick, b.id, n))
			if name == "hut" and not first.has("research_start"):
				first["research_start"] = s.tick

	func _keep_idle() -> int:
		for b in s.colony.buildings:
			if not b.done:
				return 2
		return 1

	## Stock level that decides lending for a kind (meals per colonist for food kinds).
	func _lend_level(kind: String) -> int:
		var c = s.colony
		var r: int = LEND[kind][0]
		return int(c.stock[r]) if r >= 0 else c.food_meals() / maxi(1, c.population())

	## Workers for stage 3: lend stage 1-2 workers whose goods pile up while a stage 3 building is short, and take
	## them back when those goods run low. Research done: the hut's workers go back to the pool.
	func _lend() -> void:
		var c = s.colony
		var tech = c.tech
		var hut = c.building(ids3.get("hut", 0))
		if hut != null and hut.done and tech.current == "" and tech.queue.is_empty() and int(hut.workers) > 0:
			s.enqueue(Commands.set_workers(s.tick, hut.id, 0))
			staffed3["hut_done"] = true
		for name in ["mine_iron", "mine_coal", "smelter"]:
			var mb = c.building(ids3.get(name, 0))
			if mb == null or not mb.done or rules.has("t_" + name):
				hand_parked.erase(name)
				continue
			var have: int = c.stock[R.IRON if name == "smelter" else (R.IRON_ORE if name == "mine_iron" else R.COAL)]
			if not hand_parked.has(name) and have >= HAND_PARK[0] and int(mb.workers) > 0:
				hand_parked[name] = true
				s.enqueue(Commands.set_workers(s.tick, mb.id, 0))
			elif hand_parked.has(name) and have < HAND_PARK[1]:
				hand_parked.erase(name)
		for i in TB.PLAN.size():
			var b = c.building(ids.get(i, 0))
			if b == null or not b.done or not LEND.has(b.kind) or not parked.has(i) or not parked[i] is String:
				continue
			if _lend_level(b.kind) < int(LEND[b.kind][2]) and c.idle_count() >= 1:
				parked.erase(i)
				staffed[i] = true
				s.enqueue(Commands.set_workers(s.tick, b.id, 1))
		var short := 0
		for name in STAFF_ORDER:
			var b = c.building(ids3.get(name, 0))
			if b != null and b.done:
				short += maxi(0, _want3(name, b) - int(b.workers))
		if short == 0 and _keep_idle() == 1:
			return
		if c.idle_count() >= _keep_idle() + mini(short, 1):
			return
		for kind in LEND_ORDER:
			for i in TB.PLAN.size():
				var b = c.building(ids.get(i, 0))
				if b != null and b.done and b.kind == kind and int(b.workers) > 0 and _lend_level(kind) >= int(LEND[kind][1]):
					staffed.erase(i)
					parked[i] = "lent"
					s.enqueue(Commands.set_workers(s.tick, b.id, 0))
					return

	## Player._pick_gather (berries when food is short, stone when it's short, else wood), but a human stops chopping
	## by hand once logs pile up (storage fills), and never walks at a tile with no standing room in reach (a rock
	## face's inside: the A* to it fails after searching everything, which made a run take minutes).
	func _pick_gather() -> Vector2i:
		var c = s.colony
		var want: Array = [TB.T.FOREST]
		if c.food_meals() < c.population() * 2:
			want = [TB.T.BUSH]
		elif int(c.stock[R.STONE]) < 8:
			want = [TB.T.BOULDER, TB.T.ROCK]
		elif int(c.stock[R.LOGS]) >= HOARD_LOGS:
			if int(c.stock[R.STONE]) >= 80:
				return Vector2i(-1, -1)
			want = [TB.T.BOULDER, TB.T.ROCK]
		var h: Vector2i = s.hero_tile()
		var reach: int = Defs.HERO_REACH - 1
		for r in range(1, 30):
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					if maxi(absi(ox), absi(oy)) != r:
						continue
					var x := posmod(h.x + ox, Defs.WORLD_W)
					var y := h.y + oy
					var k := Defs.tkey(x, y)
					if not want.has(s.world.tile(x, y)) or skip.has(k) or s.world.blocked.has(k) 							or Defs.tile_dist(Vector2i(x, y), c.home) > 40:
						continue
					if _standing_room(x, y, reach):
						return Vector2i(x, y)
					skip[k] = true
		return Vector2i(-1, -1)

	func _standing_room(x: int, y: int, r: int) -> bool:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if s.world.passable(x + ox, y + oy) and not s.world.blocked.has(Defs.tkey(x + ox, y + oy)):
					return true
		return false

	func _rules3() -> void:
		var c = s.colony
		if c.tech.rule_unlocked("work_orders"):
			for name in TARGETS:
				var b = c.building(ids3.get(name, 0))
				if b != null and b.done and not rules.has("t_" + name):
					rules["t_" + name] = true
					s.enqueue(Commands.set_target(s.tick, b.id, TARGETS[name]))
			for name in ["mine_iron", "mine_coal", "smelter", "shop"]:   # auto-assign fills high priority first
				var b = c.building(ids3.get(name, 0))
				if b != null and b.done and not rules.has("p_" + name):
					rules["p_" + name] = true
					s.enqueue(Commands.set_priority(s.tick, b.id, 2))
			var g = c.building(ids3.get("gen", 0))
			if g != null and g.done and not rules.has("p_gen"):
				rules["p_gen"] = true
				s.enqueue(Commands.set_priority(s.tick, g.id, 2))
		if c.tech.rule_unlocked("logistics"):
			var g = c.building(ids3.get("gen", 0))
			if g != null and g.done and not rules.has("r_gen"):
				rules["r_gen"] = true
				s.enqueue(Commands.set_restock(s.tick, g.id, 8))

	# --- Where things go ---

	## The nearest deposit of a kind with ore left, within the colony radius ({} if none).
	func nearest_deposit(kind: int) -> Dictionary:
		var c = s.colony
		var r := Defs.COLONY_RADIUS
		var best := {}
		var bd := 1 << 30
		for d in s.world.deposits_in_rect(c.home.x - r, c.home.y - r, 2 * r + 1, 2 * r + 1):
			if int(d.kind) != kind or c.deposit_left(int(d.id)) <= 0:
				continue
			for p in d.tiles:
				var dist := Defs.tile_dist(c.home, p)
				if dist < bd:
					bd = dist
					best = d
		return best

	## A mine footprint touching a deposit of this kind, nearest the crate first.
	func _mine_spot(kind: int) -> Vector2i:
		var c = s.colony
		var r := Defs.COLONY_RADIUS
		var tiles: Array = []
		for d in s.world.deposits_in_rect(c.home.x - r, c.home.y - r, 2 * r + 1, 2 * r + 1):
			if int(d.kind) == kind and c.deposit_left(int(d.id)) > 0:
				tiles.append_array(d.tiles)
		tiles.sort_custom(func(a, b): return Defs.tile_dist(c.home, a) < Defs.tile_dist(c.home, b))
		for p in tiles:
			for oy in [0, -1]:
				for ox in [0, -1]:
					var x := posmod(p.x + ox, Defs.WORLD_W)
					var y: int = p.y + oy
					if s.placement_error("mine", x, y) == "" and s.world.deposit_at(x - ox, y - oy) == kind:
						return Vector2i(x, y)
		return Vector2i(-1, -1)

	## Like Player._spot for any kind (stage 3 sizes): a free footprint with a clear 1-tile margin.
	func _spot3(kind: String, near: Vector2i) -> Vector2i:
		var sz: Vector2i = Defs.bdef(kind).size
		for r in range(2, 40):
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					if maxi(absi(ox), absi(oy)) != r:
						continue
					var x := posmod(near.x + ox, Defs.WORLD_W)
					var y := near.y + oy
					if s.placement_error(kind, x, y) != "":
						continue
					var ok := true
					for ry in range(-1, sz.y + 1):
						for rx in range(-1, sz.x + 1):
							if s.world.blocked.has(Defs.tkey(x + rx, y + ry)) or not s.world.passable(x + rx, y + ry):
								ok = false
					if ok:
						return Vector2i(x, y)
		return Vector2i(-1, -1)

	## A pole tile within reach of both the generator's and the machine shop's footprints.
	func _pole_spot() -> Vector2i:
		var c = s.colony
		var g = c.building(ids3.get("gen", 0))
		var m = c.building(ids3.get("shop", 0))
		if g == null or m == null:
			return Vector2i(-1, -1)
		var reach: int = Power.reach_range(c)
		for r in range(0, 12):
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					if maxi(absi(ox), absi(oy)) != r:
						continue
					var x := posmod(int(g.x) + ox, Defs.WORLD_W)
					var y: int = int(g.y) + oy
					if _foot_dist(Vector2i(x, y), g) <= reach and _foot_dist(Vector2i(x, y), m) <= reach \
							and s.placement_error("power_pole", x, y) == "":
						return Vector2i(x, y)
		return Vector2i(-1, -1)

	## Tiles from p to a building's footprint (the sim's own measure).
	func _foot_dist(p: Vector2i, b) -> int:
		return Power.dist_to_foot(p, b)

	## Storage for the hero's deposits (Player's version reads Defs.BUILDINGS, which has no stage 3 kinds).
	func _nearest_storage():
		var best = null
		var bd := 1 << 30
		for b in s.colony.buildings:
			if b.done and int(Defs.bdef(b.kind).get("store", 0)) > 0:
				var d := Defs.tile_dist(s.hero_tile(), Vector2i(b.x, b.y))
				if d < bd:
					bd = d
					best = b
		return best
