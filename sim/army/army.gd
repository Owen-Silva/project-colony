extends "res://sim/army/morale.gd"
## The army (stage 5, lane A1): facade + the per-tick unit loop. Sim owns one (`sim.army`) and calls
## Army.tick(sim) once per tick after the creatures and before the colony. With no unit rows the tick
## returns at once (cost ~0). Binding surface for lanes A2-A7: sim/army/ARMY_CONTRACT.md.
## Layers (one object, so hot loops read rows as members): units.gd (rows) <- combat.gd (exact maths)
## <- morale.gd (morale, fatigue, routing) <- army.gd (think, move, LOD, commands, save).
## Determinism: no floats, no RNG, ascending ids, ties to the lower id, Dictionaries only as sets/lookups.
## Level of detail: squads near a focus point (hero, colony home, army_focus commands) are HOT (every
## tick); the rest are WARM: the SAME code with dt = WARM_K ticks, spread by id (a unit closing in on its target
## runs hot for the rest of that window, so contact starts on the tick it would hot), so every rule (counters,
## terrain, walls, flanks, ambush, fatigue, ammo, supply, morale) holds in far fights too. COLD (no unit
## rows; marching forces and abstract battles) belongs to lane A4 and uses Army.side_power().

const Spatial = preload("res://sim/army/spatial.gd")
const Squads = preload("res://sim/army/squads.gd")
const OrdersArmy = preload("res://sim/army/orders_army.gd")
const Supply = preload("res://sim/army/supply.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const Ships = preload("res://sim/army/ship.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Air = preload("res://sim/army/air.gd")
const _P_DOCK := 1                  # navy-n5: == defs_transport.gd P_DOCK / P_HARBOUR (port kinds in sim.transport)
const _P_HARBOUR := 2

const MELEE_REACH := AD.MELEE_FALLBACK_RNG * AD.SUB / 10
const WAIT_DIST := 3 * AD.SUB
# v021-ladder2: a closing row walking in (FIGHT, not standing) acts every CLOSE_K-th tick by id phase and walks
# CLOSE_K ticks' worth then (_closing_tick): its blows start at most CLOSE_K - 1 ticks late, never early
const CLOSE_K := 3
## v021-ladder3: target picks per tick before a look re-pick waits 1 tick (_think; the fights' opening mean was ~35)
const PICK_CAP := 32
## v021-ladder5: a look re-pick with a live target scans rows only to that target's distance + REPICK_NEAR (sub units;
## _think, _pick's _pcap; heroes still at full range). In the press the re-picks are rows walking in to their target,
## about half of a battle's picks; the full scan chose a row farther out than this on ~8% of them (l17 bench pick-cap)
const REPICK_NEAR := 3 * AD.SUB

var clock := 0                      # own tick counter when run without a Sim (arena); saved
var occ := {}                       # tile key -> (faction + 1) << 16 | count of standing units (derived); two sides: the lowest faction
var _mix := {}                      # tile key -> men per faction, only where two sides stand on one tile (derived; _occ_mix)
var focus := PackedInt32Array()     # army_focus points of player 0 (SUB x, y pairs); saved
var focus_mp: Array = []            # army_focus points of pids 1.. (index pid - 1, PackedInt32Array); saved when any is set
var lod_force := -1                 # -1 auto; AD.Lod.HOT / WARM forces every squad (tests, arena)
var orders = null                   # OrdersArmy (lane A2): queues, posts, leashes, formation slots; saved when non-empty
var steer = null                    # war-l4 (sim/civs/town_solid.gd): the way through a solid town; null = no fight in one
var defences = null                 # Defences (defences.gd H7, set by the Sim): spike-trap slows; never saved here
var on_dead := Callable()           # barracks.gd B4 (set by the Sim): on_dead.call(u, faction, cause) before the row frees
var veh = null                      # Vehicles (v0.2.1 lane L7): paths, repair, wrecks, bail-out records; saved when non-empty
var ships = null                    # Navy N2 (ship.gd): ships' planned routes, landing craft cargo; saved when non-empty
var dead_by := -1                   # raids.gd H7: the killer row of the unit on_dead reports (-1 none); read inside on_dead only
# derived fast paths (never saved, never hashed; refreshed at the top of tick and on load), so a world without posts or
# trap slows pays no untyped reads per think / pick / step:
var _dg_sea := {}                   # navy-perf: _dry_goal (goal tile, faction) -> [_sea_sig, answer tile or -1, turned-down tiles] (derived, never saved)
var _dg_w = null
var _posts := false                 # some squad may have a post (orders.posted: sticky since creation / load)
var _slows := false                 # defences.has_slows() this tick (slows change only in defences.tick, never mid-army-tick)
var _avoid := false                 # defences.gd H7b: some trap exists this tick (bandits treat armed hostile traps as blocked)
var _blk := false                   # map-command lane: some blockade line is manned (orders.blk_on, after orders.tick)
var profile := false                # arena: time every tick (wall clock; never read by the rules)
var prof_ticks := 0
var prof_sum_us := 0
var prof_worst_us := 0
var n_hot := 0
var n_warm := 0
var _hot := PackedInt32Array()
var _hot_n := 0
var _warm: Array = []               # WARM_K buckets of unit ids (u % WARM_K), ascending
var _planes := PackedInt32Array()   # navy-n3: based plane rows (air.gd flies them; never in _hot / _warm), ascending
var _lists_dirty := true
var _pbuf := PackedInt32Array()
var fac_n := PackedInt32Array()     # live rows per faction (derived)
var _foe := PackedInt32Array()      # 1 if any row hostile to faction f exists (refreshed each tick)
var _fmask := -1                    # bit g: faction g had rows when _foe was last computed
var _wide := false                  # true on the warm pass (think every step, no quarter-rate idle scans)
var _close := PackedInt32Array()    # rows with closing == 1, ascending (derived; see _act and _closing_tick)
var _sdt := 1                       # v021-ladder2: _act's walk-in step covers dt x _sdt ticks (CLOSE_K on a closing row's
                                    # cadence act, else 1; set and reset around that one call, never saved)
var _rp := PackedInt32Array()       # v021-ladder2: a kill's attackers due to re-think, (due tick, row) pairs (saved; see _clear_attackers)
                                    # v021-ladder3: also (due tick, -1 - row) pairs, re-picks put off by the pick budget (_think)
var _npk := 0                       # v021-ladder3: target picks so far this tick (0 between ticks: reset at both ends of tick; never saved)
var _fp := false                    # v021-ladder3: true while _rethink_due runs a put-off re-pick (the pick runs whatever the budget)
var _pcap := 0                      # v021-ladder5: _pick scans rows only this far (sub units) when > 0 (set round a call; never saved)
var _sighted := false              # war-l4: _pick leaves out who this row can't see (a melee row: who stands behind a house); same
var _swim_live := false             # some row is in water or still getting its breath back (_breath_tick runs)
var _stx := 0                       # _step's target (SUB): _enter weighs a swim toward it before wading in
var _sty := 0
var _sroute := false               # Navy N2: some ship has a planned route (ships.route non-empty; derived)
var _ride := false                 # Navy N2: some soldier rides a landing craft (ships.riding non-empty; derived)
var _smoved := 0                   # Navy N2: SUB sailed by the current _sfollow (set by _sgo)
var _sarr := false                 # Navy N2: the last _sgo reached its point

func _init() -> void:
	# the fine-hash scans (morale's local power, suppression) are exact only out to 8 tiles
	assert(AD.LOCAL_R <= 8 * AD.SUB and AD.SUPP_RADIUS <= 8 * AD.SUB, "LOCAL_R / SUPP_RADIUS beyond the fine hash's 8 tiles")
	los = Los.new()
	spatial = Spatial.new(SP_SHIFT, SP_BITS)
	assert(spatial.shift == SP_SHIFT and spatial.bits == SP_BITS and spatial.mask == SP_MASK and spatial.fshift == SP_FSHIFT
			and spatial.fmask == SP_FMASK and spatial.fbits == SP_FBITS, "combat.gd SP_* constants out of step with spatial.gd")
	squads = Squads.new()
	orders = OrdersArmy.new()
	supply = Supply.new()          # wire-c H1 (combat.gd member): squads' food / ammo, army turret rows' rounds
	supply.attach_squads(squads)   # supply writes squads.hungry / squads.food (morale reads hungry: H6, no morale_bp)
	supply.attach_army(self)       # wire-d4: army turret rows' owner / tile / ammo mirror (weak ref)
	veh = Vehicles.new()
	ships = Ships.new()
	for i in AD.WARM_K:
		_warm.append(PackedInt32Array())
	fac_n.resize(AD.FACTION_MAX)
	fac_n.fill(0)
	_hb.resize(AD.FACTION_MAX)
	_foe.resize(AD.FACTION_MAX)
	_foe.fill(0)

## Bind to a Sim (world, difficulty, hero). The arena calls attach_world(world) instead.
func attach(s) -> void:
	sim = s
	attach_world(s.world)
	difficulty = s.difficulty

func attach_world(w) -> void:
	los.world = w
	if w != null and "chunk_holders" in w:
		w.chunk_holders.append(weakref(los))     # lane look-pure: World.drop_chunks
	walk_pct = PlanetRules.of(w).walk_pct   # lane planet-rules: gravity (units.gd alloc)

## The walls layer (lane A3) or any object with the "Walls hook" methods; null = none.
func set_walls(w) -> void:
	los.walls = w
	walls_by = w != null and w.has_method("damage_by")

func is_empty() -> bool:
	return live == 0

# --- Rows ---------------------------------------------------------------------------------------------

## Spawn a unit of kind `k` (index into ArmyDefs.UNITS, or its id string) for faction `fac` at SUB (px, py),
## optionally into squad `sq`. Returns the unit id.
func spawn(k, fac: int, px: int, py: int, sq: int = -1) -> int:
	var ki: int = k if typeof(k) == TYPE_INT else AD.kind_index(String(k))
	assert(ki >= 0)
	px = posmod(px, Defs.WORLD_W_SUB)
	var u := alloc(ki, fac, px, py)
	spatial.ensure(n)
	spatial.insert(u, px, py, fac)
	var tx := px >> 8
	var ty := py >> 8
	tk[u] = Defs.tkey(tx, ty)
	elev[u] = los.elev(tx, ty)
	conc[u] = los.conceal(tx, ty)
	if los.tile(tx, ty) == Defs.Terrain.WATER and mover[u] != AD.Mover.SHIP and mover[u] != AD.Mover.FLY:   # (Navy N2: a ship floats, never swims; navy-n3: nor a plane)
		wet[u] = 1
		_swim_live = true
	_occ_inc(tk[u], fac)
	fac_n[fac] += 1
	if sq >= 0 and squads.is_live(sq):
		squad[u] = sq
		squads.add(sq, u)
		lod[u] = squads.lod[sq] if lod_force < 0 else lod_force    # forced (tests, arena): from the first tick
		_pick_leader(sq)
		if AD.is_player(fac) and not supply.has_squad(sq):
			supply.add_squad(sq, _sup_now())   # wire-c H2: player squads (raid parties / bandits stay untracked)
	if (flags[u] & AD.F_FIXED) != 0 and ammomax[u] > 0:
		supply.add_turret(SUP_ROW + u, _sup_now(), {"ammo": ammomax[u]})   # wire-c H4: army turret rows' rounds
		_sup_tu = true
	if (flags[u] & (AD.F_VEHICLE | AD.F_REPAIR)) != 0:
		veh.dirty = true
	_lists_dirty = true
	return u

## The tick supply stamps a change made outside Army.tick with (commands, spawns, kills between ticks).
func _sup_now() -> int:
	return int(sim.tick) if sim != null else clock

## Remove a unit row now (no casualty effects). Lanes use it for discharge and garrison hand-offs.
func kill(u: int) -> void:
	if is_live(u):
		_die(u, -1, "removed")

func _die(u: int, by: int, cause: String) -> void:
	if not is_live(u):
		return
	if _ride or _sroute:
		_sdie(u, cause)     # Navy N2: a rider back on the map first; a sinking craft's riders ashore or lost; its route
	_clear_attackers(u)
	release_target(u)
	if state[u] != AD.St.DOWNED and not _aloft(u):
		_occ_dec(tk[u], faction[u])
	spatial.remove(u)
	if _sup_tu and (flags[u] & AD.F_FIXED) != 0:
		supply.remove_turret(SUP_ROW + u)   # wire-c H4 (row ids are reused)
	var sq := squad[u]
	if sq >= 0:
		var led: bool = squads.leader[sq] == u
		squads.remove(sq, u)
		if squads.size(sq) == 0:
			supply.remove_squad(sq)   # wire-c H2: before destroy (squad ids are reused lowest-first)
			squads.destroy(sq)
			if orders != null:
				orders.clear(sq)
		else:
			_pick_leader(sq)
			if led:
				squads.lead_t[sq] = now
		_why("dead", sq, 0, "a %s died (%s)" % [AD.UNITS[kind[u]].id, cause])
	if by >= 0 and is_live(by):
		xp[by] += 10
	fac_n[faction[u]] -= 1
	if (flags[u] & (AD.F_VEHICLE | AD.F_REPAIR | AD.F_CREW)) != 0:
		veh.on_dead(self, u, now, cause)   # v0.2.1 L7: wreck, bail-out record (lane L5 spawns the crew)
		if (mover[u] == AD.Mover.SHIP or mover[u] == AD.Mover.FLY) and cause != "removed":
			_ssink_crew(u)     # navy-n3: a plane's crew bail out the same way. navy-n5b: a sunk ship's crew wade ashore or are lost, never left on the water
	if on_dead.is_valid():
		dead_by = by   # raids.gd H7: the Sim credits a fallen camp to the last hitter
		on_dead.call(u, faction[u], cause)   # barracks.gd B4: a soldier who dies leaves its colony's pop
		dead_by = -1
	free_row(u)

## navy-n3: a based plane in the air holds no tile in occ (air.gd).
func _aloft(u: int) -> bool:
	return (flags[u] & AD.F_AIRBORNE) != 0 and base[u] != 0

func _down(v: int, by: int) -> void:
	if _ride:
		if ships.riding.has(v):
			_sland(v)    # Navy N2: a rider struck down falls out where the craft is
		elif ships.cargo.has(v):
			_unload(v, tk[v], los.tile(x[v] >> 8, y[v] >> 8) != Defs.Terrain.WATER)   # a craft knocked out
	var sq := squad[v]
	if sq >= 0:
		squads.cas[sq] += AD.CASUALTY_MORALE
		# losing the leader shakes the squad; the man who only just took over from a fallen one is not yet "the
		# leader" to them (his fall is one more casualty), so a line whose end keeps losing leaders does not cascade
		if squads.leader[sq] == v and (squads.lead_t[sq] < 0 or now - squads.lead_t[sq] >= AD.LEADER_SETTLE):
			shock_squad(sq, AD.LEADER_DEATH_SHOCK)
			_why("leader", sq, AD.LEADER_DEATH_SHOCK, "squad %d lost its leader" % sq)
	if AD.is_player(faction[v]) and state[v] != AD.St.DOWNED:
		_clear_attackers(v)
		release_target(v)
		if not _aloft(v):
			_occ_dec(tk[v], faction[v])
		state[v] = AD.St.DOWNED
		down_t[v] = now
		hp[v] = 0
		hpf[v] = 0
		stand[v] = 0
		if sq >= 0:
			if squads.leader[sq] == v:
				_pick_leader(sq)
				squads.lead_t[sq] = now
			_why("down", sq, 0, "a %s was knocked out" % AD.UNITS[kind[v]].id)
	else:
		_die(v, by, "killed")

## Everyone targeting v drops it (melee attackers are adjacent, shooters within 2 cells = 16+ tiles; a far
## chaser notices at its next think because the slot check below fails).
func _clear_attackers(v: int) -> void:
	var head: PackedInt32Array = spatial.head
	var nxt: PackedInt32Array = spatial.nxt
	var sh: int = SP_SHIFT
	var msk: int = SP_MASK
	var bt: int = SP_BITS
	var cx := x[v] >> sh
	var cy := y[v] >> sh
	var ws := PackedInt32Array()
	for oy in 5:
		var row := ((cy + oy - 2) & msk) << bt
		for ox in 5:
			var w := head[row | ((cx + ox - 2) & msk)]
			while w >= 0:
				if target[w] == v:
					release_target(w)
					stand[w] = 0
					ws.append(w)
				w = nxt[w]
	# its attackers look for the next foe at once (not at their next think slice): hot and warm units alike, so
	# the side that is winning does not stand idle for a slice after every kill; each thinks at its own detail
	# (a kill can come from the hot loop, a closing row or the warm pass; closing rows think as hot ones)
	# lockstep-audit: think in id order, not chain order (a cell's chain is newest-arrival first while running but
	# id order after a load rebuilds it, so a loaded game gave the first free melee slot to another attacker)
	# v021-ladder2: spread over 3 ticks by id: w % 3 == 0 thinks now, the rest 1 or 2 ticks on (_rethink_due, at the
	# top of that tick), so a kill's re-picks do not all land on its own tick (a 2000-unit battle's slowest ticks
	# were the ones with 4+ kills, ~8 attackers each). Each attacker still re-picks within 2 ticks of the kill.
	ws.sort()
	var wd := _wide
	for w in ws:
		if state[w] == AD.St.FIGHT:
			var d := w % 3
			if d != 0:
				_rp.append(now + d)
				_rp.append(w)
				continue
			_wide = lod[w] == AD.Lod.WARM and closing[w] == 0
			_think(w)
	_wide = wd

## v021-ladder2: the kill re-thinks due by this tick (_clear_attackers), in id order, each at its own detail. One that
## already took a new target on its own think slice, or left the fight, has nothing to do.
## v021-ladder3: then the re-picks the pick budget put off last tick (_think), in id order, each at its own detail:
## the row re-thinks and picks whatever the budget (_fp), so a re-pick is never more than 1 tick late.
func _rethink_due() -> void:
	var due := PackedInt32Array()
	var dp := PackedInt32Array()
	var keep := PackedInt32Array()
	var i := 0
	while i < _rp.size():
		if _rp[i] <= now:
			var w := _rp[i + 1]
			if w >= 0:
				due.append(w)
			else:
				dp.append(-1 - w)
		else:
			keep.append(_rp[i])
			keep.append(_rp[i + 1])
		i += 2
	_rp = keep
	due.sort()
	var wd := _wide
	for w in due:
		if w < n and state[w] == AD.St.FIGHT and target[w] == -1:
			_wide = lod[w] == AD.Lod.WARM and closing[w] == 0
			_think(w)
	if dp.size() > 0:
		dp.sort()
		_fp = true
		for w in dp:
			if w < n and state[w] == AD.St.FIGHT:
				_wide = lod[w] == AD.Lod.WARM and closing[w] == 0
				_think(w)
		_fp = false
	_wide = wd

## The leader: highest rank, then the man nearest the squad's middle (model 4.4: he holds the centre, where a
## line's ends and corners do not expose him), ties to the HIGHER id (the back rank: target ties go to lower ids).
func _pick_leader(sq: int) -> void:
	var mem: PackedInt32Array = squads.members[sq]
	var top := -1
	var cnt := 0
	var sx := 0
	var sy := 0
	var x0 := -1
	for w in mem:
		if state[w] == AD.St.DOWNED or state[w] == AD.St.FREE:
			continue
		if x0 < 0:
			x0 = x[w]
		top = maxi(top, rank[w])
		sx += Defs.wrap_delta_sub(x[w], x0)
		sy += y[w]
		cnt += 1
	var best := -1
	if cnt > 0:
		var mx := x0 + sx / cnt
		var my := sy / cnt
		var bd := 0
		for w in mem:
			if state[w] == AD.St.DOWNED or state[w] == AD.St.FREE or rank[w] != top:
				continue
			var dx := Defs.wrap_delta_sub(x[w], mx)
			var dy := y[w] - my
			var d := dx * dx + dy * dy
			if best < 0 or d <= bd:
				best = w
				bd = d
	squads.leader[sq] = best

func _occ_inc(k: int, fac: int) -> void:
	var o: int = occ.get(k, 0)
	if o != 0 and ((o >> 16) != fac + 1 or _mix.has(k)):
		_occ_mix(k, fac, 1)
		return
	occ[k] = (((fac + 1) << 16) | 1) if o == 0 else o + 1

## Two sides on one tile (a man set down where a foe stands: a spawn, a landing, a step out of a tower): the tile is
## counted by faction. It used to stay with whoever came first, also after he fell, so his foes could not step onto it;
## a loaded game counts by id and let them. Whose tile it is now follows from who stands there, not from who came when.
func _occ_mix(k: int, fac: int, by: int) -> void:
	var m := PackedInt32Array()
	if _mix.has(k):
		m = _mix[k]
	else:
		var o: int = occ[k]
		m.resize(AD.FACTION_MAX)
		m[(o >> 16) - 1] = o & 0xffff
	m[fac] = maxi(0, m[fac] + by)
	var cnt := 0
	var sides := 0
	var low := -1
	for f in AD.FACTION_MAX:
		if m[f] > 0:
			cnt += m[f]
			sides += 1
			if low < 0:
				low = f
	if sides > 1:
		_mix[k] = m
	else:
		_mix.erase(k)
	if cnt > 0:
		occ[k] = ((low + 1) << 16) | cnt
	else:
		occ.erase(k)

func _occ_dec(k: int, fac: int) -> void:
	var o: int = occ.get(k, 0)
	if o == 0:
		return
	if not _mix.is_empty() and _mix.has(k):
		_occ_mix(k, fac, -1)
		return
	o -= 1
	if (o & 0xffff) == 0:
		occ.erase(k)
	else:
		occ[k] = o

# --- Tick ---------------------------------------------------------------------------------------------

## The squad's front (once a second): from the middle of its fighting men toward the middle of the foes they fight
## (front_x/front_y, a raw SUB vector; `front` is its Los.dir8, -1 = not met a foe yet). Unchanged while nobody
## fights. From it: where the line's back is (_behind_line), which foe squads stand on another squad's back, and
## whether this squad is caught between two fires.
## A target that fell since his last think is no foe any more: its row is free, a save does not hold where it lay, and a
## loaded world read (0, 0) there and turned the squad's front to the corner of the map.
func _squad_front(sq: int) -> void:
	var cnt := 0
	var sx := 0
	var sy := 0
	var tx := 0       # targets of all fighting men
	var ty := 0
	var tn := 0
	var ax := 0       # targets ahead of the men facing them (the current front), when it is known
	var ay := 0
	var an := 0
	var x0 := -1
	var known: bool = squads.front[sq] >= 0
	var hx: int = squads.front_x[sq]
	var hy: int = squads.front_y[sq]
	for w in squads.members[sq]:
		var v := target[w]
		if state[w] != AD.St.FIGHT or v < 0 or state[v] == AD.St.FREE:
			continue
		if x0 < 0:
			x0 = x[w]
		var wx := Defs.wrap_delta_sub(x[w], x0)
		var vx := Defs.wrap_delta_sub(x[v], x0)
		sx += wx
		sy += y[w]
		tx += vx
		ty += y[v]
		tn += 1
		if known and (vx - wx) * hx + (y[v] - y[w]) * hy > 0:
			ax += vx
			ay += y[v]
			an += 1
		cnt += 1
	if cnt == 0:
		squads.span[sq] = -1
		squads.flank[sq] = 0
		return
	if an > 0:
		tx = ax     # the foes it faces: a hammer on its back does not turn its front round
		ty = ay
		tn = an
	# the front turns only while those foes stand clearly on one side of it (a tile or more from its middle): a
	# squad that has wrapped round its foes keeps the front it had, so it never takes the foes it surrounds for a back
	var ddx := tx / tn - sx / cnt
	var ddy := ty / tn - sy / cnt
	if ddx * ddx + ddy * ddy >= AD.SUB * AD.SUB:
		squads.front[sq] = Los.dir8(ddx, ddy)
		squads.front_x[sq] = ddx
		squads.front_y[sq] = ddy
	var mx := posmod(x0 + sx / cnt, Defs.WORLD_W_SUB)
	var my := sy / cnt
	squads.mid_x[sq] = mx
	squads.mid_y[sq] = my
	# this squad as a body on a foe squad's back (its middle behind that squad's line) with its men closing on that
	# squad's men: the foe squad knows it has enemies at its back (two fires below). A few men of the squad it fights
	# head on who slipped round an end or through its ranks are not that (their squad's middle is in front).
	for w in squads.members[sq]:
		var v := target[w]
		if state[w] != AD.St.FIGHT or v < 0 or state[v] == AD.St.FREE:
			continue
		var t := squad[v]
		if t < 0 or t == sq or now - squads.rear_t[t] < AD.MORALE_TICKS:
			continue
		var dvx := Defs.wrap_delta_sub(x[v], x[w])
		var dvy := y[v] - y[w]
		if dvx * dvx + dvy * dvy <= AD.REAR_NEAR * AD.REAR_NEAR and _behind_line(t, x[w], y[w], v) and _behind_line(t, mx, my, v):
			squads.rear_t[t] = now
	if squads.front[sq] < 0:
		return
	var fx: int = squads.front_x[sq]
	var fy: int = squads.front_y[sq]
	var f2 := fx * fx + fy * fy
	var half2 := (AD.SUB / 2) * (AD.SUB / 2) * f2     # half a tile, squared, in the front vector's scale
	var span := 0
	for w in squads.members[sq]:
		if state[w] == AD.St.FIGHT:
			span = maxi(span, absi(Defs.wrap_delta_sub(x[w], mx) * -fy + (y[w] - my) * fx))
	# a line has a back only while the foes it fights stand ahead of its middle (over half a tile)
	var ahead := ddx * fx + ddy * fy
	squads.span[sq] = span if ahead > 0 and ahead * ahead > half2 else -1
	# caught between two fires: its men fight foes ahead of its line (within REAR_NEAR) while a foe squad is on its
	# back (above) or one of its men was lately struck from behind the line by such a squad (combat.gd strike sets
	# rear_t too; a blow on a man's back before the squad has a front is his alone). Closed ranks face every way
	# and are never caught so.
	var two := 0
	if squads.span[sq] >= 0 and FORM_T[squads.form[sq] * FT_N + FT_ALLR] == 0:
		var fore := false
		for w in squads.members[sq]:
			if state[w] != AD.St.FIGHT:
				continue
			var v := target[w]
			if v >= 0 and state[v] != AD.St.FREE:
				var dvx := Defs.wrap_delta_sub(x[v], x[w])
				var dvy := y[v] - y[w]
				var p := Defs.wrap_delta_sub(x[v], mx) * fx + (y[v] - my) * fy
				fore = p > 0 and p * p > half2 and dvx * dvx + dvy * dvy <= AD.REAR_NEAR * AD.REAR_NEAR
				if fore:
					break
		two = 1 if fore and now - squads.rear_t[sq] <= AD.FLANK_MEMORY else 0
	if two != 0 and squads.flank[sq] == 0:
		shock_squad(sq, AD.TWO_FIRES_SHOCK)     # the moment it finds foes on its back while pinned in front
		_why("flanked", sq, AD.TWO_FIRES_SHOCK, "squad %d caught between two fires" % sq)
	squads.flank[sq] = two

## Is a foe at SUB (ax, ay) behind squad sq's line, for its member w? On w's far side from the squad's front,
## behind the line's middle by over half a tile, and across the line within its width plus half a tile (round its
## back, not round one end of it, nor ahead of a man who pushed past the enemy's line). False while the line has no
## back (squads.span < 0: it has not met a foe, or the foes it fights are not ahead of it).
func _behind_line(sq: int, ax: int, ay: int, w: int) -> bool:
	var sp: int = squads.span[sq]
	if sp < 0:
		return false
	var fx: int = squads.front_x[sq]
	var fy: int = squads.front_y[sq]
	if Defs.wrap_delta_sub(ax, x[w]) * fx + (ay - y[w]) * fy >= 0:
		return false
	var px := Defs.wrap_delta_sub(ax, squads.mid_x[sq])
	var py: int = ay - squads.mid_y[sq]
	var half2 := (AD.SUB / 2) * (AD.SUB / 2) * (fx * fx + fy * fy)
	var p := px * fx + py * fy
	if p >= 0 or p * p <= half2:
		return false
	var c := absi(px * -fy + py * fx) - sp
	return c <= 0 or c * c <= half2

## Bit g of ally_mask[f] = g is an ally of player faction f (sim.gd _rel_sync, with the tables below). Derived, never
## saved; empty = nobody has an ally. vehicles.gd path_version() reads it.
var ally_mask := PackedInt32Array()

## relations.gd H3 (wire-b): swap this army's hostility tables (sim.gd _rel_sync, on a relations.matrix_key change).
## HOS[a * FACTION_MAX + b] = relations.hostile(a, b, t); HOSM[a] bit b = b != a and relations.may_target(a, b, t).
## Empty arrays = back to the AD.hostile defaults. _foe is recomputed on the next tick.
func set_hostility(hos: PackedByteArray, hosm: PackedInt32Array) -> void:
	HOS = hos if not hos.is_empty() else HOS0
	HOSM = hosm if not hosm.is_empty() else HOSM0
	_fmask = -1

func tick(s) -> void:
	if live == 0:
		return
	var t0 := Time.get_ticks_usec() if profile else 0
	if s != null:
		sim = s
		now = s.tick
		difficulty = s.difficulty
		var night: bool = s.is_night()
		var storm: bool = s.storm_t > 0
		env_sight_pct = (AD.NIGHT_SIGHT_PCT if night else 100) * (AD.STORM_SIGHT_PCT if storm else 100) / 100
		env_ranged_hit = (AD.NIGHT_HIT if night else 0) + (AD.STORM_HIT if storm else 0)
		env_sun = s.sun_on or s.weather_on   # lane sun-l1: night by each unit's longitude (combat.gd sun_sight / sun_hit)
		if env_sun:
			sun_arc(int(s.day_time))
			var ss: int = AD.STORM_SIGHT_PCT if storm else 100
			var sh: int = AD.STORM_HIT if storm else 0
			_sun_sight_d = ss
			_sun_sight_n = AD.NIGHT_SIGHT_PCT * ss / 100
			_sun_hit_d = sh
			_sun_hit_n = AD.NIGHT_HIT + sh
		env_wx = s.weather_on   # lane sun-l3: each unit's weather cell (combat.gd wx_sight / wx_hit)
		if env_wx:
			wx_env(s, night)
	else:
		now = clock
	clock = now + 1
	if orders != null:
		orders.tick(self, now)     # queues: returns at once while no squad was ever queued an order or given a post
		_posts = orders.posted     # after orders.tick (it may leave a post behind)
		_blk = orders.blk_on       # manned blockade lines (orders.tick rebuilds them when one starts / lifts)
	else:
		_posts = false
		_blk = false
	supply.tick(now)               # wire-c H1: the away squads' slice (returns at once with none away)
	_slows = defences != null and defences.has_slows()
	_avoid = defences != null and not defences.r_key.is_empty()   # (traps are added/removed by commands, never mid-tick)
	los.begin_tick()
	if veh.busy(self):
		veh.tick(self, now)        # v0.2.1 L7: queued vehicle paths (<= 4 a tick), mechanics' repairs once a second
	if shells_n > 0:
		shells_step()              # v0.2.1 L6: shells due this tick land (before the lists: a kill frees its row)
	var fm := 0
	for g in AD.FACTION_MAX:
		if fac_n[g] > 0:
			fm |= 1 << g
	if fm != _fmask:
		# _foe depends only on which factions have rows: recomputed when that set changes
		_fmask = fm
		for f in AD.FACTION_MAX:
			var any := 0
			for g in AD.FACTION_MAX:
				if (fm & (1 << g)) != 0 and HOS[f * AD.FACTION_MAX + g] != 0:   # (relations.gd H3: this army's table)
					any = 1
					break
			_foe[f] = any
	if now % AD.LOD_TICKS == 0:
		_classify()
	if _lists_dirty:
		_rebuild_lists()
	_npk = 0
	if _rp.size() > 0:
		_rethink_due()     # v021-ladder2: the last 2 ticks' kills' staggered attackers (v021-ladder3: and put-off re-picks)
	var ph := now & ((1 << AD.THINK_SHIFT) - 1)
	# v021-ladder4: morale on a MORALE_K-second phase by id (u mod 60 == now mod 60, secs = MORALE_K): half the rows
	# per tick, each with the rates of 2 s. The dense opening of a 2000-unit battle paid ~1.9 ms a tick for it
	var mper := AD.MORALE_TICKS * AD.MORALE_K
	var mph := now % mper
	var fa_on := not _fa.is_empty()     # v0.2.1 L6: some squad has a FIRE_AREA tile (else one bool per row)
	for i in _hot_n:
		var u := _hot[i]
		var st := state[u]
		if st == AD.St.FREE:
			continue
		if u % mper == mph:
			morale_tick(u, AD.MORALE_K)
			st = state[u]
		if st == AD.St.ROUT:
			# _think returns at once for a router; _act's ROUT case, inline (one already at its goal changes nothing)
			if x[u] != gx[u] or y[u] != gy[u]:
				_step(u, gx[u], gy[u], 1)
			continue
		if st == AD.St.DOWNED or st == AD.St.FREE:
			continue
		if (u & ((1 << AD.THINK_SHIFT) - 1)) == ph:
			_think(u)
			st = state[u]
		if fa_on and (st == AD.St.IDLE or st == AD.St.MOVE) and (flags[u] & AREA_FIRE_FLAGS) != 0 and fire_area_act(u):
			continue     # v0.2.1 L6: in range of its FIRE_AREA tile: shelling it (or reloading)
		# IDLE rows (and GARRISON rows with no target) do nothing this tick (nor would _act for a row _think left DOWNED or FREE)
		if st == AD.St.FIGHT:
			if stand[u] == 1:
				if ready[u] > now:
					continue
			elif target[u] >= -1 and brk[u] < 0:
				# v021-ladder3: walking in (or waiting out of the press, or holding with no blow in reach), exactly as a
				# closing row (_closing_tick, v021-ladder2): it acts on every CLOSE_K-th tick, by id phase, and walks
				# CLOSE_K ticks' worth then (_sdt); its first blow comes at most CLOSE_K - 1 ticks after it would have,
				# never before, and once it stands and strikes it is back on the every-tick path. Drawn smoothly only with
				# the army_view hook that draws a row's step over the ticks since its last one (handoffs/v021-ladder3.md)
				if (u + now) % CLOSE_K != 0:
					continue
				_sdt = CLOSE_K
				_act(u, 1)
				_sdt = 1
				continue
			_act(u, 1)
		elif st == AD.St.MOVE:
			# _act's MOVE case, inline
			if _sroute and mover[u] == AD.Mover.SHIP and ships.route.has(u):
				# Navy N2: a ship on a planned route sails on its SHIP_K phase only, SHIP_K ticks' worth (_sfollow;
				# _step -> _vstep's dispatch inline: an empty tank stands still)
				if (u + now) % Ships.SHIP_K == 0 and (fuelmax[u] <= 0 or fuel[u] > 0) and _sfollow(u, gx[u], gy[u], Ships.SHIP_K):
					state[u] = AD.St.IDLE
				continue
			if _step(u, gx[u], gy[u], 1):
				state[u] = AD.St.IDLE
		elif st == AD.St.ROUT and (x[u] != gx[u] or y[u] != gy[u]):
			_step(u, gx[u], gy[u], 1)
		elif st == AD.St.GARRISON and target[u] >= 0 and not (stand[u] == 1 and ready[u] > now):
			_act_garrison(u, 1)
	if _close.size() > 0:
		_closing_tick()
	_wide = true
	var bucket: PackedInt32Array = _warm[now % AD.WARM_K]
	# warm morale: one step in 2 * MORALE_K (every MORALE_K s, as hot rows), by id, with the rates of MORALE_K s
	var wmk := 2 * AD.MORALE_K
	var wmph := (now / AD.WARM_K) % wmk
	for u in bucket:
		var st := state[u]
		if st == AD.St.FREE or lod[u] != AD.Lod.WARM:
			continue
		if u % wmk == wmph:
			morale_tick(u, AD.MORALE_K)
			st = state[u]
		if st == AD.St.DOWNED or st == AD.St.FREE:
			continue
		if st == AD.St.ROUT and x[u] == gx[u] and y[u] == gy[u]:
			continue     # a router at its goal: _think returns at once and _act would change nothing
		_think(u)
		if state[u] != AD.St.IDLE or (fa_on and (flags[u] & AREA_FIRE_FLAGS) != 0):
			_act(u, AD.WARM_K)     # (an IDLE indirect gun on a FIRE_AREA order shells from _act's head)
	_wide = false
	if not _planes.is_empty():
		Air.tick(self)     # navy-n3: based planes fly, fight, land and crash (air.gd)
	if _swim_live:
		_breath_tick()
	var sph := now % AD.MORALE_TICKS
	for sq in range(sph, squads.n, AD.MORALE_TICKS):
		if squads.alive[sq] != 0:
			squads.second(sq, 1)
			_squad_front(sq)
			if AD.is_player(squads.faction[sq]):
				_sup_home(sq)
	_npk = 0     # v021-ladder3: 0 between ticks, so a loaded game counts picks made outside tick the same way
	if profile:
		var dt_us := Time.get_ticks_usec() - t0
		prof_ticks += 1
		prof_sum_us += dt_us
		if dt_us > prof_worst_us:
			prof_worst_us = dt_us

## Warm rows closing in (_act) run as hot rows for the rest of their window: think on the hot slice and act every
## tick, exactly as the hot loop (the warm pass acted the window's first tick; morale stays on the warm step). A row
## leaves on its own warm step (it thinks there and _act decides anew), or once it is down, freed or no longer WARM.
func _closing_tick() -> void:
	var b := now % AD.WARM_K
	var ph := now & ((1 << AD.THINK_SHIFT) - 1)
	var j := 0
	for i in _close.size():
		var u := _close[i]
		var st := state[u]
		if closing[u] == 0 or st == AD.St.FREE or st == AD.St.DOWNED or lod[u] != AD.Lod.WARM or u % AD.WARM_K == b:
			closing[u] = 0
			continue
		_close[j] = u
		j += 1
		if (u & ((1 << AD.THINK_SHIFT) - 1)) == ph:
			_think(u)
			st = state[u]
		if st == AD.St.IDLE or st == AD.St.GARRISON:
			continue
		if st == AD.St.FIGHT:
			if stand[u] == 1:
				if ready[u] > now:
					continue
			elif target[u] >= -1 and brk[u] < 0:
				# v021-ladder2: walking in (or waiting out of the press, or holding with no blow in reach): it acts on every
				# CLOSE_K-th tick, by id phase, and walks CLOSE_K ticks' worth then (_sdt). Its first blow comes at most
				# CLOSE_K - 1 ticks after a hot row's would, never before (it strikes one tick's blows, dt = 1); once it
				# stands and strikes it is back on the every-tick path above. (A hero target or a wall to break: every
				# tick, as before.) Drawn smoothly only with the army_view hook that draws a warm row's step over the
				# ticks since its last one (handoffs/v021-ladder2.md, Hooks)
				if (u + now) % CLOSE_K != 0:
					continue
				_sdt = CLOSE_K
				_act(u, 1)
				_sdt = 1
				continue
		if st == AD.St.ROUT or st == AD.St.MOVE:
			if st == AD.St.MOVE:
				if _step(u, gx[u], gy[u], 1):
					state[u] = AD.St.IDLE
			elif x[u] != gx[u] or y[u] != gy[u]:
				_step(u, gx[u], gy[u], 1)
			continue
		_act(u, 1)
	_close.resize(j)

## Mark warm row u closing (the list stays ascending, so a loaded game acts the rows in the same order).
func _set_closing(u: int) -> void:
	closing[u] = 1
	var i := _close.bsearch(u)
	if i >= _close.size() or _close[i] != u:
		_close.insert(i, u)

func _rebuild_lists() -> void:
	_lists_dirty = false
	if _hot.size() < n:
		_hot.resize(n)
	_hot_n = 0
	for b in AD.WARM_K:
		_warm[b] = PackedInt32Array()
	n_hot = 0
	n_warm = 0
	_close = PackedInt32Array()
	_planes = PackedInt32Array()
	for u in n:
		if state[u] == AD.St.FREE:
			continue
		if mover[u] == AD.Mover.FLY and base[u] != 0:
			_planes.append(u)     # navy-n3: flown by air.gd, not by think / act
			continue
		if _ride and ships.riding.has(u):
			continue     # Navy N2: a soldier aboard a landing craft is off the map until it lands
		if closing[u] != 0:
			_close.append(u)
		if lod[u] == AD.Lod.HOT:
			_hot[_hot_n] = u
			_hot_n += 1
			n_hot += 1
		else:
			var b: PackedInt32Array = _warm[u % AD.WARM_K]
			b.append(u)
			_warm[u % AD.WARM_K] = b
			n_warm += 1

## Once a second: which squads run at full detail. HOT = within HOT_RADIUS of a focus point, nearest
## first, until HOT_MAX_UNITS; everything else WARM. No focus points (bare arena) = all HOT.
func _classify() -> void:
	var pts := PackedInt32Array()
	if sim != null:
		# every present player's hero, every colony's home, then every player's focus list (pid order)
		var ps: Array = sim.players
		for pid in ps.size():
			var p = ps[pid]
			if p.present:
				pts.append(p.hero.x); pts.append(p.hero.y)
			if p.colony != null:
				pts.append(p.colony.home.x * AD.SUB + AD.SUB / 2); pts.append(p.colony.home.y * AD.SUB + AD.SUB / 2)
	pts.append_array(focus)
	for fl in focus_mp:
		pts.append_array(fl)
	var changed := false
	var cand: Array = []
	var want := PackedInt32Array()
	var sn: int = squads.n
	var s_alive: PackedInt32Array = squads.alive
	var s_mem: Array = squads.members
	want.resize(sn)
	for sq in sn:
		want[sq] = AD.Lod.HOT if lod_force < 0 else lod_force
		if s_alive[sq] == 0 or lod_force >= 0 or pts.size() == 0:
			continue
		var m: PackedInt32Array = s_mem[sq]
		if m.size() == 0:
			continue
		var a := m[0]
		var sx := 0
		var sy := 0
		for w in m:
			var ddx := x[w] - x[a]
			if ddx > HALF_W or ddx <= -HALF_W:
				ddx = Defs.wrap_delta_sub(x[w], x[a])
			sx += ddx
			sy += y[w] - y[a]
		var cx := posmod(x[a] + sx / m.size(), Defs.WORLD_W_SUB)
		var cy := y[a] + sy / m.size()
		var best := 1 << 30
		for i in range(0, pts.size(), 2):
			var dx := absi(Defs.wrap_delta_sub(pts[i], cx))
			var dy := absi(pts[i + 1] - cy)
			var d := maxi(dx, dy) + (mini(dx, dy) * 106 >> 8)
			if d < best:
				best = d
		if best <= AD.HOT_RADIUS:
			cand.append([best, sq])
		want[sq] = AD.Lod.WARM
	if cand.size() > 0:
		cand.sort()   # by distance, then squad id
		var budget := AD.HOT_MAX_UNITS
		for c in cand:
			var sq: int = c[1]
			var sz: int = (s_mem[sq] as PackedInt32Array).size()
			if sz <= budget:
				budget -= sz
				want[sq] = AD.Lod.HOT
	var s_lod: PackedInt32Array = squads.lod
	for sq in sn:
		if s_alive[sq] != 0 and s_lod[sq] != want[sq]:
			s_lod[sq] = want[sq]
			changed = true
	squads.lod = s_lod
	# rows follow their squad; unsquadded rows are HOT unless forced
	for u in n:
		if state[u] == AD.St.FREE:
			continue
		var sq := squad[u]
		var l: int = s_lod[sq] if sq >= 0 else (lod_force if lod_force >= 0 else AD.Lod.HOT)
		if lod[u] != l:
			lod[u] = l
			changed = true
	if changed:
		_lists_dirty = true

# --- Think (every 8th tick per hot unit, every warm step) -------------------------------------------

## Wavering (model 4.5): a man whose morale is under WAVER stops advancing and starts no new fight; he still
## strikes or shoots what is already in his reach, and still obeys a retreat. Fixed-morale kinds never waver.
func _wavers(u: int) -> bool:
	return morale[u] < AD.WAVER and (flags[u] & AD.F_NO_ROUT) == 0

func _think(u: int) -> void:
	var st := state[u]
	if st == AD.St.ROUT or st == AD.St.DOWNED or st == AD.St.FREE:
		return
	if st == AD.St.GARRISON:
		_think_garrison(u)
		return
	var sq := squad[u]
	var op := AD.Op.ENGAGE
	var stn := AD.Stance.AGGRESSIVE
	if sq >= 0:
		op = squads.op[sq]
		stn = squads.stance[sq]
		if op == AD.Op.FIRE_AREA and (flags[u] & AD.F_INDIRECT) != 0 and fire_area_tx(sq) >= 0:
			_think_fire_area(u, sq)
			return
	var v := target[u]
	var lost := st == AD.St.FIGHT   # still fighting but its target fell or got away: look for the next one now
	var dry := wet[u] == 0
	if not dry:
		# swimming: no fighting from the water. It drops its target and takes no FIGHT state; it follows its order or
		# wades to the nearest bank (below), and picks targets again once dry
		if v != -1:
			release_target(u)
			v = -1
		lost = false
	if v >= 0 and not _target_ok(u, v, op):
		release_target(u)
		stand[u] = 0
		v = -1
	elif v <= -2 and not _hero_ok(u, sight[u] * 3 / 2, -2 - v):
		target[u] = -1
		stand[u] = 0
		v = -1
	var acq := 0
	if dry and stn != AD.Stance.HOLD_FIRE and op != AD.Op.RETREAT:
		acq = sight[u] * (env_sight_pct if not env_sun else (sun_sight(x[u]) if not env_wx else wx_sight(x[u], y[u]))) / 100
		if op == AD.Op.HOLD:
			acq = mini(acq, maxi(reach_of(u, 0), MELEE_REACH))   # holding: only what is already in reach
		elif op == AD.Op.MOVE or stn == AD.Stance.DEFENSIVE:
			acq = mini(acq, reach_of(u, 0) + 2 * AD.SUB)
		elif _posts and sq >= 0 and stn == AD.Stance.AGGRESSIVE and squads.post_x[sq] >= 0 and orders != null \
				and orders.head_kind(sq) == OrdersArmy.Kind.GUARD:
			acq = maxi(acq, squads.post_r[sq])    # an aggressive guard sees its whole post (the leash keeps it there)
		if morale[u] < AD.WAVER and (flags[u] & AD.F_NO_ROUT) == 0:   # _wavers(u), inline
			acq = mini(acq, maxi(reach_of(u, 0), MELEE_REACH))   # wavering: starts no new fight, only what is in reach
	if dry and op == AD.Op.ATTACK and sq >= 0:
		var ot: int = squads.otarget[sq]
		if ot >= 0 and ot != v and is_live(ot) and state[ot] != AD.St.DOWNED and HOS[faction[u] * AD.FACTION_MAX + faction[ot]] != 0 \
				and (steer == null or mover[u] != 0 or not steer.hides(self, u, ot, sq)):   # (war-l4: he goes there by the streets)
			_set_target(u, ot)
			v = ot
	# idle units look round on a quarter of their thinks (hot: every 32 ticks; warm: every 2nd step = 30 ticks),
	# but at once when struck with no target or given a new order (wait_t < 0, set by strike and set_order)
	var look := ((now / AD.WARM_K) & 1) != (u & 1) if _wide else ((u >> AD.THINK_SHIFT) & 3) == ((now >> AD.THINK_SHIFT) & 3)
	var scan := dry and (v != -1 or lost or (_foe[faction[u]] != 0 and (look or wait_t[u] < 0)))
	# v021-ladder: a unit that has a target re-picks once wait_t has passed AND on its look think (hot: the think with
	# now = u mod 32, every 32 ticks as before; warm: every 2nd step, 30 ticks, as before), or at once after an order
	# or a strike (wait_t < 0). Before, the re-picks kept the phase of the first pick, so after an order every unit
	# of a fight re-picked on the same 8 ticks of each 32 (hot) and the same 15 of each 30 (warm) and a 2000-unit
	# battle spiked on those ticks; now the same number of re-picks is spread evenly by unit id.
	# v021-ladder3: a pick budget. A row that has a live target and re-picks only on its look think (not after an order
	# or a strike) waits 1 tick once PICK_CAP picks have run this tick: it re-thinks at the top of the next tick and
	# picks then whatever the budget (_rethink_due, _fp). When all of a 2000-unit battle's fights open together a tick
	# had up to 60 picks; the extra ones now move to the next tick. A first pick, a lost target's next one and the
	# re-picks after an order or a strike never wait
	if scan and v >= 0 and _npk >= PICK_CAP and not _fp and wait_t[u] >= 0 and acq > 0 and stand[u] == 0 \
			and now >= wait_t[u] and look:
		_rp.append(now + 1)
		_rp.append(-1 - u)
	elif scan and (v == -1 or (acq > 0 and stand[u] == 0 and now >= wait_t[u] and (look or wait_t[u] < 0 or _fp))):
		_npk += 1
		var best := -1
		var town: bool = steer != null and mover[u] == 0 and steer.inside(self, u, sq)   # war-l4
		_sighted = town and (flags[u] & AD.F_RANGED) == 0
		if acq > 0 and (flags[u] & AD.F_INDIRECT) != 0:
			best = indirect_pick(u)   # v0.2.1 L6: a hostile in range its side knows of, no line of sight needed
		if best == -1:
			var det := sight[u] * (env_sight_pct if not env_sun else (sun_sight(x[u]) if not env_wx else wx_sight(x[u], y[u]))) / 100
			if v >= 0 and wait_t[u] >= 0 and state[v] != AD.St.DOWNED:
				# v021-ladder5: a look re-pick with a live target looks only a little past it (REPICK_NEAR)
				var tdx := x[v] - x[u]
				if tdx > HALF_W or tdx <= -HALF_W:
					tdx = Defs.wrap_delta_sub(x[v], x[u])
				var tdy := y[v] - y[u]
				_pcap = int(sqrt(float(tdx * tdx + tdy * tdy))) + 1 + REPICK_NEAR
				best = _pick(u, acq, det)
				_pcap = 0
			else:
				best = _pick(u, acq, det)
			if town and best >= 0 and (flags[u] & (AD.F_RANGED | AD.F_INDIRECT)) == AD.F_RANGED and not _los_now(u, best):
				_sighted = true     # the best one is behind a house: the best of those he can see
				best = _pick(u, acq, det)
		if town:
			# war-l4: between the houses of a solid town a man goes only for somebody he can see (or, hand to hand, walk
			# to). Nobody: he lets go and follows his order through the streets instead of standing at a house wall
			_sighted = false
			if best == -1 and v != -1:
				release_target(u)
				stand[u] = 0
				v = -1
		wait_t[u] = now + AD.RETARGET_TICKS - (AD.WARM_K / 2 if _wide else 0)   # warm: next re-pick 30 ticks on (hot 32-39)
		if best != -1 and (op != AD.Op.ATTACK or best != squads.otarget[sq]) and _wet_way(u, best):
			# its own pick across water (not its ATTACK order's target): a chase never wades in (_enter stops it at
			# the bank), so it lets this one go; the re-pick drops it again while the water still lies between
			if best == v:
				release_target(u)
				stand[u] = 0
				v = -1
			best = -1
		if best != v and best != -1:
			_set_target(u, best)
			v = best
	if v != -1:
		state[u] = AD.St.FIGHT
		if aware[u] < now + AD.AWARE_TICKS:
			aware[u] = now + AD.AWARE_TICKS
		if v >= 0 and slot[u] < 0 and brk[u] < 0 and (flags[u] & AD.F_RANGED) == 0:
			_take_slot(u, v)
		return
	# no target: follow the squad order
	stand[u] = 0
	if (flags[u] & AD.F_FIXED) != 0:
		state[u] = AD.St.IDLE
		return
	if sq >= 0 and squads.ox[sq] >= 0 and (op == AD.Op.RETREAT or ((op == AD.Op.MOVE or op == AD.Op.ENGAGE or op == AD.Op.ATTACK) and not (morale[u] < AD.WAVER and (flags[u] & AD.F_NO_ROUT) == 0))):   # (_wavers(u), inline)
		_order_goal(u, sq)
		var dx := gx[u] - x[u]
		if dx > HALF_W or dx <= -HALF_W:
			dx = Defs.wrap_delta_sub(gx[u], x[u])
		var dy := gy[u] - y[u]
		state[u] = AD.St.IDLE if dx == 0 and dy == 0 else AD.St.MOVE
	elif _posts and sq >= 0 and op == AD.Op.HOLD and squads.post_x[sq] >= 0 and orders != null:
		var g: Vector2i = orders.slot_goal(self, sq, u)     # holding: idle members walk back to their slot
		gx[u] = g.x
		gy[u] = g.y
		if steer != null and mover[u] == 0:
			steer.guide(self, u, sq)     # war-l4
			g = Vector2i(gx[u], gy[u])
		_dry_goal(u)
		state[u] = AD.St.IDLE if g.x == x[u] and g.y == y[u] else AD.St.MOVE
	else:
		state[u] = AD.St.IDLE
	if not dry and state[u] == AD.St.IDLE:
		# idle in the water (a fight that spilled in, a slot or goal on the water): wade to the nearest bank rather
		# than tread water till it drowns. None within SWIM_RUN_MAX tiles: it stays (and drowns)
		gx[u] = x[u]
		gy[u] = y[u]
		_dry_goal(u)
		if gx[u] != x[u] or gy[u] != y[u]:
			state[u] = AD.St.MOVE

## True when u, dry, would have to swim to fight v (a row, or -2 - pid a hero): the first tile from u toward v is
## water and v is out of u's reach. A chase u picked by itself never wades in, so it drops such a target rather than
## stand at the bank for good or (before swim round 3) step in, go wet, wade back out and re-pick it, a dance at the
## river's edge. One tile read: O(1).
func _wet_way(u: int, v: int) -> bool:
	var vx: int
	var vy: int
	var r: int
	if v >= 0:
		vx = x[v]
		vy = y[v]
		r = reach_of(u, elev[v]) if (flags[u] & AD.F_RANGED) != 0 else maxi(rng[u], MELEE_REACH)
	else:
		var pid := -2 - v
		if sim == null or pid >= sim.players.size():
			return false
		var h = sim.players[pid].hero
		vx = h.x
		vy = h.y
		r = maxi(rng[u], MELEE_REACH)
	var dx := Defs.wrap_delta_sub(vx, x[u])
	var dy := vy - y[u]
	if dx * dx + dy * dy <= r * r:
		return false     # in reach from where it stands (a bowman on the bank shoots over the river)
	var d := Los.dir8(dx, dy)
	return los.tile((x[u] >> 8) + Los.DX8[d], (y[u] >> 8) + Los.DY8[d]) == Defs.Terrain.WATER

## True when u's target is its squad's ATTACK order target: that chase may swim (an order crosses water).
func _ordered_chase(u: int) -> bool:
	var sq := squad[u]
	return sq >= 0 and squads.op[sq] == AD.Op.ATTACK and squads.otarget[sq] >= 0 and squads.otarget[sq] == target[u]

## v0.2.1 (L6 hook): an F_INDIRECT row under a FIRE_AREA order drops its target and walks toward the tile until it
## is in range (or out of rounds), then stands; _act's fire_area_act shells the tile from there.
func _think_fire_area(u: int, sq: int) -> void:
	if target[u] != -1:
		release_target(u)
	stand[u] = 0
	var px := _fa[sq * 2] * AD.SUB + AD.SUB / 2
	var py := _fa[sq * 2 + 1] * AD.SUB + AD.SUB / 2
	var dx := Defs.wrap_delta_sub(px, x[u])
	var dy := py - y[u]
	if dx * dx + dy * dy <= rng[u] * rng[u] or (ammomax[u] > 0 and ammo[u] <= 0):
		state[u] = AD.St.IDLE
	else:
		gx[u] = px
		gy[u] = py
		state[u] = AD.St.MOVE

## A1's simple formation goal: members on a line through the order point, perpendicular to the squad's
## facing, FORMS spacing apart, by member index (lane A2's formations.gd replaces this).
func _order_goal(u: int, sq: int) -> void:
	if orders != null:
		var g: Vector2i = orders.slot_goal(self, sq, u)     # formations.gd slots around the order point
		gx[u] = g.x
		gy[u] = g.y
		if steer != null and mover[u] == 0:
			steer.guide(self, u, sq)     # war-l4: round the houses and through the gates of a solid town
		_dry_goal(u)
		return
	var m: PackedInt32Array = squads.members[sq]
	var idx := m.find(u)
	var cnt := m.size()
	var sp: int = FORM_T[squads.form[sq] * FT_N + FT_SPACING] * AD.SUB
	var off := (idx - (cnt - 1) / 2) * sp
	var ld: int = squads.leader[sq]
	var ref := ld if ld >= 0 and is_live(ld) else u
	var dx := Defs.wrap_delta_sub(squads.ox[sq], x[ref])
	var dy: int = squads.oy[sq] - y[ref]
	var px := 0
	var py := 0
	if absi(dx) >= absi(dy):
		py = off
	else:
		px = off
	gx[u] = posmod(squads.ox[sq] + px, Defs.WORLD_W_SUB)
	gy[u] = clampi(squads.oy[sq] + py, 0, Defs.WORLD_H_SUB - 1)
	_dry_goal(u)

## A move never ends in water: a swimmer whose goal tile is water goes to the nearest dry walkable tile instead
## (rings out to SWIM_RUN_MAX; in the first ring with any, the one closest to the goal, ties to the first scanned
## row by row, so a goal off a straight bank stays square to it). None in reach: the goal stays.
func _dry_goal(u: int) -> void:
	if swm[u] == 0:
		return
	var gtx := gx[u] >> 8
	var gty := gy[u] >> 8
	if los.tile(gtx, gty) != Defs.Terrain.WATER:
		return
	var f := faction[u]
	var ww := Defs.WORLD_W
	# navy-perf: a swimmer parked at sea re-asks this on every think for the same goal tile. The last answer per (goal
	# tile, faction) is kept with a terrain stamp (_sea_sig) and the tiles the scan turned down that were PASSABLE dry
	# land (a building, a wall). Same stamp, the answer still walkable and every turned-down tile still not: a fresh scan
	# gives the same tile (rings below the answer had no walkable tile; any tile in its ring that could win was read and
	# turned down; water and non-PASSABLE land are terrain). Anything else scans again. Derived, never saved or hashed:
	# a peer without it scans and gets the same answer.
	var mk := (gty * ww + posmod(gtx, ww)) * AD.FACTION_MAX + f
	var sig := _sea_sig(gtx, gty)
	var m = _dg_sea.get(mk)
	if m != null and int(m[0]) == sig:
		var res: int = m[1]
		var ok: bool = res < 0 or los.walkable(res % ww, res / ww, f)
		if ok:
			var rj: PackedInt32Array = m[2]
			for k in rj:
				if los.walkable(k % ww, k / ww, f):
					ok = false
					break
		if ok:
			if res >= 0:
				gx[u] = (res % ww) * AD.SUB + AD.SUB / 2
				gy[u] = (res / ww) * AD.SUB + AD.SUB / 2
			return
	var rej := PackedInt32Array()
	for r in range(1, Defs.SWIM_RUN_MAX + 1):
		var best := -1
		var bx := 0
		var by := 0
		for dy in range(-r, r + 1):
			var edge := dy == -r or dy == r
			var dx := -r
			while dx <= r:
				var tx := posmod(gtx + dx, ww)
				var ty := gty + dy
				var d2 := dx * dx + dy * dy
				if (best < 0 or d2 < best) and ty >= 0 and ty < Defs.WORLD_H:
					var t: int = los.tile(tx, ty)
					if t != Defs.Terrain.WATER and Defs.PASSABLE[t]:     # (walkable() is false off PASSABLE terrain)
						if los.walkable(tx, ty, f):
							best = d2
							bx = tx
							by = ty
						else:
							rej.append(ty * ww + tx)
				dx += 1 if edge else 2 * r
		if best >= 0:
			gx[u] = bx * AD.SUB + AD.SUB / 2
			gy[u] = by * AD.SUB + AD.SUB / 2
			_dg_keep(mk, [sig, by * ww + bx, rej])
			return
	_dg_keep(mk, [sig, -1, rej])

func _dg_keep(mk: int, e: Array) -> void:
	if _dg_sea.size() >= 4096 and not _dg_sea.has(mk):
		_dg_sea.clear()
	_dg_sea[mk] = e

## navy-perf: a stamp of the terrain under _dry_goal's box round tile (tx, ty): the World.edit_ver of each chunk the
## box touches (each only grows, so any set_tile there changes the sum), World.load_ver above them (colony.gd
## _range_sig's rule). A new world object drops the memo.
func _sea_sig(tx: int, ty: int) -> int:
	var w = los.world
	if w != _dg_w:
		_dg_w = w
		_dg_sea.clear()
	var ev: Dictionary = w.edit_ver
	var sig: int = int(w.load_ver) << 40
	var r := Defs.SWIM_RUN_MAX
	var cs := Defs.CHUNK_SIZE
	var cy0 := maxi(ty - r, 0) / cs
	var cy1 := mini(ty + r, Defs.WORLD_H - 1) / cs
	var cx0 := floori(float(tx - r) / cs)
	var cx1 := floori(float(tx + r) / cs)
	if not ev.is_empty():
		for cy in range(cy0, cy1 + 1):
			for cx in range(cx0, cx1 + 1):
				sig += int(ev.get(cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS), 0))
	return sig

