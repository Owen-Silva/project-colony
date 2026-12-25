extends RefCounted
## v0.3.3: a friend who joins in the middle of a siege, at night, in a storm, plays the same game as the host. The army
## works the sun's arc, the weather table and the hit and sight numbers out at the start of each of its ticks
## (army.gd tick), so a machine that has just loaded does not hold them yet; here the two (three) worlds are compared
## at EVERY tick, saved once on the tick the weather table is made anew and once between two of them.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Skies = preload("res://tests/sky.gd")
const FT = preload("res://tests/test_first_turn.gd")

const TICKS := 2000

func test_sun_siege_a_joiner_plays_the_same(t) -> void:
	Skies.under(true, _siege_run.bind(t))

func _siege_run(_live: bool, t) -> void:
	var tt = load("res://tests/test_town_fight.gd")
	var w: Array = tt._siege(t)
	var h = w[0]
	if h == null:
		return
	tt._level(h, Defs.Difficulty.HARD)               # Hard: the weather also changes sight and hits
	var x: int = w[3]
	var y: int = w[4]
	h.civs.life.civ[w[1]].ad = 4000000
	var mine: Array = tt._troops(h, 48, x, y)
	h._raids_rebuild()
	Skies.clock(h, Defs.NIGHT_START + 100, x)
	Weather.force(h, Weather.RAIN, x, y, TICKS * 3, WD.STORM_LEVEL)
	tt._steps(h, 200)
	while h.tick % WD.REFRESH != 0:
		h.step()
	t.check(h.sun_on and h.weather_on and h.town_fight.fighting(w[2]), "a siege under the live sky")
	var worlds := [h, FT._load(SaveSystem.to_json(h, 1))]      # saved on the table's own tick
	var c: Dictionary = h.civs.sets[w[2]]
	var in_town := Vector2i(int(c.x), int(c.y))
	var t0 := Time.get_ticks_msec()
	var men0: int = _men(h)
	var night := 0
	var storm := 0
	var parted := -1
	for i in TICKS:
		if i == 13:
			worlds.append(FT._load(SaveSystem.to_json(h, 1)))   # and between two tables
		var cmds: Array = []
		match i:                                       # orders in the first turn after each load, and on the way
			0: cmds = [Commands.army_order(0, mine, "engage", in_town.x, in_town.y)]
			13: cmds = [Commands.army_order(0, mine.slice(0, 2), "move", x, y - 8), Commands.army_order(0, mine.slice(2), "engage", in_town.x, in_town.y)]
			400: cmds = [Commands.army_order(0, mine, "retreat", x, y)]
			700: cmds = [Commands.army_order(0, mine, "engage", in_town.x, in_town.y)]
			1500: cmds = [Commands.army_order(0, mine, "hold", x, y)]
		for s in worlds:
			for cmd in cmds:
				var one: Dictionary = cmd.duplicate(true)
				one["tick"] = s.tick
				s.enqueue(one)
			s.step()
		night += int(h.is_night_at(x))
		storm += int(Weather.kind_at(h, x, y) == Weather.RAIN and Weather.level_at(h, x, y) >= WD.STORM_LEVEL)
		var want: int = Lockstep.state_hash(h)
		for k in range(1, worlds.size()):
			if Lockstep.state_hash(worlds[k]) != want and parted < 0:
				parted = i
				t.check(false, "machine %d parts from the host %d ticks after the first load: %s" % [k, i, FT._apart(h, worlds[k])])
		if parted >= 0:
			break
	t.check(parted < 0, "the same at every tick")
	t.check(night == TICKS and storm == TICKS, "at night (%d ticks) and in a storm (%d) of %d" % [night, storm, TICKS])
	t.check(_men(h) < men0, "men fall: %d before, %d after" % [men0, _men(h)])
	print("SUN SIEGE: %d ticks on three machines in %d ms, %d of %d men left" % [TICKS, Time.get_ticks_msec() - t0, _men(h), men0])

static func _men(s) -> int:
	var n := 0
	for u in s.army.n:
		n += int(s.army.state[u] != AD.St.FREE)
	return n
