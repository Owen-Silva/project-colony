extends RefCounted
## Army core tests (stage 5, lane A1): exact combat maths, determinism (two Sims, save/load mid-battle, the
## wrap seam), morale (rout, never-rout units, rally), melee slots, the WARM level of detail, old saves and
## the cost of an empty army. Fights are small (an arena Army on a painted patch of a World, or a Sim with a
## painted patch far from the hero) so every test stays well under 2 s.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")

const BX := 1000      # arena patch (tiles); painted grass, so terrain is flat and open
const BY := 5000
const SEED := 515151

## No-op stand-in for the army: proves the hook itself changes nothing in an army-free game.
class NoArmy:
	extends RefCounted
	var live := 0
	var squads := {"n": 0}
	var sim = null
	var _era_t := -1       # Army's per-tick memo: Sim._forget_tick clears it
	func tick(_s) -> void:
		pass
	func canonical() -> PackedInt32Array:
		return PackedInt32Array()
	func to_dict() -> Dictionary:
		return {}

# --- Helpers --------------------------------------------------------------------------------------------

static func _paint(w, ox: int, oy: int, r: int) -> void:
	for yy in range(-r, r + 1):
		for xx in range(-r, r + 1):
			w.set_tile(posmod(ox + xx, Defs.WORLD_W), oy + yy, Defs.Terrain.GRASS)

## A bare Army on a fresh World with a grass patch at (ox, oy); every squad HOT unless told otherwise.
static func _arena(ox: int = BX, oy: int = BY, lod: int = AD.Lod.HOT):
	var w = World.new(77)
	_paint(w, ox, oy, 20)
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = lod
	return a

static func _put(a, kind: String, fac: int, tx: int, ty: int, sq: int = -1) -> int:
	return a.spawn(kind, fac, posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)

static func _d2(a, u: int, v: int) -> int:
	var dx: int = Defs.wrap_delta_sub(a.x[u], a.x[v])
	var dy: int = a.y[u] - a.y[v]
	return dx * dx + dy * dy

## Standing = live, not downed, not routing.
static func _standing(a, fac: int) -> int:
	var c := 0
	for u in a.n:
		var st: int = a.state[u]
		if a.faction[u] == fac and st != AD.St.FREE and st != AD.St.DOWNED and st != AD.St.ROUT:
			c += 1
	return c

static func _hp_sum(a, fac: int) -> int:
	var s := 0
	for u in a.n:
		if a.faction[u] == fac and a.state[u] != AD.St.FREE:
			s += maxi(0, a.hp[u])
	return s

## Tick until one side has nobody standing (or max_ticks). Returns the ticks run.
static func _fight(a, f0: int, f1: int, max_ticks: int) -> int:
	for i in max_ticks:
		a.tick(null)
		if _standing(a, f0) == 0 or _standing(a, f1) == 0:
			return i + 1
	return max_ticks

static func _squad_of(a, fac: int, kind: String, n: int, tx: int, ty: int, cols: int = 4) -> int:
	var sq: int = a.squads.create(fac)
	for i in n:
		_put(a, kind, fac, tx + i % cols, ty + i / cols, sq)
	return sq

static func _engage(a, sq: int, tx: int, ty: int) -> void:
	a.squads.stance[sq] = AD.Stance.AGGRESSIVE
	a.set_order(sq, AD.Op.ENGAGE, posmod(tx, Defs.WORLD_W), ty)

