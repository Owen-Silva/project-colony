extends RefCounted
## Your soldiers in a civilization's real town (lane war-l4): declaring war, the garrison, the solid town, damage, the fall.
## Worlds come from tests/test_civ_war.gd.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TD = preload("res://tests/test_civ_desk.gd")
const CW = preload("res://ui/diplo/civ_words.gd")
const DAY := Defs.DAY_TICKS

static func _others(s, cid: int) -> Array:
	return s.civs.civ_ids().filter(func(k): return k != cid and s.civs.life.alive(k))

## Saved and loaded, as the game does it.
static func _copy(s):
	var b = Sim.new()
	b.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	return b

static func _declare(s, cid: int, pid := 0) -> void:
	if s.diplo == null:
		s.diplo = Diplo.new()
	s.diplo.apply(s, pid, Commands.diplo_war(s.tick, cid))

func test_declare_war(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	s.diplo = Diplo.new()
	s.difficulty = Defs.Difficulty.PEACEFUL
	_declare(s, cid)
	t.check(s.diplo.decl.is_empty() and not s.diplo.has_state() and s.events.back() == "There are no wars in a Peaceful world.", "Peaceful: no")
	s.difficulty = Defs.Difficulty.CHILL
	var cost: Array = Diplo.declare_cost(s, 0, cid)
	t.check(cost.size() == 1 + _others(s, cid).size() and int(cost[0][0]) == cid, "everybody I know hears of it: %s" % [cost])
	var h0: int = s.state_hash()
	_declare(s, cid)
	for e in cost:
		t.check(s.diplo.standing(int(e[0]), 0) == int(e[2]) and int(e[2]) < int(e[1]), "as shown before the click: %s" % [e])
	t.check(TW._news(s, "You declared war on ") == 1 and s.diplo.wars == 0, "told, and not at war yet")
	t.check(s.state_hash() != h0 and int(s.diplo.summary(s, cid, 0).war_mine) == DAY, "a day of notice")
	t.check(Diplo.declare_refusal(s, 0, cid).contains("about to start already"), "once is enough")
	var at: int = s.tick + DAY
	var b = _copy(s)
	t.check(b.state_hash() == s.state_hash() and b.diplo.decl == s.diplo.decl, "saved and loaded in the day of notice")
	while s.tick < at:
		if s.tick % 6000 == 0:
			t.check(s.diplo.wars == 0, "still peace")
		s.step()
	s.step()
	t.check(s.diplo.war(AD.player_faction(0), AD.Faction.CIV_FIRST + cid) and s.diplo.decl.is_empty(), "war after exactly a day")
	t.check(TW._news(s, "You are at war with ") == 1, "told")
	t.check(TW._news(s, " warns you: ") == 0, "they do not warn me of my own war")
	for i in 3 * DAY / 30:
		s.tick += 30
		if s.tick >= s.diplo.next_due:
			s.diplo.step(s)
	t.check(s.diplo.wars != 0, "it does not cool down in three days")

func test_declare_refused(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	s.diplo = Diplo.new()
	s.diplo._sign(s, s.diplo._write(cid, 0, 1, "offered", s.tick, s.tick + 100, [[Diplo.PEACE, 0, 0, -1]], 10, 0, "", {}), s.tick)
	_declare(s, cid)
	t.check(s.diplo.decl.is_empty() and s.events.back().contains("End that agreement first"), "not while peace is signed: %s" % s.events.back())
	s.diplo._close(s.diplo.papers[-1], "broken", "")
	_declare(s, cid)
	t.check(s.diplo.decl.size() == 1, "after ending it I can")
	s.diplo._sign(s, s.diplo._write(cid, 0, 1, "offered", s.tick, s.tick + 100, [[Diplo.PEACE, 0, 0, -1]], 1, 0, "", {}), s.tick)
	t.check(s.diplo.decl.is_empty() and TW._news(s, " is called off.") == 1, "peace in the day of notice calls it off")
	s.diplo._close(s.diplo.papers[-1], "ended", "")
	t.check(Diplo.declare_refusal(s, 0, cid).contains("in 5 days"), "and holds: %s" % Diplo.declare_refusal(s, 0, cid))
	for bad in [{"op": "war"}, {"op": "war", "civ": -1}, {"op": "war", "civ": "1"}, {"op": "war", "civ": 1.5}, {"op": "war", "civ": 64}]:
		t.check(Diplo.read(bad).is_empty(), "refused: %s" % bad)

## The real buttons: the price stands there before the click, and is what it then costs.
func scene_test_declare_button(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var c := TD._solo(t, s)
	TD._show(t, c, cid)
	c.tick()
	TD._press(t, c, "DeclareWar")
	var said: String = c.text("DeclareText")
	t.check(c.find("DeclareCard").visible and (s.diplo == null or s.diplo.decl.is_empty()), "asks first")
	for e in Diplo.declare_cost(s, 0, cid).slice(0, 1 + CW.COST_ROWS):
		t.check(said.contains("%d now, %d after" % [e[1], e[2]]), "shows %s: '%s'" % [e, said])
	TD._press(t, c, "DeclareNo")
	c.tick()
	t.check(not c.find("DeclareCard").visible and (s.diplo == null or s.diplo.decl.is_empty()), "no: nothing happened")
	TD._press(t, c, "DeclareWar")
	TD._press(t, c, "DeclareYes")
	c.tick()
	t.check(s.diplo != null and s.diplo.decl.size() == 1, "yes: declared")
	t.check(not c.find("DeclareWar").visible and c.text("WarText").begins_with("You declared war on "), "the desk says so: '%s'" % c.text("WarText"))
	TD._same(t, s, c, "declared")
	c.host.queue_free()
	var q := TW._world(t)
	q[0].difficulty = Defs.Difficulty.PEACEFUL
	c = TD._solo(t, q[0])
	TD._show(t, c, q[1])
	t.check(not c.find("DeclareWar").visible, "no such button in a Peaceful world")
	c.host.queue_free()
