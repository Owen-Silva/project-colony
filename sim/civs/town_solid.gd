extends RefCounted
## The solid side of a civilization's town while soldiers fight in it (lane war-l4; only town_fight.gd uses this).
##
## In peace a town is a picture: everybody walks through its houses. While a fight is on, its houses and walls stand in
## world.blocked and its wall pieces also in a Walls layer the army sees (so the ordinary siege rules work on them);
## gates are the gaps the plan leaves. After the fight everything is taken out again. All of it is rebuilt from the
## frozen plan and the damage, so none of it is saved.
##
## Soldiers walk straight at their goal and only slide along what is in the way. Inside a solid town that would leave
## them at the first wall, so `guide` gives a marching soldier the next few tiles of the shortest way round houses and
## through gates: one distance map a goal, built when it is first asked for, from the ground and the town alone.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const Colony = preload("res://sim/colony.gd")

const TOWN_BLOCK := -2          # world.blocked value of a town's house or wall (buildings are > 0, colony walls -1)
const MARGIN := 6               # the way is found this far outside the walls too
const COMING := 8               # squads this near the box get their map ready
const SHARE := 3                # orders this near each other use one distance map
const NEW_GOALS := 2            # new distance maps a look (each is a flood of the whole town)
const MAX_GOALS := 16
const AHEAD := 4                # steps down the map a soldier is sent at a time
const NEAR := 8                 # this close to the goal he takes his own place in the formation if the way is clear
const SHUT := 1 << 20           # a cell nobody can stand on
const OPEN := -1                # a cell not reached (yet)
const NAV := 1 << 28            # town walls' share of nav_version (never a number a colony's walls reach)
const WALL_KINDS := ["", "palisade", "palisade", "stone_wall", "stone_wall"]   # by CivGen's wall_kind
const PUSH_RINGS := 16

## A town's wall pieces. Every hit is also written down in the town's damage, which outlives the fight.
class TownWalls extends "res://sim/army/walls.gd":
	var solid: WeakRef = null
	func damage(tx: int, ty: int, milli: int) -> bool:
		var had := hp_at(tx, ty)
		var most := hpmax_at(tx, ty)
		var gone := super.damage(tx, ty, milli)
		var o = solid.get_ref() if solid != null else null
		if had > 0 and milli > 0 and o != null:
			o.hurt(ty * Defs.WORLD_W + posmod(tx, Defs.WORLD_W), mini(had, milli), most, gone)
		return gone
	func damage_by(tx: int, ty: int, milli: int, attacker_fac: int) -> bool:
		if piece_at(tx, ty) < 0 or owner_at(tx, ty) == attacker_fac:
			return false          # nobody tears down his own town
		return damage(tx, ty, milli)

## What the army sees while a town is solid and some colony has walls too: the town's pieces over the colonies'.
class View:
	var town
	var base
	func _init(t, b) -> void:
		town = t
		base = b
	var nav_version: int:
		get:
			return town.nav_version + (int(base.nav_version) if "nav_version" in base else 0)
	func _at(tx: int, ty: int):
		return town if town.piece_at(tx, ty) >= 0 else base
	func piece_at(tx: int, ty: int) -> int:
		return _at(tx, ty).piece_at(tx, ty)
	func passable(tx: int, ty: int, fac: int, hos: PackedByteArray = PackedByteArray()) -> bool:
		return _at(tx, ty).passable(tx, ty, fac, hos)
	func blocks_move(tx: int, ty: int, fac: int) -> bool:
		return _at(tx, ty).blocks_move(tx, ty, fac)
	func blocks_los(tx: int, ty: int) -> bool:
		return _at(tx, ty).blocks_los(tx, ty)
	func cover_at(tx: int, ty: int) -> int:
		return _at(tx, ty).cover_at(tx, ty)
	func elev_at(tx: int, ty: int) -> int:
		return _at(tx, ty).elev_at(tx, ty)
	func armour_at(tx: int, ty: int) -> int:
		return _at(tx, ty).armour_at(tx, ty)
	func hpmax_at(tx: int, ty: int) -> int:
		return _at(tx, ty).hpmax_at(tx, ty)
	func hp_at(tx: int, ty: int) -> int:
		return _at(tx, ty).hp_at(tx, ty)
	func kind_at(tx: int, ty: int) -> int:
		return _at(tx, ty).kind_at(tx, ty)
	func pid_at(tx: int, ty: int) -> int:
		return _at(tx, ty).pid_at(tx, ty)
	func owner_at(tx: int, ty: int) -> int:
		return _at(tx, ty).owner_at(tx, ty)
	func damage(tx: int, ty: int, milli: int) -> bool:
		return _at(tx, ty).damage(tx, ty, milli)
	func damage_by(tx: int, ty: int, milli: int, attacker_fac: int) -> bool:
		return _at(tx, ty).damage_by(tx, ty, milli, attacker_fac)
	func layers() -> Array:
		var out: Array = [town]
		out.append_array([base] if base is Walls else base.layers())
		return out
	func layers_version() -> int:
		return town.nav_version * 4096 + (int(base.nav_version) if base is Walls else int(base.layers_version()))

