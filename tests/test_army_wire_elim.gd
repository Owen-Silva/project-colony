extends RefCounted
## Army wave 1, wire-b5: relations.gd H12 (Sim._rel_elim, every 30 ticks while relations.active(), Hard + PvP on). A
## colony whose last building is gone by any path (fire, demolish) is eliminated with no killer; Chill or PvP off
## never eliminates; a save/load after the elimination runs on with equal hashes.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")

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

static func _run(s, n: int) -> void:
	for i in n:
		s.step()

## Steps until pid 1 is eliminated or the restart (H11, when wired) has already given it a fresh colony.
static func _wait_elim(s, n: int) -> bool:
	var d0: int = s.relations.defeats(1)
	for i in n:
		s.step()
		if s.relations.defeats(1) > d0:
			return true
	return false

func test_we_hard_eliminates(t) -> void:
	var w := _duo(t, Defs.Difficulty.HARD)
	if w.is_empty():
		return
	var s = w[0]
	_run(s, 31)
	t.check(not s.relations.eliminated(1) and s.relations.defeats(1) == 0 and not s.relations.pvp_seen,
		"colonies with buildings are not eliminated, hash gate closed")
	var c1 = s.players[1].colony
	_raze(c1)
	t.check(c1.buildings.is_empty(), "pid 1 razed")
	t.check(_wait_elim(s, 31), "Hard: the 30-tick pass eliminates a colony with no buildings")
	t.check(s.relations.defeats(1) == 1 and s.relations.pvp_seen, "one defeat, PvP event recorded")
	t.check(s.relations.killer(1) == -1 or not s.relations.eliminated(1), "no killer for a fire / demolish elimination")
	t.check(s.relations.defeats(0) == 0, "pid 0 untouched")
	var q = _copy(s)
	t.check(q != null, "save/load")
	if q == null:
		return
	t.check(q.state_hash() == s.state_hash(), "loaded hash == live hash")
	for k in 61:
		s.step()
		q.step()
	t.check(q.state_hash() == s.state_hash(), "equal after 61 ticks")
	t.check(s.relations.defeats(1) == 1, "eliminated once only")

func test_we_chill_and_pvp_off_never(t) -> void:
	var w := _duo(t, Defs.Difficulty.CHILL)
	if w.is_empty():
		return
	var s = w[0]
	_raze(s.players[1].colony)
	_run(s, 31)
	t.check(s.relations.defeats(1) == 0 and not s.relations.pvp_seen, "Chill: no elimination, hash gate closed")
	var w2 := _duo(t, Defs.Difficulty.HARD)
	if w2.is_empty():
		return
	var s2 = w2[0]
	s2.relations.set_pvp(false, -1, s2.tick)
	_raze(s2.players[1].colony)
	_run(s2, 31)
	t.check(s2.relations.defeats(1) == 0 and not s2.relations.pvp_seen, "PvP off: no elimination, hash gate closed")
