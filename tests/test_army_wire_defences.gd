extends RefCounted
## Lane army-wire-b, defences.gd hooks in the Sim. Pure tests, no nodes.
## 1. untouched world: defences empty, never in the save, the colony holds the Sim's Defences ref (H1 / H9 ref);
## 2. H4: a "wall" run of gun_turret registers its gun (paid with the piece), H11/H12: saved + hashed, a round trip
##    hashes equal; wall_remove takes the gun with the piece and the world is empty again;
## 3. H3: a turret shoots a bandit in range (army.sim bound, normal damage path);
## 4. gate_lock (defences H4 / colony.gate_lock): lock puts the gate in world.blocked, unlock takes it out; a tile
##    with no own gate is refused with an event;
## 5. H7: a sprung trap's slow cuts the movement budget (army._step reads defences.speed_pct only with slows).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED_D := 5151

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _rich(c) -> void:
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000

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

static func _solo(seed: int):
	var s = Sim.new()
	s.new_game(seed)
	_rich(s.colony)
	return s

static func _roundtrip(t, s, what: String):
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
	t.check(err == "", "%s: load error %s" % [what, err])
	t.check(copy.state_hash() == s.state_hash(), "%s: loaded hash != live hash" % what)
	return copy

func test_wd_untouched_world(t) -> void:
	var s = _solo(SEED_D)
	t.check(s.defences != null and s.defences.is_empty(), "H1: a fresh world has an empty Defences")
	t.check(s.colony.defences == s.defences, "the colony holds the Sim's Defences (restock jobs, defences H9)")
	for i in 60:
		s.step()
	var d: Dictionary = s.to_dict()
	t.check(not d.has("defences"), "H11: an empty Defences is never saved")
	var copy = _roundtrip(t, s, "untouched")
	if copy != null:
		t.check(copy.colony.defences == copy.defences and copy.defences != null, "after a load the ref is rebound")

func test_wd_turret_registers_saves_removes(t) -> void:
	var s = _solo(SEED_D)
	var at := _free_run(s, s.colony, 1)
	t.check(at.x >= 0, "no free tile")
	if at.x < 0:
		return
	var h0: int = s.state_hash()
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "gun_turret")])
	t.check(s.colony.walls.kind_at(at.x, at.y) == Walls.TURRET, "the turret piece should stand")
	t.check(s.defences.has_turret(at.x, at.y), "H4: the gun registers with its piece")
	t.check(s.defences.turret_ammo(at.x, at.y) > 0, "H4: a new turret starts loaded")
	t.check(s.to_dict().has("defences"), "H11: a turret is saved")
	t.check(s.state_hash() != h0, "H12: a turret is hashed")
	for i in 30:
		s.step()
	var copy = _roundtrip(t, s, "turret")
	if copy != null:
		t.check(copy.defences.has_turret(at.x, at.y), "H11: the gun survives a load")
		for i in 30:
			s.step()
			copy.step()
		t.check(copy.state_hash() == s.state_hash(), "live vs loaded hashes differ 30 ticks after the load")
	_apply_now(s, [Commands.wall_remove(0, at.x, at.y)])
	t.check(s.colony.walls.kind_at(at.x, at.y) < 0, "the piece should come down")
	t.check(not s.defences.has_turret(at.x, at.y), "H4: the gun goes with its piece")
	t.check(s.defences.is_empty() and not s.to_dict().has("defences"), "no gun left = nothing saved")

func test_wd_turret_shoots_bandit(t) -> void:
	var s = _solo(SEED_D)
	var at := _free_run(s, s.colony, 1)
	if at.x < 0:
		t.check(false, "no free tile")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "gun_turret")])
	t.check(s.defences.has_turret(at.x, at.y), "turret not placed")
	var a = s.army
	var v: int = a.spawn("militia", AD.Faction.BANDIT, (at.x + 3) * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	t.check(v >= 0, "bandit not spawned")
	if v < 0:
		return
	var ammo0: int = s.defences.turret_ammo(at.x, at.y)
	var hurt := false
	for i in 120:
		s.step()
		if not a.is_live(v) or a.hp[v] < a.hpmax[v]:
			hurt = true
			break
	t.check(hurt, "H3: the turret should hit a bandit 3 tiles away within 4 s")
	t.check(s.defences.turret_ammo(at.x, at.y) < ammo0, "H3: a shot spends a round")
	t.check(a.sim == null, "army.sim is dropped again after the defences tick")

func test_wd_gate_lock(t) -> void:
	var s = _solo(SEED_D)
	var at := _free_run(s, s.colony, 2)
	if at.x < 0:
		t.check(false, "no free tile")
		return
	_apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "gate")])
	t.check(s.colony.walls.kind_at(at.x, at.y) == Walls.GATE, "the gate should stand")
	var k := Defs.tkey(at.x, at.y)
	t.check(not s.world.blocked.has(k), "an open gate is not in world.blocked")
	_apply_now(s, [Commands.gate_lock(0, at.x, at.y, true)])
	t.check(s.colony.walls.is_locked(at.x, at.y), "gate_lock on: the gate is locked")
	t.check(s.world.blocked.has(k), "a locked gate enters world.blocked (colony.gate_lock, not walls.set_locked)")
	_apply_now(s, [Commands.gate_lock(0, at.x, at.y, false)])
	t.check(not s.colony.walls.is_locked(at.x, at.y) and not s.world.blocked.has(k), "unlock reverses both")
	var n0: int = s.events.size()
	_apply_now(s, [Commands.gate_lock(0, at.x + 1, at.y, true)])
	t.check(s.events.size() > n0, "no gate there: refused with an event")
	_roundtrip(t, s, "gate")

func test_wd_slow_cuts_budget(t) -> void:
	var s = _solo(SEED_D)
	var a = s.army
	t.check(a.defences == s.defences, "H7: the army holds the Sim's Defences")
	var at := _free_run(s, s.colony, 1)
	if at.x < 0:
		t.check(false, "no free tile")
		return
	var u: int = a.spawn("militia", AD.Faction.BANDIT, at.x * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	t.check(u >= 0, "unit not spawned")
	if u < 0:
		return
	t.check(not s.defences.has_slows() and s.defences.speed_pct(u, s.tick) == 100, "no trap = full speed")
	s.defences.s_u.append(u)
	s.defences.s_until.append(s.tick + 90)
	t.check(s.defences.has_slows() and s.defences.speed_pct(u, s.tick) < 100, "a slowed unit reads < 100 %")
