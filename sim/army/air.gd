extends RefCounted
## navy-n3: the air force, the sim side that is not in army.gd (army_defs rows scout_plane, fighter, bomber,
## air_transport: Cls.PLANE, Mover.FLY, F_AIRBORNE). Static helpers over the army's columns; no state of its own.
##
## A plane row is "based" once it has a home airport (army.base[u] = the transport registry's port id, set at recruit by
## park()). Based planes are flown from here, never by the think / act loops (army._rebuild_lists keeps them in
## army._planes, out of the hot and warm lists); a FLY row with base 0 (tests, the arena) keeps the plain N1 rules.
##
## Mission state per row (columns army.gd already keeps):
##   vwp  = op | phase << 4 (0 = parked on its airport). op: OP_GO (hold over a point), OP_STRIKE (hit soldiers,
##          vehicles and ships near a point, then home), OP_SCOUT (fly over a point, then home), OP_HOME (back to base;
##          an order to re-base sets base first and flies OP_HOME), OP_PATROL (navy-n10 i: out to the point, back over
##          the home field without landing, out again, until bingo fuel, a shaken crew or a new order ends it).
##          phase: PH_OUT, PH_STATION, PH_BACK, PH_LEG (a patrol's leg over its home field).
##   gx, gy = the mission point (SUB), or the home berth while flying back (or on a patrol's home leg).
##   squads.ox, oy of the plane's squad = a patrol's point (SUB; plane squads take no army orders, so it is free).
##   target = the strike's victim (slot -1: no melee slot is ever taken).
##   flags F_AIRBORNE: set while it flies, cleared while parked (a parked plane is a ground target and holds its
##          tile in army.occ; a flying one is not in occ, so it never blocks men on the ground).
##
## Flight: a straight leg, the short way round the world (AirRoute / Vessel.leg_len metric: Chebyshev tiles, x wraps),
## spe SUB a tick, over any terrain, wall or water. Fuel: BURN_AIR per tile of flight time, every tick it is up (also
## while holding over a point): fuelmax 600-900 = that many tiles. Takeoff needs the way out and back plus RESERVE;
## at RESERVE above the way home it turns back on its own (bingo, a news line to its owner). Home gone or not its
## own any more: it diverts to the nearest own airport it can still reach (lower port id on ties); none = it flies on
## until the tank is dry and crashes (a wreck on its tile; the crew bail out, army.gd _die -> _ssink_crew).
## Landed: parked on the berth, refuelled and re-armed on the supply cadence (army._sup_home, parked_ob).
##
## Lockstep: integers only; planes in ascending row order (army._planes); target picks by distance, then lower row.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Los = preload("res://sim/army/los.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const B = preload("res://sim/army/barracks.gd")
const Combat = preload("res://sim/army/combat.gd")

const OP_GO := 1
const OP_STRIKE := 2
const OP_SCOUT := 3
const OP_HOME := 4
const OP_PATROL := 5       # navy-n10 i: fly a beat out to the point and back over the home field, round and round
const PH_OUT := 0
const PH_STATION := 1
const PH_BACK := 2
const PH_LEG := 3          # navy-n10 i: a patrol's leg back over its home field (it does not land; then out again)
const OPS := {"go": OP_GO, "strike": OP_STRIKE, "scout": OP_SCOUT, "home": OP_HOME, "base": OP_HOME, "patrol": OP_PATROL}

const RESERVE := 24        # tiles of fuel kept back on every plan (the bingo margin; checked every SCAN ticks)
const SCAN := 8            # ticks between a plane's fuel / home / target checks (by row phase); power of 2
const STRIKE_R := 6        # a strike hits targets within this many tiles of its point
const COVER_R := 10        # a fighter holding over a point (go) attacks enemy planes this close to it
const AA_R := 20           # navy-af: a shell-gun F_AA row (destroyer) fires its AA at flying planes this close to it
const PORT_R := 3          # a re-base order names an airport by any tile within this of its berth

const E_NONE := "that squad has no planes"
const E_FUEL := "a %s has not got the fuel to get there and back"
const E_FUEL_BASE := "a %s has not got the fuel to reach that airport"
const E_ARMS := "transport planes carry no weapons"
const E_NOBASE := "no airport of yours there"
const E_HOMELESS := "its home airport is gone"
const E_POINT := "no point given"
const E_SHAKEN := "a %s is too badly hit (base or home only). Refuelling won't fix it. Only an engineer next to it can repair it"

