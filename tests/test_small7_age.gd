extends RefCounted
## Lane small-7 point 5: the days somebody's town is away count for each of its people as long as it was away, not by whole
## days at a visit (sim/families.gd rest_left). The rest of the rule: tests/test_age_away.gd.

const Defs = preload("res://sim/defs.gd")
const Families = preload("res://sim/families.gd")
const Schools = preload("res://sim/citizens/schools.gd")
const CA = preload("res://sim/colony_army.gd")
const AA = preload("res://tests/test_age_away.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const TL = preload("res://tests/test_letters.gd")
const NS = preload("res://tests/test_net_slices_all.gd")
const LS = preload("res://tests/test_lockstep.gd")
const CW = preload("res://tests/test_crew_wage.gd")
const DAY := Defs.DAY_TICKS
const NEAR := 60                # ticks: two of the families' seconds

## A courier's day was counted at dawn, and once more at his visit when he was home the same day.
func test_small7_courier_home_the_same_day(t) -> void:
	var s = TL._duo(t, WB.SEED_B)
	if s == null:
		return
	TL._send(s, 1, 0, "hello")
	t.check(s.letters.couriers.size() == 1, "one courier on the road")
	if s.letters.couriers.size() != 1:
		return
	while s.tick % 30 != 0:
		s.step()
	AA._run(s, posmod(-AA.GRACE - 600 - s.tick, DAY) / 30 * 30)     # (away for ten minutes of the game at dawn)
	var cr: Dictionary = s.letters.couriers[0]
	var a: Dictionary = cr.agent
	var c = s.players[1].colony
	var was: int = s.tick - int(a.born)
	var t0: int = s.tick
	AA._leave(s, 1)
	AA._run(s, AA.GRACE + 600)
	t.check(s.away(1) and s.tick % DAY < 60, "dawn, and he is away (%d)" % (s.tick % DAY))
	s.letters.couriers.erase(cr)
	c.couriers -= 1
	c.agents.append(a)
	AA._run(s, DAY)
	AA._back(s, 1)
	var rest: int = s.tick - t0 - AA.GRACE
	var got: int = rest + AA.GRACE - (s.tick - int(a.born) - was)
	t.check(absi(got - rest) <= NEAR, "away for %d ticks, %d do not count for the courier" % [rest, got])

## Half a day away counted nothing for some and a whole day for others.
func test_small7_short_absence(t) -> void:
	var r := AA._towns(t)
	if r.is_empty():
		return
	var s = r[0]
	var c = r[1]
	if c.mil == null:
		c.mil = CA.new()
	var man: Dictionary = c.agents.pop_back()
	c.mil.sol[990001] = [0, 0, s.tick, -1, man, [], []]
	var was := AA._ages(s, c)
	var old: int = s.tick - int(man.born)
	for i in 3:
		AA._leave(s, 1)
		AA._run(s, AA.GRACE + (DAY / 4 + i * DAY / 2) / 30 * 30)
		AA._back(s, 1)
		var off := AA._off(was, AA._ages(s, c), AA.GRACE * (i + 1))
		t.check(off <= NEAR * (i + 1), "absence %d: somebody's age is %d ticks off (a day is %d)" % [i, off, DAY])
		off = absi(s.tick - int(man.born) - old - AA.GRACE * (i + 1))
		t.check(off <= NEAR * (i + 1), "absence %d: the soldier's age is %d ticks off" % [i, off])

class Kid:
	extends RefCounted
	var a := {}
	var _tick := 0
	var sk = self
	var host = self
	func has_cred(_aid, _k) -> bool:
		return false
	func cit_agent(_aid) -> Dictionary:
		return a

class Desk:
	extends "res://sim/citizens/schools.gd"
	var seated := 0
	func _free_row(_k: int, _units: int) -> int:
		return 0
	func _seat(_c, _aid: int, _i: int, _g: int, _child: bool, _day: int) -> void:
		seated += 1

## A child ten seconds short of school age stays so while its town is away; the school asked before its visit.
func test_small7_no_school_while_away(t) -> void:
	var r := AA._towns(t)
	if r.is_empty():
		return
	var s = r[0]
	var c = r[1]
	var desk := Desk.new()
	var k := Kid.new()
	AA._leave(s, 1)
	AA._run(s, AA.GRACE + DAY)
	for i in 2:
		c.agents[i].ls = Families.CHILD
		c.agents[i].born = s.tick - Schools.SCHOOL_AGE_DAYS * DAY + 300 + int(c.families.to_save().get("rest_left", 0))
	for i in 3 * DAY / 300:
		AA._run(s, 300)
		for j in 2:
			k.a = c.agents[j]
			k._tick = s.tick
			desk._enrol_child(k, int(k.a.id), s.tick / DAY)
	t.check(desk.seated == 0, "put into school too young, %d times" % desk.seated)
	AA._back(s, 1)
	AA._run(s, 600)
	for j in 2:
		k.a = c.agents[j]
		k._tick = s.tick
		desk._enrol_child(k, int(k.a.id), s.tick / DAY)
	t.check(desk.seated == 2, "he is back: ten seconds later both go to school, %d do" % desk.seated)
	k.sk = null
	k.host = null

## Lane site-order-3: a child is of school age at the same tick whether its town rests or not: it gets its seat, and the
## Education minister's count has it among the waiting ones.
func test_small7_school_age_while_away(t) -> void:
	var s = CW._town(43, false)
	var c = s.colony
	var cit = c.cit
	var kid = null
	for a in c.agents:
		if kid == null and int(a.get("hh", 0)) > 0 and not cit.sk.has_cred(int(a.id), Schools.DC.CRED_SCHOOL):
			kid = a
	t.check(kid != null, "setup: somebody of a family without a school certificate")
	if kid == null:
		return
	var id := int(kid.id)
	cit._tick = s.tick
	c.tick = s.tick
	var day: int = s.tick / DAY
	for rest in [false, true]:
		var word := "resting" if rest else "at home"
		if rest:
			c.families.step(c, true)
		var ahead := int(c.families.rest_left)
		t.check((ahead > DAY / 2) == rest, "setup, %s: every birth lies %d ticks ahead" % [word, ahead])
		kid.ls = Families.CHILD
		kid.born = s.tick + ahead - Schools.SCHOOL_AGE_DAYS * DAY + 300
		var desk := Desk.new()
		var young: int = desk.seat_report(cit)[0]
		desk._enrol_child(cit, id, day)
		t.check(desk.seated == 0, "%s, ten seconds too young: no seat" % word)
		kid.born -= 300
		var old: int = desk.seat_report(cit)[0]
		desk._enrol_child(cit, id, day)
		t.check(desk.seated == 1, "%s, just old enough: it gets a seat" % word)
		t.check(old == young + 1, "%s, just old enough: counted as waiting (%d, before %d)" % [word, old, young])

## Saved in the middle of an absence, with somebody who came meanwhile: the same ages after his return.
func test_small7_age_saved_in_the_middle(t) -> void:
	var r := AA._towns(t)
	if r.is_empty():
		return
	var s = r[0]
	var c = r[1]
	var was := AA._ages(s, c)
	AA._leave(s, 1)
	AA._run(s, AA.GRACE + DAY + 4500)
	s._enter_player(s.players[1])
	c.tick = s.tick
	var one: Dictionary = c._new_agent(c.home)
	c.agents.append(one)
	if c.cit_host != null:
		c.cit_host.added(one, int(c.agents[0].id))
	s._leave_player()
	var t1: int = s.tick
	var aged: int = t1 - int(Families.arrival_fields(t1, int(one.id)).born)
	AA._run(s, 3000)
	var copy = WB._roundtrip(t, s, "in the middle")
	for w in [s, copy]:
		AA._run(w, DAY)
		AA._back(w, 1)
		var c1 = w.players[1].colony
		var now := AA._ages(w, c1)
		var new_off := absi(int(now[int(one.id)]) - aged)
		now.erase(int(one.id))
		t.check(AA._off(was, now, AA.GRACE) <= NEAR, "%s: %d ticks off" % ["loaded" if w == copy else "running", AA._off(was, now, AA.GRACE)])
		t.check(new_off <= NEAR, "who came meanwhile is %d ticks off" % new_off)
	t.check(s.state_hash() == copy.state_hash(), "the loaded world is the same one")

## Born in the last minute before the rest begins (600 ticks): "born" then lies up to a day AFTER now. Nobody
## reads an age below 0 from that, a save and a player who joins in the middle get the same world, and after the return he
## gets every birthday once.
func test_small7_a_baby_just_before(t) -> void:
	var r := AA._towns(t)
	if r.is_empty():
		return
	var s = r[0]
	var c = r[1]
	AA._leave(s, 1)
	AA._run(s, AA.GRACE - 600)
	s._enter_player(s.players[1])
	c.tick = s.tick
	var n: int = c.agents.size()
	c.families._birth(c, [s.tick, int(r[2]), int(c.agents[2].id)])
	s._leave_player()
	t.check(c.agents.size() == n + 1 and not s.away(1), "a baby, and he does not count as away yet")
	if c.agents.size() != n + 1:
		return
	var baby: Dictionary = c.agents[n]
	var id := int(baby.id)
	var kids := int(c.families.bands(c).children)
	var desk := Desk.new()
	var k := Kid.new()
	k.a = baby
	var ahead := 0
	var bad := 0
	for i in (600 + DAY + 4500) / 300:
		AA._run(s, 300)
		k._tick = s.tick
		desk._enrol_child(k, id, s.tick / DAY)
		ahead = maxi(ahead, int(baby.born) - s.tick)
		if Families.age_days(baby, s.tick) != 0 or not Families.is_child(baby) or Families.can_work(baby) \
				or Families.stage_for(Families.age_days(baby, s.tick)) != Families.CHILD \
				or int(c.families.bands(c).children) != kids:
			bad += 1
	k.sk = null
	k.host = null
	t.check(s.away(1) and ahead > DAY / 2, "its birth lay up to %d ticks after now" % ahead)
	t.check(bad == 0 and desk.seated == 0, "always a child of 0 days: %d times not, at school %d times" % [bad, desk.seated])
	var copy = WB._roundtrip(t, s, "in the middle")

	# Somebody joins now: the host sends him the world and both go on with real ticks.
	var L := LS.Loop.new(99, s)
	L.run(3)
	L.join()
	for i in 40:
		L.run(10)
		if L.cl.sim != null and L.host.sim.players.size() == 3 and i >= 5:
			break
	NS._level(L)
	var hs = L.host.sim                            # (the host reloads its own world when somebody joins: `s` is the old one)
	t.check(L.cl.sim != null and hs.players.size() == 3 and L.cl.turn == L.host.turn, "a third player is in (%d)" % hs.players.size())
	var left := int(hs.players[1].colony.families.to_save().get("rest_left", 0))
	t.check(hs.away(1) and left > 0, "and town 1 still rests (%d)" % left)
	if L.cl.sim != null:
		t.check(L.cl.sim.tick == hs.tick and L.cl.sim.state_hash() == hs.state_hash(), "the same world on both (ticks %d, %d)" % [hs.tick, L.cl.sim.tick])
		t.check(L.desyncs.is_empty() and L.reloads == 0, "no difference was found: %s" % [L.desyncs])
		var there = L.cl.sim.players[1].colony.agent(id)
		t.check(there != null and Families.age_days(there, hs.tick) == 0, "0 days old for him too")
	L.dispose()

	# The loaded world: home again, and every birthday comes once, the last one with the visit that makes him an adult.
	AA._run(copy, 3000)
	AA._back(copy, 1)
	AA._run(copy, 30)
	baby = copy.players[1].colony.agent(id)
	var lived: int = copy.tick - int(baby.born)
	t.check(absi(lived - 600) <= NEAR, "he is back: the baby has lived 600 ticks, got %d" % lived)
	var was := 0
	var jumps := 0
	var grown := -1
	for i in (Families.ADULT_AGE_DAYS + 2) * DAY / 300:
		AA._run(copy, 300)
		var d := Families.age_days(baby, copy.tick)
		if d != was and d != was + 1:
			jumps += 1
		was = d
		if grown < 0 and not Families.is_child(baby):
			grown = d
	t.check(jumps == 0 and was >= Families.ADULT_AGE_DAYS + 1, "every birthday once, %d not, %d days old now" % [jumps, was])
	t.check(grown == Families.ADULT_AGE_DAYS or grown == Families.ADULT_AGE_DAYS + 1, "an adult at %d days" % grown)
