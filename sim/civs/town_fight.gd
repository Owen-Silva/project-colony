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
## Lockstep: no dice, no floats, settlements by id. `rows` is saved and hashed only while there is something in it.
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
const SPOT_RINGS := 14          # how far round his post a defender may step out
const HOUSE_HP := {"hut": 100, "house": 200, "hall": 600, "store": 200, "work": 300, "temple": 500, "tower": 400}
const HOUSE_WORD := {"hut": "a hut", "house": "a house", "hall": "the great hall", "store": "a storehouse",
	"work": "a workshop", "temple": "the temple", "tower": "a tower"}
const REPAIR_TICKS := 1800      # this often ...
const REPAIR_PART := 20         # ... a town puts back this part (1 / n) of what is broken: half a house a day

const K_INT := ["sid", "civ", "pid", "since", "near", "n", "nf", "tech", "size", "men", "out", "rally",
	"chg", "gap"]                      # tick the walls last changed; heard of: 1 a gap in the wall, 2 homes are safe
const K_ARR := ["squads", "posts", "goals"]   # posts: x, y of every squad of `squads`; goals: town_solid.gd plan()

var rows := {}              # settlement id -> row (Dictionary of K_INT and K_ARR)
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
	return not rows.is_empty() or not solid.dmg.is_empty()

func _sids() -> Array:
	var ks: Array = rows.keys()
	ks.sort()
	return ks

static func _dist(ax: int, ay: int, bx: int, by: int) -> int:
	return maxi(absi(Defs.wrap_dx(ax, bx)), absi(ay - by))

# --- Time --------------------------------------------------------------------------------------

func due(sim) -> bool:
	return sim.tick % PASS_TICKS == 0 and (not rows.is_empty() or (sim.diplo != null and sim.diplo.wars != 0)
		or (sim.tick % REPAIR_TICKS == 0 and not solid.dmg.is_empty()))

func step(sim) -> void:
	var t: int = sim.tick
	for sid in _sids():
		_count(sim, rows[sid])
	var foes := _foes(sim)
	for sid in _sids():
		_row_step(sim, rows[sid], foes, t)
	_look(sim, foes, t)
	if t % REPAIR_TICKS == 0:
		_repair()
	for sid in _sids():
		solid.plan(sim, rows[sid])
	solid.index(rows, _sids())

## Every live player squad as [pid, leader's tile x, y, squad], squad id order; soldiers of a player who is away or
## shielded come as pid -1 - pid.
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
		if ld < 0:
			ld = S.members[sq][0]
		out.append([pid if open[pid] else -1 - pid, sim.army.x[ld] / AD.SUB, sim.army.y[ld] / AD.SUB, sq])
	return out

static func _at_war(sim, cid: int, pid: int) -> bool:
	return sim.diplo != null and sim.diplo.war(AD.player_faction(pid), AD.Faction.CIV_FIRST + cid)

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

func _open(sim, sid: int, foe: Array, t: int) -> void:
	var cid: int = civs.sets[sid].civ
	var lay: Dictionary = civs.layout(sid, t)
	var r := {"sid": sid, "civ": cid, "pid": int(foe[0]), "since": t, "near": t, "n": int(lay.n), "nf": int(lay.nf),
		"tech": int(lay.tech), "size": int(lay.size), "men": 0, "out": 0, "rally": 0,
		"chg": t, "gap": 0, "squads": [], "posts": [], "goals": []}
	_changed(r, t)
	rows[sid] = r
	_freeze(r)
	solid.raise(sim, r, lay, false)
	sim._walls_view()
	_garrison(sim, r, lay, foe, t)
	var town: String = civs.sets[sid].name
	var who := Trade.civ_name(sim, cid)
	if int(r.men) > 0:
		_tell(sim, r, "%d soldiers of %s defend %s." % [int(r.men), who, town])
	else:
		_tell(sim, r, "Nobody is left to defend %s, a town of %s." % [town, who])

