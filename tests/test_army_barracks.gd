extends RefCounted
## Lane army-barracks (A4): recruit / train / ranks / discharge on the colony side, driven directly with a fake
## colony and a fake army (the recruit command is wired next round). Auto-discovered by run_tests.gd.

const B = preload("res://sim/army/barracks.gd")
const CA = preload("res://sim/colony_army.gd")
const Defs = preload("res://sim/defs.gd")
const Arms = preload("res://sim/army/arms.gd")

class FakeSquads:
	var n := 0
	var members := {}
	func create(_fac: int) -> int:
		n += 1
		members[n - 1] = 0
		return n - 1
	func is_live(s: int) -> bool:
		return members.has(s)
	func size(s: int) -> int:
		return int(members.get(s, 0))

class FakeArmy:
	var squads := FakeSquads.new()
	var defences = null   # as army.gd: no towers in this test
	var live_ := {}
	var x := {}
	var y := {}
	var xp := {}
	var rank := {}
	var squad := {}
	var kind := {}
	func spawn(k, _fac: int, px: int, py: int, sq: int = -1) -> int:
		var u := 0
		while live_.has(u):
			u += 1
		live_[u] = true; x[u] = px; y[u] = py; xp[u] = 0; rank[u] = 0; squad[u] = sq; kind[u] = k
		if sq >= 0:
			squads.members[sq] += 1
		return u
	func kill(u: int) -> void:
		if live_.erase(u) and squad[u] >= 0:
			squads.members[squad[u]] -= 1
	func is_live(u: int) -> bool:
		return live_.has(u)
	# Matches Army.discharge_block(u) -> String (navy-n6): "" = nothing blocks the discharge (no ships in this fake).
	func discharge_block(_u: int) -> String:
		return ""

class FakeColony:
	var agents: Array = []
	var mil = null
	var arms = null
	var tech = null
	var by_id := {}
	func building(id: int):
		return by_id.get(id)

const BID := 500

static func _colony(n_idle: int, n_busy: int = 0, n_kids: int = 0):
	var c := FakeColony.new()
	c.arms = Arms.new()     # L5: classes take their kit at enlist; stock plenty of everything
	for it in Arms.ARMS_COUNT:
		c.arms.add(it, 0, 1000)
	c.by_id[BID] = {"id": BID, "kind": "barracks", "done": true, "workers": 0}
	c.by_id[600] = {"id": 600, "kind": "farm", "done": true, "workers": n_busy}
	var id := 1
	for i in n_idle + n_busy + n_kids:
		var a := {"id": id, "x": 256 * id + 128, "y": 128, "px": 256 * id + 128, "py": 128, "b": 0, "carry": -1,
			"amt": 0, "path": [], "task": {}, "work": 0, "wait": 0, "hp": 100, "down": false}
		if i >= n_idle and i < n_idle + n_busy:
			a.b = 600
		if i >= n_idle + n_busy:
			a["ls"] = 1      # Families.CHILD
		c.agents.append(a)
		id += 2
	return c

func test_army_barracks_recruit_leaves_labour_pool(t) -> void:
	var c = _colony(8)
	var army := FakeArmy.new()
	var pop0: int = CA.population(c)
	var lab0: int = CA.labour(c)
	t.check(CA.recruit(c, army, 0, BID, "militia", 2, 100) == "", "recruit 2 militia accepted")
	t.check(CA.population(c) == pop0, "pop still counts soldiers (%d == %d)" % [CA.population(c), pop0])
	t.check(CA.labour(c) == lab0 - 2 and c.agents.size() == 6, "two workers left the labour pool")
	t.check(army.live_.size() == 2 and c.mil != null and c.mil.count() == 2, "two army rows, two records")
	t.check(int(c.agents[0].id) == 5, "idle adults are taken lowest id first")
	t.check(army.x[0] == 256 * 1 + 128, "the soldier spawns where the colonist stood")

func test_army_barracks_pop_floor_no_cap(t) -> void:
	var c = _colony(6)
	var army := FakeArmy.new()
	t.check(CA.recruit(c, army, 0, BID, "archer", 3, 0) == B.E_FLOOR % B.WORK_FLOOR_MIN, "floor refuses 6 -> 3 workers")
	t.check(c.mil == null and c.agents.size() == 6, "a refusal changes nothing")
	t.check(CA.recruit(c, army, 0, BID, "archer", 2, 0) == "", "6 -> 4 workers is allowed")
	var big = _colony(200)
	var e: String = ""
	for i in 4:
		e += CA.recruit(big, army, 0, BID, "militia", 49, 0)
	t.check(e == "" and big.mil.count() == 196, "no army cap: 196 of 200 drafted, only the floor of 4 stays")
	t.check(CA.recruit(big, army, 0, BID, "militia", 1, 0) != "", "the floor still holds at 4")

