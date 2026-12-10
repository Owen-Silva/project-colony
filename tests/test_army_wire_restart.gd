extends RefCounted
## Army wave 1, wire-b6: relations.gd H11 (Sim._rel_restarts from _rel_pass). An eliminated colony gets a fresh
## starter colony at the next 30-tick pass: its soldiers, squads and traps are gone, the queue is empty, the killer
## (when >= 0) is credited exactly Relations.elim_loot(old stock), and saves / twin sims stay hash-equal.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Relations = preload("res://sim/army/relations.gd")
const Player = preload("res://sim/player.gd")
const AD = preload("res://sim/army/army_defs.gd")

const SEED := 7303

static func _copy(s):
	var q = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), q)
	return q if err == "" else null

static func _duo(t, diff: int) -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "add_player failed")
	if p == null:
		return []
	s.difficulty = diff
	s._set_difficulty(diff)
	return [s]

static func _raze(c) -> void:
	for b in c.buildings.duplicate():
		c._remove_building(b)

static func _fac_rows(s, pid: int) -> int:
	var n := 0
	var fac: int = Player.faction_of(pid)
	for u in s.army.n:
		if s.army.is_live(u) and int(s.army.faction[u]) == fac:
			n += 1
	return n

static func _fac_squads(s, pid: int) -> int:
	var n := 0
	var fac: int = Player.faction_of(pid)
	for sq in s.army.squads.n:
		if s.army.squads.is_live(sq) and int(s.army.squads.faction[sq]) == fac:
			n += 1
	return n

## pid 1 gets a squad of two militia and a spike trap near its home (rows the restart must clear).
static func _arm(s) -> void:
	var c = s.players[1].colony
	var fac: int = Player.faction_of(1)
	var sq: int = s.army.squads.create(fac)
	for i in 2:
		s.army.spawn("militia", fac, (c.home.x + 3 + i) * AD.SUB + AD.SUB / 2, (c.home.y + 3) * AD.SUB + AD.SUB / 2, sq)
	s.defences.add_trap(c.home.x + 5, c.home.y + 5, 1, s.tick)

## Steps to the next 30-tick pass (and one past it).
static func _to_pass(s) -> void:
	for i in 31:
		s.step()

func test_wr_restart_founds_fresh(t) -> void:
	var w := _duo(t, Defs.Difficulty.HARD)
	if w.is_empty():
		return
	var s = w[0]
	var twin = _duo(t, Defs.Difficulty.HARD)[0]
	_to_pass(s)
	_to_pass(twin)
	_arm(s)
	_arm(twin)
	t.check(_fac_rows(s, 1) == 2 and _fac_squads(s, 1) == 1, "pid 1 armed: 2 rows, 1 squad")
	var old = s.players[1].colony
	_raze(old)
	_raze(twin.players[1].colony)
	var p0: int = s.players[0].colony.stock_total()
	var d0: int = s.relations.defeats(1)
	_to_pass(s)
	_to_pass(twin)
	t.check(s.relations.defeats(1) == d0 + 1, "eliminated once")
	t.check(s.relations.restart_count() == 0, "restart queue empty after the pass")
	var c1 = s.players[1].colony
	t.check(c1 != null and c1 != old, "a fresh colony object for pid 1")
	t.check(c1 != null and not c1.buildings.is_empty(), "the fresh colony has its landing crate")
	t.check(not s.relations.eliminated(1) and s.relations.protected(1, s.tick), "fresh 2-day protection")
	t.check(s.players[1].name == "Sam" and s.players[1].civ == "Free Folk", "name and civ kept")
	t.check(_fac_rows(s, 1) == 0 and _fac_squads(s, 1) == 0, "old soldiers and squads gone")
	t.check(s.defences.is_empty(), "old trap gone")
	t.check(c1 != null and c1.walls.is_empty(), "no walls on the fresh colony")
	t.check(s.players[0].colony.stock_total() == p0 or s.relations.killer(1) == -1, "killer -1: nothing credited")
	t.check(twin.state_hash() == s.state_hash(), "twin sims hash-equal through the restart")
	for k in 61:
		s.step()
		twin.step()
	t.check(twin.state_hash() == s.state_hash(), "twin sims equal 61 ticks on")
	t.check(s.relations.defeats(1) == d0 + 1, "the fresh colony is not eliminated again")

func test_wr_pvp_kill_credits_loot(t) -> void:
	var w := _duo(t, Defs.Difficulty.HARD)
	if w.is_empty():
		return
	var s = w[0]
	_to_pass(s)
	var old = s.players[1].colony
	old.stock[Defs.Res.LOGS] += 40
	var total: int = old.stock_total()
	var want: int = Relations.elim_loot(total)
	var k0 = s.players[0].colony
	var room: int = k0.room_for(Defs.Res.LOGS)
	_raze(old)
	var b0: int = k0.stock_total()
	t.check(s.relations.check_eliminated(1, false, 0, 0, s.tick), "a PvP kill by pid 0 queues the restart")
	t.check(s.relations.killer(1) == 0 and s.relations.restart_count() == 1, "killer 0, one restart queued")
	var q = _copy(s)
	t.check(q != null and q.state_hash() == s.state_hash(), "save/load mid-queue: equal hash")
	_to_pass(s)
	if q != null:
		_to_pass(q)
		t.check(q.state_hash() == s.state_hash(), "loaded copy restarts the same way")
	t.check(s.players[1].colony != old and s.relations.restart_count() == 0, "restarted")
	t.check(want > 0 and room >= want, "test setup: loot > 0 and the killer has room (%d of %d)" % [want, room])
	t.check(k0.stock_total() - b0 == want, "killer credited exactly elim_loot(old stock): %d vs %d" % [k0.stock_total() - b0, want])

func test_wr_chill_and_pvp_off_never(t) -> void:
	var w := _duo(t, Defs.Difficulty.CHILL)
	if w.is_empty():
		return
	var s = w[0]
	var old = s.players[1].colony
	_raze(old)
	_to_pass(s)
	_to_pass(s)
	t.check(s.players[1].colony == old and s.relations.restart_count() == 0, "Chill: no restart")
	var w2 := _duo(t, Defs.Difficulty.HARD)
	if w2.is_empty():
		return
	var s2 = w2[0]
	s2.relations.set_pvp(false, 0, s2.tick)
	var old2 = s2.players[1].colony
	_raze(old2)
	_to_pass(s2)
	_to_pass(s2)
	t.check(s2.players[1].colony == old2 and s2.relations.restart_count() == 0, "PvP off: no restart")
