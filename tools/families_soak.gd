extends SceneTree
## Lane families: a headless multi-year soak of the life cycle (births, aging, deaths) on a working colony.
## godot --headless --path . -s tools/families_soak.gd   (env COLONY_SOAK_SEEDS="1,2,3", COLONY_SOAK_DAYS=36 = 3 game years,
## COLONY_SOAK_EVERY=2 days per row, COLONY_SOAK_BEDS=60 bed cap). Cloud: tools/cloud_families_soak.sh.
## A light "governor" stands in for the player once a game day: houses while free beds < 3 (up to the bed cap),
## a farm or forager per 4 people (2 a day while meals per head < 8), storage when it fills, workers onto food buildings first. No food or people are cheated in:
## all food comes from the colony's own farms/foragers, so births follow real food per head.
## Rows: "SOAK row seed= day= pop= kids= adults= elders= births_y= deaths_y= born= old_deaths= meals_head= hunger= beds=
## pull= ms_tick=". End: "SOAK end seed= ..." with totals, min/max population and the oldest age seen.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Families = preload("res://sim/families.gd")
const R = Defs.Res

func _init() -> void:
	var seeds_s := OS.get_environment("COLONY_SOAK_SEEDS")
	var seeds: Array = []
	for p in (seeds_s if seeds_s != "" else "1,2,3").split(","):
		seeds.append(int(p))
	var days := int(OS.get_environment("COLONY_SOAK_DAYS")) if OS.get_environment("COLONY_SOAK_DAYS") != "" else 36
	var every := int(OS.get_environment("COLONY_SOAK_EVERY")) if OS.get_environment("COLONY_SOAK_EVERY") != "" else 2
	var bed_cap := int(OS.get_environment("COLONY_SOAK_BEDS")) if OS.get_environment("COLONY_SOAK_BEDS") != "" else 60
	for sd in seeds:
		_run(sd, days, every, bed_cap)
	quit(0)

func _run(sd: int, days: int, every: int, bed_cap: int) -> void:
	var s = Sim.new()
	s.new_game(sd)
	var c = s.colony
	var f = s.families
	for k in ["storage", "farm", "farm", "forager", "house"]:
		_place(c, k)
	var min_pop := 1 << 30
	var max_pop := 0
	var oldest := 0
	var t0 := Time.get_ticks_usec()
	var ticks := 0
	for d in days:
		_govern(c, bed_cap)
		var u0 := Time.get_ticks_usec()
		for i in Defs.DAY_TICKS:
			s.step()
		ticks += Defs.DAY_TICKS
		var day_us := Time.get_ticks_usec() - u0
		var pop: int = c.population()
		min_pop = mini(min_pop, pop)
		max_pop = maxi(max_pop, pop)
		for a in c.agents:
			oldest = maxi(oldest, Families.age_days(a, s.tick))
		if (d + 1) % every == 0 or d == days - 1:
			var b: Dictionary = f.bands(c)
			print("SOAK row seed=%d day=%d pop=%d kids=%d adults=%d elders=%d births_y=%d deaths_y=%d born=%d old_deaths=%d meals_head=%d hunger=%d beds=%d pull=%d ms_tick=%.3f" % [
				sd, d + 1, pop, b.children, b.adults, b.elders, f.births_year, f.deaths_year, f.births_total, f.deaths_old_total,
				c.food_meals() / maxi(1, pop), c.hunger, c.housing_capacity(), f.pull_score(), day_us / 1000.0 / Defs.DAY_TICKS])
	var avg_ms := (Time.get_ticks_usec() - t0) / 1000.0 / maxi(1, ticks)
	print("SOAK end seed=%d days=%d pop=%d min_pop=%d max_pop=%d born=%d old_deaths=%d settlers_and_landing=%d oldest_days=%d avg_ms_tick=%.3f" % [
		sd, days, c.population(), min_pop, max_pop, f.births_total, f.deaths_old_total,
		c.population() - f.births_total + f.deaths_old_total, oldest, avg_ms])

## Once a game day, like a player who keeps up: housing first, then food, then storage; staff food first.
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
	for kind in ["farm", "forager", "woodcutter"]:
		for b in c.buildings:
			if b.kind == kind and b.done and int(b.workers) < int(Defs.bdef(kind).cap):
				c.set_workers(b.id, int(Defs.bdef(kind).cap))

## A finished building of `kind` on the nearest free spot (2+ tiles from the crate); its id or 0.
func _place(c, kind: String) -> int:
	for off: Vector2i in c._rings(20):
		if maxi(absi(off.x), absi(off.y)) < 3 or posmod(off.x, 3) != 0 or posmod(off.y, 3) != 0:
			continue                      # a 3-tile grid: 2x2 buildings keep 1-tile lanes (no walled-in pockets)
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0