var walls = null            # TownWalls of every solid town, null = none is solid
var tiles := {}             # tile key -> settlement id: what stands in world.blocked for a town
var boxes := {}             # settlement id -> {x0, y0, w, h, keys, house, grid, ver, maps}
var by_sq := {}             # squad -> [settlement id, goal tile key]: the squads that are shown the way
var dmg := {}               # settlement id -> {tile key: [missing milli hp, the piece's whole milli hp]} (saved by town_fight.gd)
var _world = null

# --- Up and down -------------------------------------------------------------------------------

## The town's houses and walls stand up. `quiet` after a load: nobody is moved, no news for the path caches.
func raise(sim, r: Dictionary, lay: Dictionary, quiet: bool) -> void:
	_world = sim.world
	var sid := int(r.sid)
	if walls == null:
		walls = TownWalls.new()
		walls.solid = weakref(self)
	var q: Array = lay.rect
	var b := {"x0": int(q[0]) - MARGIN, "y0": int(q[1]) - MARGIN, "w": int(q[2]) + 2 * MARGIN, "h": int(q[3]) + 2 * MARGIN,
		"keys": [], "house": {}, "grid": PackedInt32Array(), "ver": Vector2i(-1, -1), "maps": {}}
	boxes[sid] = b
	var hurt_here: Dictionary = dmg.get(sid, {})
	for i in lay.buildings.size():
		var h: Array = lay.buildings[i]
		var top := Defs.tkey(h[1], h[2])
		if _down(hurt_here, top):
			continue
		var sz: Vector2i = CD.ROLE_SIZE[h[0]]
		for dy in sz.y:
			for dx in sz.x:
				if _stand(r, b, int(h[1]) + dx, int(h[2]) + dy, quiet):
					b.house[Defs.tkey(int(h[1]) + dx, int(h[2]) + dy)] = i
	var kind: String = WALL_KINDS[clampi(int(lay.wall_kind), 0, 4)]
	if kind != "":
		var fac := AD.Faction.CIV_FIRST + int(r.civ)
		for p in lay.walls:
			var k := Defs.tkey(p[0], p[1])
			if _down(hurt_here, k) or not _stand(r, b, p[0], p[1], quiet):
				continue
			walls.place(p[0], p[1], kind, fac)
			var most: int = walls.hpmax_at(p[0], p[1])
			if hurt_here.has(k):
				var d: Array = hurt_here[k]
				if int(d[1]) != most:                         # the town has built in stone since: the same share of it
					d[0] = int(d[0]) * most / maxi(1, int(d[1]))
					d[1] = most
				walls.hp[walls._slot[k]] = maxi(1, most - int(d[0]))
	if not quiet:
		_log(sim, q[0], q[1], q[2], q[3], true)
		_push_out(sim, sid)
		_look_again(sim.army)

static func _down(hurt_here: Dictionary, k: int) -> bool:
	return hurt_here.has(k) and int(hurt_here[k][0]) >= int(hurt_here[k][1])

## Nothing of the town comes up where a building, somebody's wall or water is. Which tiles those were stays in the row:
## they may be gone (or others there) by the time a loaded game (`quiet`) puts the town up again.
func _stand(r: Dictionary, b: Dictionary, x: int, y: int, quiet: bool) -> bool:
	if y < 0 or y >= Defs.WORLD_H:
		return false
	var k := Defs.tkey(x, y)
	if int(tiles.get(k, -1)) == int(r.sid):
		return false
	if quiet:
		if k in r.skip:
			return false
	elif not _world.passable(x, y):
		r.skip.append(k)
		return false
	if not _world.blocked.has(k):
		_world.blocked[k] = TOWN_BLOCK
	tiles[k] = int(r.sid)
	b.keys.append(k)
	return true

