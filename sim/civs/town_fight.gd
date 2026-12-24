extends RefCounted
## Your soldiers in a civilization's real town (lane war-l4).
##
## When soldiers of a player who is at war with a civ come within TOUCH_TILES of one of its towns, a FIGHT opens there:
## the town's own share of the soldiers who are at home steps out as a garrison (real people, taken with their arms
## from the civ's life and given back or buried the same way) and holds the plaza and the gates. A minute after the
## last of those soldiers has left, or at once on peace, everybody goes home and the town is as it was.
## Soldiers of a player who is offline or under a shield open nothing and end it: they do no harm and take none.
##
## What is broken: walls by the army's own rules (town_solid.gd TownWalls), houses by the rule for a colony's buildings
## (sim.gd _rel_siege: standing men near it, no defender near them), but only the one house a squad was sent to ATTACK,
## so nobody burns a street down by standing in it. In a Chill world no house takes harm. The town builds it all up
## again in a few days. The people are indoors all the while: nobody can aim at them.
##
## The town FALLS when soldiers stand on the plaza for HOLD_TICKS with no defender near it: the garrison goes home, the
## civ offers peace and a tribute (diplo.gd capital_bare), and the soldiers of the player with the most men there load up
## what the town had, as much as they can carry. That LOOT is on its way in `bags` until each of them is home; what the
## dead carried is the civ's again. For FALLEN_TICKS nobody defends the town and there is nothing more to take.
##
## Lockstep: no dice, no floats, settlements by id. All state is saved and hashed only while there is something in it.
## Looked at every PASS_TICKS, before civ_war.gd (both make squads of the civ's faction and squad ids are used again,
## so the squads that died out must leave these rows before anybody can make a new one).

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Trade = preload("res://sim/trade.gd")
const TownSolid = preload("res://sim/civs/town_solid.gd")
const Raids = preload("res://sim/army/raids.gd")
const Relations = preload("res://sim/army/relations.gd")

const DAY := Defs.DAY_TICKS
const PASS_TICKS := 30
const TOUCH_TILES := 40         # soldiers this near the edge of the town open a fight
const WARM_TILES := 60          # ... and this much further out its plan is made ready (a cache: one town a pass)
const LEAVE_TICKS := 1800       # a minute with nobody there and it is over
const GARR_CAP := 160           # the most defenders on the map in one town
const POST_TILES := 3            # a squad this near its post holds it
const MEET_TILES := 8           # ... and goes for enemies this near, up to twice as far from the post
const SPOT_RINGS := 14          # how far round his post a defender may step out
const HOUSE_HP := {"hut": 100, "house": 200, "hall": 600, "store": 200, "work": 300, "temple": 500, "tower": 400}
const HOUSE_MOST := 6           # no house is as many tiles long
const HOUSE_WORD := {"hut": "a hut", "house": "a house", "hall": "the great hall", "store": "a storehouse",
	"work": "a workshop", "temple": "the temple", "tower": "a tower"}
const REPAIR_TICKS := 1800      # this often ...
const REPAIR_PART := 20         # ... a town puts back this part (1 / n) of what is broken: half a house a day
const HOLD_TICKS := 1800        # a minute on the plaza and the town falls
const HOLD_TILES := 2           # so far beside the plaza still counts as on it
const GUARD_TILES := 6          # ... and a defender this near its edge still defends it
const CORNER_TICKS := 90        # a man who fled and got no further for so long has a wall at his back
const FALLEN_TICKS := 2 * DAY   # so long nobody defends a town that fell

const K_INT := ["sid", "civ", "pid", "since", "near", "n", "nf", "tech", "size", "men", "out", "rally",
	"chg", "gap",                      # tick the walls last changed; heard of: 1 a gap in the wall, 2 homes are safe, 4 the plaza
	"hold", "won"]                     # how long soldiers have held the plaza; 1 = the town fell (now or a day ago)
# posts: x, y of every squad of `squads`; goals: town_solid.gd plan(); skip: tiles of the plan where something else stood
const K_ARR := ["squads", "posts", "goals", "skip"]

var rows := {}              # settlement id -> row (Dictionary of K_INT and K_ARR)
var bags: Array = []        # loot on its way: {pid, civ, sid, us (who carries), loot, got ([resource, n, ...]), told}
var fallen := {}            # settlement id -> tick it fell (forgotten after FALLEN_TICKS)
var solid = TownSolid.new() # the houses and walls that stand while a fight is on, and what is broken of them
var civs = null             # sim.civs, bound with every new world and load (never saved)

func bind(p_civs) -> void:
	civs = p_civs

# --- Read API ----------------------------------------------------------------------------------

func fighting(sid: int) -> bool:
	return rows.has(sid)

## The garrison squads of a civ as a set (civ_war.gd counts its host without them).
func squads_of(cid: int) -> Dictionary:
	var out := {}
	for sid in rows:   # (a set: the order does not matter)
		if int(rows[sid].civ) == cid:
			for sq in rows[sid].squads:
				out[int(sq)] = true
	return out

func has_state() -> bool:
	return not rows.is_empty() or not solid.dmg.is_empty() or not bags.is_empty() or not fallen.is_empty()

## Seconds until the town is taken, -1 = nobody holds its plaza.
func seconds_left(sid: int) -> int:
	if not rows.has(sid) or int(rows[sid].hold) == 0 or int(rows[sid].won) != 0:
		return -1
	return (HOLD_TICKS + PASS_TICKS - int(rows[sid].hold)) / Defs.TICK_RATE

## The player with the most soldiers on the plaza now, -1 = nobody stands there (the view's line over it).
func holder(sim, sid: int) -> int:
	return _most(sim, _on_plaza(sim, rows[sid], civs.layout(sid))) if rows.has(sid) else -1

