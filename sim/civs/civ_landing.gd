extends RefCounted
## lane war-l7: a host that comes BY SEA (civ_war.gd holds one of these as `sea`). Integers only, no randomness.
##
## A civ on another landmass than the colony (WorldGen.land_label, both proven land) and of tech SEA_TECH or more ships
## its soldiers. On the same landmass everybody walks and nothing in here runs. The states of the war row stay what they
## are on foot (MUSTER, MARCH, HERE, LEAVE, HOME); this file keeps one extra row a civ with the trip:
##   SEEK   looking for a beach: at most one civ looks a tick in the whole world and none while a fight is on.
##          A few sides of the town are looked at a scan, the civ's own side first, so it takes some scans to find a way.
##          The search is for one player and is not left half done while that player can be attacked (civ_war._scan).
##          Several civs that look take turns: the one whose last look (`since`) is longest ago.
##   TRIP   arming, marching to its own coast and sailing: arithmetic only (walk + sail ticks), nobody is on the map
##   IN     real landing craft with the soldiers in them run in from open water (a craft a squad)
##   ASHORE the host fights and robs as one that walked; the beach is its way out
##   BOARD  back on the beach, getting into the craft
##   OUT    the craft sail back to open water; there they leave the map and the way home is arithmetic again
##   NONE   no way in was found: said once, looked for again after the civ's rest
## Rules:
##  * A craft that is sunk takes everybody in it down (the army's own rule: within two tiles of dry land they wade
##    ashore). The dead are counted once, by civ_war._settle.
##  * STRANDED: soldiers without a place in a craft when the others sail give themselves up. They are lost to their civ
##    and what they carried goes back into the stores. If the quarrel is over their people fetch them home instead.
##  * A town whose sea is more than BEACH_MAX tiles off is safe from the sea.
##  * Peace, or a shield over the town, while the craft are on the water: they turn round.
##  * The crew belongs to the craft (as in every other craft); only the soldiers are counted people.
## Saved as civ_war["sea"] and hashed only while there is a row.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")

enum Ph { NONE, SEEK, TRIP, IN, ASHORE, BOARD, OUT }

const SEA_TECH := 3
const CRAFT := "landing_craft"
const SAIL_TICKS_PER_TILE := 15     # a landing craft is twice as fast as a man on foot
const BEACH_MIN := 8                # tiles from the town to the beach
const BEACH_MAX := 240             # (generated homes stand up to 400 tiles inland: half a day of walking is the limit)
const BEACH_STEP := 4               # the line from the town to the sea is looked at every so many tiles
const WET_MAX := 24                 # tiles of lake, river or rock on that line at most: they have to walk it
const WADE_MAX := 4                 # widest river on that line: 4 tiles take the slowest men one whole breath, wider hurts them
const SIDES_A_SCAN := 4             # sides of the town looked at in one tick
const OFFSHORE := [60, 48, 36, 24, 16]   # tiles beyond the beach where the craft come onto the map: the first that is open sea
const LAND_TICKS := 3600            # on the water this long without a landing (or without getting away): enough
const BOARD_R := 12                 # they find their own craft from this far on the beach
const DIRS := [[4, 0], [4, 2], [4, 4], [2, 4], [0, 4], [-2, 4], [-4, 4], [-4, 2], [-4, 0], [-4, -2], [-4, -4], [-2, -4],
	[0, -4], [2, -4], [4, -4], [4, -2]]   # sixteen sides of a town, in quarter tiles a step
const SHIFTS := [0, 2, -2, 4, -4]   # each craft its own strip of the beach
const SPREAD := [[0, 0], [3, 0], [-3, 0], [0, 3], [0, -3], [3, 3], [-3, -3]]
const SIDES := ["east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east"]
const K_INT := ["ph", "pid", "next", "told", "bx", "by", "wx", "wy", "sx", "sy", "cx", "cy", "walk", "sail", "since", "men"]
const K_ARR := ["pts", "craft", "lane"]   # route x, y, ...; the craft's squads; the strip (SHIFTS) of each

var rows := {}              # civ id -> row
var _looked := -1           # tick of the last route search (never saved: one a tick)

# --- Can it come by sea, and where -------------------------------------------------------------

static func by_sea(tech: int, home_land: int, civ_land: int) -> bool:
	return tech >= SEA_TECH and home_land >= 0 and civ_land >= 0 and civ_land != home_land