## A Sim with a grass patch 100 tiles east of the hero and a 5 v 5 fight queued there through commands.
static func _battle_sim() -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	var ax: int = posmod(s.hero_x / Defs.SUB + 100, Defs.WORLD_W)
	var ay: int = s.hero_y / Defs.SUB
	_paint(s.world, ax + 3, ay, 14)
	s.enqueue(CA.army_spawn(0, "militia", AD.Faction.PLAYER, ax, ay, 5))
	s.enqueue(CA.army_spawn(0, "bandit_thug", AD.Faction.BANDIT, ax + 7, ay, 5))
	s.enqueue(CA.squad_set(0, 0, "stance", AD.Stance.AGGRESSIVE))
	s.enqueue(CA.squad_set(0, 1, "stance", AD.Stance.AGGRESSIVE))
	s.enqueue(CA.army_order(0, [0], "engage", ax + 7, ay))
	s.enqueue(CA.army_order(0, [1], "engage", ax, ay))
	s.enqueue(CA.army_focus(0, [[ax + 3, ay]]))
	# Queued for later (still in the queue at a mid-battle save): a rally point (array value) and a hold.
	s.enqueue(CA.squad_set(200, 0, "rally", [ax - 8, ay]))
	s.enqueue(CA.army_order(240, [1], "hold"))
	return [s, ax, ay]

static func _run_to(s, tick: int) -> void:
	for i in maxi(0, tick - s.tick):   # bounded: a step that errors must not hang the suite
		s.step()

static func _json_roundtrip(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))

# --- T1: exact maths ---------------------------------------------------------------------------------------

## The fine-hash scans (morale's local power within LOCAL_R, suppression within SUPP_RADIUS) see exactly the
## units in range only out to 8 tiles; Army._init asserts the same.
func test_army_scan_radii_fit_fine_hash(t) -> void:
	t.check(AD.LOCAL_R <= 8 * AD.SUB, "LOCAL_R %d is beyond 8 tiles (%d)" % [AD.LOCAL_R, 8 * AD.SUB])
	t.check(AD.SUPP_RADIUS <= 8 * AD.SUB, "SUPP_RADIUS %d is beyond 8 tiles (%d)" % [AD.SUPP_RADIUS, 8 * AD.SUB])

## Hand-computed damage_q cases (results in 1/1024 milli-hp; the order of operations is part of the spec).
func test_army_damage_q_hand_cases(t) -> void:
	# armour 0: 10 hp x 75 % x 100 % = 7500 milli = 7 680 000 q
	t.check(Army.damage_q(10000, 7500, 100, 0, 1000, 100000) == 7680000, "armour 0: %d" % Army.damage_q(10000, 7500, 100, 0, 1000, 100000))
	# armour > pen (eff 40): m = 1250 x 100 / 140 = 892 (floored there, not later); q = 15 360 000 x 0.75 x 892 / 1000
	t.check(Army.damage_q(15000, 7500, 125, 40, 1000, 100000) == 10275840, "armour 40: %d" % Army.damage_q(15000, 7500, 125, 40, 1000, 100000))
	# pen > armour (eff -20) counts as armour 0: 18 432 000 x 0.7 = 12 902 400, x 1.1 = 14 192 640
	t.check(Army.damage_q(18000, 7000, 110, -20, 1000, 90000) == 14192640, "pen > armour: %d" % Army.damage_q(18000, 7000, 110, -20, 1000, 90000))
	t.check(Army.damage_q(18000, 7000, 110, -20, 1000, 90000) == Army.damage_q(18000, 7000, 110, 0, 1000, 90000), "negative armour is not a bonus")
	# MULT_FLOOR: m = 600 x 100 / 200 = 300 -> 350; q = 4 096 000 x 0.7 x 0.35 = 1 003 520
	t.check(Army.damage_q(4000, 7000, 60, 100, 1000, 250000) == 1003520, "floor: %d" % Army.damage_q(4000, 7000, 60, 100, 1000, 250000))
	t.check(AD.MULT_FLOOR == 350, "MULT_FLOOR %d (cases assume 350)" % AD.MULT_FLOOR)
	# situational mult also floors: m = 1000 x 300 / 1000 = 300 -> 350
	t.check(Army.damage_q(10000, 10000, 100, 0, 300, 100000) == 3584000, "mult floor: %d" % Army.damage_q(10000, 10000, 100, 0, 300, 100000))
	# the 30 % hit cap: a huge hit on a 30 hp target takes exactly 9 hp = 9 216 000 q
	t.check(Army.damage_q(100000, 9500, 180, 0, 2250, 30000) == 9216000, "cap: %d" % Army.damage_q(100000, 9500, 180, 0, 2250, 30000))
	t.check(AD.HIT_CAP_PCT == 30, "HIT_CAP_PCT %d" % AD.HIT_CAP_PCT)