static func _most(sim, men: Dictionary) -> int:
	var win := -1
	for pid in sim.players.size():
		if men.has(pid) and (win < 0 or men[pid].size() > men[win].size()):
			win = pid
	return win

func _sids() -> Array:
	var ks: Array = rows.keys()
	ks.sort()
	return ks

static func _dist(ax: int, ay: int, bx: int, by: int) -> int:
	return maxi(absi(Defs.wrap_dx(ax, bx)), absi(ay - by))

# --- Time --------------------------------------------------------------------------------------

func due(sim) -> bool:
	return sim.tick % PASS_TICKS == 0 and (not rows.is_empty() or not bags.is_empty()
		or (sim.diplo != null and sim.diplo.wars != 0)
		or (sim.tick % REPAIR_TICKS == 0 and not (solid.dmg.is_empty() and fallen.is_empty())))

func step(sim) -> void:
	var t: int = sim.tick
	for sid in _sids():
		_count(sim, rows[sid])
	_carry(sim)
	var foes := _foes(sim)
	for sid in _sids():
		_row_step(sim, rows[sid], foes, t)
	_look(sim, foes, t)
	if t % REPAIR_TICKS == 0:
		_repair()
		for sid in fallen.keys():
			if t - int(fallen[sid]) >= FALLEN_TICKS:
				fallen.erase(sid)
	for sid in _sids():
		solid.plan(sim, rows[sid])
	solid.index(rows, _sids())

## Every player squad with somebody on his feet as [pid, leader's tile x, y, squad], squad id order (the leader is down:
## the first who stands); soldiers of a player who is away or shielded come as pid -1 - pid.
func _foes(sim) -> Array:
	var out: Array = []
	var S = sim.army.squads
	var open := {}
	for sq in S.n:
		if not S.is_live(sq) or S.size(sq) == 0 or not AD.is_player(S.faction[sq]):
			continue
		var pid: int = AD.faction_pid(S.faction[sq])
		if not open.has(pid):
			open[pid] = CivWar._open(sim, pid)
		var ld: int = S.leader[sq]
		if ld < 0 or sim.army.state[ld] == AD.St.DOWNED:
			ld = -1
			for u in S.members[sq]:
				if sim.army.state[u] != AD.St.DOWNED:
					ld = u
					break
			if ld < 0:
				continue           # (nobody of them is on his feet)
		out.append([pid if open[pid] else -1 - pid, sim.army.x[ld] / AD.SUB, sim.army.y[ld] / AD.SUB, sq])
	return out

static func _at_war(sim, cid: int, pid: int) -> bool:
	return sim.diplo != null and sim.diplo.war(AD.player_faction(pid), AD.Faction.CIV_FIRST + cid)

## The same for the soldiers of one fight: in a town he keeps, its people fight the player who holds it (held_towns.gd).
func _foe_of(sim, r: Dictionary, pid: int) -> bool:
	var h = civs.held.get(int(r.sid))
	return (h != null and int(h.pid) == pid) or _at_war(sim, int(r.civ), pid)

## [the nearest enemy who is really there or [], someone at war with them is near but away or shielded]
func _near(sim, sid: int, foes: Array, reach: int) -> Array:
	var s: Dictionary = civs.sets[sid]
	var best: Array = []
	var bd := int(s.r) + reach + 1
	var idle := false
	for f in foes:
		var d := _dist(f[1], f[2], int(s.x), int(s.y))
		if d > int(s.r) + reach:
			continue
		var pid: int = f[0] if f[0] >= 0 else -1 - f[0]
		if not _at_war(sim, int(s.civ), pid):
			continue
		if f[0] < 0:
			idle = true
		elif d < bd:
			bd = d
			best = f
	return [best, idle]

## Towns of civs at war with somebody: open a fight where soldiers have come near.
func _look(sim, foes: Array, t: int) -> void:
	if foes.is_empty() or sim.diplo == null or sim.diplo.wars == 0:
		return
	var warmed := false
	for cid in civs.civ_ids():
		var any := false
		for f in foes:
			any = any or (f[0] >= 0 and _at_war(sim, cid, f[0]))
		if not any or not civs.life.alive(cid):
			continue
		for sid in civs.civs[cid].settlements:
			if rows.has(sid):
				continue
			var w := _near(sim, sid, foes, TOUCH_TILES + WARM_TILES)
			if w[0].is_empty():
				continue
			w = _near(sim, sid, foes, TOUCH_TILES)
			if not w[0].is_empty():
				_open(sim, sid, w[0], t)
			elif not warmed:
				warmed = true
				civs.layout(sid, t)   # (only builds a cache nobody saves: the plan is a long job for one tick)

func _raise(sim, sid: int, pid: int, lay: Dictionary, t: int) -> Dictionary:
	var r := {"sid": sid, "civ": int(civs.sets[sid].civ), "pid": pid, "since": t, "near": t, "n": int(lay.n), "nf": int(lay.nf),
		"tech": int(lay.tech), "size": int(lay.size), "men": 0, "out": 0, "rally": 0,
		"chg": t, "gap": 0, "hold": 0, "won": 0, "squads": [], "posts": [], "goals": [], "skip": []}
	_changed(r, t)
	rows[sid] = r
	_freeze(r)
	solid.raise(sim, r, lay, false)
	sim._walls_view()
	return r