## Is this civ's host for player pid one that sails?
static func sails(sim, c, home: Vector2i) -> bool:
	var g = sim.world.gen
	return g.gen_ver >= 2 and by_sea(c.tech, g.land_label(home.x, home.y), g.land_label(posmod(c.x, Defs.WORLD_W), c.y))

static func fight_on(sim) -> bool:
	for cid in sim.civ_war.rows:   # (any: the order does not matter)
		var st := int(sim.civ_war.rows[cid].state)
		if st == sim.civ_war.St.HERE or st == sim.civ_war.St.LEAVE:
			return true
	return not sim.raids.party_raids().is_empty()

## Is civ `cid` half way through its search round this player's town?
func seeking(cid: int, pid: int) -> bool:
	return rows.has(cid) and int(rows[cid].ph) == Ph.SEEK and int(rows[cid].pid) == pid

## The civs that want to look for a beach, longest wait first: since their last look, else since their war row waits.
## (Whoever has looked goes to the back, so nobody waits longer than there are civs in the queue.)
func in_turn(cids: Array, war_rows: Dictionary) -> Array:
	var since := {}
	for cid in cids:
		since[cid] = int(rows[cid].since) if rows.has(cid) else int(war_rows[cid].since)
	var out := cids.duplicate()
	out.sort_custom(func(a, b): return since[a] < since[b] if since[a] != since[b] else a < b)
	return out

## The beach a host of `cid` lands on: (-1, -1) = there is none, (-2, -2) = still looking (ask again next scan).
func landing(sim, r: Dictionary, c, home: Vector2i, t: int) -> Vector2i:
	var cid := int(r.cid)
	if _looked == t or fight_on(sim):
		return Vector2i(-2, -2)
	var q = rows.get(cid)
	if q == null or int(q.pid) != int(r.pid):
		var told := 0 if q == null else int(q.told)
		q = {}
		for k in K_INT:
			q[k] = 0
		for k in K_ARR:
			q[k] = []
		q.pid = int(r.pid)
		q.told = told        # (a bit a player: nobody reads the same news again when the turn comes back to him)
		rows[cid] = q
	if int(q.ph) != Ph.SEEK:
		q.ph = Ph.SEEK
		q.next = 0
		q.men = 0        # (while seeking: 1 = a beach was seen, only the way to it failed)
	_looked = t
	q.since = t
	var first := _dir_to(home, c.x, c.y)
	var from := int(q.next)
	for i in range(from, DIRS.size()):
		if i >= from + SIDES_A_SCAN:
			return Vector2i(-2, -2)
		q.next = i + 1
		# the civ's own side, then one step left, one right, two left, ...
		var d: Array = DIRS[posmod(first + ((i + 1) / 2 if i % 2 == 1 else -(i / 2)), DIRS.size())]
		var w := _beach(sim, home, d)
		if w.is_empty():
			continue
		if i > from:
			q.next = i          # the way in is checked in a tick of its own
			return Vector2i(-2, -2)
		q.men = 1
		if not _route(sim, q, w, d):
			return Vector2i(-2, -2)
		q.ph = Ph.TRIP
		q.told = 0
		q.men = 0
		_legs(sim, q, c)
		return Vector2i(int(q.bx), int(q.by))
	if (int(q.told) & (1 << int(r.pid))) == 0:
		q.told = int(q.told) | (1 << int(r.pid))
		sim.civ_war._tell(sim, r, ("%s wants to land soldiers, but no open water leads to a beach near your town. They stay home." if int(q.men) == 1
			else "%s wants to land soldiers, but there is no beach near your town. They stay home.") % sim.civ_war._name(sim, r))
	q.ph = Ph.NONE
	q.men = 0
	return Vector2i(-1, -1)

## Index into DIRS of the side of `home` where (x, y) lies.
static func _dir_to(home: Vector2i, x: int, y: int) -> int:
	var dx := Defs.wrap_dx(x, home.x)
	var dy := y - home.y
	var best := 0
	var bv := 0
	for i in DIRS.size():
		var a: int = DIRS[i][0]
		var b: int = DIRS[i][1]
		# the longest reach along the direction; the squares keep it whole numbers (all lengths are 16, 20 or 32)
		var dot := dx * a + dy * b
		var v := dot * absi(dot) / (a * a + b * b)
		if i == 0 or v > bv:
			bv = v
			best = i
	return best