func test_army_barracks_refusals_and_children(t) -> void:
	var c = _colony(1, 5, 2)
	var army := FakeArmy.new()
	t.check(CA.recruit(c, army, 0, 999, "militia", 1, 0) == B.E_BARRACKS, "missing barracks refused")
	t.check(CA.recruit(c, army, 0, 600, "militia", 1, 0) == B.E_BARRACKS, "a farm is not a barracks")
	t.check(CA.recruit(c, army, 0, BID, "pirate", 1, 0) == B.E_CLASS, "unknown class refused")
	t.check(CA.recruit(c, army, 0, BID, "militia", 0, 0) == B.E_COUNT, "n 0 refused")
	t.check(CA.labour(c) == 6 and c.agents.size() == 8, "children are not labour")
	t.check(CA.recruit(c, army, 0, BID, "militia", 2, 0) == "", "2 of 6 workers")
	t.check(c.by_id[600].workers == 4 and CA.labour(c) == 4 and int(c.agents[0].b) == 600, "idle first, then a job worker")
	t.check(CA.recruit(c, army, 0, BID, "militia", 1, 0) == B.E_FLOOR % B.WORK_FLOOR_MIN, "children never fill the floor")
	t.check(B.validate({"type": "recruit", "barracks": 1.0, "cls": "guard", "n": 3.0}) == "", "JSON floats validate")
	t.check(B.validate({"type": "discharge", "ids": []}) == B.E_NONE, "empty discharge refused")

func test_army_barracks_training_and_ranks(t) -> void:
	var c = _colony(10)
	var army := FakeArmy.new()
	CA.recruit(c, army, 0, BID, "guard", 1, 1000)
	var u: int = CA.soldiers(c)[0]
	t.check(c.mil.next_grad == 1000 + B.TRAIN_TICKS, "graduation stamped at recruit + TRAIN_TICKS")
	CA.tick(c, army, 1000 + B.TRAIN_TICKS - 1)
	t.check(army.rank[u] == 0 and CA.train_permille(c, u, 1000 + B.TRAIN_TICKS / 2) == 500, "half trained at the midpoint, rank 0")
	CA.tick(c, army, 1000 + B.TRAIN_TICKS)
	t.check(army.xp[u] == B.TRAIN_XP and army.rank[u] == 1 and c.mil.next_grad == -1, "graduates to regular on the tick")
	t.check(B.rank_of(0) == 0 and B.rank_of(59) == 0 and B.rank_of(60) == 1 and B.rank_of(200) == 2 and B.rank_of(499) == 2 and B.rank_of(500) == 3 and B.rank_of(99999) == 3, "rank thresholds 60 / 200 / 500")
	t.check(B.rank_for(40, 2) == 1 and B.rank_for(0, 50) == 3, "kills count 10 xp each")
	t.check(B.train_end(0, 200) == B.TRAIN_TICKS / 2, "a training yard halves the time")

func test_army_barracks_discharge_round_trip(t) -> void:
	var c = _colony(8)
	var army := FakeArmy.new()
	var before: Array = c.agents.duplicate(true)
	CA.recruit(c, army, 0, BID, "rifleman", 3, 50)
	t.check(CA.discharge(c, army, [77]) == B.E_NOT_SOLDIER and c.mil.count() == 3, "not a soldier: refused, nothing changes")
	t.check(CA.discharge(c, army, Array(CA.soldiers(c))) == "", "discharge all")
	t.check(c.mil == null and army.live_.is_empty(), "mil dropped and rows removed")
	t.check(c.agents == before, "agents equal to before the recruit (round trip)")

func test_army_barracks_save_load_and_hash(t) -> void:
	var c = _colony(10)
	var army := FakeArmy.new()
	t.check(CA.load_from({}) == null, "absent key loads as no soldiers")
	CA.recruit(c, army, 0, BID, "medic", 2, 7)
	CA.recruit(c, army, 0, BID, "militia", 1, 9)
	var d: Dictionary = c.mil.to_dict()
	var back = CA.load_from(JSON.parse_string(JSON.stringify(d)))
	t.check(back != null and back.to_dict() == d, "save round trip through JSON")
	t.check(back.canonical() == c.mil.canonical() and back.next_grad == c.mil.next_grad, "hash and graduation survive load")
	t.check(c.mil.canonical().size() == 4 + 3 * 8, "hash words: header + 8 per soldier")
	var empty = load("res://sim/colony_army.gd").new()
	t.check(empty.canonical().is_empty() and empty.to_dict().is_empty(), "canonical/to_dict empty when unused")
	CA.tick(_colony(1), null, 5)   # no mil: returns at once

func test_army_barracks_death_and_rekey(t) -> void:
	var c = _colony(8)
	var army := FakeArmy.new()
	CA.recruit(c, army, 0, BID, "militia", 2, 0)
	var pop0: int = CA.population(c)
	CA.rekey(c, 0, 9)
	t.check(CA.soldiers(c) == PackedInt32Array([1, 9]), "rekey moves the record")
	t.check(not CA.on_unit_dead(c, 1).is_empty() and CA.population(c) == pop0 - 1, "a dead soldier leaves pop")
	t.check(CA.on_unit_dead(c, 1).is_empty(), "second death report is a no-op")