func clear(sim, r: Dictionary, lay: Dictionary) -> void:
	var sid := int(r.sid)
	if not boxes.has(sid):
		return
	for k in boxes[sid].keys:
		_lift(k)
	boxes.erase(sid)
	for sq in by_sq.keys():
		if int(by_sq[sq][0]) == sid:
			by_sq.erase(sq)
	if boxes.is_empty():
		walls = null
	var q: Array = lay.rect
	_log(sim, q[0], q[1], q[2], q[3], false)
	_look_again(sim.army)

## One tile of a town is open again (its wall piece, if it still has one, goes without counting as broken).
func _lift(k: int) -> void:
	if not tiles.has(k):
		return
	tiles.erase(k)
	if int(_world.blocked.get(k, 0)) == TOWN_BLOCK:
		_world.blocked.erase(k)
	if walls._slot.has(k):
		walls._drop(walls._slot[k])

## A piece took `milli` damage; broken things stay down till they are rebuilt.
func hurt(k: int, milli: int, most: int, gone: bool) -> void:
	if not tiles.has(k):
		return
	var sid: int = tiles[k]
	if not dmg.has(sid):
		dmg[sid] = {}
	var was: int = dmg[sid][k][0] if dmg[sid].has(k) else 0
	dmg[sid][k] = [2 * most if gone else was + milli, most]

## House `i` took `milli` damage of the `most` it can take. True = it fell: one can walk where it stood.
func hit_house(sim, sid: int, lay: Dictionary, i: int, milli: int, most: int) -> bool:
	var top := Defs.tkey(lay.buildings[i][1], lay.buildings[i][2])
	if not dmg.has(sid):
		dmg[sid] = {}
	var was: int = dmg[sid][top][0] if dmg[sid].has(top) else 0
	var gone := was + milli >= most
	dmg[sid][top] = [2 * most if gone else was + milli, most]
	if gone:
		var h: Dictionary = boxes[sid].house
		for k in h.keys():
			if int(h[k]) == i:
				_open_tile(sim, sid, k)
		_look_again(sim.army)
	return gone

## Whether the thing at tile key k of a town is broken (houses go by their top left tile).
func fell(sid: int, k: int) -> bool:
	return dmg.has(sid) and _down(dmg[sid], k)

## The town puts back one `part`th of everything that is broken.
func mend(sid: int, part: int) -> void:
	var d: Dictionary = dmg[sid]
	for k in d.keys():
		d[k][0] = int(d[k][0]) - maxi(1, int(d[k][1]) / part)
		if int(d[k][0]) <= 0:
			d.erase(k)
	if d.is_empty():
		dmg.erase(sid)

## The wall pieces broken since the last look, as {settlement id: [tile keys]}; their tiles are open now.
func breached(sim) -> Dictionary:
	var out := {}
	if walls == null or walls.breaches.is_empty():
		return out
	for k in walls.breaches:
		if tiles.has(k):
			var sid: int = tiles[k]
			if not out.has(sid):
				out[sid] = []
			out[sid].append(k)
			_open_tile(sim, sid, k)
	walls.clear_breaches()
	if not out.is_empty():
		_look_again(sim.army)
	return out

func _open_tile(sim, sid: int, k: int) -> void:
	_lift(k)
	var b: Dictionary = boxes[sid]
	b.maps = {}
	b.house.erase(k)
	if not b.grid.is_empty():
		var x := k % Defs.WORLD_W
		var y := k / Defs.WORLD_W
		b.grid[(y - int(b.y0)) * int(b.w) + posmod(x - int(b.x0), Defs.WORLD_W)] = OPEN if Defs.is_passable(_world.tile(x, y)) else SHUT
	_log(sim, k % Defs.WORLD_W, k / Defs.WORLD_W, 1, 1, false)

## Colonists' path caches hear of it the way they hear of a building (colony.gd _note_change; the log is shared).
static func _log(sim, x: int, y: int, w: int, h: int, up: bool) -> void:
	for p in sim.players:
		if p.colony != null:
			var c = p.colony
			c._note_change({"x": x, "y": y, "w": w, "h": h}, up, false, c.buildings[0] if not c.buildings.is_empty() else null)
			return

