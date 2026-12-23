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
	t.check(s.town_fight.rows.is_empty() and s.civs.frozen.is_empty() and s.town_fight.has_state() == not s.town_fight.solid.dmg.is_empty(), "a minute later it is over, nothing left behind (%d men before)" % men)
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
	s.diplo._after(s, s.tick)
	_steps(s, 30)
	t.check(s.diplo.wars == 0 and s.town_fight.rows.is_empty() and _civ_men(s, cid) == 0, "peace: everybody goes home")
	_people(t, s, cid, "peace")

# --- The solid town ---------------------------------------------------------------------------

const Solid = preload("res://sim/civs/town_solid.gd")
const CD = preload("res://sim/civs/civ_defs.gd")

## _siege of a town that has grown a wall (tech 2: a palisade, 3: stone).
static func _walled(t, tech := 2) -> Array:
	var w := _siege(t)
	if w[0] != null:
		var c = w[0].civs.life.civ[w[1]]
		c.tech = maxi(int(c.tech), tech)
		c.peak = maxi(int(c.peak), 1500000)
		var lay: Dictionary = w[0].civs.layout(w[2])
		t.check(not lay.walls.is_empty() and not lay.gates.is_empty(), "a town with a wall and gates (%d pieces, kind %d)" % [lay.walls.size(), lay.wall_kind])
	return w

static func _tile(s, u: int) -> int:
	return Defs.tkey(s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB)

## Steps n ticks; nobody may ever stand in a house or a wall. Returns who did (-1 = nobody).
static func _walk(s, n: int, until := Callable()) -> int:
	for i in n:
		s.step()
		for u in s.army.n:
			if s.army.is_live(u) and int(s.world.blocked.get(_tile(s, u), 0)) == Solid.TOWN_BLOCK:
				return u
		if i % 10 == 0 and until.is_valid() and until.call():
			break
	return -1

static func _defenders_gone(s, sid: int) -> void:
	_gone(s, s.town_fight.rows[sid].squads)

static func _inside(s, squads: Array, q: Array, m: int) -> int:
	var n := 0
	for sq in squads:
		if s.army.squads.is_live(sq):
			for u in s.army.squads.members[sq]:
				if TownFight._in_box(q, s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB, m):
					n += 1
	return n

static func _box(s, lay: Dictionary) -> Dictionary:
	var out := {}
	for dy in range(-8, int(lay.rect[3]) + 8):
		for dx in range(-8, int(lay.rect[2]) + 8):
			var k := Defs.tkey(posmod(int(lay.rect[0]) + dx, Defs.WORLD_W), int(lay.rect[1]) + dy)
			if s.world.blocked.has(k):
				out[k] = s.world.blocked[k]
	return out

