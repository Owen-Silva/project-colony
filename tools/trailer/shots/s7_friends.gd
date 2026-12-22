extends "res://tools/trailer/town_shot.gd"
## Shot 7: two players. The first one is felling a tree, the second one's hero walks into the town and takes the next
## tree, both with their name and colour, and the second one's courier comes in with a letter. The game's own local two-player world (no network session).

var _at: Vector2
var _goal: Vector2
var _way: Array = []         # the corners the friend walks to, one after the other
var _trees: Array = []       # [the first player's tree, the friend's, the first player's next one]
var _chops := false
const CourierRoute = preload("res://sim/courier_route.gd")

func keep_free() -> Array:
	return [Rect2i(home + Vector2i(-1, 5), Vector2i(11, 5))]

func setup() -> void:
	frames = int(arg("frames", 180))
	focus = Vector2(float(arg("gx", 4.2)), float(arg("gy", 7)))
	crew = 1
	grow()
	main.add_debug_players(sim, 2)
	sim.enqueue(Commands.player_names(sim.tick, 0, arg("me", "Rowan"), "", 0))
	sim.enqueue(Commands.player_names(sim.tick, 1, arg("friend", "Sam"), "", int(arg("color", 5))))
	run(4)
	note("players=%d friend home=%s" % [sim.players.size(), sim.players[1].colony.home if sim.players.size() > 1 else "-"])
	at_day(float(arg("day", 0.3)))
	calm()
	load("res://ui/game_theme.gd").ui_scale = int(arg("ui", 3))      # the game's own "UI size" option: bigger name labels
	_goal = Vector2(home) + focus
	field(Rect2i(home + Vector2i(-1, 5), Vector2i(11, 5)), 0.0)
	var t := Vector2i(int(arg("tx", 5)), int(arg("ty", 5)))         # between the street and the words
	_trees = [home + t, home + t + Vector2i(-4, 0), home + t + Vector2i(3, -1)]
	for q in _trees:
		sim.world.set_tile(posmod(q.x, Defs.WORLD_W), q.y, T.FOREST)
	hero_to(Vector2(_trees[0]) + Vector2(-0.35, 0.5))
	main._enq(Commands.gather(sim.tick, posmod(_trees[0].x, Defs.WORLD_W), _trees[0].y))
	var need: int = sim.hero_work_need("cut", _trees[0])       # the axe has been at it: the tree falls early in the shot
	for k in 600:
		sim.step()
		if sim.hero_work >= need - int(arg("lead", 45)):
			break
	note("work %d of %d" % [sim.hero_work, need])
	var f = sim.players[1].hero
	var from := Vector2(home) + Vector2(float(arg("fx", -8.8)), 2.45)      # along the street, then over the lawn
	_way = [Vector2(home) + Vector2(0.4, 2.45), Vector2(_trees[1]) + Vector2(-0.45, 0.5)]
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

## The first player's tree is down: he goes on to the next one.
func _next() -> void:
	if _trees.size() < 3 or terrain(_trees[0].x, _trees[0].y) == T.FOREST:
		return
	var d: Vector2 = Vector2(_trees[2]) + Vector2(-0.45, 0.5) - Vector2(sim.hero_x, sim.hero_y) / Defs.SUB
	if d.length() > 0.3:
		main.move_override = Vector2i(int(signf(d.x)) if absf(d.x) > 0.15 else 0, int(signf(d.y)) if absf(d.y) > 0.15 else 0)
		return
	main.move_override = Vector2i.ZERO
	var t: Vector2i = _trees.pop_back()
	main._enq(Commands.gather(sim.tick, posmod(t.x, Defs.WORLD_W), t.y))

func frame(i: int) -> void:
	var f = sim.players[1].hero
	var d := Vector2.ZERO
	while not _way.is_empty():
		d = _way[0] - Vector2(f.x, f.y) / Defs.SUB
		if d.length() > 0.3:
			break
		_way.pop_front()
		d = Vector2.ZERO
	var m: Dictionary = {}
	if not _way.is_empty():
		m = Commands.move(sim.tick, int(signf(d.x)) if absf(d.x) > 0.15 else 0, int(signf(d.y)) if absf(d.y) > 0.15 else 0)
	elif not _chops:
		_chops = true
		m = Commands.move(sim.tick, 0, 0)
		var g := Commands.gather(sim.tick, posmod(_trees[1].x, Defs.WORLD_W), _trees[1].y)
		g["by"] = 1
		sim.enqueue(g)
	if not m.is_empty():
		m["by"] = 1
		sim.enqueue(m)
	_next()
	if i % 40 == 0:
		note("frame %d work %d of %d, friend at %s" % [i, sim.hero_work, sim.hero_work_need("cut", _trees[0]), Vector2(f.x, f.y) / Defs.SUB - Vector2(home)])
	look(_at + Vector2.RIGHT * float(i - frames / 2) * 0.5 / (Defs.TILE_PX * main.zoom), main.zoom)