## Planes are flown by this file once based (see the header).
static func based(a, u: int) -> bool:
	return a.mover[u] == AD.Mover.FLY and a.base[u] != 0

## navy-n10 (DT.PORT_BERTHS for planes): the military planes based at port `id`, parked there or flying from it (a
## falling or free row is not). navy-n11: the airport's full count adds its freight planes (transport.berths_taken).
static func based_at(a, id: int) -> int:
	var k := 0
	for u in a.n:
		if a.base[u] == id and a.mover[u] == AD.Mover.FLY and a.state[u] != AD.St.FREE and a.state[u] != AD.St.DOWNED:
			k += 1
	return k

## navy-n10: "" if `add` more planes can be based at airport record p, else the refusal (recruit and "base" use it; a
## divert from a lost airport does not: an emergency landing takes any field, full or not).
## navy-n11: freight planes share the berths (transport.berths_taken counts both; unbound = this army's planes only).
static func berth_refusal(a, p: Dictionary, add: int) -> String:
	var tr = _ports(a)
	var taken: int = tr.berths_taken(a.sim, int(p.id)) if tr != null else based_at(a, int(p.id))
	var cap := int(p.berths)
	return B.E_PORT_FULL % ["airport", taken, cap] if taken + add > cap else ""

## Recruit: plane u is based at port `pid` and parked where it stands (the berth).
static func park(a, u: int, pid: int) -> void:
	a.base[u] = pid
	a.vwp[u] = 0
	a.flags[u] = a.flags[u] & ~AD.F_AIRBORNE
	a._lists_dirty = true

static func _ports(a):
	var s = a.sim
	return s.get("transport") if s != null else null

## Port record `id` if it is a live airport of player `pid`, else {}.
static func _own_airport(a, id: int, pid: int) -> Dictionary:
	var tr = _ports(a)
	if tr == null or id == 0 or not tr.ports.has(id):
		return {}
	var p: Dictionary = tr.ports[id]
	if int(p.kind) != DT.P_AIRPORT or int(p.pid) != pid:
		return {}
	return p

static func _tile(a, u: int) -> Vector2i:
	return Vector2i(a.x[u] >> 8, a.y[u] >> 8)

static func _mid(t: Vector2i) -> Vector2i:
	return Vector2i(t.x * AD.SUB + AD.SUB / 2, t.y * AD.SUB + AD.SUB / 2)

## The nearest own airport within `reach` tiles of tile t (lower port id on ties); 0 = none.
static func _nearest_airport(a, pid: int, t: Vector2i, reach: int) -> int:
	var tr = _ports(a)
	if tr == null:
		return 0
	var best := 0
	var bd := reach + 1
	for p in tr.ports_of(pid):     # ascending port id: the first at the least distance wins
		if int(p.kind) != DT.P_AIRPORT:
			continue
		var d := Vessel.leg_len(t, p.berth)
		if d < bd:
			bd = d
			best = int(p.id)
	return best

static func _news(a, u: int, msg: String) -> void:
	var s = a.sim
	if s != null and AD.is_player(a.faction[u]):
		s.event(msg, AD.faction_pid(a.faction[u]))

static func _kname(a, u: int) -> String:
	return String(AD.UNITS[a.kind[u]].id).replace("_", " ")

# --- Orders --------------------------------------------------------------------------------------------

