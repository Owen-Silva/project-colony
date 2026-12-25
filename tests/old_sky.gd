extends RefCounted
## A new world as it was before v0.3.3: the shared clock and the old storms, whatever new worlds start with now
## (Defs.SUN_NEW_WORLDS, WeatherDefs.WEATHER_NEW_WORLDS). For tests of the sun-off rules and of /sun on, /weather on.

const Sim = preload("res://sim/sim.gd")

static func start(s, world_seed: int, gen: int = 0):
	var sun: bool = Sim.sun_new_worlds
	var weather: bool = Sim.weather_new_worlds
	Sim.sun_new_worlds = false
	Sim.weather_new_worlds = false
	s.new_game(world_seed, -1, -1, gen)
	Sim.sun_new_worlds = sun
	Sim.weather_new_worlds = weather
	return s
