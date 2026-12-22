extends SceneTree
## Lane sun-l7: what the sun and the weather do to a normally run colony. The scripted sensible player of
## tests/test_balance.gd plays WXBAL_DAYS game days (default 20) on one seed and difficulty, with the sun and the weather
## off or on from the first tick; one "WXBAL ..." line per run (tools/cloud_wx_balance.sh runs the matrix and compares).
## The world is the one Create New World makes (gen 2, biomes: Sim.GEN_GAME); WXBAL_GEN=1 = the old frozen generator, which
## has no biomes and so can never have a drought.
## env: WXBAL_SEED  WXBAL_DIFF 0 Peaceful, 1 Chill, 2 Hard  WXBAL_CFG off | sun | wx | both  WXBAL_DAYS
##   or drought | snow | storm: sun + weather on, and that weather (level 3) held over home WXBAL_HELD days (default 6)
##   from day 5 on.
##   Six days is a stress test, far past anything natural (see spells).
##   or spells: no colony; prints the longest unbroken spells anywhere on land over WXBAL_DAYS days ("WXBAL SPELL").
##   WXBAL_AT: where the colony lands. 0 (default) = where Create New World lands; 1, 2, ... = where the game's own random
##   landing puts player n of this world; snow | storm | heat = the place in this world with the most snow / level 3
##   storms / HEAT over those days. The off twin lands at the same place, so only the flags differ.
## Fields: deaths (and by cause; "a night stalker" = the night attacks), hungry_s = seconds with a missed meal on the books, food_min =
## fewest meals in store after day 2, out = everything the colony produced, by resource below; shelter_s = seconds under a shelter call, weather_s = seconds of it by day;
## death_days = the day of each death; home = where it landed.
## sky = share of the time each kind of weather (level 3 = storm) stood over home.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const TB = preload("res://tests/test_balance.gd")
const Player = preload("res://sim/player.gd")
const SCAN_STEP := 300      # ticks between two looks of the scan (10 s)

class P extends TB.Player:
	var causes := {}
	var hungry := 0
	var food_min := 1 << 30
	var shelter := 0
	var shelter_day := 0
	var sky := {}
	var storm := 0
	var drought := 0
	var slow := 0
	var down := 0
	var _seen := 0
	var pops: Array = []
	var foods: Array = []
	var last_events: Array = []
	var hold := -1            # Weather kind held over home, -1 = natural weather only
	var hold_days := 6
	var death_days: Array = []

	func _init(sd: int, diff: int, at := Vector2i(-1, -1)) -> void:
		super(sd, diff)
		if at.x >= 0:
			s.new_game(sd, at.x, at.y)
			s.enqueue(TB.Commands.set_difficulty(0, diff))
			_pop = s.colony.population()

	func _note() -> void:
		super()
		var c = s.colony
		if deaths > _seen:
			var left := deaths - _seen
			for i in left:
				death_days.append(snappedf(float(s.tick) / Defs.DAY_TICKS, 0.01))
			_seen = deaths
			var ev: Array = last_events if s.events.is_empty() else s.events
			for i in range(ev.size() - 1, -1, -1):
				var e := str(ev[i])
				if left > 0 and e.begins_with("A colonist died ("):
					var why := e.get_slice("(", 1).get_slice(")", 0)
					causes[why] = int(causes.get(why, 0)) + 1
					left -= 1
			if left > 0:
				causes["?"] = int(causes.get("?", 0)) + left
		if s.tick % 64 == 63:      # run() empties the list every 64th tick, before this is called
			last_events = s.events.duplicate()
		hungry += int(c.hunger > 0)
		shelter += int(c.night_call)
		if s.tick % 30 != 0:
			return
		if hold >= 0 and s.tick == Defs.DAY_TICKS * 5:
			Weather.force(s, hold, c.home.x, c.home.y, Defs.DAY_TICKS * hold_days, WD.STORM_LEVEL)
		var nt: bool = s.is_night()
		if c.night_call and not nt:
			shelter_day += 30
		down += c.downed_count()
		if s.tick > Defs.DAY_TICKS * 2:
			food_min = mini(food_min, c.food_meals())
		if s.weather_on:
			var b: int = Weather.cell_at(s, c.home.x, c.home.y)
			var k: String = WD.KIND_NAMES[b & 7]
			sky[k] = int(sky.get(k, 0)) + 1
			storm += int(((b >> 3) & 3) >= WD.STORM_LEVEL)
			drought += int(c.drought_days >= WD.DROUGHT_ONSET_DAYS)
			slow += int(c.move_pct < 100)
		if s.tick % Defs.DAY_TICKS == 0:
			pops.append(c.population())
			foods.append(c.food_meals())