## The hit chance is clamped to HIT_MIN..HIT_MAX whatever the bonuses and penalties.
func test_army_hit_clamp(t) -> void:
	var a = _arena()
	var u := _put(a, "militia", 0, BX, BY)
	var v := _put(a, "bandit_thug", 1, BX + 1, BY)
	a.now = 10
	a.hitb[u] = 40000
	var hi: int = a.strike_terms(u, v, _d2(a, u, v), false)[0]
	a.hitb[u] = -40000
	var lo: int = a.strike_terms(u, v, _d2(a, u, v), false)[0]
	t.check(hi == AD.HIT_MAX and hi == 9500, "hit above the clamp: %d" % hi)
	t.check(lo == AD.HIT_MIN and lo == 2000, "hit below the clamp: %d" % lo)

## Many small hits on one target: the hp lost (whole milli + 1/1024 remainder) equals the exact sum of every q.
func test_army_remainders_never_lose_hp(t) -> void:
	var a = _arena()
	var u := _put(a, "medic", 0, BX, BY)
	var v := _put(a, "gun_turret", 1, BX + 1, BY)
	a.dmg[u] = 3     # 3 hp x 70 % x 37.5 % = 787.5 milli: every hit leaves a half-milli remainder
	var sumq := 0
	var floors := 0
	var hits := 0
	for k in 120:
		a.now = 1000 + k * 400
		var d2 := _d2(a, u, v)
		var terms: PackedInt32Array = a.strike_terms(u, v, d2, false).duplicate()
		var q: int = Army.damage_q(a.dmg[u] * AD.MILLI, terms[0], AD.counter(a.cls[u], a.cls[v]), a.arm[v] - a.pen[u], terms[1], a.hpmax[v])
		sumq += q
		floors += q >> AD.FRAC_BITS
		a.strike(u, v, d2, false)
		hits += 1
		if a.state[v] != AD.St.IDLE and a.state[v] != AD.St.FIGHT and a.state[v] != AD.St.MOVE:
			break
	var dealt: int = ((a.hpmax[v] - a.hp[v]) << AD.FRAC_BITS) + a.hpf[v]
	t.check(dealt == sumq, "exact: dealt %d q vs sum %d q over %d hits" % [dealt, sumq, hits])
	t.check(absi((a.hpmax[v] - a.hp[v]) - sumq / 1024) <= 1, "within 1 milli-hp: lost %d vs %d" % [a.hpmax[v] - a.hp[v], sumq / 1024])
	t.check(a.hpmax[v] - a.hp[v] > floors, "remainders carried: lost %d > sum of floors %d" % [a.hpmax[v] - a.hp[v], floors])

func test_army_counters_bounded(t) -> void:
	var bad := 0
	for c in AD.CLS_COUNT:
		for d in AD.CLS_COUNT:
			var k: int = AD.counter(c, d)
			var raw: int = int(AD.COUNTER[c][d])     # the table itself, not just the clamped read
			if k < 60 or k > 180 or raw != k:
				bad += 1
				t.check(false, "counter %s vs %s = %d (table %d) outside 60..180" % [AD.CLS_NAMES[c], AD.CLS_NAMES[d], k, raw])
	t.check(AD.COUNTER.size() == AD.CLS_COUNT, "counter rows %d" % AD.COUNTER.size())
	t.check(bad == 0 and AD.COUNTER_MIN == 60 and AD.COUNTER_MAX == 180, "%d counters out of range" % bad)

