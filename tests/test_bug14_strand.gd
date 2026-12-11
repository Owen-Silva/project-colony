extends RefCounted
## v0.2.1 lane v021-crew, Bug 14 (handoffs/v020-bug2.md): settlers stood one per tile in north-south columns on the
## far-bank sand strip. The Developed city's ring fill (DevCity._add_people, and Colony.add_colonists) put people on
## any free open tile, joined to the crate or not, and the wander pick took any open tile near the crate, reachable or
## not, so a stranded colonist re-ran a failing path search every half second for good. Now spawns and wander picks
## take only ground joined to the crate (Colony.crate_reach), and after PF_HOME failed searches in a row a colonist
## walks home to the crate's ring, each further failure waiting longer. Pure tests on the real Sim.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Families = preload("res://sim/families.gd")
const TA = preload("res://tests/test_army_commands_v021.gd")

const N8 := [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(1, 0), Vector2i(-1, 1),
	Vector2i(0, 1), Vector2i(1, 1)]

var _keep: Array = []

func _solo():
	var s = TA._solo(TA.SEED_C)
	_keep.append(s)
	for i in 3:
		s.step()
	return s

## A tile near the crate (inside the wander square) whose 8 neighbours are all open ground: walled round, a pocket.
## Nobody stands on the ring (a colonist walled into a wall tile would be stranded too and add its own failures).
static func _pocket_tile(c) -> Vector2i:
	var held := {}
	for a in c.agents:
		held[c._agent_tile(a)] = true
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			if maxi(absi(dx), absi(dy)) < 3:
				continue
			var q := Vector2i(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)
			var ok: bool = c.world.passable(q.x, q.y) and c.crate_reach(q, Colony.WANDER_R)
			for d: Vector2i in N8:
				var n := Vector2i(posmod(q.x + d.x, Defs.WORLD_W), q.y + d.y)
				if not ok or not c.world.passable(n.x, n.y) or c.roads.has(Defs.tkey(n.x, n.y)) or held.has(n):
					ok = false
					break
			if ok:
				return q
	return Vector2i(-1, -1)

static func _wall_round(c, q: Vector2i, on: bool) -> void:
	for d: Vector2i in N8:
		c.wall_block(q.x + d.x, q.y + d.y, on)

## The first live adult, idle (no job, nothing in hand, no task), moved onto tile q.
static func _idle_at(c, q: Vector2i):
	for a in c.agents:
		if a.down or int(a.get("ls", 0)) == Families.CHILD:
			continue
		var x := q.x * Defs.SUB + Defs.SUB / 2
		var y := q.y * Defs.SUB + Defs.SUB / 2
		a.x = x
		a.y = y
		a.px = x
		a.py = y
		a.path = []
		a.task = {}
		a.b = 0
		a.carry = -1
		a.amt = 0
		a.wait = 0
		return a
	return null

func test_bug14_pocket_is_no_wander_goal(t) -> void:
	var s = _solo()
	var c = s.colony
	var q := _pocket_tile(c)
	if q.x < 0:
		t.check(false, "setup: an open tile near the crate with open ground all round")
		return
	t.check(c.crate_reach(q, Colony.WANDER_R), "open ground near the crate: a wander goal")
	_wall_round(c, q, true)
	t.check(not c.crate_reach(q, Colony.WANDER_R), "walled round: no longer a wander goal (was: any open tile)")
	t.check(c.world.passable(q.x, q.y), "the pocket itself is still open ground (the old pick took it)")
	_wall_round(c, q, false)
	t.check(c.crate_reach(q, Colony.WANDER_R), "walls down: a wander goal again (the memo sees the change)")

func test_bug14_stranded_walks_home_cheaply(t) -> void:
	var s = _solo()
	var c = s.colony
	var q := _pocket_tile(c)
	if q.x < 0:
		t.check(false, "setup: an open tile near the crate with open ground all round")
		return
	_wall_round(c, q, true)
	var a = _idle_at(c, q)
	if a == null:
		t.check(false, "setup: an adult")
		return
	Colony.strand_stats[0] = 0
	Colony.strand_stats[1] = 0
	var max_pf := 0
	for i in 2400:
		s.step()
		max_pf = maxi(max_pf, int(a.get("pf", 0)))
	var fails := int(Colony.strand_stats[0])
	t.check(c._agent_tile(a) == q, "walled in: still in the pocket")
	t.check(max_pf >= Colony.PF_HOME, "failed searches counted (max pf %d)" % max_pf)
	t.check(int(Colony.strand_stats[1]) >= 1, "after %d failures it walks home (home walks %d)" % [Colony.PF_HOME,
		int(Colony.strand_stats[1])])
	# before: one failed search every 30 + 75..135 ticks of waiting at best, 2400 ticks = 15+ (in practice dozens);
	# now 3 quick ones, then 150, 300, 450, 600, 600 ... ticks apart.
	t.check(fails >= Colony.PF_HOME and fails <= 12, "failed wander/home searches in 2400 ticks bounded (%d)" % fails)
	# A wall piece comes down: the next walk home succeeds, the count starts over, it leaves the pocket.
	c.wall_block(q.x + 1, q.y, false)
	var left := false
	var cleared := false
	for i in 1500:
		s.step()
		if not a.has("pf"):
			cleared = true
		if c._agent_tile(a) != q:
			left = true
			break
	t.check(cleared, "a path found again: the failure count is cleared")
	t.check(left, "the way open again: it walks out of the pocket")

## The QA city (seed 4242, the Developed city's families): nobody lands cut off from the crate. The probe also counts
## how many of the first free tiles in ring order (the old fill) are cut off, so the test shows the bug's cause.
func test_bug14_dev_city_people_joined_to_crate(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	_keep.append(s)
	s.new_game(4242)
	Sim.citizens_new_worlds = false
	var c = s.colony
	var before: int = c.agents.size()
	var r: Dictionary = DevCity.setup_new(s, DevCity.FAMILIES, false)
	var people: int = c.agents.size() - before
	t.check(people > 0, "setup: the city's people landed (%d)" % people)
	var cut := 0
	var first := ""
	for i in range(before, c.agents.size()):
		var p: Vector2i = c._agent_tile(c.agents[i])
		if c._cut_off(p.x, p.y, Vector2i.ONE):
			cut += 1
			if first == "":
				first = str(p)
	t.check(cut == 0, "no settler lands cut off from the crate (%d of %d, first %s)" % [cut, people, first])
	# The old fill: the first `people` free open tiles in ring order, joined or not.
	var old_cut := 0
	var seen := 0
	for rr in range(1, Defs.COLONY_RADIUS):
		if seen >= people:
			break
		for oy in range(-rr, rr + 1):
			for ox in range(-rr, rr + 1):
				if seen >= people or maxi(absi(ox), absi(oy)) != rr:
					continue
				var p := Vector2i(posmod(c.home.x + ox, Defs.WORLD_W), c.home.y + oy)
				if not s.world.passable(p.x, p.y) or s.world.blocked.has(Defs.tkey(p.x, p.y)):
					continue
				seen += 1
				if not c.crate_reach(p, Defs.COLONY_RADIUS + 1):
					old_cut += 1
	print("bug14 probe: seed 4242 city, %d people; old ring fill would strand %d; now %d cut off" % [people, old_cut, cut])
