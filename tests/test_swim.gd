extends RefCounted
## Swimming (lane swim, v0.2.0; bridges and boats ship in v0.2.3: tests/test_bridges.gd): who swims, 40 % speed, breath and drowning
## (army rows and the hero), the SWIM_RUN_MAX water limit on orders and at the bank, no fighting or building in
## water, moves never ending in water, citizens unchanged, and determinism (two arenas, save/load mid-swim).
## Arenas are hand-painted (grass block + water strips) before the Army attaches, so no terrain cache is stale.

const Core = preload("res://tests/test_army_core.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const OA = preload("res://sim/army/orders_army.gd")

const BX := 1000
const BY := 5000
const SUB := 256

# --- Helpers --------------------------------------------------------------------------------------------

## Grass from BX-24..BX+40 and BY-90..BY+90, then water columns [x0, x1] (inclusive, tile offsets from BX) over
## the same rows: a strip too long to walk around in a test's ticks.
static func _lake_arena(strips: Array, rows: int = 90):
	var w = World.new(77)
	for yy in range(-rows, rows + 1):
		for xx in range(-24, 41):
			w.set_tile(BX + xx, BY + yy, Defs.Terrain.GRASS)
	for s: Array in strips:
		for yy in range(-rows, rows + 1):
			for xx in range(int(s[0]), int(s[1]) + 1):
				w.set_tile(BX + xx, BY + yy, Defs.Terrain.WATER)
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = AD.Lod.HOT
	return a

static func _ticks(a, n: int) -> void:
	for i in n:
		a.tick(null)

static func _run(a, o, n: int) -> void:
	for i in n:
		a.tick(null)
		o.tick(a, a.now)

static func _tile_x(a, u: int) -> int:
	return (a.x[u] >> 8) - BX

static func _any_wet(a, sq: int) -> bool:
	for u in a.squads.members[sq]:
		if a.is_live(u) and a.wet[u] != 0:
			return true
	return false

## A Sim whose hero stands at a remote hand-painted spot: grass all round, a lake from 4 tiles east on.
## Returns [sim, hero tile x, hero tile y]. Day, no storm, no respawn guard.
static func _hero_sim(sd: int = 4242) -> Array:
	var s = Sim.new()
	s.new_game(sd)
	var hx: int = posmod((s.hero_x >> 8) + 300, Defs.WORLD_W)
	var hy: int = s.hero_y >> 8
	for yy in range(-30, 31):
		for xx in range(-30, 61):
			s.world.set_tile(posmod(hx + xx, Defs.WORLD_W), hy + yy, Defs.Terrain.GRASS)
	for yy in range(-30, 31):
		for xx in range(4, 61):
			s.world.set_tile(posmod(hx + xx, Defs.WORLD_W), hy + yy, Defs.Terrain.WATER)
	s.hero_x = hx * SUB + SUB / 2
	s.hero_y = hy * SUB + SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	s.hero_guard = 0
	s.storm_t = 0
	s.hero_cold = 0
	s.day_time = Defs.NIGHT_START / 2
	return [s, hx, hy]

static func _put_hero(s, tx: int, ty: int) -> void:
	s.hero_x = posmod(tx, Defs.WORLD_W) * SUB + SUB / 2
	s.hero_y = ty * SUB + SUB / 2

# --- Who swims ------------------------------------------------------------------------------------------

func test_swim_who_swims(t) -> void:
	var a = _lake_arena([])
	for k: String in ["militia", "guard", "swordsman", "archer", "rifleman", "rider", "medic",
			"bandit_thug", "bandit_archer", "bandit_sapper", "bandit_boss", "bandit_rider"]:
		var u: int = Core._put(a, k, 0 if not k.begins_with("bandit") else AD.Faction.BANDIT, BX, BY)
		t.check(a.swm[u] == 1, "%s should swim" % k)
	for k: String in ["brute", "swarmer", "gun_turret"]:
		var u: int = Core._put(a, k, AD.Faction.BEAST if k != "gun_turret" else 0, BX + 2, BY)
		t.check(a.swm[u] == 0, "%s should not swim" % k)
	t.check(not AD.can_swim(AD.Cls.BLADE, 0, AD.F_WHEELS), "a wheeled foot-class row swims")
	t.check(not AD.can_swim(AD.Cls.CAVALRY, AD.Faction.BANDIT, AD.F_WHEELS), "a wheeled bandit row swims")
	t.check(not AD.can_swim(AD.Cls.BLADE, AD.Faction.BEAST, 0), "a BEAST-faction row swims")
	t.check(AD.can_swim(AD.Cls.CAVALRY, AD.Faction.BANDIT, 0), "a bandit rider does not swim")
	t.check(not AD.can_swim(AD.Cls.ARMOR, 0, AD.F_VEHICLE | AD.F_CREW), "a v0.2.1 vehicle row swims")
	t.check(not AD.can_swim(AD.Cls.ARTY, 0, AD.F_RANGED | AD.F_CREW), "a crewed gun row swims")
	# citizens / colonists / animals path on world.passable: water stays impassable for them
	t.check(not Defs.is_passable(Defs.Terrain.WATER), "water became passable for citizens")
	var w = World.new(77)
	w.set_tile(BX, BY, Defs.Terrain.WATER)
	t.check(not w.passable(BX, BY), "World.passable lets citizens into water")

# --- Army breath and drowning ----------------------------------------------------------------------------

func test_swim_army_breath_drains_and_drowns(t) -> void:
	var a = _lake_arena([[-12, 12]])    # no bank within SWIM_RUN_MAX: it cannot wade out, so it stays and drowns
	var u: int = Core._put(a, "militia", 0, BX, BY)
	var full := Defs.ARMY_BREATH_TICKS * Defs.BREATH_REFILL_TICKS
	t.check(a.wet[u] == 1 and a._swim_live, "a militia spawned in water is not swimming")
	var hp0: int = a.hp[u]
	_ticks(a, Defs.ARMY_BREATH_TICKS - 1)
	t.check(a.air[u] == (Defs.ARMY_BREATH_TICKS - 1) * Defs.BREATH_REFILL_TICKS, "breath used %d, want %d" % [a.air[u], (Defs.ARMY_BREATH_TICKS - 1) * Defs.BREATH_REFILL_TICKS])
	t.check(a.hp[u] == hp0, "hurt before the breath ran out")
	_ticks(a, 1)
	var bite: int = a.hpmax[u] * Defs.DROWN_PCT_PER_SEC / 100
	t.check(a.air[u] == full, "breath not empty after ARMY_BREATH_TICKS")
	t.check(a.hp[u] == hp0 - bite, "first drowning bite at empty: hp %d, want %d" % [a.hp[u], hp0 - bite])
	_ticks(a, Defs.TICK_RATE - 1)
	t.check(a.hp[u] == hp0 - bite, "second bite came early")
	_ticks(a, 1)
	t.check(a.hp[u] == hp0 - 2 * bite, "second bite one second later: hp %d, want %d" % [a.hp[u], hp0 - 2 * bite])
	# left in the water it drowns: 10 % a second -> dead within 10 s of the breath running out
	var died := -1
	for i in 12 * Defs.TICK_RATE:
		a.tick(null)
		if not a.is_live(u):
			died = i
			break
	t.check(died >= 0, "a swimmer left in the water never drowned (hp %d)" % a.hp[u])
	t.check(a.wet[u] == 0 and a.air[u] == 0, "a drowned row keeps wet/air")

func test_swim_army_breath_refills(t) -> void:
	var a = _lake_arena([[-12, 12]])    # no bank in reach: the idle row stays put
	var u: int = Core._put(a, "militia", 0, BX, BY)
	_ticks(a, 150)
	t.check(a.air[u] == 150 * Defs.BREATH_REFILL_TICKS, "breath after 150 ticks: %d" % a.air[u])
	a.wet[u] = 0      # on the bank (an idle row never moves: this is the land branch of _breath_tick)
	_ticks(a, 150 * Defs.BREATH_REFILL_TICKS / Defs.ARMY_BREATH_TICKS - 1)
	t.check(a.air[u] > 0, "refilled too fast")
	_ticks(a, 1)
	t.check(a.air[u] == 0, "half a breath not back in %d ticks: air %d" % [150 * Defs.BREATH_REFILL_TICKS / Defs.ARMY_BREATH_TICKS, a.air[u]])
	_ticks(a, 2)
	t.check(not a._swim_live, "the swim pass keeps running with nobody wet or short of breath")
	# a full breath comes back in BREATH_REFILL_TICKS (3 s)
	a.wet[u] = 1
	a._swim_live = true
	_ticks(a, Defs.ARMY_BREATH_TICKS)
	a.wet[u] = 0
	_ticks(a, Defs.BREATH_REFILL_TICKS - 1)
	t.check(a.air[u] > 0, "a full breath refilled in under 3 s")
	_ticks(a, 1)
	t.check(a.air[u] == 0, "a full breath not back in 3 s: air %d" % a.air[u])

# --- Orders: the water limit ---------------------------------------------------------------------------

func test_swim_order_refuses_9_accepts_8(t) -> void:
	var a8 = _lake_arena([[2, 9]])
	var o8 = OA.new()
	var m8: int = Core._squad_of(a8, 0, "militia", 4, BX - 6, BY, 2)
	var r8: String = o8.apply_order(a8, OA.order(0, [m8], "move", BX + 14, BY), 0)
	t.check(r8 == "", "an 8-tile swim was refused: %s" % r8)
	var a9 = _lake_arena([[2, 10]])
	var o9 = OA.new()
	var m9: int = Core._squad_of(a9, 0, "militia", 4, BX - 6, BY, 2)
	var r9: String = o9.apply_order(a9, OA.order(0, [m9], "move", BX + 14, BY), 0)
	t.check(r9 == "too much water to swim (bridges come later)", "a 9-tile swim was not refused: '%s'" % r9)
	# the 8-tile crossing really gets across and ends dry
	_run(a8, o8, 900)
	for u in a8.squads.members[m8]:
		t.check(_tile_x(a8, u) >= 10 and a8.wet[u] == 0, "militia %d did not finish the 8-tile swim (x %+d, wet %d)" % [u, _tile_x(a8, u), a8.wet[u]])
		t.check(a8.hp[u] == a8.hpmax[u], "an 8-tile swim drowned someone (hp %d)" % a8.hp[u])

func test_swim_bank_stop_for_long_water(t) -> void:
	# a raw squad order (no orders layer) over 9 tiles of water: the soldiers stop at the bank, never wade in
	var a = _lake_arena([[2, 10]])
	var sq: int = Core._squad_of(a, 0, "militia", 4, BX - 6, BY, 2)
	a.set_order(sq, AD.Op.MOVE, BX + 14, BY)
	for i in 400:
		a.tick(null)
		t.check(not _any_wet(a, sq), "a soldier waded into a 9-tile swim at tick %d" % i)
		if _any_wet(a, sq):
			return
	for u in a.squads.members[sq]:
		t.check(_tile_x(a, u) <= 1, "militia %d got past the bank (x %+d)" % [u, _tile_x(a, u)])

func test_swim_non_swimmers_stop_at_bank(t) -> void:
	# beasts / swarms (and anything on wheels: F_WHEELS) never enter water, even a 2-tile stream
	var a = _lake_arena([[2, 3]])
	var sq: int = Core._squad_of(a, AD.Faction.BEAST, "brute", 2, BX - 6, BY, 1)
	a.set_order(sq, AD.Op.MOVE, BX + 10, BY)
	for i in 400:
		a.tick(null)
	for u in a.squads.members[sq]:
		t.check(a.wet[u] == 0 and _tile_x(a, u) <= 1, "brute %d crossed water (x %+d, wet %d)" % [u, _tile_x(a, u), a.wet[u]])
	t.check(not a.los.walkable(BX + 2, BY, AD.Faction.BEAST, false), "water walkable for a non-swimmer")
	t.check(a.los.walkable(BX + 2, BY, 0, true), "water not walkable for a swimmer")

# --- Speed, moves ending dry, mixed squads -------------------------------------------------------------

func test_swim_speed_40_pct(t) -> void:
	var a = _lake_arena([[-10, 12]], 40)
	var dry = _lake_arena([], 40)
	var sw: int = Core._squad_of(a, 0, "militia", 1, BX - 4, BY)
	var dr: int = Core._squad_of(dry, 0, "militia", 1, BX - 4, BY)
	for p: Array in [[a, sw], [dry, dr]]:
		p[0].set_order(p[1], AD.Op.MOVE, BX + 8, BY)
	_ticks(a, 15)
	_ticks(dry, 15)
	var uw: int = a.squads.members[sw][0]
	var ud: int = dry.squads.members[dr][0]
	var xw0: int = a.x[uw]
	var xd0: int = dry.x[ud]
	_ticks(a, 30)
	_ticks(dry, 30)
	var vw: int = a.x[uw] - xw0
	var vd: int = dry.x[ud] - xd0
	t.check(a.wet[uw] == 1, "test setup: the swimmer is not in water")
	t.check(vd > 0 and vw > 0, "test setup: nobody moved (%d, %d)" % [vw, vd])
	var pct := vw * 100 / maxi(1, vd)
	t.check(pct >= Defs.SWIM_SPEED_PCT - 3 and pct <= Defs.SWIM_SPEED_PCT + 3, "swim speed %d %% of land, want %d" % [pct, Defs.SWIM_SPEED_PCT])

func test_swim_move_never_ends_in_water(t) -> void:
	var a = _lake_arena([[2, 5]])
	var o = OA.new()
	var sq: int = Core._squad_of(a, 0, "militia", 4, BX - 6, BY, 2)
	var r: String = o.apply_order(a, OA.order(0, [sq], "move", BX + 3, BY), 0)
	t.check(r == "", "a move into a stream was refused: %s" % r)
	_run(a, o, 600)
	for u in a.squads.members[sq]:
		t.check(a.wet[u] == 0 and a.los.tile(a.x[u] >> 8, a.y[u] >> 8) != Defs.Terrain.WATER,
				"militia %d ended its move in the water (x %+d)" % [u, _tile_x(a, u)])

func test_swim_mixed_squad_crosses(t) -> void:
	var a = _lake_arena([[2, 6]])
	var o = OA.new()
	var sq: int = a.squads.create(0)
	for i in 3:
		Core._put(a, "militia", 0, BX - 6, BY - 1 + i, sq)
		Core._put(a, "rider", 0, BX - 7, BY - 1 + i, sq)
	var r: String = o.apply_order(a, OA.order(0, [sq], "move", BX + 12, BY), 0)
	t.check(r == "", "a 5-tile swim was refused: %s" % r)
	var swam := false
	for i in 900:
		a.tick(null)
		o.tick(a, a.now)
		swam = swam or _any_wet(a, sq)
	t.check(swam, "nobody swam")
	for u in a.squads.members[sq]:
		t.check(_tile_x(a, u) >= 7 and a.wet[u] == 0, "unit %d (%s) did not cross (x %+d)" % [u, AD.UNITS[a.kind[u]].id, _tile_x(a, u)])

# --- No fighting in water --------------------------------------------------------------------------------

func test_swim_no_attack_in_water(t) -> void:
	# two squads face to face: on grass they trade blows; both in water nobody strikes
	for wet in [false, true]:
		var a = _lake_arena([[-10, 10]] if wet else [], 40)
		var m: int = Core._squad_of(a, 0, "militia", 3, BX, BY, 3)
		var b: int = Core._squad_of(a, AD.Faction.BANDIT, "bandit_thug", 3, BX, BY + 1, 3)
		Core._engage(a, m, BX, BY + 1)
		Core._engage(a, b, BX, BY)
		var hp0 := 0
		for u in a.n:
			hp0 += a.hp[u]
		_ticks(a, 120)
		var hp1 := 0
		for u in a.n:
			hp1 += a.hp[u]
		if wet:
			t.check(hp1 == hp0, "swimmers fought: hp %d -> %d" % [hp0, hp1])
			for u in a.n:   # no bank in reach (21 wide): they tread water, never FIGHT, never plant to strike
				t.check(a.stand[u] == 0, "row %d stands to strike while swimming" % u)
				t.check(a.state[u] != AD.St.FIGHT and a.target[u] == -1, "row %d keeps a fight while swimming" % u)
		else:
			t.check(hp1 < hp0, "test setup: the dry control fight dealt no damage")

func test_swim_fighter_in_water_wades_to_bank(t) -> void:
	# a militia fighting at a river's west bank is put into the river (as a move order could step it in): it drops its
	# target, takes no FIGHT state, wades back to the nearest bank without drowning, and fights again once dry
	var a = _lake_arena([[1, 4]], 40)
	var u: int = Core._put(a, "militia", 0, BX - 1, BY)
	a.flags[u] |= AD.F_NO_ROUT     # this test is about wading, not morale: 1 vs 3 must not rout while swimming
	var b: int = Core._squad_of(a, AD.Faction.BANDIT, "bandit_thug", 3, BX - 3, BY, 1)
	a.squads.stance[b] = AD.Stance.HOLD_FIRE     # passive targets
	a.set_order(b, AD.Op.HOLD, -1, -1)
	var fought := -1
	for i in 120:
		a.tick(null)
		if a.state[u] == AD.St.FIGHT and a.target[u] >= 0:
			fought = i
			break
	t.check(fought >= 0, "test setup: the militia never started fighting on the bank")
	a.state[u] = AD.St.MOVE      # a chase never wades in (round 3): put it in as an order's move would
	a._stx = (BX + 6) * SUB      # the step's heading (east, over the 4-tile river): a short swim
	a._sty = BY * SUB + SUB / 2
	t.check(a._enter(u, (BX + 2) * SUB + SUB / 2, BY * SUB + SUB / 2), "test setup: could not step into the river")
	t.check(a.wet[u] == 1, "test setup: the militia is not swimming")
	var full := Defs.ARMY_BREATH_TICKS * Defs.BREATH_REFILL_TICKS
	var dropped := false
	var dry_at := -1
	var refought := false
	var max_air := 0
	for i in 20 * Defs.TICK_RATE:
		a.tick(null)
		if not a.is_live(u):
			break
		max_air = maxi(max_air, a.air[u])
		if a.wet[u] != 0:
			if i >= 8:     # by its next think
				dropped = true
				t.check(a.state[u] != AD.St.FIGHT and a.target[u] == -1, "tick %d: still fighting from the water" % i)
				t.check(a.state[u] == AD.St.MOVE, "tick %d: idle in the water (state %d), not wading out" % [i, a.state[u]])
		elif dry_at < 0:
			dry_at = i
			t.check(_tile_x(a, u) == 0, "waded out at tile %d, want the near (west) bank 0" % _tile_x(a, u))
		elif a.state[u] == AD.St.FIGHT and a.target[u] >= 0:
			refought = true
		if dry_at >= 0 and refought and i > dry_at + 60:
			break
	t.check(dropped, "test setup: never saw it in the water after a think")
	t.check(dry_at >= 0, "never reached the bank")
	t.check(max_air < full, "ran out of breath (air %d of %d)" % [max_air, full])
	t.check(refought, "never picked a target again once dry")

func test_swim_no_auto_chase_into_water(t) -> void:
	# swim round 3 (river-edge dance): a dry fighter whose own pick stands across a 3-tile river never steps in (it
	# used to wade in, go wet, drop the target, wade back, re-pick it and step in again about once a second); it
	# stops at the bank and lets the target go. Bandits the same. An ATTACK order on that enemy does take it across.
	for fac in [0, AD.Faction.BANDIT]:
		var foe: int = AD.Faction.BANDIT if fac == 0 else 0
		var a = _lake_arena([[1, 3]], 40)
		# three chasers on one foe: a lone man facing a stronger one wavers (no advance) or routs, which is not this test
		var m: int = Core._squad_of(a, fac, "militia" if fac == 0 else "bandit_thug", 3, BX - 3, BY - 1, 1)
		a.squads.stance[m] = AD.Stance.AGGRESSIVE
		var u: int = a.squads.members[m][1]
		var b: int = Core._squad_of(a, foe, "bandit_thug" if fac == 0 else "militia", 1, BX + 5, BY, 1)
		a.squads.stance[b] = AD.Stance.HOLD_FIRE     # a passive target that stays on the far bank
		a.set_order(b, AD.Op.HOLD, -1, -1)
		var v: int = a.squads.members[b][0]
		var picked := false
		var wet_ticks := 0
		for i in 10 * Defs.TICK_RATE:
			a.tick(null)
			for w in a.squads.members[m]:
				picked = picked or a.target[w] == v
				if a.wet[w] != 0:
					wet_ticks += 1
				t.check(_tile_x(a, w) <= 0, "fac %d tick %d: row %d stepped onto the water (tile %+d)" % [fac, i, w, _tile_x(a, w)])
		t.check(picked, "fac %d: test setup: never picked the enemy across the river" % fac)
		t.check(wet_ticks == 0, "fac %d: %d wet ticks on an auto chase" % [fac, wet_ticks])
		for w in a.squads.members[m]:
			t.check(a.target[w] != v or _tile_x(a, w) == 0, "fac %d: row %d still chasing at tile %+d" % [fac, w, _tile_x(a, w)])
		# Owen's ATTACK order on the same enemy crosses: it swims (no fighting while wet), then fights on the far bank
		a.set_order(m, AD.Op.ATTACK, BX + 5, BY, v)
		var swam := false
		var fought := false
		for i in 20 * Defs.TICK_RATE:
			a.tick(null)
			swam = swam or a.wet[u] != 0
			if a.wet[u] == 0 and _tile_x(a, u) >= 4 and a.target[u] == v and a.state[u] == AD.St.FIGHT:
				fought = true
				break
		t.check(swam, "fac %d: the ATTACK order never took it into the water (morale %d)" % [fac, a.morale[u]])
		t.check(fought, "fac %d: the ATTACK order never got it fighting on the far bank (tile %+d, wet %d, state %d, morale %d)" \
				% [fac, _tile_x(a, u), a.wet[u], a.state[u], a.morale[u]])

# --- Determinism --------------------------------------------------------------------------------------------

static func _swim_scene():
	var a = _lake_arena([[2, 6], [12, 32]])
	var o = OA.new()
	var sq: int = a.squads.create(0)
	for i in 4:
		Core._put(a, "militia", 0, BX - 4, BY - 2 + i, sq)
		Core._put(a, "rider", 0, BX - 5, BY - 2 + i, sq)
	o.apply_order(a, OA.order(0, [sq], "move", BX + 9, BY), 0)
	var bq: int = Core._squad_of(a, AD.Faction.BANDIT, "bandit_thug", 3, BX + 21, BY, 3)   # stranded far out (tiles 21-23, 10+ from either bank, so no bank to wade to): drowns
	a.squads.stance[bq] = AD.Stance.HOLD_FIRE
	a.set_order(bq, AD.Op.HOLD, -1, -1)
	return [a, o]

func test_swim_deterministic(t) -> void:
	var p = _swim_scene()
	var q = _swim_scene()
	_run(p[0], p[1], 200)
	_run(q[0], q[1], 200)
	t.check(p[0].canonical() == q[0].canonical(), "two equal swims differ at tick 200")
	var air_seen := false
	for u in p[0].n:
		air_seen = air_seen or p[0].air[u] != 0
	t.check(air_seen, "test setup: nobody short of breath at tick 200")
	# save/load mid-swim, then both run on through the drowning
	var b = _lake_arena([[2, 6], [12, 32]])
	b.from_dict(Core._json_roundtrip(p[0].to_dict()))
	var ob = OA.new()
	ob.from_dict(Core._json_roundtrip(p[1].to_dict()))
	t.check(b.canonical() == p[0].canonical(), "army differs right after a mid-swim load")
	_run(p[0], p[1], 500)
	_run(q[0], q[1], 500)
	_run(b, ob, 500)
	t.check(p[0].canonical() == q[0].canonical(), "two equal swims differ at tick 700")
	t.check(b.canonical() == p[0].canonical(), "the loaded swim differs from the uninterrupted one")
	var drowned := 0
	for u in p[0].n:
		if p[0].faction[u] == AD.Faction.BANDIT and not p[0].is_live(u):
			drowned += 1
	t.check(drowned == 3, "stranded bandits drowned: %d of 3" % drowned)

func test_swim_dry_canonical_unchanged(t) -> void:
	# no swimmer ever: canonical carries no swim words (old fixtures keep their hashes)
	var a = _lake_arena([])
	Core._squad_of(a, 0, "militia", 4, BX, BY, 2)
	var c0: PackedInt32Array = a.canonical()
	_ticks(a, 30)
	t.check(not a._swim_live, "the swim pass is live with nobody in water")
	var b = _lake_arena([])
	Core._squad_of(b, 0, "militia", 4, BX, BY, 2)
	t.check(b.canonical() == c0, "test setup: equal arenas differ")

# --- The hero ---------------------------------------------------------------------------------------------

func test_swim_hero_speed_and_breath(t) -> void:
	var r: Array = _hero_sim()
	var s = r[0]
	var hx: int = r[1]
	var hy: int = r[2]
	t.check(not s.hero_swimming(), "test setup: the hero starts in water")
	t.check(s.hero_breath_pct() == -1, "breath bar shown on dry land with full breath")
	s.move_dx = 1
	s.move_dy = 0
	var x0: int = s.hero_x
	s._move_hero()
	var v_land: int = s.hero_x - x0
	_put_hero(s, hx + 10, hy)
	t.check(s.hero_swimming(), "test setup: the hero is not in the lake")
	x0 = s.hero_x
	s._move_hero()
	var v_wet: int = s.hero_x - x0
	t.check(v_land > 0 and v_wet == v_land * Defs.SWIM_SPEED_PCT / 100, "hero swim speed %d, land %d, want %d %%" % [v_wet, v_land, Defs.SWIM_SPEED_PCT])
	s.move_dx = 0
	# breath: HERO_BREATH_TICKS of air (about 10 tiles at swim speed), then 10 % of max hp a second
	var tiles := Defs.HERO_BREATH_TICKS * Defs.HERO_SPEED * Defs.SWIM_SPEED_PCT / 100 / Defs.SUB
	t.check(tiles == 10, "a full breath is %d tiles of swimming, want 10" % tiles)
	var hp0: int = s.hero_hp
	for i in Defs.HERO_BREATH_TICKS - 1:
		s._tick_hero_health()
	t.check(s.hero_hp == hp0, "hero hurt before the breath ran out")
	t.check(s.hero_breath_pct() > 0, "breath shows empty too early: %d" % s.hero_breath_pct())
	s._tick_hero_health()
	var bite := Defs.HERO_HP * Defs.DROWN_PCT_PER_SEC / 100
	t.check(s.hero_hp == hp0 - bite, "first drowning bite at empty: hp %d, want %d" % [s.hero_hp, hp0 - bite])
	t.check(s.hero_breath_pct() == 0, "breath not 0 %% when drowning: %d" % s.hero_breath_pct())
	for i in Defs.TICK_RATE:
		s._tick_hero_health()
	t.check(s.hero_hp == hp0 - 2 * bite, "second bite one second later: hp %d" % s.hero_hp)
	# left in the water: knocked out (the respawn path), breath reset
	var down := false
	for i in 12 * Defs.TICK_RATE:
		s._tick_hero_health()
		if s.hero_down > 0:
			down = true
			break
	t.check(down, "the hero never drowned (hp %d)" % s.hero_hp)
	t.check(s.hero_air == 0, "breath not reset at the knock-out")
	var said := false
	for e in s.events:
		said = said or String(e).contains("knocked out by drowning")
	t.check(said, "no 'knocked out by drowning' event")

func test_swim_hero_breath_refills_on_land(t) -> void:
	var r: Array = _hero_sim()
	var s = r[0]
	_put_hero(s, r[1] + 10, r[2])
	for i in 50:
		s._tick_hero_health()
	t.check(s.hero_air == 50 * Defs.BREATH_REFILL_TICKS, "hero breath used: %d" % s.hero_air)
	_put_hero(s, r[1], r[2])
	t.check(s.hero_breath_pct() == 50, "Breath bar on the bank: %d %%, want 50" % s.hero_breath_pct())
	for i in 50 * Defs.BREATH_REFILL_TICKS / Defs.HERO_BREATH_TICKS:
		s._tick_hero_health()
	t.check(s.hero_air == 0 and s.hero_breath_pct() == -1, "half a breath not back in 1.5 s: air %d" % s.hero_air)
	# a full (empty) breath is back within BREATH_REFILL_TICKS on land
	_put_hero(s, r[1] + 10, r[2])
	for i in Defs.HERO_BREATH_TICKS:
		s._tick_hero_health()
	_put_hero(s, r[1], r[2])
	for i in Defs.BREATH_REFILL_TICKS:
		s._tick_hero_health()
	t.check(s.hero_air == 0, "a full breath not back in 3 s: air %d" % s.hero_air)

func test_swim_hero_no_build_or_fight_in_water(t) -> void:
	var r: Array = _hero_sim()
	var s = r[0]
	_put_hero(s, r[1] + 10, r[2])
	var nb: int = s.events.size()
	for ty: String in ["place", "wall", "trap", "road"]:
		s._run(ty, {"id": "house", "x": r[1] + 12, "y": r[2], "x2": r[1] + 14, "y2": r[2]})
	var refused := 0
	for i in range(nb, s.events.size()):
		if String(s.events[i]) == "You can't build while swimming.":
			refused += 1
	t.check(refused == 4, "build commands in water refused %d of 4" % refused)
	s._run("attack", {"on": true, "id": 0})
	t.check(s.events.size() > 0 and String(s.events[s.events.size() - 1]) == "You can't fight while swimming.", "no 'can't fight while swimming' event")

func test_swim_hero_deterministic_save(t) -> void:
	var r: Array = _hero_sim()
	var s = r[0]
	_put_hero(s, r[1] + 10, r[2])
	for i in 40:
		s._tick_hero_health()
	var h1: int = s.state_hash()
	s.hero_air += 1
	t.check(s.state_hash() != h1, "hero breath not in the state hash")
	s.hero_air -= 1
	var twin = Sim.new()
	twin.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(twin.hero_air == s.hero_air, "hero breath lost in save/load: %d vs %d" % [twin.hero_air, s.hero_air])
	t.check(twin.state_hash() == s.state_hash(), "hash differs after a mid-swim save/load")
