extends "res://tools/trailer/town_shot.gd"
## Shot 8, all at the town's own walls and coast.
##   --part=march   by day: the column leaves by the gate, tanks behind the infantry
##   --part=walls   at dusk: bandits come at the wall, towers and turrets answer
##   --part=sea     the navy off the coast, bombers over it (--airport=1)
##   --part=big     the last picture: tanks and guns before the wall, destroyers off the coast, bombers over

const CA = preload("res://sim/army/commands_army.gd")
var _part := "march"
var _at: Vector2
var _dir := Vector2.RIGHT
var _wall_x := 0
var _in := 1                 # +1: the town lies east of the wall, -1: west

func setup() -> void:
	_part = arg("part", "march")
	frames = int(arg("frames", 150))
	grow()
	if _part == "sea":
		return _sea()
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
	run(1)
	# The game's own wall command, piece by piece: the gate first, then the street through it, then the wall.
	_piece(g, "stone_gate")
	sim.enqueue(Commands.road(sim.tick, w(Vector2i(_wall_x + _in * 4, 0)).x, g, w(Vector2i(_wall_x + _in, 0)).x, g))
	sim.enqueue(Commands.road(sim.tick, w(Vector2i(_wall_x - _in, 0)).x, g, w(Vector2i(_wall_x - _in * 14, 0)).x, g))
	for y in range(y0, y1 + 1):
		if y != g:
			var off := absi(y - g) % 6
			_piece(y, "stone_wall" if off != 2 else ("gun_turret" if absi(y - g) % 12 == 8 else "tower"))
	sim.step()
	note("wall pieces %d said %s" % [col.walls.n, str(sim.events).left(300)])
	sim.step()
	reveal(Vector2i(_wall_x, g), 60)
	match _part:
		"march": _march(g)
		"walls": _raid(g, 1)
		"big": _raid(g, 2)
	run(int(arg("pre", 60)))
	look(_at, float(arg("zoom", 2)))

func _piece(y: int, k: String) -> void:
	var x := w(Vector2i(_wall_x, y)).x
	sim.enqueue(Commands.wall(sim.tick, x, y, x, y, k))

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

## The coast: destroyers in line off the harbour, bombers and fighters out of the town's airport, bandits on the shore.
func _sea() -> void:
	at_day(float(arg("day", 0.3)))
	calm()
	_in = 1
	var tr = sim.transport
	var pid: int = tr.port_of_building(int(town.port_ids.get("harbour", 0)))
	var berth: Vector2i = tr.ports[pid].berth if tr.ports.has(pid) else home
	var far := sea_lane(berth)
	var out := Vector2(far - berth).normalized()
	var side := out.orthogonal()
	var mid := Vector2(berth) + out * float(arg("off", 12))
	reveal(Vector2i(mid), 70)
	var line: Array = []
	for k in 3:
		line.append(Vector2i((mid + side * (float(k) * 6.0 - 14.0) + out * float(k % 2) * 2.0).round()))
	var dq := ships("destroyer", line)
	var pq := ships("patrol_boat", [Vector2i((mid + side * -10.0 - out * 5.0).round()), Vector2i((mid + side * -4.0 - out * 6.0).round())])
	for q in [dq, pq]:
		sim.enqueue(Commands.ship_order(sim.tick, q, [Vector2i((mid + side * 26.0).round())]))
	for kind in ["bomber"]:              # one airport has three berths
		sim.enqueue(CA.army_spawn(sim.tick, kind, AD.Faction.PLAYER, home.x, home.y, 3))
	sim.step()
	note("sea said %s units=%d" % [str(sim.events).left(300), sim.army.n])
	for q in sim.army.squads.n:
		if q != dq and q != pq and sim.army.squads.alive[q] > 0:
			sim.enqueue(CA.air_order(sim.tick, q, "go", w(Vector2i(mid.round())).x, int(mid.y)))
	run(int(arg("pre", 200)))
	_at = mid
	look(_at, float(arg("zoom", 2)))

func frame(i: int) -> void:
	sim.events.clear()
	look(_at + Vector2(-_in, 0) * float(i - frames / 2) * float(arg("pan", 0.5)) / (Defs.TILE_PX * main.zoom), main.zoom)
