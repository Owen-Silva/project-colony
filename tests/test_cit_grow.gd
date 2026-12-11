extends RefCounted
## Lane cit-grow: a family that exactly fills its home (a couple and two children in a 4-bed shelter) goes on to build
## a bigger home and then has a child. Before the fix a full home never asked for more beds (choices only upgraded on
## beds < members) and families.gd only conceives into a free bed of the family's own home, so it never had a child.
## The family is handed the house's cost once it is sheltered, so the old rule fails on the choice alone (it holds the
## goods and still never builds), not on the plank supply.
## Lane cit-herd: food is a business now (no family farms to feed itself), and this no-player town has no public food,
## so its colony stock stays under the conception gate (meals >= 10 a head, nobody hungry) longer than the 40-minute
## cap (probe seed 2: meals 109 at minute 40, 223 at minute 60; base 258 / 244). The town is also handed FOOD_GIFT
## public meals with the house cost, so the test fails on the home choice and the conception rule, not on food.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const CAP_MIN := 40
const FOOD_GIFT := 400          # public meals (rations by law): the conception gate's colony food stock, not under test
const ADULT := 0
const CHILD := 1

func test_cit_grow_full_home_builds_then_has_a_child(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(2)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	s.step()
	var c = s.colony
	var hh = c.cit.hh
	# The family of four arrives the way families.accept_migrants places a group (_new_agent, append, cit_host.added
	# with the first member as founder). accept_migrants itself refuses here: at the landing the party already
	# outnumbers the beds + MIGRANT_OVERFLOW, and under the old rule full homes keep it that way.
	var n0: int = c.agents.size()
	var spot: Vector2i = s.families._home_spot(c)
	var founder := 0
	var placed := 0
	for off: Vector2i in c._rings(6):
		if placed >= 4:
			break
		var p := Vector2i(posmod(spot.x + off.x, Defs.WORLD_W), spot.y + off.y)
		if not c.world.passable(p.x, p.y):
			continue
		var a: Dictionary = c._new_agent(p)
		if placed >= 2:
			a.born = int(c.tick)
			a.ls = CHILD
		c.agents.append(a)
		c.cit_host.added(a, founder, true)
		if placed == 0:
			founder = int(a.id)
		placed += 1
	var hid: int = int(c.agents[n0].get("hh", 0))
	var same := 0
	for i in range(n0, c.agents.size()):
		same += 1 if int(c.agents[i].get("hh", 0)) == hid else 0
	t.check(placed == 4 and hid != 0 and same == 4, "a family of 4 in one household: %d placed, %d in hh %d" % [placed, same, hid])
	if hid == 0 or same != 4:
		return
	var end: int = CAP_MIN * 60 * Defs.TICK_RATE
	# 1. Its first home: the 4-bed shelter, exactly full.
	while s.tick < end and (hh.home[hid] == 0 or not _done(c, hh.home[hid])):
		s.step()
	var shelter: int = hh.home[hid]
	t.check(shelter != 0 and str(c.building(shelter).kind) == "shelter", "the family is sheltered (home %d)" % shelter)
	if shelter == 0:
		return
	t.check(hh.members[hid].size() == 4 and int(c.def("shelter").get("beds", 0)) == 4, "4 people in 4 beds: %d" % hh.members[hid].size())
	# 2. Hand it the house's cost (claims and stock together: the ledger holds).
	var cost: Array = Defs.bdef("house")["cost"]
	for r in mini(cost.size(), Defs.RES_COUNT):
		if int(cost[r]) > 0:
			c.stock[r] = int(c.stock[r]) + int(cost[r])
			hh.add_claim(hid, r, int(cost[r]))
	c.stock[Defs.Res.FOOD] = int(c.stock[Defs.Res.FOOD]) + FOOD_GIFT
	c.cit.pub[Defs.Res.FOOD] += FOOD_GIFT
	t.check(c.cit.check_ledger() == "", "ledger after the gift: %s" % c.cit.check_ledger())
	# Lane cit-idle4: the gift (not under test) fills the town's storage, and a family holding a storage's cost builds
	# a family depot first (lane cit-idle r2 B), spending the house's logs on it. This test is about the home choice,
	# so the family's depot waits out the test (the one retry slot a failed siting would also use).
	hh.fail_kind[hid] = DC.FAMILY_DEPOT
	hh.fail_until[hid] = end
	var planned := -1                # tick the family first had a house plan open
	var seen_kind := ""
	while s.tick < end and hh.home[hid] == shelter:
		s.step()
		if hh.plan_kind[hid] != seen_kind:
			seen_kind = hh.plan_kind[hid]
			print("CITGROW plan tick=%d kind=%s state=%s fail=%s" % [s.tick, seen_kind, str(hh.plan_state[hid]),
				hh.fail_kind[hid]])
		if planned < 0 and hh.plan_kind[hid] == "house":
			planned = s.tick
	if planned < 0:
		print("CITGROW no house plan; reasons: %s" % " | ".join(hh.reasons[hid]))
	t.check(planned >= 0, "the full family planned a house")
	var home: int = hh.home[hid]
	var moved: bool = home != shelter and home != 0 and int(c.def(str(c.building(home).kind)).get("beds", 0)) > 4
	t.check(moved, "it moved into a bigger home (%d)" % home)
	# 3. A child: conception rolls every tick here (the daily pass rolls ~8 % of days per couple), through the real gates.
	var n1: int = hh.members[hid].size()
	var expecting := false
	while moved and s.tick < end and hh.members[hid].size() == n1:
		s.step()
		if not expecting:
			for a in c.agents:
				if int(a.get("hh", 0)) == hid and int(a.get("ls", ADULT)) == ADULT:
					s.families._try_conceive(c, a)
			for p in s.families.pregnant:
				if int(p[1]) == home:
					expecting = true
	print("CITGROW planned_tick=%d home=%d moved=%s expecting=%s members %d -> %d tick=%d" % [planned, home, moved,
		expecting, n1, hh.members[hid].size(), s.tick])
	# the conception gates at the end (lane cit-herd: which one held, when it did not conceive)
	print("CITGROW gates hunger=%d meals=%d pop=%d pregnant=%d housing=%d slots=%d" % [int(c.hunger), c.food_meals(),
		c.population(), s.families.pregnant.size(), int(c.housing_capacity()), c._slots_used(home) if home > 0 else -1])
	if not moved:
		return
	t.check(expecting, "a child was conceived in the new home")
	t.check(hh.members[hid].size() == n1 + 1, "the child was born into the family: %d -> %d" % [n1, hh.members[hid].size()])
	t.check(c.cit.check_ledger() == "", "ledger at the end: %s" % c.cit.check_ledger())

static func _done(c, bid: int) -> bool:
	var b = c.building(bid)
	return b != null and bool(b.done)