static func _water(sim, x: int, y: int) -> bool:
	return sim.world.terrain_peek(posmod(x, Defs.WORLD_W), y) == Defs.Terrain.WATER

## Ships.sail_ok without making a chunk: water inside an all-water square of two by two.
static func open_water(sim, x: int, y: int) -> bool:
	if y < 1 or y >= Defs.WORLD_H - 1 or not _water(sim, x, y):
		return false
	for a in [-1, 1]:
		if _water(sim, x + a, y):
			for b in [-1, 1]:
				if _water(sim, x, y + b) and _water(sim, x + a, y + b):
					return true
	return false

static func _dry(sim, x: int, y: int) -> bool:
	return y > 0 and y < Defs.WORLD_H - 1 and Defs.is_passable(sim.world.terrain_peek(posmod(x, Defs.WORLD_W), y))

## From the town outward to the first sea: [beach x, y, water x, y] or [] (no sea this way, or no walk from there to the
## town). Everything before the first ocean tile is the town's own landmass, also the wide coast strip that has no label.
func _beach(sim, home: Vector2i, d: Array) -> Array:
	var g = sim.world.gen
	var wet := 0
	for i in range(BEACH_STEP, BEACH_MAX + 1, BEACH_STEP):
		var x := posmod(home.x + int(d[0]) * i / 4, Defs.WORLD_W)
		var y := home.y + int(d[1]) * i / 4
		if y <= 0 or y >= Defs.WORLD_H - 1:
			return []
		# (cont_c is cheap; is_ocean is not, and this far above the sea line it is never true)
		if g.cont_c(x, y) < g.OC_SEA + g.OC_EK and g.is_ocean(x, y):
			return _shore(sim, home, d, i)
		if not _dry(sim, x, y):
			wet += BEACH_STEP
			if wet > WET_MAX or _wide(sim, home, d, i):
				return []
	return []

## Is step i of the line in water wider than WADE_MAX? (A river that fits between two looks is narrower than that.)
func _wide(sim, home: Vector2i, d: Array, i: int) -> bool:
	var run := 0
	for way in [1, -1]:
		var k := i if way == 1 else i - 1
		while run <= WADE_MAX and _water(sim, posmod(home.x + int(d[0]) * k / 4, Defs.WORLD_W), home.y + int(d[1]) * k / 4):
			run += 1
			k += way
	return run > WADE_MAX

## The sea was met i tiles out: the free dry tile just before it with open sea beside it.
func _shore(sim, home: Vector2i, d: Array, i: int) -> Array:
	for k in range(maxi(BEACH_MIN, i - BEACH_STEP), i):
		var x := posmod(home.x + int(d[0]) * k / 4, Defs.WORLD_W)
		var y := home.y + int(d[1]) * k / 4
		if not _dry(sim, x, y) or sim.world.blocked.has(Defs.tkey(x, y)):
			continue
		for n in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
			var wx := posmod(x + int(n[0]), Defs.WORLD_W)
			var wy: int = y + int(n[1])
			if sim.world.gen.is_ocean(wx, wy) and open_water(sim, wx, wy):
				return [x, y, wx, wy]
	return []

## The way in from open sea to the water before the beach: the furthest start with a straight run, there and back, that the
## ship planner's own check passes. The line met no sea before the beach, so a way round a headland is not needed (and a
## search of the whole bay would cost far more than one tick has). Fills the row; false = no way.
func _route(sim, q: Dictionary, w: Array, d: Array) -> bool:
	var to := Vector2i(int(w[2]), int(w[3]))
	for far in OFFSHORE:
		var sx := posmod(to.x + int(d[0]) * int(far) / 4, Defs.WORLD_W)
		var sy: int = to.y + int(d[1]) * int(far) / 4
		if not open_water(sim, sx, sy) or not sim.world.gen.is_ocean(sx, sy):
			continue
		var pts := [Vector2i(sx, sy), to]
		if WaterRoute.validate(sim.world, pts, true, WaterRoute.SHIP_RANGE) != WaterRoute.R_NONE \
				or WaterRoute.validate(sim.world, [to, pts[0]], true, WaterRoute.SHIP_RANGE) != WaterRoute.R_NONE:
			continue
		q.bx = int(w[0])
		q.by = int(w[1])
		q.wx = int(w[2])
		q.wy = int(w[3])
		q.sx = sx
		q.sy = sy
		q.pts = []
		for v in pts:
			q.pts.append_array([int(v.x), int(v.y)])
		return true
	return false

