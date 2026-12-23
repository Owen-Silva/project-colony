extends RefCounted
## Lane space-wire, review of 12-23 (space2r): a hero, a town and its shelter stay right when their player is somewhere
## else: on another planet, aboard, asleep or out of the game. One test per finding.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Universe = preload("res://sim/space/universe.gd")
const Flights = preload("res://sim/space/flights.gd")
const Rest = preload("res://sim/space/rest.gd")
const Pad = preload("res://sim/space/pad.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")

# --- Helpers ---------------------------------------------------------------------------------------------------------

## One player without a name (a game that was never shared) with a full rocket. -> [universe, pad id, planet]
static func _solo() -> Array:
	var u = Universe.around(PadTest._town(0))
	return [u, F._rocket(u), u.target()]

## Saved and loaded: the same game, or a FAIL. -> the loaded one
static func _again(t, u, what: String):
	var two := Z._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "%s: the same after a load (%s)" % [what, two[0]])
	return two[1]

# --- The tests -------------------------------------------------------------------------------------------------------

func test_apart_a_solo_hero_is_in_one_place(t) -> void:
	var g := _solo()
	var u = g[0]
	var to: int = g[2]
	t.check(not u.home.mp_world() and not u.home.to_dict().has("absent"), "setup: nobody has a name, the save says nothing new")
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	var v = _again(t, u, "aboard")
	t.check(F._here(v, 0) == [] and v.where(0) == -1 and v.online(0), "still aboard: he stands on %s" % [F._here(v, 0)])
	var at: Vector2i = u.good_spots(to, 0)[0]
	F._do(u, Commands.space_launch(0, g[1], to, at.x, at.y))
	F._arrive(u, 1)
	v = _again(t, u, "on the other planet")
	t.check(F._here(v, 0) == [to] and F._here(u, 0) == [to], "he stands there only: %s" % [F._here(v, 0)])
	F._do(u, Commands.space_load(0, -1, {"hero": true}), 0, to)
	F._do(u, Commands.space_launch(0, -1, 0), 0, to)
	F._arrive(u, 1)
	Z._steps(u, Rest.LOOK)
	t.check(u.asleep(to) and F._here(u, 0) == [0], "home again, the other planet sleeps")
	F._do(u, Z._order(to, true), 0, to)
	Z._steps(u, Rest.CALL + 2)
	t.check(u.awake(to) and F._here(u, 0) == [0], "it wakes without a second hero: %s" % [F._here(u, 0)])