## AIR_ORDER {sq, op, x, y}: squad sq's based planes fly `op` ("go", "strike", "scout", "home", "base", "patrol") to tile
## (x, y). All or nothing: "" = done, else the refusal (shown as "Can't order that: ..."). Parked planes take off;
## planes in the air turn to the new mission from where they are. Fuel: out and back (to its home, or to the new home
## for "base") plus RESERVE, from the fuel it has now.
static func order(a, sq: int, op: String, tx: int, ty: int) -> String:
	if sq < 0 or sq >= a.squads.n or a.squads.alive[sq] == 0:
		return "no such squad"
	var o: int = OPS.get(op, 0)
	if o == 0:
		return "unknown air order"
	var mem := PackedInt32Array()
	for u in a.squads.members[sq]:
		if based(a, u) and a.state[u] != AD.St.DOWNED and a.state[u] != AD.St.FREE:
			mem.append(u)
	if mem.is_empty():
		return E_NONE
	mem.sort()
	var pid: int = AD.faction_pid(a.squads.faction[sq])
	if op != "home" and (ty < 0 or ty >= Defs.WORLD_H):
		return E_POINT
	var pt := Vector2i(posmod(tx, Defs.WORLD_W), ty)
	var nb := 0
	if op == "base":
		nb = _airport_at(a, pid, pt)
		if nb == 0:
			return E_NOBASE
		var inc := 0
		for u in mem:
			inc += 1 if a.base[u] != nb else 0
		var ef := berth_refusal(a, _own_airport(a, nb, pid), inc) if inc > 0 else ""
		if ef != "":
			return ef
	if o == OP_STRIKE:
		var armed := false
		for u in mem:
			armed = armed or a.dmg[u] > 0
		if not armed:
			return E_ARMS
	# checks first (all or nothing)
	for u in mem:
		var here := _tile(a, u)
		if op == "home":
			continue     # a plane may always turn for home (or divert on the way)
		if op == "base":
			var nbp := _own_airport(a, nb, pid)
			if (Vessel.leg_len(here, nbp.berth) + RESERVE) * Vehicles.BURN_AIR > a.fuel[u]:
				return E_FUEL_BASE % _kname(a, u)
			continue
		if a.morale[u] < AD.WAVER:
			return E_SHAKEN % _kname(a, u)
		var hp := _own_airport(a, a.base[u], pid)
		if hp.is_empty():
			return E_HOMELESS
		var need := (Vessel.leg_len(here, pt) + Vessel.leg_len(pt, hp.berth) + RESERVE) * Vehicles.BURN_AIR
		if need > a.fuel[u]:
			return E_FUEL % _kname(a, u)
	for u in mem:
		if op == "home":
			if a.vwp[u] != 0:
				_turn_home(a, u)
			continue
		if op == "base":
			a.base[u] = nb
			if a.vwp[u] == 0 and _tile(a, u) == _own_airport(a, nb, pid).berth:
				continue     # already parked there
			if a.vwp[u] == 0:
				_air_board(a, u)     # navy-n10 j: a transport leaving its field takes the troops waiting there
			_take_off(a, u)
			_turn_home(a, u)
			continue
		_take_off(a, u)
		var m := _mid(pt)
		if o == OP_PATROL:
			a.squads.ox[sq] = m.x     # the beat's far end, for the legs after the first
			a.squads.oy[sq] = m.y
		a.gx[u] = m.x
		a.gy[u] = m.y
		a.vwp[u] = o | (PH_OUT << 4)
		a.release_target(u)
	return ""

## The own airport whose berth is within PORT_R of tile t (nearest, lower id on ties); 0 = none.
static func _airport_at(a, pid: int, t: Vector2i) -> int:
	return _nearest_airport(a, pid, t, PORT_R)

static func _take_off(a, u: int) -> void:
	if (a.flags[u] & AD.F_AIRBORNE) != 0:
		return
	a._occ_dec(a.tk[u], a.faction[u])
	a.flags[u] = a.flags[u] | AD.F_AIRBORNE
	a.state[u] = AD.St.MOVE
	a.stand[u] = 0

## Head for home (its base's berth) from wherever it is.
static func _turn_home(a, u: int) -> void:
	a.vwp[u] = OP_HOME | (PH_BACK << 4)
	a.release_target(u)
	var p := _own_airport(a, a.base[u], AD.faction_pid(a.faction[u]))
	if not p.is_empty():
		var m := _mid(p.berth)
		a.gx[u] = m.x
		a.gy[u] = m.y

static func _land(a, u: int) -> void:
	a.vwp[u] = 0
	a.flags[u] = a.flags[u] & ~AD.F_AIRBORNE
	a.state[u] = AD.St.IDLE
	a.release_target(u)
	a.mvt[u] = 0
	a._occ_inc(a.tk[u], a.faction[u])
	if a._ride and a.ships.cargo.has(u):
		a._unload(u, a.tk[u], true)     # navy-n10 j: its riders step off onto the berth and the dry tiles round it

