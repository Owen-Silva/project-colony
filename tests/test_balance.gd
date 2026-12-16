extends RefCounted
## Balance targets (DESIGN pillar 1, "chill but rewarding"), measured with a scripted player at human pacing.
##
## THE PLAN (lead, 12-05 after QA-2; game minutes at 1x, Chill, the scripted sensible player below):
##   milestone        target                       checked
##   first planks     ~10-11 min (window 8-12)     every seed 1-16
##   first settler    15-25 min                    every seed 1-16 (hybrid growth: fed = fallback timer, surplus = faster)
##   first bread      reachable within 50 min      every seed 1-16 (wheat needs only a staffed mill; bakery 6 cut stone)
##   first cloth      reachable within 50 min      every seed 1-16 (ranch herds must be reachable)
##   first research   reachable within 50 min      every seed 1-16 (planks alone research, cloth is optional)
##   first chain      bread or cloth, 30-45 min    printed (DESIGN chain window), not a gate
##   Hard, nobody sheltered: first death 100-150 s after nightfall (seeds 1-3); hunter feeds 1-3x the colony (seeds 1, 3).
##   Peaceful and Hard (seeds 1-3): no deaths, never hungry.
##
## Quick run (default, a few seconds): seed 1 Chill from landing to the first planks, and the Hard first night with
## nobody sheltered. Full matrix (Chill seeds 1-16 + Peaceful/Hard seeds 1-3, 50 game min each, + the hunter yield):
## COLONY_BALANCE=1, or tools/cloud_balance.sh through cloudtest. COLONY_BALANCE_SEEDS=a-b runs only seeds a..b (split
## the matrix over parallel cloud jobs). One "BALANCE ..." line per run.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Creatures = preload("res://sim/creatures.gd")
const Colony = preload("res://sim/colony.gd")
const T = Defs.Terrain
const R = Defs.Res

## Target windows (game minutes unless noted; lead brief 12-05).
const PLANKS_WIN := [8.0, 12.0]       # first sawmill planks
const CHAIN_WIN := [30.0, 45.0]       # first bread or cloth (a working stage 2 chain)
const SETTLER_WIN := [15.0, 25.0]     # first new settler (housing + food surplus)
const HARD_DANGER_WIN := [100, 150]   # Hard, nobody sheltered: seconds from nightfall to the first death
const HUNT_RATIO_WIN := [1.0, 3.0]    # a full-time daytime hunter feeds this many times the colony's need

## The sensible player's build order: [kind, near terrains, workers]. Stage 1, then housing and the stage 2 chains.
const PLAN := [
	["woodcutter", [T.FOREST], 1], ["forager", [T.BUSH], 1], ["shelter", [], 0], ["shelter", [], 0],
	["campfire", [], 0], ["quarry", [T.ROCK, T.BOULDER], 1], ["storage", [], 0], ["sawmill", [], 1],
	["house", [], 0], ["farm", [], 1], ["research_hut", [], 1], ["mill", [], 1], ["ranch", [], 1], ["mason", [], 1],
	["bakery", [], 1], ["weaver", [], 1], ["campfire", [], 0], ["storage", [], 0], ["house", [], 0],
]
## Human pacing: the player re-plans every THINK s and places the first affordable of the next LOOKAHEAD plan items
## (one site at a time); after each pack deposit the hero idles REST s (reading panels, placing, looking around), so
## he gathers about half the time.
const THINK_TICKS := 30 * 10
const LOOKAHEAD := 3
## Workers come off these buildings while their goods pile up: kind -> [res, park at, restaff below].
## simfix2: a sensible player with ~8 colonists and 11 producers also rests the woodcutter, weaver and mason once
## their goods pile up (logs filled storage; nobody was left for the mill and bakery).
const PARK := {"quarry": [R.STONE, 60, 20], "sawmill": [R.PLANKS, 100, 40], "woodcutter": [R.LOGS, 150, 60],
	"weaver": [R.CLOTH, 10, 4], "mason": [R.CUT_STONE, 12, 4]}
const REST_TICKS := 30 * 60
## The hero's walkable-ground flood: radius around home (gather targets stay within 40), and the retry pause after a
## failed path search for the same aim.
const REACH_R := 46
const FAIL_BACKOFF := 90
## simfix4: a gatherer that ran dry is rebuilt where at least this many of its tiles are in range (Player._gather_spot);
## 40 rock/boulder tiles = 80-120 stone, about what the rest of the PLAN needs after the first quarry.
const REBUILD_MIN_TILES := 40

func _quick_only() -> bool:
	return OS.get_environment("COLONY_BALANCE") != "1"

# --- Tests ---------------------------------------------------------------------------------------

func test_balance_first_planks_quick(t) -> void:
	var p := Player.new(1, Defs.Difficulty.CHILL)
	p.run(30 * 60 * 14, "planks")
	var m: Dictionary = p.metrics()
	print("BALANCE quick %s" % [m])
	t.check(_in(m.planks, PLANKS_WIN), "seed 1 Chill: first planks at %s min, want %s" % [m.planks, PLANKS_WIN])
	t.check(m.deaths == 0, "seed 1 Chill: %d deaths before the first planks" % m.deaths)

func test_balance_hard_first_night(t) -> void:
	var r := _hard_night(1)
	print("BALANCE hard_night seed=1 %s" % [r])
	t.check(r.death_s >= HARD_DANGER_WIN[0] and r.death_s <= HARD_DANGER_WIN[1],
		"Hard, nobody sheltered: first death %s s after nightfall, want %s" % [r.death_s, HARD_DANGER_WIN])