func _init() -> void:
	var sd := _env("WXBAL_SEED", 1)
	var diff := _env("WXBAL_DIFF", 1)
	var days := _env("WXBAL_DAYS", 20)
	var cfg := OS.get_environment("WXBAL_CFG")
	var held: int = {"drought": Weather.HEAT, "snow": Weather.SNOW, "storm": Weather.RAIN}.get(cfg, -1)
	var where := OS.get_environment("WXBAL_AT")
	var worst := where in ["snow", "storm", "heat"]
	Sim.gen_new_worlds = _env("WXBAL_GEN", Sim.GEN_GAME)
	var at := Vector2i(-1, -1)
	if worst or cfg == "spells":
		Sim.sun_new_worlds = true
		Sim.weather_new_worlds = true
		at = _scan(sd, diff, days, where)
		if cfg == "spells":
			quit(0)
			return
	elif int(where) > 0:
		at = Player.land_point(sd, int(where), P.new(sd, diff).s.world.gen)
	Sim.sun_new_worlds = cfg == "sun" or cfg == "both" or held >= 0
	Sim.weather_new_worlds = cfg == "wx" or cfg == "both" or held >= 0
	var p := P.new(sd, diff, at)
	p.hold = held
	p.hold_days = _env("WXBAL_HELD", 6)
	if p.s.sun_on != Sim.sun_new_worlds or p.s.weather_on != Sim.weather_new_worlds:
		print("WXBAL BAD seed=%d the flags did not reach the world" % sd)
		quit(1)
		return
	var t0 := Time.get_ticks_msec()
	p.run(Defs.DAY_TICKS * days, "")
	var c = p.s.colony
	var total := 0
	var prod := {}
	for r in c.produced.size():
		if int(c.produced[r]) > 0:
			total += int(c.produced[r])
			prod[str(Defs.RES_NAMES[r]).to_lower()] = int(c.produced[r])
	var secs := maxi(1, p.s.tick / 30)
	var sky := {}
	for k in p.sky:
		sky[k] = snappedf(100.0 * p.sky[k] / secs, 0.1)
	print("WXBAL %s" % JSON.stringify({"seed": sd, "gen": p.s.world.gen_ver, "biome": p.s.world.biome(c.home.x, c.home.y), "diff": Defs.DIFFICULTY_NAMES[diff], "cfg": cfg, "days": days,
		"at": where if where != "" else "0", "home": [c.home.x, c.home.y], "death_days": p.death_days,
		"deaths": p.deaths, "causes": p.causes, "pop": c.population(), "built": p.ids.size(), "out": total,
		"hungry_s": p.hungry / 30, "food_min": p.food_min, "food_end": c.food_meals(), "down_s": p.down,
		"shelter_s": p.shelter / 30, "weather_s": p.shelter_day / 30, "storm_pct": snappedf(100.0 * p.storm / secs, 0.1),
		"slow_pct": snappedf(100.0 * p.slow / secs, 0.1), "drought_pct": snappedf(100.0 * p.drought / secs, 0.1),
		"sky": sky, "first": p.metrics().settler, "prod": prod, "pops": p.pops, "foods": p.foods,
		"ms": Time.get_ticks_msec() - t0}, "", false))
	quit(0)

## The weather of every land cell of the table over `days` days, without playing: one line per class of weather with the
## longest unbroken spell and the largest share of the time at one place. Returns the worst place for `where`.
func _scan(sd: int, diff: int, days: int, where: String) -> Vector2i:
	var s = P.new(sd, diff).s
	var cells: Array = []
	for j in WD.TAB_H:
		for i in WD.TAB_W:
			var at := Vector2i((i << WD.TAB_CELL_SHIFT) + 128, (j << WD.TAB_CELL_SHIFT) + 128)
			if s.world.gen.land_label(at.x, at.y) >= 0:
				cells.append(at)
	var steps := Defs.DAY_TICKS * days / SCAN_STEP
	var names := ["snow", "snow3", "storm3", "rain3", "heat"]
	var worst := Vector2i(-1, -1)
	var run: Array = []
	var total: Array = []
	var best: Array = []        # [longest, cell, end step] per class
	for k in names.size():
		var z := PackedInt32Array()
		z.resize(cells.size())
		run.append(z)
		total.append(z.duplicate())
		best.append([0, 0, 0])
	var day0: int = s.day * Defs.DAY_TICKS + s.day_time - s.tick
	for n in steps:
		s.tick = n * SCAN_STEP
		s.day = (day0 + s.tick) / Defs.DAY_TICKS
		s.day_time = (day0 + s.tick) % Defs.DAY_TICKS
		Weather.refresh(s)
		for q in cells.size():
			var b: int = Weather.cell_at(s, cells[q].x, cells[q].y)
			var kd := b & 7
			var top := ((b >> 3) & 3) >= WD.STORM_LEVEL
			for k in names.size():
				var hit: bool = [kd == WD.SNOW, kd == WD.SNOW and top, Weather.stormy(b), kd == WD.RAIN and top, kd == WD.HEAT][k]
				if hit:
					run[k][q] += 1
					total[k][q] += 1
					if run[k][q] > best[k][0]:
						best[k] = [run[k][q], q, n]
				else:
					run[k][q] = 0
	for k in names.size():
		var w := 0
		for q in cells.size():
			if total[k][q] > total[k][w]:
				w = q
		print("WXBAL SPELL seed=%d days=%d land_cells=%d %s longest_s=%d at=%s day=%.1f most_pct=%.1f at=%s mean_pct=%.2f" % [sd, days,
			cells.size(), names[k], best[k][0] * SCAN_STEP / 30, cells[best[k][1]], float(best[k][2]) * SCAN_STEP / Defs.DAY_TICKS,
			100.0 * total[k][w] / steps, cells[w], 100.0 * _sum(total[k]) / (steps * maxi(1, cells.size()))])
		if (where == "snow" and k == 0) or (where == "storm" and k == 2) or (where == "heat" and k == 4):
			worst = cells[w]
	return worst

func _sum(a: PackedInt32Array) -> int:
	var n := 0
	for v in a:
		n += v
	return n

func _env(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d