## wire-c (wire-b's "for the next army.gd owner"): a garrisoned row never moves and never leaves GARRISON (only
## Commands ungarrison, the defences eviction sweep, or CommandsArmy.pin for a DOWNED / routing row take it out).
## A ranged row with rounds (not HOLD_FIRE) keeps a unit target only while it is in reach (the tower's
## +GARRISON_RANGE is in rng) and, on its look phase or when struck, picks the best one in reach. Melee rows watch.
func _think_garrison(u: int) -> void:
	var v := target[u]
	var sq := squad[u]
	var arm: bool = (flags[u] & AD.F_RANGED) != 0 and (ammomax[u] == 0 or ammo[u] > 0) \
			and (sq < 0 or squads.stance[sq] != AD.Stance.HOLD_FIRE)
	if v != -1 and (not arm or v <= -2 or _garrison_d2(u, v) < 0):
		if v >= 0:
			release_target(u)
		target[u] = -1
		stand[u] = 0
		v = -1
	if not arm or v != -1 or _foe[faction[u]] == 0:
		return
	var look := ((now / AD.WARM_K) & 1) != (u & 1) if _wide else ((u >> AD.THINK_SHIFT) & 3) == ((now >> AD.THINK_SHIFT) & 3)
	if not look and wait_t[u] >= 0:
		return
	var r := reach_of(u, 0)
	var best := _pick(u, r, r)
	wait_t[u] = now + AD.RETARGET_TICKS - (AD.WARM_K / 2 if _wide else 0)
	if best >= 0 and _garrison_d2(u, best) >= 0:
		_set_target(u, best)     # (gx, gy) stay on the tower tile
		if aware[u] < now + AD.AWARE_TICKS:
			aware[u] = now + AD.AWARE_TICKS