## The strongest counters (a charging rider from concealment, a rifleman) need >= 3 hits on the weakest units.
func test_army_no_one_shots(t) -> void:
	var pairs := [["rider", "swarmer", true], ["bandit_rider", "swarmer", true], ["rider", "medic", true],
		["rifleman", "medic", false], ["rifleman", "swarmer", false], ["brute", "swarmer", false]]
	for p in pairs:
		var a = _arena()
		var u := _put(a, p[0], 0, BX, BY)
		var v := _put(a, p[1], 1, BX + 1, BY)
		var hits := 0
		var worst := 0
		var uncapped := 0
		while hits < 50 and a.state[v] != AD.St.DOWNED and a.state[v] != AD.St.FREE:
			a.now = 1000 + hits * 400      # target unaware every time: ambush bonus on each hit (worst case)
			if p[2]:
				a.run[u] = AD.CHARGE_RUN   # full run-up: charge bonus on each hit
			var d2 := _d2(a, u, v)
			var terms: PackedInt32Array = a.strike_terms(u, v, d2, false).duplicate()
			var m: int = AD.counter(a.cls[u], a.cls[v]) * 10 * 100 / (100 + maxi(0, a.arm[v] - a.pen[u])) * terms[1] / 1000
			uncapped = maxi(uncapped, (a.dmg[u] * AD.MILLI << AD.FRAC_BITS) * terms[0] / 10000 * maxi(m, AD.MULT_FLOOR) / 1000 >> AD.FRAC_BITS)
			var before: int = a.hp[v]
			a.strike(u, v, d2, false)
			worst = maxi(worst, before - a.hp[v])
			hits += 1
		t.check(hits >= 3, "%s one-shots %s: %d hits (uncapped hit %d of %d)" % [p[0], p[1], hits, uncapped, a.hpmax[v]])
		t.check(worst <= a.hpmax[v] * AD.HIT_CAP_PCT / 100, "%s -> %s: hit %d over the cap" % [p[0], p[1], worst])
	# the rider's charge from concealment would kill a swarmer outright without the cap
	var q_raw := (14 * AD.MILLI << AD.FRAC_BITS) * AD.HIT_MAX / 10000 * (1200 * 2250 / 1000) / 1000 >> AD.FRAC_BITS
	t.check(q_raw > 30000, "precondition: uncapped charge %d milli > swarmer 30000" % q_raw)

## A weak unit against a strong one: the multiplier floors at MULT_FLOOR, so it still does real damage.
func test_army_weak_unit_hurts_back(t) -> void:
	var a = _arena()
	var u := _put(a, "swarmer", 2, BX, BY)
	var v := _put(a, "gun_turret", 0, BX + 1, BY)
	a.elev[v] = 1           # the turret stands one level up: the swarmer strikes from below (x 85 %)
	a.now = 10
	a.aware[v] = 1000       # alert: no ambush bonus
	var d2 := _d2(a, u, v)
	var terms: PackedInt32Array = a.strike_terms(u, v, d2, false).duplicate()
	var m_raw: int = 60 * 10 * 100 / (100 + 60) * terms[1] / 1000      # counter 60 %, armour 60, x 0.85 -> 318
	t.check(terms[1] == 850 and m_raw == 318, "precondition: mult %d, raw m %d" % [terms[1], m_raw])
	a.strike(u, v, d2, false)
	var dealt: int = ((a.hpmax[v] - a.hp[v]) << AD.FRAC_BITS) + a.hpf[v]
	var floor_share: int = (5 * AD.MILLI << AD.FRAC_BITS) * terms[0] / 10000 * 350 / 1000
	t.check(dealt > 0, "weak unit did no damage")
	t.check(dealt == floor_share, "floored hit: dealt %d q, 35 %% share %d q (hit %d)" % [dealt, floor_share, terms[0]])

