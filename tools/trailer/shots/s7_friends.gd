extends "res://tools/trailer/town_shot.gd"
## Shot 7: two players. The second one's hero walks into the first one's town, both with their name and colour, and
## the second one's courier comes in with a letter. The game's own local two-player world (no network session).

var _at: Vector2
var _goal: Vector2
var _way: Array = []         # the street corners the friend walks to, one after the other
var _side := 1               # the friend walks in from this side, over land
const CourierRoute = preload("res://sim/courier_route.gd")

func setup() -> void:
	frames = int(arg("frames", 180))
	focus = Vector2(float(arg("gx", 4.2)), float(arg("gy", 7)))
	crew = 1
	grow()
	main.add_debug_players(sim, 2)
	sim.enqueue(Commands.player_names(sim.tick, 0, arg("me", "Rowan"), "", 0))
	sim.enqueue(Commands.player_names(sim.tick, 1, arg("friend", "Sam"), "", int(arg("color", 4))))
	run(4)
	note("players=%d friend home=%s" % [sim.players.size(), sim.players[1].colony.home if sim.players.size() > 1 else "-"])
	at_day(float(arg("day", 0.3)))
	calm()
	_goal = Vector2(home) + focus
	_side = 1 if land_on(1) >= land_on(-1) else -1
	_way = [Vector2(home) + Vector2(3.0, 2.9), _goal + Vector2(-1.2, 0)]      # along the street, then down to the meeting place
	hero_to(_goal)
	var f = sim.players[1].hero
	var from := Vector2(home) + Vector2(float(arg("from", -12.0)), 2.9)
	f.x = posmod(int(from.x * Defs.SUB), Defs.WORLD_W_SUB)
	f.y = int(from.y * Defs.SUB)
	f.prev_x = f.x
	f.prev_y = f.y
	var way := CourierRoute.plan(sim.world, sim.players[1].colony.home, w(home))
	note("courier way %d tiles, reason %d" % [way.size(), CourierRoute.last_reason])
	sim.players[1].colony.add_colonists(6)
	sim.events.clear()
	var c := Commands.letter(sim.tick, 0, arg("text", "Traders at my dock. Come over!"), "", 0, CourierRoute.encode(way))
	c["by"] = 1
	sim.enqueue(c)
	run(2)
	note("letter said %s" % str(sim.events).left(300))
	_courier(int(arg("left", 160)))
	_at = _goal + Vector2(-2.0, -3.1)
	look(_at, float(arg("zoom", 3)))

## Setup only: the letter left its colony long ago; its courier now has `left` ticks of road to go.
func _courier(left: int) -> void:
	for c in sim.letters.couriers:
		var cum: PackedInt32Array = sim.letters.cum_of(c)
		if cum.is_empty():
			continue
		c.t0 = sim.tick + left - cum[cum.size() - 1]
		sim.letters.next_due = mini(sim.letters.next_due, sim.tick + left)
		note("courier path=%d ticks=%d ends at %s" % [cum.size(), cum[cum.size() - 1], Defs.key_tile(c.path[c.path.size() - 1])])
	note("couriers=%d letters=%d" % [sim.letters.couriers.size(), sim.letters.letters.size()])

func frame(i: int) -> void:
	var f = sim.players[1].hero
	var d := Vector2.ZERO
	while not _way.is_empty():
		d = _way[0] - Vector2(f.x, f.y) / Defs.SUB
		if d.length() > 0.15:
			break
		_way.pop_front()
		d = Vector2.ZERO
	var m := Commands.move(sim.tick, int(signf(d.x)) if absf(d.x) > 0.1 else 0, int(signf(d.y)) if absf(d.y) > 0.1 else 0)
	m["by"] = 1
	sim.enqueue(m)
	look(_at + Vector2.RIGHT * float(i - frames / 2) * 0.5 / (Defs.TILE_PX * main.zoom), main.zoom)
