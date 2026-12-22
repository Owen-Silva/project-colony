extends "res://tools/trailer/town_shot.gd"
## Shot 8, all at the town's own south wall (seen from the front, gate in the middle).
##   --part=march   by day: the column comes down the main street and out of the gate
##   --part=walls   at dusk: bandits come at the wall, riflemen, towers and turrets answer
##   --part=big     the last picture: tanks before the wall, destroyers off the beach, bombers over (--airport=1)

const CA = preload("res://sim/army/commands_army.gd")
var _part := "march"
var _at: Vector2
var _gx := 0                 # the gate's column
var _wy := 0                 # the wall's row

func keep_free() -> Array:
	_gx = home.x + int(arg("gx", 6))
	_wy = home.y + int(arg("wall", 19))
	note("land east %d west %d gate (%d, %d)" % [land_on(1), land_on(-1), _gx, _wy])
	return [Rect2i(_gx - 26, _wy - 4, 52, 6), Rect2i(_gx - 2, home.y + 5, 5, _wy - home.y - 5)]

func setup() -> void:
	_part = arg("part", "march")
	frames = int(arg("frames", 150))
	era = 2
	crew = 0
	grow(int(arg("spare", 45)))
	at_day(float(arg("day", {"march": 0.3, "walls": 0.645, "big": 0.5}.get(_part, 0.3))))
	calm()
	field(Rect2i(_gx - 26, _wy - 3, 52, 6), 0.0)
	field(Rect2i(_gx - 26, _wy, 52, 26), float(arg("leave", 0.12)))
	field(Rect2i(_gx - 3, home.y + 5, 7, 45), 0.0)              # the road out
	wild(Rect2i(_gx - 34, _wy + 3, 68, 30), float(arg("wild", 0.12)), func(x, _y): return absi(x - _gx) < 5)
	run(1)
	# The game's own wall command, piece by piece: the gate first, then the street through it, then the wall.
	for k in [-1, 0, 1]:                     # wide enough for a column of tanks
		_piece(k, "stone_gate")
	sim.enqueue(Commands.road(sim.tick, w(Vector2i(_gx, 0)).x, home.y + 5, w(Vector2i(_gx, 0)).x, _wy - 1))
	sim.enqueue(Commands.road(sim.tick, w(Vector2i(_gx, 0)).x, _wy + 1, w(Vector2i(_gx, 0)).x, _wy + 18))
	for t in range(-24, 25):
		var off := absi(t)
		if off > 1 and not wet(Vector2i(_gx + t, _wy)):
			_piece(t, "stone_wall" if off % 4 != 2 else ("gun_turret" if off % 8 == 6 else "tower"))
	sim.step()
	note("wall pieces %d said %s" % [col.walls.n, str(sim.events).left(200)])
	sim.step()
	reveal(Vector2i(_gx, _wy), 60)
	match _part:
		"march": _march()
		"walls": _raid(1)
		"big": _raid(2)
	if _part != "march":
		no_herd(Vector2(_gx, _wy + 8), 40.0)
	run(int(arg("pre", {"march": 70, "walls": 40}.get(_part, 10))))
	look(_at, float(arg("zoom", 3 if _part == "walls" else 2)))

func _piece(t: int, k: String) -> void:
	var x := w(Vector2i(_gx + t, 0)).x
	sim.enqueue(Commands.wall(sim.tick, x, _wy, x, _wy, k))

## The column, front first: `d` tiles outside the gate (minus = still inside, on the main street).
func _march() -> void:
	var k := 0
	# [what, how many, tiles beside the road, tiles in front of the wall, length of the group]
	for e in [["heavy_tank", 1, -1.6, 9.0, 1.0], ["heavy_tank", 1, 1.8, 5.5, 1.0], ["rifleman", 7, 0.0, 0.5, 6.0], ["heavy_tank", 1, -0.9, -5.0, 1.0],
			["rifleman", 7, 0.3, -9.5, 6.0], ["heavy_tank", 1, 1.2, -14.0, 1.0], ["machine_gunner", 4, 0.0, -17.0, 4.0], ["rifleman", 7, 0.0, -21.5, 6.0]]:
		var q := spread(e[0], e[1], Vector2(_gx + 0.5 + float(e[2]), _wy + float(e[3])), Vector2(0.1 if int(e[1]) == 1 else 3.4, e[4]), 1.05,
			AD.Faction.PLAYER, AD.Form.COLUMN)
		order([q], "move", Vector2i(_gx + roundi(float(e[2])), _wy + 46 - k * 3))
		k += 1
	_at = Vector2(_gx + float(arg("dx", -5)), _wy + float(arg("dy", 1.5)))       # the column beside the words, not under them
	plain_ground(_at, 2.0)

