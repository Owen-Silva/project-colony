extends RefCounted
## Soldiers who came down from orbit onto one planet, kept with that planet's Sim (sim.drops) on its own tick: who sent
## them, against whom, where they landed, and what a town would know about each of them (rank paid for, kit, the
## colonist he is), so he goes home as he came. Only for a player with no town there: with one, they join its army.
## No rows = {}. Nothing here runs per tick: land() and lift() on an order, on_dead() when a man falls. They are in the
## field, not at home: their packs run down (army.gd _sup_home), and then they eat what they robbed (eat()).
## A row's number is its place in `rows`: it goes down when a row before it is gone. Who else fights whom is
## relations.came (sim/army/relations.gd); what they rob waits in the row ("goods") for the ship.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Relations = preload("res://sim/army/relations.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Ships = preload("res://sim/space/ship.gd")

const MAX_PID := 6
const MAX_ROWS := 4096
const FAR := 30                                     # tiles from any building where soldiers may come down
const LIFT_NEAR := 8                                # tiles from the pick-up place, each way, where a ship takes them
const RINGS := 6                                    # tiles round the place the soldiers may step out on
const GUNS := 5                                     # guns that hit a fall, at most
const GUN_PCT := 10                                 # of a soldier's full health, for each
const PACK_DAY := 1000                              # of a squad's food for one day in the field (supply.gd REG "food")
const MEALS := Defs.DAY_TICKS / Defs.EAT_INTERVAL   # food a man eats a day, as a townsman does

const E_EDGE := "That is off the map."
const E_WATER := "That is water. Pick dry land."
const E_BLOCKED := "Nobody can stand there. Pick open ground."
const E_NEAR := "Too close to a house. Pick a place %d tiles away."
const E_NEAR_CIV := "Too close to a town. Pick a place %d tiles away."
const E_NOBODY := "There are no soldiers to drop."
const E_ROW := "Those soldiers are not yours or are gone."
const E_AWAY := "Your soldiers are too far away. Send them back to where they came down."
const E_FIGHT := "Your soldiers are fighting. Call them back first."
const E_SAFE := "That town is still new. Nobody can attack it yet."
const LEFT := "The ship was full: %d of the goods they took stayed behind."
const LEAVES := "The ship gets full: %d of the goods they took stay behind."

var rows: Array = []                                # {pid, foe, x, y, men: unit id -> record, goods: [[res, n]] if any}, in landing order
# record: {cls, t0, grad, kit, who, lo, down}: the first three as in colony.mil.sol, on this planet's ticks; lo = his
# squad's standing order for arms; down = the tick he landed, so his colonist grows no older here

func is_empty() -> bool:
	return rows.is_empty()

# --- Down --------------------------------------------------------------------------------------------------------------

## Why player `pid` can't drop soldiers on tile (x, y) of planet `sim` to fight player `foe` (-1 = asks about the place
## only), "" = he can. Only looks.
static func error(sim, _pid: int, x: int, y: int, foe := -1) -> String:
	if foe >= 0 and sim.relations.protected(foe, sim.tick):
		return E_SAFE
	if y < 0 or y >= Defs.WORLD_H:
		return E_EDGE
	x = posmod(x, Defs.WORLD_W)
	if int(sim.world.tile(x, y)) == Defs.Terrain.WATER:
		return E_WATER
	if not sim.world.passable(x, y):
		return E_BLOCKED
	var at := Vector2i(x, y)
	for p in sim.players:
		if p.colony != null:
			for b in p.colony.buildings:
				if p.colony.dist_to_building(at, b) < FAR:
					return E_NEAR % FAR
	if sim.civs != null:
		for id: int in sim.civs.sets:
			var s: Dictionary = sim.civs.sets[id]
			var d := FAR + int(s.r)
			var dx := Defs.wrap_dx(x, int(s.x))
			if dx * dx + (y - int(s.y)) * (y - int(s.y)) < d * d:
				return E_NEAR_CIV % FAR
	return ""