## Squared distance (SUB) from garrisoned u to unit v when v is a live, hostile, visible target inside u's exact reach
## (reach_of(u, elev[v])); -1 otherwise.
func _garrison_d2(u: int, v: int) -> int:
	if v < 0 or v >= n or state[v] == AD.St.FREE or HOS[faction[u] * AD.FACTION_MAX + faction[v]] == 0:
		return -1
	if state[v] == AD.St.DOWNED and not _can_finish(u):
		return -1
	var dx := x[v] - x[u]
	if dx > HALF_W or dx <= -HALF_W:
		dx = Defs.wrap_delta_sub(x[v], x[u])
	var dy := y[v] - y[u]
	var d2 := dx * dx + dy * dy
	var r := reach_of(u, elev[v])
	if d2 > r * r:
		return -1
	if conc[v] != 0 and now - fired[v] > AD.REVEAL_TICKS and d2 > AD.CONCEAL_DETECT * AD.CONCEAL_DETECT * 4:
		return -1
	return d2

## A garrisoned row shoots its target from the tower (never steps). Out of reach, out of sight or out of rounds: it
## lets the target go (its next think picks again).
func _act_garrison(u: int, dt: int) -> void:
	var v := target[u]
	if v < 0:
		return
	var d2 := _garrison_d2(u, v)
	if d2 < 0 or (ammomax[u] > 0 and ammo[u] <= 0) or not _los_now(u, v):
		release_target(u)
		target[u] = -1
		stand[u] = 0
		return
	_strikes(u, v, d2, false, dt)