## navy-n10 j: a parked carrying plane (an "air_transport": AD.UNITS "carry" 8) taking off on a re-base boards the
## own foot squads standing within PORT_R of it: whole squads only (every man not down must be able to board: idle or
## moving, on foot, near), lowest squad id first, while they fit its free places. army.board / boardable do the
## boarding, the landing-craft way (off the map, riding, cargo); _land unloads (army._unload); a crash or a shoot-down
## sets them down the sinking way (army._die -> _sdie -> _ssink_riders: ashore near dry land, else lost).
static func _air_board(a, c: int) -> void:
	var cap: int = int(AD.UNITS[a.kind[c]].get("carry", 0))
	if cap <= 0 or a.ships == null:
		return
	cap -= (a.ships.cargo.get(c, PackedInt32Array()) as PackedInt32Array).size()
	var sqs = a.squads
	for sq in sqs.n:
		if cap <= 0:
			break
		if not sqs.is_live(sq) or sqs.faction[sq] != a.faction[c]:
			continue
		var need := 0
		var whole := true
		for v in sqs.members[sq]:
			if a.state[v] == AD.St.DOWNED or a.state[v] == AD.St.FREE:
				continue
			if not a.boardable(c, v, PORT_R):
				whole = false
				break
			need += 1
		if whole and need > 0 and need <= cap:
			cap -= a.board(c, sq, PORT_R)

# --- Tick ----------------------------------------------------------------------------------------------

## Once a tick (army.tick, after the warm pass): every based plane in ascending row order.
static func tick(a) -> void:
	var now: int = a.now
	for u in a._planes:
		var st: int = a.state[u]
		if st == AD.St.FREE:
			continue
		var m: int = a.vwp[u]
		var scan: bool = ((u + now) & (SCAN - 1)) == 0
		# navy-n11: a parked plane off its scan tick has nothing to do (no fuel, no flight, no morale): skip it before
		# the based() call. A knocked-out one still falls below (DOWNED is never skipped). Same result, row for row.
		if m == 0 and not scan and st != AD.St.DOWNED:
			continue
		if not based(a, u):
			continue
		if st == AD.St.DOWNED:
			a._die(u, -1, "shot down")    # a plane knocked out falls: a wreck, its crew bail out (army._die)
			continue
		if scan:
			a.air_morale(u, SCAN)     # navy-n10 h: the crew's nerve, flying or parked (morale.gd)
		if m == 0:
			continue
		if scan and _aa(a, u):
			continue     # navy-af: knocked out by a ship's AA (it falls next tick)
		# fuel: BURN_AIR per tile of flight time (spe SUB a tick), by row phase so a 1/3-tile-a-tick plane burns 1 in 3
		var sp: int = a.spe[u]
		var b: int = (((now + 1 + u) * sp) >> 8) - (((now + u) * sp) >> 8)
		if b > 0:
			a.fuel[u] = maxi(0, a.fuel[u] - b * Vehicles.BURN_AIR)
			if a.fuel[u] <= 0:
				_news(a, u, "A %s ran out of fuel and crashed." % _kname(a, u))
				a._die(u, -1, "crashed")
				continue
		var op := m & 15
		var phs := m >> 4
		if scan:
			_check(a, u, op, phs)
			m = a.vwp[u]
			op = m & 15
			phs = m >> 4
		if phs == PH_STATION:
			_station(a, u, op, scan)
			continue
		# navy-af: a gun plane on patrol takes on enemy planes it meets along its beat (out and back), the _station way
		if op == OP_PATROL and (scan or a.target[u] >= 0) and phs != PH_BACK and (a.flags[u] & AD.F_AA) != 0 and a.dmg[u] > 0 \
				and _engage(a, u, op, scan):
			continue
		if _fly(a, u, a.gx[u], a.gy[u]):
			if phs == PH_BACK:
				var p := _own_airport(a, a.base[u], AD.faction_pid(a.faction[u]))
				if not p.is_empty() and _tile(a, u) == p.berth:
					_land(a, u)
				# else: home is gone and nothing in reach; it circles over the spot until the tank runs dry
			elif op == OP_SCOUT:
				_turn_home(a, u)     # it has seen the point (its vision reveals as it flies): home
			elif op == OP_PATROL:
				_patrol_turn(a, u, phs)
			else:
				a.vwp[u] = op | (PH_STATION << 4)