## Whoever stands where a house or wall is now steps to the nearest free tile.
func _push_out(sim, sid: int) -> void:
	var army = sim.army
	for u in army.n:
		if not army.is_live(u) or army._aloft(u) or (army._ride and army.ships.riding.has(u)):   # (a rider is not on the map)
			continue
		var tx: int = army.x[u] / AD.SUB
		var ty: int = army.y[u] / AD.SUB
		if int(tiles.get(Defs.tkey(tx, ty), -1)) != sid:
			continue
		var f: int = army.faction[u]
		for off: Vector2i in Colony._rings(PUSH_RINGS):
			var o: int = army.occ.get(Defs.tkey(tx + off.x, ty + off.y), 0)
			if army.los.walkable(tx + off.x, ty + off.y, f) and (o == 0 or (o >> 16) == f + 1):
				CommandsArmy.put(army, u, posmod(tx + off.x, Defs.WORLD_W), ty + off.y)
				break
	for p in sim.players:
		sim._enter_player(p)
		if _in_house(sim.hero_x, sim.hero_y):
			var h: Vector2i = sim.hero_tile()
			for off: Vector2i in Colony._rings(PUSH_RINGS):
				var hx := posmod(h.x + off.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
				var hy := (h.y + off.y) * Defs.SUB + Defs.SUB / 2
				if sim.hero_free(hx, hy):
					sim.hero_x = hx
					sim.hero_y = hy
					sim.prev_x = hx
					sim.prev_y = hy
					break
	sim._leave_player()

func _in_house(x: int, y: int) -> bool:
	for oy in [-Defs.HERO_HALF, Defs.HERO_HALF - 1]:
		for ox in [-Defs.HERO_HALF, Defs.HERO_HALF - 1]:
			if tiles.has(Defs.tkey(posmod(x + ox, Defs.WORLD_W_SUB) / Defs.SUB, maxi(0, y + oy) / Defs.SUB)):
				return true
	return false

# --- What the army sees ------------------------------------------------------------------------

## The army's walls: `w` as it is while no town is solid.
func view_over(w):
	if walls == null:
		return w
	return walls if w == null else View.new(walls, w)

## The number path caches go by: it depends on what stands only (`since`: tick of the last change), so a machine that
## has just loaded counts the same.
func set_version(since: int) -> void:
	if walls != null:
		walls.nav_version = NAV + since

# --- The way through ---------------------------------------------------------------------------

## The squads in or near the town that go somewhere on foot, each with the goal whose map it follows: [squad, key, ...].
## Squads on the way are not given up on for walking round (orders_army.gd measures the straight distance).
func plan(sim, r: Dictionary) -> void:
	var army = sim.army
	var S = army.squads
	var b: Dictionary = boxes[int(r.sid)]
	var keys: Array = []
	for i in range(1, r.goals.size(), 2):
		if not keys.has(r.goals[i]):
			keys.append(r.goals[i])
	var fresh := 0
	var out: Array = []
	for sq in S.n:
		if not S.is_live(sq) or S.size(sq) == 0:
			continue
		var ld: int = S.leader[sq]
		if ld < 0:
			ld = S.members[sq][0]
		var cx: int = posmod(army.x[ld] / AD.SUB - int(b.x0) + COMING, Defs.WORLD_W)
		var cy: int = army.y[ld] / AD.SUB - int(b.y0) + COMING
		if int(army.mover[ld]) != 0 or cx >= int(b.w) + 2 * COMING or cy < 0 or cy >= int(b.h) + 2 * COMING:
			continue
		var g := _goal(S, sq)
		if g.x < 0:
			continue
		var k := -1
		for e in keys:
			if _close(g, e):
				k = e
				break
		if k < 0 and fresh < NEW_GOALS and keys.size() < MAX_GOALS:
			k = Defs.tkey(g.x, g.y)
			keys.append(k)
			fresh += 1
		if k < 0:
			continue
		out.append(sq)
		out.append(k)
		if S.ox[sq] >= 0 and army.stuck[ld] == 0 and army.orders != null and _kept(army.orders, sq) \
				and army.state[ld] == AD.St.MOVE:
			army.orders.bt[sq] = army.now
	r.goals = out

## orders_army.gd saves a squad's row only with an order in its queue or its places in the formation known: written to
## without one, a machine that loads later would not have it.
static func _kept(o, sq: int) -> bool:
	return sq < o.cap and (o.ql[sq] > 0 or o.sn[sq] >= 0)

## by_sq again from the rows (after every look and after a load).
func index(rows: Dictionary, sids: Array) -> void:
	by_sq = {}
	for sid in sids:
		var a: Array = rows[sid].goals
		for i in range(0, a.size(), 2):
			if not by_sq.has(a[i]):
				by_sq[a[i]] = [sid, a[i + 1]]

static func _goal(S, sq: int) -> Vector2i:
	if S.ox[sq] >= 0:
		return Vector2i(S.ox[sq] / AD.SUB, S.oy[sq] / AD.SUB)
	if S.post_x[sq] >= 0:
		return Vector2i(S.post_x[sq] / AD.SUB, S.post_y[sq] / AD.SUB)
	return Vector2i(-1, -1)

static func _close(g: Vector2i, k: int) -> bool:
	return absi(Defs.wrap_dx(g.x, k % Defs.WORLD_W)) <= SHARE and absi(g.y - k / Defs.WORLD_W) <= SHARE

## The cell of a tile, -1 outside the box less `m` tiles on every side (its outermost ring only closes the map).
static func _cell(b: Dictionary, x: int, y: int, m: int) -> int:
	var cx := posmod(x - int(b.x0) - m, Defs.WORLD_W)
	var cy := y - int(b.y0) - m
	if cx >= int(b.w) - 2 * m or cy < 0 or cy >= int(b.h) - 2 * m:
		return -1
	return (cy + m) * int(b.w) + cx + m

## army.gd: whether soldier u of squad sq stands inside the walls of the town his squad fights in.
func inside(army, u: int, sq: int) -> bool:
	var at = by_sq.get(sq)
	return at != null and _cell(boxes[at[0]], army.x[u] >> 8, army.y[u] >> 8, MARGIN) >= 0

## army.gd: in there, whether the one his squad is sent against (v) is out of his sight; hand to hand, behind a house.
func hides(army, u: int, v: int, sq: int) -> bool:
	if not inside(army, u, sq):
		return false
	var f: int = army.flags[u] & (AD.F_RANGED | AD.F_INDIRECT)
	if f == AD.F_RANGED:
		return not army._los_now(u, v)
	if f != 0:
		return false
	var k: int = army.los.first_block(army.x[u] >> 8, army.y[u] >> 8, army.x[v] >> 8, army.y[v] >> 8, army.faction[u])
	return k >= 0 and not army.los.walls.blocks_move(k % Defs.WORLD_W, k / Defs.WORLD_W, army.faction[u])

## Something stands or fell: what every soldier remembers of who he can see is out of date.
static func _look_again(army) -> void:
	for u in army.n:
		army.los_a[u] = -1

## army.gd, a soldier on foot on his way (gx, gy = his place in the formation): inside a solid town he is sent a few
## tiles along the shortest way instead.
func guide(army, u: int, sq: int) -> void:
	var tx: int = army.x[u] >> 8
	var ty: int = army.y[u] >> 8
	if army.gx[u] >> 8 == tx and army.gy[u] >> 8 == ty:
		return
	var at = by_sq.get(sq)
	if at == null:
		return
	var b: Dictionary = boxes[at[0]]
	var c := _cell(b, tx, ty, 1)
	if c < 0 or not _close(_goal(army.squads, sq), at[1]):
		return
	var ver := Vector2i(_world.pass_ver, _world.water_ver)
	if b.ver != ver:                       # (the ground itself changed: start over)
		b.ver = ver
		b.maps = {}
		b.grid = PackedInt32Array()
	if not b.maps.has(at[1]):
		b.maps[at[1]] = _map(b, at[1])
	var m: PackedInt32Array = b.maps[at[1]]
	var d := m[c]
	if d < 0 or d >= SHUT:
		return
	if d <= NEAR and (army.los.first_block(tx, ty, army.gx[u] >> 8, army.gy[u] >> 8, army.faction[u]) < 0
			or (_cell(b, tx, ty, MARGIN) < 0 and _cell(b, at[1] % Defs.WORLD_W, at[1] / Defs.WORLD_W, 1) < 0)):
		return                             # (or he is out of the town and his goal is off the map: he walks on as anywhere)
	var w := int(b.w)
	var to := c
	var dir := 0
	var bent := false
	for i in AHEAD:
		var n := _down_from(m, to, w)
		if n == to:
			break
		if dir != 0 and n - to != dir:
			bent = true
		dir = n - to
		if bent:                            # round a corner only if he can cut it
			var nx := int(b.x0) + n % w
			if army.los.first_block(tx, ty, nx, int(b.y0) + n / w, army.faction[u]) >= 0:
				break
		to = n
	army.gx[u] = posmod(int(b.x0) + to % w, Defs.WORLD_W) * AD.SUB + AD.SUB / 2
	army.gy[u] = (int(b.y0) + to / w) * AD.SUB + AD.SUB / 2

## The neighbour nearest the goal (corners only when both sides are open), the cell itself at the goal.
static func _down_from(m: PackedInt32Array, c: int, w: int) -> int:
	var best := c
	var bd := m[c]
	var up := m[c - w]
	var dn := m[c + w]
	var lf := m[c - 1]
	var rt := m[c + 1]
	if up >= 0 and up < bd:
		bd = up
		best = c - w
	if dn >= 0 and dn < bd:
		bd = dn
		best = c + w
	if lf >= 0 and lf < bd:
		bd = lf
		best = c - 1
	if rt >= 0 and rt < bd:
		bd = rt
		best = c + 1
	if up < SHUT:
		if lf < SHUT and m[c - w - 1] >= 0 and m[c - w - 1] < bd:
			bd = m[c - w - 1]
			best = c - w - 1
		if rt < SHUT and m[c - w + 1] >= 0 and m[c - w + 1] < bd:
			bd = m[c - w + 1]
			best = c - w + 1
	if dn < SHUT:
		if lf < SHUT and m[c + w - 1] >= 0 and m[c + w - 1] < bd:
			bd = m[c + w - 1]
			best = c + w - 1
		if rt < SHUT and m[c + w + 1] >= 0 and m[c + w + 1] < bd:
			bd = m[c + w + 1]
			best = c + w + 1
	return best

## Steps from every cell of the box to the goal; a goal outside it is left for at the open edge cell nearest to it.
func _map(b: Dictionary, goal: int) -> PackedInt32Array:
	if b.grid.is_empty():
		b.grid = _grid(b)
	var m: PackedInt32Array = (b.grid as PackedInt32Array).duplicate()
	var w := int(b.w)
	var h := int(b.h)
	var gx := goal % Defs.WORLD_W
	var gy := goal / Defs.WORLD_W
	var from := _cell(b, gx, gy, 1)
	if from < 0 or m[from] == SHUT:
		var bd := 1 << 30
		var inside := from >= 0
		for cy in range(1, h - 1):
			for cx in range(1, w - 1):
				if m[cy * w + cx] == SHUT or not (inside or cx == 1 or cy == 1 or cx == w - 2 or cy == h - 2):
					continue
				var d := absi(Defs.wrap_dx(posmod(int(b.x0) + cx, Defs.WORLD_W), gx)) + absi(int(b.y0) + cy - gy)
				if d < bd:
					bd = d
					from = cy * w + cx
	if from < 0 or m[from] == SHUT:
		return m
	m[from] = 0
	var line := PackedInt32Array([from])
	var i := 0
	while i < line.size():
		var c := line[i]
		i += 1
		var d := m[c] + 1
		if m[c + 1] == OPEN:
			m[c + 1] = d
			line.append(c + 1)
		if m[c - 1] == OPEN:
			m[c - 1] = d
			line.append(c - 1)
		if m[c + w] == OPEN:
			m[c + w] = d
			line.append(c + w)
		if m[c - w] == OPEN:
			m[c - w] = d
			line.append(c - w)
	return m

## Where one can walk: the ground and the town's own houses and walls (nothing that a machine loading now would see
## differently); the outermost ring is shut so the flood needs no edge checks.
func _grid(b: Dictionary) -> PackedInt32Array:
	var w := int(b.w)
	var h := int(b.h)
	var g := PackedInt32Array()
	g.resize(w * h)
	g.fill(SHUT)
	for cy in range(1, h - 1):
		var y := int(b.y0) + cy
		if y < 0 or y >= Defs.WORLD_H:
			continue
		for cx in range(1, w - 1):
			var x := posmod(int(b.x0) + cx, Defs.WORLD_W)
			if not tiles.has(y * Defs.WORLD_W + x) and Defs.is_passable(_world.tile(x, y)):
				g[cy * w + cx] = OPEN
	return g