## 3 bandit thugs vs 1 guard: an integer model of the duel says the thugs win; then they really fight it.
func test_army_three_weak_beat_one_strong(t) -> void:
	var g: Dictionary = AD.UNITS[AD.kind_index("guard")]
	var b: Dictionary = AD.UNITS[AD.kind_index("bandit_thug")]
	var q_bg: int = Army.damage_q(b.dmg * AD.MILLI, b.hit, AD.counter(b.cls, g.cls), g.arm - b.pen, 1000, g.hp * AD.MILLI)
	var q_gb: int = Army.damage_q(g.dmg * AD.MILLI, g.hit, AD.counter(g.cls, b.cls), b.arm - g.pen, 1000, b.hp * AD.MILLI)
	var ghp: int = g.hp * AD.MILLI << AD.FRAC_BITS
	var bhp := [b.hp * AD.MILLI << AD.FRAC_BITS, b.hp * AD.MILLI << AD.FRAC_BITS, b.hp * AD.MILLI << AD.FRAC_BITS]
	var tk := 0
	while ghp > 0 and (bhp[0] > 0 or bhp[1] > 0 or bhp[2] > 0) and tk < 10000:
		for i in 3:
			if bhp[i] > 0 and tk % int(b.cd) == 0:
				ghp -= q_bg
		if tk % int(g.cd) == 0:
			for i in 3:
				if bhp[i] > 0:
					bhp[i] -= q_gb
					break
		tk += 1
	var left := int(bhp[0] > 0) + int(bhp[1] > 0) + int(bhp[2] > 0)
	t.check(ghp <= 0 and left >= 1, "model: guard %d q left, thugs left %d at tick %d" % [ghp, left, tk])
	var a = _arena()
	var sg: int = _squad_of(a, 0, "guard", 1, BX, BY)
	var sb: int = _squad_of(a, 1, "bandit_thug", 3, BX + 5, BY - 1, 1)
	_engage(a, sg, BX + 5, BY)
	_engage(a, sb, BX, BY)
	var ran := _fight(a, 0, 1, 1500)
	t.check(_standing(a, 0) == 0 and _standing(a, 1) >= 1, "fight: guard standing %d, thugs standing %d after %d ticks" % [_standing(a, 0), _standing(a, 1), ran])

# --- T2: determinism -----------------------------------------------------------------------------------------

func test_army_two_sims_same_commands_same_hash(t) -> void:
	var r1 := _battle_sim()
	var r2 := _battle_sim()
	var s1 = r1[0]
	var s2 = r2[0]
	for at in [1, 45, 120, 260]:
		_run_to(s1, at)
		_run_to(s2, at)
		t.check(s1.state_hash() == s2.state_hash(), "hash differs at tick %d" % at)
	t.check(s1.army.live > 0 and s1.army.squads.n == 2, "army rows %d, squads %d" % [s1.army.live, s1.army.squads.n])
	t.check(_hp_sum(s1.army, 0) < 5 * 100000 and _hp_sum(s1.army, 1) < 5 * 90000, "no fight happened (hp %d / %d)" % [_hp_sum(s1.army, 0), _hp_sum(s1.army, 1)])

## Save mid-battle (through JSON text, with army commands still queued) and resume: bit-identical to the
## uninterrupted run.
func test_army_save_load_mid_battle(t) -> void:
	var ra := _battle_sim()
	var rb := _battle_sim()
	var a = ra[0]
	var b = rb[0]
	_run_to(a, 330)
	_run_to(b, 150)
	var hp_mid := _hp_sum(b.army, 0) + _hp_sum(b.army, 1)
	t.check(hp_mid < 5 * 100000 + 5 * 90000, "save is not mid-battle (no damage yet)")
	t.check(b.pending_count() == 2, "queued army commands at save: %d" % b.pending_count())
	var d := _json_roundtrip(b.to_dict())
	t.check(d.has("army"), "save has no army key")
	var c = Sim.new()
	c.from_dict(d)
	t.check(c.state_hash() == b.state_hash(), "hash differs right after load")
	t.check(c.pending_count() == 2, "queued commands after load: %d" % c.pending_count())
	_run_to(c, 330)
	t.check(c.state_hash() == a.state_hash(), "resumed run differs from the uninterrupted one at tick 330")
	t.check(c.army.squads.rally_x[0] == a.army.squads.rally_x[0] and a.army.squads.rally_x[0] >= 0, "queued rally lost: %d vs %d" % [c.army.squads.rally_x[0], a.army.squads.rally_x[0]])