## wire-c H3 (once a second per live player squad): home = its leader within Defs.COLONY_RADIUS tiles of its
## colony's home (wrap-aware); no Sim = home (no burn); a player with no colony on this planet (soldiers from orbit) has
## no home here, so his squads are in the field. Leaving starts the burn; coming back refills the
## squad (supply.set_home) and tops the members' own rounds up for free (top_up_units). A live squad supply does not
## track yet (an older save) is tracked here, at home and full. navy-n5b: a ship squad in an own port is home too and
## takes its FUEL where that port is fed from: an outpost port's store, else the colony stock; and while it stays in
## port it is topped up every pass (a part tank from recruit, or a store that was short, fills as fuel comes in).
## `at` = the tick, for a call from outside Army.tick (a squad put down from a ship).
func _sup_home(sq: int, at := -1) -> void:
	var t: int = now if at < 0 else at
	if not supply.has_squad(sq):
		supply.add_squad(sq, t)
	var inside := true
	var ob := -1     # ship squads: the own port it lies in (_navy_port_ob: -1 none, 0 home port, > 0 outpost bid)
	var l: int = squads.leader[sq]
	if sim != null and l >= 0:
		var p = sim.player(AD.faction_pid(squads.faction[sq]))
		if p != null and p.colony != null:
			var lt := Vector2i(x[l] >> 8, y[l] >> 8)
			inside = Defs.tile_dist(lt, p.colony.home) <= Defs.COLONY_RADIUS
			if mover[l] == AD.Mover.SHIP:   # navy-n5: a ship squad in an own port is home too
				ob = _navy_port_ob(AD.faction_pid(squads.faction[sq]), lt)
				inside = inside or ob >= 0
			elif mover[l] == AD.Mover.FLY and base[l] != 0:   # navy-n3: planes parked on an own airport are home
				ob = Air.parked_ob(self, sq)
				inside = ob >= 0     # (flying over the colony is not home: no refuel in the air)
		elif p != null:
			inside = false
	var away: bool = supply.is_away(sq)
	if inside == away:
		supply.set_home(sq, inside, t, maxi(ob, 0))   # navy-n6: an outpost port refills from its own store
		if inside:
			supply.top_up_units(self, sq, t, maxi(ob, 0))
	elif ob >= 0:
		supply.top_up_units(self, sq, t, ob)     # navy-n5b: a ship squad in port tops up on every pass

## wire-c H4: _sup_tu (army turret rows tracked by supply) from the loaded supply (keys SUP_ROW + u sort last).
func sup_sync() -> void:
	var tk: PackedInt32Array = supply._tu_keys
	_sup_tu = tk.size() > 0 and tk[tk.size() - 1] >= SUP_ROW

func _target_ok(u: int, v: int, op: int) -> bool:
	if v < 0 or v >= n or state[v] == AD.St.FREE or HOS[faction[u] * AD.FACTION_MAX + faction[v]] == 0:   # not is_live(v)
		return false
	if state[v] == AD.St.DOWNED and not _can_finish(u):
		return false
	var s := slot[u]
	if s >= 0 and (mmask[v] & (1 << s)) == 0:
		return false     # the row was reused or the slot was taken back
	var dx := x[v] - x[u]
	if dx > HALF_W or dx <= -HALF_W:
		dx = Defs.wrap_delta_sub(x[v], x[u])
	var dy := y[v] - y[u]
	var d2 := dx * dx + dy * dy
	if op != AD.Op.ATTACK:
		var lim := sight[u] * 3 / 2
		if d2 > lim * lim:
			return false
	if conc[v] != 0 and now - fired[v] > AD.REVEAL_TICKS and d2 > AD.CONCEAL_DETECT * AD.CONCEAL_DETECT * 4:
		return false
	if _posts:
		var sq := squad[u]
		if sq >= 0 and squads.post_x[sq] >= 0 and orders != null and not orders.leash_ok(self, sq, x[v], y[v]):
			return false     # past the post radius plus the stance's leash
	return true

## Bit f set for every player faction (relations.gd H14b: the PvP part of a HOSM row).
static func _mk_pvp_fmask() -> int:
	var m := 0
	for f in AD.FACTION_MAX:
		if AD.is_player(f):
			m |= 1 << f
	return m

static var PVP_FMASK: int = _mk_pvp_fmask()

## relations.gd H5 (wire-d): N-A by equivalence. relations.may_kill(a, b) is `difficulty == HARD` and ignores its
## pids; army.difficulty is sim.difficulty every tick, and sim._set_difficulty hands the same value to
## relations.set_difficulty, so this inline form is may_kill for a PvP victim (test_army_wire_d test_wd2_may_kill).
func _can_finish(u: int) -> bool:
	return difficulty == Defs.Difficulty.HARD and ((flags[u] & AD.F_FINISHER) != 0 or faction[u] == AD.Faction.BANDIT)

## True when player pid's hero is a target for u within lim SUB: hostile, present, up, not guarded.
func _hero_ok(u: int, lim: int, pid: int = 0) -> bool:
	if sim == null or HOS[faction[u] * AD.FACTION_MAX + (0 if pid == 0 else AD.PLAYER_FAC_BASE + pid - 1)] == 0 \
			or pid >= sim.players.size():
		return false
	var p = sim.players[pid]
	var h = p.hero
	if h.down > 0 or Defs.hero_safe(h.guard) or not p.present:
		return false
	var dx := Defs.wrap_delta_sub(h.x, x[u])
	var dy: int = h.y - y[u]
	return dx * dx + dy * dy <= lim * lim

func _set_target(u: int, v: int) -> void:
	release_target(u)
	target[u] = v
	stand[u] = 0
	stuck[u] = 0
	gx[u] = x[u]     # in FIGHT, (gx, gy) != (x, y) is a waypoint (a wall opening) on the way to the target
	gy[u] = y[u]

## Best target within `acq` SUB: score = counter x threat x 1024 / (8 + distance in tiles), halved twice
## for a melee target with every slot taken; doubled for a shooter whose enemy is already in melee reach.
## Concealed enemies (forest, bush, crops; not fired for 5 s) are seen only within CONCEAL_DETECT.
## Ties go to the lower id. Returns -1 none, -2 - pid a player's hero.
func _pick(u: int, acq: int, det: int) -> int:
	if det < acq:
		det = acq
	var racq := acq     # v021-ladder5: the rows' reach; _pcap cuts it and the scan disc (heroes below keep acq)
	if _pcap > 0 and _pcap < det:
		det = _pcap
		if racq > det:
			racq = det
	var head: PackedInt32Array = spatial.fhead     # the fine level: cells of 4 tiles, culled to the det disc
	var nxt: PackedInt32Array = spatial.fnxt
	var sh: int = SP_FSHIFT
	var msk: int = SP_FMASK
	var bt: int = SP_BITS
	var fbt: int = SP_FBITS
	var rc := (det + (1 << sh) - 1) >> sh
	var xu := x[u]
	var yu := y[u]
	var cx := xu >> sh
	var cy := yu >> sh
	var fx := xu - (cx << sh)     # u's offset inside its own cell (cells whose nearest edge is beyond det are skipped)
	var fy := yu - (cy << sh)
	var fu := faction[u]
	# the hostile factions with rows in the hash: only their fine chains are walked (chain bases in _hb)
	var hm: int = spatial.fpres & HOSM[fu]
	# relations.gd H14 (wire-d H14b): a player squad picks another player's units or hero only while
	# orders.pvp_intent(sq) (attack / engage / guard). HOSM has player bits only while PvP tables are up, so peace
	# pays one AND; squadless units (garrisons) keep defending.
	var nopvp := false
	if (HOSM[fu] & PVP_FMASK) != 0 and squad[u] >= 0 and orders != null and AD.is_player(fu) \
			and not orders.pvp_intent(squad[u]):
		nopvp = true
		hm &= ~PVP_FMASK
	var nh := 0
	var g := 0
	while hm != 0:
		if (hm & 1) != 0:
			_hb[nh] = g << fbt
			nh += 1
		hm >>= 1
		g += 1
	var cu := cls[u]
	var crow := cu * AD.CLS_COUNT
	var nvu := flags[u] & NAVY_FLAGS     # navy-n5: a ship or plane row (else only a navy target pays engage_ok)
	if _sighted:
		nvu |= flags[u] & AD.F_RANGED     # war-l4: a shooter that must see its target pays a line of sight here too
	var tu := target[u]
	var ranged := (flags[u] & AD.F_RANGED) != 0
	var fin := difficulty == Defs.Difficulty.HARD and ((flags[u] & AD.F_FINISHER) != 0 or faction[u] == AD.Faction.BANDIT)   # _can_finish(u)
	var dn := -1 if fin else AD.St.DOWNED     # a downed enemy counts only for a finisher
	var acq2 := racq * racq
	var see2 := det * det
	var det2 := AD.CONCEAL_DETECT * AD.CONCEAL_DETECT
	var mr4 := MELEE_REACH * MELEE_REACH * 4
	var best := -1
	var best_s := -1
	var seen := false
	var walled: bool = los.walls != null and not ranged
	var nc := 0
	var lsq := squad[u]     # a squad with a post (hold, guard, patrol, a finished move) fights only within its leash
	var leash: bool = _posts and lsq >= 0 and squads.post_x[lsq] >= 0 and orders != null
	# a row's score is at most its base score x 2 (flank), x 4 for a shooter (flank, enemy in melee reach): a row whose
	# bound cannot beat the best so far (ties to the lower id) skips the flank and slot checks
	var mshift := 2 if ranged else 1
	var ctr: PackedInt32Array = CTR1K     # v021-ladder5: the static tables as locals (one read less per row)
	var pop8: PackedByteArray = POP8
	# away from the east-west seam x[w] - xu is the wrapped delta of every row within det (see morale_tick)
	var seam := xu < det or xu >= Defs.WORLD_W_SUB - det
	# rows nearest first (oy = 0, -1, 1, -2, 2, ...): the best score rises early, so more rows skip the flank and
	# slot checks (the result does not depend on the order: ties go to the lower id)
	for hk in nh:
		var fb := _hb[hk]
		for j in rc * 2 + 1:
			var oy := (j + 1) >> 1
			if (j & 1) != 0:
				oy = -oy
			var ey := 0
			if oy > 0:
				ey = (oy << sh) - fy
			elif oy < 0:
				ey = fy - ((oy + 1) << sh) + 1
			ey *= ey
			if ey > see2:
				continue
			var row := fb | (((cy + oy) & msk) << bt)
			# the cells of this row that reach the disc form one run of ox: |near edge| <= s = isqrt(see2 - ey)
			# (exact: see2 < 2^52, so the float root floors right)
			var s := int(sqrt(float(see2 - ey)))
			var hi := (s + fx) >> sh
			if hi > rc:
				hi = rc
			var lo := ((s - fx - 1) >> sh) + 1
			lo = -rc if lo > rc else -lo
			# the row's cells nearest first too (ox = 0, -1, 1, -2, 2, ... within lo <= 0 <= hi; v021-perf): the best
			# score rises sooner, so fewer rows pass the bound (same result: see above)
			var kn := hi if hi > -lo else -lo
			for k in kn * 2 + 1:
				var ox := (k + 1) >> 1
				if (k & 1) != 0:
					ox = -ox
				if ox < lo or ox > hi:
					continue
				var w := head[row | ((cx + ox) & msk)]
				while w >= 0:
					var sw := state[w]
					if sw != dn:     # rows in the hash are never FREE (_die unlinks before free_row)
						var dx := x[w] - xu
						if seam and (dx > HALF_W or dx <= -HALF_W):
							dx = Defs.wrap_delta_sub(x[w], xu)
						var dy := y[w] - yu
						var d2 := dx * dx + dy * dy
						if d2 <= see2 and (conc[w] == 0 or now - fired[w] <= AD.REVEAL_TICKS or d2 <= det2):
							seen = true
							if d2 <= acq2:
								var adx := dx if dx >= 0 else -dx
								var ady := dy if dy >= 0 else -dy
								var sc := ctr[crow + cls[w]] * threat[w] / (8 + ((adx if adx > ady else ady) >> 8))
								if walled or (sc << mshift) > best_s or ((sc << mshift) == best_s and w < best):
									# navy-n5 (combat.gd air / shore rule): never pick what this row cannot hit (an AA-less row and a
									# plane, a ship and a land row beyond SHORE_RANGE); past the score bound, so land-only worlds pay
									# one flags read per bound-passing row
									if (nvu != 0 or (flags[w] & NAVY_FLAGS) != 0) and (not engage_ok(u, w, d2) or ((nvu & AD.F_RANGED) != 0 \
											and not los.line(xu >> 8, yu >> 8, x[w] >> 8, y[w] >> 8, elev[u] > 0))):
										w = nxt[w]
										continue
									# a squad with a post fights only within its leash (checked past the score bound: a row that cannot win needs no check)
									if not leash or orders.leash_ok(self, lsq, x[w], y[w]):
										# v021-ladder5: a melee row's slot check before the flank test: every slot on it taken
										# (not our own target) caps it at (base x 2) / 4, and a row that cannot win so needs no
										# flank test (the press: the near rows are full, so most rows stop here)
										var full := false
										if not ranged and w != tu:
											var mm := mmask[w]
											full = (pop8[mm] if mm < 256 else _popcount(mm)) >= slots[w]
											if full and sw != AD.St.DOWNED and not walled:
												var ub := (sc * 2) / 4
												if ub < best_s or (ub == best_s and w >= best):
													w = nxt[w]
													continue
										if sw == AD.St.DOWNED:
											sc /= 8
										elif stand[w] == 1 and target[w] != u:
											# Los.dir8(-dx, -dy): it is busy fighting someone else and we are in its rear arc
											var d8 := 0
											if adx * 5 > ady * 12:
												d8 = 0 if dx <= 0 else 4
											elif ady * 5 > adx * 12:
												d8 = 2 if dy <= 0 else 6
											elif dx <= 0:
												d8 = 1 if dy <= 0 else 7
											else:
												d8 = 3 if dy <= 0 else 5
											var rel := (d8 - face[w]) & 7
											if rel >= 3 and rel <= 5:
												sc *= 2      # take the flank
										if ranged:
											if d2 <= mr4:
												sc *= 2
										elif full:
											sc /= 4    # every melee slot on it taken (_slots_full)
										if walled:
											if _cw.size() <= nc:
												_cw.resize(nc + 32)
												_cs.resize(nc + 32)
											_cw[nc] = w
											_cs[nc] = sc
											nc += 1
										elif sc > best_s or (sc == best_s and w < best):
											best_s = sc
											best = w
					w = nxt[w]
	if walled and nc > 0:
		best = _pick_walled(u, nc)
	if seen and aware[u] < now + AD.AWARE_TICKS:
		aware[u] = now + AD.AWARE_TICKS
	if acq > 0 and sim != null and not nopvp:   # every hero is a player's (H14b above)
		for pid in sim.players.size():
			if _hero_ok(u, acq, pid) and (not leash or orders.leash_ok(self, lsq, sim.players[pid].hero.x, sim.players[pid].hero.y)):
				var h = sim.players[pid].hero
				var dx := Defs.wrap_delta_sub(h.x, x[u])
				var dy: int = h.y - y[u]
				if (nvu & AD.F_NAVAL) != 0 and dx * dx + dy * dy > SHORE_R2:
					continue     # navy-n5 shore rule: a hero is a land target
				var sc := AD.counter(cu, AD.Cls.BLADE) * 3 * 1024 / (8 + (maxi(absi(dx), absi(dy)) >> 8))
				if sc > best_s:
					best = -2 - pid
					best_s = sc
	return best

var _cw := PackedInt32Array()     # _pick candidates (ids, scores) when walls exist; reused, never shrunk
var _cs := PackedInt32Array()

## With walls about, a melee unit prefers an enemy it can walk to in a straight line: the best raw scores are
## checked lazily (highest first, ties to the lower id) and one behind a wall counts 1/8, so attackers press a
## gate or breach (and queue there) instead of hacking at the wall beside it. Only a few lines are traced.
func _pick_walled(u: int, nc: int) -> int:
	var ux := x[u] >> 8
	var uy := y[u] >> 8
	var fu := faction[u]
	var best := -1
	var best_s := -1
	for tries in 4:
		var k := -1
		for i in nc:
			var w := _cw[i]
			if _cs[i] >= 0 and (k < 0 or _cs[i] > _cs[k] or (_cs[i] == _cs[k] and w < _cw[k])):
				k = i
		if k < 0 or _cs[k] < best_s:
			break
		var w := _cw[k]
		var sc := _cs[k]
		_cs[k] = -1
		var wx := x[w] >> 8
		var wy := y[w] >> 8
		var b: int = los.first_block(ux, uy, wx, wy, fu)
		if b >= 0:
			# blocked: still reachable when the block is a wall with an opening near from which the target is in a
			# straight line (the unit slides along the wall to the opening)
			var g := -1
			if los.walls.blocks_move(b % Defs.WORLD_W, b / Defs.WORLD_W, fu):
				g = _gap_tile(b, fu)
			var via: bool = g == -2 or (g >= 0 and los.first_block(g % Defs.WORLD_W, g / Defs.WORLD_W, wx, wy, fu) < 0)
			if not via:
				if _sighted and not los.walls.blocks_move(b % Defs.WORLD_W, b / Defs.WORLD_W, fu):
					continue     # war-l4: behind a house, which nobody hacks through on his way
				sc /= 8
		if sc > best_s or (sc == best_s and w < best):
			best_s = sc
			best = w
	return best

func _slots_full(v: int) -> bool:
	var m := mmask[v]
	var c := 0
	while m != 0:
		m &= m - 1
		c += 1
	return c >= slots[v]

## Take the free melee slot around v nearest to u whose tile u can stand on and reach in a straight line
## (walls, terrain, buildings). A chokepoint therefore limits how many fight at once: the rest wait. If NO
## slot of v is reachable at all (v is walled in), u breaks the first wall piece on the line to v.
func _take_slot(u: int, v: int) -> void:
	var full := _slots_full(v)
	var walled: bool = los.walls != null
	if full and not walled:
		return     # no slot to take, and only walls make the count of reachable slots below matter
	var d0 := Los.dir8(Defs.wrap_delta_sub(x[u], x[v]), y[u] - y[v])
	var vx := x[v] >> 8
	var vy := y[v] >> 8
	var ux := x[u] >> 8
	var uy := y[u] >> 8
	var reachable := 0
	for k in 8:
		var off := (k + 1) / 2 * (1 if (k & 1) == 1 else -1)
		var s := (d0 + off) & 7
		if reachable > 0 and (mmask[v] & (1 << s)) != 0:
			continue     # (taken, and one that can be reached is known already)
		var sx: int = vx + Los.DX8[s]
		var sy: int = vy + Los.DY8[s]
		if not los.walkable(sx, sy, faction[u]):
			continue
		if walled and los.first_block(ux, uy, sx, sy, faction[u]) >= 0:
			continue
		reachable += 1
		if full:
			return
		if (mmask[v] & (1 << s)) != 0:
			continue
		mmask[v] |= 1 << s
		slot[u] = s
		return
	if reachable == 0 and walled:
		var b: int = los.first_block(ux, uy, vx, vy, faction[u])
		if b >= 0 and los.walls.blocks_move(b % Defs.WORLD_W, b / Defs.WORLD_W, faction[u]):
			var g := _gap_tile(b, faction[u])
			if g >= 0:
				# an opening in this wall is close: head for it (gx, gy is the fight waypoint) and take a slot once
				# one is in a straight line; a lone piece (-2) is simply walked round
				gx[u] = (g % Defs.WORLD_W) * AD.SUB + AD.SUB / 2
				gy[u] = (g / Defs.WORLD_W) * AD.SUB + AD.SUB / 2
			elif g == -1:
				brk[u] = b
				stand[u] = 0

