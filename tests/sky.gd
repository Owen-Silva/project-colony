extends RefCounted
## A rule that must hold in every world is tested under BOTH skies: false = the shared clock and the old storms (worlds
## from before v0.3.3), true = the real sun and the weather. The tests set the hour and the storm at the colony's home
## through here; writing Sim.day_time / storm_t by hand says nothing about the home's own hour or weather.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sun = preload("res://sim/sun.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")

## Run `body` (a func(live: bool)) once under each sky: every new world made in it has that sky.
static func both(body: Callable) -> void:
	for live in [false, true]:
		under(live, body)

static func under(live: bool, body: Callable) -> void:
	var sun: bool = Sim.sun_new_worlds
	var weather: bool = Sim.weather_new_worlds
	Sim.sun_new_worlds = live
	Sim.weather_new_worlds = live
	print("SKY %s" % ("sun and weather" if live else "old clock and storms"))
	body.call(live)
	Sim.sun_new_worlds = sun
	Sim.weather_new_worlds = weather

## Make it `local` (0 = sunrise .. DAY_TICKS - 1) at tile column x (default: the first colony's home).
static func clock(s, local: int, x := -1) -> void:
	s.day_time = local if not s.sun_on else posmod(local - Sun.offset(x if x >= 0 else int(s.colony.home.x)), Defs.DAY_TICKS)

static func hour(s, x := -1) -> int:
	return s.local_time_at(x if x >= 0 else int(s.colony.home.x))

## No storm at the home for `ticks`, and none on its way there.
static func calm(s, ticks: int) -> void:
	if s.weather_on:
		s.wx_force = PackedInt32Array()
		Weather.force(s, Weather.CLEAR, s.colony.home.x, s.colony.home.y, ticks, 0)
		_forecast(s, Vector4i(-1, 0, 0, 0))
		return
	s.storm_t = 0
	s.storm_next = s.tick + ticks

## A storm (heavy rain) at the home from now on, for `ticks`.
static func storm(s, ticks: int) -> void:
	if s.weather_on:
		s.wx_force = PackedInt32Array()
		Weather.force(s, Weather.RAIN, s.colony.home.x, s.colony.home.y, ticks, WD.STORM_LEVEL)
		return
	s.storm_t = ticks

## No storm now, the next one reaches the home in `ticks`. Under the live sky this writes the forecast the rules ask
## for (Weather.storm_eta keeps its answer until the weather is made anew, every WD.REFRESH ticks).
static func storm_due(s, ticks: int) -> void:
	calm(s, ticks)
	if s.weather_on:
		_forecast(s, Vector4i(ticks + int(s.tick) - int(s.wxs.at), Weather.RAIN, WD.STORM_LEVEL, 0))

## What the forecast says at the home and where the hero stands (the clock card asks there), for any weather and for storms.
static func _forecast(s, v: Vector4i) -> void:
	for q: Vector2i in [s.colony.home, s.hero_tile()]:
		for storm_only in 2:
			s.wxs.eta[((posmod(q.x, Defs.WORLD_W) * 16384 + q.y) << 1) | storm_only] = v

static func stormy(s) -> bool:
	return Weather.stormy(Weather.cell_at(s, s.colony.home.x, s.colony.home.y)) if s.weather_on else s.storm_t > 0

## The day at the home (a new day begins at its own sunrise).
static func day(s) -> int:
	return Sun.local_day(int(s.day), int(s.day_time), int(s.colony.home.x)) if s.sun_on else int(s.day)

## The version a save of this world must carry.
static func save_version(live: bool) -> int:
	return SaveSystem.WEATHER_SAVE_VERSION if live else SaveSystem.SAVE_VERSION
