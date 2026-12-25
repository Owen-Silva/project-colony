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