## Does the wall run through tile key b have an opening (gate, gap, breach, its end) within GAP_SCAN tiles along
## the run? Pieces next to b on x make the run horizontal, on y vertical (both for a corner); a lone piece is
## walked round. Terrain that blocks (water, mountain) ends the search that way.
func _gap_near(b: int, fac: int) -> bool:
	return _gap_tile(b, fac) != -1

## The opening of _gap_near as a tile key (nearest first; +x, -x, +y, -y at equal distance), -2 for a lone piece
## (walk round it), -1 none.
func _gap_tile(b: int, fac: int) -> int:
	var w = los.walls
	var bx := b % Defs.WORLD_W
	var by := b / Defs.WORLD_W
	var hor: bool = w.piece_at(bx - 1, by) >= 0 or w.piece_at(bx + 1, by) >= 0
	var ver: bool = w.piece_at(bx, by - 1) >= 0 or w.piece_at(bx, by + 1) >= 0
	if not hor and not ver:
		return -2
	var live := 15   # bit k: direction k still scanning
	if not hor:
		live &= 12
	if not ver:
		live &= 3
	for d in range(1, AD.GAP_SCAN + 1):
		for k in 4:
			if (live & (1 << k)) == 0:
				continue
			var tx := bx + (d if k == 0 else (-d if k == 1 else 0))
			var ty := by + (d if k == 2 else (-d if k == 3 else 0))
			if w.piece_at(tx, ty) >= 0 and w.blocks_move(tx, ty, fac):
				continue
			if los.walkable(tx, ty, fac):
				return Defs.tkey(tx, ty)
			live &= ~(1 << k)
	return -1

# --- Act (every tick hot, dt = WARM_K warm) -----------------------------------------------------------

func _act(u: int, dt: int) -> void:
	var st := state[u]
	if not _fa.is_empty() and (st == AD.St.IDLE or st == AD.St.MOVE) and (flags[u] & AREA_FIRE_FLAGS) != 0 \
			and fire_area_act(u):
		return     # v0.2.1 L6: in range of its FIRE_AREA tile: shelling it (or reloading); navy-n5: + F_SHORE_FIRE rows
	if st == AD.St.FIGHT:
		var v := target[u]
		if v <= -2:
			_act_hero(u, dt, -2 - v)
			return
		if v < 0 or state[v] == AD.St.FREE:
			stand[u] = 0
			return
		if HOS[faction[u] * AD.FACTION_MAX + faction[v]] == 0:
			release_target(u)     # the war is off since his last think (a player left, a shield, a peace): no blow more
			stuck[u] = 0
			stand[u] = 0
			return
		var wav := morale[u] < AD.WAVER and (flags[u] & AD.F_NO_ROUT) == 0     # _wavers(u), inline
		if brk[u] >= 0:
			if wav:
				brk[u] = -1     # wavering: no more hacking at the wall in its way
				stuck[u] = 0
				return
			_act_break(u, dt)
			return
		var dx := x[v] - x[u]
		if dx > HALF_W or dx <= -HALF_W:
			dx = Defs.wrap_delta_sub(x[v], x[u])
		var dy := y[v] - y[u]
		var d2 := dx * dx + dy * dy
		var fl := flags[u]
		var fallback := false
		var reach := rng[u]
		var melee := (fl & AD.F_RANGED) == 0
		if not melee:
			if d2 <= MELEE_REACH * MELEE_REACH or (ammomax[u] > 0 and ammo[u] <= 0):
				fallback = true
				reach = MELEE_REACH
			else:
				reach = reach_of(u, elev[v])
		var can := d2 <= reach * reach
		var hs := squad[u]
		# holds = wav or (hs >= 0 and squads.op[hs] == AD.Op.HOLD) (wavering men hold where they stand), read only where
		# it matters: a man striking from his slot tile never needs it (the dynamic squads.op read is skipped)
		if can and melee and reach < AD.SECOND_RANK_REACH:
			if slot[u] < 0:
				can = false    # a melee unit needs a slot on its target; spears (2-tile reach) also strike from the second rank
			elif stuck[u] == 0 and ((x[u] >> 8) != (posmod(x[v] + Los.DX8[slot[u]] * AD.SUB, Defs.WORLD_W_SUB) >> 8) or (y[u] >> 8) != ((y[v] + Los.DY8[slot[u]] * AD.SUB) >> 8)) \
					and not (wav or (hs >= 0 and squads.op[hs] == AD.Op.HOLD)):
				can = false    # it closes up into its slot tile first: lines in contact interlock (the target's neighbours reach it)
		if can and not melee and not fallback and (fl & AD.F_INDIRECT) == 0 and not _los_now(u, v):
			can = false
		if can and wet[u] != 0:
			can = false    # swimming: no fighting from the water (it can still be hit)
		if can:
			_strikes(u, v, d2, fallback, dt)
			return
		if dt > 1:
			# warm, can't strike yet but within one window's walk of v (or of the press round it): the rest of the window
			# runs hot (_closing_tick), so contact starts and the first blow lands on the tick a hot unit's would (a
			# whole-window step let it take its slot tile and strike at the window's start, up to WARM_K - 1 ticks early)
			var near := maxi(reach, WAIT_DIST) + spe[u] * dt
			if d2 <= near * near:
				_set_closing(u)
				dt = 1
		stand[u] = 0
		if (fl & AD.F_FIXED) != 0:
			return
		if wav or (hs >= 0 and squads.op[hs] == AD.Op.HOLD):
			return        # holding ground: never step out of position toward a target (re-picks one in reach)
		var tx := x[v]
		var ty := y[v]
		if melee:
			var s := slot[u]
			if s >= 0:
				tx = posmod(tx + Los.DX8[s] * AD.SUB, Defs.WORLD_W_SUB)
				ty += Los.DY8[s] * AD.SUB
			elif gx[u] != x[u] or gy[u] != y[u]:
				tx = gx[u]    # no slot yet: first to the wall opening on the way
				ty = gy[u]
			elif reach < AD.SECOND_RANK_REACH and d2 <= WAIT_DIST * WAIT_DIST and (POP8[mmask[v]] if mmask[v] < 256 else _popcount(mmask[v])) >= slots[v]:
				return    # every slot taken: wait out of the press (spears step up and strike over a friend instead)
		if not _step(u, tx, ty, dt * _sdt) and stuck[u] >= AD.STUCK_TICKS:
			_unstick(u, v)
	elif st == AD.St.MOVE or st == AD.St.ROUT:
		if _step(u, gx[u], gy[u], dt) and st == AD.St.MOVE:
			state[u] = AD.St.IDLE
	elif st == AD.St.GARRISON:
		_act_garrison(u, dt)

## u strikes v for every cooldown that ends inside this act's window [now, now + dt) (hot: dt = 1).
func _strikes(u: int, v: int, d2: int, fallback: bool, dt: int) -> void:
	stand[u] = 1
	var guard := 0
	while ready[u] < now + dt and target[u] == v and state[v] != AD.St.FREE:
		if state[v] == AD.St.DOWNED and not _can_finish(u):
			break
		strike(u, v, d2, fallback)
		guard += 1
		if guard >= 8:
			break

## Warm only: walk toward (tx, ty) one tick at a time until within r of it, as a hot unit would; returns the
## tick offset (1..dt) it got there, 0 when it did not this window.
func _walk_in(u: int, tx: int, ty: int, r: int, dt: int) -> int:
	for i in dt:
		var arrived := _step(u, tx, ty, 1)
		var dx := Defs.wrap_delta_sub(tx, x[u])
		var dy := ty - y[u]
		if dx * dx + dy * dy <= r * r:
			return i + 1
		if stuck[u] > 0:
			stuck[u] += dt - i - 1
			break
		if arrived:
			break
	return 0

## Line of sight to v, cached per (own tile, target tile) pair; recomputed only when either tile changed.
func _los_now(u: int, v: int) -> bool:
	if los_a[u] == tk[u] and los_b[u] == tk[v]:
		return los_ok[u] == 1
	var ok: bool = los.line(x[u] >> 8, y[u] >> 8, x[v] >> 8, y[v] >> 8, elev[u] > 0)
	los_a[u] = tk[u]
	los_b[u] = tk[v]
	los_ok[u] = 1 if ok else 0
	return ok

func _act_hero(u: int, dt: int, pid: int) -> void:
	if sim == null or pid >= sim.players.size():
		target[u] = -1
		return
	if HOS[faction[u] * AD.FACTION_MAX + (0 if pid == 0 else AD.PLAYER_FAC_BASE + pid - 1)] == 0:     # (as in _act)
		target[u] = -1
		stand[u] = 0
		return
	var h = sim.players[pid].hero
	var hx: int = h.x
	var hy: int = h.y
	var dx := Defs.wrap_delta_sub(hx, x[u])
	var dy: int = hy - y[u]
	var reach := maxi(rng[u], MELEE_REACH)
	if dx * dx + dy * dy <= reach * reach and wet[u] == 0:
		stand[u] = 1
		if ready[u] < now + dt:
			strike_hero(u, pid)
		return
	stand[u] = 0
	var near := reach + spe[u] * dt
	if dt == 1 or dx * dx + dy * dy > near * near:
		_step(u, hx, hy, dt)
		return
	var k := _walk_in(u, hx, hy, reach, dt)
	if k > 0 and k < dt and wet[u] == 0:
		stand[u] = 1
		if ready[u] < now + k:
			ready[u] = now + k
		if ready[u] < now + dt:
			strike_hero(u, pid)

## Breaking a wall piece in the way (melee units blocked for STUCK_TICKS by a hostile wall).
func _act_break(u: int, dt: int) -> void:
	if wet[u] != 0:
		return     # no hacking at a wall from the water
	var w = los.walls
	var bk := brk[u]
	var bx := bk % Defs.WORLD_W
	var by := bk / Defs.WORLD_W
	if w == null or not w.blocks_move(bx, by, faction[u]):
		brk[u] = -1
		stuck[u] = 0
		return
	var px := bx * AD.SUB + AD.SUB / 2
	var py := by * AD.SUB + AD.SUB / 2
	var dx := Defs.wrap_delta_sub(px, x[u])
	var dy := py - y[u]
	var r := maxi(rng[u], MELEE_REACH) + AD.SUB / 2
	if dx * dx + dy * dy > r * r:
		stand[u] = 0
		var near := r + spe[u] * dt
		if dt == 1 or dx * dx + dy * dy > near * near:
			_step(u, px, py, dt)
			return
		var k := _walk_in(u, px, py, r, dt)
		if k == 0 or k >= dt:
			return
		if ready[u] < now + k:
			ready[u] = now + k
	stand[u] = 1
	var guard := 0
	while ready[u] < now + dt and guard < 8:
		strike_wall(u, bx, by)
		guard += 1

## Blocked for STUCK_TICKS: a hostile wall piece ahead gets broken (enemies break walls); otherwise give
## the slot back and pick again next think.
func _unstick(u: int, v: int) -> void:
	stuck[u] = 0
	# the way is blocked by a man within reach (a guard plugging a gap): cut through him instead of waiting
	var r := maxi(rng[u], MELEE_REACH)
	var e := _pick(u, r, r)
	if e >= 0 and e != v:
		_set_target(u, e)
		_take_slot(u, e)
		return
	var w = los.walls
	if w != null:
		var d := Los.dir8(Defs.wrap_delta_sub(x[v], x[u]), y[v] - y[u])
		for k in 3:
			var dd: int = (d + (0 if k == 0 else (1 if k == 1 else 7))) & 7
			var ax: int = (x[u] >> 8) + Los.DX8[dd]
			var ay: int = (y[u] >> 8) + Los.DY8[dd]
			if w.blocks_move(ax, ay, faction[u]):
				if _gap_near(Defs.tkey(ax, ay), faction[u]):
					break      # an opening is close: queue for it instead of hacking at the wall
				brk[u] = Defs.tkey(ax, ay)
				stand[u] = 0
				return
	var s := slot[u]
	if s >= 0 and v >= 0:
		mmask[v] &= ~(1 << s)
		slot[u] = -1
	wait_t[u] = now

## Swim pace: SWIM_SPEED_PCT % of a move budget. The dropped fraction is dithered by (tick, unit), so slow units
## keep the exact mean pace (6 sub/tick would floor to 2 = 33 %) with integer math only (lockstep-safe).
func _swim_pace(budget: int, u: int) -> int:
	return (budget * Defs.SWIM_SPEED_PCT + (now * 61 + u * 37) % 100) / 100

## Move u toward SUB (tx, ty) for dt ticks at its effective speed, tile by tile (walls, terrain, buildings
## and enemy-held tiles block; it slides along an axis when it can). Returns true on arrival.
func _step(u: int, tx: int, ty: int, dt: int) -> bool:
	if mover[u] != 0:
		return _vstep(u, tx, ty, dt)   # v0.2.1 L7: vehicles (foot rows take the walk below unchanged)
	var budget := spe[u] * dt
	if _slows:   # defences.gd H7: a sprung spike trap slows (defences.has_slows(), read once at the top of tick)
		budget = budget * defences.speed_pct(u, now) / 100
	var w0 := wet[u]
	if w0 != 0:
		budget = _swim_pace(budget, u)     # swimming
	if budget <= 0:
		return false
	# v021-ladder2: a foot row blocked on its last step (stuck > 0) tries again every 2nd tick, by id parity, while it
	# acts every tick (a hot or closing row): the press at a crowded front no longer retries every blocked step every
	# tick. Its stuck count still grows every tick, so _unstick comes on the same tick as before; when the way clears
	# it walks at most a tick later. A row already where it is going takes the walk (it arrives, as before). Not on
	# the warm pass (_wide): its _walk_in steps a whole window one tick at a time, all on one sim tick.
	if dt == 1 and not _wide and stuck[u] > 0 and ((u ^ now) & 1) != 0 and (x[u] != posmod(tx, Defs.WORLD_W_SUB) or y[u] != ty):
		stuck[u] += 1
		return false
	_stx = tx
	_sty = ty
	var moved := 0
	var arrived := false
	var ptx := posmod(tx, Defs.WORLD_W_SUB)
	while budget > 0:
		var dx := tx - x[u]
		if dx > HALF_W or dx <= -HALF_W:
			dx = Defs.wrap_delta_sub(tx, x[u])
		var dy := ty - y[u]
		var adx := dx if dx >= 0 else -dx
		var ady := dy if dy >= 0 else -dy
		if adx == 0 and ady == 0:
			arrived = true
			break
		var dist := (adx if adx > ady else ady) + ((ady if adx > ady else adx) * 106 >> 8)
		var s := budget if budget < 192 else 192
		var nx: int
		var ny: int
		var ox0 := x[u]
		var oy0 := y[u]
		if dist <= s:
			nx = tx
			ny = ty
			s = dist
		else:
			nx = ox0 + dx * s / dist
			ny = oy0 + dy * s / dist
		budget -= s
		var pnx := nx if nx >= 0 and nx < Defs.WORLD_W_SUB else posmod(nx, Defs.WORLD_W_SUB)
		if ny >= 0 and ny < Defs.WORLD_H_SUB and (pnx >> 8) == (ox0 >> 8) and (ny >> 8) == (oy0 >> 8):
			x[u] = pnx      # _enter's same-tile case, inline
			y[u] = ny
			moved += s
		elif _enter(u, nx, ny):
			moved += s
		elif posmod(nx, Defs.WORLD_W_SUB) != ox0 and _enter(u, nx, oy0):
			moved += s
		elif ny != oy0 and _enter(u, ox0, ny):
			moved += s
		else:
			stuck[u] += dt
			break
		if wet[u] != w0:
			# into or out of the water mid-window (warm): the rest of the budget at the new pace
			budget = _swim_pace(budget, u) if w0 == 0 else budget * 100 / Defs.SWIM_SPEED_PCT
			w0 = wet[u]
		if x[u] == ptx and y[u] == ty:
			arrived = true
			break
	if moved > 0:
		mvt[u] += dt if dt == 1 else mini(dt, (moved + spe[u] - 1) / spe[u])   # warm: the ticks it really walked
		run[u] += moved
		stuck[u] = 0
		if not arrived:
			# face[u] = Los.dir8(Defs.wrap_delta_sub(tx, x[u]), ty - y[u]), inline
			var fdx := tx - x[u]
			if fdx > HALF_W or fdx <= -HALF_W:
				fdx = Defs.wrap_delta_sub(tx, x[u])
			var fdy := ty - y[u]
			var fax := fdx if fdx >= 0 else -fdx
			var fay := fdy if fdy >= 0 else -fdy
			if fax * 5 > fay * 12:
				face[u] = 0 if fdx >= 0 else 4
			elif fay * 5 > fax * 12:
				face[u] = 2 if fdy >= 0 else 6
			elif fdx >= 0:
				face[u] = 1 if fdy >= 0 else 7
			else:
				face[u] = 3 if fdy >= 0 else 5
	return arrived

## v0.2.1 (lane L7): a vehicle row's move (mover != FOOT). An empty tank stands still (it still fights); a vehicle
## stuck Vehicles.STUCK_PATH ticks queues an A* path (vehicles.gd: one per squad and mover) and drives its
## waypoints, then steers straight to the goal again. Returns true on arrival.
func _vstep(u: int, tx: int, ty: int, dt: int) -> bool:
	if fuelmax[u] > 0 and fuel[u] <= 0:
		return false
	if _sroute and mover[u] == AD.Mover.SHIP and ships.route.has(u):
		if state[u] == AD.St.MOVE:
			return _sfollow(u, tx, ty, dt)     # Navy N2: sailing a planned route
		return _vmove(u, tx, ty, dt)
	if vwp[u] > 0:
		var k: int = veh.waypoint(self, u, Defs.tkey(posmod(tx, Defs.WORLD_W_SUB) >> 8, ty >> 8))
		vwp[u] = veh.wp_vwp
		if k >= 0:
			_vmove(u, (k % Defs.WORLD_W) * AD.SUB + AD.SUB / 2, (k / Defs.WORLD_W) * AD.SUB + AD.SUB / 2, dt)
			if stuck[u] >= Vehicles.STUCK_PATH * 4:
				vwp[u] = 0     # blocked on its path (men, a new building): steer straight, ask again
			return false
	var arrived := _vmove(u, tx, ty, dt)
	if not arrived and stuck[u] >= Vehicles.STUCK_PATH and vwp[u] == 0:
		veh.request(self, u, tx, ty, now)
	return arrived

## _step's walk for a vehicle: speed by the tile it stands on (wheeled on a road x1.5, tracked in forest x0.5),
## tile changes through _venter (mover profile, fuel burn); stops when the tank runs dry.
func _vmove(u: int, tx: int, ty: int, dt: int) -> bool:
	var mv := mover[u]
	var budget := spe[u] * dt
	if _slows:
		budget = budget * defences.speed_pct(u, now) / 100
	budget = budget * Vehicles.speed_pct(mv, los.tile(x[u] >> 8, y[u] >> 8),
		mv == AD.Mover.WHEELED and veh.is_road(self, tk[u])) / 100
	if budget <= 0:
		return false
	var moved := 0
	var arrived := false
	var ptx := posmod(tx, Defs.WORLD_W_SUB)
	while budget > 0:
		var dx := tx - x[u]
		if dx > HALF_W or dx <= -HALF_W:
			dx = Defs.wrap_delta_sub(tx, x[u])
		var dy := ty - y[u]
		var adx := dx if dx >= 0 else -dx
		var ady := dy if dy >= 0 else -dy
		if adx == 0 and ady == 0:
			arrived = true
			break
		var dist := (adx if adx > ady else ady) + ((ady if adx > ady else adx) * 106 >> 8)
		var s := budget if budget < 192 else 192
		var nx: int
		var ny: int
		var ox0 := x[u]
		var oy0 := y[u]
		if dist <= s:
			nx = tx
			ny = ty
			s = dist
		else:
			nx = ox0 + dx * s / dist
			ny = oy0 + dy * s / dist
		budget -= s
		if _venter(u, nx, ny):
			moved += s
		elif posmod(nx, Defs.WORLD_W_SUB) != ox0 and _venter(u, nx, oy0):
			moved += s
		elif ny != oy0 and _venter(u, ox0, ny):
			moved += s
		else:
			stuck[u] += dt
			break
		if x[u] == ptx and y[u] == ty:
			arrived = true
			break
		if fuelmax[u] > 0 and fuel[u] <= 0:
			break
	if moved > 0:
		mvt[u] += dt if dt == 1 else mini(dt, (moved + spe[u] - 1) / spe[u])
		run[u] += moved
		stuck[u] = 0
		if not arrived:
			face[u] = Los.dir8(Defs.wrap_delta_sub(tx, x[u]), ty - y[u])
	return arrived