## Player `pid`'s squads (as a load holds them) step out at tile `at` to fight player `foe`. "" or why not, and then
## nothing has changed. They come down whoever is in the game: for one who left, nobody can hurt or be hurt
## (relations.came_down). `who` {name, civ, color}: for a planet that never heard of him.
static func land(sim, pid: int, foe: int, squads: Array, at: Vector2i, who := {}) -> String:
	if Manifest.soldiers_in({"squads": squads}) == 0:
		return E_NOBODY
	if at.y < 0 or at.y >= Defs.WORLD_H:
		return E_EDGE
	var p = sim.player(pid)
	if p == null:
		if pid != sim.players.size() or who.is_empty():
			return Manifest.E_PLAYER
		p = sim.add_absent(String(who.get("name", "")), String(who.get("civ", "")), int(who.get("color", 0)))
		if p == null:
			return Manifest.E_FULL
	var spot := Vector2i(posmod(at.x, Defs.WORLD_W), at.y)
	var tiles := _tiles(sim, spot, Manifest.soldiers_in({"squads": squads}))
	var hurt := _shot_at(sim, pid, foe, spot)
	if p.colony != null:                            # his own town is here: they are its soldiers, under the usual rules
		var fam := {}
		var i := 0
		var had := _squads(sim.army, pid)
		for s: Dictionary in squads:
			i = Manifest._put_squad(sim, p.colony, pid, _wounded(s, hurt), tiles, i, fam)
		_stand_guard(sim, pid, _squads(sim.army, pid).filter(func(sq: int) -> bool: return not had.has(sq)), spot)
		return ""
	var A = sim.army
	var fac: int = AD.player_faction(pid)
	var men := {}
	var fresh := []
	var k := 0
	for s0: Dictionary in squads:
		if (s0.men as Array).is_empty():
			continue
		var s := _wounded(s0, hurt)
		var sq: int = A.squads.create(fac)
		A.squads.form[sq] = int(s.form)
		A.squads.stance[sq] = int(s.stance)
		fresh.append(sq)
		for v: Dictionary in s.men:
			var q: Vector2i = tiles[k % tiles.size()]
			k += 1
			var u := Manifest.unit_in(A, v.unit, fac, q.x * AD.SUB + AD.SUB / 2, q.y * AD.SUB + AD.SUB / 2, sq)
			men[u] = {"cls": int(v.cls), "t0": int(sim.tick) - int(v.ago), "grad": -1 if int(v.left) < 0 else int(sim.tick) + int(v.left),
				"kit": (v.kit as Array).duplicate(), "who": (v.who as Dictionary).duplicate(true), "lo": (s.lo as Array).duplicate(),
				"down": int(sim.tick)}
		Manifest.packs_in(A, sq, s.food, int(sim.tick))
	sim.drops.rows.append({"pid": pid, "foe": foe, "x": spot.x, "y": spot.y, "men": men})
	sim.relations.came_down(pid, foe, sim.online(pid), sim.tick)
	sim._rel_sync()
	_stand_guard(sim, pid, fresh, spot)
	return ""

## They guard the place where they came down until their player says otherwise.
static func _stand_guard(sim, pid: int, sqs: Array, at: Vector2i) -> void:
	if not sqs.is_empty():
		sim.army.orders.apply_order(sim.army, {"op": "guard", "squads": sqs, "x": at.x, "y": at.y}, pid)

static func _squads(A, pid: int) -> Array:
	return range(A.squads.n).filter(func(sq: int) -> bool:
		return A.squads.is_live(sq) and int(A.squads.faction[sq]) == AD.player_faction(pid))

## Up to n open tiles round the place, nearest first; the place itself when there is none.
static func _tiles(sim, at: Vector2i, n: int) -> Array:
	var out := []
	for r in RINGS + 1:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r or out.size() >= n:
					continue
				var q := Vector2i(posmod(at.x + dx, Defs.WORLD_W), at.y + dy)
				if q.y >= 0 and q.y < Defs.WORLD_H and sim.world.passable(q.x, q.y):
					out.append(q)
	return out if not out.is_empty() else [at]

## How much of his full health, in percent, the foe's anti-air guns take off each man on the way down. None while either
## of the two is out of the game, or where the foe may not hurt him.
static func _shot_at(sim, pid: int, foe: int, at: Vector2i) -> int:
	if foe == pid or sim.defences == null or not sim.online(pid) or not sim.online(foe):
		return 0
	var rel = sim.relations
	if not rel.pvp_on() or rel.notice_left(sim.tick) > 0 or rel.pact_of(pid, foe) != 0 or rel.shielded(pid, sim.tick) or rel.shielded(foe, sim.tick) \
			or (sim.player(pid).colony != null and rel.protected(pid, sim.tick)):
		return 0
	return GUN_PCT * clampi(sim.defences.fall_guns(foe, at.x, at.y, sim.tick), 0, GUNS)