func test_balance_matrix(t) -> void:
	if _quick_only():
		print("SKIP test_balance.gd:test_balance_matrix (COLONY_BALANCE=1 or tools/cloud_balance.sh runs it)")
		return
	var seeds := _seeds()
	for sd in seeds:
		# Chill, every seed: the PLAN's gates (header).
		var p := Player.new(sd, Defs.Difficulty.CHILL)
		p.trace_every = OS.get_environment("COLONY_BALANCE_TRACE").to_int()   # tuning: a timeline row every N ticks
		var t0 := Time.get_ticks_msec()
		p.run(30 * 60 * 50, "")
		var m: Dictionary = p.metrics()
		m["ms"] = Time.get_ticks_msec() - t0
		print("BALANCE seed=%d diff=Chill %s" % [sd, m])
		print("BALANCE end seed=%d %s" % [sd, p.end_state()])
		var tag := "seed %d Chill" % sd
		t.check(_in(m.planks, PLANKS_WIN), "%s: planks %s, want %s" % [tag, m.planks, PLANKS_WIN])
		t.check(_in(m.settler, SETTLER_WIN), "%s: settler %s, want %s" % [tag, m.settler, SETTLER_WIN])
		for k in ["bread", "cloth", "research"]:
			t.check(m[k] is float, "%s: no %s in 50 min" % [tag, k])
		t.check(m.deaths == 0 and m.hunger_max == 0, "%s: deaths %d hunger %d" % [tag, m.deaths, m.hunger_max])
	for sd in [1, 2, 3]:
		if not seeds.has(sd):
			continue
		var r := _hard_night(sd)
		print("BALANCE hard_night seed=%d %s" % [sd, r])
		t.check(r.death_s >= HARD_DANGER_WIN[0] and r.death_s <= HARD_DANGER_WIN[1], "seed %d Hard night: %s" % [sd, r])
		for diff in [Defs.Difficulty.PEACEFUL, Defs.Difficulty.HARD]:
			var p := Player.new(sd, diff)
			p.run(30 * 60 * 50, "")
			var m: Dictionary = p.metrics()
			print("BALANCE seed=%d diff=%s %s" % [sd, Defs.DIFFICULTY_NAMES[diff], m])
			var tag := "seed %d %s" % [sd, Defs.DIFFICULTY_NAMES[diff]]
			t.check(m.deaths == 0 and m.hunger_max == 0, "%s: deaths %d hunger %d" % [tag, m.deaths, m.hunger_max])
	for sd in [1, 3]:   # seed 2's grazers sit behind a wall the straight-line chase can't pass (QA-1)
		if not seeds.has(sd):
			continue
		var h := Player.new(sd, Defs.Difficulty.PEACEFUL)
		h.hunter = true
		h.run(30 * 60 * 30, "")
		var m: Dictionary = h.metrics()
		print("BALANCE hunter seed=%d %s" % [sd, m])
		t.check(m.hunt_ratio >= HUNT_RATIO_WIN[0] and m.hunt_ratio <= HUNT_RATIO_WIN[1], "seed %d hunter ratio %s" % [sd, m.hunt_ratio])

## Seeds of the full matrix: 1-16, or COLONY_BALANCE_SEEDS=a-b, a list a,b,c, or one seed n.
static func _seeds() -> Array:
	var spec := OS.get_environment("COLONY_BALANCE_SEEDS")
	if spec.contains(","):            # a list: 7,11,14
		var out: Array = []
		for part in spec.split(","):
			out.append(part.to_int())
		return out
	var lo := 1
	var hi := 16
	if spec.contains("-"):
		lo = spec.get_slice("-", 0).to_int()
		hi = spec.get_slice("-", 1).to_int()
	elif spec.is_valid_int():         # simfix4: one seed (SEEDS=2 used to run 1-16)
		lo = spec.to_int()
		hi = lo
	return range(lo, hi + 1)

static func _in(v, win: Array) -> bool:
	return v is float and v >= win[0] and v <= win[1]

## Hard, the landing colony with nothing built and the hero idle at the crate: seconds from nightfall to the first
## colonist hurt, and to the first death (-1 = nobody died that night).
func _hard_night(sd: int) -> Dictionary:
	var s = Sim.new()
	s.new_game(sd)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.HARD))
	var pop0: int = s.colony.population()
	var hurt := -1
	var died := -1
	var night_t := -1
	for i in Defs.DAY_TICKS * 2:
		s.step()
		if i % 64 == 0:
			s.events.clear()
		if night_t < 0:
			if s.is_night():
				night_t = s.tick
			continue
		if not s.is_night():
			break
		if hurt < 0:
			for a in s.colony.agents:
				if int(a.hp) < Defs.COLONIST_HP:
					hurt = (s.tick - night_t) / 30
		if died < 0 and s.colony.population() < pop0:
			died = (s.tick - night_t) / 30
			break
	return {"hurt_s": hurt, "death_s": died}

# --- The scripted player ---------------------------------------------------------------------------