## The far part: on foot from the civ's town to its coast, the first ocean tile on the straight line to the craft's
## start, then by water. Both legs are lengths and times only.
func _legs(sim, q: Dictionary, c) -> void:
	var dx := Defs.wrap_dx(int(q.sx), c.x)
	var dy: int = int(q.sy) - c.y
	var n := maxi(1, maxi(absi(dx), absi(dy)))
	var at := n
	for i in range(0, n, 8):
		if sim.world.gen.is_ocean(posmod(c.x + dx * i / n, Defs.WORLD_W), c.y + dy * i / n):
			at = i
			break
	q.cx = posmod(c.x + dx * at / n, Defs.WORLD_W)
	q.cy = c.y + dy * at / n
	q.walk = at * Raids.MARCH_TICKS_PER_TILE
	q.sail = (n - at) * SAIL_TICKS_PER_TILE

func has(cid: int) -> bool:
	return rows.has(cid) and int(rows[cid].ph) >= Ph.TRIP

## Ticks from the civ's town to the water off the colony.
func trip(cid: int) -> int:
	return maxi(1, int(rows[cid].walk) + int(rows[cid].sail))

func start(cid: int) -> Vector2i:
	return Vector2i(int(rows[cid].sx), int(rows[cid].sy))

## "about 40 tiles north-east of your town"
func where(cid: int, home: Vector2i) -> String:
	var q: Dictionary = rows[cid]
	var dx := Defs.wrap_dx(int(q.bx), home.x)
	var dy := int(q.by) - home.y
	var far := maxi(absi(dx), absi(dy))
	return "about %d tiles %s of your town" % [far if far < 10 else (far + 2) / 5 * 5, side(dx, dy)]

static func side(dx: int, dy: int) -> String:
	var a := absi(dx)
	var b := absi(dy)
	if 12 * mini(a, b) < 5 * maxi(a, b):      # (within 22 degrees of an axis)
		return (SIDES[0] if dx > 0 else SIDES[4]) if a > b else (SIDES[2] if dy > 0 else SIDES[6])
	if dy > 0:
		return SIDES[1] if dx > 0 else SIDES[3]
	return SIDES[7] if dx > 0 else SIDES[5]

## What the map and the screens may show of it (host_info().sea).
func info(cid: int) -> Dictionary:
	var q: Dictionary = rows[cid]
	return {"phase": int(q.ph), "beach": [int(q.bx), int(q.by)], "start": [int(q.sx), int(q.sy)], "coast": [int(q.cx), int(q.cy)],
		"walk": int(q.walk), "sail": int(q.sail), "craft": q.craft.size()}

# --- On the water ------------------------------------------------------------------------------

## Route and beach of strip k (an index into SHIFTS), seaward end first: [points, beach].
static func _lane(q: Dictionary, k: int) -> Array:
	var s: int = SHIFTS[k]
	var px := s if int(q.by) != int(q.wy) else 0      # (along the shore: across the way from water to beach)
	var py := s if int(q.by) == int(q.wy) else 0
	var pts: Array = []
	for i in range(0, q.pts.size(), 2):
		pts.append(Vector2i(int(q.pts[i]), int(q.pts[i + 1])))
	pts[pts.size() - 1] = Vector2i(posmod(int(q.wx) + px, Defs.WORLD_W), int(q.wy) + py)
	return [pts, Vector2i(posmod(int(q.bx) + px, Defs.WORLD_W), int(q.by) + py)]

## Craft i makes for the beach: its own strip, or the next one that is free. false = every strip is closed.
func _send_in(sim, q: Dictionary, i: int) -> bool:
	for j in SHIFTS.size():
		var k := (i + j) % SHIFTS.size()
		var l := _lane(q, k)
		if sim.army.sail(int(q.craft[i]), l[0], l[1]) == "":
			q.lane[i] = k
			return true
	return false

func _send_out(sim, q: Dictionary, i: int) -> void:
	var l := _lane(q, int(q.lane[i]))
	l[0].reverse()
	if sim.army.sail(int(q.craft[i]), l[0]) != "":
		sim.army.set_order(int(q.craft[i]), AD.Op.MOVE, int(q.sx), int(q.sy))

