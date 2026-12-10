extends RefCounted
## Army wave 1 wiring (lane army-wire-a): the sim hooks of orders_army.gd, walls.gd, raids.gd and relations.gd, end to
## end through Commands -> Sim._apply. Pure tests, no nodes.
## 1. commands: wall / wall_remove / army_order (patrol) / pvp round-trip through Sim._apply; an unknown wall piece is
##    refused; "pvp" from the host system list (by -1) applies, a player-stamped one (by >= 0) is refused;
## 2. army_order in a 2-player world refuses a list holding another player's squad (all or nothing);
## 3. a wall blocks world.passable and the army (blocks_move); a breach reopens the tile after one tick and tells
##    its owner; in a 2-player world the army sees every colony's walls and nobody removes another player's wall;
## 4. save/load: orders, a raid camp, PvP off and walls (one piece hurt) round-trip with equal hashes, then 60 ticks on;
##    the same with walls in a 2-player world;
## 5. peace guard: N=1 and N=2 worlds with no army commands save no raids/relations/walls keys and hash exactly as
##    without raids/relations (the hash does not see them); difficulty reaches raids and relations;
## 6. an old save (no raids/relations/walls keys) loads with fresh state and hashes as its source.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const Walls = preload("res://sim/army/walls.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Player = preload("res://sim/player.gd")

const SEED := 515151
const SEED_B := 7303

static func _by(cmd: Dictionary, by) -> Dictionary:
	if by != null:
		cmd["by"] = int(by)
	return cmd

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _duo(t, seed: int) -> Array:
	var s = Sim.new()
	s.new_game(seed)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "add_player failed")
	if p == null or s.players.size() != 2:
		return []
	return [s, p]

static func _rich(c) -> void:
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000

static func _squad_of(s, f: int) -> int:
	var best := -1
	for i in s.army.squads.n:
		if s.army.squads.is_live(i) and int(s.army.squads.faction[i]) == f:
			best = i
	return best

static func _spawn(s, kind: String, f: int, at: Vector2i, n: int) -> int:
	_apply_now(s, [CA.army_spawn(0, kind, f, at.x, at.y, n)])
	return _squad_of(s, f)

## A run of n open tiles (passable, no road, no hero) a few rows below colony c's home; (-1, -1) if none.
static func _free_run(s, c, n: int) -> Vector2i:
	var h: Vector2i = c.home
	var heroes: Array = []
	for p in s.players:
		heroes.append(s.hero_tile_for(p.pid))
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var ok := true
			for i in n:
				var x := posmod(h.x + dx + i, Defs.WORLD_W)
				var y := h.y + dy
				if y < 0 or y >= Defs.WORLD_H or not s.world.passable(x, y) or c.roads.has(Defs.tkey(x, y)) \
						or heroes.has(Vector2i(x, y)):
					ok = false
					break
			if ok:
				return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
	return Vector2i(-1, -1)

static func _has_event(s, sub: String) -> bool:
	for e in s.events:
		if str(e).contains(sub):
			return true
	return false

static func _roundtrip(t, s, what: String):
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
	t.check(err == "", "%s: load error %s" % [what, err])
	t.check(copy.state_hash() == s.state_hash(), "%s: loaded hash != live hash" % what)
	return copy

# --- 1. Commands ------------------------------------------------------------------------------------------------------