## The same fight straddling x = 0 and away from the seam ends the same (casualties and hp per side).
func test_army_wrap_seam_fight(t) -> void:
	var res := []
	for ox in [0, BX]:
		var a = _arena(ox, BY)
		var s0: int = _squad_of(a, 0, "militia", 4, ox - 4, BY - 1, 2)
		var s1: int = _squad_of(a, 1, "bandit_thug", 4, ox + 3, BY - 1, 2)
		_engage(a, s0, ox + 3, BY)
		_engage(a, s1, ox - 4, BY)
		var ran := _fight(a, 0, 1, 1500)
		res.append([ran, _standing(a, 0), _standing(a, 1), _hp_sum(a, 0), _hp_sum(a, 1)])
	t.check(res[0][1] + res[0][2] < 8, "no casualties at the seam: %s" % [res[0]])
	t.check(res[0] == res[1], "seam fight %s vs open fight %s" % [res[0], res[1]])

# --- T7: morale, slots, LOD, saves, cost ---------------------------------------------------------------------

## A squad overwhelmed from behind (rear blows + casualties) routs as a whole, and only after a casualty.
func test_army_rout_from_casualties_and_rear(t) -> void:
	var a = _arena()
	var sp: int = _squad_of(a, 0, "militia", 8, BX, BY, 2)        # two files at BX, facing east, full morale
	var se: int = _squad_of(a, 1, "bandit_thug", 12, BX - 7, BY - 1, 2)  # behind them (west)
	a.set_order(sp, AD.Op.HOLD, BX, BY)
	_engage(a, se, BX, BY + 1)
	var t_rear := -1
	var t_cas := -1
	var t_rout := -1
	var rear := false
	var cas := false
	var routed_all := false
	var routed_any := false
	for i in 900:
		a.tick(null)
		var standing := 0
		var routing := 0
		for u in a.squads.members[sp]:
			if a.flank_t[u] >= 0 and not rear:
				rear = true
				t_rear = i
			if a.state[u] == AD.St.DOWNED or a.state[u] == AD.St.FREE:
				if not cas:
					cas = true
					t_cas = i
			elif a.state[u] == AD.St.ROUT:
				routing += 1
			else:
				standing += 1
		if routing > 0:
			routed_any = true
		if routing > 0 and standing == 0:
			routed_all = true
			t_rout = i
			break
	var when := "rear %d, casualty %d, rout %d" % [t_rear, t_cas, t_rout]
	t.check(rear, "no rear hit happened (%s)" % when)
	t.check(cas, "no casualty happened (%s)" % when)
	t.check(routed_any and routed_all, "squad did not rout (any %s, all %s; %s)" % [routed_any, routed_all, when])
	t.check(t_cas >= 0 and t_rear >= 0 and t_cas <= t_rout and t_rear <= t_rout, "rout came before its causes (%s)" % when)

## Brutes and swarmers (F_NO_ROUT) never rout, even pushed to 0 morale and overwhelmed from behind.
func test_army_no_rout_units_never_rout(t) -> void:
	var a = _arena()
	var sb: int = a.squads.create(AD.Faction.BEAST)
	for i in 4:
		_put(a, "swarmer", AD.Faction.BEAST, BX, BY + i, sb)
	_put(a, "brute", AD.Faction.BEAST, BX + 1, BY + 1, sb)
	var se: int = _squad_of(a, 0, "militia", 10, BX - 6, BY - 1, 2)
	for u in a.squads.members[sb]:
		a.morale[u] = 0
	a.set_order(sb, AD.Op.HOLD, BX, BY)
	_engage(a, se, BX, BY + 1)
	var routs := 0
	var low := AD.MORALE_MAX
	for i in 600:
		a.tick(null)
		for u in a.squads.members[sb]:
			if a.state[u] == AD.St.ROUT:
				routs += 1
			if a.state[u] != AD.St.DOWNED and a.state[u] != AD.St.FREE and i > 40:
				low = mini(low, a.morale[u])
	t.check(routs == 0, "no-rout units routed (%d unit-ticks)" % routs)
	t.check(low == AD.MORALE_MAX, "no-rout morale fell to %d" % low)

