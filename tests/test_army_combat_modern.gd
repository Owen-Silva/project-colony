extends RefCounted
## v0.2.1 lane L6 (modern combat, plan §6.4 / §7.3): the shell ring (pending impacts, saved and hashed), splash
## (radius, SPLASH_MAX, ascending ids, half damage outside half the radius, never friendly), indirect fire (the
## arc lands after its flight time), area fire, the PvP era gate, quality maths, the COLD splash term, save
## round trips, old saves and determinism. Arena armies on a painted grass patch; every test stays small.
## Until the coordinator wires army.gd's tick hook, the scenes call shells_step() at the start of each tick
## themselves (a second call in the same tick is a no-op, so the test stays valid after the hook lands).

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const AD = preload("res://sim/army/army_defs.gd")

const BX := 1000
const BY := 5000

# --- Fakes for the PvP era gate ----------------------------------------------------------------------------

class FakeTech:
	extends RefCounted
	var e := 0
	func era() -> int:
		return e

class FakeColony:
	extends RefCounted
	var tech = FakeTech.new()
	var buildings: Array = []

class FakePlayer:
	extends RefCounted
	var colony = FakeColony.new()

class FakeRel:
	extends RefCounted
	var calls := 0
	func pvp_hit(_pa: int, _pb: int, _now: int) -> bool:
		calls += 1
		return true

class FakeSim:
	extends RefCounted
	var relations = FakeRel.new()
	var players: Array = []
	func player(pid: int):
		return players[pid] if pid >= 0 and pid < players.size() else null

# --- Helpers -------------------------------------------------------------------------------------------------

static func _paint(w, ox: int, oy: int, r: int) -> void:
	for yy in range(-r, r + 1):
		for xx in range(-r, r + 1):
			w.set_tile(posmod(ox + xx, Defs.WORLD_W), oy + yy, Defs.Terrain.GRASS)

static func _arena():
	var w = World.new(77)
	_paint(w, BX, BY, 40)
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = AD.Lod.HOT
	return a

static func _put(a, kind: String, fac: int, tx: int, ty: int, sq: int = -1) -> int:
	return a.spawn(kind, fac, posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)

## Put row u at SUB (px, py) (keeps the spatial hash in step).
static func _place(a, u: int, px: int, py: int) -> void:
	a.x[u] = px
	a.y[u] = py
	a.spatial.move(u, px, py)

static func _json_roundtrip(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))

## The hp a fresh row w loses to one impact of a shell from kind k with (hit, dm, mult): damage_q, whole hp.
static func _expect_loss(a, k: int, w: int, hit: int, dm: int, mult: int) -> int:
	var row: Dictionary = AD.UNITS[k]
	var q: int = Army.damage_q(dm, hit, Army.CTR[int(row.cls) * AD.CLS_COUNT + a.cls[w]], a.arm[w] - int(row.pen), mult, a.hpmax[w])
	return q >> AD.FRAC_BITS

## One tick of a scene (army.gd tick runs shells_step at the start of the combat step).
static func _step(a) -> void:
	a.tick(null)

# --- Splash --------------------------------------------------------------------------------------------------

func test_splash_radius_max_targets_ascending_ids(t) -> void:
	var a = _arena()
	var gun := _put(a, "mortar", 0, BX - 20, BY)
	var k: int = a.kind[gun]
	var r: int = Army.K_SPLR[k]
	t.check(r == 15 * AD.SUB / 10, "mortar splash radius %d SUB" % r)
	var cx := BX * AD.SUB + AD.SUB / 2
	var cy := BY * AD.SUB + AD.SUB / 2
	var inside: Array = []
	for i in 11:     # 11 hostiles inside the radius: only the 8 lowest ids are hit
		var v := _put(a, "bandit_thug", 1, BX, BY)
		_place(a, v, cx + (i % 4) * 40 - 60, cy + (i / 4) * 40 - 40)
		inside.append(v)
	var far := _put(a, "bandit_thug", 1, BX, BY)
	_place(a, far, cx + r + 8, cy)              # just outside
	var mate := _put(a, "militia", 0, BX, BY)
	_place(a, mate, cx, cy)                     # friendly at the centre: never hit
	var hp0: PackedInt32Array = a.hp.duplicate()
	a.now = 100
	a.shell_push(gun, cx, cy, 130, 9000, 50 * AD.MILLI, 1000, 0)
	t.check(a.shells_n == 1, "one shell pending")
	a.now = 129
	a.shells_step()
	t.check(a.shells_n == 1 and a.hp == hp0, "the shell landed early")
	a.now = 130
	a.shells_step()
	t.check(a.shells_n == 0, "the shell did not land on its tick")
	var hit_n := 0
	for i in inside.size():
		var v: int = inside[i]
		var lost: int = hp0[v] - a.hp[v]
		if i < AD.SPLASH_MAX:
			hit_n += 1 if lost > 0 else 0
			var dx: int = a.x[v] - cx
			var dy: int = a.y[v] - cy
			var dm := 50 * AD.MILLI if dx * dx + dy * dy <= r * r / 4 else 50 * AD.MILLI / 2
			t.check(lost == _expect_loss(a, k, v, 9000, dm, 1000), "target %d lost %d" % [i, lost])
		else:
			t.check(lost == 0, "target %d past SPLASH_MAX was hit" % i)
	t.check(hit_n == AD.SPLASH_MAX, "hit %d targets, want %d" % [hit_n, AD.SPLASH_MAX])
	t.check(a.hp[far] == hp0[far], "a row outside the radius was hit")
	t.check(a.hp[mate] == hp0[mate], "a friendly row was hit")
	t.check(a.aware[inside[0]] == 130 + AD.AWARE_TICKS, "an impact does not alert its target")