func test_wire_commands_roundtrip(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var c = s.colony
	_rich(c)
	var at := _free_run(s, c, 3)
	t.check(at.x >= 0, "no free run of 3 tiles near home")
	if at.x < 0:
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x + 2, at.y, "palisade")])
	t.check(c.walls.n == 3, "wall run of 3 placed %d pieces" % c.walls.n)
	t.check(c.walls.kind_at(at.x + 1, at.y) == Walls.kind_id("palisade"), "piece kind %d" % c.walls.kind_at(at.x + 1, at.y))
	t.check(c.walls.pid_at(at.x, at.y) == 0, "piece owner pid %d" % c.walls.pid_at(at.x, at.y))
	var spent := false
	for i in Defs.RES_COUNT:
		if c.stock[i] < 5000:
			spent = true
	t.check(spent, "the wall cost nothing (stock untouched)")
	_apply_now(s, [Commands.wall_remove(0, at.x + 1, at.y)])
	t.check(c.walls.n == 2 and c.walls.piece_at(at.x + 1, at.y) < 0, "wall_remove left %d pieces" % c.walls.n)
	t.check(s.world.passable(at.x + 1, at.y), "removed piece still blocks the tile")
	_apply_now(s, [Commands.wall(0, at.x + 1, at.y, at.x + 1, at.y, "no_such_piece")])
	t.check(c.walls.n == 2 and _has_event(s, "unknown wall piece"), "an unknown piece was not refused")
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "palisade")])
	t.check(c.walls.n == 2 and _has_event(s, "wall here already"), "a second piece on a wall tile was not refused")
	var far := Vector2i(posmod(c.home.x + Defs.COLONY_RADIUS + 20, Defs.WORLD_W), c.home.y)
	_apply_now(s, [Commands.wall(0, far.x, far.y, far.x, far.y, "palisade")])
	t.check(c.walls.n == 2 and _has_event(s, "too far"), "a piece outside the colony radius was not refused")
	# army_order patrol (orders_army.gd owns it; ticks from army.tick)
	var sq := _spawn(s, "militia", AD.Faction.PLAYER, c.home + Vector2i(5, 5), 3)
	t.check(sq >= 0, "no militia squad")
	if sq >= 0:
		_apply_now(s, [Commands.army_order(0, [sq], "patrol", c.home.x + 10, c.home.y + 5),
			Commands.army_order(0, [sq], "patrol", c.home.x + 14, c.home.y + 5, true)])
		# a fresh patrol point also queues the return point where the squad stands (orders_army.apply_order), so
		# patrol A + queued patrol B = [A, start, B]
		t.check(s.army.orders.queue_len(sq) == 3, "patrol queue %d (want 3: A, start, B)" % s.army.orders.queue_len(sq))
		for i in 30:
			s.step()
		t.check(s.army.orders.queue_len(sq) >= 1, "patrol vanished after 30 ticks (queue %d)" % s.army.orders.queue_len(sq))
	# pvp: single player, no "by" (= player 0, the host)
	t.check(s.relations.pvp_setting == true, "PvP default should be on")
	_apply_now(s, [Commands.pvp(0, false)])
	t.check(s.relations.pvp_setting == false, "pvp off (no by) did not apply")

