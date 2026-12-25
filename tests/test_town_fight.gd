extends RefCounted
## Your soldiers in a civilization's real town (lane war-l4): declaring war, the garrison, the solid town, damage, the fall.
## Worlds come from tests/test_civ_war.gd.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const DevCity = preload("res://tests/test_dev_city.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TD = preload("res://tests/test_civ_desk.gd")
const CW = preload("res://ui/diplo/civ_words.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Raids = preload("res://sim/army/raids.gd")
const Trade = preload("res://sim/trade.gd")
const DAY := Defs.DAY_TICKS

static func _others(s, cid: int) -> Array:
	return s.civs.civ_ids().filter(func(k): return k != cid and s.civs.life.alive(k))

## Saved and loaded, as the game does it.
static func _copy(s):
	var b = Sim.new()
	b.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	return b

## Another difficulty, as the command sets it (a loaded game gives it to every colony too).
static func _level(s, v: int) -> void:
	s.difficulty = v
	s._set_difficulty(v)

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

## What is not the same in two worlds (for the message of a failed check).
static func _unlike(a, b) -> String:
	return str(DevCity._diff_keys(JSON.parse_string(JSON.stringify(a.to_dict())), JSON.parse_string(JSON.stringify(b.to_dict())))).left(300)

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

## Something else stood on two tiles of the town when the fight began and is gone before it is saved, and two others are
## no ground to walk on any more: the loaded town has the same pieces as the live one.
func test_ground_changes(t) -> void:
	var w := _walled(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var lay: Dictionary = s.civs.layout(sid)
	var at: Array = []                              # two tiles of houses, two of walls
	for h in lay.buildings:
		if at.size() < 2 and h[0] == "house" and s.world.passable(h[1], h[2]):
			at.append(Vector2i(posmod(h[1], Defs.WORLD_W), h[2]))
	for p in lay.walls:
		if at.size() >= 2 and at.size() < 4 and s.world.passable(p[0], p[1]):
			at.append(Vector2i(posmod(p[0], Defs.WORLD_W), p[1]))
	t.check(at.size() == 4, "four tiles %s" % [at])
	if at.size() < 4:
		return
	var was: Array = at.map(func(q): return s.world.tile(q.x, q.y))
	for i in [0, 2]:
		s.world.set_tile(at[i].x, at[i].y, Defs.Terrain.MOUNTAIN)
	var mine := _troops(s, 24, w[3], w[4])
	_steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight")
		return
	_defenders_gone(s, sid)
	var solid = s.town_fight.solid
	var has: Array = at.map(func(q): return solid.tiles.has(Defs.tkey(q.x, q.y)))
	t.check(has == [false, true, false, true], "nothing of the town where something else is: %s" % [has])
	t.check(s.town_fight.rows[sid].skip.has(Defs.tkey(at[0].x, at[0].y)) and s.town_fight.rows[sid].skip.has(Defs.tkey(at[2].x, at[2].y)), "the town knows where")
	for i in [0, 2]:
		s.world.set_tile(at[i].x, at[i].y, was[i])
	for i in [1, 3]:
		s.world.set_tile(at[i].x, at[i].y, Defs.Terrain.MOUNTAIN)
	var mid := TownFight._plaza_mid(lay)
	for sq in mine:
		s.army.set_order(sq, AD.Op.MOVE, mid[0], mid[1])
	_steps(s, 30)
	var b = _copy(s)
	var o = b.town_fight.solid
	t.check(o.tiles == solid.tiles and _box(b, lay) == _box(s, lay) and o.boxes[sid].house == solid.boxes[sid].house, "the loaded town has the same pieces (%d, %d)" % [o.tiles.size(), solid.tiles.size()])
	t.check(o._grid(o.boxes[sid]) == solid._grid(solid.boxes[sid]) and o.walls._slot.size() == solid.walls._slot.size(), "and the same ways through it")
	t.check(b.state_hash() == s.state_hash(), "the same hash%s" % _unlike(s, b))
	_steps(s, 600)
	_steps(b, 600)
	t.check(b.state_hash() == s.state_hash(), "and 20 seconds on%s" % _unlike(s, b))
	_gone(s, mine)
	_steps(s, TownFight.LEAVE_TICKS + 60)
	t.check(s.town_fight.rows.is_empty() and solid.tiles.is_empty(), "over")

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
	var hole: Array = []       # the piece of the east wall farthest from the gates with free ground on both sides
	var far := 0
	for p in lay.walls:
		if p[0] == posmod(int(q[0]) + int(q[2]) - 1, Defs.WORLD_W) and s.world.passable(p[0] + 1, p[1]) and s.world.passable(p[0] - 1, p[1]) \
				and s.world.passable(p[0] + 2, p[1]) and s.world.passable(p[0] - 2, p[1]):
			var near := 1 << 20
			for o in lay.gates:
				near = mini(near, absi(Defs.wrap_dx(int(o[0]), int(p[0]))) + absi(int(o[1]) - int(p[1])))
			if near > far:
				far = near
				hole = p
	t.check(far >= 6, "a piece of wall to break, %d tiles from a gate" % far)
	if hole.is_empty():
		return
	for sq in mine:
		s.army.set_order(sq, AD.Op.MOVE, posmod(int(hole[0]) + 6, Defs.WORLD_W), hole[1])
	_steps(s, 900)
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
	var goal: int = hole[0] - 8       # (well inside: at a goal next to the wall half of a squad stands outside it)
	while not s.world.passable(goal, hole[1]):
		goal -= 1
	for sq in mine:
		s.army.set_order(sq, AD.Op.MOVE, goal, hole[1])
		b.army.set_order(sq, AD.Op.MOVE, goal, hole[1])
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
	t.check(bad < 0 and through.size() >= 6, "they go in through the gap: %d did, %d are in the town, %d stood in a wall" % [through.size(), _inside(s, mine, q, -1), bad])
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
	_steps(a, 30)
	var b = _copy(a)
	var c = _copy(a)
	t.check(a.state_hash() == b.state_hash(), "loaded the same: %s" % _unlike(a, b))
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
	t.check(a.town_fight.fighting(w[2]) and a.state_hash() == b.state_hash() and a.state_hash() == c.state_hash(), "the same fight whoever looked first: %s, %s" % [_unlike(a, b), _unlike(a, c)])

static func _lead(s, sq: int) -> Array:
	var S2 = s.army.squads
	var u: int = S2.leader[sq] if S2.leader[sq] >= 0 else S2.members[sq][0]
	return [s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB]

## Has a shooter of `sq` shot since tick `t0`, and does he aim at a man of `foes`?
static func _shoots(s, sq: int, foes: Array, t0: int) -> bool:
	for u in s.army.squads.members[sq]:
		var f: int = s.army.target[u]
		if (s.army.flags[u] & AD.F_RANGED) != 0 and s.army.fired[u] > t0 and f >= 0 and foes.has(s.army.squad[f]):
			return true
	return false

## Enemies on the plaza bring the squads from the gates back to it; when they are gone every squad walks back to its
## post and holds it. Enemies who come near a gate are met, one who stays far off draws nobody out.
## Shooters stop where they reach a foe (combat.gd reach_of): 10 tiles on a clear day, 7 in a storm. So a squad of shooters
## has come when it stands at the plaza or shoots from there at the men on it; all others must stand at the plaza.
func test_defenders_move(t) -> void:
	var w := _walled(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var lay: Dictionary = s.civs.layout(sid)
	var c := TownFight._plaza_mid(lay)
	s.civs.life.civ[w[1]].ad = 4000000
	var far := _troops(s, 12, w[3], w[4])
	for sq in far:
		s.army.squads.stance[sq] = AD.Stance.HOLD_FIRE
	_steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight")
		return
	var r: Dictionary = s.town_fight.rows[sid]
	var gate := {}                                  # squad -> its post
	for i in r.squads.size():
		if TownFight._dist(r.posts[2 * i], r.posts[2 * i + 1], c[0], c[1]) > TownFight.MEET_TILES:
			gate[r.squads[i]] = [r.posts[2 * i], r.posts[2 * i + 1]]
	t.check(gate.size() >= 2, "squads at the gates (%d of %d)" % [gate.size(), r.squads.size()])
	_steps(s, 600)
	var off := 0
	for sq in gate:
		var at := _lead(s, sq)
		off = maxi(off, TownFight._dist(at[0], at[1], gate[sq][0], gate[sq][1]))
	t.check(off <= TownFight.SPOT_RINGS and int(r.rally) == 0, "nobody is drawn out by men far away (%d tiles off)" % off)
	var guests := _troops(s, 12, c[0], c[1])
	for sq in guests:
		s.army.squads.stance[sq] = AD.Stance.HOLD_FIRE
	var came := {}
	var t0: int = s.tick
	for i in 1800:
		s.step()
		for sq in guests:                             # (they never die here)
			for u in s.army.squads.members[sq]:
				s.army.hp[u] = s.army.hpmax[u]
		if i % 30 == 0:
			for sq in gate:
				if s.army.squads.is_live(sq) and s.army.squads.size(sq) > 0:
					var at := _lead(s, sq)
					if TownFight._dist(at[0], at[1], c[0], c[1]) <= TownFight.MEET_TILES or _shoots(s, sq, guests, t0):
						came[sq] = i
	t.check(came.size() == gate.size(), "all come back to the plaza (%s of %d)" % [came, gate.size()])
	_gone(s, guests)
	_steps(s, 2400)
	off = 0
	var still := 0
	for sq in gate:
		if s.army.squads.is_live(sq) and s.army.squads.size(sq) > 0:
			var at := _lead(s, sq)
			off = maxi(off, TownFight._dist(at[0], at[1], gate[sq][0], gate[sq][1]))
			still += int(s.army.squads.op[sq] == AD.Op.HOLD)
	t.check(off <= TownFight.POST_TILES + 1 and still == gate.size(), "back at their posts (%d tiles off, %d of %d hold)" % [off, still, gate.size()])
	var b = _copy(s)
	for i in 3:
		_steps(s, 100)
		_steps(b, 100)
	t.check(b.state_hash() == s.state_hash(), "saved: the same %s" % _unlike(s, b))
	_gone(s, far)

## A man of `sq` who fled as far as he can, his nerve at `m`, with enemies near: does he fight again within a pass?
static func _turns(s, sq: int, m: int, foes: Array) -> bool:
	var A = s.army
	var u: int = A.squads.members[sq][0]
	A.release_target(u)
	A.state[u] = AD.St.ROUT
	A.gx[u] = A.x[u]
	A.gy[u] = A.y[u]
	for i in 31:
		for q in [sq] + foes:                          # (nobody dies and nobody rallies by himself)
			if A.squads.is_live(q):
				for v in A.squads.members[q]:
					A.hp[v] = A.hpmax[v]
		A.morale[u] = m
		s.step()
		if A.state[u] != AD.St.ROUT:
			return true
	return false

## Between the walls a man who fled can run no further: with his nerve back he fights, enemies near or not.
func test_cornered(t) -> void:
	var w := _walled(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var c := TownFight._plaza_mid(s.civs.layout(sid))
	s.civs.life.civ[w[1]].ad = 4000000
	var men := _troops(s, 12, c[0], c[1])
	s.army.squads.stance[men[0]] = AD.Stance.HOLD_FIRE
	_steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid) or s.town_fight.rows[sid].squads.is_empty():
		t.check(false, "a fight")
		return
	var r: Dictionary = s.town_fight.rows[sid]
	for i in 600:                                      # (the garrison comes to the plaza)
		s.step()
		for u in s.army.squads.members[men[0]]:
			s.army.hp[u] = s.army.hpmax[u]
	t.check(not _turns(s, men[0], AD.RALLY - 200, r.squads), "his nerve is gone: he stays where he is")
	t.check(_turns(s, men[0], AD.RALLY + 1500, r.squads), "his nerve is back: he fights again")
	var u: int = s.army.squads.members[men[0]][1]
	s.army.state[u] = AD.St.ROUT
	s.army.morale[u] = AD.RALLY + 1500
	s.army.gx[u] = posmod(s.army.x[u] + 16 * AD.SUB, Defs.WORLD_W_SUB)
	s.army.stuck[u] = 0
	var rect: Array = s.civs.layout(sid).rect
	s.town_fight._turn(s, rect, men[0])
	t.check(s.army.state[u] == AD.St.ROUT, "he who can still run does")
	s.army.stuck[u] = TownFight.CORNER_TICKS
	s.town_fight._turn(s, rect, men[0])
	t.check(s.army.state[u] == AD.St.IDLE and s.army.gx[u] == s.army.x[u], "until a wall stops him")
	# out in the open nothing is new: with an enemy near he keeps away
	var x := posmod(w[3] + 40, Defs.WORLD_W)
	var out := _troops(s, 1, x, w[4])
	var enemy: int = s.army.squads.create(AD.Faction.CIV_FIRST + int(w[1]))
	var ou: int = s.army.squads.members[out[0]][0]
	s.army.spawn("guard", AD.Faction.CIV_FIRST + int(w[1]), posmod(s.army.x[ou] + 2 * AD.SUB, Defs.WORLD_W_SUB), s.army.y[ou], enemy)
	for q in [out[0], enemy]:
		s.army.squads.stance[q] = AD.Stance.HOLD_FIRE
	s.army.set_order(enemy, AD.Op.HOLD, posmod(x + 2, Defs.WORLD_W), w[4])
	t.check(not _turns(s, out[0], AD.RALLY + 1500, [enemy]), "far from the town he does not")
	_gone(s, [out[0], enemy])

## Between the houses nobody fixes on an enemy he can't see: he goes on by his order, and fights who he can see.
func test_goes_for_who_he_sees(t) -> void:
	var w := _walled(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var A = s.army
	var lay: Dictionary = s.civs.layout(sid)
	var c := TownFight._plaza_mid(lay)
	var near := _troops(s, 12, w[3], w[4])
	A.squads.stance[near[0]] = AD.Stance.HOLD_FIRE
	_steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight")
		return
	_defenders_gone(s, sid)
	# a house well away from the plaza with room at both ends
	var at: Array = []
	for h in lay.buildings:
		var wide: int = TownFight.TownSolid.CD.ROLE_SIZE[h[0]].x
		var a := posmod(int(h[1]) - 1, Defs.WORLD_W)
		var b := posmod(int(h[1]) + wide, Defs.WORLD_W)
		if h[0] == "house" and TownFight._dist(a, h[2], c[0], c[1]) > 8 and s.world.passable(a, h[2]) and s.world.passable(b, h[2]) \
				and TownFight._in_box(lay.rect, a, h[2], -1) and TownFight._in_box(lay.rect, b, h[2], -1):
			at = [a, b, int(h[2])]
			break
	t.check(not at.is_empty(), "a house to hide behind")
	if at.is_empty():
		return
	var theirs: int = A.squads.create(AD.Faction.CIV_FIRST + int(w[1]))
	A.squads.stance[theirs] = AD.Stance.HOLD_FIRE
	for kind in ["crossbowman", "guard"]:
		var hid: int = A.spawn("guard", AD.Faction.CIV_FIRST + int(w[1]), at[1] * AD.SUB + AD.SUB / 2, at[2] * AD.SUB + AD.SUB / 2, theirs)
		A.set_order(theirs, AD.Op.HOLD, at[1], at[2])
		var sq: int = _troops(s, 1, at[0], at[2], 0, kind)[0]
		var u: int = A.squads.members[sq][0]
		t.check(not A.los.line(at[0], at[2], at[1], at[2], false), "%s: the house is between them" % kind)
		A.set_order(sq, AD.Op.ENGAGE, c[0], c[1])
		_steps(s, 61)
		t.check(s.town_fight.solid.inside(A, u, sq) and not s.town_fight.solid.inside(A, A.squads.members[near[0]][0], near[0]), "%s: he is in the town, the others are not" % kind)
		var blind := 0
		var n := 0
		while n < 1500 and TownFight._dist(A.x[u] / AD.SUB, A.y[u] / AD.SUB, c[0], c[1]) > 3:
			A.morale[u] = AD.MORALE_MAX     # a man on his own soon runs for his life; this is about who he goes for
			s.step()
			n += 1
			if A.target[u] == hid and A.los.first_block(A.x[u] >> 8, A.y[u] >> 8, A.x[hid] >> 8, A.y[hid] >> 8, A.faction[u]) >= 0:
				blind += 1
		t.check(n < 1500 and blind < 60, "%s: he walks on to the plaza (%d ticks, %d of them after a man behind a house)" % [kind, n, blind])
		A.kill(hid)
		var seen: int = A.spawn("guard", AD.Faction.CIV_FIRST + int(w[1]), posmod(A.x[u] + 2 * AD.SUB, Defs.WORLD_W_SUB), A.y[u], theirs)
		A.set_order(theirs, AD.Op.HOLD, A.x[seen] / AD.SUB, A.y[seen] / AD.SUB)
		t.check(A.los.line(A.x[u] >> 8, A.y[u] >> 8, A.x[seen] >> 8, A.y[seen] >> 8, false), "%s: nothing between them now" % kind)
		t.check(A.state[u] != AD.St.ROUT, "%s: he is not running away" % kind)
		for i in 300:
			A.morale[u] = AD.MORALE_MAX
			s.step()
			if not A.is_live(seen) or A.hp[seen] < A.hpmax[seen]:
				break
		t.check(not A.is_live(seen) or A.hp[seen] < A.hpmax[seen], "%s: he fights the one he sees" % kind)
		if A.is_live(seen):
			A.kill(seen)
		_gone(s, [sq])
		theirs = A.squads.create(AD.Faction.CIV_FIRST + int(w[1]))
		A.squads.stance[theirs] = AD.Stance.HOLD_FIRE

## A defender on the run holds nothing: the plaza's time goes on. One who stands there stops it.
func test_plaza_guarded(t) -> void:
	var w := _walled(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var A = s.army
	var c := TownFight._plaza_mid(s.civs.layout(sid))
	var mine := _troops(s, 12, c[0], c[1])
	A.squads.stance[mine[0]] = AD.Stance.HOLD_FIRE
	_steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight")
		return
	_defenders_gone(s, sid)
	_steps(s, 60)
	var r: Dictionary = s.town_fight.rows[sid]
	t.check(int(r.hold) > 0, "the time runs")
	var theirs: int = A.squads.create(AD.Faction.CIV_FIRST + int(w[1]))
	var e: int = A.spawn("guard", AD.Faction.CIV_FIRST + int(w[1]), posmod(c[0] + 3, Defs.WORLD_W) * AD.SUB, c[1] * AD.SUB, theirs)
	A.squads.stance[theirs] = AD.Stance.HOLD_FIRE
	A.set_order(theirs, AD.Op.HOLD, posmod(c[0] + 3, Defs.WORLD_W), c[1])
	var was: int = r.hold
	for i in 60:
		A.state[e] = AD.St.ROUT
		A.morale[e] = 0
		s.step()
	t.check(A.is_live(e) and int(r.hold) == was + 60, "one on the run: %d, then %d" % [was, r.hold])
	A.kill(e)
	e = A.spawn("guard", AD.Faction.CIV_FIRST + int(w[1]), posmod(c[0] + 3, Defs.WORLD_W) * AD.SUB, c[1] * AD.SUB, theirs)
	was = r.hold
	for i in 60:
		A.morale[e] = AD.WAVER - 1000
		A.hp[e] = 1000000
		s.step()
	t.check(A.is_live(e) and A.state[e] != AD.St.ROUT and int(r.hold) == was + 60, "one who has lost his nerve: %d, then %d" % [was, r.hold])
	A.kill(e)
	e = A.spawn("guard", AD.Faction.CIV_FIRST + int(w[1]), posmod(c[0] + 3, Defs.WORLD_W) * AD.SUB, c[1] * AD.SUB, theirs)
	_steps(s, 30)
	t.check(A.is_live(e) and int(r.hold) == 0, "one who stands there: %d" % r.hold)

## A house falls to a squad sent against it, and only that one; everybody hears of it; it is built up again.
func test_house_falls(t) -> void:
	var w := _walled(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	_level(s, Defs.Difficulty.HARD)
	var lay: Dictionary = s.civs.layout(sid)
	var mine := _troops(s, 24, w[3], w[4])
	_steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight")
		return
	_defenders_gone(s, sid)
	var at := -1                    # the house nearest to them
	for i in lay.buildings.size():
		if lay.buildings[i][0] == "house" and s.world.blocked.has(Defs.tkey(lay.buildings[i][1], lay.buildings[i][2])):
			if at < 0 or TownFight._house_dist(lay.buildings[i], w[3], w[4]) < TownFight._house_dist(lay.buildings[at], w[3], w[4]):
				at = i
	t.check(at >= 0, "a house")
	if at < 0:
		return
	var h: Array = lay.buildings[at]
	var top := Defs.tkey(h[1], h[2])
	t.check(TownFight._aimed(lay, Vector2i(h[1], h[2])) == at and TownFight._house_dist(h, h[1] + 4, h[2]) == 2 and TownFight._house_dist(h, h[1] - 3, h[2] + 1) == 3
		and TownFight._house_dist(h, h[1] + 1, h[2] + 1) == 0, "which house is meant")
	var chill = _copy(s)
	_level(chill, Defs.Difficulty.CHILL)
	var walk = _copy(s)
	var far := func(x: int, y: int) -> int: return absi(Defs.wrap_dx(x, w[3])) + absi(y - int(w[4]))
	for nerve in [AD.WAVER - 1000, AD.MORALE_MAX]:   # one defender stands by the house, and nothing kills him
		var o = _copy(s)
		var B = o.army
		var q: int = B.squads.create(AD.Faction.CIV_FIRST + cid)
		var by := Vector2i(-1, -1)
		for dy in range(-2, 6):   # (on their side of it: he keeps them off who has them near him)
			for dx in range(-2, 6):
				var x := posmod(h[1] + dx, Defs.WORLD_W)
				if TownFight._house_dist(h, x, h[2] + dy) == 1 and o.world.passable(x, h[2] + dy) \
						and (by.x < 0 or far.call(x, h[2] + dy) < far.call(by.x, by.y)):
					by = Vector2i(x, h[2] + dy)
		var e: int = B.spawn("guard", AD.Faction.CIV_FIRST + cid, by.x * AD.SUB, by.y * AD.SUB, q)
		B.squads.stance[q] = AD.Stance.HOLD_FIRE
		B.set_order(q, AD.Op.HOLD, by.x, by.y)
		o.enqueue(Commands.army_order(o.tick, mine, "engage", h[1], h[2]))
		var k := 0
		while k < 2400 and not o.town_fight.solid.dmg.get(sid, {}).has(top):
			B.morale[e] = nerve
			B.hp[e] = 1000000
			B.x[e] = by.x * AD.SUB   # (his squad has the number of one of the dead garrison's: the town sends it about)
			B.y[e] = by.y * AD.SUB
			o.step()
			k += 1
		t.check(by.x >= 0 and B.is_live(e) and o.town_fight.solid.dmg.get(sid, {}).has(top) == (nerve < AD.WAVER),
			"a defender with nerve %d at %s by the house %s: hurt %s after %d ticks, he is at %d,%d, they %s" % [nerve, by, h, o.town_fight.solid.dmg.get(sid, {}).has(top), k,
				B.x[e] / AD.SUB, B.y[e] / AD.SUB, o.town_fight._foes(o)])
	s.enqueue(Commands.army_order(s.tick, mine, "engage", h[1], h[2]))   # (as a player does it: two squads, one order)
	chill.enqueue(Commands.army_order(s.tick, mine, "engage", h[1], h[2]))
	walk.enqueue(Commands.army_order(s.tick, mine, "move", h[1], h[2]))
	for o in [s, chill, walk]:
		o.step()
	var to := Vector2i(h[1], h[2])
	t.check(mine.size() == 2 and mine.all(func(q): return Solid._goal(s.army.squads, q) == to), "both squads go for the house itself")
	t.check(not mine.any(func(q): return Solid._goal(walk.army.squads, q) == to), "squads that only walk there stand side by side")
	t.check(not s.army.orders.one_point, "for one order only")
	var was := {}
	var b = null
	var apart := ""
	var n := 0
	while not s.town_fight.solid.fell(sid, top) and n < 4000:
		if s.tick % 30 == 29:
			for c in s.civs.civ_ids():
				was[c] = s.diplo.standing(c, 0)
		s.step()
		n += 1
		if b != null:
			b.step()
			if apart == "" and b.state_hash() != s.state_hash():
				apart = "%d ticks on: %s" % [n, _unlike(s, b)]
		elif s.town_fight.solid.dmg.has(sid):
			b = _copy(s)
			if b.state_hash() != s.state_hash():
				apart = "at once: %s" % _unlike(s, b)
	t.check(s.town_fight.solid.fell(sid, top), "it falls after %d ticks" % n)
	t.check(b != null and apart == "", "saved half down: it falls the same (%s)" % apart)
	t.check(s.world.passable(h[1], h[2]) and s.world.passable(h[1] + 2, h[2] + 1), "one can walk where it stood")
	t.check(TW._news(s, "Soldiers tore down a house in ") == 1, "everybody hears of it")
	for c in was:
		var less: int = Diplo.HOME_HIT if c == cid else Diplo.HOME_WORD
		t.check(int(s.diplo.standing(c, 0)) == maxi(-100, int(was[c]) - less), "civ %d: %d was %d" % [c, s.diplo.standing(c, 0), was[c]])
	_steps(s, 600)
	var houses := 0
	for o in lay.buildings:
		houses += int(s.town_fight.solid.dmg[sid].has(Defs.tkey(o[1], o[2])))
	t.check(houses == 1, "they do not go on to the next house by themselves (%d hurt)" % houses)
	var said := false
	for i in n + 60:
		chill.step()
		said = said or chill.events.any(func(e): return String(e).contains("Nobody's home is broken in a Chill world."))
	_steps(walk, n + 60)
	t.check(not chill.town_fight.solid.fell(sid, top) and not chill.town_fight.solid.dmg.get(sid, {}).has(top) and not chill.world.passable(h[1], h[2]), "Chill: nobody's home is broken")
	t.check(said, "and they say so")
	t.check(not walk.town_fight.solid.dmg.get(sid, {}).has(top), "soldiers who only walk by break nothing")
	_gone(s, mine)
	_steps(s, TownFight.LEAVE_TICKS + 60)
	t.check(s.town_fight.rows.is_empty() and s.town_fight.solid.fell(sid, top), "over, the house is still down")
	var left: int = s.town_fight.solid.dmg[sid][top][0]
	_steps(s, TownFight.REPAIR_TICKS)
	t.check(s.town_fight.solid.dmg.has(sid) and int(s.town_fight.solid.dmg[sid][top][0]) == left - 10000, "they work on it: %s was %d" % [s.town_fight.solid.dmg.get(sid, {}).get(top), left])
	n = 0
	while s.town_fight.solid.dmg.has(sid) and n < 100:
		s.town_fight._repair()
		n += 1
		if n == 25:
			t.check(not s.town_fight.solid.fell(sid, top), "it stands again")
	t.check(n > 25 and n < 41 and not s.town_fight.solid.dmg.has(sid), "all as new in four days (%d)" % n)

## Soldiers who still carry the goods of another town take nothing here, and the player reads why.
func test_town_falls_hands_full(t) -> void:
	var w := _siege(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	_level(s, Defs.Difficulty.HARD)
	var town: String = s.civs.sets[sid].name
	var mid := TownFight._plaza_mid(s.civs.layout(sid))
	_troops(s, 24, mid[0], mid[1])
	_steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight")
		return
	_defenders_gone(s, sid)
	var us: Array = s.town_fight._carriers(s, s.civs.layout(sid), 0)
	t.check(us.size() == 24, "%d men" % us.size())
	s.town_fight.bags.append({"pid": 0, "civ": cid, "sid": sid, "us": us, "loot": [int(Defs.Res.LOGS), 10], "got": [], "told": 0})
	var r: Dictionary = s.town_fight.rows[sid]
	var n := 0
	while int(r.hold) < 1700 and int(r.won) == 0 and n < 3000:
		s.step()
		n += 1
	var free = _copy(s)
	var bare = _copy(s)
	free.town_fight.bags.clear()
	bare.town_fight.bags.clear()
	for o in [s, free, bare]:
		n = 0
		while int(o.town_fight.rows[sid].won) == 0 and n < 300:
			if o == bare:
				o.civs.life.civ[cid].food = 0
				o.civs.life.civ[cid].goods = 0
			o.step()
			n += 1
		t.check(int(o.town_fight.rows[sid].won) == 1, "it falls (hold %d)" % o.town_fight.rows[sid].hold)
	var full := "Your soldiers still carry goods from their last fight, so they take nothing from %s." % town
	var none := "There was nothing in %s to take." % town
	t.check(TW._news(s, full) == 1 and TW._news(s, none) == 0, "hands full: told why")
	t.check(s.town_fight.bags.size() == 1 and TownFight._sum(s.town_fight.bags[0].loot) == 10, "nobody carries twice: %s" % [s.town_fight.bags])
	t.check(TW._news(free, full) == 0 and TW._news(free, none) == 0 and free.town_fight.bags.size() == 1, "with free hands they take some")
	t.check(TW._news(bare, full) == 0 and TW._news(bare, none) == 1, "an empty town still says so")

## A minute on the plaza with nobody to defend it: the town falls, the civ wants peace, and what the soldiers can carry
## goes with them. The dead leave theirs behind, those at home hand it over.
func test_town_falls(t) -> void:
	var w := _siege(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	_level(s, Defs.Difficulty.HARD)
	var town: String = s.civs.sets[sid].name
	var c = s.civs.life.civ[cid]
	var mid := TownFight._plaza_mid(s.civs.layout(sid))
	var mine := _troops(s, 24, mid[0], mid[1])
	_steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight")
		return
	var r: Dictionary = s.town_fight.rows[sid]
	t.check(int(r.men) > 0 and int(r.hold) == 0 and s.town_fight.seconds_left(sid) == -1, "with %d defenders there nobody holds the plaza" % r.men)
	_defenders_gone(s, sid)
	_steps(s, 60)
	t.check(int(r.hold) == 60 and s.town_fight.seconds_left(sid) == 59, "the minute runs: %d ticks, %d s left" % [r.hold, s.town_fight.seconds_left(sid)])
	t.check(TW._news(s, "Hold it for 60 seconds and the town falls.") == 1, "told how long")
	for sq in mine:                                                   # away and back: from the start again
		s.army.set_order(sq, AD.Op.MOVE, posmod(mid[0] + 20, Defs.WORLD_W), mid[1])
	var n := 0
	while int(r.hold) > 0 and n < 900:
		s.step()
		n += 1
	t.check(int(r.hold) == 0, "nobody on the plaza, nothing counted")
	for sq in mine:
		s.army.set_order(sq, AD.Op.MOVE, mid[0], mid[1])
	n = 0
	while int(r.hold) < 900 and n < 3000:
		s.step()
		n += 1
	t.check(int(r.hold) == 900 and TW._news(s, "Hold it for 60 seconds") == 1, "back on it, half a minute (%d), told once" % r.hold)
	var b = _copy(s)
	var chill = _copy(s)
	_level(chill, Defs.Difficulty.CHILL)
	var food := 0
	var goods := 0
	n = 0
	while int(r.won) == 0 and n < 1200:
		food = c.food
		goods = c.goods
		s.step()
		n += 1
	_steps(b, n)
	_steps(chill, n)
	t.check(int(r.won) == 1 and n > 870 and n <= 960, "it falls after the other half (%d ticks)" % n)
	if int(r.won) == 0:
		return
	t.check(b.state_hash() == s.state_hash(), "saved half way: it falls the same%s" % _unlike(s, b))
	t.check(TW._news(s, "%s has fallen." % town) == 1 and s.town_fight.seconds_left(sid) == -1, "everybody hears of it")
	var os: Array = s.diplo.papers.filter(func(d): return int(d.civ) == cid and int(d.by) == 1 and String(d.state) == "offered")   # (not the demand it had open)
	t.check(os.size() == 1 and os[0].terms.size() == 2 and int(os[0].terms[1][0]) == Diplo.TRIBUTE and int(os[0].terms[1][1]) == 1, "peace and a tribute at once: %s" % [os])
	_people(t, s, cid, "after the fall")
	t.check(s.town_fight.bags.size() == 1, "loot")
	if s.town_fight.bags.is_empty():
		return
	var bag: Dictionary = s.town_fight.bags[0]
	var sum := TownFight._sum(bag.loot)
	var pm := [0, 0]
	for i in range(0, bag.loot.size(), 2):
		pm[int(Trade.COM[bag.loot[i]])] += Trade.pm_of(bag.loot[i], bag.loot[i + 1])
	t.check(bag.us.size() == 24 and sum > 0 and sum <= 24 * Raids.CARRY_PER_UNIT, "24 men carry %d" % sum)
	t.check(food - c.food >= pm[0] and food - c.food < pm[0] + 5000 and goods - c.goods >= pm[1] and goods - c.goods < pm[1] + 5000,
		"out of the civ's stores: %d %d of %s" % [food - c.food, goods - c.goods, pm])
	var less := 0
	for o in chill.town_fight.bags:
		less += TownFight._sum(o.loot)
	t.check(int(chill.town_fight.rows[sid].won) == 1 and less <= sum, "a Chill world: %d, not %d" % [less, sum])
	t.check(TW._news(s, "It is yours when they are home.") == 1, "told what they took: %s" % [TownFight._words(bag.loot)])
	_steps(s, 1900)
	t.check(s.town_fight.fighting(sid) and int(r.hold) == 0 and s.town_fight.bags.size() == 1 and TownFight._sum(s.town_fight.bags[0].loot) == sum, "it falls once")
	# Half of them die, the rest come home.
	goods = c.goods + c.food
	_gone(s, [mine[0]])
	_steps(s, 30)
	bag = s.town_fight.bags[0]
	var kept := TownFight._sum(bag.loot)
	t.check(bag.us.size() == 12 and kept == mini(sum, 12 * Raids.CARRY_PER_UNIT), "12 men carry %d" % kept)
	t.check(kept == sum or (TW._news(s, "Your dead left %d stolen goods behind." % (sum - kept)) == 1 and c.goods + c.food > goods), "the rest is the civ's again")
	b = _copy(s)
	t.check(b.state_hash() == s.state_hash() and str(b.town_fight.bags) == str(s.town_fight.bags), "loot on its way is saved%s" % _unlike(s, b))
	# One more dies, and the next soldiers trained at home get his row: they never carried anything.
	var dead: int = bag.us[0]
	s.army.kill(dead)
	var fresh := _troops(s, s.army.free_ids.size(), s.colony.home.x, s.colony.home.y)
	t.check(s.army.is_live(dead) and s.army.faction[dead] == AD.player_faction(0), "his row is a new soldier's")
	_steps(s, 30)
	kept = mini(kept, 11 * Raids.CARRY_PER_UNIT)
	t.check(bag.us.size() == 11 and not bag.us.has(dead) and bag.got.is_empty() and TownFight._sum(bag.loot) == kept,
		"the new one brings nothing home: %d carry %d, %s" % [bag.us.size(), TownFight._sum(bag.loot), bag.got])
	_gone(s, fresh)
	var p = s.player(0)
	var col = p.colony
	p.colony = null
	s.town_fight._carry(s)
	p.colony = col
	t.check(s.town_fight.bags.size() == 1 and TownFight._sum(s.town_fight.bags[0].loot) == kept, "a player without a colony has nowhere to bring it: they keep it")
	var real: Vector2i = s.colony.home
	var room: int = s.colony.storage_free()
	s.colony.home = Vector2i(mid[0], mid[1])                          # (the way home is long)
	_steps(s, 30)
	s.colony.home = real
	var had := 0
	for o in s.town_fight.bags:
		had += TownFight._sum(o.loot)
	t.check(had < kept or room == 0, "home: %d of %d in storage, there was room for %d" % [kept - had, kept, room])
	t.check(TW._news(s, "Your soldiers are home from %s with " % town) == 1 if had == 0 else TW._news(s, "Your storage is full.") == 1, "and they say so")
	# The next soldiers find nobody there, and nothing.
	_gone(s, mine)
	_steps(s, TownFight.LEAVE_TICKS + 60)
	t.check(not s.town_fight.fighting(sid) and s.town_fight.bags.is_empty(), "over (what the dead held is gone)")
	mine = _troops(s, 12, mid[0], mid[1])
	_steps(s, 60)
	t.check(s.town_fight.fighting(sid) and int(s.town_fight.rows[sid].men) == 0 and int(s.town_fight.rows[sid].hold) == 0
		and TW._news(s, "Nobody has defended %s since it fell." % town) == 1, "nobody defends it so soon")
	_gone(s, mine)

func test_declare_war(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	s.diplo = Diplo.new()
	_level(s, Defs.Difficulty.PEACEFUL)
	_declare(s, cid)
	t.check(s.diplo.decl.is_empty() and not s.diplo.has_state() and s.events.back() == "There are no wars in a Peaceful world.", "Peaceful: no")
	_level(s, Defs.Difficulty.CHILL)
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
	t.check(CW.price_line(s, 0, cid)[0] == "No caravans: you declared war on them.", "why they don't trade: '%s'" % CW.price_line(s, 0, cid)[0])
	TD._same(t, s, c, "declared")
	c.host.queue_free()
	var q := TW._world(t)
	_level(q[0], Defs.Difficulty.PEACEFUL)
	c = TD._solo(t, q[0])
	TD._show(t, c, q[1])
	t.check(not c.find("DeclareWar").visible, "no such button in a Peaceful world")
	c.host.queue_free()

const CivLayer = preload("res://game/civ_layer.gd")
const TV = preload("res://tests/test_civs_view.gd")

## Is a wall tile drawn with this derelict sprite?
static func _wall_drawn(v, layer, tw, w: Array, what: String) -> bool:
	var sp: Dictionary = v._dsprites(tw).get(what, {})
	if sp.is_empty():
		return false
	var l: Vector2i = layer._local(tw, int(w[0]), int(w[1]))
	for d in v._standing(tw):
		if d[0] == Rect2(sp.rect) and bool(d[2]) and absf((d[1] as Rect2).get_center().x - (l.x + 0.5) * Defs.TILE_PX) < Defs.TILE_PX \
				and absf((d[1] as Rect2).end.y - (l.y + 1) * Defs.TILE_PX) < Defs.TILE_PX:
			return true
	return false

static func _out(tw) -> int:
	var n := 0
	for w in tw.walkers:
		n += int(w.spr.visible)
	return n

## The view of a fight: broken houses and walls look broken and are mended again, the people run indoors and come out
## when it is over, health bars, and the line over the plaza says what the sim says. The view changes nothing in the sim.
func scene_test_fight_seen(t) -> void:
	var w := _walled(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	_level(s, Defs.Difficulty.HARD)
	var lay: Dictionary = s.civs.layout(sid)
	var mid := TownFight._plaza_mid(lay)
	var v = TV.new()
	var m: Array = v._make(t, s)
	var layer = m[0]
	v._go(layer, mid[0], mid[1])
	layer.flush()
	var tw = layer._towns.get(sid)
	t.check(tw != null and tw.state == CivLayer.S_LIVE and tw.hurt == 0 and tw.dkey == -1, "the town stands, nothing broken")
	if tw == null or tw.state != CivLayer.S_LIVE:
		m[2].free()
		return
	var view: Vector2 = layer.get_viewport().get_visible_rect().size
	var n := 0
	while _out(tw) == 0 and n < 400:
		v._go(layer, mid[0], mid[1], 1, 0.1)
		n += 1
	var strolling := _out(tw)
	t.check(strolling > 0, "people in the streets (%d of %d)" % [strolling, tw.walkers.size()])
	t.check(layer.fight_text() == "" and not layer._fights and layer._bars == null, "no fight, no line")
	var mine := _troops(s, 24, mid[0], mid[1])
	_steps(s, 30 - s.tick % 30 + 1)
	t.check(s.town_fight.fighting(sid), "a fight")
	if not s.town_fight.fighting(sid):
		m[2].free()
		return
	_defenders_gone(s, sid)
	_steps(s, 60)
	var walls: Array = []
	for q in lay.walls:
		if String(q[2]) in ["h", "v"] and walls.size() < 2 and (walls.is_empty() or absi(Defs.wrap_dx(int(q[0]), int(walls[0][0]))) + absi(int(q[1]) - int(walls[0][1])) > 6):
			walls.append(q)
	var houses: Array = []
	for b in lay.buildings:
		if b[0] == "house" and houses.size() < 2:
			houses.append(b)
	t.check(walls.size() == 2 and houses.size() == 2, "two walls and two houses to hurt")
	if walls.size() < 2 or houses.size() < 2:
		m[2].free()
		return
	var hurt := {}
	hurt[Defs.tkey(houses[0][1], houses[0][2])] = [100, 100]
	hurt[Defs.tkey(houses[1][1], houses[1][2])] = [60, 100]
	hurt[Defs.tkey(walls[0][0], walls[0][1])] = [100, 100]
	hurt[Defs.tkey(walls[1][0], walls[1][1])] = [50, 100]
	s.town_fight.solid.dmg[sid] = hurt
	var hash0: int = s.state_hash()
	v._go(layer, mid[0], mid[1], 1, CivLayer.REFRESH_S)
	t.check(tw.fight and _out(tw) > 0, "they run home, not vanish (%d still out)" % _out(tw))
	layer.flush()
	v._go(layer, mid[0], mid[1], 200, 0.1)
	layer.flush()
	t.check(tw.walkers.size() > 0 and _out(tw) == 0, "everybody indoors (%d out)" % _out(tw))
	t.check(tw.hurt != 0 and tw.state == CivLayer.S_LIVE and tw.job == null, "built anew with what is broken")
	var draws: Array = v._standing(tw)
	t.check(v._ruin_drawn(layer, tw, draws, houses[0], int(lay.tech)) != "", "the broken house is a ruin")
	t.check(v._ruin_drawn(layer, tw, draws, houses[1], int(lay.tech)) == "", "the damaged one stands")
	t.check(_wall_drawn(v, layer, tw, walls[0], "wall/%d/rubble" % lay.wall_kind), "the broken wall is a heap")
	t.check(_wall_drawn(v, layer, tw, walls[1], "wall/%d/%sr" % [lay.wall_kind, walls[1][2]]), "the half broken one looks broken")
	var bars: Array = layer._bars.items
	t.check(bars.size() == 2 and is_equal_approx(minf(bars[0][3], bars[1][3]), 0.4) and is_equal_approx(maxf(bars[0][3], bars[1][3]), 0.5), "health bars over what still stands: %s" % [bars])
	var hb: Array = bars.filter(func(b): return b[2] > 8.0)
	var art: Dictionary = tw.art.sprites["%s/%d" % [houses[1][0], int(lay.tech)]]
	var foot_y: int = (layer._local(tw, houses[1][1], houses[1][2]).y + (CivLayer.CD.ROLE_SIZE[houses[1][0]] as Vector2i).y) * Defs.TILE_PX
	t.check(hb.size() == 1 and is_equal_approx(hb[0][1], foot_y - float(art.origin.y) - 6.0), "the house's bar is just over its roof: %s, foot %d, art %s" % [hb, foot_y, art])
	# the line, with the plaza in the middle of the screen
	m[2].position = (view * 0.5 - (layer._anchor(tw) + layer._fight_px)).round()
	v._go(layer, mid[0], mid[1], 2, CivLayer.REFRESH_S)
	var left: int = s.town_fight.seconds_left(sid)
	t.check(left == 59 and s.town_fight.holder(s, sid) == 0 and layer.fight_text() == "Ours in 59 s", "'%s', the sim says %d" % [layer.fight_text(), left])
	var box: Rect2 = layer._fight_box.get_global_rect()
	var fits := box.size.x + 8.0 < view.x          # (the window of a headless run is smaller than the line)
	t.check((absf(box.get_center().x - view.x * 0.5) <= 2.0 or (not fits and box.position.x <= 4.0)) and box.end.y <= view.y * 0.5 + 2.0, "over the plaza: %s in %s" % [box, view])
	t.check(s.state_hash() == hash0, "looking changes nothing")
	(m[2] as Node2D).visible = false
	layer._process(0.016)
	t.check(layer.fight_text() == "", "not over the map")
	(m[2] as Node2D).visible = true
	_steps(s, 300)
	v._go(layer, mid[0], mid[1], 1, CivLayer.REFRESH_S)
	left = s.town_fight.seconds_left(sid)
	t.check(left > 0 and left < 59 and layer.fight_text() == "Ours in %d s" % left, "counts down: '%s'" % layer.fight_text())
	m[2].position += Vector2(view.x, 0)
	v._go(layer, mid[0], mid[1], 1, CivLayer.REFRESH_S)
	t.check(layer.fight_text() == "", "plaza off the screen: no line")
	m[2].position -= Vector2(view.x, 0)
	for sq in mine:                                  # off the plaza: what to do is said
		s.army.set_order(sq, AD.Op.MOVE, posmod(mid[0] + 20, Defs.WORLD_W), mid[1])
	n = 0
	while int(s.town_fight.rows[sid].hold) > 0 and n < 900:
		s.step()
		n += 1
	v._go(layer, mid[0], mid[1], 1, CivLayer.REFRESH_S)
	t.check(layer.fight_text() == "Hold this plaza to take the town", "nobody on it: '%s'" % layer.fight_text())
	# mended, and the fight over
	s.town_fight.solid.dmg.erase(sid)
	_gone(s, mine)
	n = 0
	while s.town_fight.fighting(sid) and n < 3000:
		s.step()
		n += 1
	t.check(not s.town_fight.fighting(sid), "over after %d ticks" % n)
	v._go(layer, mid[0], mid[1], 2, CivLayer.REFRESH_S)
	layer.flush()
	t.check(tw.hurt == 0 and v._ruin_drawn(layer, tw, v._standing(tw), houses[0], int(lay.tech)) == "", "whole again")
	n = 0
	while _out(tw) == 0 and n < 400:
		v._go(layer, mid[0], mid[1], 1, 0.1)
		n += 1
	t.check(_out(tw) > 0 and not tw.fight, "the people come out again")
	v._go(layer, mid[0], mid[1], 2, CivLayer.REFRESH_S)
	t.check(layer.fight_text() == "" and not layer._fights and layer._bars.items.is_empty(), "nothing left of it")
	m[2].free()