## Every SCAN ticks: bingo fuel, a lost home (divert), the way home kept on the berth.
static func _check(a, u: int, op: int, phs: int) -> void:
	var pid: int = AD.faction_pid(a.faction[u])
	var here := _tile(a, u)
	var p := _own_airport(a, a.base[u], pid)
	if p.is_empty():
		var nb := _nearest_airport(a, pid, here, a.fuel[u] / Vehicles.BURN_AIR)
		if nb != 0:
			a.base[u] = nb     # (navy-n10: over its berths if it must; an emergency landing takes any field)
			_news(a, u, "A %s's airport is gone; it diverts to another." % _kname(a, u))
			_turn_home(a, u)
		elif phs != PH_BACK:
			a.vwp[u] = OP_HOME | (PH_BACK << 4)     # nowhere to land: it holds its course for home and flies on dry
			a.release_target(u)
		return
	if phs != PH_BACK and a.morale[u] < AD.WAVER:
		# navy-n10 h: the crew's nerve has gone (hit hard, wingmen down, a gun plane flown dry): it breaks off for home
		_news(a, u, "A %s is badly hit and breaks off for home." % _kname(a, u))
		_turn_home(a, u)
		return
	if phs == PH_BACK:
		var m := _mid(p.berth)
		a.gx[u] = m.x
		a.gy[u] = m.y
		return
	if phs == PH_LEG:
		var m := _mid(p.berth)     # the home leg follows the berth (a re-based or diverted home)
		a.gx[u] = m.x
		a.gy[u] = m.y
	if a.fuel[u] <= (Vessel.leg_len(here, p.berth) + RESERVE) * Vehicles.BURN_AIR:
		_news(a, u, "A %s is low on fuel and turns for home." % _kname(a, u))
		_turn_home(a, u)

## navy-n10 i: a patrol reached one end of its beat: at the point it turns back over its home field (PH_LEG); over
## the field it heads out to the point again (the squad's ox, oy). No point kept (the squad is gone): home.
static func _patrol_turn(a, u: int, phs: int) -> void:
	if phs == PH_LEG:
		var sq: int = a.squad[u]
		if sq < 0 or a.squads.ox[sq] < 0:
			_turn_home(a, u)
			return
		a.gx[u] = a.squads.ox[sq]
		a.gy[u] = a.squads.oy[sq]
		a.vwp[u] = OP_PATROL | (PH_OUT << 4)
		return
	var p := _own_airport(a, a.base[u], AD.faction_pid(a.faction[u]))
	if p.is_empty():
		_turn_home(a, u)
		return
	var m := _mid(p.berth)
	a.gx[u] = m.x
	a.gy[u] = m.y
	a.vwp[u] = OP_PATROL | (PH_LEG << 4)