func test_wire_pvp_host_only(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	t.check(s.relations.pvp_setting == true, "PvP default should be on")
	_apply_now(s, [_by(Commands.pvp(0, false), -1)])
	t.check(s.relations.pvp_setting == false, "host system pvp (by -1) did not apply")
	_apply_now(s, [_by(Commands.pvp(0, true), 1)])
	t.check(s.relations.pvp_setting == false, "a player-stamped pvp (by 1) changed the setting")
	_apply_now(s, [_by(Commands.pvp(0, true), 0)])
	t.check(s.relations.pvp_setting == false, "a player-stamped pvp (by 0) changed the setting")
	_apply_now(s, [_by(Commands.pvp(0, true), -1)])
	t.check(s.relations.pvp_setting == true, "host system pvp back on did not apply")
	t.check(s.relations.set_pvp(false, 1, s.tick) != "", "relations.set_pvp accepted by 1")
	t.check(Commands.scope_of("pvp") == Commands.WORLD and Commands.scope_of("wall") == Commands.PLAYER
		and Commands.scope_of("wall_remove") == Commands.PLAYER and Commands.scope_of("army_order") == Commands.PLAYER,
		"command scopes")

# --- 2. army_order ownership --------------------------------------------------------------------------------------------

func test_wire_order_not_your_squad(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var a = s.army
	var h0: Vector2i = s.players[0].colony.home
	var h1: Vector2i = s.players[1].colony.home
	var mine := _spawn(s, "militia", Player.faction_of(0), h0 + Vector2i(5, 5), 3)
	var theirs := _spawn(s, "militia", Player.faction_of(1), h1 + Vector2i(5, 5), 3)
	t.check(mine >= 0 and theirs >= 0, "squads %d %d" % [mine, theirs])
	if mine < 0 or theirs < 0:
		return
	var ox_m: int = a.squads.ox[mine]
	var ox_t: int = a.squads.ox[theirs]
	_apply_now(s, [_by(Commands.army_order(0, [mine, theirs], "move", h0.x + 12, h0.y + 5), 0)])
	t.check(a.squads.ox[mine] == ox_m and a.squads.ox[theirs] == ox_t, "a mixed list moved a squad")
	t.check(_has_event(s, "not your squad"), "no 'not your squad' refusal")
	_apply_now(s, [_by(Commands.army_order(0, [mine], "move", h0.x + 12, h0.y + 5), 0)])
	t.check(a.squads.ox[mine] == (h0.x + 12) * AD.SUB + AD.SUB / 2, "control: own squad did not move")

# --- 3. Walls in the world ----------------------------------------------------------------------------------------------

func test_wire_wall_blocks_and_breach(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var c = s.colony
	_rich(c)
	var at := _free_run(s, c, 1)
	if at.x < 0:
		t.check(false, "no free tile near home")
		return
	var k := Defs.tkey(at.x, at.y)
	t.check(s.army.los.walls == null, "the army sees walls before any piece")
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "stone_wall")])
	t.check(c.walls.piece_at(at.x, at.y) >= 0, "no piece placed")
	t.check(not s.world.passable(at.x, at.y), "a wall piece left the tile passable")
	t.check(int(s.world.blocked.get(k, 0)) == Colony.WALL_BLOCK, "world.blocked %s" % str(s.world.blocked.get(k)))
	t.check(s.army.los.walls == c.walls, "the army does not see the colony's walls")
	t.check(s.army.walls_by, "combat does not use damage_by on the sim's walls")
	t.check(s.army.los.walls.blocks_move(at.x, at.y, AD.Faction.BANDIT), "a bandit may walk through the wall")
	s.events.clear()
	var mx: int = c.walls.hpmax_at(at.x, at.y)
	t.check(c.walls.damage_by(at.x, at.y, mx + 1, AD.Faction.BANDIT), "the killing blow did not break the piece")
	t.check(not s.world.passable(at.x, at.y), "the tile reopened before the tick")
	s.step()
	t.check(s.world.passable(at.x, at.y), "the breach did not reopen the tile")
	t.check(not s.world.blocked.has(k), "the breached tile is still in world.blocked")
	t.check(c.walls.breaches.is_empty(), "breaches not cleared")
	t.check(_has_event(s, "breached"), "no breach event")
	t.check(not s.army.los.walls.blocks_move(at.x, at.y, AD.Faction.BANDIT) if s.army.los.walls != null else true,
		"the broken piece still blocks the army")