## The squad after `pct` of everyone's full health was shot off. The guns on the way down kill nobody.
static func _wounded(s: Dictionary, pct: int) -> Dictionary:
	if pct <= 0:
		return s
	var out := s.duplicate(true)
	for v: Dictionary in out.men:
		v.unit.hp = maxi(1, int(v.unit.hp) - int(AD.UNITS[int(v.unit.kind)].hp) * AD.MILLI * pct / 100)
	return out

# --- Up ----------------------------------------------------------------------------------------------------------------

## The soldiers of player `pid` whom a ship picks up at tile (x, y), ascending, at most `room`: his men from orbit in the
## square of LIFT_NEAR tiles round it, whichever row they came with (a circle would miss the corners of the ground they
## step out on). The one answer to who goes: up_error() and lift() ask here, and so does the order to the ship.
static func pick(sim, pid: int, x: int, y: int, room: int) -> Array:
	var out := []
	for r: Dictionary in sim.drops.rows:
		if int(r.pid) == pid:
			for u: int in _here(sim, r):
				if Defs.tile_dist(Vector2i(int(sim.army.x[u]) / AD.SUB, int(sim.army.y[u]) / AD.SUB), Vector2i(x, y)) <= LIFT_NEAR:
					out.append(u)
	out.sort()
	return out.slice(0, maxi(0, room))

## The row of player `pid` whose soldiers came down at tile (x, y), -1 = none. Two of his at one place are one to pick().
static func row_at(sim, pid: int, x: int, y: int) -> int:
	if sim != null and sim.drops != null:
		for i in sim.drops.rows.size():
			var r: Dictionary = sim.drops.rows[i]
			if int(r.pid) == pid and int(r.x) == posmod(x, Defs.WORLD_W) and int(r.y) == y:
				return i
	return -1

## Whom a ship that holds `load_` would take from the place where row `row` came down.
static func _picked(sim, pid: int, row: int, load_: Dictionary) -> Array:
	var r: Dictionary = sim.drops.rows[row]
	return pick(sim, pid, int(r.x), int(r.y), Manifest.MAX_SOLDIERS - Manifest.soldiers_in(load_))

## Why nobody can go up from where row `row` came down into a ship that holds `load_`, "" = they can. Only looks.
static func up_error(sim, pid: int, row: int, load_ := {}) -> String:
	if sim.drops == null or row < 0 or row >= sim.drops.rows.size() or int(sim.drops.rows[row].pid) != pid:
		return E_ROW
	if Manifest.soldiers_in(load_) >= Manifest.MAX_SOLDIERS:
		return Manifest.E_SOLDIERS % Manifest.MAX_SOLDIERS
	var us := _picked(sim, pid, row, load_)
	if us.is_empty():
		return E_AWAY
	return "" if us.all(func(u: int) -> bool: return _calm(sim.army, u)) else E_FIGHT

## How much of what they robbed is lost when a ship that holds `load_` takes them from where row `row` came down: what the
## last of a row can't carry aboard goes with the row. 0 when they can't go up. Only looks.
static func left_behind(sim, pid: int, row: int, load_: Dictionary) -> int:
	return _lost(sim, _picked(sim, pid, row, load_), load_) if up_error(sim, pid, row, load_) == "" else 0

static func _lost(sim, us: Array, load_: Dictionary) -> int:
	var room := maxi(0, Manifest.MAX_GOODS - Manifest.goods_in(load_))
	var out := 0
	for r: Dictionary in sim.drops.rows:
		if us.any(func(u: int) -> bool: return r.men.has(u)):
			var n := Manifest.goods_in(r)
			var on := mini(n, room)
			room -= on
			if r.men.keys().all(func(u: int) -> bool: return us.has(u)):
				out += n - on
	return out

