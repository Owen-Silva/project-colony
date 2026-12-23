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
const TownFight = preload("res://sim/civs/town_fight.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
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

## At war with civ `cid` now (the day of notice is skipped, the diplomacy's own clock does the rest).
static func _war(s, cid: int, pid := 0) -> void:
	_declare(s, cid, pid)
	var f: int = AD.Faction.CIV_FIRST + cid
	for i in DAY / 30 + 2:
		s.tick += 30
		if s.tick >= s.diplo.next_due:
			s.diplo.step(s)
		if s.diplo.war(AD.player_faction(pid), f):
			break
	s.civs.advance_to(s.tick, s.colony)
	TW._rich(s, cid)
	s.tick = s.tick / 30 * 30

## n soldiers of a player round tile (x, y), in squads of 12; they hold. Returns the squads.
static func _troops(s, n: int, x: int, y: int, pid := 0, kind := "guard") -> Array:
	var out: Array = []
	var fac: int = AD.player_faction(pid)
	var i := 0
	var ring := 0
	while i < n and ring < 30:
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) != ring or i >= n:
					continue
				var tx := posmod(x + dx, Defs.WORLD_W)
				if not s.world.passable(tx, y + dy):
					continue
				if i % AD.SQUAD_MAX == 0:
					out.append(s.army.squads.create(fac))
				var u: int = s.army.spawn(kind, fac, tx * AD.SUB + AD.SUB / 2, (y + dy) * AD.SUB + AD.SUB / 2, out[-1])
				s.army.ammomax[u] = 0
				i += 1
		ring += 1
	for sq in out:
		s.army.set_order(sq, AD.Op.HOLD, posmod(x, Defs.WORLD_W), y)
	return out

static func _gone(s, squads: Array) -> void:
	for sq in squads:
		if s.army.squads.is_live(sq):
			for u in s.army.squads.members[sq].duplicate():
				s.army.kill(u)

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

## Everybody the civ has away is at the town or with its host.
static func _people(t, s, cid: int, what: String) -> void:
	var c = s.civs.life.civ[cid]
	var n: int = int(s.civ_war.rows[cid].soldiers) if s.civ_war.rows.has(cid) else 0
	for sid in s.town_fight.rows:
		if int(s.town_fight.rows[sid].civ) == cid:
			n += int(s.town_fight.rows[sid].men)
	t.check(c.away == n * 1000, "%s: %d away, %d on the map" % [what, c.away, n])

static func _civ_men(s, cid: int) -> int:
	var n := 0
	for u in s.army.n:
		if s.army.faction[u] == AD.Faction.CIV_FIRST + cid and s.army.state[u] != AD.St.FREE:
			n += 1
	return n

## A world at war with `cid`, its capital and where an attacker stands who has just come near it: [sim, civ, sid, x, y].
static func _siege(t) -> Array:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return [null, -1, -1, 0, 0]
	var cid: int = w[1]
	_war(s, cid)
	t.check(s.diplo.wars != 0, "at war")
	var sid: int = s.civs.civs[cid].settlements[0]
	var c: Dictionary = s.civs.sets[sid]
	return [s, cid, sid, posmod(int(c.x) + int(c.r) + 12, Defs.WORLD_W), int(c.y)]

func test_garrison(t) -> void:
	var w := _siege(t)
	var s = w[0]
	var cid: int = w[1]
	var sid: int = w[2]
	if s == null:
		return
	var c = s.civs.life.civ[cid]
	var before: int = c.ad + c.away
	var died0: int = c.died
	var goods0: int = c.goods
	_steps(s, 30)
	t.check(s.town_fight.rows.is_empty() and not s.to_dict().has("town_fight"), "nobody near: no fight, nothing saved")
	var mine := _troops(s, 24, w[3], w[4])
	var home: int = s.civ_war.strength_of(cid).home
	var share: int = mini(s.civs._share(sid, home), TownFight.GARR_CAP)
	_steps(s, 30)
	t.check(s.town_fight.fighting(sid), "soldiers near: a fight")
	if not s.town_fight.fighting(sid):
		return
	var r: Dictionary = s.town_fight.rows[sid]
	t.check(int(r.men) > 0 and int(r.out) == share and _civ_men(s, cid) == int(r.men), "the town's share of the %d at home stands there: %d of %d" % [home, r.men, share])
	t.check(TW._news(s, " defend %s." % s.civs.sets[sid].name) == 1, "told")
	t.check(c.goods <= goods0 - int(r.out) * CivWar.ARM_GOODS * 1000 + 100000, "they took their arms from its stores")
	_people(t, s, cid, "at the start")
	var lay: Dictionary = s.civs.layout(sid)
	for sq in r.squads:
		for u in s.army.squads.members[sq]:
			if not TownFight._in_box(lay.rect, s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB, 3):
				t.check(false, "a defender steps out outside his town")
	_steps(s, 300)
	_people(t, s, cid, "fighting")
	var b = _copy(s)
	t.check(b.state_hash() == s.state_hash() and b.town_fight.rows == s.town_fight.rows, "saved and loaded in the fight")
	_steps(s, 120)
	_steps(b, 120)
	t.check(b.state_hash() == s.state_hash(), "and goes on the same")
	_gone(s, mine)
	var men: int = r.men
	_steps(s, 60)
	t.check(s.town_fight.fighting(sid), "the defenders stay a while")
	var dead: int = int(r.out) - int(r.men)
	_steps(s, TownFight.LEAVE_TICKS)
	t.check(s.town_fight.rows.is_empty() and s.civs.frozen.is_empty() and not s.to_dict().has("town_fight"), "a minute later it is over, nothing left behind (%d men before)" % men)
	_people(t, s, cid, "after")
	t.check(c.died - died0 >= dead * 1000 and c.ad + c.away <= before + 5000, "the dead are dead (%d), nobody from nothing" % dead)

func test_garrison_offline_and_peace(t) -> void:
	var w := _siege(t)
	var s = w[0]
	var cid: int = w[1]
	var sid: int = w[2]
	if s == null:
		return
	var mine := _troops(s, 12, w[3], w[4])
	s.players[0].present = false
	_steps(s, 60)
	t.check(s.town_fight.rows.is_empty(), "soldiers of a player who is away open nothing")
	s.players[0].present = true
	s.raids.set_colony(0, s.colony.home.x, s.colony.home.y, 100, 0, 0, false)
	_steps(s, 30)
	t.check(s.town_fight.fighting(sid), "he is back: a fight")
	s.players[0].present = false
	_steps(s, 30)
	t.check(s.town_fight.rows.is_empty() and s.army.squads.size(mine[0]) > 0, "he leaves the game: it is over at once")
	_people(t, s, cid, "gone home")
	s.players[0].present = true
	_steps(s, 30)
	t.check(s.town_fight.fighting(sid), "again")
	s.diplo._sign(s, s.diplo._write(cid, 0, 1, "offered", s.tick, s.tick + 100, [[Diplo.PEACE, 0, 0, -1]], 10, 0, "", {}), s.tick)
	_steps(s, 30)
	t.check(s.diplo.wars == 0 and s.town_fight.rows.is_empty() and _civ_men(s, cid) == 0, "peace: everybody goes home")
	_people(t, s, cid, "peace")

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
