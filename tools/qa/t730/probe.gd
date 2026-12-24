extends SceneTree
## tick-730: steps the speed test's own town (T7_TOWN=bench: seed 77 on the seam, as main.gd --bench) or the big-town test's
## (T7_TOWN=big, T7_POP people in four towns) without drawing, and writes what every tick cost (t730.gd).
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const Commands = preload("res://sim/commands.gd")
const Bench = preload("res://game/bench.gd")
const Big = preload("res://tools/bigtown_bench.gd")
const T = preload("res://sim/t730.gd")

func _init() -> void:
	var s = Sim.new()
	if OS.get_environment("T7_TOWN") == "big":
		var pop := int(OS.get_environment("T7_POP"))
		s.new_game(77)
		for i in 3:
			s.add_player("P%d" % (i + 1), "Free Folk", i + 1)
		for p in s.players:
			Big._build_town(p.colony, pop / 4)
	else:
		s.new_game(77, Defs.WORLD_W - 3, Sim.seam_row(World.new(77, 1), 12, 16), 1)
		s.enqueue(Commands.set_difficulty(s.tick, Defs.Difficulty.HARD))
		Bench.build_colony(s, 12, 0)
		s.enqueue(Commands.set_speed(s.tick, 3))
		s.day_time = Defs.NIGHT_START - 30 * 12
		var gp: Vector2i = Bench._nearest(s, [Defs.Terrain.GRASS], s.colony.home + Vector2i(10, -8))
		for i in 3:
			s.creatures.spawn(Defs.Creature.GRAZER, gp + Vector2i(i, 0))
			s.creatures.spawn(Defs.Creature.GRAZER, gp + Vector2i(-12 + i, 14))
	var n := 0
	while true:
		T.pre(n)
		var t0 := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - t0
		if T.post(s, n, dt):
			break
		n += 1
	quit(0)
