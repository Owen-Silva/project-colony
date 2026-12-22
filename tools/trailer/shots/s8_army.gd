extends "res://tools/trailer/town_shot.gd"
## Shot 8 in three parts, all at the town's own walls and coast.
##   --part=march   by day: the column leaves by the gate, tanks behind the infantry
##   --part=walls   at dusk: bandits come at the wall, towers and turrets answer
##   --part=big     the last picture: tanks and guns before the wall, destroyers off the coast, bombers over

var _part := "march"
var _at: Vector2
var _dir := Vector2.RIGHT
var _wall_x := 0
var _in := 1                 # +1: the town lies east of the wall, -1: west

func setup() -> void:
	_part = arg("part", "march")
	frames = int(arg("frames", 150))
	grow()
	at_day(float(arg("day", 0.3 if _part == "march" else 0.66)))
	calm()
	# The wall stands across the main street on the land side.
	var e := _land(1)
	var wl := _land(-1)
	_in = -1 if e >= wl else 1
	_wall_x = home.x - _in * int(arg("wall", 27))
	note("land east %d west %d wall x %d" % [e, wl, _wall_x])
	var y0 := home.y - 13
	var y1 := home.y + 17
	for y in range(y0, y1 + 1):
		for dx in range(-3, 4):
			var p := w(Vector2i(_wall_x + dx, y))
			if terrain(p.x, p.y) in [T.FOREST, T.BUSH, T.BOULDER, T.ROCK, T.STUMP, T.BUSH_PICKED]:
				sim.world.set_tile(p.x, p.y, T.GRASS)
	var g := home.y + 2
	sim.enqueue(Commands.road(sim.tick, w(Vector2i(_wall_x + _in * 4, 0)).x, g, w(Vector2i(_wall_x - _in * 14, 0)).x, g))
	run(2)
	var a = sim.army
	var walls = col.walls
	var n := 0
	for y in range(y0, y1 + 1):
		var k := "concrete_wall"
		if y == g:
			k = "stone_gate"
		elif (y - g) % 6 == 0:
			k = "gun_turret" if (y - g) % 12 == 0 else "tower"
		var p := w(Vector2i(_wall_x, y))
		var why: String = walls.place(p.x, p.y, k, AD.Faction.PLAYER, 0)
		if why == "":
			n += 1
		elif y == g:
			note("gate: %s" % why)
	note("wall pieces %d army=%s" % [n, a != null])
	reveal(Vector2i(_wall_x, g), 60)
	match _part:
		"march": _march(g)
		"walls": _raid(g, 1)
		"big": _raid(g, 2)
	run(int(arg("pre", 60)))
	look(_at, float(arg("zoom", 2)))

func _land(s: int) -> int:
	var n := 0
	for x in range(0, 60):
		var p := w(home + Vector2i(s * x, 2))
		n += 1 if Defs.is_passable(terrain(p.x, p.y)) else 0
	return n

func _march(g: int) -> void:
	var out := Vector2i(_wall_x - _in * 40, g)
	var sqs: Array = []
	sqs.append(squad("rifleman", 12, Vector2i(_wall_x + _in * 5, g - 1), 4))
	sqs.append(squad("rifleman", 12, Vector2i(_wall_x + _in * 11, g - 1), 4))
	sqs.append(squad("light_tank", 3, Vector2i(_wall_x + _in * 17, g), 3, 3))
	sqs.append(squad("heavy_tank", 2, Vector2i(_wall_x + _in * 26, g), 2, 4))
	order(sqs, "move", out)
	_at = Vector2(_wall_x - _in * 3, g)

func _raid(g: int, size: int) -> void:
	var line := _wall_x - _in * 4
	squad("rifleman", 16, Vector2i(line - 1, g - 9), 2, 1)
	squad("machine_gunner", 4, Vector2i(line, g + 3), 1, 2)
	if size > 1:
		squad("heavy_tank", 4, Vector2i(line - _in * 2, g - 6), 1, 4)
		squad("sp_artillery", 3, Vector2i(_wall_x + _in * 5, g - 4), 1, 4)
	var foe := _wall_x - _in * int(arg("foe", 20))
	var fs: Array = []
	for k in 3 * size:
		fs.append(squad(["bandit_gunner", "bandit_thug", "bandit_musket"][k % 3], 12, Vector2i(foe - _in * (k / 3) * 5, g - 12 + (k % 3) * 8), 3, 1,
			AD.Faction.BANDIT))
	if size > 1:
		fs.append(squad("bandit_technical", 5, Vector2i(foe - _in * 4, g - 8), 1, 4, AD.Faction.BANDIT))
	for q in fs:
		sim.army.squads.stance[q] = AD.Stance.AGGRESSIVE
		sim.army.set_order(q, AD.Op.ATTACK, w(Vector2i(_wall_x, 0)).x, g)
	_at = Vector2(_wall_x - _in * int(arg("off", 8)), g)

func frame(i: int) -> void:
	sim.events.clear()
	look(_at + Vector2(-_in, 0) * float(i - frames / 2) * float(arg("pan", 0.5)) / (Defs.TILE_PX * main.zoom), main.zoom)
