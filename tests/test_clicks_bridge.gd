extends RefCounted
## Lane v030-clicks item 2: "Hold left click to remove it" on a bridge's panel is true in all three ways (as the hero, in
## Build mode, in Command mode), and refused with "Step off the bridge first" while my hero or a soldier of mine is on it.
## Red before: a bridge's row says buildable false, so _left_press and hold_to_remove (game/main.gd) never began the hold,
## and the refusal did not exist.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Bridges = preload("res://sim/bridges.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const Main = preload("res://game/main.gd")
const Rig = preload("res://tests/clicks_rig.gd")

const VP := Vector2i(1280, 720)
const FRAME := 0.05
const WAYS := ["hero", "build", "command"]
const KIND := "bridge_wood"

static func _tile(p: Vector2i, i: int) -> Vector2i:
	return Vector2i(Defs.wrap_x(p.x + i), p.y)

## A bank tile beside my hero with 3 tiles of water carved to its right and the other bank behind them, all within reach:
## the deck is p + 1 .. p + 3. (-1, -1) and a failed check = no room.
func _river(t, m) -> Vector2i:
	var h: Vector2i = m.my_hero_tile()
	var free := func(x: int, y: int) -> bool:
		if y == h.y or Defs.tile_dist(h, Vector2i(Defs.wrap_x(x + 2), y)) > 3:
			return false
		for i in 5:
			if m.building_at(Vector2i(Defs.wrap_x(x + i), y)) != 0:
				return false
		return true
	var p := Rig.spot_near(m, free, 1)
	t.check(p.x >= 0, "room for a river beside the hero")
	if p.x >= 0:
		for i in 5:
			var q := _tile(p, i)
			m.sim.world.tile(q.x, q.y)       # loads the chunk: set_tile only edits loaded ones
			m.sim.world.set_tile(q.x, q.y, Defs.Terrain.WATER if i > 0 and i < 4 else Defs.Terrain.GRASS)
	return p

## A main with my bridge over that river: [main, bridge id, bank tile]. Id 0 (and a failed check) = it was not built.
func _world(t, tag: String, finished := true, players := 1) -> Array:
	var s = Sim.new()
	s.new_game(6161)
	s.step()
	var m = Rig.main_at(t, tag, VP, s)
	Rig.unlock(m)
	if players > 1:
		Main.add_debug_players(m.sim, players)
		t.check(m.sim.players.size() == players, "%s: %d colonies" % [tag, m.sim.players.size()])
	var p := _river(t, m)
	var id := 0
	if p.x >= 0:
		var c = m.my_colony()
		var q := _tile(p, 4)
		t.check(Bridges.error(c, KIND, p.x, p.y, q.x, q.y) == "", "%s: a bridge fits (%s)" % [tag, Bridges.error(c, KIND, p.x, p.y, q.x, q.y)])
		id = Bridges.place(c, KIND, p.x, p.y, q.x, q.y)
		if id > 0 and finished:
			c.debug_complete(id)
	t.check(id > 0, "%s: the bridge is there" % tag)
	Rig.settle(m)
	return [m, id, p]

func _enter(t, m, way: String) -> void:
	if way == "build":
		Rig.build_mode(t, m)
	elif way == "command":
		Rig.key(m, KEY_V)
		Rig.frames(m, 40)
		Rig.settle(m)
		t.check(m.command.active, "key V opens Command mode")
	else:
		Rig.frames(m, 40)

## The deck tile a player would press: the first two, whichever has no colonist in front of it.
func _at(m, p: Vector2i) -> Vector2:
	m.selection._process(0.016)   # the tree runs it every frame in the game; before its first run it sees nobody
	for i in [1, 2]:
		var at: Vector2 = m.tile_to_screen(_tile(p, i))
		if m.selection.colonist_at(at) == 0:
			return at
	return m.tile_to_screen(_tile(p, 1))

## Press, 60% of the hold, `mid`, another 60%, let go.
func _hold(m, at: Vector2, mid := Callable()) -> void:
	var n := int(round(m.DECON_HOLD_S * 0.6 / FRAME))
	Rig.button(m, at, true)
	Rig.frames(m, n, FRAME)
	if mid.is_valid():
		mid.call()
	Rig.frames(m, n, FRAME)
	Rig.steps(m, 3)
	Rig.button(m, at, false)