## held_towns.gd: the people of a town a player keeps rise against him.
## Returns how many: with nobody able to fight there is no fight.
func open_rising(sim, sid: int, pid: int, t: int) -> int:
	var lay: Dictionary = civs.layout(sid, t)
	var r := _raise(sim, sid, pid, lay, t)
	_garrison(sim, r, lay, [pid] + _plaza_mid(lay), t)
	if int(r.men) == 0:
		_close(sim, r)
		return 0
	_tell(sim, r, "The people of %s rise! %d of them fight your soldiers." % [civs.sets[sid].name, int(r.men)])
	return int(r.men)

func _open(sim, sid: int, foe: Array, t: int) -> void:
	var cid: int = civs.sets[sid].civ
	var lay: Dictionary = civs.layout(sid, t)
	var r := _raise(sim, sid, int(foe[0]), lay, t)
	var town: String = civs.sets[sid].name
	var who := Trade.civ_name(sim, cid)
	if t - int(fallen.get(sid, -FALLEN_TICKS)) < FALLEN_TICKS:
		r.won = 1
		_tell(sim, r, "Nobody has defended %s since it fell." % town)
		return
	_garrison(sim, r, lay, foe, t)
	if int(r.men) > 0:
		_tell(sim, r, "%d soldiers of %s defend %s." % [int(r.men), who, town])
	else:
		_tell(sim, r, "Nobody is left to defend %s, a town of %s." % [town, who])

func _tell(sim, r: Dictionary, text: String) -> void:
	for p in sim.players:
		if _foe_of(sim, r, p.pid) and (not civs.held.has(int(r.sid)) or int(sim.held_towns.rows[int(r.sid)].pid) == p.pid):   # (a rising is the news of the one who holds the town)
			sim.diplo._tell(sim, int(r.civ), p.pid, text)

func _row_step(sim, r: Dictionary, foes: Array, t: int) -> void:
	if civs.held.has(int(r.sid)):
		sim.held_towns.rise_step(sim, r, foes, t)
		return
	var cid := int(r.civ)
	var war := false
	for p in sim.players:
		war = war or _at_war(sim, cid, p.pid)
	var w := _near(sim, int(r.sid), foes, TOUCH_TILES)
	if not w[0].is_empty():
		r.near = t
		r.pid = int(w[0][0])
	if not war or not civs.life.alive(cid) or (w[0].is_empty() and (w[1] or t - int(r.near) >= LEAVE_TICKS)):
		_close(sim, r)
		return
	_hold(sim, r, foes)
	_cornered(sim, r, foes)
	_siege(sim, r, foes)
	if int(r.won) == 0:
		_plaza(sim, r, t)

func _close(sim, r: Dictionary) -> void:
	_send_home(sim, r)
	solid.clear(sim, r, civs.layout(int(r.sid)))
	rows.erase(int(r.sid))
	civs.frozen.erase(int(r.sid))
	for sid in _sids():
		_changed(rows[sid], sim.tick)   # (what stands is not what it was, for them all)
	sim._walls_view()

## The town stays as it is while the fight goes on: no house more or less, no new wall (civs.gd layout()).
func _freeze(r: Dictionary) -> void:
	civs.frozen[int(r.sid)] = [int(r.n), int(r.nf), int(r.tech), int(r.size)]

# --- The walls -----------------------------------------------------------------------------------

## Something stands or fell: path caches go by the newest `chg` of all fights, so it always grows.
func _changed(r: Dictionary, t: int) -> void:
	for sid in rows:
		t = maxi(t, int(rows[sid].chg) + 1)
	r.chg = t

## sim.gd _walls_view: the army sees the walls of the towns in a fight over the colonies' own. False = no fight.
func on_walls(sim) -> bool:
	sim.army.steer = null
	if rows.is_empty():
		return false
	var since := 0
	for sid in rows:
		since = maxi(since, int(rows[sid].chg))
	solid.set_version(since)
	sim.army.steer = solid
	var own = sim.army.los.walls
	sim.army.set_walls(solid.view_over(own))
	sim.army.los.walls_free = own
	return true

## sim.gd _walls_breached, after the army's tick: wall pieces of a town fell. True = the walls changed.
func breached(sim) -> bool:
	var got: Dictionary = solid.breached(sim)
	for sid in got:
		var r: Dictionary = rows[sid]
		_changed(r, sim.tick)
		if int(r.gap) & 1 == 0:
			r.gap = int(r.gap) | 1
			_tell(sim, r, "There is a gap in the wall of %s." % civs.sets[sid].name)
	return not got.is_empty()

# --- The houses ----------------------------------------------------------------------------------

## Tiles from (x, y) to house h of a plan (0 = in it).
static func _house_dist(h: Array, x: int, y: int) -> int:
	var sz: Vector2i = TownSolid.CD.ROLE_SIZE[h[0]]
	var dx := Defs.wrap_dx(x, int(h[1]))
	var dy := y - int(h[2])
	return maxi(maxi(-dx, dx - sz.x + 1), maxi(maxi(-dy, dy - sz.y + 1), 0))

## The house a squad was sent to attack, -1 = none: its order (or where the order ended) lies in the house or right
## beside it. A house that has fallen still counts, so nobody goes on to the next one by himself.
static func _aimed(lay: Dictionary, g: Vector2i) -> int:
	var near := -1
	if g.x < 0 or not _in_box(lay.rect, g.x, g.y, 1):
		return -1
	for i in lay.buildings.size():
		if absi(g.y - int(lay.buildings[i][2])) > HOUSE_MOST:
			continue
		var d := _house_dist(lay.buildings[i], g.x, g.y)
		if d == 0:
			return i
		if d == 1 and near < 0:
			near = i
	return near