func _raid(size: int) -> void:
	squad("rifleman", 12, Vector2i(_gx - 13, _wy - 1), 12)     # the garrison stands right behind the wall and shoots over it
	squad("rifleman", 12, Vector2i(_gx + 2, _wy - 1), 12)
	squad("machine_gunner", 6, Vector2i(_gx - 8, _wy - 2), 6, 3)
	if size > 1:
		# Tanks in two echelons go forward; the guns stay behind the wall.
		for t in [[-15, 5], [-9, 2], [-4, 6], [5, 3], [11, 6], [16, 2]]:
			var q := squad("heavy_tank", 1, Vector2i(_gx + t[0], _wy + t[1]), 1)
			sim.army.squads.stance[q] = AD.Stance.AGGRESSIVE
			sim.army.set_order(q, AD.Op.ATTACK, w(Vector2i(_gx + t[0], 0)).x, _wy + int(arg("push", 9)) + t[1])
		for t in [[-12, -3], [-3, -5], [8, -4]]:
			squad("sp_artillery", 1, Vector2i(_gx + t[0], _wy + t[1]), 1)
		for t in [[-12.0, 4.0], [1.0, 5.0], [9.0, 5.0]]:          # infantry in the open between the tanks, well apart
			var iq := spread("rifleman", 6, Vector2(_gx + t[0], _wy + t[1]), Vector2(9, 4), 1.7)
			sim.army.squads.stance[iq] = AD.Stance.AGGRESSIVE
	var foe := _wy + int(arg("foe", 12 if size == 1 else 13))
	var fs: Array = []
	for k in (6 if size == 1 else 12):
		# scattered over the whole width and deep, wave after wave, not blocks
		var c := Vector2(_gx - 12 + (k % 3) * 12 + (k / 3 % 2) * 3, foe + (k / 3) * 5 + (k % 2) * 1.5)
		fs.append(spread(["bandit_gunner", "bandit_thug", "bandit_musket"][(k + k / 3) % 3], 9, c, Vector2(12, 5), 1.3, AD.Faction.BANDIT))
	if size > 1:
		for t in [[-14, 0], [-6, 3], [3, 1], [12, 2], [-10, 8], [7, 9]]:
			fs.append(squad("bandit_technical", 1, Vector2i(_gx + t[0], foe + t[1]), 1, 1, AD.Faction.BANDIT))
		var sea := open_water(Vector2i(_gx + int(arg("nx", 13)), _wy + int(arg("ny", 2))))
		if sea.x >= 0:                 # the navy off the beach shells the raiders, bombers come over
			var at: Array = [sea, open_water(sea + Vector2i(1, 7), 8)]
			sim.army.squads.stance[ships("destroyer", at)] = AD.Stance.AGGRESSIVE
			note("navy at %s" % [at])
		if arg("airport") != "":
			_bombers(Vector2i(_gx - 3, _wy + 7))
	for k in fs.size():                    # each squad comes straight on, so they do not bunch up at the gate
		var q: int = fs[k]
		sim.army.squads.stance[q] = AD.Stance.AGGRESSIVE
		sim.army.set_order(q, AD.Op.ATTACK, w(Vector2i(_gx - 10 + (k % 3) * 10, 0)).x, _wy + 1)
	_at = Vector2(_gx + float(arg("dx", 0 if size == 1 else 2)), _wy + float(arg("dy", 3.5)))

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

## Bandits still standing, by kind of loss: the log says when each one goes down, so the cut can start on the first.
var _foes := -1
func _count(i: int) -> void:
	var n := 0
	var cars := 0
	for u in sim.army.n:
		if sim.army.state[u] != AD.St.FREE and sim.army.faction[u] == AD.Faction.BANDIT:
			n += 1
			cars += 1 if String(AD.UNITS[sim.army.kind[u]].id) == "bandit_technical" else 0
	if n != _foes:
		_log.append("%d:%d/%d" % [i, n, cars])
		_foes = n
	if i == frames - 1 or i % 60 == 59:
		note("foes frame:left/cars %s" % " ".join(_log))
		_log.clear()
var _log: PackedStringArray = []

func frame(i: int) -> void:
	sim.events.clear()
	_count(i)
	look(_at + Vector2.RIGHT * float(i - frames / 2) * float(arg("pan", 0.5)) / (Defs.TILE_PX * main.zoom), main.zoom)