func _soldier(m, pid: int, at: Vector2i) -> int:
	return m.sim.army.spawn("militia", AD.player_faction(pid), at.x * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)

func scene_test_clicks_bridge_hold_takes_it_down(t) -> void:
	for way: String in WAYS:
		var w := _world(t, "brdown" + way)
		var m = w[0]
		var id: int = w[1]
		if id > 0:
			_enter(t, m, way)
			var ring := [0.0, null]
			_hold(m, _at(m, w[2]), func():
				ring[0] = m.decon_t
				ring[1] = m.my_colony().building(id))
			t.check(ring[0] > 0.0 and ring[1] != null, "%s: the ring fills, the bridge still stands (%.2f)" % [way, ring[0]])
			t.check(m.my_colony().building(id) == null, "%s: held %.1f s: the bridge is gone" % [way, m.DECON_HOLD_S])
			var q := _tile(w[2], 2)
			t.check(m.sim.world.tile(q.x, q.y) == Defs.Terrain.WATER, "%s: its deck is water again" % way)
		Rig.done(m)

func scene_test_clicks_bridge_not_under_my_own_feet(t) -> void:
	for way: String in WAYS:
		var w := _world(t, "brbusy" + way)
		var m = w[0]
		var id: int = w[1]
		if id > 0:
			var far := _tile(w[2], 3)          # the deck's last tile: not the bridge's own x, y and not the one pressed
			var bank := _tile(w[2], 0)
			var was := Vector2i(m.sim.hero_x, m.sim.hero_y)
			m.sim.hero_x = far.x * Defs.SUB + Defs.SUB / 2
			m.sim.hero_y = far.y * Defs.SUB + Defs.SUB / 2
			_enter(t, m, way)
			t.check(m.my_hero_tile() == far, "%s: my hero stands on the deck" % way)
			_refused(t, m, id, w[2], way + ", hero on it")
			m.sim.hero_x = was.x
			m.sim.hero_y = was.y
			Rig.frames(m, 40)
			var u := _soldier(m, 0, far)
			t.check(u >= 0, "%s: a soldier of mine" % way)
			if u >= 0:
				_refused(t, m, id, w[2], way + ", soldier on it")
				CommandsArmy.put(m.sim.army, u, bank.x, bank.y)
				m.hud._toast = ""
				var ring := [0.0]
				_hold(m, _at(m, w[2]), func():
					ring[0] = m.decon_t
					CommandsArmy.put(m.sim.army, u, far.x, far.y))
				t.check(ring[0] > 0.0, "%s: with him on the bank the hold begins (%.2f)" % [way, ring[0]])
				t.check(m.my_colony().building(id) != null, "%s: he walked on during the hold: the bridge stands" % way)
				t.check(m.hud._toast == Main.BRIDGE_BUSY, "%s: and it says why ('%s')" % [way, m.hud._toast])
				t.check(m.decon_t == 0.0 and m._left_mode == "", "%s: the ring is gone" % way)
		Rig.done(m)

func _refused(t, m, id: int, p: Vector2i, what: String) -> void:
	m.hud._toast = ""
	var ring := [-1.0]
	_hold(m, _at(m, p), func(): ring[0] = m.decon_t)
	t.check(ring[0] == 0.0, "%s: no ring (%.2f)" % [what, ring[0]])
	t.check(m.my_colony().building(id) != null, "%s: the bridge stands" % what)
	t.check(m.hud._toast == "Step off the bridge first", "%s: it says why ('%s')" % [what, m.hud._toast])
	m.deselect()

## An unfinished one has no deck: the hold cancels the site, whoever swims below it.
func scene_test_clicks_bridge_site_cancels(t) -> void:
	var w := _world(t, "brsite", false)
	var m = w[0]
	var id: int = w[1]
	if id > 0:
		var b = m.my_colony().building(id)
		t.check(not b.done, "still a site")
		var u := _soldier(m, 0, _tile(w[2], 3))
		t.check(u >= 0 and not m.bridge_busy(b), "a site is never busy")
		if u >= 0:
			CommandsArmy.put(m.sim.army, u, w[2].x, w[2].y)
		_enter(t, m, "hero")
		_hold(m, _at(m, w[2]))
		t.check(m.my_colony().building(id) == null, "the hold cancelled the site")
	Rig.done(m)