## sim.gd _apply: player `pid` sends squads to attack a house or the plaza of a town he is at war with. They all go for
## that very point: side by side, as squads stand everywhere else, none of them would be sent to the house itself.
func one_point(sim, pid: int, cmd: Dictionary) -> bool:
	if sim.diplo == null or sim.diplo.wars == 0 or sim.army.orders.validate(cmd) != "" or String(cmd.op) != "engage":
		return false
	var x := posmod(int(cmd.x), Defs.WORLD_W)
	var y := int(cmd.y)
	for cid in civs.civ_ids():
		if not _at_war(sim, cid, pid):
			continue
		for sid in civs.civs[cid].settlements:
			var s: Dictionary = civs.sets[sid]
			if _dist(x, y, int(s.x), int(s.y)) > int(s.r) + TOUCH_TILES:
				continue
			var lay: Dictionary = civs.layout(sid, sim.tick)
			if _in_box(lay.plaza, x, y) or _aimed(lay, Vector2i(x, y)) >= 0:
				return true
	return false

## Squads at the house they were sent against tear it down (the numbers of sim.gd _rel_siege, once a pass).
func _siege(sim, r: Dictionary, foes: Array) -> void:
	var army = sim.army
	var S = army.squads
	var sid := int(r.sid)
	var lay: Dictionary = civs.layout(sid)
	var reach := Raids.LOOT_REACH_TILES
	var aims := {}   # where they are sent -> which house that is (squads go together)
	for f in foes:
		var sq := int(f[3])
		if f[0] < 0 or S.op[sq] != AD.Op.ENGAGE or not _in_box(lay.rect, f[1], f[2], reach) or not _at_war(sim, int(r.civ), f[0]):
			continue
		var g := TownSolid._goal(S, sq)
		if not aims.has(g):
			aims[g] = _aimed(lay, g)
		var i: int = aims[g]
		if i < 0 or _house_dist(lay.buildings[i], f[1], f[2]) > reach or solid.fell(sid, Defs.tkey(lay.buildings[i][1], lay.buildings[i][2])):
			continue
		if _guarded(army, AD.Faction.CIV_FIRST + int(r.civ), [f[1], f[2]], reach):
			continue
		if sim.difficulty != Defs.Difficulty.HARD:
			if int(r.gap) & 2 == 0:
				r.gap = int(r.gap) | 2
				sim.event("Nobody's home is broken in a %s world. Your soldiers leave it standing." % Defs.DIFFICULTY_NAMES[sim.difficulty], f[0])
			continue
		var men := 0
		for u in S.members[sq]:
			men += int(army.state[u] != AD.St.DOWNED)
		var role: String = lay.buildings[i][0]
		if men > 0 and solid.hit_house(sim, sid, lay, i, men * Relations.BLD_DMG_PER_MAN * 1000, int(HOUSE_HP.get(role, 200)) * 1000):
			_changed(r, sim.tick)
			sim._walls_view()
			sim.diplo.home_broken(sim, int(r.civ), f[0])
			_tell(sim, r, "Soldiers tore down %s in %s." % [HOUSE_WORD.get(role, "a house"), civs.sets[sid].name])

## Towns with no fight build up again what was broken; nobody does where the people are gone.
func _repair() -> void:
	var ks: Array = solid.dmg.keys()
	ks.sort()
	for sid in ks:
		if rows.has(sid):
			continue
		if civs.held.has(sid) or civs.life.alive(int(civs.sets[sid].civ)):
			solid.mend(sid, REPAIR_PART)
		else:
			solid.dmg.erase(sid)

# --- The fall ----------------------------------------------------------------------------------

## A minute on the plaza with no defender near it, and the town is taken. One defender back, or nobody there: from the
## start again.
func _plaza(sim, r: Dictionary, t: int) -> void:
	var lay: Dictionary = civs.layout(int(r.sid))
	var men := _on_plaza(sim, r, lay)
	var z: Array = lay.plaza
	var c := _plaza_mid(lay)
	if men.is_empty() or _guarded(sim.army, AD.Faction.CIV_FIRST + int(r.civ), c, maxi(z[2], z[3]) / 2 + GUARD_TILES):
		r.hold = 0
		return
	if int(r.gap) & 4 == 0:
		r.gap = int(r.gap) | 4
		_tell(sim, r, "Soldiers stand on the plaza of %s. Hold it for %d seconds and the town falls." % [
			civs.sets[int(r.sid)].name, HOLD_TICKS / Defs.TICK_RATE])
	r.hold = int(r.hold) + PASS_TICKS
	if int(r.hold) > HOLD_TICKS:
		_fall(sim, r, lay, men, t)

## A soldier of faction f within `reach` tiles of c. One who runs for his life or has lost his nerve holds nothing (he
## never comes out again by himself: one such man behind a house would keep the town for ever).
static func _guarded(army, f: int, c: Array, reach: int) -> bool:
	var sp = army.spatial        # (the army's index of who is near: only this faction, only the cells within reach)
	if f >= 0 and f < sp.fcount.size() and sp.fcount[f] > 0:
		var x0: int = ((int(c[0]) - reach) * AD.SUB) >> sp.fshift
		var x1: int = ((int(c[0]) + reach + 1) * AD.SUB - 1) >> sp.fshift
		var y0: int = ((int(c[1]) - reach) * AD.SUB) >> sp.fshift
		var y1: int = ((int(c[1]) + reach + 1) * AD.SUB - 1) >> sp.fshift
		for cy in range(y0, y1 + 1):
			for cx in range(x0, x1 + 1):
				var u: int = sp.fhead[(f << sp.fbits) | ((cy & sp.fmask) << sp.bits) | (cx & sp.fmask)]
				while u >= 0:
					if _guards(army, u, f, c, reach):
						return true
					u = sp.fnxt[u]
	for u in army.ships.riding:  # (who rides a craft is in no cell)
		if _guards(army, u, f, c, reach):
			return true
	return false

