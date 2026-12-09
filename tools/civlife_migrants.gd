extends SceneTree
## Lane civlife: how many migrant groups reach the player's colony per game year (full Sim, headless).
## godot --headless --path . -s tools/civlife_migrants.gd   (env COLONY_MIG_SEEDS "1,2,3", COLONY_MIG_YEARS 3,
## COLONY_MIG_STATES "thriving,struggling,starving", COLONY_MIG_POLICIES "open,limited,closed", COLONY_MIG_BEDS 60 bed cap).
## Cloud: tools/cloud_civlife_migrants.sh (one seed per job).
## thriving   = the families_soak governor once a game day: houses while free beds < 3 (to the bed cap), a farm and a
##              forager while food buildings x 4 < people or meals < 8 a head, storage when full, food jobs staffed.
## struggling = the same start and houses, but food from ONE forager only (no farms ever): people outgrow the food.
## starving   = houses and storage only, no food building at all: the landing's food runs out.
## Groups are watched on the road every 600 ticks (a group to the player walks >= 7500 ticks, so none is missed):
##   to_player = groups that set off for (or were redirected to) the colony; arrived = those that reached it;
##   offered / accepted = their people / the people families took. lost = groups from civs in the player's range
##   that went to a civ instead, with the winning civ's pull and the colony's pull at the time.
## Rows: "MIG year seed= state= policy= year= to_player= arrived= offered= accepted= lost= rival_pull= pull_then=
##   pull_avg= pull_min= pull_max= pop= hungry_days= launched=". End: "MIG run ..." per run (per-year averages).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")

const SCAN := 600

func _init() -> void:
	var seeds := _ints(_env("COLONY_MIG_SEEDS", "1,2,3"))
	var years := int(_env("COLONY_MIG_YEARS", "3"))
	var bed_cap := int(_env("COLONY_MIG_BEDS", "60"))
	for sd in seeds:
		for st in _env("COLONY_MIG_STATES", "thriving,struggling,starving").split(","):
			for pol in _env("COLONY_MIG_POLICIES", "open,limited,closed").split(","):
				_run(sd, years, String(st), String(pol), bed_cap)
	quit(0)

static func _env(k: String, d: String) -> String:
	var v := OS.get_environment(k)
	return v if v != "" else d

static func _ints(s: String) -> Array:
	var out: Array = []
	for p in s.split(","):
		out.append(int(p))
	return out

func _run(sd: int, years: int, state: String, policy: String, bed_cap: int) -> void:
	var t0 := Time.get_ticks_msec()
	var s = Sim.new()
	s.new_game(sd)
	var c = s.colony
	var f = s.families
	var life = s.civs.life
	s.enqueue({"type": "set_immigration_policy", "policy": policy})
	s.apply_due()
	var start: Array = ["storage", "farm", "farm", "forager", "house"]
	if state == "struggling":
		start = ["storage", "forager", "house"]
	elif state == "starving":
		start = ["storage", "house"]
	for k in start:
		_place(c, k)
	var seen := {}            # gid -> true: counted as set off for the player
	var watch := {}           # gid -> [arrive, people]: on the road to the player now
	var known := {}           # every gid seen (any destination)
	var tot := {"to": 0, "arr": 0, "off": 0, "acc": 0, "lost": 0}
	var acc0: int = life.player_received
	for y in years:
		var yr := {"to": 0, "arr": 0, "off": 0, "lost": 0, "rival": 0, "then": 0, "psum": 0, "pmin": 100, "pmax": 0,
			"hungry": 0}
		var gid0: int = life._gid
		var acc_y0: int = life.player_received
		for d in LC.YEAR_DAYS:
			if state == "thriving":
				_govern(c, bed_cap)
			else:
				_govern_poor(c, bed_cap)
			for i in Defs.DAY_TICKS:
				s.step()
				if s.tick % SCAN == 0:
					_scan(s, life, seen, watch, known, yr)
			var p: int = f.pull_score()
			yr.psum += p
			yr.pmin = mini(yr.pmin, p)
			yr.pmax = maxi(yr.pmax, p)
			if c.hunger > 0:
				yr.hungry += 1
		var acc_y: int = life.player_received - acc_y0
		print("MIG year seed=%d state=%s policy=%s year=%d to_player=%d arrived=%d offered=%d accepted=%d lost=%d rival_pull=%d pull_then=%d pull_avg=%d pull_min=%d pull_max=%d pop=%d hungry_days=%d launched=%d" % [
			sd, state, policy, y + 1, yr.to, yr.arr, yr.off, acc_y, yr.lost, yr.rival / maxi(1, yr.lost), yr.then / maxi(1, yr.lost),
			yr.psum / LC.YEAR_DAYS, yr.pmin, yr.pmax, c.population(), yr.hungry, life._gid - gid0])
		tot.to += yr.to
		tot.arr += yr.arr
		tot.off += yr.off
		tot.lost += yr.lost
	tot.acc = life.player_received - acc0
	print("MIG run seed=%d state=%s policy=%s years=%d to_player_y=%.1f arrived_y=%.1f accepted_y=%.1f lost_y=%.1f pop=%d migrants_total=%d ms=%d" % [
		sd, state, policy, years, float(tot.to) / years, float(tot.arr) / years, float(tot.acc) / years, float(tot.lost) / years,
		c.population(), f.migrants_total, Time.get_ticks_msec() - t0])