## Another player's bridge beside my hero stays, however I hold on it.
func scene_test_clicks_bridge_of_another_player_stays(t) -> void:
	var s = Sim.new()
	s.new_game(6161)
	s.step()
	var m = Rig.main_at(t, "brother", VP, s)
	Rig.unlock(m)
	Main.add_debug_players(m.sim, 2)
	t.check(m.sim.players.size() == 2, "two colonies")
	var p := _river(t, m)
	if m.sim.players.size() == 2 and p.x >= 0:
		var c = m.sim.players[1].colony
		var b: Dictionary = c._new_building(KIND, _tile(p, 1).x, p.y)   # place() wants his own land: straight in
		b.w = 3
		b.h = 1
		b["ax"] = 0
		Bridges._price(b, KIND)
		c._add_building(b)
		c.debug_complete(int(b.id))
		t.check(m.sim.world.decks.has(Defs.tkey(_tile(p, 2).x, p.y)), "his deck is open")
		for way: String in WAYS:
			_enter(t, m, way)
			_hold(m, _at(m, p))
			t.check(c.building(int(b.id)) != null, "%s: his bridge stands" % way)
			t.check(m.sim.world.decks.has(Defs.tkey(_tile(p, 2).x, p.y)), "%s: so does its deck" % way)
			m.deselect()
			if way == "build":
				m.build_mode.leave(true)
				Rig.frames(m, 5)
	Rig.done(m)

## Whose soldiers count: mine (main.me), not player 0's and not another player's. His can still fall in: accepted, the
## hold is a rule of the screen and the sim takes the command.
func scene_test_clicks_bridge_counts_my_own_soldiers(t) -> void:
	var w := _world(t, "brpid", true, 2)
	var m = w[0]
	var id: int = w[1]
	if id > 0 and m.sim.players.size() == 2:
		var b = m.my_colony().building(id)
		t.check(not m.bridge_busy(b), "nobody on it")
		t.check(_soldier(m, 1, _tile(w[2], 3)) >= 0, "player 2's soldier on my deck")
		t.check(not m.bridge_busy(b), "he does not count for me")
		m.me = 1
		var his: bool = m.bridge_busy(b)
		m.me = 0
		t.check(his, "he does on his own screen")
	Rig.done(m)

## A colonist on the bridge within my reach does not take the hold (Shift and a click still picks him), as on any building.
## Red before: game/selection_layer.gd _left_press asked the row's buildable, so the press selected him.
func scene_test_clicks_bridge_hold_past_a_colonist(t) -> void:
	var w := _world(t, "brcol")
	var m = w[0]
	var id: int = w[1]
	if id > 0:
		_enter(t, m, "hero")
		var q := _tile(w[2], 2)
		var a = null
		for x in m.my_colony().agents:
			if not x.inside:
				a = x
				break
		t.check(a != null, "a colonist outdoors")
		if a != null:
			a.x = q.x * Defs.SUB + Defs.SUB / 2
			a.y = q.y * Defs.SUB + Defs.SUB / 2
			a.px = a.x
			a.py = a.y
			m.selection._process(0.016)   # as the tree does every frame: it takes the sim on its first run
			var at: Vector2 = m.tile_to_screen(q)
			t.check(m.selection.colonist_at(at) != 0, "he stands where I press")
			_hold(m, at)
			t.check(m.my_colony().building(id) == null, "the hold took the bridge down")
			t.check(m.selection.selected.is_empty(), "and selected nobody")
	Rig.done(m)

func test_clicks_bridge_every_deck_tile_over_the_seam(t) -> void:
	var b := {"x": Defs.WORLD_W - 2, "y": 50, "w": 4, "h": 1}
	for x in [Defs.WORLD_W - 2, Defs.WORLD_W - 1, 0, 1]:
		t.check(Main.on_deck(b, Vector2i(x, 50)), "x %d is deck" % x)
	for q: Vector2i in [Vector2i(Defs.WORLD_W - 3, 50), Vector2i(2, 50), Vector2i(0, 49), Vector2i(0, 51)]:
		t.check(not Main.on_deck(b, q), "%s is not" % q)
	var up := {"x": 7, "y": 20, "w": 1, "h": 5}
	t.check(Main.on_deck(up, Vector2i(7, 24)) and not Main.on_deck(up, Vector2i(7, 25)) and not Main.on_deck(up, Vector2i(8, 22)), "north to south too")