static func _guards(army, u: int, f: int, c: Array, reach: int) -> bool:
	return army.is_live(u) and int(army.faction[u]) == f and army.state[u] != AD.St.DOWNED and army.state[u] != AD.St.ROUT \
			and not army._wavers(u) and _dist(army.x[u] / AD.SUB, army.y[u] / AD.SUB, c[0], c[1]) <= reach

## Standing soldiers on the plaza of players at war with the civ who are really there: pid -> unit rows, ascending.
func _on_plaza(sim, r: Dictionary, lay: Dictionary) -> Dictionary:
	var army = sim.army
	var out := {}
	var ok := {}
	for u in army.n:
		if not army.is_live(u) or not AD.is_player(army.faction[u]) or army.state[u] == AD.St.DOWNED or army.mover[u] != 0 \
				or not _in_box(lay.plaza, army.x[u] / AD.SUB, army.y[u] / AD.SUB, HOLD_TILES):
			continue
		var pid: int = AD.faction_pid(army.faction[u])
		if not ok.has(pid):
			ok[pid] = CivWar._open(sim, pid) and _at_war(sim, int(r.civ), pid)
		if ok[pid]:
			if not out.has(pid):
				out[pid] = []
			out[pid].append(u)
	return out

## The town falls to the player with the most soldiers on the plaza (the lower player number if they are equal).
func _fall(sim, r: Dictionary, lay: Dictionary, men: Dictionary, t: int) -> void:
	var sid := int(r.sid)
	var cid := int(r.civ)
	var win := _most(sim, men)
	r.won = 1
	r.hold = 0
	r.pid = win
	fallen[sid] = t
	_send_home(sim, r)
	var town: String = civs.sets[sid].name
	_tell(sim, r, "%s has fallen." % town)
	var us := _carriers(sim, lay, win)
	var loot := _take(sim, sid, cid, win, us.size() * Raids.CARRY_PER_UNIT)
	if us.is_empty():   # (nobody carries twice: all of them still have goods of another town)
		sim.diplo._tell(sim, cid, win, "Your soldiers still carry goods from their last fight, so they take nothing from %s." % town)
	elif loot.is_empty():
		sim.diplo._tell(sim, cid, win, "There was nothing in %s to take." % town)
	else:
		bags.append({"pid": win, "civ": cid, "sid": sid, "us": us, "loot": loot, "got": [], "told": 0})
		sim.diplo._tell(sim, cid, win, "Your soldiers take %s from %s. It is yours when they are home." % [_words(loot), town])
	sim.held_towns.on_fall(sim, sid, cid, win, not loot.is_empty(), solid.dmg.get(sid, {}).keys().filter(func(k): return solid.fell(sid, k)).size())
	sim.diplo.capital_bare(sim, cid, t)

## All soldiers of the player in the town help to carry, but nobody carries twice.
func _carriers(sim, lay: Dictionary, pid: int) -> Array:
	var army = sim.army
	var busy := {}
	for b in bags:
		for u in b.us:
			busy[int(u)] = true
	var out: Array = []
	for u in army.n:
		if army.is_live(u) and army.faction[u] == AD.player_faction(pid) and army.state[u] != AD.St.DOWNED and army.mover[u] == 0 \
				and not busy.has(u) and _in_box(lay.rect, army.x[u] / AD.SUB, army.y[u] / AD.SUB, HOLD_TILES):
			out.append(u)
	return out

## What `carry` hands can take of the town's share of the civ's food and goods ([resource, n, ...]): some of every kind
## the civ has. In a Chill world only the tenth thieves there take (raids.gd LOOT_CAP_PCT).
func _take(sim, sid: int, cid: int, pid: int, carry: int) -> Array:
	var c = civs.life.civ.get(cid)
	var trade = sim.player(pid).trade
	if c == null or carry <= 0 or trade == null:
		return []
	var pct := int(Raids.LOOT_CAP_PCT[clampi(sim.difficulty, 0, 2)])
	var all: Array = []
	var sum := 0
	for com in [Trade.FOOD, Trade.GOODS]:
		var ks := Trade.offer_kinds(int(c.tech), com)
		var pool: int = civs._share(sid, int(c.food) if com == Trade.FOOD else int(c.goods)) * pct / 100
		for k in ks:
			var n := Trade.units_of(k, pool / ks.size())
			if n > 0:
				all.append([k, n])
				sum += n
	all.sort()
	var out: Array = []
	var left := mini(sum, carry)    # what rounding down leaves over goes to the first kinds: no hand stays empty
	for a in all:
		a.append(a[1] if sum <= carry else a[1] * carry / sum)
		left -= a[2]
	for a in all:
		var n: int = a[2]
		if left > 0 and n < a[1]:
			n += 1
			left -= 1
		if n > 0:
			out.append_array([a[0], n])
			_stock(sim, pid, cid, a[0], -n)
	return out

## n units of a resource into (or out of) a civ's stores; a civ that is gone has none.
func _stock(sim, pid: int, cid: int, res: int, n: int) -> void:
	if civs.life.alive(cid):
		sim.player(pid).trade._civ_add(sim, cid, int(Trade.COM[res]), Trade.pm_of(res, n))

static func _sum(loot: Array) -> int:
	var n := 0
	for i in range(1, loot.size(), 2):
		n += int(loot[i])
	return n

## "40 wood, 30 stone and 12 other goods": the three kinds there is most of.
static func _words(loot: Array) -> String:
	var by: Array = []
	for i in range(0, loot.size(), 2):
		by.append([-int(loot[i + 1]), int(loot[i])])
	by.sort()
	var parts: Array = []
	var rest := 0
	for i in by.size():
		if i < 3 or by.size() == 4:
			parts.append("%d %s" % [-by[i][0], Defs.RES_NAMES[by[i][1]]])
		else:
			rest -= by[i][0]
	if rest > 0:
		parts.append("%d other goods" % rest)
	return parts[0] if parts.size() == 1 else ", ".join(parts.slice(0, -1)) + " and " + parts[-1]

