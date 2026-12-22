extends RefCounted
## Ending a war with a civilization (lane war-l3): the time left on a paper, the words of the desk's news, the price of
## peace, offers from a tired civ, surrender and the days of peace after it. Worlds come from tests/test_civ_war.gd.

const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const TW = preload("res://tests/test_civ_war.gd")
const Defs = preload("res://sim/defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const St = CivWar.St
const DAY := Defs.DAY_TICKS

func test_peace_left(t) -> void:
	var open := {"state": "offered", "at": 500, "until": Diplo.FAR}
	t.check(Diplo.left(open, 200) == 300 and Diplo.left(open, 900) == 0, "an open paper: ticks to the answer")
	open.state = "waiting"
	t.check(Diplo.left(open, 200) == 300, "my own offer: ticks to their answer")
	t.check(Diplo.left({"state": "signed", "at": 500, "until": 900}, 600) == 300, "a signed paper: ticks to its end")
	t.check(Diplo.left({"state": "signed", "at": 500, "until": Diplo.FAR}, 600) == -1, "a signed paper with no end date")

func test_peace_take_back_words(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	for by in 2:
		var d: Dictionary = s.diplo._write(cid, 0, by, "offered" if by == 1 else "waiting", s.tick, s.tick + 1000, [[Diplo.PEACE, 0, 0, -1]], 0, 0, "", {})
		s.diplo.apply(s, 0, Commands.diplo_decline(s.tick, int(d.id)))
		t.check(String(d.state) == "declined", "closed: %s" % d)
		t.check(TW._news(s, "You took back your offer to ", 0) == 1, "my own offer is taken back, said once")
		t.check(TW._news(s, "You turned down the offer from ", 0) == by, "only theirs is turned down")

## A civ that falls while its soldiers are at your town: nothing they took is lost.
func test_peace_fallen_civ_loot(t) -> void:
	var w := TW._here(t)
	var s = w[0]
	if s == null or TW._state(s, w[1]) != St.HERE:
		return
	var cid: int = w[1]
	var r: Dictionary = s.civ_war.rows[cid]
	r.loot = [int(Defs.Res.LOGS), 25, int(Defs.Res.FOOD), 7]
	var logs: int = s.colony.ground.units
	var food := int(s.colony.stock[Defs.Res.FOOD])
	s.civs.life._collapse(s.civs.life.civ[cid], s.tick)
	s.civ_war.step(s)
	t.check(s.colony.ground.units == logs + 25, "the logs lie on the ground: %d, was %d" % [s.colony.ground.units, logs])
	t.check(int(s.colony.stock[Defs.Res.FOOD]) == food + 7, "the food is in the stores")
	t.check(TW._news(s, "left 32 stolen goods behind") == 1, "told")

## A grudge fades a point a day, but not while the civ's soldiers are out.
func test_peace_no_cooling_in_a_march(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var row: Array = TW._anger(s, cid)
	row[Diplo.WAR] = 1
	s.civ_war.rows = {cid: _row(cid, 0, St.WAIT)}
	for st in [St.WAIT, St.MUSTER, St.MARCH, St.HERE, St.LEAVE, St.HOME, St.REST]:
		s.civ_war.rows[cid].state = st
		row[Diplo.GRUDGE] = 90
		s.diplo._day(s, cid, 0, s.tick)
		var out: bool = st >= St.MUSTER and st <= St.LEAVE
		t.check(int(row[Diplo.GRUDGE]) == (90 if out else 89), "state %d: %d" % [st, row[Diplo.GRUDGE]])
	s.civ_war.rows[cid].state = St.MARCH
	s.civ_war.rows[cid].pid = 1
	row[Diplo.GRUDGE] = 90
	s.diplo._day(s, cid, 0, s.tick)
	t.check(int(row[Diplo.GRUDGE]) == 89, "a march on somebody else does not count")

static func _row(cid: int, pid: int, state: int) -> Dictionary:
	var r := {}
	for k in CivWar.K_INT:
		r[k] = 0
	for k in CivWar.K_ARR:
		r[k] = []
	r.cid = cid
	r.pid = pid
	r.state = state
	return r