## _enter for a vehicle: its mover profile may refuse the new tile (wheeled: forest, boulders; on a diagonal both
## side tiles too); each tile changed burns fuel (Vehicles.burn; fuelmax 0 never burns).
func _venter(u: int, nx: int, ny: int) -> bool:
	var mv := mover[u]
	if mv == AD.Mover.SHIP:
		return _senter(u, nx, ny)     # Navy N2: water only (channel rule), a landing craft onto its beach
	var ntx := posmod(nx, Defs.WORLD_W_SUB) >> 8
	var nty := ny >> 8
	var otx := x[u] >> 8
	var oty := y[u] >> 8
	if ntx == otx and nty == oty:
		return _enter(u, nx, ny)
	if Vehicles.deck_low(los.world, ntx, nty):
		return false   # v0.2.2: a footbridge or stone bridge won't carry a vehicle
	if mv == AD.Mover.WHEELED:
		if not Vehicles.may_enter(mv, los.tile(ntx, nty)):
			return false
		if ntx != otx and nty != oty and (not Vehicles.may_enter(mv, los.tile(ntx, oty))
				or not Vehicles.may_enter(mv, los.tile(otx, nty))):
			return false
	if not _enter(u, nx, ny):
		return false
	if fuelmax[u] > 0:
		fuel[u] = maxi(0, fuel[u] - Vehicles.burn(mv))
	return true

## Put u at SUB (nx, ny) if it may stand there. Tile changes check terrain, buildings, walls and enemy-held
## tiles, then refresh the cached tile, elevation, concealment, occupancy and hash cell.
func _enter(u: int, nx: int, ny: int) -> bool:
	nx = posmod(nx, Defs.WORLD_W_SUB)
	if ny < 0 or ny >= Defs.WORLD_H_SUB:
		return false
	var ntx := nx >> 8
	var nty := ny >> 8
	if ntx == x[u] >> 8 and nty == y[u] >> 8:
		x[u] = nx
		y[u] = ny
		return true
	var f := faction[u]
	if (flags[u] & AD.F_WHEELS) != 0 and not los.world.decks.is_empty() \
			and int(los.world.decks.get(nty * Defs.WORLD_W + ntx, 0)) == 1:
		return false   # v0.2.2: a wooden footbridge carries no wheels (guns, wagons)
	if _avoid and f == AD.Faction.BANDIT and defences.avoids(ntx, nty, f):
		return false   # defences.gd H7b: bandits step around an armed trap (the slide in _step tries the other axes)
	if _blk:
		var bf: int = orders.blk.get(nty * Defs.WORLD_W + ntx, -1)
		if bf >= 0 and HOS[f * AD.FACTION_MAX + bf] != 0:
			return false   # map-command lane: a manned blockade line; units hostile to its squad cannot step onto it
	# enemy-held tile first (the common refusal in a press; every check here is a pure read, so the order
	# does not change the answer)
	var nk := nty * Defs.WORLD_W + ntx     # Defs.tkey (ntx is already in 0..WORLD_W-1)
	var o: int = occ.get(nk, 0)
	if o != 0:
		if (o >> 16) != f + 1:
			return false
		if _narrow(ntx, nty, f) and state[u] != AD.St.ROUT and (state[u] == AD.St.FIGHT or stuck[u] < AD.GAP_SQUEEZE):
			return false     # a 1-tile gap holds one man: the rest queue (routers push through; a marcher stuck
			                 # GAP_SQUEEZE ticks squeezes by, so two files meeting in a long 1-wide pass never lock)
	# walkable, no squeezing diagonally between two blocked tiles (wall corners, a plugged gap), then the new
	# tile's elev and conceal: one los call (Los.enter_info), -1 = refused
	var ei: int = los.enter_info(ntx, nty, x[u] >> 8, y[u] >> 8, f, swm[u] != 0)
	if ei < 0:
		return false
	var w := 0
	if ei >= Los.WET:
		# wading in from dry land: only for a swim it can finish (no more than SWIM_RUN_MAX tiles of open water toward
		# where it is going); else it stops at the bank (a router, a man already swimming keep going). A chase never
		# wades in unless it is the squad's ATTACK order target (orders cross water; a target it picked itself does not)
		if wet[u] == 0 and ((state[u] == AD.St.FIGHT and not _ordered_chase(u)) \
				or los.water_run(ntx, nty, _stx >> 8, _sty >> 8, Defs.SWIM_RUN_MAX) > Defs.SWIM_RUN_MAX):
			return false
		w = 1
		ei -= Los.WET
		_swim_live = true
	# _occ_dec(tk[u]) then _occ_inc(nk, f), inline
	var ok0 := tk[u]
	var oo: int = occ.get(ok0, 0)
	var mix := not _mix.is_empty()
	if mix and _mix.has(ok0):
		_occ_mix(ok0, f, -1)
	elif oo != 0:
		oo -= 1
		if (oo & 0xffff) == 0:
			occ.erase(ok0)
		else:
			occ[ok0] = oo
	oo = occ.get(nk, 0)
	if mix and _mix.has(nk):
		_occ_mix(nk, f, 1)
	else:
		occ[nk] = (((f + 1) << 16) | 1) if oo == 0 else oo + 1
	x[u] = nx
	y[u] = ny
	tk[u] = nk
	elev[u] = ei >> 1
	conc[u] = ei & 1
	wet[u] = w
	spatial.move(u, nx, ny)
	return true

## Once a tick while anyone swims or is getting their breath back: a swimmer uses BREATH_REFILL_TICKS of `air` a
## tick (ARMY_BREATH_TICKS ticks of breath); with none left it drowns, DROWN_PCT_PER_SEC of max hp a second, down to
## death (a knocked-out man in the water drowns at the next one). On dry land the breath comes back in
## BREATH_REFILL_TICKS ticks. Ascending ids, integers only.
func _breath_tick() -> void:
	var full := Defs.ARMY_BREATH_TICKS * Defs.BREATH_REFILL_TICKS
	var any := false
	for u in n:
		var a := air[u]
		if wet[u] == 0:
			if a == 0:
				continue
			a = mini(a, full) - Defs.ARMY_BREATH_TICKS
			air[u] = a if a > 0 else 0
			any = any or a > 0
			continue
		if state[u] == AD.St.FREE:
			wet[u] = 0
			air[u] = 0
			continue
		any = true
		var hit := false
		if a < full:
			a += Defs.BREATH_REFILL_TICKS
			if a >= full:
				a = full
				hit = true        # out of breath: the first mouthful of water now
		else:
			a += 1
			if a >= full + Defs.TICK_RATE:
				a = full
				hit = true
		air[u] = a
		if hit:
			_drown(u)
	_swim_live = any

func _drown(u: int) -> void:
	if state[u] != AD.St.DOWNED:
		hp[u] -= hpmax[u] * Defs.DROWN_PCT_PER_SEC / 100
		if hp[u] > 0:
			return
	_die(u, -1, "drowned")
	wet[u] = 0
	air[u] = 0

## A 1-tile gap for `fac`: blocked (wall, terrain, building) on both sides along x or along y. One fighting man
## fills it (_enter), so a gap in a wall really is held by whoever stands in it.
func _narrow(tx: int, ty: int, fac: int) -> bool:
	if not los.walkable(tx - 1, ty, fac) and not los.walkable(tx + 1, ty, fac):
		return true
	return not los.walkable(tx, ty - 1, fac) and not los.walkable(tx, ty + 1, fac)

# --- Adapters ----------------------------------------------------------------------------------------

## External damage (hero swings, traps, fire): same no-one-shot cap, then the normal down/death rules.
func damage(u: int, milli: int, by: int = -1) -> void:
	if not is_live(u) or state[u] == AD.St.DOWNED or milli <= 0:
		return
	hp[u] -= mini(milli, hpmax[u] * AD.HIT_CAP_PCT / 100)
	aware[u] = now + AD.AWARE_TICKS
	if hp[u] <= 0:
		_down(u, by)

## The unit hostile to player pid nearest SUB (px, py) within `reach` SUB, for that hero's attack; -1 none.
## pid -1 = the acting player (sim.acting; 0 when no Sim is bound, as between ticks).
func hero_target(px: int, py: int, reach: int, pid: int = -1) -> int:
	if pid < 0:
		pid = sim.acting if sim != null else 0
	var pf := AD.player_faction(pid) * AD.FACTION_MAX
	var cnt: int = spatial.query(px, py, 1, _pbuf)
	var best := -1
	var bd := reach * reach + 1
	for i in cnt:
		var w := _pbuf[i]
		if state[w] == AD.St.FREE or state[w] == AD.St.DOWNED or HOS[pf + faction[w]] == 0:
			continue
		var dx := Defs.wrap_delta_sub(x[w], px)
		var dy := y[w] - py
		var d := dx * dx + dy * dy
		if d < bd or (d == bd and w < best):
			bd = d
			best = w
	return best

## Lanchester power of a faction's standing units in a tile rect (model 6.1): (sum isqrt(hp x dps10))^2 / 10000.
func power(fac: int, r: Rect2i) -> int:
	var s := 0
	for u in alive_in_rect(r):
		if faction[u] == fac and state[u] != AD.St.DOWNED:
			s += AD.isqrt((hp[u] / AD.MILLI) * dmg[u] * 300 / maxi(1, cdmax[u]))
	return s * s / 10000

## Recent causes for a squad (morale breaks, ambushes, leader deaths, losses), newest last.
func why(sq: int) -> Array:
	var out: Array = []
	for e in log_why:
		if int(e.sq) == sq:
			out.append({"cause": e.cause, "bp": e.bp, "evidence": e.evidence})
	return out

## UI summary (the view calls it about 4 times a second; unit arrays may be read directly, read-only).
func snapshot() -> Dictionary:
	var sqs: Array = []
	for sq in squads.n:
		if squads.alive[sq] == 0:
			continue
		var m: PackedInt32Array = squads.members[sq]
		var up := 0
		var mor := 0
		for w in m:
			if state[w] != AD.St.DOWNED:
				up += 1
				mor += morale[w]
		sqs.append({"id": sq, "faction": squads.faction[sq], "n": m.size(), "up": up,
			"morale": mor / maxi(1, up), "lod": squads.lod[sq], "op": AD.OP_NAMES[squads.op[sq]],
			"leader": squads.leader[sq]})
	return {"live": live, "hot": n_hot, "warm": n_warm, "squads": sqs, "fx_head": fx_head}

# --- Commands ----------------------------------------------------------------------------------------

## Apply an army command (validated by commands_army.gd). Returns "" or the refusal reason.
func apply_command(cmd: Dictionary) -> String:
	const CA = preload("res://sim/army/commands_army.gd")
	if String(cmd.get("type", "")) == "army_order" and orders != null:
		# queues, patrol / guard, shift-queue ("q"), formations and ownership (all-or-nothing): orders_army.gd.
		# "by" absent = single player, tests and replays: any squad (as before); >= 0 = only that player's squads
		return orders.apply_order(self, cmd, int(cmd.get("by", -1)))
	var e: String = CA.validate(cmd)
	if e != "":
		return e
	match String(cmd.type):
		"army_order":
			var opn := AD.OP_NAMES.find(String(cmd.op))
			var stop := String(cmd.op) == "stop"
			for s in cmd.get("squads", []):
				var sq := int(s)
				if not squads.is_live(sq) or opn < 0 and not stop:
					continue
				set_order(sq, AD.Op.IDLE if stop else opn, int(cmd.get("x", -1)), int(cmd.get("y", -1)), int(cmd.get("target", -1)))
		"army_focus":
			# one list per player (contract decision B): the sender's (by; absent = player 0, as sim.acting)
			var fl := PackedInt32Array()
			var pts: Array = cmd.get("points", [])
			for i in mini(AD.FOCUS_MAX, pts.size()):
				fl.append(int(pts[i][0]) * AD.SUB + AD.SUB / 2)
				fl.append(int(pts[i][1]) * AD.SUB + AD.SUB / 2)
			var pid := int(cmd.get("by", 0))
			if pid <= 0:
				focus = fl
			elif pid < AD.PLAYERS_MAX:
				while focus_mp.size() < pid:
					focus_mp.append(PackedInt32Array())
				focus_mp[pid - 1] = fl
		"squad_set":
			var sq := int(cmd.sq)
			if not squads.is_live(sq):
				return "no such squad"
			match String(cmd.key):
				"formation":
					squads.form[sq] = clampi(int(cmd.value), 0, AD.FORMS.size() - 1)
				"stance":
					squads.stance[sq] = clampi(int(cmd.value), 0, 2)
				"rally":
					var p: Array = cmd.value
					squads.rally_x[sq] = int(p[0]) * AD.SUB + AD.SUB / 2 if int(p[0]) >= 0 else -1
					squads.rally_y[sq] = int(p[1]) * AD.SUB + AD.SUB / 2 if int(p[0]) >= 0 else -1
		"army_spawn":
			var sq := int(cmd.get("squad", -1))
			if CA.spawns_plane(cmd):    # navy-n14 (dev/test): planes park at an own airport berth, or the spawn is refused
				var why := plane_spawn_refusal(int(cmd.faction), int(cmd.x), int(cmd.y), int(cmd.get("n", 1)))
				if why != "":
					return why
			if sq == -2:
				sq = squads.create(int(cmd.faction))
			if CA.spawns_plane(cmd):
				spawn_planes(AD.kind_index(String(cmd.kind)), int(cmd.faction), int(cmd.x), int(cmd.y), int(cmd.get("n", 1)), sq)
				return ""
			for i in int(cmd.get("n", 1)):
				spawn(String(cmd.kind), int(cmd.faction), int(cmd.x) * AD.SUB + AD.SUB / 2 + (i % 4) * AD.SUB,
					int(cmd.y) * AD.SUB + AD.SUB / 2 + (i / 4) * AD.SUB, sq)
		"ship_order":       # navy-n5 (PROTO 7): validate checked the shape; sail checks the water
			return sail(int(cmd.sq), CA.pts_of(cmd.pts))
		"unload_at":
			return unload_at(int(cmd.sq), Vector2i(int(cmd.x), int(cmd.y)), CA.pts_of(cmd.get("pts", [])))
		"return_to_base":
			return return_to_base(int(cmd.sq), CA.pts_of(cmd.get("pts", [])))
		"air_order":        # navy-n3: validate checked the shape; air.gd checks the planes, their fuel and the airports
			return Air.order(self, int(cmd.sq), String(cmd.op), int(cmd.get("x", -1)), int(cmd.get("y", -1)))
		"ship_board":       # navy-n14: the Load troops button
			return board_squads(int(cmd.sq))
	return ""

## Squad order (tile coords x, y; -1 = none). Lane A2 wraps this with queues, patrols and formations.
func set_order(sq: int, op: int, tx: int, ty: int, tgt: int = -1) -> void:
	if _sroute:
		_sail_drop(sq)     # Navy N2: any new order ends the squad's planned routes (sail() sets them after this)
	squads.op[sq] = op
	squads.ox[sq] = tx * AD.SUB + AD.SUB / 2 if tx >= 0 else -1
	squads.oy[sq] = ty * AD.SUB + AD.SUB / 2 if tx >= 0 else -1
	squads.otarget[sq] = tgt
	if op == AD.Op.FIRE_AREA:
		fire_area(sq, tx, ty)      # v0.2.1 L6: the squad's indirect guns shell this tile (combat.gd fire_area_act)
	elif not _fa.is_empty() and fire_area_tx(sq) >= 0:
		fire_area(sq, -1, 0)       # another order ends the barrage
	for u in squads.members[sq]:
		var su := state[u]
		if su == AD.St.DOWNED or su == AD.St.ROUT or su == AD.St.GARRISON:
			continue     # a garrisoned row holds its tower (ungarrison takes it out)
		if op == AD.Op.RETREAT or op == AD.Op.MOVE or op == AD.Op.IDLE:
			if op != AD.Op.MOVE or squads.stance[sq] != AD.Stance.AGGRESSIVE:
				release_target(u)
				stand[u] = 0
		wait_t[u] = -1      # a new order: every member looks round at its next think (not at its scan phase)
		if target[u] == -1:
			state[u] = AD.St.IDLE
			if squads.ox[sq] >= 0 and op != AD.Op.IDLE and op != AD.Op.HOLD and op != AD.Op.FIRE_AREA:
				_order_goal(u, sq)
				state[u] = AD.St.MOVE

# --- Navy N2: ships ---------------------------------------------------------------------------------------
# A ship (mover SHIP) on a planned route (sail) follows its WaterRoute polyline waypoint by waypoint (ship.gd keeps
# the records), never a path search. It moves on its SHIP_K phase only, SHIP_K ticks' worth (the hot loop skips the
# off phases), on water tiles inside an all-water 2x2 square (Ships.sail_ok; a bridge deck is gravel, so it blocks).
# A landing craft with a beach tile runs onto it at the end (dry, walkable, next to the last waypoint) and unloads
# its riders there. Every tile changed burns fuel (Vehicles.BURN_SHIP); an empty tank stops it where it is.
# Riders (board) are off the map: no hash cell, no occupancy, out of the think / act lists, hidden in the view;
# their rows follow the craft and come back (_sput) when it beaches, sinks or they fall.

## Spawn a ship of kind `k` (id or index; its "mover" must be SHIP) for faction `fac` on the nearest tile it may
## sail within 8 tiles of tile (tx, ty). Returns the row, or -1 (not a ship, no water). Tests, QA, the arena.
func spawn_ship(k, fac: int, tx: int, ty: int, sq: int = -1) -> int:
	var ki: int = k if typeof(k) == TYPE_INT else AD.kind_index(String(k))
	if ki < 0 or int(AD.UNITS[ki].get("mover", 0)) != AD.Mover.SHIP:
		return -1
	var p: Vector2i = Ships.find_water(los, tx, ty, 8)
	if p.x < 0:
		return -1
	return spawn(ki, fac, p.x * AD.SUB + AD.SUB / 2, p.y * AD.SUB + AD.SUB / 2, sq)

## navy-n14 (army_spawn of a plane kind, dev/test only): the airport record ({} = none) of faction fac's player nearest
## tile (tx, ty) (Manhattan to its berth, x wraps; ties the lower port id) with `add` free berths (Air.berth_refusal).
## Needs the port registry (army.sim: Sim binds it around a plane army_spawn).
func plane_airport(fac: int, tx: int, ty: int, add: int) -> Dictionary:
	var pid := AD.faction_pid(fac)
	var tr = Air._ports(self)
	if pid < 0 or tr == null:
		return {}
	var ids: Array = tr.ports.keys()
	ids.sort()
	var best := {}
	var bd := 0
	for id in ids:
		var p: Dictionary = Air._own_airport(self, int(id), pid)
		if p.is_empty() or Air.berth_refusal(self, p, add) != "":
			continue
		var b: Vector2i = p.berth
		var d := absi(Defs.wrap_dx(b.x, posmod(tx, Defs.WORLD_W))) + absi(b.y - ty)
		if best.is_empty() or d < bd:
			best = p
			bd = d
	return best

const E_SPAWN_PLANE_NPC := "planes spawn only for a player's faction"
const E_SPAWN_PLANE_PORT := "no own airport with %d free berths (build one, or spawn fewer planes)"
## "" if n planes of faction fac may spawn (an own airport with n free berths), else the refusal.
func plane_spawn_refusal(fac: int, tx: int, ty: int, n_: int) -> String:
	if AD.faction_pid(fac) < 0:
		return E_SPAWN_PLANE_NPC
	return E_SPAWN_PLANE_PORT % n_ if plane_airport(fac, tx, ty, n_).is_empty() else ""

## n planes of kind ki for faction fac on the berth of plane_airport (checked first), based there (Air.park, as a
## recruit). Returns the rows (empty = refused).
func spawn_planes(ki: int, fac: int, tx: int, ty: int, n_: int, sq: int = -1) -> PackedInt32Array:
	var out := PackedInt32Array()
	var p := plane_airport(fac, tx, ty, n_)
	if p.is_empty() or ki < 0:
		return out
	var b: Vector2i = p.berth
	for i in n_:
		var u := spawn(ki, fac, b.x * AD.SUB + AD.SUB / 2, b.y * AD.SUB + AD.SUB / 2, sq)
		Air.park(self, u, int(p.id))
		out.append(u)
	return out

## Order squad `sq`'s ships along waypoints `pts` (tile Vector2i, or [x, y]; WaterRoute.validate with the ship rule
## and SHIP_RANGE), a landing craft then onto `beach` (a dry tile 4-next to the last waypoint; (-1, -1) = none).
## Returns "" or the reason it was refused (WaterRoute.reason_text, or this lane's own lines).
func sail(sq: int, pts: Array, beach: Vector2i = Vector2i(-1, -1)) -> String:
	if sq < 0 or not squads.is_live(sq):
		return "no such squad"
	var vp: Array = []
	for p in pts:
		if typeof(p) == TYPE_VECTOR2I:
			vp.append(p)
		elif typeof(p) == TYPE_ARRAY and p.size() == 2 and typeof(p[0]) == TYPE_INT and typeof(p[1]) == TYPE_INT:
			vp.append(Vector2i(p[0], p[1]))
		else:
			return WaterRoute.reason_text(WaterRoute.R_TAMPERED, true, WaterRoute.SHIP_RANGE)
	var code: int = WaterRoute.validate(los.world, vp, true, WaterRoute.SHIP_RANGE)
	if code != WaterRoute.R_NONE:
		return WaterRoute.reason_text(code, true, WaterRoute.SHIP_RANGE, WaterRoute.last_deck)
	var lp: Vector2i = vp[vp.size() - 1]
	var bk := -1
	if beach != Vector2i(-1, -1):
		var bx := posmod(beach.x, Defs.WORLD_W)
		if beach.y < 0 or beach.y >= Defs.WORLD_H or absi(Defs.wrap_dx(bx, lp.x)) + absi(beach.y - lp.y) != 1:
			return "the beach must be next to the route's end"
		if los.tile(bx, beach.y) == Defs.Terrain.WATER or los.world.is_deck(bx, beach.y) \
				or not los.walkable(bx, beach.y, squads.faction[sq]):
			return "a landing craft can't beach there"
		bk = beach.y * Defs.WORLD_W + bx
	var any := false
	var lc := false
	for u in squads.members[sq]:
		if _sail_able(u):
			any = true
			lc = lc or (flags[u] & AD.F_LANDING) != 0
	if not any:
		return "no ship in the squad"
	if bk >= 0 and not lc:
		return "only a landing craft beaches"
	if orders != null:
		orders.clear(sq)
	squads.post_x[sq] = -1
	squads.post_y[sq] = -1
	squads.post_r[sq] = 0
	set_order(sq, AD.Op.MOVE, lp.x, lp.y)
	var rec := Ships.make(vp, -1)
	var recb := Ships.make(vp, bk) if bk >= 0 else rec
	for u in squads.members[sq]:
		if not _sail_able(u):
			continue
		ships.route[u] = recb if (flags[u] & AD.F_LANDING) != 0 else rec
		vwp[u] = Ships.nearest(rec, x[u] >> 8, y[u] >> 8)
		stuck[u] = 0
	_sroute = true
	return ""