## Loot on its way, once a pass: the dead let go of theirs (the civ gets it back), whoever is home hands over his part.
## What finds no room in storage stays with the soldiers until there is some.
## A soldier died (sim.gd, at once): the next recruit may get his row, and never carried anything. The next pass counts.
func on_dead(u: int) -> void:
	for b in bags:
		b.us.erase(u)

func _carry(sim) -> void:
	var left: Array = []
	for b in bags:
		var p = sim.player(int(b.pid))
		var us: Array = []
		var home: Array = []
		for u in b.us:
			if sim.army.is_live(u) and sim.army.faction[u] == AD.player_faction(int(b.pid)):
				us.append(u)
				if p.colony != null and Defs.tile_dist(Vector2i(sim.army.x[u] / AD.SUB, sim.army.y[u] / AD.SUB), p.colony.home) <= Defs.COLONY_RADIUS:
					home.append(u)
		b.us = us
		_drop(sim, b, us.size() * Raids.CARRY_PER_UNIT)
		if not home.is_empty():
			_unload(sim, b, p, home)
		if not b.loot.is_empty():
			left.append(b)
		elif not b.got.is_empty():
			sim.diplo._tell(sim, int(b.civ), int(b.pid), "Your soldiers are home from %s with %s." % [civs.sets[int(b.sid)].name, _words(b.got)])
		elif sim.held_towns != null:   # war-l6: all of them died on the way
			sim.held_towns.on_loot_lost(sim, int(b.sid), int(b.pid))
	bags = left

func _drop(sim, b: Dictionary, hold: int) -> void:
	var back := _sum(b.loot) - hold
	if back <= 0:
		return
	var left := back
	var keep: Array = []
	for i in range(0, b.loot.size(), 2):
		var k := mini(left, int(b.loot[i + 1]))
		left -= k
		_stock(sim, int(b.pid), int(b.civ), int(b.loot[i]), k)
		if int(b.loot[i + 1]) > k:
			keep.append_array([int(b.loot[i]), int(b.loot[i + 1]) - k])
	b.loot = keep
	sim.diplo._tell(sim, int(b.civ), int(b.pid), "Your dead left %d stolen goods behind. %s has them back." % [back, Trade.civ_name(sim, int(b.civ))])

func _unload(sim, b: Dictionary, p, home: Array) -> void:
	var all: int = b.us.size()
	var keep: Array = []
	var stuck := 0
	for i in range(0, b.loot.size(), 2):
		var r := int(b.loot[i])
		var n := int(b.loot[i + 1])
		var part := (n * home.size() + all - 1) / all
		var put: int = p.colony.deposit_goods(r, part)
		stuck += part - put
		if put > 0:
			var at := -1
			for j in range(0, b.got.size(), 2):
				if int(b.got[j]) == r:
					at = j + 1
			if at < 0:
				b.got.append_array([r, put])
			else:
				b.got[at] = int(b.got[at]) + put
		if n > put:
			keep.append_array([r, n - put])
	b.loot = keep
	if stuck == 0:
		b.us = b.us.filter(func(u): return not home.has(u))
	elif int(b.told) == 0:
		b.told = 1
		sim.diplo._tell(sim, int(b.civ), int(b.pid), "Your storage is full. Your soldiers hold on to %d goods until there is room." % stuck)

# --- The garrison ------------------------------------------------------------------------------

## The town's share of the soldiers at home steps out: squads of one kind after another, one at the plaza, the next
## ones just inside the gates, the gate nearest to the enemy first.
func _garrison(sim, r: Dictionary, lay: Dictionary, foe: Array, _t: int) -> void:
	var army = sim.army
	var cid := int(r.civ)
	var mine: bool = civs.held.has(int(r.sid))   # (its people, with what they have at hand)
	var st: Dictionary = {"tech": 0} if mine else sim.civ_war.strength_of(cid)
	var n: int = sim.held_towns.rebels_out(int(r.sid), GARR_CAP) if mine else \
		civs.life.soldiers_out(cid, mini(civs._share(int(r.sid), int(st.home)), GARR_CAP), CivWar.ARM_GOODS)
	if n <= 0:
		return
	var posts := _posts(sim, lay, foe)
	var fac := AD.Faction.CIV_FIRST + cid
	var kinds := CivWar._kinds(int(st.tech), n)
	var used := {}
	var spots: Array = []
	var sq := -1
	var here := 0
	for i in range(0, kinds.size(), 2):
		for j in int(kinds[i + 1]):
			if sq < 0 or army.squads.size(sq) >= AD.SQUAD_MAX:
				sq = army.squads.create(fac)
				var at: Array = posts[r.squads.size() % posts.size()]
				r.squads.append(sq)
				r.posts.append_array(at)
				spots = _spots(sim, lay, at, mini(AD.SQUAD_MAX, n - here), used)
			var sp: Array = spots.pop_back() if not spots.is_empty() else posts[0]
			var u: int = army.spawn(int(kinds[i]), fac, sp[0] * AD.SUB + AD.SUB / 2, sp[1] * AD.SUB + AD.SUB / 2, sq)
			if u >= 0:
				army.ammomax[u] = 0   # like raiders: at home they never run out
				here += 1
	if here < n and mine:
		sim.held_towns.rebels_back(int(r.sid), n - here)
	elif here < n:   # (no room for more unit rows)
		civs.life.soldiers_back(cid, n - here, CivWar.ARM_GOODS)
	r.men = here
	r.out = here
	for i in r.squads.size():
		army.set_order(r.squads[i], AD.Op.HOLD, r.posts[2 * i], r.posts[2 * i + 1])