## The soldiers who stand where row `row` came down go up into the ship's load `load_`, as many as have room: exactly
## whom pick() names. "" or why not, and then nothing has changed: a man leaves the planet only once he is aboard. The
## others stay in their rows. The knocked out are carried. What their rows robbed goes along as far as there is room; he
## is told how much is lost.
static func lift(sim, pid: int, row: int, load_: Dictionary) -> String:
	var why := up_error(sim, pid, row, load_)
	if why != "":
		return why
	var us := _picked(sim, pid, row, load_)
	var lost := _lost(sim, us, load_)
	why = Manifest.take_up(load_, _pack(sim, us))
	if why != "":
		return why
	for r: Dictionary in sim.drops.rows:
		if r.has("goods") and us.any(func(u: int) -> bool: return r.men.has(u)):
			for g: Array in r.goods:
				var n := mini(int(g[1]), Manifest.MAX_GOODS - Manifest.goods_in(load_))
				if n > 0:
					Manifest._add_goods(load_, int(g[0]), n)
					g[1] = int(g[1]) - n
			r.goods = r.goods.filter(func(g: Array) -> bool: return int(g[1]) > 0)
			if r.goods.is_empty():
				r.erase("goods")
	_leave(sim, us)
	if lost > 0:
		sim.event(LEFT % lost, pid)
	return ""

static func _calm(A, u: int) -> bool:
	return int(A.state[u]) != AD.St.FIGHT and int(A.state[u]) != AD.St.ROUT

## The row's soldiers who are on the map. Ascending.
static func _here(sim, r: Dictionary) -> Array:
	var A = sim.army
	var fac: int = AD.player_faction(int(r.pid))
	return _ids(r.men).filter(func(u: int) -> bool:
		return A.is_live(u) and int(A.faction[u]) == fac and not (r.men[u] as Dictionary).is_empty())

## Squad -> those of `us` who are in it.
static func _by_squad(A, us: Array) -> Dictionary:
	var by := {}
	for u: int in us:
		var sq := int(A.squad[u])
		if not by.has(sq):
			by[sq] = []
		by[sq].append(u)
	return by

## These soldiers as a load holds them, each squad with its men's share of the packs. Only looks: _leave() takes them
## off the planet, in the same tick, once whoever asked has them.
static func _pack(sim, us: Array) -> Array:
	var A = sim.army
	var by := _by_squad(A, us)
	var out := []
	var now := int(sim.tick)
	for sq: int in _ids(by):
		var s := {"men": [], "food": [], "lo": [], "form": 0, "stance": 0}
		for u: int in by[sq]:
			var m := _record(sim, u)
			if s.men.is_empty() and sq >= 0:
				s = Manifest.squad_out(sim, sq, m.lo)
				for f: Array in s.food:
					f[1] = _share(A, sq, int(f[1]), by[sq].size())
			var who: Dictionary = m.who.duplicate(true)
			who["age"] = int(who.get("age", 0)) + now - int(m.down)
			if who.has("baby"):
				who["baby"] = maxi(0, int(who.baby) - (now - int(m.down)))
			var unit := Manifest.unit_out(A, u)
			unit.hp = maxi(1, int(unit.hp))
			s.men.append({"cls": m.cls, "ago": now - int(m.t0), "left": -1 if int(m.grad) < 0 else maxi(0, int(m.grad) - now),
				"kit": (m.kit as Array).duplicate(), "unit": unit, "who": who})
		out.append(s)
	return out

static func _record(sim, u: int) -> Dictionary:
	for r: Dictionary in sim.drops.rows:
		if r.men.has(u):
			return r.men[u]
	return {}

## What `men` of squad sq take along of the n in its packs.
static func _share(A, sq: int, n: int, men: int) -> int:
	return n * men / int(A.squads.size(sq))

## These soldiers are gone from the planet and from their rows; the rest of a squad keeps its share of the packs.
static func _leave(sim, us: Array) -> void:
	var A = sim.army
	var by := _by_squad(A, us)
	for sq: int in _ids(by):
		if sq >= 0 and by[sq].size() < int(A.squads.size(sq)):
			var left: Array = Manifest.squad_out(sim, sq, []).food
			for f: Array in left:
				f[1] = int(f[1]) - _share(A, sq, int(f[1]), by[sq].size())
			Manifest.packs_in(A, sq, left, int(sim.tick))
	for u: int in us:
		sim.drops.on_dead(u)                        # before army.kill: he did not die
		A.kill(u)
	sim.drops.tidy(sim)
	sim._rel_sync()

# --- Who falls, what they rob ------------------------------------------------------------------------------------------

## Soldier u died: out of his row. True when he was in one (then call tidy()).
func on_dead(u: int) -> bool:
	for r: Dictionary in rows:
		if r.men.erase(u):
			return true
	return false