func _sail_able(u: int) -> bool:
	var st := state[u]
	return mover[u] == AD.Mover.SHIP and st != AD.St.DOWNED and st != AD.St.ROUT and st != AD.St.GARRISON

# --- navy-n5: UNLOAD_AT / RETURN_TO_BASE (commands_army.gd NAVY_TYPES) ---------------------------------------------
# Both end in sail(), so the water rules (WaterRoute.validate, ship rule, SHIP_RANGE; no land, no bridge deck) are N2's.
# A ship squad near an own finished dock / harbour counts as home for supply (_sup_home: refuel through
# Supply.top_up_units). Derived from positions and the port registry only: no new saved state.

const NAVY_HOME_R := 10             # tiles from an own dock / harbour berth a ship squad's leader counts as in port
const NAVY_FIND_R := 8              # == ColonyArmy._port_site: launch water searched round the berth
const _NB_X := [1, -1, 0, 0]          # east, west, south, north
const _NB_Y := [0, 0, 1, -1]

## Squad `sq`'s landing craft sail `pts` and run onto `beach` (dry tile); their troops step ashore (N2's _unload).
## pts [] = one straight leg from the first landing craft to the beach's open-water side nearest it.
func unload_at(sq: int, beach: Vector2i, pts: Array) -> String:
	if sq < 0 or not squads.is_live(sq):
		return "no such squad"
	var c := _navy_lead(sq, true)
	if c < 0:
		return "only a landing craft unloads"
	if beach.y < 0 or beach.y >= Defs.WORLD_H or los.world == null:
		return "that is off the map"
	var bt := Vector2i(posmod(beach.x, Defs.WORLD_W), beach.y)
	if los.tile(bt.x, bt.y) == Defs.Terrain.WATER:
		return "a landing craft beaches on dry land"
	if pts.is_empty():
		var w := unload_way(Vector2i(x[c] >> 8, y[c] >> 8), bt)
		if w.has("err"):
			return String(w.err)
		pts = w.pts
	return sail(sq, pts, bt)

## Squad `sq`'s ships sail to navy_base(sq) (the nearest own finished dock / harbour) on `pts` (it must end on that
## port's launch water) or, pts [], one straight leg; in port, _sup_home tops them up. Already there = "".
func return_to_base(sq: int, pts: Array) -> String:
	if sq < 0 or not squads.is_live(sq):
		return "no such squad"
	var u := _navy_lead(sq, false)
	if u < 0:
		return "no ship in the squad"
	var b := navy_base(sq)
	if b.is_empty():
		return "no finished dock or harbour of yours to go back to"
	var at: Vector2i = b.at
	if pts.is_empty():
		var w := return_way(Vector2i(x[u] >> 8, y[u] >> 8), at)
		if w.has("err"):
			return String(w.err)
		pts = w.pts
		if pts.is_empty():
			return ""
	elif pts[pts.size() - 1] != at:
		return "that route does not end at your nearest port"
	return sail(sq, pts)

## navy-n6: what unload_at sails with no clicked waypoints, for a landing craft at tile `ct` and beach `bt`:
## {"pts": [start, beach water side]} = today's straight leg when WaterRoute.validate passes it; else the planned
## water way (navy_way) to the nearest open-water side of the beach; or {"err": reason}. The UI previews the same.
func unload_way(ct: Vector2i, bt: Vector2i) -> Dictionary:
	var wt := _beach_water(bt, ct)
	if wt.x < 0:
		return {"err": "that beach has no open water beside it"}
	var st := ct if ct != wt else _beach_water(wt, wt, true)     # already beside it: join from a neighbour
	if st.x < 0:
		return {"err": "that beach has no open water beside it"}
	var goals: Array = []
	for i in 4:
		var nx := posmod(bt.x + int(_NB_X[i]), Defs.WORLD_W)
		var ny: int = bt.y + int(_NB_Y[i])
		if ny >= 0 and ny < Defs.WORLD_H and Ships.sail_ok(los, nx, ny):
			goals.append(Vector2i(nx, ny))
	return navy_way([st, wt], goals, "no water way to that beach")

## navy-n6: what return_to_base sails with no clicked waypoints from tile `ut` to the port's launch water `at`:
## {"pts": []} already there, {"pts": [ut, at]} the clear straight leg, the planned way, or {"err": reason}.
func return_way(ut: Vector2i, at: Vector2i) -> Dictionary:
	if ut == at:
		return {"pts": []}
	return navy_way([ut, at], [at], "no water way back to your port")

## navy-n6: a no-waypoint order's straight leg `leg` ([start, end]) as it is when WaterRoute.validate (ship rule,
## SHIP_RANGE) passes it or refuses it for anything but land / a narrow channel in the way (sail() then gives today's
## reason): old orders and replays are unchanged. Blocked (R_BLOCKED / R_NODRAFT): Ships.plan from the start to the
## nearest of `goals`, once, when the command applies. No way inside the planner's bounds = {"err": `none` + a hint}.
func navy_way(leg: Array, goals: Array, none: String) -> Dictionary:
	var code: int = WaterRoute.validate(los.world, leg, true, WaterRoute.SHIP_RANGE)
	if code != WaterRoute.R_BLOCKED and code != WaterRoute.R_NODRAFT:
		return {"pts": leg}
	var st: Vector2i = leg[0]
	if not Ships.sail_ok(los, st.x, st.y):
		var w1: Vector2i = Ships.find_water(los, st.x, st.y, 1)     # a beached craft backs off to the water beside it
		if w1.x < 0:
			return {"err": none + " (the ship is not on open water)"}
		st = w1
	var r: Dictionary = Ships.plan(los.world, st, goals)
	match int(r.code):
		Ships.P_OK:
			var pts: Array = r.pts
			return {"pts": pts if pts.size() >= 2 else leg}     # already on a goal: sail() answers as today
		Ships.P_FAR:
			return {"err": "too far to find a water way: click waypoints"}
		Ships.P_WINDING:
			return {"err": "the water way there is too winding: click waypoints"}
	return {"err": none}

## {port, bid, berth, at} of the own finished dock / harbour nearest squad `sq`'s first ship (Defs.tile_dist to the
## berth; ties: the lower port id), at = its launch water (Ships.find_water round the berth, as recruit launches);
## {} = no Sim / transport, no ship, or no such port with open water.
func navy_base(sq: int) -> Dictionary:
	var u := _navy_lead(sq, false)
	var tr = sim.get("transport") if sim != null else null
	if u < 0 or tr == null:
		return {}
	var pid: int = AD.faction_pid(squads.faction[sq])
	if pid < 0:
		return {}
	var from := Vector2i(x[u] >> 8, y[u] >> 8)
	var best := {}
	var bd := 1 << 30
	for p in tr.ports_of(pid):
		var k := int(p.kind)
		if k != _P_DOCK and k != _P_HARBOUR:
			continue
		var bv: Vector2i = p.berth
		var d := Defs.tile_dist(from, bv)
		if d >= bd:
			continue
		var at: Vector2i = Ships.find_water(los, bv.x, bv.y, NAVY_FIND_R)
		if at.x < 0:
			continue
		bd = d
		best = {"port": int(p.id), "bid": int(p.bid), "berth": bv, "at": at}
	return best

## navy-n5b: the own (pid) finished dock / harbour whose berth is nearest tile `t` within NAVY_HOME_R (Defs.tile_dist;
## ties: the lower port id) says where a ship there refuels: its "ob" (the outpost whose store feeds it, as freight
## and recruits), 0 = a home port (the colony stock); -1 = no such port.
func _navy_port_ob(pid: int, t: Vector2i) -> int:
	var tr = sim.get("transport") if sim != null else null
	if tr == null or pid < 0:
		return -1
	var best := -1
	var bd := NAVY_HOME_R + 1
	var bp := 1 << 30
	for p in tr.ports_of(pid):
		var k := int(p.kind)
		if k != _P_DOCK and k != _P_HARBOUR:
			continue
		var d := Defs.tile_dist(t, p.berth)
		if d < bd or (d == bd and int(p.id) < bp):
			bd = d
			bp = int(p.id)
			best = int(p.get("ob", 0))
	return best

## The lowest member of squad `sq` that can sail (a landing craft when `landing`); -1 = none.
func _navy_lead(sq: int, landing: bool) -> int:
	var best := -1
	for u in squads.members[sq]:
		if _sail_able(u) and (not landing or (flags[u] & AD.F_LANDING) != 0) and (best < 0 or u < best):
			best = u
	return best

## The 4-neighbour of `t` (east, west, south, north) a ship may sail nearest `from` (wrap-aware; ties: that order);
## `first` = the first such in that order. (-1, -1) = none.
func _beach_water(t: Vector2i, from: Vector2i, first: bool = false) -> Vector2i:
	var best := Vector2i(-1, -1)
	var bd := 1 << 30
	for i in 4:
		var nx := posmod(t.x + int(_NB_X[i]), Defs.WORLD_W)
		var ny: int = t.y + int(_NB_Y[i])
		if ny < 0 or ny >= Defs.WORLD_H or not Ships.sail_ok(los, nx, ny):
			continue
		var d := 0 if first else absi(Defs.wrap_dx(nx, from.x)) + absi(ny - from.y)
		if d < bd:
			bd = d
			best = Vector2i(nx, ny)
	return best

## Board squad `sq`'s foot soldiers (same faction, idle or moving, within `r` tiles: Ships.BOARD_R) onto landing craft
## `c`, up to its "carry" free places, by ascending id. Returns how many boarded.
## navy-n14: a landing craft also takes vehicles with a "board" place count (armored car / APC 4, light tank 6); the
## free places are "carry" minus the places its riders hold (places(); a foot soldier holds 1, so foot-only cargo
## counts exactly as before). A vehicle that does not fit its free places waits (the next row may still fit).
## navy-n10 j: also a carrying plane (air_transport, Mover.FLY with "carry"): air.gd boards its riders at takeoff
## with r = Air.PORT_R (whole squads only, it checks with boardable first).
func board(c: int, sq: int, r: int = Ships.BOARD_R) -> int:
	if c < 0 or c >= n or not is_live(c) or state[c] == AD.St.DOWNED:
		return 0
	if (flags[c] & AD.F_LANDING) == 0 and (mover[c] != AD.Mover.FLY or int(AD.UNITS[kind[c]].get("carry", 0)) <= 0):
		return 0
	if sq < 0 or not squads.is_live(sq):
		return 0
	var cap: int = int(AD.UNITS[kind[c]].get("carry", 0)) - held_places(c)
	var got := 0
	for u in squads.members[sq]:
		if cap <= 0:
			break
		if not boardable(c, u, r):
			continue
		var pl := places(u)
		if pl > cap:
			continue
		_clear_attackers(u)
		release_target(u)
		stand[u] = 0
		closing[u] = 0
		state[u] = AD.St.GARRISON
		spatial.remove(u)
		_occ_dec(tk[u], faction[u])
		wet[u] = 0
		x[u] = x[c]
		y[u] = y[c]
		tk[u] = tk[c]
		ships.add_rider(c, u)
		got += 1
		cap -= pl
	if got > 0:
		_ride = true
		_lists_dirty = true
	return got

## May row u board carrier c from where it stands: an own foot soldier (not fixed), idle or moving, not already
## aboard, within r tiles (Chebyshev, x wraps) of c's tile. (board's test; air.gd counts whole squads with it.)
## navy-n14: a vehicle with "board" places boards a landing craft (never a plane: air_transport stays foot-only).
func boardable(c: int, u: int, r: int) -> bool:
	if u == c or faction[u] != faction[c] or (flags[u] & AD.F_FIXED) != 0:
		return false
	if mover[u] != AD.Mover.FOOT and ((flags[c] & AD.F_LANDING) == 0 or places(u) <= 0):
		return false
	if (state[u] != AD.St.IDLE and state[u] != AD.St.MOVE) or ships.riding.has(u):
		return false
	return absi(Defs.wrap_dx(x[u] >> 8, x[c] >> 8)) <= r and absi((y[u] >> 8) - (y[c] >> 8)) <= r

## navy-n14: places row u takes aboard a landing craft: a foot soldier 1, a wheeled or tracked vehicle its unit's
## "board" count (armored car / APC 4, light tank 6), 0 = cannot board (heavy tank, SP gun: too big; ships, planes).
func places(u: int) -> int:
	var m := mover[u]
	if m == AD.Mover.FOOT:
		return 1
	if m == AD.Mover.WHEELED or m == AD.Mover.TRACKED:
		return int(AD.UNITS[kind[u]].get("board", 0))
	return 0

## navy-n14: the places carrier c's riders hold (foot only: == the rider count).
func held_places(c: int) -> int:
	var t := 0
	for v in ships.cargo.get(c, PackedInt32Array()):
		t += places(v)
	return t

## navy-n14 (command ship_board, the Load troops button): squad `sq`'s landing craft (ascending id) take aboard the
## own squads standing within Ships.BOARD_R of one of them, whole squads only (every live member idle or moving, on
## foot or a vehicle with "board" places), ascending squad id, while each fits a craft's free places. Returns ""
## when anyone boarded, else the refusal.
const E_BOARD_NO_LC := "only a landing craft takes troops aboard"
const E_BOARD_NONE := "no idle troops of yours within %d tiles of the landing craft (whole squads board; heavy tanks and SP guns are too big)"
const E_BOARD_FULL := "the landing craft is full (%d of %d places taken)"
func board_squads(sq: int) -> String:
	if sq < 0 or not squads.is_live(sq):
		return "no such squad"
	var crafts: Array = Array(squads.members[sq])
	crafts.sort()
	var any_lc := false
	var near := false
	var got := 0
	var held_t := 0
	var cap_t := 0
	for c in crafts:
		if not is_live(c) or state[c] == AD.St.DOWNED or (flags[c] & AD.F_LANDING) == 0:
			continue
		any_lc = true
		var cap: int = int(AD.UNITS[kind[c]].get("carry", 0))
		var free: int = cap - held_places(c)
		for s in squads.n:
			if free <= 0:
				break
			if s == sq or not squads.is_live(s) or squads.faction[s] != faction[c]:
				continue
			var need := 0
			var whole := true
			for v in squads.members[s]:
				if state[v] == AD.St.DOWNED or state[v] == AD.St.FREE:
					continue
				if not boardable(c, v, Ships.BOARD_R):
					whole = false
					break
				need += places(v)
			if not whole or need <= 0:
				continue
			near = true
			if need <= free:
				var k := board(c, s)
				got += k
				free = cap - held_places(c)
		held_t += held_places(c)
		cap_t += cap
	if not any_lc:
		return E_BOARD_NO_LC
	if got > 0:
		return ""
	return E_BOARD_FULL % [held_t, cap_t] if near else E_BOARD_NONE % Ships.BOARD_R

## navy-n10 j: carrier c's riders follow it to its tile (off the map: no hash cell, no occupancy). A landing craft
## calls it on every tile it sails, a carrying plane (air.gd _fly) on every tile it flies.
func cargo_follow(c: int) -> void:
	if _ride and ships.cargo.has(c):
		var cx := x[c]
		var cy := y[c]
		var ck := tk[c]
		for v in ships.cargo[c]:
			x[v] = cx
			y[v] = cy
			tk[v] = ck

## A new order for squad `sq` ends its ships' planned routes.
func _sail_drop(sq: int) -> void:
	if sq < 0 or not squads.is_live(sq):
		return
	for u in squads.members[sq]:
		if ships.route.has(u):
			ships.route.erase(u)
			vwp[u] = 0
	_sroute = not ships.route.is_empty()

## A tile a ship may sail (Ships.sail_ok: a WATER tile inside an all-water 2x2 square; rows off the map never).
func _sail(tx: int, ty: int) -> bool:
	if ty < 0 or ty >= Defs.WORLD_H:
		return false
	return Ships.sail_ok(los, tx, ty)

## _vstep for a ship on a planned route: waypoint by waypoint (vwp = 1-based waypoint it heads for; the beach is
## waypoint count + 1), then on to its own goal (tx, ty: the squad slot) if that is open water. Blocked
## Ships.STUCK_DROP ticks: at the end it counts as arrived, else it drops the route (straight / A* steering again).
func _sfollow(u: int, tx: int, ty: int, dt: int) -> bool:
	if dt == 1 and not _wide:
		if (u + now) % Ships.SHIP_K != 0:
			return false
		dt = Ships.SHIP_K
	var r: PackedInt32Array = ships.route[u]
	var nw := r[Ships.RN]
	var bk := r[Ships.RB]
	var last: int = nw + 1 if bk >= 0 else nw
	var i := vwp[u]
	if i <= 0:
		i = Ships.nearest(r, x[u] >> 8, y[u] >> 8)
	var budget := spe[u] * dt
	if _slows:
		budget = budget * defences.speed_pct(u, now) / 100
	var x0 := x[u]
	var y0 := y[u]
	_smoved = 0
	var blocked := false
	var arrived := false
	while i <= last and budget > 0:
		var k: int = r[Ships.RH + i - 1] if i <= nw else bk
		var left := _sgo(u, (k % Defs.WORLD_W) * AD.SUB + AD.SUB / 2, (k / Defs.WORLD_W) * AD.SUB + AD.SUB / 2, budget)
		if left < 0:
			blocked = true
			break
		if not _sarr:
			break
		i += 1
		budget = left
	if i > last and not blocked:
		if los.tile(x[u] >> 8, y[u] >> 8) != Defs.Terrain.WATER or not _sail(posmod(tx, Defs.WORLD_W_SUB) >> 8, ty >> 8):
			arrived = true
		elif budget > 0:
			var left2 := _sgo(u, tx, ty, budget)
			if left2 < 0:
				blocked = true
			elif _sarr:
				arrived = true
	if blocked and _smoved == 0:
		stuck[u] += dt
		if stuck[u] >= Ships.STUCK_DROP:
			stuck[u] = 0
			if i > last:
				arrived = true
			else:
				ships.route.erase(u)
				_sroute = not ships.route.is_empty()
				i = 0
	if arrived and ships.route.has(u):
		_sroute = ships.end_route(u)     # navy-n5b: arrived, the route is done (ship.gd end_route)
	vwp[u] = i if ships.route.has(u) else 0     # (a beach unload can end the route: _unload -> set_order)
	if _smoved > 0:
		mvt[u] += dt if dt == 1 else mini(dt, (_smoved + spe[u] - 1) / spe[u])
		run[u] += _smoved
		stuck[u] = 0
		if x[u] != x0 or y[u] != y0:
			var fdx := x[u] - x0
			if fdx > HALF_W or fdx <= -HALF_W:
				fdx = Defs.wrap_delta_sub(x[u], x0)
			face[u] = Los.dir8(fdx, y[u] - y0)
	return arrived

## Sail u toward SUB point (tx, ty) with `budget` SUB (sub-steps of at most 192: the diagonal, else either axis, as
## _vmove). Returns the budget left with _sarr = true on reaching it, 0 when the budget or the tank ran out, -1 when
## every step was refused. Adds what it sailed to _smoved.
func _sgo(u: int, tx: int, ty: int, budget: int) -> int:
	_sarr = false
	var ptx := posmod(tx, Defs.WORLD_W_SUB)
	while true:
		var dx := ptx - x[u]
		if dx > HALF_W or dx <= -HALF_W:
			dx = Defs.wrap_delta_sub(ptx, x[u])
		var dy := ty - y[u]
		var adx := dx if dx >= 0 else -dx
		var ady := dy if dy >= 0 else -dy
		if adx == 0 and ady == 0:
			_sarr = true
			return budget
		if budget <= 0 or (fuelmax[u] > 0 and fuel[u] <= 0):
			return 0
		var dist := (adx if adx > ady else ady) + ((ady if adx > ady else adx) * 106 >> 8)
		var s := budget if budget < 192 else 192
		var nx: int
		var ny: int
		var ox0 := x[u]
		var oy0 := y[u]
		if dist <= s:
			nx = ptx
			ny = ty
			s = dist
		else:
			nx = ox0 + dx * s / dist
			ny = oy0 + dy * s / dist
		budget -= s
		if nx >= 0 and nx < Defs.WORLD_W_SUB and ny >= 0 and (nx >> 8) == (ox0 >> 8) and (ny >> 8) == (oy0 >> 8):
			x[u] = nx     # _senter's same-tile case, inline (most sub-steps stay on their tile)
			y[u] = ny
			_smoved += s
		elif _senter(u, nx, ny):
			_smoved += s
		elif posmod(nx, Defs.WORLD_W_SUB) != ox0 and _senter(u, nx, oy0):
			_smoved += s
		elif ny != oy0 and _senter(u, ox0, ny):
			_smoved += s
		else:
			return -1
	return 0