func test_splash_half_damage_outside_half_radius(t) -> void:
	var a = _arena()
	var gun := _put(a, "artillery", 0, BX - 25, BY)
	var k: int = a.kind[gun]
	var r: int = Army.K_SPLR[k]
	var cx := BX * AD.SUB + AD.SUB / 2
	var cy := BY * AD.SUB + AD.SUB / 2
	var near := _put(a, "bandit_thug", 1, BX, BY)
	var edge := _put(a, "bandit_thug", 1, BX, BY)
	_place(a, near, cx + r / 4, cy)
	_place(a, edge, cx + r * 3 / 4, cy)
	var h0: int = a.hp[near]
	a.now = 10
	a.shell_push(gun, cx, cy, 10, 8000, 40 * AD.MILLI, 1000, 0)
	a.shells_step()
	var ln: int = h0 - a.hp[near]
	var le: int = h0 - a.hp[edge]
	t.check(ln == _expect_loss(a, k, near, 8000, 40 * AD.MILLI, 1000), "full-damage loss %d" % ln)
	t.check(le == _expect_loss(a, k, edge, 8000, 20 * AD.MILLI, 1000), "half-damage loss %d" % le)
	t.check(ln > le and le > 0, "near %d / edge %d" % [ln, le])

# --- Indirect fire / the arc -----------------------------------------------------------------------------------

func test_indirect_arc_lands_after_flight(t) -> void:
	var a = _arena()
	var gun := _put(a, "mortar", 0, BX, BY)
	var v := _put(a, "bandit_thug", 1, BX + 8, BY)
	var dx: int = a.x[v] - a.x[gun]
	var d2 := dx * dx
	var h0: int = a.hp[v]
	var am0: int = a.ammo[gun]
	t.check(am0 > 0, "the mortar row has no rounds")
	a.now = 200
	a.strike(gun, v, d2, false)
	var fl: int = Army.flight_ticks(d2)
	t.check(fl == 8 * 2 + 6, "flight %d ticks" % fl)
	t.check(a.shells_n == 1 and a.hp[v] == h0, "the shot hit at once (shells %d)" % a.shells_n)
	t.check(a.ready[gun] == 200 + a.cdmax[gun] and a.fired[gun] == 200, "cooldown not started")
	t.check(a.ammo[gun] == am0 - 1, "no round spent")
	t.check(a.shells[Army.SH_LAND] == 200 + fl, "land tick %d" % a.shells[Army.SH_LAND])
	a.now = 200 + fl - 1
	a.shells_step()
	t.check(a.hp[v] == h0, "landed before its flight time")
	a.now = 200 + fl
	a.shells_step()
	t.check(a.hp[v] < h0 and a.shells_n == 0, "did not land after its flight time")
	# a target that walks out of the impact point during the flight takes nothing
	var h1: int = a.hp[v]
	a.now = 400
	a.ready[gun] = 0
	a.strike(gun, v, d2, false)
	_place(a, v, a.x[v] + 5 * AD.SUB, a.y[v])
	a.now = 400 + fl
	a.shells_step()
	t.check(a.hp[v] == h1 and a.shells_n == 0, "a target that moved away was hit")