## Rows with nobody left go, and with the last row of a pair its war (relations.came), unless his ships still attack from orbit.
func tidy(sim) -> void:
	for i in range(rows.size() - 1, -1, -1):
		var r: Dictionary = rows[i]
		if not r.men.is_empty():
			continue
		rows.remove_at(i)
		if sim.relations != null and not rows.any(func(q: Dictionary) -> bool: return q.pid == r.pid and q.foe == r.foe) \
				and (sim.sky == null or not sim.sky.strikes(int(sim.sky_id), int(r.pid), int(r.foe))):
			sim.relations.came_gone(int(r.pid), int(r.foe))

## Where these soldiers (a squad's) put what they rob, null = they did not come from orbit.
func bag(us) -> Bag:
	for r: Dictionary in rows:
		for u in us:
			if r.men.has(int(u)):
				return Bag.new(r)
	return null

## The same for soldiers of pid who came down against `foe` (his town fell to them): the first of them with room.
func bag_against(pid: int, foe: int) -> Bag:
	for r: Dictionary in rows:
		if int(r.pid) == pid and int(r.foe) == foe and Manifest.goods_in(r) < Manifest.MAX_GOODS:
			return Bag.new(r)
	return null

## The men of row r eat what they robbed once their packs are a day short: whole goods only, never more than the packs hold.
static func eat(sim, r: Dictionary) -> void:
	if not r.has("goods"):
		return
	var A = sim.army
	var now := int(sim.tick)
	var by := {}
	for u: int in _ids(r.men):
		if A.is_live(u) and int(A.squad[u]) >= 0:
			by[int(A.squad[u])] = true
	for sq: int in _ids(by):
		var top: int = A.supply.cap_of(sq, "food")
		var has: int = A.supply.amount(sq, "food", now)
		if top - has < PACK_DAY:
			continue
		var day: int = maxi(1, int(A.squads.size(sq))) * MEALS
		for res: int in Defs.FOOD_EAT_ORDER:
			var worth: int = int(Defs.MEAL_VALUE[res]) * PACK_DAY
			for g: Array in r.goods:
				if int(g[0]) == res:
					var n := mini(int(g[1]), (top - has) * day / worth)
					g[1] = int(g[1]) - n
					has += n * worth / day
		r.goods = r.goods.filter(func(g: Array) -> bool: return int(g[1]) > 0)
		Manifest.packs_in(A, sq, [["food", has, top]], now)
	if r.goods.is_empty():
		r.erase("goods")

## A row's robbed goods, filled like a town's store.
class Bag extends RefCounted:
	var r: Dictionary

	func _init(row: Dictionary) -> void:
		r = row

	func room() -> int:
		return maxi(0, Manifest.MAX_GOODS - Manifest.goods_in(r))

	func deposit_goods(res: int, n: int) -> int:
		n = mini(n, room())
		if n > 0:
			Manifest._add_goods(r, res, n)
		return maxi(0, n)

# --- Left behind -------------------------------------------------------------------------------------------------------

## The rows whose player has been out of the game for the length of a neighbour's shield (5 minutes): their soldiers go
## home (send_home). Highest first, so that sending one home moves no other.
static func overdue(sim) -> Array:
	var out := []
	for i in range(sim.drops.rows.size() - 1, -1, -1):
		var r: Dictionary = sim.drops.rows[i]
		if sim.online(int(r.pid)):
			continue
		var since := 0
		for u: int in _ids(r.men):
			since = maxi(since, int(r.men[u].get("down", 0)))
		if sim.relations.came_any(int(r.pid)):
			since = maxi(since, int(sim.relations.cols[int(r.pid) * Relations.K_N + Relations.K_OFF_SINCE]))
		if int(sim.tick) >= since + Relations.OFFLINE_GRACE_TICKS:
			out.append(i)
	return out

## Whether soldiers from orbit keep planet `id` awake (rest.gd): there are some on the map whose player is in the game, or
## who can go home. That always ends: they fall, a ship takes them, or day() sends them home, at the latest at the day
## change after a day without a ship of his, or after five minutes without him. Only somebody with no town anywhere can't
## be sent home: his soldiers sleep with the planet while he is out of the game, and it wakes when he is back.
static func keep_awake(u, id: int) -> bool:
	var sim = u.bodies[id]
	return sim.drops != null and sim.drops.rows.any(func(r: Dictionary) -> bool:
		return not _here(sim, r).is_empty() and (u.online(int(r.pid)) or home_of(u, int(r.pid), id) >= 0))

