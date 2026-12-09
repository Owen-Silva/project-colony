extends RefCounted
## Lane cit-grow: a family that exactly fills its home (a couple and two children in a 4-bed shelter) goes on to build
## a bigger home and then has a child. Before the fix a full home never asked for more beds (choices only upgraded on
## beds < members) and families.gd only conceives into a free bed of the family's own home, so it never had a child.
## The family is handed the house's cost once it is sheltered, so the old rule fails on the choice alone (it holds the
## goods and still never builds), not on the plank supply.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const CAP_MIN := 40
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
	t.check(c.cit.check_ledger() == "", "ledger after the gift: %s" % c.cit.check_ledger())
	var planned := false
	while s.tick < end and hh.home[hid] == shelter:
		s.step()
		if hh.plan_kind[hid] == "house":
			planned = true
		if s.tick % DC.REVIEW_TICKS == 0:
			var kinds := []
			for bid in c.cit.owned(hid):
				var ob = c.building(bid)
				kinds.append("%s%s" % [ob.kind, "" if ob.done else "*"])
			var rs: PackedStringArray = hh.reasons[hid]
			print("CITGROW t=%d active=%d/%d food=%d plan=%s/%d own=%s why=%s" % [s.tick, c.cit.active_projects(),
				(hh.count() + DC.PROJECTS_DIV - 1) / DC.PROJECTS_DIV, hh.get_sat(hid, DC.Tier.FOOD), hh.plan_kind[hid],
				hh.plan_state[hid], kinds, rs[rs.size() - 1] if rs.size() > 0 else ""])
	print("CITGROW planned=%s home=%d tick=%d plan=%s" % [planned, hh.home[hid], s.tick, hh.plan_kind[hid]])
	t.check(planned, "the full family planned a house")
	var home: int = hh.home[hid]
	t.check(home != shelter and home != 0 and int(c.def(str(c.building(home).kind)).get("beds", 0)) > 4,
		"it moved into a bigger home (%d)" % home)
	if home == shelter or home == 0:
		return
	# 3. A child: conception rolls every tick here (the daily pass rolls ~8 % of days per couple), through the real gates.
	var n1: int = hh.members[hid].size()
	var expecting := false
	while s.tick < end and hh.members[hid].size() == n1:
		s.step()
		if not expecting:
			for a in c.agents:
				if int(a.get("hh", 0)) == hid and int(a.get("ls", ADULT)) == ADULT:
					s.families._try_conceive(c, a)
			for p in s.families.pregnant:
				if int(p[1]) == home:
					expecting = true
	print("CITGROW expecting=%s members %d -> %d tick=%d" % [expecting, n1, hh.members[hid].size(), s.tick])
	t.check(expecting, "a child was conceived in the new home")
	t.check(hh.members[hid].size() == n1 + 1, "the child was born into the family: %d -> %d" % [n1, hh.members[hid].size()])
	t.check(c.cit.check_ledger() == "", "ledger at the end: %s" % c.cit.check_ledger())

static func _done(c, bid: int) -> bool:
	var b = c.building(bid)
	return b != null and bool(b.done)