func test_wire_walls_two_players(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var c1 = s.players[1].colony
	_rich(c1)
	var at := _free_run(s, c1, 2)
	if at.x < 0:
		t.check(false, "no free run near player 1's home")
		return
	_apply_now(s, [_by(Commands.wall(0, at.x, at.y, at.x + 1, at.y, "palisade"), 1)])
	t.check(c1.walls.n == 2 and s.players[0].colony.walls.n == 0, "player 1's wall went to the wrong colony")
	t.check(c1.walls.pid_at(at.x, at.y) == 1, "owner pid %d" % c1.walls.pid_at(at.x, at.y))
	var v = s.army.los.walls
	t.check(v != null and v != c1.walls and v.has_method("damage_by"), "N=2: the army should see a WallsView")
	if v != null:
		t.check(v.blocks_move(at.x, at.y, AD.Faction.BANDIT) and v.piece_at(at.x, at.y) >= 0, "the view misses the wall")
		t.check(v.piece_at(at.x + 5, at.y + 5) == -1 or c1.walls.piece_at(at.x + 5, at.y + 5) >= 0, "the view invents a piece")
	t.check(not s.world.passable(at.x, at.y), "player 1's wall left the tile open")
	_apply_now(s, [_by(Commands.wall_remove(0, at.x, at.y), 0)])
	t.check(c1.walls.n == 2 and _has_event(s, "not your wall"), "player 0 removed player 1's wall")
	_apply_now(s, [_by(Commands.wall_remove(0, at.x, at.y), 1)])
	t.check(c1.walls.n == 1 and s.world.passable(at.x, at.y), "player 1 could not remove its own wall")
	_apply_now(s, [_by(Commands.wall_remove(0, at.x + 1, at.y), 1)])
	t.check(c1.walls.n == 0 and s.army.los.walls == null, "no pieces left but the army still sees walls")
	t.check(s.acting == 0, "acting %d" % s.acting)

# --- 4. Save / load -----------------------------------------------------------------------------------------------------

func test_wire_save_load_hash(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var c = s.colony
	_rich(c)
	var at := _free_run(s, c, 3)
	if at.x < 0:
		t.check(false, "no free run near home")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x + 2, at.y, "palisade")])
	c.walls.damage_by(at.x + 1, at.y, c.walls.hpmax_at(at.x + 1, at.y) / 2, AD.Faction.BANDIT)
	var sq := _spawn(s, "militia", AD.Faction.PLAYER, c.home + Vector2i(5, 5), 3)
	if sq >= 0:
		_apply_now(s, [Commands.army_order(0, [sq], "patrol", c.home.x + 10, c.home.y + 5),
			Commands.army_order(0, [sq], "patrol", c.home.x + 14, c.home.y + 5, true)])
	s.raids.add_camp(c.home.x + 300, c.home.y, 0, s.tick)
	_apply_now(s, [Commands.pvp(0, false)])
	for i in 30:
		s.step()
	t.check(s._war_state().size() >= 2, "raids + walls should be hash words (%d)" % s._war_state().size())
	var d: Dictionary = s.to_dict()
	t.check(d.has("raids") and d.has("relations") and d["colony"].has("walls"), "save keys missing: %s" % str(d.keys()))
	var copy = _roundtrip(t, s, "N=1 war state")
	t.check(copy.colony.walls.n == 3 and copy.colony.walls.hp_at(at.x + 1, at.y) == c.walls.hp_at(at.x + 1, at.y),
		"walls not restored")
	t.check(int(copy.world.blocked.get(Defs.tkey(at.x, at.y), 0)) == Colony.WALL_BLOCK, "loaded wall not in world.blocked")
	t.check(copy.army.los.walls == copy.colony.walls, "the loaded army does not see the walls")
	t.check(copy.relations.pvp_setting == false, "PvP off not restored")
	t.check(copy.raids.camps.size() == s.raids.camps.size(), "raid camp not restored")
	if sq >= 0:
		t.check(copy.army.orders.queue_len(sq) == s.army.orders.queue_len(sq), "orders not restored")
	for i in 60:
		s.step()
		copy.step()
	t.check(copy.state_hash() == s.state_hash(), "N=1: loaded copy diverged 60 ticks on")

func test_wire_save_load_two_players(t) -> void:
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var c1 = s.players[1].colony
	_rich(c1)
	var at := _free_run(s, c1, 2)
	if at.x < 0:
		t.check(false, "no free run near player 1's home")
		return
	_apply_now(s, [_by(Commands.wall(0, at.x, at.y, at.x + 1, at.y, "palisade"), 1)])
	_apply_now(s, [_by(Commands.pvp(0, false), -1)])
	for i in 20:
		s.step()
	var copy = _roundtrip(t, s, "N=2 walls")
	t.check(copy.players.size() == 2 and copy.players[1].colony.walls.n == 2, "player 1's walls not restored")
	t.check(not copy.world.passable(at.x, at.y), "loaded player 1 wall left the tile open")
	t.check(copy.army.los.walls != null and copy.army.los.walls.piece_at(at.x, at.y) >= 0, "loaded army misses the wall")
	for i in 40:
		s.step()
		copy.step()
	t.check(copy.state_hash() == s.state_hash(), "N=2: loaded copy diverged 40 ticks on")

