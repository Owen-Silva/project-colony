extends RefCounted
## Army wave 1, wire-b4: Raids H7 camp attack. A player squad within Sim.CAMP_TOUCH_TILES of a live bandit camp
## materializes the camp's men at home as BANDIT squads (raids.garr rows [camp, squad, toucher pid]); each kill costs
## the camp a man (damage_camp) and the last one hands its loot to the killer's colony as food; a squad that leaves
## sends the men home unharmed (strength unchanged); a save/load mid-fight runs on with equal hashes.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Raids = preload("res://sim/army/raids.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED := 515151

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _squad_of(s, f: int) -> int:
	var best := -1
	for i in s.army.squads.n:
		if s.army.squads.is_live(i) and int(s.army.squads.faction[i]) == f:
			best = i
	return best

## Live bandit rows of a camp's garrison squads, ascending squad then member order.
static func _garr_men(s, cid: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var sqs: PackedInt32Array = s.raids.garr_squads(cid)
	for sq in sqs:
		if s.army.squads.is_live(sq):
			out.append_array(s.army.squads.members[sq])
	return out

static func _kill(s, v: int, by: int) -> void:
	for k in 200:
		if not s.army.is_live(v):
			return
		s.army.damage(v, 1000000, by)

static func _copy(s):
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	return q if err == "" else null

## [sim, camp id, player squad] with the squad 30 tiles off the camp (in touch range, out of sight) and the
## garrison materialized; [] on a setup failure (already reported).
static func _camp_world(t) -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	var h: Vector2i = s.colony.home
	var cx: int = posmod(h.x + 300, Defs.WORLD_W)
	var cid: int = s.raids.add_camp(cx, h.y, 0, s.tick)
	var at: Vector2i = s._raid_spawn_tile(posmod(cx + 30, Defs.WORLD_W), h.y)
	_apply_now(s, [CA.army_spawn(0, "militia", AD.Faction.PLAYER, at.x, at.y, 2)])
	var sq := _squad_of(s, AD.Faction.PLAYER)
	t.check(cid >= 0 and sq >= 0, "setup: camp %d, player squad %d" % [cid, sq])
	if cid < 0 or sq < 0:
		return []
	s.army.set_order(sq, AD.Op.HOLD, at.x, at.y)   # stays in touch range (no walk home mid-test)
	t.check(s.raids.camp_strength(cid) == Raids.CAMP_START_STRENGTH, "a new camp has its start strength")
	for i in 40:
		s.step()
		if not s.raids.garr.is_empty():
			break
	t.check(not s.raids.garr.is_empty(), "the garrison materialized within one pass")
	if s.raids.garr.is_empty():
		return []
	return [s, cid, sq]

func test_wc_materialize(t) -> void:
	var w := _camp_world(t)
	if w.is_empty():
		return
	var s = w[0]
	var cid: int = w[1]
	var men := _garr_men(s, cid)
	t.check(men.size() == s.raids.camp_strength(cid), "the camp's men on the map (%d of %d)"
		% [men.size(), s.raids.camp_strength(cid)])
	for v in men:
		t.check(int(s.army.faction[v]) == AD.Faction.BANDIT, "garrison rows are bandits")
	for sq in s.raids.garr_squads(cid):
		t.check(s.raids.garr_pid(sq) == 0 and s.raids.garr_cid(sq) == cid, "garrison row [camp, squad, pid 0]")
		t.check(int(s.army.squads.op[sq]) == AD.Op.HOLD, "the garrison holds the camp")
	t.check(s.raids.awake, "materializing woke the raids")
	var d: Dictionary = s.to_dict()
	t.check(d.has("raids") and d["raids"].has("garr"), "garrison rows saved")
	# one more pass with the squad still near: no second garrison
	var rows: PackedInt64Array = s.raids.garr.duplicate()
	for i in 31:
		s.step()
	t.check(s.raids.garr == rows, "a near squad keeps the same garrison (no respawn)")

func test_wc_kill_loot(t) -> void:
	var w := _camp_world(t)
	if w.is_empty():
		return
	var s = w[0]
	var cid: int = w[1]
	var sq: int = w[2]
	var by: int = s.army.squads.members[sq][0]
	var men := _garr_men(s, cid)
	var str0: int = s.raids.camp_strength(cid)
	_kill(s, men[0], by)
	t.check(not s.army.is_live(men[0]), "first man killed")
	t.check(s.raids.camp_strength(cid) == str0 - 1 and s.raids.camp_alive(cid), "one kill = one man fewer, camp stands")
	t.check(s.raids.camp_field(cid, Raids.C_GRUDGE_PID) == 0, "grudge on the killer's player")
	var c = s.colony
	var food0: int = c.stock[Defs.Res.FOOD]
	var room: int = c.room_for(Defs.Res.FOOD)
	var loot: int = Raids.LOOT_BASE + s.raids.camp_field(cid, Raids.C_STOCK) \
		+ s.raids.camp_field(cid, Raids.C_TIER) * Raids.LOOT_PER_TIER
	for v in _garr_men(s, cid):
		_kill(s, v, by)
	t.check(not s.raids.camp_alive(cid), "the last kill felled the camp")
	t.check(s.raids.garr.is_empty(), "the garrison rows went with the camp")
	t.check(_squad_of(s, AD.Faction.BANDIT) == -1, "no bandit left on the map")
	var got: int = int(c.stock[Defs.Res.FOOD]) - food0
	t.check(got == mini(loot, room) and loot > 0, "loot %d credited as food (got %d, room %d)" % [loot, got, room])
	for i in 31:
		s.step()
	t.check(s.raids.garr.is_empty(), "a fallen camp does not garrison again")

func test_wc_walk_away(t) -> void:
	var w := _camp_world(t)
	if w.is_empty():
		return
	var s = w[0]
	var cid: int = w[1]
	var sq: int = w[2]
	var by: int = s.army.squads.members[sq][0]
	_kill(s, _garr_men(s, cid)[0], by)
	var str1: int = s.raids.camp_strength(cid)
	for v in s.army.squads.members[sq].duplicate():
		s.army.kill(v)   # the player squad leaves the camp's reach
	for i in 31:
		s.step()
	t.check(s.raids.garr.is_empty(), "no squad near: the rows dropped")
	t.check(_squad_of(s, AD.Faction.BANDIT) == -1, "the men went home (no bandit on the map)")
	t.check(s.raids.camp_strength(cid) == str1 and s.raids.camp_alive(cid), "strength unchanged (%d)" % str1)

func test_wc_save_load_mid_fight(t) -> void:
	var w := _camp_world(t)
	if w.is_empty():
		return
	var s = w[0]
	var cid: int = w[1]
	var sq: int = w[2]
	var by: int = s.army.squads.members[sq][0]
	_kill(s, _garr_men(s, cid)[0], by)
	var q = _copy(s)
	t.check(q != null, "mid-fight save loads")
	if q == null:
		return
	t.check(q.state_hash() == s.state_hash(), "loaded hash == live hash")
	t.check(q.raids.garr == s.raids.garr, "garrison rows loaded")
	for k in 240:
		s.step()
		q.step()
		if k % 30 == 0 and s.state_hash() != q.state_hash():
			t.check(false, "mid-fight hash diverged at tick %d" % s.tick)
			return
	t.check(s.state_hash() == q.state_hash(), "mid-fight runs equal after 240 ticks")
	# both finish the fight the same way (killer row unknown = the toucher pid, 0 either way)
	var qb := -1
	if q.army.squads.is_live(sq) and q.army.squads.size(sq) > 0:
		qb = q.army.squads.members[sq][0]
	if not s.army.is_live(by):
		by = -1
	for v in _garr_men(s, cid):
		_kill(s, v, by)
	for v in _garr_men(q, cid):
		_kill(q, v, qb)
	t.check(not s.raids.camp_alive(cid) and not q.raids.camp_alive(cid), "both camps fell")
	for k in 60:
		s.step()
		q.step()
	t.check(s.state_hash() == q.state_hash(), "equal after the fall")