## _venter for a ship: water it may sail (no slipping diagonally past a tile it may not), no enemy-held tile, no
## wall; a landing craft also runs straight from water onto its route's beach (dry, walkable, no deck), unloading.
## A tile changed burns fuel; a loaded craft's riders move with it.
func _senter(u: int, nx: int, ny: int) -> bool:
	nx = posmod(nx, Defs.WORLD_W_SUB)
	if ny < 0 or ny >= Defs.WORLD_H_SUB:
		return false
	var ntx := nx >> 8
	var nty := ny >> 8
	var otx := x[u] >> 8
	var oty := y[u] >> 8
	if ntx == otx and nty == oty:
		x[u] = nx
		y[u] = ny
		return true
	var f := faction[u]
	var nk := nty * Defs.WORLD_W + ntx
	var o: int = occ.get(nk, 0)
	if o != 0 and (o >> 16) != f + 1:
		return false
	var beach := false
	var ei := 0
	if _sail(ntx, nty):
		# a diagonal step: both side tiles sailable. From a WATER tile that is the two sides being WATER (the four
		# tiles are then an all-water 2x2, so each side is sailable): three tile reads, not two full _sail checks
		if ntx != otx and nty != oty:
			if los.tile(otx, oty) == Defs.Terrain.WATER:
				if los.tile(ntx, oty) != Defs.Terrain.WATER or los.tile(otx, nty) != Defs.Terrain.WATER:
					return false
			elif not _sail(ntx, oty) or not _sail(otx, nty):
				return false
		if los.walls != null and los.walls.blocks_move(ntx, nty, f):
			return false
		# (_sail: the tile is WATER, so its concealment is CONCEAL_TERRAIN[WATER], no tile read: los.conceal's answer)
		ei = los.elev(ntx, nty) * 2 + (1 if AD.CONCEAL_TERRAIN[Defs.Terrain.WATER] else 0)
	else:
		if (flags[u] & AD.F_LANDING) == 0 or (ntx != otx and nty != oty) or los.tile(otx, oty) != Defs.Terrain.WATER:
			return false
		var r: PackedInt32Array = ships.route.get(u, PackedInt32Array())
		if r.is_empty() or r[Ships.RB] != nk or los.world.is_deck(ntx, nty):
			return false
		ei = los.enter_info(ntx, nty, otx, oty, f, false)
		if ei < 0 or ei >= Los.WET:
			return false
		beach = true
	# _occ_dec(tk[u]) then _occ_inc(nk, f), inline (as _enter)
	var ok0 := tk[u]
	var oo: int = occ.get(ok0, 0)
	var mix := not _mix.is_empty()
	if mix and _mix.has(ok0):
		_occ_mix(ok0, f, -1)
	elif oo != 0:
		oo -= 1
		if (oo & 0xffff) == 0:
			occ.erase(ok0)
		else:
			occ[ok0] = oo
	oo = occ.get(nk, 0)
	if mix and _mix.has(nk):
		_occ_mix(nk, f, 1)
	else:
		occ[nk] = (((f + 1) << 16) | 1) if oo == 0 else oo + 1
	x[u] = nx
	y[u] = ny
	tk[u] = nk
	elev[u] = ei >> 1
	conc[u] = ei & 1
	wet[u] = 0
	spatial.move(u, nx, ny)
	if fuelmax[u] > 0:
		fuel[u] = maxi(0, fuel[u] - Vehicles.BURN_SHIP)
	if beach:
		_unload(u, nk, true)
	else:
		cargo_follow(u)
	return true

## Put craft c's riders back on the map at tile key k (land: also the dry, walkable 8-neighbours no enemy holds,
## rider j on candidate j mod count), then order every squad all of whose men (ships aside) came off: ENGAGE at
## the beach on land, MOVE (ashore: _dry_goal) at sea.
func _unload(c: int, k: int, land: bool) -> void:
	var rs: PackedInt32Array = ships.take_cargo(c)
	_ride = not ships.riding.is_empty()
	if rs.is_empty():
		return
	var kx := k % Defs.WORLD_W
	var ky := k / Defs.WORLD_W
	var f := faction[c]
	var cand := PackedInt32Array([k])
	if land:
		for d in 8:
			var cx := posmod(kx + Los.DX8[d], Defs.WORLD_W)
			var cy: int = ky + Los.DY8[d]
			if cy < 0 or cy >= Defs.WORLD_H or los.tile(cx, cy) == Defs.Terrain.WATER or not los.walkable(cx, cy, f):
				continue
			var ck := cy * Defs.WORLD_W + cx
			var o: int = occ.get(ck, 0)
			if o != 0 and (o >> 16) != f + 1:
				continue
			cand.append(ck)
	for j in rs.size():
		var v := rs[j]
		var ck := cand[j % cand.size()]
		x[v] = (ck % Defs.WORLD_W) * AD.SUB + AD.SUB / 2
		y[v] = (ck / Defs.WORLD_W) * AD.SUB + AD.SUB / 2
		tk[v] = ck
		_sput(v)
	_lists_dirty = true
	var seen := PackedInt32Array()
	for v in rs:
		var s := squad[v]
		if s < 0 or seen.has(s) or not squads.is_live(s):
			continue
		seen.append(s)
		var whole := true
		for w in squads.members[s]:
			if state[w] != AD.St.DOWNED and mover[w] != AD.Mover.SHIP and rs.find(w) < 0:
				whole = false
				break
		if whole:
			if orders != null:
				orders.clear(s)
			squads.post_x[s] = -1
			squads.post_y[s] = -1
			squads.post_r[s] = 0
			set_order(s, AD.Op.ENGAGE if land else AD.Op.MOVE, kx, ky)

## A rider back on the map where its row stands (hash cell, occupancy unless down, tile state), idle there.
func _sput(v: int) -> void:
	var tx := x[v] >> 8
	var ty := y[v] >> 8
	elev[v] = los.elev(tx, ty)
	conc[v] = los.conceal(tx, ty)
	if los.tile(tx, ty) == Defs.Terrain.WATER:
		wet[v] = 1
		_swim_live = true
	else:
		wet[v] = 0
	spatial.insert(v, x[v], y[v], faction[v])
	if state[v] != AD.St.DOWNED:
		_occ_inc(tk[v], faction[v])
		state[v] = AD.St.IDLE
	gx[v] = x[v]
	gy[v] = y[v]
	stuck[v] = 0

## A rider struck down or removed: out of the craft, back on the map first.
func _sland(v: int) -> void:
	ships.drop_rider(v)
	_ride = not ships.riding.is_empty()
	_sput(v)
	_lists_dirty = true

## _die's ship hook: a rider lands first; a craft going down puts its riders ashore or loses them (_ssink_riders);
## a route ends.
func _sdie(u: int, cause: String) -> void:
	if _ride:
		if ships.riding.has(u):
			_sland(u)
			return
		if ships.cargo.has(u):
			_ssink_riders(u, cause)
	if _sroute and ships.route.has(u):
		ships.route.erase(u)
		_sroute = not ships.route.is_empty()

## navy-n5b: craft c went down with troops aboard. Within Ships.SINK_WADE_R of dry land they wade to the nearest dry
## tile (Ships.dry_near) and step ashore there as a landing does (_unload); farther out they drown: each is put back
## where the craft was and dies the normal way ("drowned": casualty, pop, families, the army log).
## navy-n6: a craft only removed (kill(): hand-offs, a player leaving; discharge refuses a loaded craft at sea, see
## discharge_block) sinks nobody but never leaves its riders on the water either: they are set ashore on the nearest
## dry tile within the wider Ships.REMOVE_ASHORE_R; with no dry land that close they are lost, counted dead the same way.
func _ssink_riders(c: int, cause: String) -> void:
	var ck := tk[c]
	var r: int = Ships.REMOVE_ASHORE_R if cause == "removed" else Ships.SINK_WADE_R
	var dk := Ships.dry_near(los, ck % Defs.WORLD_W, ck / Defs.WORLD_W, r, faction[c])
	if dk >= 0:
		_unload(c, dk, true)
		return
	var rs: PackedInt32Array = ships.take_cargo(c)
	_ride = not ships.riding.is_empty()
	for v in rs:
		x[v] = (ck % Defs.WORLD_W) * AD.SUB + AD.SUB / 2
		y[v] = (ck / Defs.WORLD_W) * AD.SUB + AD.SUB / 2
		tk[v] = ck
		_sput(v)     # on the map (hash cell, occupancy) so _die takes it off the normal way
	_lists_dirty = true
	for v in rs:
		if is_live(v):
			_die(v, -1, "drowned")
			_ssink_crew(v)     # a drowned vehicle's crew go down with it, never bail out onto the water
			wet[v] = 0
			air[v] = 0

## navy-n6: why discharging army row `u` now would leave a soldier on the water ("" = it may go): a soldier still
## riding a landing craft ("land first": a rider is never discharged aboard), or a landing craft with troops aboard
## away from dry land (no dry tile Ships.dry_near within 1 of it). colony_army.discharge asks this before it changes
## anything (all or nothing).
func discharge_block(u: int) -> String:
	if not is_live(u) or ships == null or not _ride:
		return ""
	if ships.riding.has(u):
		return "that soldier is still aboard a landing craft: land the troops first"
	if ships.cargo.has(u) and Ships.dry_near(los, x[u] >> 8, y[u] >> 8, 1, faction[u]) < 0:
		return "a landing craft with troops aboard can't be discharged at sea: land them first"
	return ""

## navy-n5b: ship u just sank, or a vehicle u went down with one (_die, after veh.on_dead wrote its bail-out record [tick, faction, squad, kind, x, y,
## crew, row]). Within Ships.SINK_WADE_R of dry land the crew come out on the nearest dry tile (the record's x, y; a
## ship already on dry land keeps its own spot); farther out none get out (crew 0: ColonyArmy.bail_out counts every
## one of them dead the normal way).
func _ssink_crew(u: int) -> void:
	var b: PackedInt32Array = veh.bail
	var i := b.size() - Vehicles.BAIL_W
	if i < 0 or b[i + 7] != u or b[i] != now:
		return
	var ux := x[u] >> 8
	var uy := y[u] >> 8
	var dk := Ships.dry_near(los, ux, uy, Ships.SINK_WADE_R, faction[u])
	if dk == uy * Defs.WORLD_W + posmod(ux, Defs.WORLD_W):
		return
	if dk >= 0:
		b[i + 4] = (dk % Defs.WORLD_W) * AD.SUB + AD.SUB / 2
		b[i + 5] = (dk / Defs.WORLD_W) * AD.SUB + AD.SUB / 2
	else:
		b[i + 6] = 0
	veh.bail = b

# --- Save / hash --------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var d := {"v": 1, "clock": clock, "rows": rows_to_dict(), "squads": squads.to_dict(), "focus": Array(focus),
		"hero_frac": hero_frac, "lod_force": lod_force}
	# players 1..5 (multiplayer only; a single-player save never has these keys)
	var fm := {}
	for i in focus_mp.size():
		if not focus_mp[i].is_empty():
			fm[str(i + 1)] = Array(focus_mp[i])
	if not fm.is_empty():
		d["focus_mp"] = fm
	var hf := {}
	for i in hero_frac_mp.size():
		if hero_frac_mp[i] != 0:
			hf[str(i + 1)] = hero_frac_mp[i]
	if not hf.is_empty():
		d["hero_frac_mp"] = hf
	if orders != null:
		var od: Dictionary = orders.to_dict()     # {} while no squad has orders (older saves have no key)
		if not od.is_empty():
			d["orders"] = od
	var vd: Dictionary = veh.to_dict()            # v0.2.1 L7: {} with no wrecks / records / paths (older saves: no key)
	if not vd.is_empty():
		d["veh"] = vd
	var sd: Dictionary = ships.to_dict()          # Navy N2: {} with no planned route and no rider (older saves: no key)
	if not sd.is_empty():
		d["ships"] = sd
	var ad := {}
	for u in n:
		if air[u] != 0 and state[u] != AD.St.FREE:
			ad[str(u)] = air[u]
	if not ad.is_empty():
		d["air"] = ad     # swimmers' breath (only while someone is short of it: older saves have no key)
	if not _rp.is_empty():
		d["rp"] = Array(_rp)     # v021-ladder2: kill re-thinks (v021-ladder3: and put-off re-picks) still due (older saves have no key)
	return d

func from_dict(d: Dictionary) -> void:
	clock = int(d.get("clock", 0))
	now = maxi(0, clock - 1)   # lane first-turn: the last tick, as on the machine that played on (orders of the first turn read it)
	rows_from_dict(d.get("rows", {}))
	squads.from_dict(d.get("squads", {}))
	focus = PackedInt32Array()
	for v in d.get("focus", []):
		focus.append(int(v))
	hero_frac = int(d.get("hero_frac", 0))
	focus_mp = []
	var fm: Dictionary = d.get("focus_mp", {})
	for k in fm:
		var pid := int(k)
		if pid < 1 or pid >= AD.PLAYERS_MAX:
			continue
		while focus_mp.size() < pid:
			focus_mp.append(PackedInt32Array())
		var fl := PackedInt32Array()
		for v in fm[k]:
			fl.append(int(v))
		focus_mp[pid - 1] = fl
	hero_frac_mp = PackedInt32Array()
	var hf: Dictionary = d.get("hero_frac_mp", {})
	for k in hf:
		var pid := int(k)
		if pid >= 1 and pid < AD.PLAYERS_MAX:
			if hero_frac_mp.size() < pid:
				hero_frac_mp.resize(pid)
			hero_frac_mp[pid - 1] = int(hf[k])
	lod_force = int(d.get("lod_force", -1))
	veh.from_dict(d.get("veh", {}))
	ships.from_dict(d.get("ships", {}))
	_sroute = not ships.route.is_empty()
	_ride = not ships.riding.is_empty()
	var ad: Dictionary = d.get("air", {})
	for k in ad:
		var u := int(k)
		if u >= 0 and u < n:
			air[u] = int(ad[k])
	_rp = PackedInt32Array()
	for v in d.get("rp", []):
		_rp.append(int(v))
	if orders != null:
		orders.from_dict(d.get("orders", {}))
		# posts load with the squads (squads.gd from_dict): orders.posted (army fast path) from what was loaded
		var any := false
		for sq in squads.n:
			if squads.post_x[sq] >= 0:
				any = true
				break
		orders.posted = any
		_posts = any
	_rebuild_derived()
	sup_sync()   # wire-c H4 (the Sim loads supply after the army and syncs again)

## Derived data (never saved): spatial hash, occupancy, LOD lists.
func _rebuild_derived() -> void:
	spatial.clear()
	spatial.ensure(maxi(n, 1))
	occ.clear()
	_mix.clear()
	fac_n.fill(0)
	_swim_live = false
	for u in n:
		if state[u] == AD.St.FREE:
			continue
		swm[u] = 1 if AD.can_swim(cls[u], faction[u], flags[u]) else 0
		var rd: bool = _ride and ships.riding.has(u)     # Navy N2: a rider is off the map (no hash cell, no occupancy, dry)
		wet[u] = 1 if not rd and mover[u] != AD.Mover.SHIP and mover[u] != AD.Mover.FLY and los.tile(x[u] >> 8, y[u] >> 8) == Defs.Terrain.WATER else 0
		if wet[u] != 0 or air[u] != 0:
			_swim_live = true
		fac_n[faction[u]] += 1
		if rd:
			continue
		spatial.insert(u, x[u], y[u], faction[u])
		if state[u] != AD.St.DOWNED and not _aloft(u):
			_occ_inc(tk[u], faction[u])
	_lists_dirty = true
	veh.dirty = true
	# combat.gd _sqft: each squad's latest member rear blow, from the loaded flank_t
	_sqft.resize(squads.n)
	_sqft.fill(-AD.FLANK_MEMORY - 1)
	for sq in squads.n:
		for w in squads.members[sq]:
			if flank_t[w] > _sqft[sq]:
				_sqft[sq] = flank_t[w]

func canonical() -> PackedInt32Array:
	var out := rows_canonical()
	out.append_array(squads.canonical())
	out.append(clock)
	out.append(hero_frac)
	out.append(lod_force)
	out.append_array(focus)
	# players 1..5 (multiplayer only): appended only when set, so a single-player hash is unchanged
	for i in focus_mp.size():
		if not focus_mp[i].is_empty():
			out.append(-1000 - (i + 1))
			out.append(focus_mp[i].size())
			out.append_array(focus_mp[i])
	for i in hero_frac_mp.size():
		if hero_frac_mp[i] != 0:
			out.append(-2000 - (i + 1))
			out.append(hero_frac_mp[i])
	if orders != null:
		var oc: PackedInt32Array = orders.canonical()     # empty while no squad has orders: hash as before
		if not oc.is_empty():
			out.append(-3000)
			out.append(oc.size())
			out.append_array(oc)
	var vc: PackedInt32Array = veh.canonical()        # v0.2.1 L7: empty with no vehicle state: hash as before
	if not vc.is_empty():
		out.append(-5000)
		out.append(vc.size())
		out.append_array(vc)
	if _swim_live:
		# swimmers' breath, only while someone is short of it (a dry army hashes as before). v0.2.1: one -6000
		# header + count + (id, air) pairs (v0.2.0 tagged each row -4000 - u, which overlaps the -4000..-4002
		# vehicle / shell tags)
		var sc := PackedInt32Array()
		for u in n:
			if air[u] != 0 and state[u] != AD.St.FREE:
				sc.append(u)
				sc.append(air[u])
		if not sc.is_empty():
			out.append(-6000)
			out.append(sc.size())
			out.append_array(sc)
	if not _rp.is_empty():
		# v021-ladder2: kill re-thinks still due, (due tick, row) pairs in the order they were queued
		out.append(-7000)
		out.append(_rp.size())
		out.append_array(_rp)
	var shc: PackedInt32Array = ships.canonical()     # Navy N2: empty with no planned route and no rider: hash as before
	if not shc.is_empty():
		out.append(-8000)
		out.append(shc.size())
		out.append_array(shc)
	return out

# --- Cold battles (lane A4) ----------------------------------------------------------------------------

## Expected damage per second (milli-hp) that a group `att` deals to a group `def`, folding composition,
## counters, armour, terrain and position the same way a hot strike does. Groups are Dictionaries
## {kind: count} plus optional "elev", "cover", "rear", "ambush", "ammo_pct", "fatigue", "hungry".
## Lane A4's abstract (no unit rows) battles call this each Lanchester step; WARM covers everything with rows.
static func side_dps(att: Dictionary, def: Dictionary, night_hit: int) -> int:
	var total_def := 0
	for k in def:
		if typeof(k) == TYPE_STRING and AD.kind_index(k) >= 0:
			total_def += int(def[k])
	if total_def == 0:
		return 0
	var out := 0
	var de := int(att.get("elev", 0)) - int(def.get("elev", 0))
	for ka in att:
		if typeof(ka) != TYPE_STRING or AD.kind_index(ka) < 0:
			continue
		var ra: Dictionary = AD.UNITS[AD.kind_index(ka)]
		var na := int(att[ka])
		var ranged := (int(ra.flags) & AD.F_RANGED) != 0
		for kd in def:
			if typeof(kd) != TYPE_STRING or AD.kind_index(kd) < 0:
				continue
			var rd: Dictionary = AD.UNITS[AD.kind_index(kd)]
			var hit := int(ra.hit) - int(att.get("fatigue", 0)) * AD.FATIGUE_HIT / AD.FATIGUE_MAX
			var mult := 1000
			if ranged:
				hit += de * AD.ELEV_HIT - int(def.get("cover", 0)) - night_hit
			elif de < 0:
				for i in -de:
					mult = mult * AD.ELEV_MELEE_PCT / 100
			if int(att.get("rear", 0)) != 0:
				hit += AD.REAR_HIT
			if int(att.get("ambush", 0)) != 0:
				hit += AD.AMBUSH_HIT
			hit = clampi(hit, AD.HIT_MIN, AD.HIT_MAX)
			var q := damage_q(int(ra.dmg) * AD.MILLI, hit, AD.counter(int(ra.cls), int(rd.cls)), int(rd.arm) - int(ra.pen), mult, int(rd.hp) * AD.MILLI)
			var per_s := (q >> AD.FRAC_BITS) * AD.TPS / int(ra.cd)
			if ranged:
				per_s = per_s * int(att.get("ammo_pct", 100)) / 100
			per_s = cold_splash_dps(per_s, AD.kind_index(ka))   # v0.2.1 L6: a shell hits several men
			out += per_s * na * int(def[kd]) / total_def
	return out
