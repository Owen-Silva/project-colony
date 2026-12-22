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
var _g := 0                  # the gate's row: where the main street ends
var _in := 1                 # +1: the town lies east of the wall, -1: west

func setup() -> void:
	_part = arg("part", "march")
	frames = int(arg("frames", 150))
	era = 2
	crew = 0
	grow(int(arg("spare", 70)))
	if _part == "sea":
		return _sea()
	at_day(float(arg("day", 0.3 if _part == "march" else 0.5)))
	calm()
	# The wall stands across the main street on the land side.
	var g := _g
	var y0 := home.y - 13
	var y1 := home.y + 17
	field(Rect2i(_wall_x - 3, y0, 7, y1 - y0 + 1), 0.0)
	field(Rect2i(_wall_x - 30 if _in > 0 else _wall_x, home.y - 16, 30, 36), float(arg("leave", 0.1)))
	field(Rect2i(mini(_wall_x, _wall_x - _in * 40), g - 1, 41, 4), 0.0)       # the road out
	run(1)
	# The game's own wall command, piece by piece: the gate first, then the street through it, then the wall.
	for k in [-1, 0, 1]:                     # wide enough for a column of tanks
		_piece(g + k, "stone_gate")
	sim.enqueue(Commands.road(sim.tick, w(Vector2i(home.x - _in * (27 if _in < 0 else 25), 0)).x, g, w(Vector2i(_wall_x + _in, 0)).x, g))
	sim.enqueue(Commands.road(sim.tick, w(Vector2i(_wall_x - _in, 0)).x, g, w(Vector2i(_wall_x - _in * 14, 0)).x, g))
	for y in range(y0, y1 + 1):
		var off := absi(y - g)
		if off > 1:
			_piece(y, "stone_wall" if off % 3 != 2 else ("gun_turret" if off % 6 == 5 else "tower"))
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

func keep_free() -> Array:
	if _part == "sea":
		return []
	var e := land_on(1)
	var wl := land_on(-1)
	_in = -1 if e >= wl else 1
	_wall_x = home.x - _in * int(arg("wall", 32))
	_g = home.y + (1 if _in < 0 else 4)
	note("land east %d west %d wall x %d gate y %d" % [e, wl, _wall_x, _g])
	return [Rect2i(_wall_x - 3, home.y - 14, 7, 33)]

func _piece(y: int, k: String) -> void:
	var x := w(Vector2i(_wall_x, y)).x
	sim.enqueue(Commands.wall(sim.tick, x, y, x, y, k))

func _march(g: int) -> void:
	var out := Vector2i(_wall_x - _in * 40, g)
	var sqs: Array = []
	sqs.append(squad("rifleman", 12, Vector2i(_wall_x - _in * 8 - 2, g - 1), 4))
	sqs.append(squad("rifleman", 12, Vector2i(_wall_x + _in * 5 - 2, g - 1), 4))
	sqs.append(squad("light_tank", 2, Vector2i(_wall_x - _in * 14 - 1, g), 2, 3))
	sqs.append(squad("heavy_tank", 2, Vector2i(_wall_x + _in * 10 - 2, g), 2, 4))
	for k in sqs.size():                     # every squad keeps its place in the column
		order([sqs[k]], "move", out + Vector2i(_in * [6, 14, 0, 22][k], 0))
	_at = Vector2(_wall_x - _in * int(arg("off", 4)), g - 1)

func _raid(g: int, size: int) -> void:
	var line := _wall_x - _in * 4
	var post := _wall_x + _in                # the garrison stands right behind the wall and shoots over it
	squad("rifleman", 11, Vector2i(post, g - 12), 1)
	squad("rifleman", 11, Vector2i(post, g + 2), 1)
	squad("machine_gunner", 6, Vector2i(post + _in, g - 8), 1, 3)
	squad("rifleman", 6, Vector2i(post + _in * 2, g - 1), 2)
	if size > 1:
		squad("heavy_tank", 4, Vector2i(line - _in * 2, g - 7), 1, 4)
		squad("sp_artillery", 3, Vector2i(_wall_x + _in * 5, g - 4), 1, 4)
	var foe := _wall_x - _in * int(arg("foe", 17))
	var fs: Array = []
	for k in 3 * size:
		fs.append(squad(["bandit_gunner", "bandit_thug", "bandit_musket"][k % 3], 12, Vector2i(foe - _in * (k / 3) * 5, g - 9 + (k % 3) * 7), 3, 1,
			AD.Faction.BANDIT))
	if size > 1:
		fs.append(squad("bandit_technical", 5, Vector2i(foe - _in * 4, g - 8), 1, 4, AD.Faction.BANDIT))
	if size > 1:                 # the navy off the beach shells the raiders, bombers come over
		var sea := open_water(Vector2i(_wall_x + int(arg("nx", -4)), g + int(arg("ny", -9))))
		if sea.x >= 0:
			var at: Array = []
			for k in 2:
				at.append(open_water(sea + Vector2i(k * 7, -k * 2), 8))
			var sq := ships("destroyer", at)
			sim.army.squads.stance[sq] = AD.Stance.AGGRESSIVE
			note("navy at %s" % [at])
		if arg("airport") != "":
			_bombers(Vector2i(foe + _in * 3, g - 2))
	for q in fs:
		sim.army.squads.stance[q] = AD.Stance.AGGRESSIVE
		sim.army.set_order(q, AD.Op.ATTACK, w(Vector2i(_wall_x, 0)).x, g)
	_at = Vector2(_wall_x - _in * int(arg("off", 6)), g + int(arg("dy", -2)))

## Bombers out of the town's own airport, sent to strike at `to`.
func _bombers(to: Vector2i, op := "strike") -> void:
	sim.enqueue(CA.army_spawn(sim.tick, "bomber", AD.Faction.PLAYER, home.x, home.y, 3))
	sim.step()
	note("bombers said %s" % str(sim.events).left(200))
	for q in sim.army.squads.n:
		if sim.army.squads.alive[q] > 0 and sim.army.squads.faction[q] == AD.Faction.PLAYER and _flies(q):
			sim.enqueue(CA.air_order(sim.tick, q, op, w(to).x, to.y))

func _flies(q: int) -> bool:
	var m: PackedInt32Array = sim.army.squads.members[q]
	return not m.is_empty() and String(AD.UNITS[sim.army.kind[m[0]]].id) == "bomber"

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
		var from: Vector2i = line[1] if q == dq else Vector2i((mid + side * -7.0 - out * 5.5).round())
		var way: Array = []
		for r in [30.0, 24.0, 18.0, 12.0, -24.0, -16.0]:
			var end := open_water(Vector2i((mid + side * r).round()), 6)
			way = sea_way(from, end) if end.x >= 0 else []
			if not way.is_empty():
				break
		note("way of squad %d: %s" % [q, way])
		if not way.is_empty():
			sim.enqueue(Commands.ship_order(sim.tick, q, way))
	sim.step()
	note("sea said %s units=%d" % [str(sim.events).left(300), sim.army.n])
	_bombers(Vector2i(mid.round()), "go")
	run(int(arg("pre", 200)))
	_at = mid
	look(_at, float(arg("zoom", 2)))

func frame(i: int) -> void:
	sim.events.clear()
	look(_at + Vector2(-_in, 0) * float(i - frames / 2) * float(arg("pan", 0.5)) / (Defs.TILE_PX * main.zoom), main.zoom)