## The craft row of squad sq, -1 = it is gone.
static func _boat(sim, cid: int, sq: int) -> int:
	var army = sim.army
	if not army.squads.is_live(sq) or army.squads.faction[sq] != AD.Faction.CIV_FIRST + cid:
		return -1
	for u in army.squads.members[sq]:
		if army.mover[u] == AD.Mover.SHIP and army.state[u] != AD.St.FREE and army.state[u] != AD.St.DOWNED:
			return u
	return -1

## The soldiers just put on the map get into craft, one a squad, and run in. Who finds no place is taken off again.
## Returns the soldiers aboard as [kind, n, ...].
func embark(sim, r: Dictionary, t: int) -> Array:
	var army = sim.army
	var cid := int(r.cid)
	var q: Dictionary = rows[cid]
	var fac := AD.Faction.CIV_FIRST + cid
	q.craft = []
	q.lane = []
	for i in r.squads.size():
		var at := start(cid)
		var o: Array = SPREAD[i % SPREAD.size()]
		var free := true
		for j in range(1, 4):
			free = free and open_water(sim, at.x + int(o[0]) * j / 3, at.y + int(o[1]) * j / 3)
		if free:
			at = Vector2i(posmod(at.x + int(o[0]), Defs.WORLD_W), at.y + int(o[1]))
		var sq: int = army.squads.create(fac)
		if sq < 0:
			continue
		var u: int = army.spawn_ship(CRAFT, fac, at.x, at.y, sq)
		if u < 0:
			continue
		army.fuelmax[u] = 0      # like the soldiers' ammo: no supply line, never dry
		army.board(u, int(r.squads[i]), BOARD_R)
		q.craft.append(sq)
		q.lane.append(i % SHIFTS.size())
	var by := {}
	var n := 0
	for u in sim.civ_war._units(sim, r):
		if army.ships.riding.has(u):
			by[army.kind[u]] = int(by.get(army.kind[u], 0)) + 1
			n += 1
		else:
			army.kill(u)
	if n == 0:
		drop_craft(sim, cid)
	for i in q.craft.size():
		_send_in(sim, q, i)
	q.ph = Ph.IN
	q.since = t
	q.men = n
	return _list(by)

static func _list(by: Dictionary) -> Array:
	var ks: Array = by.keys()
	ks.sort()
	var out: Array = []
	for k in ks:
		out.append_array([k, int(by[k])])
	return out

## Craft sunk since the last pass, and who went down with them (civ_war._settle has just counted the dead).
func wrecks(sim, r: Dictionary) -> void:
	var cid := int(r.cid)
	if not has(cid):
		return
	var q: Dictionary = rows[cid]
	var gone := 0
	for i in range(q.craft.size() - 1, -1, -1):
		if _boat(sim, cid, int(q.craft[i])) < 0:
			q.craft.remove_at(i)
			q.lane.remove_at(i)
			gone += 1
	var dead := int(q.men) - int(r.soldiers)
	q.men = int(r.soldiers)
	if gone == 0:
		return
	var nm: String = sim.civ_war._name(sim, r)
	var text := ("A landing craft of %s was sunk." % nm) if gone == 1 else ("%d landing craft of %s were sunk." % [gone, nm])
	if dead > 0 and (int(q.ph) == Ph.IN or int(q.ph) == Ph.OUT):
		text += " %d %s died." % [dead, "soldier" if dead == 1 else "soldiers"]
	elif q.craft.is_empty() and int(r.soldiers) > 0:
		text += " The soldiers on land have no way home now."
	sim.civ_war._tell(sim, r, text)

## A pass with the host on the map. true = done here, false = it fights ashore as a host that walked.
func step(sim, r: Dictionary, up: Dictionary, standing: int, over: bool, t: int) -> bool:
	var cid := int(r.cid)
	if not has(cid):
		return false
	var war = sim.civ_war
	var q: Dictionary = rows[cid]
	if int(r.state) == war.St.HERE:
		if int(q.ph) != Ph.IN:
			return false
		_step_in(sim, r, q, over, t)
		return true
	war._drop_loot(sim, r, standing * Raids.CARRY_PER_UNIT, war._fell_at(sim, r))
	if int(q.ph) == Ph.ASHORE:
		q.ph = Ph.BOARD
		q.since = t
	if int(q.ph) == Ph.BOARD:
		_step_board(sim, r, q, up, standing, over, t)
	else:
		_step_out(sim, r, q, up, standing, over, t)
	return true

