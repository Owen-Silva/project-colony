extends "res://sim/sim.gd"
## Lane planet-look: a new game landed on another planet, for tests and picture tools only. new_game builds the home
## world; the first thing it does with it is look for a landing, so this swaps the planet in right there and the rest
## (camp, people, animals) is made on it.

var look_params := {}              # sim/space/planet_params.gd

static func land(seed_: int, params: Dictionary):
	var s = load("res://tests/planet_look_sim.gd").new()
	s.look_params = params
	s.new_game(seed_, -1, -1, 2)
	return s

func _ocean_landing(sx: int, sy: int, explicit: bool) -> Vector2i:
	if not look_params.is_empty():
		world = World.new(seed, 2, PackedByteArray(), look_params)
		var p: Vector2i = Player.land_point(seed, 0, world.gen)
		sx = p.x
		sy = p.y
	return super(sx, sy, explicit)