## A routed squad rallies once the enemy is gone.
func test_army_router_rallies(t) -> void:
	var a = _arena()
	var sp: int = _squad_of(a, 0, "militia", 4, BX, BY, 2)
	var se: int = _squad_of(a, 1, "bandit_thug", 2, BX + 6, BY, 2)
	a.set_order(se, AD.Op.HOLD, BX + 6, BY)
	for u in a.squads.members[sp]:
		a.morale[u] = 500
	var routed := 0
	for i in 90:
		a.tick(null)
		routed = 0
		for u in a.squads.members[sp]:
			if a.state[u] == AD.St.ROUT:
				routed += 1
		if routed == 4:
			break
	t.check(routed == 4, "precondition: only %d of 4 routed" % routed)
	for u in a.squads.members[se].duplicate():
		a.kill(u)
	var still := 4
	for i in 1500:
		a.tick(null)
		still = 0
		for u in a.squads.members[sp]:
			if a.state[u] == AD.St.ROUT:
				still += 1
		if still == 0:
			break
	t.check(still == 0, "%d routers never rallied" % still)

## 12 melee attackers on one target: never more than its slots (4) hold slots at once; the rest wait.
func test_army_melee_slots_cap(t) -> void:
	var a = _arena()
	var sv: int = a.squads.create(0)
	var v := _put(a, "militia", 0, BX, BY, sv)
	a.hpmax[v] = 50000000      # a target that lasts the whole test
	a.hp[v] = 50000000
	a.set_order(sv, AD.Op.HOLD, BX, BY)
	var se: int = a.squads.create(1)
	for i in 12:
		var ang := i % 6
		_put(a, "bandit_thug", 1, BX + [-4, 4, 0, 0, -3, 3][ang], BY + [0, 0, -4, 4, 3, -3][ang] + (i / 6), se)
	_engage(a, se, BX, BY)
	var worst := 0
	var full := 0
	for i in 360:
		a.tick(null)
		var c := 0
		for u in a.n:
			if a.state[u] != AD.St.FREE and a.target[u] == v and a.slot[u] >= 0:
				c += 1
		worst = maxi(worst, c)
		if c == a.slots[v]:
			full += 1
	t.check(a.slots[v] == 4, "militia slots %d" % a.slots[v])
	t.check(worst <= a.slots[v], "%d attackers held slots on one target (slots %d)" % [worst, a.slots[v]])
	t.check(full > 0, "the slots never filled (contact never happened)")

## The same small fight run WARM (dt = WARM_K) gives the same winner as HOT, and no warm hit beats the cap.
## WARM rows closing in run hot for the rest of their window (army._close, closing): a save taken while some are
## mid-window loads and resumes exactly like the uninterrupted fight, and closing rows really occur.
func test_army_warm_closing_save_load(t) -> void:
	var a = _arena(BX, BY, AD.Lod.WARM)
	var s0: int = _squad_of(a, 0, "militia", 6, BX - 5, BY - 1, 2)
	var s1: int = _squad_of(a, 1, "bandit_thug", 4, BX + 4, BY - 1, 2)
	_engage(a, s0, BX + 4, BY)
	_engage(a, s1, BX - 5, BY)
	var b = null
	var seen := 0
	for i in 900:
		a.tick(null)
		if b != null:
			b.tick(null)
		elif a._close.size() > 0:
			seen += 1
			if seen >= 3:    # a few ticks into a closing window
				b = _arena(BX, BY, AD.Lod.WARM)
				b.from_dict(_json_roundtrip(a.to_dict()))
				t.check(b.canonical() == a.canonical(), "canonical differs right after load")
	t.check(b != null, "no WARM row closed in for 3 ticks (seen %d)" % seen)
	if b != null:
		t.check(b.clock == a.clock and b.canonical() == a.canonical(), "resumed WARM fight differs from the uninterrupted one")
		t.check(_standing(a, 0) + _standing(a, 1) < 10, "no casualties: the fight never happened")

