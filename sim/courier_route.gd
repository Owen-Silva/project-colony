extends RefCounted
## Courier routes (letters, v0.2.0): a full land path between two colonies 250-600 tiles apart.
## STUB (lead skeleton): a straight 8-neighbour line that gives up at the first impassable tile. The letters-route
## lane replaces the body with the real hierarchical planner; the signature is binding.
##
## plan(world, from, to) -> PackedInt32Array of Defs.tkey tile keys in walking order: keys[0] = from (when passable),
## every step to an 8-neighbour (wrap-aware), every tile passable, no corner cutting (a diagonal step needs both
## orthogonal neighbours passable), the last tile passable and within Chebyshev 2 of `to`. Empty = no land route.
## Deterministic (integers only, fixed tie-breaks) and computed in one call (no state kept between calls).

const Defs = preload("res://sim/defs.gd")   # (letters-sim: the stub did not parse without it; drop if the route lane has it)

static func plan(world, from: Vector2i, to: Vector2i) -> PackedInt32Array:
	var out := PackedInt32Array()
	var x := from.x
	var y := from.y
	if not world.passable(Defs.wrap_x(x), y):
		return out
	out.append(Defs.tkey(x, y))
	var guard := 0
	while Defs.tile_dist(Vector2i(Defs.wrap_x(x), y), Vector2i(Defs.wrap_x(to.x), to.y)) > 2 and guard < 4096:
		guard += 1
		var dx := signi(Defs.wrap_dx(to.x, x))
		var dy := signi(to.y - y)
		var nx := x + dx
		var ny := y + dy
		if dx != 0 and dy != 0:
			if not world.passable(Defs.wrap_x(nx), y) or not world.passable(Defs.wrap_x(x), ny):
				return PackedInt32Array()
		if not world.passable(Defs.wrap_x(nx), ny):
			return PackedInt32Array()
		x = nx
		y = ny
		out.append(Defs.tkey(x, y))
	return out
