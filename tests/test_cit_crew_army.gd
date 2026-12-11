extends RefCounted
## v0.2.1 lane v021-crew: in a citizens game (Sim.citizens_new_worlds on) a free crew member's hand gathering
## (host_colony._crew_gather / _crew_hand) came before Colony._think_idle every time, so no citizen ever took an army
## job: turrets were never restocked, sprung mines never re-armed, wall upgrades never worked. The crew's think now
## looks at Colony.think_army (restock, turret ammo, wall upgrades) first. Pure tests on the real Sim, citizens on.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Families = preload("res://sim/families.gd")
const Commands = preload("res://sim/commands.gd")
const Walls = preload("res://sim/army/walls.gd")
const TA = preload("res://tests/test_army_commands_v021.gd")

var _keep: Array = []

func _world(seed: int = TA.SEED_C):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	_keep.append(s)
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	for i in 3:
		s.step()
	return s

## The first live adult, made a free crew member (no job building, nothing in hand, no task).
static func _free_crew(c):
	for a in c.agents:
		if a.down or int(a.get("ls", 0)) == Families.CHILD:
			continue
		a["job"] = DC.Job.CREW
		a.b = 0
		a.carry = -1
		a.amt = 0
		a.task = {}
		a.wait = 0
		return a
	return null

## What the crew's think did before lane v021-crew, on a copy of `a` (its reservations undone): true = a hand task.
static func _old_crew_busy(c, a: Dictionary) -> bool:
	var h = c.cit_host
	var r: int = h._crew_gather()
	if r < 0:
		return false
	var b: Dictionary = a.duplicate(true)
	var ok: bool = h._crew_hand(b, r) if (h.cit.idle_mode & 2048) != 0 else h._commons_task(b, r, 0)
	if ok:
		c.reserved.erase(int(b.task.get("t", -1)))
	return ok

func test_cit_crew_takes_army_job(t) -> void:
	var s = _world()
	var c = s.colony
	if c.cit_host == null:
		t.check(false, "setup: citizens are on")
		return
	c.tech.unlock_all(true)
	for r in Defs.RES_COUNT:              # rich, the public share with it (citizens take army goods from the public)
		c.cit.pub[r] += 5000 - int(c.stock[r])
		c.stock[r] = 5000
	var at: Vector2i = TA._free_block(s, c, 2, 1, true)   # colonists walk to it
	if at.x < 0:
		t.check(false, "setup: no free tile")
		return
	TA._apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "gun_turret")])
	t.check(s.defences.has_turret(at.x, at.y), "turret placed")
	t.check(TA._try(s, Commands.wall_upgrade(0, at.x, at.y, "mg_nest")) == "", "turret -> mg nest ordered")
	# Storage room again (5,000 of every good filled it: room_for 0 and every good PUB_KEEP-stocked, so the old think
	# found no hand work in the probe): twice the nest's cost of its goods, some food, none of the rest.
	var ncost: Array = Defs.BUILDINGS_ARMY["mg_nest"].cost
	for r in Defs.RES_COUNT:
		var want: int = 2 * int(ncost[r]) if int(ncost[r]) > 0 else (60 if c.is_food(r) else 0)
		c.cit.pub[r] = clampi(int(c.cit.pub[r]) + want - int(c.stock[r]), 0, want)
		c.stock[r] = want
	var a = _free_crew(c)
	if a == null:
		t.check(false, "setup: no adult")
		return
	c.cit_host.posts.clear()
	c._idle_left = -1
	# No public site to carry to (the case the bug lived in: _crew_gather sent the crew hand gathering only then; the
	# starting sites, stocked from the rich store, made it answer -1 in gate 1). Marked out of reach, not removed.
	for b in c.buildings:
		if not b.done and int(b.get("own", 0)) == 0:
			b["unreach"] = int(c.tick) + Defs.DAY_TICKS * 10
	var old_busy := _old_crew_busy(c, a)
	t.check(old_busy, "setup: the old think would have sent this crew member to gather by hand")
	# The idle-search budget: used up = no army search either (the next tick looks again).
	c._idle_left = 0
	c._think(a)
	t.check(a.task.is_empty(), "no idle search left: no task (%s)" % a.task)
	c._idle_left = 2
	c._think(a)
	var k := String(a.task.get("k", ""))
	t.check(k == "arm" or k == "wupg", "the free crew member takes the army job, not hand gathering (%s)" % a.task)
	t.check(int(c._idle_left) == 1, "one idle search spent (%d left)" % int(c._idle_left))
	# End to end: the crew does the upgrade (and the restock) within two days.
	c._idle_left = -1
	var done := false
	for i in Defs.DAY_TICKS * 2:
		s.step()
		if c.walls.kind_at(at.x, at.y) == Walls.MG_NEST:
			done = true
			break
	t.check(done, "a citizen finished the wall upgrade (tick %d)" % s.tick)

## No army pieces at all: the crew's think is what it was (hand gathering), think_army hands out nothing.
func test_cit_crew_no_army_unchanged(t) -> void:
	var s = _world()
	var c = s.colony
	if c.cit_host == null:
		t.check(false, "setup: citizens are on")
		return
	var a = _free_crew(c)
	if a == null:
		t.check(false, "setup: no adult")
		return
	c.cit_host.posts.clear()
	c._idle_left = -1
	t.check(not c.think_army(a) and a.task.is_empty(), "no defences, no upgrades: no army job (%s)" % a.task)
	var old_busy := _old_crew_busy(c, a)
	c._think(a)
	var k := String(a.task.get("k", ""))
	t.check(not old_busy or k == "gather", "crew hand gathering as before (%s, old busy %s)" % [a.task, old_busy])