func test_army_warm_lod_cap_and_winner(t) -> void:
	var out := []
	for lod in [AD.Lod.HOT, AD.Lod.WARM]:
		var a = _arena(BX, BY, lod)
		var s0: int = _squad_of(a, 0, "militia", 5, BX - 4, BY - 1, 2)
		var s1: int = _squad_of(a, 1, "bandit_thug", 3, BX + 3, BY - 1, 2)
		_engage(a, s0, BX + 3, BY)
		_engage(a, s1, BX - 4, BY)
		var head := 0
		var over := 0
		var hits := 0
		var ran := 0
		for i in 2400:
			a.tick(null)
			ran += 1
			if a.fx_head - head > Army.FX_RING:
				head = a.fx_head - Army.FX_RING
			while head < a.fx_head:
				var j: int = (head % Army.FX_RING) * 4
				var v: int = a.fx[j + 2]
				hits += 1
				if a.fx[j + 3] > a.hpmax[v] * AD.HIT_CAP_PCT / 100:
					over += 1
				head += 1
			if _standing(a, 0) == 0 or _standing(a, 1) == 0:
				break
		if lod == AD.Lod.WARM:
			t.check(a.n_warm > 0 and a.n_hot == 0, "warm run was not warm (hot %d, warm %d)" % [a.n_hot, a.n_warm])
			t.check(over == 0 and hits > 0, "warm hits over the cap: %d of %d" % [over, hits])
		out.append([_standing(a, 0) > 0, _standing(a, 1) > 0, ran])
	t.check(out[0][0] != out[0][1], "hot fight had no winner: %s" % [out[0]])
	t.check(out[0][0] == out[1][0] and out[0][1] == out[1][1], "winner differs: hot %s, warm %s" % [out[0], out[1]])

## A save made before the army existed (no "army" key) loads, and an empty army adds nothing to the save or hash.
func test_army_old_save_without_army(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	_run_to(s, 30)
	var d := _json_roundtrip(s.to_dict())
	t.check(not d.has("army"), "empty army wrote an army key")
	d.erase("army")
	var c = Sim.new()
	c.from_dict(d)
	t.check(c.army != null and c.army.live == 0 and c.army.squads.n == 0, "old save: army not empty")
	t.check(c.state_hash() == s.state_hash(), "old save: hash differs after load")
	_run_to(s, 60)
	_run_to(c, 60)
	t.check(c.state_hash() == s.state_hash(), "old save: hash differs after 30 more ticks")
	var n0: int = s.state_array().size()
	s.enqueue(CA.army_spawn(s.tick, "militia", 0, s.hero_x / Defs.SUB + 60, s.hero_y / Defs.SUB))
	s.step()
	t.check(s.state_array().size() == n0 + 1, "army part: state_array %d -> %d" % [n0, s.state_array().size()])

## No army = no cost: the hooked empty army leaves the hash exactly as a game without it, and Army.tick on an
## empty army returns before touching anything.
func test_army_empty_costs_nothing(t) -> void:
	var a = Sim.new()
	a.new_game(SEED)
	var b = Sim.new()
	b.new_game(SEED)
	b.army = NoArmy.new()
	_run_to(a, 150)
	_run_to(b, 150)
	t.check(a.state_array().size() == b.state_array().size(), "state_array size %d vs %d" % [a.state_array().size(), b.state_array().size()])
	t.check(a.state_hash() == b.state_hash(), "an empty army changed the hash")
	var ar = a.army
	var clock0: int = ar.clock
	var now0: int = ar.now
	var t0 := Time.get_ticks_usec()
	for i in 20000:
		ar.tick(a)
	var us := Time.get_ticks_usec() - t0
	t.check(ar.clock == clock0 and ar.now == now0 and ar.sim == null, "empty tick did work (clock %d, now %d, sim %s)" % [ar.clock, ar.now, ar.sim])
	t.check(us < 200000, "20000 empty ticks took %d us" % us)