## Where the squads stand: the plaza, then two tiles inside every gate, nearest to the enemy first. A town with no
## wall has one more post, half way from the plaza to its edge on the enemy's side.
func _posts(sim, lay: Dictionary, foe: Array) -> Array:
	var c := _plaza_mid(lay)
	var out: Array = [c]
	var q: Array = lay.rect
	var by: Array = []
	for i in lay.gates.size():
		var g: Array = lay.gates[i]
		var dx := 0
		var dy := 0
		if g[1] == q[1]:
			dy = 2
		elif g[1] == q[1] + q[3] - 1:
			dy = -2
		else:
			dx = 2 if Defs.wrap_dx(g[0], c[0]) < 0 else -2
		var at := [posmod(g[0] + dx, Defs.WORLD_W), g[1] + dy]
		if sim.world.passable(at[0], at[1]):
			by.append([_dist(at[0], at[1], foe[1], foe[2]), i, at])
	by.sort()
	for b in by:
		out.append(b[2])
	if by.is_empty():
		var fx := clampi(Defs.wrap_dx(foe[1], c[0]), -q[2] / 4, q[2] / 4)
		var fy := clampi(foe[2] - int(c[1]), -q[3] / 4, q[3] / 4)
		var at := [posmod(c[0] + fx, Defs.WORLD_W), c[1] + fy]
		if sim.world.passable(at[0], at[1]):
			out.append(at)
	return out

static func _plaza_mid(lay: Dictionary) -> Array:
	var z: Array = lay.plaza
	return [posmod(z[0] + z[2] / 2, Defs.WORLD_W), z[1] + z[3] / 2]

## Inside the town's box (`m` tiles more on every side).
static func _in_box(q: Array, x: int, y: int, m: int = 0) -> bool:
	var dx := posmod(x - int(q[0]) + m, Defs.WORLD_W)
	return dx < int(q[2]) + 2 * m and y >= int(q[1]) - m and y < int(q[1]) + int(q[3]) + m

## Up to n free tiles round `at` inside the walls, the nearest LAST (they are popped); `used` keeps squads apart.
func _spots(sim, lay: Dictionary, at: Array, n: int, used: Dictionary) -> Array:
	var out: Array = []
	for ring in SPOT_RINGS:
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1, 1 if absi(dy) == ring else maxi(1, 2 * ring)):
				var x := posmod(at[0] + dx, Defs.WORLD_W)
				var y: int = at[1] + dy
				if y < 0 or y >= Defs.WORLD_H or not _in_box(lay.rect, x, y, -1):
					continue
				var k := Defs.tkey(x, y)
				if used.has(k) or not sim.world.passable(x, y):
					continue
				used[k] = true
				out.append([x, y])
				if out.size() >= n:
					out.reverse()
					return out
	out.reverse()
	return out

## What every squad of the garrison does, once a pass. With an enemy at the plaza they all come to it, else each has its
## own post. Enemies who come near are met, but nobody is drawn far away; then they walk back and hold.
func _hold(sim, r: Dictionary, foes: Array) -> void:
	if r.squads.is_empty():
		return
	var S = sim.army.squads
	var lay: Dictionary = civs.layout(int(r.sid))
	var c := _plaza_mid(lay)
	var by: Array = []
	r.rally = 0
	for f in foes:
		if f[0] >= 0 and _in_box(lay.rect, f[1], f[2], MEET_TILES) and _foe_of(sim, r, f[0]):
			by.append(f)
			if _in_box(lay.plaza, f[1], f[2], 4):
				r.rally = 1
	for i in r.squads.size():
		var sq := int(r.squads[i])
		var at: Array = c if int(r.rally) != 0 else [r.posts[2 * i], r.posts[2 * i + 1]]
		var ld: int = S.leader[sq]
		if ld < 0:
			ld = S.members[sq][0]
		var x: int = sim.army.x[ld] / AD.SUB
		var y: int = sim.army.y[ld] / AD.SUB
		var go: Array = at
		var op := AD.Op.HOLD if _dist(x, y, at[0], at[1]) <= POST_TILES else AD.Op.ENGAGE
		var bd := MEET_TILES + 1
		for f in by:
			var d := _dist(f[1], f[2], x, y)
			if d < bd and _dist(f[1], f[2], at[0], at[1]) <= 2 * MEET_TILES:
				bd = d
				go = [f[1], f[2]]
				op = AD.Op.ENGAGE
		var g := TownSolid._goal(S, sq)
		if int(S.op[sq]) != op or g.x < 0 or _dist(g.x, g.y, go[0], go[1]) > (POST_TILES if bd <= MEET_TILES else 0):
			sim.army.set_order(sq, op, go[0], go[1])

## Men who fled run straight on until a wall, a corner or the end of their run stops them, and with enemies about they never
## rally (morale.gd): between the walls of a town they would stand there for good. Those who can run no further and have
## their nerve back fight again, on both sides.
func _cornered(sim, r: Dictionary, foes: Array) -> void:
	var lay: Dictionary = civs.layout(int(r.sid))
	for sq in r.squads:
		_turn(sim, lay.rect, int(sq))
	for f in foes:
		if _foe_of(sim, r, f[0] if f[0] >= 0 else -1 - f[0]):
			_turn(sim, lay.rect, int(f[3]))