# --- 5. Peace guard -----------------------------------------------------------------------------------------------------

static func _peace_check(t, s, what: String) -> void:
	var d: Dictionary = s.to_dict()
	t.check(not d.has("raids") and not d.has("relations"), "%s: peace save has raids/relations keys" % what)
	t.check(not d["colony"].has("walls"), "%s: peace save has a walls key" % what)
	for pd in d.get("players", []):
		if typeof(pd) == TYPE_DICTIONARY and typeof(pd.get("colony")) == TYPE_DICTIONARY:
			t.check(not pd["colony"].has("walls"), "%s: a player's peace save has a walls key" % what)
	t.check(s._war_state().is_empty(), "%s: peace hash words %s" % [what, str(s._war_state())])
	t.check(s.army.los.walls == null and not s._walls_on, "%s: the army sees walls in peace" % what)
	var h: int = s.state_hash()
	var rk = s.raids
	var rl = s.relations
	s.raids = null
	s.relations = null
	var h2: int = s.state_hash()
	s.raids = rk
	s.relations = rl
	t.check(h == h2, "%s: raids/relations change the peace hash" % what)

func test_wire_peace_guard(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	for i in 120:
		s.step()
	_peace_check(t, s, "N=1")
	var r := _duo(t, SEED_B)
	if r.is_empty():
		return
	var m = r[0]
	for i in 120:
		m.step()
	_peace_check(t, m, "N=2")
	t.check(m.relations.pvp_setting == true and not m.raids.awake and m.raids.canonical().is_empty(),
		"N=2: fresh raids/relations (dormant camps are not state)")

func test_wire_difficulty_reaches_raids_relations(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	_apply_now(s, [Commands.set_difficulty(0, Defs.Difficulty.PEACEFUL)])
	t.check(s.raids.difficulty == Defs.Difficulty.PEACEFUL and s.relations.difficulty == Defs.Difficulty.PEACEFUL,
		"difficulty did not reach raids (%d) / relations (%d)" % [s.raids.difficulty, s.relations.difficulty])
	t.check(not s.relations.pvp_on(), "Peaceful should force PvP off")
	t.check(s._war_state().is_empty(), "a difficulty change made hash words")

# --- 6. Old saves -------------------------------------------------------------------------------------------------------

func test_wire_old_save_loads(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	for i in 30:
		s.step()
	var j: String = SaveSystem.to_json(s, 1)
	var parsed: Dictionary = JSON.parse_string(j)
	var sd: Dictionary = parsed["sim"]
	t.check(not sd.has("raids") and not sd.has("relations") and not sd["colony"].has("walls"),
		"a peace save is not in the old format")
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(JSON.stringify(parsed), copy)
	t.check(err == "", "old save load error %s" % err)
	t.check(copy.state_hash() == s.state_hash(), "old save: loaded hash != source")
	t.check(copy.raids != null and not copy.raids.awake and copy.raids.camps == s.raids.camps and copy.relations != null
		and copy.relations.pvp_setting == true and copy.colony.walls.n == 0 and copy.army.los.walls == null,
		"old save: raids/relations/walls not fresh")
	# A save with every new key stripped (as written before wave 1) loads as fresh state too.
	_rich(s.colony)
	var at := _free_run(s, s.colony, 1)
	if at.x >= 0:
		_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "palisade")])
	s.raids.add_camp(s.colony.home.x + 300, s.colony.home.y, 0, s.tick)
	var p2: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	p2["sim"].erase("raids")
	p2["sim"].erase("relations")
	p2["sim"]["colony"].erase("walls")
	var c2 = Sim.new()
	err = SaveSystem.from_json(JSON.stringify(p2), c2)
	t.check(err == "", "stripped save load error %s" % err)
	t.check(not c2.raids.awake and c2.raids.camps.size() < s.raids.camps.size() and c2.colony.walls.n == 0
		and c2.army.los.walls == null,
		"stripped save kept war state")
	if at.x >= 0:
		t.check(c2.world.passable(at.x, at.y), "stripped save left a wall tile blocked")
