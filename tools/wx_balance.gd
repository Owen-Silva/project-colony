extends SceneTree
## Lane sun-l7: what the sun and the weather do to a normally run colony. The scripted sensible player of
## tests/test_balance.gd plays WXBAL_DAYS game days (default 20) on one seed and difficulty, with the sun and the weather
## off or on from the first tick; one "WXBAL ..." line per run (tools/cloud_wx_balance.sh runs the matrix and compares).
## env: WXBAL_SEED  WXBAL_DIFF 0 Peaceful, 1 Chill, 2 Hard  WXBAL_CFG off | sun | wx | both  WXBAL_DAYS
##   or drought | snow | storm: sun + weather on, and that weather (level 3) held over home WXBAL_HELD days (default 6)
##   from day 5 on; the 20 natural days at these homes hold no drought and no snow, so this is the only look at both.
## Fields: deaths (and by cause; "a night stalker" = the night attacks), hungry_s = seconds with a missed meal on the books, food_min =
## fewest meals in store after day 2, out = everything the colony produced, by resource below; shelter_s = seconds under a shelter call, weather_s = seconds of it by day;
## sky = share of the time each kind of weather (level 3 = storm) stood over home.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const TB = preload("res://tests/test_balance.gd")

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

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)

	func _note() -> void:
		super()
		var c = s.colony
		if deaths > _seen:
			var left := deaths - _seen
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
	Sim.sun_new_worlds = cfg == "sun" or cfg == "both" or held >= 0
	Sim.weather_new_worlds = cfg == "wx" or cfg == "both" or held >= 0
	var p := P.new(sd, diff)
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
	print("WXBAL %s" % JSON.stringify({"seed": sd, "diff": Defs.DIFFICULTY_NAMES[diff], "cfg": cfg, "days": days,
		"deaths": p.deaths, "causes": p.causes, "pop": c.population(), "built": p.ids.size(), "out": total,
		"hungry_s": p.hungry / 30, "food_min": p.food_min, "food_end": c.food_meals(), "down_s": p.down,
		"shelter_s": p.shelter / 30, "weather_s": p.shelter_day / 30, "storm_pct": snappedf(100.0 * p.storm / secs, 0.1),
		"slow_pct": snappedf(100.0 * p.slow / secs, 0.1), "drought_pct": snappedf(100.0 * p.drought / secs, 0.1),
		"sky": sky, "first": p.metrics().settler, "prod": prod, "pops": p.pops, "foods": p.foods,
		"ms": Time.get_ticks_msec() - t0}, "", false))
	quit(0)

func _env(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d