## `pids` and the players whose soldiers from orbit are on this planet, ascending: whom it wakes for (rest.gd).
static func wake_for(sim, pids: Array) -> Array:
	var out := pids.duplicate()
	if sim.drops != null:
		for r: Dictionary in sim.drops.rows:
			if not out.has(int(r.pid)) and not _here(sim, r).is_empty():
				out.append(int(r.pid))
	out.sort()
	return out

## The planet of player pid's town nearest to planet `from`, asleep or awake, -1 = he has none.
static func home_of(u, pid: int, from: int) -> int:
	var best: int = Manifest.nearest_home(u.gal(), u.bodies, pid, from)
	for id: int in u.planets_of(pid):
		if u.naps.has(id) and not u.naps[id].has("bad") and u.population(pid, id) > 0 \
				and (best < 0 or (best != from and u.trip_ticks(from, id) < u.trip_ticks(from, best))):
			best = id
	return best

## At each day change of the galaxy (universe.gd _step, after Orbit.tick), for the planets awake: the men eat what they
## robbed, and who is left behind goes home; the planet of his nearest town wakes for them. One who has no town anywhere
## stays where he is.
static func day(u) -> void:
	if int(u.tick) % Defs.DAY_TICKS != 0:
		return
	for id: int in u.ids.duplicate():
		var sim = u.bodies[id]
		if sim.drops == null or sim.drops.is_empty():
			continue
		for r: Dictionary in sim.drops.rows:
			eat(sim, r)
		var late := overdue(sim)
		for i in range(sim.drops.rows.size() - 1, -1, -1):
			if late.has(i) or stranded(u, id, i):
				var to := home_of(u, int(sim.drops.rows[i].pid), id)
				if u.naps.has(to):
					u.open_body(to)
				send_home(u.gal(), u.bodies, id, i)

## Row `row` on planet `id` has had no way off for a game day: they came down a day ago or more, their player's attack and
## the day of rest after it are over (orbit.gd rows), and none of his transports is over the planet or on its way there.
static func stranded(u, id: int, row: int) -> bool:
	var sim = u.bodies[id]
	var r: Dictionary = sim.drops.rows[row]
	for m: Dictionary in r.men.values():
		if int(sim.tick) - int(m.get("down", 0)) < Defs.DAY_TICKS:
			return false
	for f: Dictionary in u.orbit.rows:
		if int(f.body) == id and int(f.by) == int(r.pid) and int(f.foe) == int(r.foe) \
				and (int(f.warn) > 0 or maxi(int(f.end), int(f.rest)) > int(u.tick)):
			return false
	for s: Dictionary in u.fleet.rows:
		if int(s.pid) == int(r.pid) and int(s.kind) == Ships.Kind.TRANSPORT and int(s.to) == id \
				and (int(s.ph) == Ships.Ph.ORBIT or int(s.ph) == Ships.Ph.WAY):
			return false
	return true

## Everyone of row `row` on planet `id` is back in his player's nearest town, without what they robbed. "" or why not:
## then they are still where they were. sims: {body id: Sim}.
static func send_home(gal, sims: Dictionary, id: int, row: int) -> String:
	var sim = sims[id]
	if row < 0 or row >= sim.drops.rows.size():
		return E_ROW
	var r: Dictionary = sim.drops.rows[row]
	var pid := int(r.pid)
	var to: int = Manifest.nearest_home(gal, sims, pid, id)
	if to < 0:
		return Manifest.E_NO_TOWN
	var us := _here(sim, r)
	if us.is_empty():
		return E_ROW
	var there = sims[to]
	var home: Vector2i = there.player(pid).colony.home
	var why: String = Manifest.put(there, pid, {"squads": _pack(sim, us)}, home, {}, Manifest.SURE | Manifest.ROOM | Manifest.QUIET)
	if why == "":
		r.erase("goods")
		_leave(sim, us)
		there.event("Your soldiers are back home.", pid)
	return why

