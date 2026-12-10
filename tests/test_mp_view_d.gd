extends RefCounted
## Lane mp-view-d (the MP-VIEW gate's tooling): game/bench.gd's multiplayer setup and tools/mp_view_shots.gd.
## Bench._add_players tops a world up to N colonies (and is a no-op when they exist), Bench.build_colony for
## player K builds in K's colony through "by" = K commands (cheats: "pid" = K) and leaves player 0's untouched,
## and pid 0 sends exactly today's commands (no "by", no "pid"), so the single-player bench is unchanged.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Bench = preload("res://game/bench.gd")

const SEED := 77

func test_mp_view_d_pid0_commands_unchanged(t) -> void:
	var c: Dictionary = Bench._by(Commands.place(5, "farm", 10, 20), 0)
	t.check(not c.has("by"), "pid 0 place carries no 'by': %s" % [c])
	t.check(c == Commands.place(5, "farm", 10, 20), "pid 0 place == today's command")
	var g: Dictionary = Commands.cheat(5, "give", ["wheat", 30], 0)
	t.check(not g.has("pid") and g == Commands.cheat(5, "give", ["wheat", 30]), "pid 0 cheat == today's cheat")
	t.check(int(Bench._by(Commands.place(5, "farm", 1, 2), 2)["by"]) == 2, "pid 2 place carries by=2")
	t.check(Bench._flag("mp-view-d-no-such-flag") == "", "an absent flag reads as empty")

func test_mp_view_d_add_players(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var h0: Vector2i = s.players[0].colony.home
	Bench._add_players(s, 0)
	Bench._add_players(s, 1)
	t.check(s.players.size() == 1, "N <= 1 adds nobody (players %d)" % s.players.size())
	var before: int = s.state_hash()
	Bench._add_players(s, 3)
	t.check(s.players.size() == 3, "--mp-players=3 gives 3 players (got %d)" % s.players.size())
	Bench._add_players(s, 3)
	t.check(s.players.size() == 3, "a second call adds nobody (players %d)" % s.players.size())
	t.check(s.state_hash() != before, "the world changed when players joined")
	for p in s.players:
		t.check(p.colony != null and int(p.colony.pid) == int(p.pid), "player %d owns its colony" % p.pid)
		t.check(int(p.color) == int(p.pid), "player %d colour index %d" % [p.pid, p.color])
	for i in range(1, s.players.size()):
		var hi: Vector2i = s.players[i].colony.home
		var dx := absi(hi.x - h0.x)
		dx = mini(dx, Defs.WORLD_W - dx)
		t.check(maxi(dx, absi(hi.y - h0.y)) > Defs.COLONY_RADIUS, "player %d's home %s too close to %s" % [i, hi, h0])
	t.check(s.acting == 0, "acting %d after _add_players" % s.acting)

func test_mp_view_d_build_colony_for_player_1(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	Bench._add_players(s, 2)
	if s.players.size() != 2:
		t.check(false, "no second player")
		return
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	var n0: int = c0.buildings.size()
	var kinds := ["storage", "shelter", "house", "campfire", "sawmill", "farm"]
	var ids: Dictionary = Bench.build_colony(s, 6, 1, kinds)
	for i in 3:
		s.step()                                   # staffing + stock commands applied
	t.check(c0.buildings.size() == n0, "player 0's buildings changed: %d -> %d" % [n0, c0.buildings.size()])
	t.check(c1.buildings.size() >= 4, "player 1 got only %d buildings" % c1.buildings.size())
	for k in ids:
		t.check(c1.building(ids[k]) != null, "%s id %d is not in player 1's colony" % [k, ids[k]])
		t.check(c0.building(ids[k]) == null, "%s id %d is in player 0's colony" % [k, ids[k]])
		t.check(s.building_owner(ids[k]) == 1, "building_owner(%s) = %d (want 1)" % [k, s.building_owner(ids[k])])
	t.check(c1.population() >= 6, "player 1 colonists %d (want >= 6)" % c1.population())
	t.check(s.acting == 0, "acting %d after build_colony(pid 1)" % s.acting)

func test_mp_view_d_shots_tool_loads(t) -> void:
	var sc = load("res://tools/mp_view_shots.gd")
	t.check(sc != null and sc.can_instantiate(), "tools/mp_view_shots.gd compiles")
	if sc != null:
		t.check(sc._wrap_dx(Defs.WORLD_W - 3) == -3 and sc._wrap_dx(5) == 5, "_wrap_dx wraps the shortest way")
