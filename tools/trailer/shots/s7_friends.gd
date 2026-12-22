extends "res://tools/trailer/town_shot.gd"
## Shot 7: two players. The second one's hero walks into the first one's town, both with their name and colour, and
## the second one's courier comes in with a letter. The game's own local two-player world (no network session).

var _at: Vector2
var _goal: Vector2

func setup() -> void:
	frames = int(arg("frames", 180))
	grow()
	main.add_debug_players(sim, 2)
	sim.enqueue(Commands.player_names(sim.tick, 0, arg("me", "Rowan"), "", 0))
	sim.enqueue(Commands.player_names(sim.tick, 1, arg("friend", "Sam"), "", int(arg("color", 1))))
	run(4)
	note("players=%d friend home=%s" % [sim.players.size(), sim.players[1].colony.home if sim.players.size() > 1 else "-"])
	at_day(float(arg("day", 0.3)))
	calm()
	_goal = Vector2(home) + Vector2(float(arg("gx", 0)), float(arg("gy", 2.5)))
	hero_to(_goal + Vector2(-0.8, 0))
	var f = sim.players[1].hero
	var from := _goal + Vector2(float(arg("from", 13)), 0.0)
	f.x = posmod(int(from.x * Defs.SUB), Defs.WORLD_W_SUB)
	f.y = int(from.y * Defs.SUB)
	f.prev_x = f.x
	f.prev_y = f.y
	var c := Commands.letter(sim.tick, 0, arg("text", "Traders at my dock. Come over!"))
	c["by"] = 1
	sim.enqueue(c)
	run(2)
	_courier(int(arg("left", 200)))
	_at = _goal + Vector2(2.0, -1.5)
	look(_at, float(arg("zoom", 2)))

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
	var dx := _goal.x + 0.9 - float(f.x) / Defs.SUB
	var m := Commands.move(sim.tick, -1 if dx < -0.1 else 0, 0)
	m["by"] = 1
	sim.enqueue(m)
	look(_at + Vector2.RIGHT * float(i - frames / 2) * 0.5 / (Defs.TILE_PX * main.zoom), main.zoom)