# --- Save / hash -------------------------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	if is_empty():
		return {}
	var out := []
	for r: Dictionary in rows:
		var men := []
		for id: int in _ids(r.men):
			men.append([id, r.men[id].duplicate(true)])
		var e := {"pid": r.pid, "foe": r.foe, "x": r.x, "y": r.y, "men": men}
		if r.has("goods"):
			e["goods"] = r.goods.duplicate(true)
		out.append(e)
	return {"rows": out}

func from_dict(d: Dictionary) -> void:
	rows = []
	for e: Dictionary in d.get("rows", []):
		var men := {}
		for m: Array in e.men:
			men[int(m[0])] = _ints(m[1])
		var r := {"pid": int(e.pid), "foe": int(e.foe), "x": int(e.x), "y": int(e.y), "men": men}
		if e.has("goods"):
			r["goods"] = _ints(e.goods)
		rows.append(r)

const RECORD := ["cls", "t0", "grad", "kit", "who", "lo", "down"]

## Everything a row holds, for the hash: the men ascending, each with his whole record in the order of RECORD, because all
## of it decides something later (when they go home, how long they still train, who arrives).
func canonical() -> Array:
	return rows.map(func(r: Dictionary) -> Array:
		var a := [r.pid, r.foe, r.x, r.y, _ids(r.men).map(func(u: int) -> Array:
			return [u] + RECORD.map(func(k: String): return _flat(r.men[u].get(k))))]
		if r.has("goods"):
			a.append(r.goods)
		return a)

static func _ids(men: Dictionary) -> Array:
	var ids := men.keys()
	ids.sort()
	return ids

## The same value whatever order its keys came in, and the same before and after a save.
static func _flat(v):
	if v is Dictionary:
		var d := {}
		for k in v:
			d[str(k)] = v[k]
		return _ids(d).map(func(k: String) -> Array: return [k, _flat(d[k])])
	if typeof(v) >= TYPE_PACKED_BYTE_ARRAY:
		v = Array(v)
	if v is Array:
		return v.map(func(e): return _flat(e))
	return str(v) if v is StringName else _ints(v)

## A copy with the whole numbers JSON turned into floats back as ints.
static func _ints(v):
	if v is Dictionary:
		var d := {}
		for k in v:
			d[k] = _ints(v[k])
		return d
	if v is Array:
		return v.map(func(e): return _ints(e))
	return int(v) if typeof(v) == TYPE_FLOAT and _whole(v) else v

## What is wrong with the "drops" part of a planet's save, "" = fine.
static func problem(d) -> String:
	const BAD := "bad landed soldiers in the save"
	if typeof(d) != TYPE_DICTIONARY or typeof(d.get("rows", [])) != TYPE_ARRAY or d.get("rows", []).size() > MAX_ROWS:
		return BAD
	var seen := {}                                  # a soldier is in one row only
	for r in d.get("rows", []):
		if typeof(r) != TYPE_DICTIONARY or not ["pid", "foe", "x", "y"].all(func(k): return _whole(r.get(k))) \
				or r.pid < 0 or r.pid >= MAX_PID or r.foe < 0 or r.foe >= MAX_PID or int(r.pid) == int(r.foe) \
				or typeof(r.get("men")) != TYPE_ARRAY or not _goods_ok(r.get("goods", [])):
			return BAD
		var last := -1                              # (unit ids start at 0)
		for m in r.men:
			if typeof(m) != TYPE_ARRAY or m.size() != 2 or not _whole(m[0]) or m[0] <= last or seen.has(int(m[0])) \
					or typeof(m[1]) != TYPE_DICTIONARY or not _record_ok(m[1]):
				return BAD
			last = int(m[0])
			seen[last] = true
	return ""

static func _record_ok(m: Dictionary) -> bool:
	return m.is_empty() or (["cls", "t0", "grad", "down"].all(func(k): return _whole(m.get(k))) \
		and m.get("kit") is Array and m.get("lo") is Array and m.get("who") is Dictionary)

static func _goods_ok(v) -> bool:
	if not v is Array:
		return false
	var sum := 0
	for g in v:
		if not g is Array or g.size() != 2 or not _whole(g[0]) or not _whole(g[1]) or g[0] < 0 or g[0] >= Defs.RES_COUNT or g[1] < 1:
			return false
		sum += int(g[1])
	return sum <= Manifest.MAX_GOODS

static func _whole(v) -> bool:
	return typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and absf(v) < 9000000000000000 and v == int(v))