func _tell(sim, r: Dictionary, text: String) -> void:
	for p in sim.players:
		if _at_war(sim, int(r.civ), p.pid):
			sim.diplo._tell(sim, int(r.civ), p.pid, text)

func _row_step(sim, r: Dictionary, foes: Array, t: int) -> void:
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
	_siege(sim, r, foes)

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
	sim.army.set_walls(solid.view_over(sim.army.los.walls))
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
		var d := _house_dist(lay.buildings[i], g.x, g.y)
		if d == 0:
			return i
		if d == 1 and near < 0:
			near = i
	return near

## Squads at the house they were sent against tear it down (the numbers of sim.gd _rel_siege, once a pass).
func _siege(sim, r: Dictionary, foes: Array) -> void:
	var army = sim.army
	var S = army.squads
	var sid := int(r.sid)
	var lay: Dictionary = civs.layout(sid)
	var reach := Raids.LOOT_REACH_TILES
	for f in foes:
		var sq := int(f[3])
		if f[0] < 0 or S.op[sq] != AD.Op.ENGAGE or not _in_box(lay.rect, f[1], f[2], reach) or not _at_war(sim, int(r.civ), f[0]):
			continue
		var i := _aimed(lay, TownSolid._goal(S, sq))
		if i < 0 or _house_dist(lay.buildings[i], f[1], f[2]) > reach or solid.fell(sid, Defs.tkey(lay.buildings[i][1], lay.buildings[i][2])):
			continue
		if sim._rel_guarded(AD.Faction.CIV_FIRST + int(r.civ), Vector2i(f[1], f[2]), reach):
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
		if civs.life.alive(int(civs.sets[sid].civ)):
			solid.mend(sid, REPAIR_PART)
		else:
			solid.dmg.erase(sid)

# --- The garrison ------------------------------------------------------------------------------

## The town's share of the soldiers at home steps out: squads of one kind after another, one at the plaza, the next
## ones just inside the gates, the gate nearest to the enemy first.
func _garrison(sim, r: Dictionary, lay: Dictionary, foe: Array, _t: int) -> void:
	var army = sim.army
	var cid := int(r.civ)
	var st: Dictionary = sim.civ_war.strength_of(cid)
	var n: int = civs.life.soldiers_out(cid, mini(civs._share(int(r.sid), int(st.home)), GARR_CAP), CivWar.ARM_GOODS)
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
	if here < n:   # (no room for more unit rows)
		civs.life.soldiers_back(cid, n - here, CivWar.ARM_GOODS)
	r.men = here
	r.out = here
	_order(sim, r)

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

func _order(sim, r: Dictionary) -> void:
	var lay: Dictionary = civs.layout(int(r.sid))
	var c := _plaza_mid(lay)
	for i in r.squads.size():
		if int(r.rally) != 0:
			sim.army.set_order(r.squads[i], AD.Op.HOLD, c[0], c[1])
		else:
			sim.army.set_order(r.squads[i], AD.Op.HOLD, r.posts[2 * i], r.posts[2 * i + 1])

## With an enemy at the plaza the squads at the gates come back to it; when he is gone they take their posts again.
func _hold(sim, r: Dictionary, foes: Array) -> void:
	if r.squads.is_empty():
		return
	var z: Array = civs.layout(int(r.sid)).plaza
	var in_it := 0
	for f in foes:
		if f[0] >= 0 and _in_box(z, f[1], f[2], 4) and _at_war(sim, int(r.civ), f[0]):
			in_it = 1
	if in_it != int(r.rally):
		r.rally = in_it
		_order(sim, r)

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
	if alive < int(r.men):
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
	if civs.life.alive(int(r.civ)):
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
	return a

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
	return {"rows": out, "dmg": _dmg_list()}

func from_dict(d: Dictionary, sim) -> void:
	rows = {}
	solid = TownSolid.new()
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