func _turn(sim, rect: Array, sq: int) -> void:
	var A = sim.army
	for u in A.squads.members[sq]:
		if A.state[u] == AD.St.ROUT and A.morale[u] > AD.RALLY \
				and (A.stuck[u] >= CORNER_TICKS or (A.x[u] == A.gx[u] and A.y[u] == A.gy[u])) \
				and _in_box(rect, A.x[u] / AD.SUB, A.y[u] / AD.SUB, MEET_TILES):
			A.state[u] = AD.St.IDLE
			A.gx[u] = A.x[u]
			A.gy[u] = A.y[u]
			A.stuck[u] = 0

## Bury the dead since the last pass; squads that died out leave the row.
func _count(sim, r: Dictionary) -> void:
	var S = sim.army.squads
	var alive := 0
	var sqs: Array = []
	var ps: Array = []
	for i in r.squads.size():
		var sq := int(r.squads[i])
		if S.is_live(sq) and S.faction[sq] == AD.Faction.CIV_FIRST + int(r.civ) and S.size(sq) > 0:
			sqs.append(sq)
			ps.append_array([r.posts[2 * i], r.posts[2 * i + 1]])
			alive += S.size(sq)
	if alive < int(r.men) and not civs.held.has(int(r.sid)):   # (they left the town's people when they rose)
		civs.life.soldiers_dead(int(r.civ), int(r.men) - alive)
	r.men = alive
	r.squads = sqs
	r.posts = ps

func _send_home(sim, r: Dictionary) -> void:
	_count(sim, r)
	var sqs: Array = r.squads
	r.squads = []   # first: these are not deaths
	r.posts = []
	for sq in sqs:
		for u in sim.army.squads.members[sq].duplicate():
			sim.army.kill(u)
	if civs.held.has(int(r.sid)):
		sim.held_towns.rebels_back(int(r.sid), int(r.men))
	elif civs.life.alive(int(r.civ)):
		civs.life.soldiers_back(int(r.civ), int(r.men), CivWar.ARM_GOODS)
	else:
		civs.life.soldiers_dead(int(r.civ), int(r.men))
	r.men = 0

# --- Save and hash -----------------------------------------------------------------------------

func canonical() -> Array:
	var a: Array = ["town_fight", rows.size()]
	for sid in _sids():
		for k in K_INT:
			a.append(int(rows[sid][k]))
		for k in K_ARR:
			a.append((rows[sid][k] as Array).size())
			a.append_array(rows[sid][k])
	a.append_array(_dmg_list())
	if not bags.is_empty() or not fallen.is_empty():
		a.append(bags.size())
		for b in bags:
			a.append_array([int(b.pid), int(b.civ), int(b.sid), int(b.told)])
			for k in ["us", "loot", "got"]:
				a.append((b[k] as Array).size())
				a.append_array(b[k])
		a.append_array(_fallen_list())
	return a

func _fallen_list() -> Array:
	var ks: Array = fallen.keys()
	ks.sort()
	var out: Array = []
	for sid in ks:
		out.append_array([sid, int(fallen[sid])])
	return out

## [settlement, how many pieces, tile key, missing, whole, ...] of every town with damage, ids and keys ascending.
func _dmg_list() -> Array:
	var out: Array = []
	var ks: Array = solid.dmg.keys()
	ks.sort()
	for sid in ks:
		var at: Array = solid.dmg[sid].keys()
		at.sort()
		out.append(sid)
		out.append(at.size())
		for k in at:
			out.append(k)
			out.append_array(solid.dmg[sid][k])
	return out

func to_dict() -> Dictionary:
	var out: Array = []
	for sid in _sids():
		out.append(rows[sid].duplicate(true))
	return {"rows": out, "dmg": _dmg_list(), "bags": bags.duplicate(true), "fallen": _fallen_list()}

func from_dict(d: Dictionary, sim) -> void:
	rows = {}
	bags = []
	fallen = {}
	solid = TownSolid.new()
	for o in d.get("bags", []):
		if typeof(o) != TYPE_DICTIONARY or sim.player(int(o.get("pid", -1))) == null or not civs.sets.has(int(o.get("sid", -1))):
			continue
		var b := {"pid": int(o.pid), "civ": int(o.get("civ", 0)), "sid": int(o.sid)}
		for k in ["us", "loot", "got"]:
			b[k] = (o.get(k, []) as Array).map(func(v): return int(v))
		b["told"] = int(o.get("told", 0))
		bags.append(b)
	var fl: Array = d.get("fallen", [])
	for j in range(0, fl.size() - 1, 2):
		if civs.sets.has(int(fl[j])):
			fallen[int(fl[j])] = int(fl[j + 1])
	var l: Array = d.get("dmg", [])
	var i := 0
	while i + 1 < l.size():
		var sid := int(l[i])
		var n := int(l[i + 1])
		i += 2
		if civs.sets.has(sid) and i + 3 * n <= l.size():
			solid.dmg[sid] = {}
			for j in n:
				solid.dmg[sid][int(l[i + 3 * j])] = [int(l[i + 3 * j + 1]), maxi(1, int(l[i + 3 * j + 2]))]
		i += 3 * n
	for o in d.get("rows", []):
		if typeof(o) != TYPE_DICTIONARY:
			continue
		var r := {}
		for k in K_INT:
			r[k] = int(o.get(k, 0))
		for k in K_ARR:
			var a: Array = []
			for v in o.get(k, []):
				a.append(int(v))
			r[k] = a
		if civs.sets.has(int(r.sid)) and int(civs.sets[int(r.sid)].civ) == int(r.civ) and r.posts.size() == 2 * r.squads.size():
			rows[int(r.sid)] = r
			_freeze(r)
	for sid in _sids():
		solid.raise(sim, rows[sid], civs.layout(sid), true)
	solid.index(rows, _sids())
	if not rows.is_empty():
		sim._walls_view()