func test_solid_town(t) -> void:
	var w := _walled(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var lay: Dictionary = s.civs.layout(sid)
	var before := _box(s, lay)
	var hero := Vector2i(-1, -1)
	for h in lay.buildings:
		if h[0] != "tower" and s.world.passable(h[1], h[2]):
			hero = Vector2i(h[1], h[2])
			break
	s.hero_x = hero.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = hero.y * Defs.SUB + Defs.SUB / 2
	var mine := _troops(s, 24, w[3], w[4])
	_steps(s, 30 - s.tick % 30 + 1)
	t.check(s.town_fight.fighting(sid), "a fight")
	if not s.town_fight.fighting(sid):
		return
	t.check(s.hero_tile() != hero and s.hero_free(s.hero_x, s.hero_y), "whoever was in a house stands beside it now: %s, %s" % [hero, s.hero_tile()])
	var open := 0
	for h in lay.buildings:
		var sz: Vector2i = CD.ROLE_SIZE[h[0]]
		for dy in sz.y:
			for dx in sz.x:
				open += int(s.world.passable(posmod(h[1] + dx, Defs.WORLD_W), h[2] + dy))
	for p in lay.walls:
		open += int(s.world.passable(p[0], p[1]))
	t.check(open == 0, "every house and wall is solid (%d open tiles)" % open)
	var shut := 0
	for g in lay.gates:
		shut += int(not s.world.passable(g[0], g[1]))
	t.check(shut == 0, "every gate lets through (%d shut of %d)" % [shut, lay.gates.size()])
	t.check(s.army.los.walls != null and s.army.steer != null, "the army sees the walls")
	t.check(_walk(s, 90) < 0, "nobody stands in a house while they fight")
	_defenders_gone(s, sid)
	var c := TownFight._plaza_mid(lay)
	for sq in mine:
		s.army.set_order(sq, AD.Op.MOVE, c[0], c[1])
	t.check(_walk(s, 90) < 0, "nobody walks through a house (1)")
	var b = _copy(s)
	t.check(b.state_hash() == s.state_hash() and _box(b, lay) == _box(s, lay), "saved and loaded: the town stands the same")
	t.check(_walk(s, 60) < 0 and _walk(b, 60) < 0 and b.state_hash() == s.state_hash(), "and they walk on the same")
	var left := _inside(s, mine, [0, 0, Defs.WORLD_W, Defs.WORLD_H], 0)
	var t0: int = s.tick
	var bad := _walk(s, 4000, func(): return _inside(s, mine, lay.plaza, 6) >= left)
	t.check(bad < 0, "nobody walks through a house (2)")
	t.check(left > 0 and _inside(s, mine, lay.plaza, 6) >= left, "through the gate to the plaza: %d of %d in %d ticks" % [_inside(s, mine, lay.plaza, 6), left, s.tick - t0])
	for sq in mine:
		s.army.set_order(sq, AD.Op.MOVE, w[3], w[4])
	t0 = s.tick
	t.check(_walk(s, 4000, func(): return _inside(s, mine, lay.rect, 2) == 0) < 0, "nor on the way out")
	t.check(_inside(s, mine, lay.rect, 2) == 0, "out again: %d still in after %d ticks" % [_inside(s, mine, lay.rect, 2), s.tick - t0])
	_gone(s, mine)
	_steps(s, TownFight.LEAVE_TICKS + 60)
	t.check(s.town_fight.rows.is_empty() and s.army.los.walls == null and s.army.steer == null, "over")
	t.check(_box(s, lay) == before, "nothing of the town is left in the way (%d, %d tiles)" % [before.size(), _box(s, lay).size()])

func test_breach(t) -> void:
	var w := _walled(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var lay: Dictionary = s.civs.layout(sid)
	var mine := _troops(s, 12, w[3], w[4])
	_steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight")
		return
	_defenders_gone(s, sid)
	var q: Array = lay.rect
	var hole: Array = []       # the piece of the east wall nearest to them with free ground on both sides
	for p in lay.walls:
		if p[0] == posmod(int(q[0]) + int(q[2]) - 1, Defs.WORLD_W) and s.world.passable(p[0] + 1, p[1]) and s.world.passable(p[0] - 1, p[1]) \
				and s.world.passable(p[0] + 2, p[1]) and s.world.passable(p[0] - 2, p[1]):
			if hole.is_empty() or absi(p[1] - w[4]) < absi(hole[1] - w[4]):
				hole = p
	t.check(not hole.is_empty(), "a piece of wall to break")
	if hole.is_empty():
		return
	var view = s.army.los.walls
	var most: int = view.hpmax_at(hole[0], hole[1])
	t.check(not view.damage_by(hole[0], hole[1], most * 2, AD.Faction.CIV_FIRST + int(w[1])), "nobody tears down his own town")
	view.damage_by(hole[0], hole[1], most / 4, AD.player_faction(0))
	var b = _copy(s)
	t.check(b.state_hash() == s.state_hash() and b.army.los.walls.hp_at(hole[0], hole[1]) == most - most / 4, "a hurt wall is saved hurt")
	t.check(view.damage_by(hole[0], hole[1], most, AD.player_faction(0)), "it falls")
	b.army.los.walls.damage_by(hole[0], hole[1], most, AD.player_faction(0))
	_steps(s, 1)
	_steps(b, 1)
	t.check(s.world.passable(hole[0], hole[1]) and TW._news(s, "There is a gap in the wall of ") == 1, "a gap")
	for sq in mine:
		s.army.set_order(sq, AD.Op.MOVE, hole[0] - 3, hole[1])
		b.army.set_order(sq, AD.Op.MOVE, hole[0] - 3, hole[1])
	var through := {}
	var bad := -1
	for i in 1500:
		s.step()
		for u in s.army.n:
			if s.army.is_live(u):
				if _tile(s, u) == Defs.tkey(hole[0], hole[1]):
					through[u] = true
				if int(s.world.blocked.get(_tile(s, u), 0)) == Solid.TOWN_BLOCK:
					bad = u
		if i == 150:
			_steps(b, 151)
			t.check(b.state_hash() == s.state_hash(), "loaded with a hurt wall: the same fight")
	t.check(bad < 0 and through.size() >= 6, "they go in through the gap: %d did" % through.size())
	_gone(s, mine)
	_steps(s, TownFight.LEAVE_TICKS + 60)
	t.check(s.town_fight.rows.is_empty() and s.town_fight.has_state(), "over, the gap is remembered")
	b = _copy(s)
	t.check(b.state_hash() == s.state_hash() and b.town_fight.solid.dmg == s.town_fight.solid.dmg, "and saved")
	_troops(s, 12, w[3], w[4])
	_steps(s, 30)
	t.check(s.town_fight.fighting(sid) and s.world.passable(hole[0], hole[1]) and s.army.los.walls.piece_at(hole[0], hole[1]) < 0, "it is still there the next time")

## Who has looked at the town before the fight, and when, changes nothing.
func test_whoever_looked(t) -> void:
	var w := _walled(t)
	var a = w[0]
	if a == null:
		return
	var b = _copy(a)
	var c = _copy(a)
	for i in 3:
		var s = [a, b, c][i]
		_troops(s, 24, w[3], w[4])
	for i in 240:
		if i % 7 == 0:
			for cid in b.civs.civ_ids():
				for sid in b.civs.civs[cid].settlements:
					b.civs.layout(sid)
		if i % 50 == 20:
			c.civs.layout(w[2])
		a.step()
		b.step()
		c.step()
	t.check(a.town_fight.fighting(w[2]) and a.state_hash() == b.state_hash() and a.state_hash() == c.state_hash(), "the same fight whoever looked first")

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