## navy-af: ship AA. On its scan tick a flying plane draws one blow from each hostile shell-gun F_AA row (the
## destroyer) within AA_R of it that is ready and has rounds (army.strike: direct, no shell; no squad order needed,
## like an AA gun; the PvP gates are strike's). The spatial hash round the plane, never all pairs; shooters fire in
## ascending row order (hash order never matters). True = the plane is down.
static func _aa(a, u: int) -> bool:
	# navy-af perf: only the fine chains of the factions hostile to the plane that have rows (spatial.fpres), over the
	# square of fine cells round the AA disc (no isqrt per row); none anywhere = a few bit tests, no allocation
	var sp = a.spatial
	var fu: int = a.faction[u]
	var pm: int = sp.fpres & ~(1 << fu)
	var hm := 0
	var g := 0
	while pm != 0:
		if (pm & 1) != 0 and a.HOS[g * AD.FACTION_MAX + fu] != 0:
			hm |= 1 << g
		pm >>= 1
		g += 1
	if hm == 0:
		return false     # no faction hostile to the plane has a row anywhere
	var now: int = a.now
	var xu: int = a.x[u]
	var yu: int = a.y[u]
	var sh: int = sp.fshift
	var msk: int = sp.fmask
	var bt: int = sp.bits
	var fbt: int = sp.fbits
	var fh: PackedInt32Array = sp.fhead
	var fn: PackedInt32Array = sp.fnxt
	var rs := AA_R * AD.SUB
	var r2 := rs * rs
	var cy0 := (yu - rs) >> sh
	var cy1 := (yu + rs) >> sh
	var cx0 := (xu - rs) >> sh
	var cx1 := (xu + rs) >> sh
	var shot := PackedInt32Array()
	g = 0
	while hm != 0:
		if (hm & 1) != 0:
			var fb := g << fbt
			for cyy in range(cy0, cy1 + 1):
				var row := fb | ((cyy & msk) << bt)
				for cxx in range(cx0, cx1 + 1):
					var w: int = fh[row | (cxx & msk)]
					while w >= 0:
						var fw: int = a.flags[w]
						if (fw & AD.F_AA) != 0 and (fw & Combat.SHELL_FLAGS) != 0 and (fw & AD.F_AIRBORNE) == 0 \
								and a.ready[w] <= now and a.state[w] != AD.St.FREE and a.state[w] != AD.St.DOWNED \
								and (a.ammomax[w] <= 0 or a.ammo[w] > 0):
							var dx: int = Defs.wrap_delta_sub(xu, a.x[w])
							var dy: int = yu - a.y[w]
							if dx * dx + dy * dy <= r2:
								shot.append(w)
						w = fn[w]
		hm >>= 1
		g += 1
	if shot.is_empty():
		return false
	shot.sort()
	for w in shot:
		var dx: int = Defs.wrap_delta_sub(a.x[u], a.x[w])
		var dy: int = a.y[u] - a.y[w]
		a.strike(w, u, dx * dx + dy * dy, false)
		if a.state[u] == AD.St.DOWNED or a.state[u] == AD.St.FREE:
			return true
	return false

## On station: a strike picks and hits targets near its point, going home when none are left or it is dry; a
## fighter holding a point (go) attacks enemy planes near it; anything else holds there.
static func _station(a, u: int, op: int, scan: bool) -> void:
	# (off its scan tick a hold with no target has nothing to engage: _engage would only say false)
	if op == OP_STRIKE or (op == OP_GO and (scan or a.target[u] >= 0) and (a.flags[u] & AD.F_AA) != 0 and a.dmg[u] > 0):
		if _engage(a, u, op, scan):
			return
		if op == OP_STRIKE:
			_turn_home(a, u)     # nothing left there
			return
	_fly(a, u, a.gx[u], a.gy[u])

## The one engage path (a strike or a hold on station, a patrol on its beat): keep or pick a target (picks on scan
## ticks only, a strike every tick), then chase it into gun range and fire. False = no target (the caller flies on).
static func _engage(a, u: int, op: int, scan: bool) -> bool:
	var v: int = a.target[u]
	if v >= 0 and not _victim_ok(a, u, v, op, true):
		v = -1
		a.target[u] = -1
	if v < 0 and (scan or op == OP_STRIKE):
		v = _pick(a, u, op)
		a.target[u] = v
	if v < 0:
		return false
	if a.ammomax[u] > 0 and a.ammo[u] <= 0:
		_turn_home(a, u)     # out of rounds / bombs
		return true
	var dx: int = Defs.wrap_delta_sub(a.x[v], a.x[u])
	var dy: int = a.y[v] - a.y[u]
	var d2 := dx * dx + dy * dy
	var r: int = a.rng[u]
	if d2 > r * r:
		_fly(a, u, a.x[v], a.y[v])
		return true
	if a.ready[u] <= a.now:
		if (a.flags[u] & AD.F_ASM_BOMB) != 0:
			a._fire_shell(u, v, d2)     # bombs: a shell on its spot, splash and PvP settled where it lands
		else:
			a.strike(u, v, d2, false)
	return true

## Where op picks from: a strike STRIKE_R round its point, a hold COVER_R round its point, a patrol COVER_R round
## the plane itself (its beat). SUB centre x, y and radius.
static func _pick_disc(a, u: int, op: int) -> Vector3i:
	if op == OP_PATROL:
		return Vector3i(a.x[u], a.y[u], COVER_R * AD.SUB)
	return Vector3i(a.gx[u], a.gy[u], (STRIKE_R if op == OP_STRIKE else COVER_R) * AD.SUB)