func _step_in(sim, r: Dictionary, q: Dictionary, over: bool, t: int) -> void:
	var war = sim.civ_war
	var army = sim.army
	var cid := int(r.cid)
	var shut: bool = war._colony(sim, int(r.pid)) == null or sim.raids.colony_shielded(int(r.pid), t)
	if over:
		_turn(sim, r, q, t, "The landing craft of %s have turned round: the quarrel is over.")
		return
	if shut:
		_turn(sim, r, q, t, "The landing craft of %s have turned round.")
		return
	var full := 0
	var stopped := 0
	for i in q.craft.size():
		var u := _boat(sim, cid, int(q.craft[i]))
		if u < 0 or not army.ships.cargo.has(u):
			continue
		full += 1
		if not army.ships.route.has(u) and not _send_in(sim, q, i):
			stopped += 1
	if full == 0:
		q.ph = Ph.ASHORE
		# their time on site starts where a host on foot steps onto the map; the longer walk from the beach is extra
		r.since = t + maxi(0, war._dist(int(q.bx), int(q.by), int(r.tx), int(r.ty)) - Raids.APPROACH_TILES) * Raids.MARCH_TICKS_PER_TILE
		war._orders(sim, r, AD.Op.MOVE, int(r.tx), int(r.ty))
		war._tell(sim, r, "%d soldiers of %s have landed %s." % [int(r.soldiers), war._name(sim, r), where(cid, Vector2i(int(r.tx), int(r.ty)))])
	elif stopped == full or t >= int(q.since) + LAND_TICKS:
		_turn(sim, r, q, t, "The landing craft of %s found no free beach and turned round.")

func _turn(sim, r: Dictionary, q: Dictionary, t: int, why: String) -> void:
	var war = sim.civ_war
	r.state = war.St.LEAVE
	r.since = t
	q.since = t
	war._tell(sim, r, why % war._name(sim, r))
	if _afoot(sim, r).is_empty():
		_away(sim, q, t)
	else:                       # some are on the beach already: fetch them first
		q.ph = Ph.BOARD
		war._orders(sim, r, AD.Op.RETREAT, int(r.ex), int(r.ey))

func _away(sim, q: Dictionary, t: int) -> void:
	q.ph = Ph.OUT
	q.since = t
	for i in q.craft.size():
		_send_out(sim, q, i)

## The soldiers on their feet outside a craft.
func _afoot(sim, r: Dictionary) -> PackedInt32Array:
	var out := PackedInt32Array()
	for u in sim.civ_war._units(sim, r):
		if sim.army.state[u] != AD.St.DOWNED and not sim.army.ships.riding.has(u):
			out.append(u)
	return out

func _step_board(sim, r: Dictionary, q: Dictionary, up: Dictionary, standing: int, over: bool, t: int) -> void:
	var war = sim.civ_war
	var army = sim.army
	var cid := int(r.cid)
	var far: int = war._dist(int(r.ex), int(r.ey), int(r.tx), int(r.ty))
	var late := t >= int(q.since) + maxi(Raids.LEAVE_TICKS, far * 2 * Raids.MARCH_TICKS_PER_TILE)
	var room := 0
	var coming := false     # a craft with free places is still on its way in: it takes people when its own are off
	for sq in q.craft:
		var u := _boat(sim, cid, int(sq))
		if u < 0:
			continue
		if army.ships.route.has(u):
			coming = coming or army.held_places(u) < int(AD.UNITS[army.kind[u]].carry)
			continue
		for s in r.squads:
			army.board(u, int(s), BOARD_R)
		room += int(AD.UNITS[army.kind[u]].carry) - army.held_places(u)
	var left := _afoot(sim, r)
	if q.craft.is_empty():
		var near := false
		for u in left:
			near = near or war._dist(army.x[u] / AD.SUB, army.y[u] / AD.SUB, int(r.ex), int(r.ey)) <= 3
		if not near and not late:
			return
		if over:                # (their people come for all of them)
			_leave(sim, r, up, standing, t)
		else:
			_strand(sim, r, left, over)
		return
	if left.is_empty() or (room <= 0 and not coming) or late:
		_strand(sim, r, left, over)
		_away(sim, q, t)