func test_indirect_pick_needs_a_spotter(t) -> void:
	var a = _arena()
	var gun := _put(a, "mortar", 0, BX, BY)
	var v := _put(a, "bandit_thug", 1, BX + 20, BY)     # in range (26), past sight (12)
	var mate := _put(a, "militia", 0, BX + 22, BY)
	t.check(a.indirect_pick(gun) == -1, "picked an unspotted target")
	a.target[v] = mate                                  # v strikes a friendly row: the side knows of it
	t.check(a.indirect_pick(gun) == v, "a known target past sight was not picked")
	a.target[v] = -1
	var near := _put(a, "bandit_thug", 1, BX + 6, BY)  # within sight
	t.check(a.indirect_pick(gun) == near, "the row in sight was not picked")

func test_fire_area_order(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(0)
	var gun := _put(a, "mortar", 0, BX, BY, sq)
	var v := _put(a, "bandit_thug", 1, BX + 10, BY)
	t.check(not a.fire_area_act(gun), "fired with no area order")
	a.set_order(sq, AD.Op.FIRE_AREA, BX + 10, BY)     # the squad's op must be FIRE_AREA (else the tile is dropped)
	a.now = 50
	t.check(a.fire_area_act(gun), "area fire in range not handled")
	t.check(a.shells_n == 1 and a.shells[Army.SH_FL] == 1, "no area shell pushed")
	t.check(a.fire_area_act(gun) and a.shells_n == 1, "fired again while reloading")
	var h0: int = a.hp[v]
	a.now = a.shells[Army.SH_LAND]
	a.shells_step()
	t.check(a.hp[v] < h0, "the area shell missed a row on the tile")
	a.fire_area(sq, BX + 60, BY)
	a.now = 1000
	t.check(not a.fire_area_act(gun), "fired out of range")
	a.fire_area(sq, -1, 0)
	t.check(a.fire_area_tx(sq) == -1 and a._fa.is_empty(), "clearing left state behind")

## Coordinator wiring: the army_order "fire_area" command walks the squad's mortar into range of the tile, shells it,
## and any other order ends the barrage.
func test_fire_area_command_end_to_end(t) -> void:
	const CA = preload("res://sim/army/commands_army.gd")
	var a = _arena()
	var sq: int = a.squads.create(0)
	var gun := _put(a, "mortar", 0, BX, BY, sq)
	var x0: int = a.x[gun]
	var am0: int = a.ammo[gun]
	t.check(am0 > 0, "the mortar row has no rounds")
	var e: String = a.apply_command(CA.army_order(0, [sq], "fire_area", BX + 32, BY))
	t.check(e == "", "fire_area refused: %s" % e)
	t.check(a.squads.op[sq] == AD.Op.FIRE_AREA and a.fire_area_tx(sq) == BX + 32, "the order did not set the tile")
	var fired := -1
	for i in 4000:
		_step(a)
		if a.ammo[gun] < am0:
			fired = i
			break
	t.check(fired >= 0, "the mortar never fired on its tile")
	t.check(a.x[gun] > x0, "the mortar did not walk into range")
	var tx := (BX + 32) * AD.SUB + AD.SUB / 2
	var dx: int = Defs.wrap_delta_sub(tx, a.x[gun])
	t.check(dx <= a.rng[gun], "fired from out of range (%d > %d)" % [dx, a.rng[gun]])
	t.check(dx >= a.rng[gun] - 2 * AD.SUB, "walked far past its range (%d)" % dx)
	e = a.apply_command(CA.army_order(1, [sq], "stop"))
	t.check(e == "" and a.fire_area_tx(sq) == -1 and a._fa.is_empty(), "stop did not end the barrage")
	t.check(a.apply_command(CA.army_order(2, [sq], "fire_area")) != "", "fire_area with no tile was accepted")

# --- Era gate ------------------------------------------------------------------------------------------------------

func test_pvp_era_gate(t) -> void:
	var a = _arena()
	var s = FakeSim.new()
	s.players = [FakePlayer.new(), FakePlayer.new()]
	s.players[0].colony.tech.e = 3
	s.players[1].colony.tech.e = 1
	a.sim = s
	a.now = 7
	var fa := AD.player_faction(0)
	t.check(a._pvp_lands(fa, 1, 0), "foot blocked by the era gate")
	t.check(a._pvp_lands(fa, 1, AD.F_RANGED | AD.F_SPLASH), "a cannon (no vehicle, direct) blocked")
	var c0: int = s.relations.calls
	t.check(not a._pvp_lands(fa, 1, AD.F_VEHICLE), "a vehicle hurt a colony 2 eras down")
	t.check(not a._pvp_lands(fa, 1, AD.F_INDIRECT | AD.F_SPLASH), "indirect fire hurt a colony 2 eras down")
	t.check(s.relations.calls == c0, "a gated blow still went to relations")
	t.check(a._pvp_struct_milli(fa, 1, 5000, AD.F_VEHICLE) == 0, "a vehicle hurt a building 2 eras down")
	t.check(a._pvp_struct_milli(fa, 1, 5000, 0) == 5000, "foot blocked on buildings")
	s.players[1].colony.tech.e = 2      # one era down: allowed (new tick, so the cache refreshes)
	a.now = 8
	t.check(a._pvp_lands(fa, 1, AD.F_VEHICLE), "a vehicle blocked 1 era down")
	s.players[1].colony.tech.e = 5      # the defender ahead: allowed
	a.now = 9
	t.check(a._pvp_lands(fa, 1, AD.F_INDIRECT), "indirect fire blocked against a colony ahead")
	a.sim = null
	t.check(not a._pvp_lands(fa, 1, 0), "no sim must mean no PvP")

# --- Quality / COLD ------------------------------------------------------------------------------------------------

func test_qual_math(t) -> void:
	t.check(Army.qual_hit(5000, 0) == 5000 and Army.qual_dmg(30000, 0) == 30000, "grade 0 changes nothing")
	t.check(Army.qual_hit(5000, 1) == mini(5000 + int(AD.QUAL_HIT[1]), AD.HIT_MAX), "grade 1 hit")
	t.check(Army.qual_hit(5000, 2) == mini(5000 + int(AD.QUAL_HIT[2]), AD.HIT_MAX), "grade 2 hit")
	t.check(Army.qual_hit(AD.HIT_MAX, 2) == AD.HIT_MAX, "quality broke the hit cap")
	t.check(Army.qual_dmg(30000, 1) == 30000 * (10000 + int(AD.QUAL_DMG[1])) / 10000, "grade 1 damage")
	t.check(Army.qual_dmg(30000, 2) == 33000, "grade 2 damage %d" % Army.qual_dmg(30000, 2))
	t.check(Army.qual_dmg(30000, 9) == Army.qual_dmg(30000, 2), "grade not clamped")
	var a = _arena()
	if not Army.FIELDS.has("qual"):
		t.check(a._qual_of(0) == 0, "no qual field must read grade 0")
		return
	# after L7: a grade-2 shooter does exactly the scaled damage of a grade-0 twin
	var u0 := _put(a, "militia", 0, BX, BY)
	var u2 := _put(a, "militia", 0, BX, BY + 4)
	var v0 := _put(a, "bandit_thug", 1, BX + 1, BY)
	var v2 := _put(a, "bandit_thug", 1, BX + 1, BY + 4)
	var qa: PackedInt32Array = a.get(&"qual")
	qa[u2] = 2
	a.set(&"qual", qa)
	a.now = 5
	var h: int = a.hp[v0]
	a.strike(u0, v0, AD.SUB * AD.SUB, false)
	a.strike(u2, v2, AD.SUB * AD.SUB, false)
	t.check(h - a.hp[v2] > h - a.hp[v0], "grade 2 did no more damage")

func test_cold_splash_term(t) -> void:
	var mortar := AD.kind_index("mortar")
	var cannon := AD.kind_index("cannon")
	var militia := AD.kind_index("militia")
	t.check(Army.cold_splash_dps(100, militia) == 100, "a non-splash row changed")
	t.check(Army.cold_splash_dps(100, mortar) == 250, "mortar (r 1.5: 4+ targets) %d" % Army.cold_splash_dps(100, mortar))
	t.check(Army.cold_splash_dps(100, cannon) == 200, "cannon (r 1.0: 3 targets) %d" % Army.cold_splash_dps(100, cannon))

# --- Save / hash ---------------------------------------------------------------------------------------------------

func test_shell_ring_save_roundtrip(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(0)
	var gun := _put(a, "mortar", 0, BX, BY, sq)
	var v := _put(a, "bandit_thug", 1, BX + 6, BY)
	a.now = 20
	a.shell_push(gun, a.x[v], a.y[v], 40, 7000, 30000, 900, 0)
	a.shell_push(gun, a.x[v], a.y[v], 35, 7000, 30000, 1000, 0)
	a.shell_push(gun, a.x[v] + 100, a.y[v], 40, 6000, 20000, 1000, 1)
	a.fire_area(sq, BX + 6, BY)
	var d := _json_roundtrip(a.to_dict())
	t.check(d.rows.has("shells") and d.rows.has("fire_area"), "shells / area fire not saved")
	var b = _arena()
	b.from_dict(d)
	t.check(b.shells_n == 3 and b._shell_seq == 3, "loaded %d shells (seq %d)" % [b.shells_n, b._shell_seq])
	t.check(b.canonical() == a.canonical(), "canonical differs after load")
	for tk in range(20, 45):
		a.now = tk
		b.now = tk
		a.shells_step()
		b.shells_step()
	t.check(a.shells_n == 0 and b.shells_n == 0, "shells left over")
	t.check(b.canonical() == a.canonical(), "canonical differs after the shells landed")
	t.check(a.hp[v] < a.hpmax[v], "no shell hit")

func test_ring_full_oldest_lands_at_once(t) -> void:
	var a = _arena()
	var gun := _put(a, "mortar", 0, BX, BY)
	var v := _put(a, "bandit_thug", 1, BX + 6, BY)
	a.now = 1
	for i in Army.SHELLS_MAX:
		a.shell_push(gun, a.x[v] + 40 * AD.SUB, a.y[v], 1000 + i, 5000, 50000, 1000, 0)   # all on empty ground
	t.check(a.shells_n == Army.SHELLS_MAX, "pool not full")
	var h0: int = a.hp[v]
	a.shells[0 * Army.SH_N + Army.SH_X] = a.x[v]       # the oldest now lands on v
	a.shell_push(gun, a.x[v] + 40 * AD.SUB, a.y[v], 5000, 5000, 50000, 1000, 0)
	t.check(a.shells_n == Army.SHELLS_MAX, "pool grew past SHELLS_MAX")
	t.check(a.hp[v] < h0, "the oldest shell did not land at once")
	t.check(a.shells[Army.SH_SEQ] == 1, "the oldest was not the one dropped (seq %d)" % a.shells[Army.SH_SEQ])
	t.check(a.shells.size() == Army.SHELLS_MAX * Army.SH_N, "pool size %d" % a.shells.size())

func test_old_save_loads_and_hash_unchanged(t) -> void:
	var a = _arena()
	_put(a, "militia", 0, BX, BY)
	_put(a, "bandit_thug", 1, BX + 3, BY)
	var d := _json_roundtrip(a.to_dict())
	t.check(not d.rows.has("shells") and not d.rows.has("fire_area"), "an army with no shells saved new keys")
	# the rows' hash is the pre-L6 layout exactly: n, then each live row's id and fields
	var want := PackedInt32Array()
	want.append(a.n)
	for u in a.n:
		if a.state[u] == AD.St.FREE:
			continue
		want.append(u)
		for i in Army.FIELDS_V020:     # (L7's vehicle fields hash only on rows that use them; none here)
			want.append(a.get(Army.FIELDS[i])[u])
	t.check(a.rows_canonical() == want, "the empty shell state changed the rows hash")
	# an old save (no keys) into an army that had shells: the pool empties, the hash matches the source
	var b = _arena()
	var g := _put(b, "mortar", 0, BX, BY)
	b.shell_push(g, b.x[g], b.y[g], 99, 1, 1, 1000, 0)
	b.fire_area(0, BX, BY)
	b.from_dict(d)
	t.check(b.shells_n == 0 and b._fa.is_empty() and b._shell_seq == 0, "old save left shell state behind")
	t.check(b.canonical() == a.canonical(), "old save canonical differs")

func test_modern_scene_two_runs_same_hash(t) -> void:
	var hs: Array = []
	var shots: Array = []
	for run in 2:
		var a = _arena()
		var sa: int = a.squads.create(0)
		for i in 3:
			_put(a, "mortar", 0, BX - 12 + i, BY - 2, sa)
		var sb: int = a.squads.create(0)
		_put(a, "artillery", 0, BX - 14, BY + 2, sb)
		_put(a, "cannon", 0, BX - 13, BY + 3, sb)
		for i in 4:
			_put(a, "grenadier", 0, BX - 8, BY - 2 + i, sb)
		var se: int = a.squads.create(1)
		for i in 12:
			_put(a, "bandit_thug" if i % 2 == 0 else "bandit_musket", 1, BX + 6 + i % 4, BY - 2 + i / 4, se)
		a.squads.stance[se] = AD.Stance.AGGRESSIVE
		a.set_order(se, AD.Op.ENGAGE, posmod(BX - 10, Defs.WORLD_W), BY)
		var seq_max := 0
		for i in 2000:
			_step(a)
			seq_max = maxi(seq_max, a._shell_seq)
			if a.live == 0:
				break
		hs.append(a.canonical())
		shots.append(seq_max)
	t.check(int(shots[0]) > 0, "no shell was fired in the modern scene")
	t.check(hs[0] == hs[1], "two runs of the modern scene differ")