## May u (on op) still go for v: live, hostile, its kind can hit it, not an emplacement, in its pick disc.
## navy-af: a plane already locked by air cover or a patrol (held) is chased while it stays within the chaser's own
## gun range, wherever that leads (a crew breaking off for home can still be shot down); fuel and nerve end the chase.
static func _victim_ok(a, u: int, v: int, op: int, held: bool = false) -> bool:
	if v >= a.n or a.state[v] == AD.St.FREE or a.state[v] == AD.St.DOWNED:
		return false
	if a.HOS[a.faction[u] * AD.FACTION_MAX + a.faction[v]] == 0:
		return false
	var fv: int = a.flags[v]
	if (fv & AD.F_FIXED) != 0:
		return false     # towers and guns: never a plane's target (navy-n10: combat refuses them too)
	if (fv & AD.F_AIRBORNE) != 0:
		if (a.flags[u] & AD.F_AA) == 0:
			return false
	elif op != OP_STRIKE:
		return false     # air cover and patrols: planes only
	if a._ride and a.ships.riding.has(v):
		return false     # aboard a landing craft: off the map
	if held and op != OP_STRIKE:
		var hx: int = Defs.wrap_delta_sub(a.x[v], a.x[u])
		var hy: int = a.y[v] - a.y[u]
		var hr: int = a.rng[u]
		return hx * hx + hy * hy <= hr * hr
	var c := _pick_disc(a, u, op)
	var dx: int = Defs.wrap_delta_sub(a.x[v], c.x)
	var dy: int = a.y[v] - c.y
	return dx * dx + dy * dy <= c.z * c.z

## The nearest fair target to u (lower row on ties), -1 none.
static func _pick(a, u: int, op: int) -> int:
	var out := PackedInt32Array()
	var c := _pick_disc(a, u, op)
	var rc: int = (c.z >> a.spatial.shift) + 1
	var cnt: int = a.spatial.query(c.x, c.y, rc, out)
	var best := -1
	var bd := 1 << 62
	for i in cnt:
		var v := out[i]
		if v == u or not _victim_ok(a, u, v, op):
			continue
		var dx: int = Defs.wrap_delta_sub(a.x[v], a.x[u])
		var dy: int = a.y[v] - a.y[u]
		var d := dx * dx + dy * dy
		if d < bd or (d == bd and v < best):
			bd = d
			best = v
	return best

## One tick's flight toward SUB point (tx, ty): spe SUB on the Chebyshev metric, straight, x wraps. True = there.
static func _fly(a, u: int, tx: int, ty: int) -> bool:
	var ox: int = a.x[u]
	var oy: int = a.y[u]
	var dx: int = Defs.wrap_delta_sub(tx, ox)
	var dy: int = ty - oy
	var m := maxi(absi(dx), absi(dy))
	if m == 0:
		return true
	var sp: int = a.spe[u]
	var nx := tx
	var ny := ty
	var there := m <= sp
	if not there:
		nx = ox + dx * sp / m
		ny = oy + dy * sp / m
	nx = posmod(nx, Defs.WORLD_W_SUB)
	a.x[u] = nx
	a.y[u] = ny
	a.spatial.move(u, nx, ny)
	var k := Defs.tkey(nx >> 8, ny >> 8)
	if k != a.tk[u]:
		a.tk[u] = k
		a.elev[u] = a.los.elev(nx >> 8, ny >> 8)
		a.conc[u] = 0
		if a._ride:
			a.cargo_follow(u)     # navy-n10 j: riders aboard go where it goes
	a.face[u] = Los.dir8(dx, dy)
	a.mvt[u] = a.mvt[u] + 1
	return there

## _sup_home for a plane squad: the outpost bid of the airport every live plane of squad sq is parked on (0 = a home
## airport), or -1 (one is up, or not on an own airport). Parked planes refuel and re-arm there (top_up_units).
static func parked_ob(a, sq: int) -> int:
	var pid: int = AD.faction_pid(a.squads.faction[sq])
	var ob := -1
	for u in a.squads.members[sq]:
		if a.state[u] == AD.St.DOWNED or not based(a, u):
			continue
		if a.vwp[u] != 0 or (a.flags[u] & AD.F_AIRBORNE) != 0:
			return -1
		var p := _own_airport(a, a.base[u], pid)
		if p.is_empty() or _tile(a, u) != p.berth:
			return -1
		if ob < 0:
			ob = int(p.get("ob", 0))
	return ob