## Groups on the road now: new ones bound for the player; ones that reached it; new ones from civs in the player's
## range that went to a civ instead (the rival's pull vs ours).
func _scan(s, life, seen: Dictionary, watch: Dictionary, known: Dictionary, yr: Dictionary) -> void:
	var t: int = s.tick
	var on := {}
	for g in life.groups:
		var gid := int(g.gid)
		on[gid] = true
		var n := int(g.adults) + int(g.children) + int(g.elders)
		if not bool(g.home) and int(g.to) == -1:
			if not seen.has(gid):
				seen[gid] = true
				yr.to += 1
			watch[gid] = [int(g.arrive), n]
		if not known.has(gid):
			known[gid] = true
			if not bool(g.home) and int(g.to) >= 0:
				var h = life.civ[int(g.from)]
				var home: Vector2i = s.colony.home
				if life.dist(h.x, h.y, home.x, home.y) <= CD.PLAYER_MIGRATION_RANGE:
					yr.lost += 1
					yr.rival += life.pull_of(life.civ[int(g.to)])
					yr.then += s.families.pull_score()
	for gid in watch.keys():
		var w: Array = watch[gid]
		var gone := not on.has(gid)
		if int(w[0]) <= t:
			yr.arr += 1
			yr.off += int(w[1])
			watch.erase(gid)
		elif gone:
			watch.erase(gid)

## Like a player who keeps up (tools/families_soak.gd): housing first, then food, then storage; staff food first.
func _govern(c, bed_cap: int) -> void:
	var pop: int = c.population()
	var guard := 0
	while c.housing_capacity() - pop < 3 and c.housing_capacity() < bed_cap and guard < 3:
		guard += 1
		if _place(c, "house") == 0:
			break
	var farms := 0
	for b in c.buildings:
		if b.kind == "farm" or b.kind == "forager":
			farms += 1
	for k in 2:
		if farms * 4 < pop or c.food_meals() < pop * 8:
			if _place(c, "farm" if k == 0 else "forager") != 0:
				farms += 1
	if c.storage_free() < 60:
		_place(c, "storage")
	_staff(c)

## Houses and storage like the thriving governor, but no food building beyond the start's one forager.
func _govern_poor(c, bed_cap: int) -> void:
	var pop: int = c.population()
	var guard := 0
	while c.housing_capacity() - pop < 3 and c.housing_capacity() < bed_cap and guard < 3:
		guard += 1
		if _place(c, "house") == 0:
			break
	if c.storage_free() < 60:
		_place(c, "storage")
	_staff(c)

func _staff(c) -> void:
	for kind in ["farm", "forager", "woodcutter"]:
		for b in c.buildings:
			if b.kind == kind and b.done and int(b.workers) < int(Defs.bdef(kind).cap):
				c.set_workers(b.id, int(Defs.bdef(kind).cap))

## A finished building of `kind` on the nearest free spot (2+ tiles from the crate); its id or 0.
func _place(c, kind: String) -> int:
	for off: Vector2i in c._rings(20):
		if maxi(absi(off.x), absi(off.y)) < 3 or posmod(off.x, 3) != 0 or posmod(off.y, 3) != 0:
			continue
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0
