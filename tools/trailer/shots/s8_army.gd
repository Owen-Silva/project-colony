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
	run(int(arg("pre", {"march": 10, "walls": 60}.get(_part, 24))))
	look(_at, float(arg("zoom", 2)))

func _piece(t: int, k: String) -> void:
	var x := w(Vector2i(_gx + t, 0)).x
	sim.enqueue(Commands.wall(sim.tick, x, _wy, x, _wy, k))

## The column, front first: `d` tiles outside the gate (minus = still inside, on the main street).
func _march() -> void:
	var k := 0
	for e in [["heavy_tank", 2, 5, 2, 3], ["rifleman", 12, 0, 3, 1], ["heavy_tank", 2, -5, 2, 3], ["rifleman", 12, -11, 3, 1],
			["rifleman", 12, -16, 3, 1]]:
		var at := Vector2i(_gx - (int(e[3]) - 1) * maxi(int(e[4]), 1) / 2, _wy + int(e[2]))
		var q := squad(e[0], e[1], at, e[3], e[4])
		sim.army.squads.form[q] = AD.Form.COLUMN if e[0] == "rifleman" else AD.Form.LINE
		order([q], "move", Vector2i(_gx, _wy + 34 - k * 5))
		k += 1
	_at = Vector2(_gx, _wy + float(arg("dy", 1.5)))

func _raid(size: int) -> void:
	squad("rifleman", 12, Vector2i(_gx - 13, _wy - 1), 12)     # the garrison stands right behind the wall and shoots over it
	squad("rifleman", 12, Vector2i(_gx + 2, _wy - 1), 12)
	squad("machine_gunner", 6, Vector2i(_gx - 8, _wy - 2), 6, 3)
	if size > 1:
		# Tanks in two echelons go forward; the guns stay behind the wall.
		for t in [[-10, 3], [-5, 4], [4, 4], [9, 3], [-7, 1], [7, 1]]:
			var q := squad("heavy_tank", 1, Vector2i(_gx + t[0], _wy + t[1]), 1)
			sim.army.squads.stance[q] = AD.Stance.AGGRESSIVE
			sim.army.set_order(q, AD.Op.ATTACK, w(Vector2i(_gx + t[0], 0)).x, _wy + int(arg("push", 9)) + t[1])
		squad("sp_artillery", 3, Vector2i(_gx - 7, _wy - 3), 3, 7)
	var foe := _wy + int(arg("foe", 13 if size == 1 else 12))
	var fs: Array = []
	for k in (3 if size == 1 else 9):
		# loose lines over the whole width, not blocks
		var fq := squad(["bandit_gunner", "bandit_thug", "bandit_musket"][k % 3], 12, Vector2i(_gx - 15 + (k % 3) * 11 + k / 3 * 2, foe + (k / 3) * 3 + k % 2),
			6, 2, AD.Faction.BANDIT)
		sim.army.squads.form[fq] = AD.Form.LOOSE
		fs.append(fq)
	if size > 1:
		fs.append(squad("bandit_technical", 5, Vector2i(_gx - 12, foe + 3), 5, 5, AD.Faction.BANDIT))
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

func frame(i: int) -> void:
	sim.events.clear()
	look(_at + Vector2.RIGHT * float(i - frames / 2) * float(arg("pan", 0.5)) / (Defs.TILE_PX * main.zoom), main.zoom)