func _step_out(sim, r: Dictionary, q: Dictionary, up: Dictionary, standing: int, over: bool, t: int) -> void:
	var war = sim.civ_war
	var army = sim.army
	var cid := int(r.cid)
	if q.craft.is_empty():      # sunk on the way out, and some waded back
		q.ph = Ph.BOARD
		q.since = t
		war._orders(sim, r, AD.Op.RETREAT, int(r.ex), int(r.ey))
		return
	var late := t >= int(q.since) + LAND_TICKS
	for i in q.craft.size():
		var u := _boat(sim, cid, int(q.craft[i]))
		if u < 0 or war._dist(army.x[u] / AD.SUB, army.y[u] / AD.SUB, int(q.sx), int(q.sy)) <= 4:
			continue
		if not late:
			if not army.ships.route.has(u):
				_send_out(sim, q, i)
			return
	var left := _afoot(sim, r)
	if not left.is_empty():     # (out of a sunk craft; the next pass counts them)
		_strand(sim, r, left, over)
		return
	_leave(sim, r, up, standing, t)

## Off the map: from here the way home is arithmetic.
func _leave(sim, r: Dictionary, up: Dictionary, standing: int, t: int) -> void:
	var war = sim.civ_war
	war._settle(r, up, standing)
	war._remove(sim, r)
	rows[int(r.cid)].ph = Ph.TRIP
	war._go_home(r, t, trip(int(r.cid)))

## No place in a craft: they give themselves up (the next pass counts them as lost), or with peace made go home at once.
func _strand(sim, r: Dictionary, left: PackedInt32Array, over: bool) -> void:
	if left.is_empty():
		return
	var war = sim.civ_war
	for u in left:
		sim.army.kill(u)
	var n := left.size()
	if not over:
		war._tell(sim, r, "%d %s of %s had no craft to go home in and gave up." % [n, "soldier" if n == 1 else "soldiers", war._name(sim, r)])
		return
	war.civs.life.soldiers_back(int(r.cid), n, war.ARM_GOODS)
	r.soldiers = int(r.soldiers) - n
	rows[int(r.cid)].men = int(r.soldiers)
	var by := {}
	for u in war._units(sim, r):
		by[sim.army.kind[u]] = int(by.get(sim.army.kind[u], 0)) + 1
	r.kinds = _list(by)

## The craft leave the map (their riders are off already: civ_war._remove takes the soldiers first).
func drop_craft(sim, cid: int) -> void:
	if not rows.has(cid):
		return
	for sq in rows[cid].craft:
		var u := _boat(sim, cid, int(sq))
		if u >= 0:
			sim.army.kill(u)
	rows[cid].craft = []
	rows[cid].lane = []
	rows[cid].ph = mini(int(rows[cid].ph), Ph.TRIP)

## Where a host that falls apart lets go of its loot: never on the water.
func dry_spot(cid: int, at: Vector2i) -> Vector2i:
	if has(cid) and (int(rows[cid].ph) == Ph.OUT or int(rows[cid].ph) == Ph.BOARD):
		return Vector2i(int(rows[cid].bx), int(rows[cid].by))
	return at

# --- Save / hash -------------------------------------------------------------------------------

func canonical() -> Array:
	var a: Array = ["sea", rows.size()]
	var ids: Array = rows.keys()
	ids.sort()
	for cid in ids:
		a.append(int(cid))
		for k in K_INT:
			a.append(int(rows[cid][k]))
		for k in K_ARR:
			a.append((rows[cid][k] as Array).size())
			a.append_array(rows[cid][k])
	return a

func to_dict() -> Array:
	var out: Array = []
	var ids: Array = rows.keys()
	ids.sort()
	for cid in ids:
		var o: Dictionary = rows[cid].duplicate(true)
		o["cid"] = int(cid)
		out.append(o)
	return out

## Only civs that have a war row (`war_rows`) keep theirs.
func from_dict(d, war_rows: Dictionary) -> void:
	rows = {}
	_looked = -1
	if typeof(d) != TYPE_ARRAY:
		return
	for o in d:
		if typeof(o) != TYPE_DICTIONARY or not war_rows.has(int(o.get("cid", -1))):
			continue
		var q := {}
		for k in K_INT:
			q[k] = int(o.get(k, 0))
		for k in K_ARR:
			var a: Array = []
			for v in o.get(k, []):
				a.append(int(v))
			q[k] = a
		if int(q.ph) < Ph.NONE or int(q.ph) > Ph.OUT or q.lane.any(func(k): return k < 0 or k >= SHIFTS.size()):
			continue            # (a damaged save)
		if int(q.ph) >= Ph.TRIP and (q.pts.size() < 4 or q.pts.size() % 2 != 0 or q.lane.size() != q.craft.size()):
			continue
		rows[int(o.cid)] = q
