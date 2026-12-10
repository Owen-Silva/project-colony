extends RefCounted
## Lane army-wire-d6: the stone_gate (Walls.STONE_GATE) behaves like the wooden gate in the Sim. Before the fix an
## unlocked stone_gate entered world.blocked as Colony.WALL_BLOCK on placement (sim.gd wall run) and again after a
## load (sim.gd _walls_attach), so it shut its owner's units and colonists out like a wall. Pure tests, no nodes.
## 1. placement: a gate and a stone_gate never enter world.blocked; a stone_wall does (contrast);
## 2. units (army.los.walkable, the full unit step check: terrain + world.blocked + walls view): the owner passes an
##    unlocked stone_gate exactly as a wooden gate, a hostile faction (bandit, another player) is blocked, a locked
##    one blocks its owner too, unlock reverses;
## 3. a save round trip (the _walls_attach path) keeps an unlocked stone_gate out of world.blocked and a locked one in.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Player = preload("res://sim/player.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED_G := 5151

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

## A free horizontal run of n tiles near home (passable, no road, no hero).
static func _free_run(s, c, n: int) -> Vector2i:
	var h: Vector2i = c.home
	var ht: Vector2i = s.hero_tile()
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var ok := true
			for i in n:
				var x := posmod(h.x + dx + i, Defs.WORLD_W)
				var y := h.y + dy
				if y < 0 or y >= Defs.WORLD_H or not s.world.passable(x, y) or c.roads.has(Defs.tkey(x, y)) \
						or ht == Vector2i(x, y):
					ok = false
					break
			if ok:
				return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
	return Vector2i(-1, -1)

static func _solo():
	var s = Sim.new()
	s.new_game(SEED_G)
	for i in Defs.RES_COUNT:
		s.colony.stock[i] = 5000
	return s

static func _roundtrip(t, s, what: String):
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
	t.check(err == "", "%s: load error %s" % [what, err])
	t.check(copy.state_hash() == s.state_hash(), "%s: loaded hash != live hash" % what)
	return copy

## Places a wooden gate at at, a stone_gate at at+2 and a stone_wall at at+4 (single tiles, gaps between).
static func _place_three(t, s) -> Vector2i:
	var at := _free_run(s, s.colony, 5)
	t.check(at.x >= 0, "no free run of 5 tiles")
	if at.x < 0:
		return at
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "gate")])
	_apply_now(s, [Commands.wall(0, at.x + 2, at.y, at.x + 2, at.y, "stone_gate")])
	_apply_now(s, [Commands.wall(0, at.x + 4, at.y, at.x + 4, at.y, "stone_wall")])
	t.check(s.colony.walls.kind_at(at.x, at.y) == Walls.GATE, "the wooden gate should stand")
	t.check(s.colony.walls.kind_at(at.x + 2, at.y) == Walls.STONE_GATE, "the stone gate should stand")
	t.check(s.colony.walls.kind_at(at.x + 4, at.y) == Walls.kind_id("stone_wall"), "the stone wall should stand")
	return at

func test_sg_placement_not_blocked(t) -> void:
	var s = _solo()
	var at := _place_three(t, s)
	if at.x < 0:
		return
	t.check(not s.world.blocked.has(Defs.tkey(at.x, at.y)), "an unlocked wooden gate is not in world.blocked")
	t.check(not s.world.blocked.has(Defs.tkey(at.x + 2, at.y)),
			"an unlocked stone_gate is not in world.blocked (was WALL_BLOCK before wire-d6)")
	t.check(s.world.blocked.has(Defs.tkey(at.x + 4, at.y)), "a stone_wall is in world.blocked")

func test_sg_units_pass_like_wooden_gate(t) -> void:
	var s = _solo()
	var at := _place_three(t, s)
	if at.x < 0:
		return
	var los = s.army.los
	var me: int = Player.faction_of(0)
	var other: int = Player.faction_of(2)
	var gx: int = at.x
	var sx: int = at.x + 2
	var y: int = at.y
	t.check(los.walkable(gx, y, me) and los.walkable(sx, y, me), "the owner walks both unlocked gates")
	t.check(los.walkable(sx, y, me) == los.walkable(gx, y, me), "stone_gate == wooden gate for the owner")
	t.check(not los.walkable(sx, y, AD.Faction.BANDIT) and not los.walkable(gx, y, AD.Faction.BANDIT),
			"bandits are blocked by both gates")
	t.check(not los.walkable(sx, y, other), "another player's units are blocked by the stone_gate")
	t.check(not los.walkable(at.x + 4, y, me), "the stone_wall blocks its owner")
	t.check(s.colony.colonist_passes_wall(sx, y), "the owner's colonists pass the unlocked stone_gate")
	_apply_now(s, [Commands.gate_lock(0, sx, y, true)])
	t.check(s.colony.walls.is_locked(sx, y), "gate_lock locks the stone_gate")
	t.check(s.world.blocked.has(Defs.tkey(sx, y)), "a locked stone_gate enters world.blocked")
	t.check(not los.walkable(sx, y, me), "a locked stone_gate blocks its owner")
	t.check(not s.colony.colonist_passes_wall(sx, y), "a locked stone_gate shuts its owner's colonists out")
	t.check(los.walkable(gx, y, me), "the wooden gate is still open")
	_apply_now(s, [Commands.gate_lock(0, sx, y, false)])
	t.check(not s.colony.walls.is_locked(sx, y) and not s.world.blocked.has(Defs.tkey(sx, y)), "unlock reverses both")
	t.check(los.walkable(sx, y, me), "the owner walks the stone_gate again after unlock")

func test_sg_roundtrip_keeps_gates_open(t) -> void:
	var s = _solo()
	var at := _place_three(t, s)
	if at.x < 0:
		return
	var copy = _roundtrip(t, s, "stone_gate open")
	if copy == null:
		return
	var me: int = Player.faction_of(0)
	t.check(not copy.world.blocked.has(Defs.tkey(at.x + 2, at.y)),
			"after a load an unlocked stone_gate stays out of world.blocked (_walls_attach)")
	t.check(not copy.world.blocked.has(Defs.tkey(at.x, at.y)), "after a load the wooden gate stays out too")
	t.check(copy.world.blocked.has(Defs.tkey(at.x + 4, at.y)), "after a load the stone_wall is back in world.blocked")
	t.check(copy.army.los.walkable(at.x + 2, at.y, me), "after a load the owner walks the stone_gate")
	_apply_now(s, [Commands.gate_lock(0, at.x + 2, at.y, true)])
	var copy2 = _roundtrip(t, s, "stone_gate locked")
	if copy2 == null:
		return
	t.check(copy2.world.blocked.has(Defs.tkey(at.x + 2, at.y)), "after a load a locked stone_gate stays shut")
	t.check(not copy2.army.los.walkable(at.x + 2, at.y, me), "after a load a locked stone_gate blocks its owner")