class Player extends RefCounted:
	var s
	var seed_v := 0
	var hunter := false          # by day the hero hunts grazers instead of gathering by hand
	var ids := {}                # plan index -> building id
	var staffed := {}
	var parked := {}             # plan index -> true: workers taken off (quarry with stone piling up)
	var mode := "gather"         # gather | deposit | rest | night
	var rest_until := 0
	var target := Vector2i(-1, -1)
	var gathering := false
	var path = null
	var skip := {}               # tile key -> true: targets the hero gave up on
	var dir := Vector2i.ZERO
	var att_id := 0
	var last := Vector2i(-1, -1)
	var still := 0
	var fails := 0
	var first := {}              # metric -> tick
	var deaths := 0
	var hunger_max := 0
	var meat_in := 0             # meat the hero hunted (into his pack)
	var meals_eaten := 0
	var day_ticks := 0           # daylight ticks (hunter ratio)
	var hero_logs := 0           # logs the hero gathered by hand (income split)
	var trace_every := 0         # > 0: print a timeline row every this many ticks (tuning)
	var rebuilt := 0             # gatherers rebuilt after running dry
	var gave_up := {}            # building id -> true: a dry gatherer already looked at
	var extra_storage := 0
	var cancelled := 0           # unreachable sites taken down
	var pend := {}               # plan index -> [kind, x, y] placed this think (id looked up at the next)       # storages added because storage filled up
	var us_think := 0            # profile (usec): the player's planning, the hero's control, the sim step, worst step
	var us_hero := 0
	var us_step := 0
	var us_step_max := 0
	var hero_paths := 0          # the hero's A* searches, failed ones, and their usec
	var hero_fails := 0
	var us_hero_path := 0
	# simfix3: the hero's walking was most of a run's time (seed 11: 124 s hero vs 11 s sim), nearly all of it A*
	# searches that failed (6000 nodes each) for targets behind water or walls, re-run every tick. Now the hero only
	# aims at tiles next to ground he can walk to (`reach`, a flood around the colony refreshed each THINK or when
	# buildings change), and a failed search for an aim is not retried for FAIL_BACKOFF ticks.
	var reach := {}              # tile key -> true: open ground connected to the hero (within REACH_R of home)
	var reach_tick := -(1 << 40)
	var reach_nb := -1
	var reach_r := REACH_R          # flood radius round home; the real-input driver widens it to the build radius (fs-sim)
	var fail_aim := -1
	var fail_until := 0
	var worst: Array = []
	var fail_cats := {}        # simfix3: the 3 slowest sim steps, each with what ran in it (paths, chunks generated, ...)
	var _pop := 0

	var calib_us := 0            # simfix4-spikes: a fixed GDScript workload's usec (runner speed: shared runners vary 2x)

	## A fixed mix of the sim's GDScript work (dictionary and array reads/writes, integer math): its time measures
	## the runner, so worst steps from different cloud jobs can be compared.
	static func _calib() -> int:
		var t0 := Time.get_ticks_usec()
		var d := {}
		var a := PackedInt32Array()
		a.resize(4096)
		var acc := 0
		for i in 200000:
			var k := (i * 7919) & 4095
			d[k] = i
			a[k] = a[(k + 1) & 4095] + i
			acc += int(d.get((k * 3) & 4095, 0)) & 7
		return Time.get_ticks_usec() - t0 + (acc & 0)

	static func _delta(now: PackedInt32Array, was: PackedInt32Array) -> Array:
		var out: Array = []
		for i in now.size():
			out.append(now[i] - was[i])
		return out

	func _init(sd: int, diff: int) -> void:
		seed_v = sd
		s = Sim.new()
		s.new_game(sd)
		s.enqueue(Commands.set_difficulty(0, diff))
		Pathfind.diag = OS.get_environment("COLONY_BALANCE_DIAG") == "1"
		Colony.prof_on = true       # simfix4: worst steps say which part of colony.step ran long
		Sim.prof_on = true          # simfix4-spikes: ... and which part of Sim.step
		calib_us = _calib()
		_pop = s.colony.population()

	## Steps the sim up to `ticks`, stopping early once metric `stop` (planks/settler/chain) is reached.
	func run(ticks: int, stop: String) -> void:
		for i in ticks:
			var u0 := Time.get_ticks_usec()
			if i % THINK_TICKS == 0:
				_think()
			var u1 := Time.get_ticks_usec()
			var hp0 := [Pathfind.calls, Pathfind.fails, Pathfind.usec_total]
			Pathfind.fail_log.clear()
			_hero()
			var u2 := Time.get_ticks_usec()
			hero_paths += Pathfind.calls - hp0[0]
			hero_fails += Pathfind.fails - hp0[1]
			us_hero_path += Pathfind.usec_total - hp0[2]
			var pop0: int = s.colony.population()
			var meat0: int = s.pack_count(R.MEAT)
			var pf0 := [Pathfind.calls, Pathfind.fails, Pathfind.expanded_total, Pathfind.usec_total, s.world.gen_count,
				Creatures.reach_usec, s.colony.buildings.size(), Pathfind.oracle_usec, Pathfind.relabels,
				Pathfind.orc_res.duplicate()]
			for f in Pathfind.fail_log:
				_fail_cat("hero", f)
			Pathfind.fail_log.clear()
			var dg0 := Pathfind.diag_usec
			var u2b := Time.get_ticks_usec()
			s.step()
			var u3 := Time.get_ticks_usec() - (Pathfind.diag_usec - dg0)
			for f in Pathfind.fail_log:
				_fail_cat("sim", f)
			us_think += u1 - u0
			us_hero += u2 - u1
			us_step += u3 - u2b
			us_step_max = maxi(us_step_max, u3 - u2b)
			if worst.size() < 3 or u3 - u2b > int(worst.back().us):
				worst.append({"t": s.tick - 1, "us": u3 - u2b, "paths": Pathfind.calls - pf0[0], "fails": Pathfind.fails - pf0[1],
					"exp": Pathfind.expanded_total - pf0[2], "path_us": Pathfind.usec_total - pf0[3], "gen": s.world.gen_count - pf0[4],
					"reach_us": Creatures.reach_usec - pf0[5], "nb": s.colony.buildings.size() - pf0[6], "night": s.is_night(),
					"orc_us": Pathfind.oracle_usec - pf0[7], "relab": Pathfind.relabels - pf0[8], "col": Array(Colony.prof),
					"sim": Array(Sim.prof), "cmd": Sim.prof_cmd, "orc": _delta(Pathfind.orc_res, pf0[9]),
					"t30": (s.tick - 1) % 30 == 0,
					"fail_log": Pathfind.fail_log.duplicate()})
				worst.sort_custom(func(a, b): return a.us > b.us)
				if worst.size() > 3:
					worst.pop_back()
			if s.pack_count(R.MEAT) > meat0:
				meat_in += s.pack_count(R.MEAT) - meat0
			if s.tick % 64 == 0:
				s.events.clear()
			var pop: int = s.colony.population()
			if pop < pop0:
				deaths += pop0 - pop
			_note()
			if not s.is_night():
				day_ticks += 1
			if trace_every > 0 and s.tick % trace_every == 0:
				_trace()
			if stop != "" and first.has(stop):
				return

	## Diagnostics: failed searches by cause: the goals sit in a pocket (goal-side area < 6001), the start does, or both
	## sides are big (a river or wall splits two large regions).
	func _fail_cat(who: String, f: Array) -> void:
		var cat := "both_big"
		if int(f[4]) < 6001:
			cat = "goal_pocket"
		elif int(f[5]) < 6001:
			cat = "start_pocket"
		var k := who + ":" + cat
		fail_cats[k] = int(fail_cats.get(k, 0)) + 1

	func _note() -> void:
		var c = s.colony
		hunger_max = maxi(hunger_max, int(c.hunger))
		if not first.has("planks") and c.produced[R.PLANKS] > 0:
			first["planks"] = s.tick
		if not first.has("bread") and c.produced[R.BREAD] > 0:
			first["bread"] = s.tick
		if not first.has("cloth") and c.produced[R.CLOTH] > 0:
			first["cloth"] = s.tick
		if not first.has("chain") and (first.has("bread") or first.has("cloth")):
			first["chain"] = s.tick
		if not first.has("settler") and c.population() > Defs.START_COLONISTS:
			first["settler"] = s.tick
		if not first.has("research") and s.tick % 30 == 0:
			for id in c.tech.points:
				if int(c.tech.points[id]) > 0 or c.tech.unlocked(id):
					first["research"] = s.tick

	func _trace() -> void:
		var c = s.colony
		var done := 0
		var site := ""
		for b in c.buildings:
			done += int(b.done)
			if not b.done:
				site = b.kind
		var st: Array = []
		for b in c.buildings:
			if int(Defs.bdef(b.kind).get("cap", 0)) > 0 and (b.workers > 0 or c.building_status(b) != ""):
				st.append("%s%d%s" % [b.kind.left(4), b.workers, ("/" + c.building_status(b)) if c.building_status(b) != "" else ""])
		print("  t=%4.1f L=%3d S=%3d CS=%d meals=%3d P=%3d pop=%d/%d done=%d site=%s %s pk=%s tg=%s %s" % [s.tick / 1800.0,
			c.stock[R.LOGS], c.stock[R.STONE], c.stock[R.CUT_STONE], c.food_meals(), c.stock[R.PLANKS], c.population(),
			c.housing_capacity(), done, site, mode, s.pack_total(), target, " ".join(st)])

	## One line for a stalled run: the next unbuilt PLAN item, stock, and every producer's workers and status.
	func end_state() -> String:
		var c = s.colony
		var next := ""
		for i in PLAN.size():
			if not ids.has(i):
				next = PLAN[i][0]
				break
		var parts: Array = []
		for b in c.buildings:
			if int(Defs.bdef(b.kind).get("cap", 0)) > 0:
				parts.append("%s w%d %s" % [b.kind, b.workers, c.building_status(b)])
		var sites: Array = []
		for b in c.buildings:
			if not b.done:
				sites.append("%s(%d,%d) dlv=%s %s" % [b.kind, b.x, b.y, b.delivered.slice(0, 11), c.building_status(b)])
		return "next=%s stock=%s %s sites=%s cancelled=%d worst=%s" % [next, c.stock.slice(0, 11), ", ".join(parts), sites,
			cancelled, worst]

	func metrics() -> Dictionary:
		var out := {"seed": seed_v}
		for k in ["planks", "settler", "chain", "bread", "cloth", "research"]:
			out[k] = snappedf(first[k] / 1800.0, 0.1) if first.has(k) else "never"
		out["deaths"] = deaths
		out["hunger_max"] = hunger_max
		out["pop"] = s.colony.population()
		out["built"] = ids.size()
		out["food"] = s.colony.food_meals()
		out["rebuilt"] = rebuilt
		out["xstore"] = extra_storage
		out["prof_ms"] = [us_think / 1000, us_hero / 1000, us_step / 1000, us_step_max / 1000]
		out["calib_us"] = calib_us
		out["hero_pf"] = [hero_paths, hero_fails, us_hero_path / 1000]
		out["fail_cats"] = fail_cats
		# Hunter: meals hunted per daylight minute / meals the starting colony eats per minute.
		var need_per_min := float(Defs.START_COLONISTS) * 1800.0 / Defs.EAT_INTERVAL
		var hunted_per_min := meat_in * float(Defs.MEAL_VALUE[R.MEAT]) / maxf(1.0, day_ticks / 1800.0)
		out["hunt_ratio"] = snappedf(hunted_per_min / need_per_min, 0.01)
		return out

	# --- Building (the player's decisions) ---

	## simfix3: places plan item i; its building id is looked up by kind and spot at the next think. Predicting it
	## from `next_id` gave two items the same id when a plan site and a rebuilt gatherer went down in one think (seed
	## 7: the new quarry was never staffed, stone stuck at 8, no mill).
	func _place(i: int, kind: String, p: Vector2i) -> void:
		ids[i] = 0
		pend[i] = [kind, p.x, p.y]
		s.enqueue(Commands.place(s.tick, kind, p.x, p.y))

	func _resolve_pending() -> void:
		for i in pend.keys():
			var want: Array = pend[i]
			pend.erase(i)
			ids.erase(i)
			for b in s.colony.buildings:
				if b.kind == want[0] and b.x == want[1] and b.y == want[2]:
					ids[i] = b.id

	## Lane cit-progress: in a citizens world the player's goods are the public stock and his sites the public ones
	## (the families build and pay for their own sites; a family site never holds up his plan). Without citizens
	## both are the whole colony's, as before.
	func _have(r: int) -> int:
		var c = s.colony
		return int(c.cit.held(0, r)) if c.cit != null else int(c.stock[r])

	func _mine(b) -> bool:
		return s.colony.cit == null or int(b.get("own", 0)) == 0

	func _think() -> void:
		_resolve_pending()
		var c = s.colony
		var open_sites := 0
		for b in c.buildings:
			open_sites += int(not b.done and _mine(b))
		# simfix3: a site the colonists can't reach (the "can't find a way" event) is taken down and the plan item
		# placed again elsewhere; it used to hold the one-site-at-a-time player forever (seeds 7, 14).
		for i in PLAN.size():
			var site = c.building(ids.get(i, 0))
			if site != null and not site.done and c.is_unreachable(site):
				s.enqueue(Commands.cancel(s.tick, site.id))
				ids.erase(i)
				cancelled += 1
				open_sites -= 1
		var tried := 0
		for i in PLAN.size():
			if open_sites > 0 or tried >= LOOKAHEAD:
				break
			if ids.has(i):
				continue
			tried += 1
			var kind: String = PLAN[i][0]
			var cost: Array = Defs.bdef(kind).cost
			var owed: Array = Defs.zeros()
			for b in c.buildings:
				if not b.done and _mine(b):
					for r in Defs.RES_COUNT:
						owed[r] += int(Defs.bdef(b.kind).cost[r]) - int(b.delivered[r])
			var ok := true
			var raw_only := true      # short only on logs/stone: save up for it rather than skip ahead
			for r in Defs.RES_COUNT:
				if _have(r) - owed[r] < int(cost[r]):
					ok = false
					raw_only = raw_only and (r == R.LOGS or r == R.STONE)
			if not ok and raw_only:
				break
			if ok:
				var near: Vector2i = c.home
				for terr in PLAN[i][1]:
					var n := _nearest_terrain(terr, c.home, 60)
					if n.x >= 0:
						near = n
						break
				var p := _spot(kind, near)
				if p.x >= 0:
					_place(i, kind, p)
					break
		# QA-2 (simfix2): a gatherer that posted "has run out" is replaced, if there is a spot for it (seed 2's quarry
		# ran dry and stone stayed at 20 for good). Looked at once per building. simfix4: where it has plenty in
		# range (_gather_spot), not by the nearest tile of its goods.
		for i in PLAN.size():
			var g = c.building(ids.get(i, 0))
			if g == null or not g.done or int(g.get("dry", 0)) != 1 or gave_up.has(g.id):
				continue
			gave_up[g.id] = true
			var p := _gather_spot(PLAN[i][0])
			if p.x < 0:
				continue
			s.enqueue(Commands.deconstruct(s.tick, g.id))
			staffed.erase(i)
			parked.erase(i)
			_place(i, PLAN[i][0], p)
			rebuilt += 1
		# A sensible player picks a research project once a research hut stands, and takes its worker off once
		# the project is done (an idle researcher kept the weaver unstaffed on seed 13).
		for i in PLAN.size():
			var hut = c.building(ids.get(i, 0))
			if hut == null or not hut.done or hut.kind != "research_hut":
				continue
			if c.tech.current == "" and not c.tech.unlocked("mining"):
				s.enqueue(Commands.research_set(s.tick, "mining"))
			elif c.tech.current == "" and staffed.has(i):
				staffed.erase(i)
				parked[i] = true
				s.enqueue(Commands.set_workers(s.tick, hut.id, 0))
		# A sensible player adds storage when it fills up (seeds 11, 12, 14 stalled with every producer "storage
		# full"): one more storage near the crate whenever fewer than 40 slots are left for goods.
		if open_sites == 0 and c.room_for(R.LOGS) < 40 and _have(R.LOGS) >= int(Defs.bdef("storage").cost[R.LOGS]):
			var sp := _spot("storage", c.home)
			if sp.x >= 0:
				s.enqueue(Commands.place(s.tick, "storage", sp.x, sp.y))
				extra_storage += 1
				open_sites += 1
		# A sensible player moves a worker away once its goods pile up, and back when they run low (PARK).
		for i in PLAN.size():
			var q = c.building(ids.get(i, 0))
			if q != null and q.done and PARK.has(q.kind):
				var rule: Array = PARK[q.kind]
				if staffed.has(i) and int(c.stock[rule[0]]) >= rule[1]:
					staffed.erase(i)
					parked[i] = true
					s.enqueue(Commands.set_workers(s.tick, q.id, 0))
				elif parked.has(i) and int(c.stock[rule[0]]) < rule[2]:
					parked.erase(i)
		var free := 0
		for a in c.agents:
			free += int(int(a.get("b", 0)) == 0)
		for i in PLAN.size():
			var b = c.building(ids.get(i, 0))
			if b != null and b.done and not staffed.has(i) and not parked.has(i) and int(PLAN[i][2]) > 0 and free >= 2:
				staffed[i] = true
				free -= int(PLAN[i][2])
				s.enqueue(Commands.set_workers(s.tick, b.id, PLAN[i][2]))

	# --- The hero ---

	func _hero() -> void:
		if s.hero_down > 0:
			path = null
			return
		if s.shelter_call():
			if mode != "night":
				mode = "night"
				path = null
				_attack(0)
			_walk_to_goals(_warm_goals())
			return
		if mode == "night":
			mode = "gather"
			path = null
		if hunter and mode == "gather":
			_hunt()
			return
		match mode:
			"gather":
				if s.pack_total() >= s.pack_limit() - 3:
					mode = "deposit"
					path = null
					return
				if gathering:
					if s.hero_gather < 0:
						gathering = false
						if s.world.tile(target.x, target.y) == T.STUMP:
							hero_logs += int(Defs.GATHER[T.FOREST][1])
						if Defs.GATHER.has(s.world.tile(target.x, target.y)):
							skip[Defs.tkey(target.x, target.y)] = true
						target = Vector2i(-1, -1)
					return
				if target.x < 0:
					target = _pick_gather()
					path = null
					if target.x < 0:
						mode = "deposit" if s.pack_total() > 0 else "rest"
						rest_until = s.tick + REST_TICKS
						return
				if Defs.tile_dist(s.hero_tile(), target) <= Defs.HERO_REACH - 1:
					_move(Vector2i.ZERO)
					s.enqueue(Commands.gather(s.tick, target.x, target.y))
					gathering = true
					return
				if not _walk_to_goals(_near_goals(target, Defs.HERO_REACH - 1)):
					skip[Defs.tkey(target.x, target.y)] = true
					target = Vector2i(-1, -1)
			"deposit":
				var st = _nearest_storage()
				if st == null:
					mode = "rest"
					rest_until = s.tick + REST_TICKS
					return
				if s.colony.dist_to_building(s.hero_tile(), st) <= Defs.HERO_USE_REACH - 1:
					_move(Vector2i.ZERO)
					s.enqueue(Commands.pack_deposit(s.tick, st.id))
					mode = "rest"
					rest_until = s.tick + (30 if hunter else REST_TICKS)
					return
				_walk_to_goals(_near_goals(Vector2i(st.x, st.y), Defs.HERO_USE_REACH - 2))
			"rest":
				_move(Vector2i.ZERO)
				if s.tick >= rest_until:
					mode = "gather"

	## Stone the hand-gatherer aims for: 8, or what the next unbuilt PLAN site costs on top of what open sites still
	## owe (the planner saves up for logs/stone instead of skipping ahead, so the hero has to bring it: seed 11's quarry
	## only had rock across the river and the stock sat at 8 below the mill's 20 for 30 min).
	func _stone_wanted() -> int:
		var c = s.colony
		var want := 8
		for i in PLAN.size():
			if not ids.has(i):
				var owed := 0
				for b in c.buildings:
					if not b.done:
						owed += int(Defs.bdef(b.kind).cost[R.STONE]) - int(b.delivered[R.STONE])
				want = maxi(want, owed + int(Defs.bdef(PLAN[i][0]).cost[R.STONE]))
				break
		return want

	## What to gather by hand: berries when food is short, stone when the next site lacks it, else wood.
	func _pick_gather() -> Vector2i:
		var c = s.colony
		var want: Array = [T.FOREST]
		if c.food_meals() < c.population() * 2:
			want = [T.BUSH]
		elif int(c.stock[R.STONE]) < _stone_wanted():
			want = [T.BOULDER, T.ROCK]
		var h: Vector2i = s.hero_tile()
		for r in range(1, 30):
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					if maxi(absi(ox), absi(oy)) != r:
						continue
					var x := posmod(h.x + ox, Defs.WORLD_W)
					var y := h.y + oy
					if want.has(s.world.tile(x, y)) and not skip.has(Defs.tkey(x, y)) and not s.world.blocked.has(Defs.tkey(x, y)) \
							and Defs.tile_dist(Vector2i(x, y), c.home) <= 40:
						if _reachable_near(Vector2i(x, y), Defs.HERO_REACH - 1):
							return Vector2i(x, y)
						skip[Defs.tkey(x, y)] = true
		return Vector2i(-1, -1)

	func _hunt() -> void:
		if s.pack_count(R.MEAT) >= s.pack_limit() - Defs.GRAZER_MEAT:
			mode = "deposit"
			path = null
			_attack(0)
			return
		var best = null
		var bd := 1 << 40
		for c in s.creatures.list:
			if c.k != Defs.Creature.GRAZER:
				continue
			var dx := Defs.wrap_delta_sub(c.x, s.hero_x)
			var dy: int = c.y - s.hero_y
			var d := dx * dx + dy * dy
			if d < bd:
				bd = d
				best = c
		if best == null or bd > (40 * Defs.SUB) * (40 * Defs.SUB):
			_attack(0)
			_walk_to_goals(_near_goals(s.colony.home, 3))
			return
		var dx := Defs.wrap_delta_sub(best.x, s.hero_x)
		var dy: int = best.y - s.hero_y
		var d := Vector2i(signi(dx) if absi(dx) > 160 else 0, signi(dy) if absi(dy) > 160 else 0)
		_unstick(d)
		_attack(best.id if bd < 600 * 600 else 0)

	func _attack(id: int) -> void:
		if id != att_id:
			att_id = id
			s.enqueue(Commands.attack(s.tick, id != 0, id))

	## Straight-line chase with a sideways detour when blocked (the QA-1 hunter's steering).
	func _unstick(d: Vector2i) -> void:
		var hp := Vector2i(s.hero_x, s.hero_y)
		still = still + 1 if hp == last and d != Vector2i.ZERO else 0
		last = hp
		if still >= 10:
			var flip: int = 1 if (s.tick / 300) % 2 == 0 else -1
			d = Vector2i(d.y * flip, -d.x * flip) if d != Vector2i.ZERO else Vector2i(flip, 0)
		_move(d)

	func _move(d: Vector2i) -> void:
		if d != dir:
			dir = d
			s.enqueue(Commands.move(s.tick, d.x, d.y))

	## Follows an A* path to any of `goals` ({tile key: true}). False if there is no path.
	func _walk_to_goals(goals: Dictionary) -> bool:
		var h: Vector2i = s.hero_tile()
		if goals.has(Defs.tkey(h.x, h.y)):
			_move(Vector2i.ZERO)
			path = null
			return true
		var hp := Vector2i(s.hero_x, s.hero_y)
		still = still + 1 if hp == last and dir != Vector2i.ZERO else 0
		last = hp
		if path == null or (path as Array).is_empty() or still >= 20:
			still = 0
			_refresh_reach()
			var open := {}
			for k in goals:
				if reach.has(k):
					open[k] = true
			var aim: int = goals.keys()[0] if not goals.is_empty() else Defs.tkey(h.x, h.y)
			if open.is_empty() or (aim == fail_aim and s.tick < fail_until):
				path = null
				fails += 1
				_move(Vector2i.ZERO)
				return false
			path = Pathfind.find(s.world, h, open, Defs.key_tile(aim))
			if path == null:
				fail_aim = aim
				fail_until = s.tick + FAIL_BACKOFF
				reach_tick = -(1 << 40)     # the flood was stale: redo it before the next search
				fails += 1
				_move(Vector2i.ZERO)
				return false
			if (path as Array).is_empty():
				_move(Vector2i.ZERO)
				return true
		var w := Defs.key_tile((path as Array).back())
		var dx := Defs.wrap_delta_sub(w.x * Defs.SUB + Defs.SUB / 2, s.hero_x)
		var dy: int = w.y * Defs.SUB + Defs.SUB / 2 - s.hero_y
		if absi(dx) <= 40 and absi(dy) <= 40:
			(path as Array).pop_back()
		_move(Vector2i(signi(dx) if absi(dx) > 40 else 0, signi(dy) if absi(dy) > 40 else 0))
		return true

	## Floods the open ground connected to the hero's tile (4-way = the pathfinder's 8-way without corner cutting),
	## within REACH_R of home. Redone each THINK, when a building appears or goes, or when the hero left it.
	func _refresh_reach() -> void:
		var h: Vector2i = s.hero_tile()
		var nb: int = s.colony.buildings.size()
		if s.tick - reach_tick < THINK_TICKS and nb == reach_nb and reach.has(Defs.tkey(h.x, h.y)):
			return
		reach_tick = s.tick
		reach_nb = nb
		reach = {}
		var home: Vector2i = s.colony.home
		var lim := maxi(reach_r, Defs.tile_dist(h, home) + 6)   # a hunter far out still floods back home
		var open: Array = [h]
		reach[Defs.tkey(h.x, h.y)] = true
		var i := 0
		while i < open.size():
			var q: Vector2i = open[i]
			i += 1
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx := posmod(q.x + d.x, Defs.WORLD_W)
				var ny := q.y + d.y
				var k := Defs.tkey(nx, ny)
				if reach.has(k) or Defs.tile_dist(Vector2i(nx, ny), home) > lim or not s.world.passable(nx, ny):
					continue
				reach[k] = true
				open.append(Vector2i(nx, ny))

	## True if open ground the hero can walk to lies within r tiles of p.
	func _reachable_near(p: Vector2i, r: int) -> bool:
		_refresh_reach()
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if reach.has(Defs.tkey(posmod(p.x + ox, Defs.WORLD_W), p.y + oy)):
					return true
		return false

	func _near_goals(center: Vector2i, r: int) -> Dictionary:
		var g := {}
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				var x := posmod(center.x + ox, Defs.WORLD_W)
				var y := center.y + oy
				if s.world.passable(x, y):
					g[Defs.tkey(x, y)] = true
		return g

	## Night: within 3 tiles of the nearest finished campfire, else beside a shelter, else by the crate.
	func _warm_goals() -> Dictionary:
		var best = null
		for kind in ["campfire", "shelter"]:
			var bd := 1 << 30
			for b in s.colony.buildings:
				if b.done and b.kind == kind and Defs.tile_dist(s.hero_tile(), Vector2i(b.x, b.y)) < bd:
					bd = Defs.tile_dist(s.hero_tile(), Vector2i(b.x, b.y))
					best = b
			if best != null:
				break
		if best == null:
			return _near_goals(s.colony.home, 3)
		return _near_goals(Vector2i(best.x, best.y), 3 if best.kind == "campfire" else 2)

	func _nearest_storage():
		var best = null
		var bd := 1 << 30
		for b in s.colony.buildings:
			if b.done and Defs.bdef(b.kind).has("store") and int(Defs.bdef(b.kind).store) > 0:
				var d := Defs.tile_dist(s.hero_tile(), Vector2i(b.x, b.y))
				if d < bd:
					bd = d
					best = b
		return best

	func _spot(kind: String, near: Vector2i) -> Vector2i:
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
					# simfix3: and the hero can walk up to it (seed 11's crate sits on a river bank: the storage went
					# to the far bank, 8 tiles away but a 202-tile walk round).
					if ok and _reachable_near(Vector2i(x + sz.x / 2, y + sz.y / 2), maxi(sz.x, sz.y)):
						return Vector2i(x, y)
		return Vector2i(-1, -1)

	## simfix4: where a sensible player rebuilds a gatherer that ran dry: the spot with at least REBUILD_MIN_TILES of
	## its goods in range that colonists walk to soonest (a 4-way flood from the crate over the colony radius), else
	## the spot with the most (at least GATHER_MIN_TILES). Seed 2's landing has no rock within 50 tiles, only scattered
	## boulders: the old pick (next to the nearest boulder) gave a 5-boulder quarry, then no spot at all, so stone
	## stayed at 0 and the bakery (20 stone + 6 cut stone) never went up. Rare (a gatherer ran dry): a full scan, with
	## a summed-area table of the goods' tiles for the in-range counts.
	func _gather_spot(kind: String) -> Vector2i:
		var c = s.colony
		var d: Dictionary = Defs.bdef(kind)
		var types: Array = d.gather
		var rad := int(d.radius)
		var sz: Vector2i = d.size
		var home: Vector2i = c.home
		var cr := Defs.COLONY_RADIUS
		var r0 := cr + rad + 2
		var w := 2 * r0 + 1
		var regrows := {T.STUMP: T.FOREST, T.BUSH_PICKED: T.BUSH}   # as Colony.gather_tiles: regrowing tiles count
		var sat := PackedInt32Array()
		sat.resize((w + 1) * (w + 1))
		var walk := PackedInt32Array()
		walk.resize(w * w)
		walk.fill(-1)
		var open: Array = []
		for j in w:
			var row := 0
			for i in w:
				var x := posmod(home.x - r0 + i, Defs.WORLD_W)
				var y := home.y - r0 + j
				var tt: int = s.world.tile(x, y)
				if types.has(tt) or types.has(regrows.get(tt, -1)):
					row += 1
				sat[(j + 1) * (w + 1) + i + 1] = sat[j * (w + 1) + i + 1] + row
				if absi(i - r0) <= 2 and absi(j - r0) <= 2 and s.world.passable(x, y):
					walk[j * w + i] = 0
					open.append(j * w + i)
		var k := 0
		while k < open.size():
			var q: int = open[k]
			k += 1
			for dd: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var ni: int = q % w + dd.x
				var nj: int = q / w + dd.y
				if ni < 0 or nj < 0 or ni >= w or nj >= w or walk[nj * w + ni] >= 0 \
						or not s.world.passable(posmod(home.x - r0 + ni, Defs.WORLD_W), home.y - r0 + nj):
					continue
				walk[nj * w + ni] = walk[q] + 1
				open.append(nj * w + ni)
		var good: Array = []          # [walk, -tiles, ox, oy]
		var weak: Array = []          # [-tiles, walk, ox, oy]
		for oy in range(-cr, cr - sz.y + 2):
			for ox in range(-cr, cr - sz.x + 2):
				var i0 := ox + sz.x / 2 + r0 - rad
				var j0 := oy + sz.y / 2 + r0 - rad
				var i1 := i0 + 2 * rad + 1
				var j1 := j0 + 2 * rad + 1
				var n: int = sat[j1 * (w + 1) + i1] - sat[j0 * (w + 1) + i1] - sat[j1 * (w + 1) + i0] + sat[j0 * (w + 1) + i0]
				if n < Defs.GATHER_MIN_TILES:
					continue
				var best := -1
				for ry in range(-1, sz.y + 1):
					for rx in range(-1, sz.x + 1):
						var v: int = walk[(oy + ry + r0) * w + ox + rx + r0]
						if v >= 0 and (best < 0 or v < best):
							best = v
				if best < 0:
					continue
				if n >= REBUILD_MIN_TILES:
					good.append([best, -n, ox, oy])
				else:
					weak.append([-n, best, ox, oy])
		var lex := func(a: Array, b: Array) -> bool:
			for e in 4:
				if a[e] != b[e]:
					return a[e] < b[e]
			return false
		good.sort_custom(lex)
		weak.sort_custom(lex)
		for lst in [good, weak]:
			for e in lst:
				var x := posmod(home.x + int(e[2]), Defs.WORLD_W)
				var y := home.y + int(e[3])
				if s.placement_error(kind, x, y) != "":
					continue
				var ok := true
				for ry in range(-1, sz.y + 1):
					for rx in range(-1, sz.x + 1):
						if not s.world.passable(posmod(x + rx, Defs.WORLD_W), y + ry):
							ok = false
				if ok:
					return Vector2i(x, y)
		return Vector2i(-1, -1)

	## The nearest tile of `terrain` the colonists can walk up to (simfix3: seeds 7 and 14 put the quarry by rock
	## across a river, where nobody could reach it).
	func _nearest_terrain(terrain: int, from: Vector2i, max_r: int) -> Vector2i:
		for r in max_r:
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					if maxi(absi(ox), absi(oy)) == r and s.world.tile(from.x + ox, from.y + oy) == terrain 							and _reachable_near(Vector2i(posmod(from.x + ox, Defs.WORLD_W), from.y + oy), 1):
						return Vector2i(posmod(from.x + ox, Defs.WORLD_W), from.y + oy)
		return Vector2i(-1, -1)
