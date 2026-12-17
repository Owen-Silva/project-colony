extends RefCounted
## Navy/air N4 (navy-air plan): ships and planes fight. The SHIP / PLANE counter rows, the air rule (only F_AA rows
## hit a plane; splash skips planes unless the shell's row is F_AA), the shore rule (a ship hits a land target only
## within SHORE_RANGE: strike, strike_wall, fire_area_act), shore bombard (a destroyer's shell at a land target is
## area fire and hits the wall piece on its tile), the coastal gun (SHIP only), the AA gun (PLANE only), radar
## reach, the era gate for the new rows and guns, two identical runs giving the same hash, and save round trips.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const Defences = preload("res://sim/army/defences.gd")

const BX := 1000
const BY := 5000
const PF := AD.Faction.PLAYER       # player pid 0's faction
const BF := AD.Faction.BANDIT

# --- Fakes for the era gate (as test_army_combat_modern.gd) ---------------------------------------------------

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

# --- Helpers ---------------------------------------------------------------------------------------------------

static func _arena():
	var w = World.new(77)
	for yy in range(-40, 41):
		for xx in range(-40, 41):
			w.set_tile(posmod(BX + xx, Defs.WORLD_W), BY + yy, Defs.Terrain.GRASS)
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = AD.Lod.HOT
	return a

static func _put(a, kind: String, fac: int, tx: int, ty: int, sq: int = -1) -> int:
	return a.spawn(kind, fac, posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)

static func _d2(tiles: int) -> int:
	return tiles * AD.SUB * tiles * AD.SUB

static func _run(d, a, t0: int, t1: int) -> void:
	for now in range(t0, t1):
		a.now = now
		d.tick(now)

## A gun piece of kind k for pid 0 at (BX, BY) with `rounds` rounds.
static func _gun(a, k: int, rounds: int) -> Defences:
	var w = Walls.new()
	w.place(BX, BY, k, PF, 0)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	d.add_turret(BX, BY, 0, 0, false)
	d.set_turret_ammo(BX, BY, rounds)
	return d

## hp in milli-free form: whole hp then the fraction, so any blow shows.
static func _hp(a, v: int) -> int:
	return int(a.hp[v]) * 1000000 + int(a.hpf[v])

static func _json(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))

static func _sim(e0: int, e1: int) -> FakeSim:
	var s := FakeSim.new()
	s.players = [FakePlayer.new(), FakePlayer.new()]
	s.players[0].colony.tech.e = e0
	s.players[1].colony.tech.e = e1
	return s

# --- Counter rows ------------------------------------------------------------------------------------------------

func test_navy_counter_rows(t) -> void:
	var ship := AD.Cls.SHIP
	var plane := AD.Cls.PLANE
	t.check(AD.CLS_COUNT == 14, "14 classes")
	for d in AD.CLS_COUNT:
		var want := 70 if d == AD.Cls.ARMOR else (60 if d == plane else 100)
		t.check(AD.counter(ship, d) == want, "SHIP vs %s = %d, want %d" % [AD.CLS_NAMES[d], AD.counter(ship, d), want])
	t.check(AD.counter(plane, plane) == 100 and AD.counter(plane, ship) == 100 and AD.counter(plane, AD.Cls.ARMOR) == 85,
		"PLANE row: 100 vs planes and ships, 85 vs armour")
	t.check(AD.counter(AD.Cls.FIXED, ship) == 100 and AD.counter(AD.Cls.FIXED, plane) == 100, "emplacements 100 vs SHIP / PLANE")
	t.check(AD.counter(AD.Cls.ARTY, ship) == 130 and AD.counter(AD.Cls.RIFLE, plane) == 90, "arty 130 vs ships, rifles 90 vs planes")
	var a = _arena()
	t.check(a.CTR.size() == AD.CLS_COUNT * AD.CLS_COUNT and a.CTR[ship * AD.CLS_COUNT + AD.Cls.ARMOR] == 70,
		"the flattened table carries the SHIP row")

# --- Engage rules ---------------------------------------------------------------------------------------------------

func test_navy_engage_rules(t) -> void:
	t.check(Army.can_aim(0, 0) and not Army.can_aim(0, AD.F_AIRBORNE) and Army.can_aim(AD.F_AA, AD.F_AIRBORNE), "can_aim")
	var a = _arena()
	var rif := _put(a, "rifleman", PF, BX, BY)
	var thug := _put(a, "bandit_thug", BF, BX + 2, BY)
	var fig := _put(a, "fighter", BF, BX + 3, BY)
	var sc := _put(a, "scout_plane", PF, BX + 4, BY)
	var pb := _put(a, "patrol_boat", PF, BX + 5, BY)
	var de := _put(a, "destroyer", PF, BX + 6, BY)
	var bo := _put(a, "bomber", PF, BX + 7, BY)
	t.check(a.engage_ok(rif, thug, _d2(30)), "land vs land: always")
	t.check(not a.engage_ok(rif, fig, _d2(2)), "a rifle hit a plane")
	t.check(not a.engage_ok(sc, fig, _d2(2)) and not a.engage_ok(bo, fig, _d2(2)), "a scout / bomber hit a plane")
	t.check(a.engage_ok(fig, sc, _d2(2)) and a.engage_ok(de, fig, _d2(30)), "fighter / destroyer vs plane")
	t.check(a.engage_ok(fig, thug, _d2(2)) and a.engage_ok(thug, pb, _d2(1)), "planes hit land; land hits ships")
	t.check(a.engage_ok(pb, thug, _d2(16)) and not a.engage_ok(pb, thug, _d2(17)), "shore rule edge at 16 tiles")
	t.check(a.engage_ok(pb, de, _d2(40)), "ship vs ship: no shore cap")
	t.check(Army.SHORE_RANGE == 16 * AD.SUB, "SHORE_RANGE is 16 tiles")

func test_navy_strike_gates(t) -> void:
	var a = _arena()
	a.now = 10
	var pb := _put(a, "patrol_boat", PF, BX, BY)
	var far := _put(a, "bandit_thug", BF, BX + 20, BY)
	var near := _put(a, "bandit_thug", BF, BX + 10, BY + 5)
	var h0 := _hp(a, far)
	a.strike(pb, far, _d2(20), false)
	t.check(_hp(a, far) == h0 and a.ready[pb] > 10 and a.fired[pb] == 10, "past the shore: no damage, cooldown spent")
	h0 = _hp(a, near)
	a.ready[pb] = 0
	a.strike(pb, near, _d2(10), false)
	t.check(_hp(a, near) < h0, "inside the shore range the boat hits")
	var rif := _put(a, "rifleman", PF, BX, BY + 10)
	var fig := _put(a, "fighter", BF, BX + 3, BY + 10)
	h0 = _hp(a, fig)
	a.strike(rif, fig, _d2(3), false)
	t.check(_hp(a, fig) == h0, "a rifle's blow hurt a plane")
	var fig2 := _put(a, "fighter", PF, BX + 6, BY + 10)
	a.strike(fig2, fig, _d2(3), false)
	t.check(_hp(a, fig) < h0, "a fighter missed a plane")

## Splash: a shell from a row with no F_AA skips planes on its tile; a destroyer's (F_AA) does not.
func test_navy_splash_skips_planes(t) -> void:
	var a = _arena()
	a.now = 5
	var bo := _put(a, "bomber", BF, BX, BY)
	var fig := _put(a, "fighter", PF, BX + 8, BY)
	var mil := _put(a, "militia", PF, BX + 8, BY)
	var hf := _hp(a, fig)
	var hm := _hp(a, mil)
	a.shell_push(bo, a.x[fig], a.y[fig], 6, 9000, 60000, 1000, 0)
	a.now = 6
	a.shells_step()
	t.check(_hp(a, fig) == hf and _hp(a, mil) < hm, "bomber shell: plane untouched, soldier hit")
	var de := _put(a, "destroyer", BF, BX - 8, BY)
	a.shell_push(de, a.x[fig], a.y[fig], 7, 9000, 60000, 1000, 0)
	a.now = 7
	a.shells_step()
	t.check(_hp(a, fig) < hf, "destroyer (AA) shell skipped the plane")

# --- Shore bombard ----------------------------------------------------------------------------------------------

func test_navy_shore_bombard(t) -> void:
	var a = _arena()
	a.now = 10
	var de := _put(a, "destroyer", BF, BX - 10, BY)
	var mil := _put(a, "militia", PF, BX, BY)
	a.strike(de, mil, _d2(10), false)
	t.check(a.shells_n == 1 and a.shells[Army.SH_FL] == 1, "a shell at a land target is area fire")
	var pb := _put(a, "patrol_boat", PF, BX - 10, BY + 8)
	a.ready[de] = 0
	a.strike(de, pb, _d2(8), false)
	t.check(a.shells_n == 2 and a.shells[Army.SH_N + Army.SH_FL] == 0, "a shell at a ship is plain splash")
	var far := _put(a, "militia", PF, BX + 10, BY)
	a.ready[de] = 0
	a.strike(de, far, _d2(20), false)
	t.check(a.shells_n == 2, "a destroyer shelled land 20 tiles off (shore cap 16)")
	# the area shell hits the wall piece on its tile
	var w = Walls.new()
	w.place(BX, BY, 0, PF, 0)
	a.los.walls = w
	var wh: int = w.hp_at(BX, BY)
	a.now = a.shells[Army.SH_LAND]
	a.shells_step()
	t.check(w.hp_at(BX, BY) < wh, "shore bombard left the wall piece on its tile whole")
	# strike_wall: a ship reaches a piece only within the shore range
	var wh2: int = w.hp_at(BX, BY)
	var pb2 := _put(a, "patrol_boat", BF, BX - 20, BY + 2)
	a.strike_wall(pb2, BX, BY)
	t.check(w.hp_at(BX, BY) == wh2 and a.fired[pb2] == a.now, "a boat 20 tiles off hit a wall")
	var pb3 := _put(a, "patrol_boat", BF, BX - 6, BY + 2)
	a.strike_wall(pb3, BX, BY)
	t.check(w.hp_at(BX, BY) < wh2, "a boat 6 tiles off missed the wall")

func test_navy_fire_area_shore_cap(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(0)
	var de := _put(a, "destroyer", PF, BX, BY, sq)
	a.set_order(sq, AD.Op.FIRE_AREA, BX + 12, BY)
	a.now = 50
	t.check(a.fire_area_act(de), "destroyer did not shell a tile 12 tiles off")
	t.check(a.shells_n == 1 and a.shells[Army.SH_FL] == 1, "no area shell")
	a.set_order(sq, AD.Op.FIRE_AREA, BX + 24, BY)
	a.now = 500
	t.check(not a.fire_area_act(de) and a.shells_n == 1, "destroyer shelled 24 tiles inland (rng 36, shore cap 16)")
	var sq2: int = a.squads.create(0)
	var pb := _put(a, "patrol_boat", PF, BX, BY + 4, sq2)
	a.set_order(sq2, AD.Op.FIRE_AREA, BX + 5, BY + 4)
	t.check(not a.fire_area_act(pb), "a patrol boat (no shore fire) took an area order")

# --- Defence guns ---------------------------------------------------------------------------------------------

func test_navy_coastal_gun(t) -> void:
	var a = _arena()
	var d := _gun(a, Walls.COASTAL_GUN, 30)
	t.check(Walls.is_gun(Walls.COASTAL_GUN) and Walls.is_gun(Walls.AA_GUN) and not Walls.is_gun(Walls.RADAR), "gun kinds")
	t.check(d.gun_of_kind(Walls.COASTAL_GUN) == Defences.GUN_COASTAL and d.gun_cap(BX, BY) == 30, "coastal cap 30")
	var thug := _put(a, "bandit_thug", BF, BX + 3, BY)
	var fig := _put(a, "fighter", BF, BX + 4, BY)
	_run(d, a, 0, 300)
	t.check(a.hp[thug] == a.hpmax[thug] and a.hp[fig] == a.hpmax[fig] and d.turret_ammo(BX, BY) == 30,
		"the coastal gun fired at a soldier or a plane")
	var pb := _put(a, "patrol_boat", BF, BX + 10, BY)
	_run(d, a, 300, 600)
	t.check(a.hp[pb] < a.hpmax[pb] and d.turret_ammo(BX, BY) < 30, "the coastal gun missed a boat 10 tiles off")

func test_navy_radar_reach(t) -> void:
	var a = _arena()
	var d := _gun(a, Walls.COASTAL_GUN, 30)
	var pb := _put(a, "patrol_boat", BF, BX + 20, BY)
	_run(d, a, 0, 300)
	t.check(a.hp[pb] == a.hpmax[pb], "no radar: the coastal gun reached 20 tiles (blind reach 14)")
	d.walls.place(BX + 30, BY, Walls.RADAR, PF, 0)
	t.check(not d.radar_near(BY * Defs.WORLD_W + BX, 0), "a radar 30 tiles off counted")
	d.walls.place(BX - 3, BY, Walls.RADAR, AD.player_faction(1), 1)
	t.check(not d.radar_near(BY * Defs.WORLD_W + BX, 0), "another player's radar counted")
	d.walls.place(BX + 3, BY + 3, Walls.RADAR, PF, 0)
	t.check(d.radar_near(BY * Defs.WORLD_W + BX, 0), "own radar 4 tiles off not seen")
	_run(d, a, 300, 600)
	t.check(a.hp[pb] < a.hpmax[pb], "with radar the coastal gun missed a boat 20 tiles off")

func test_navy_aa_gun(t) -> void:
	var a = _arena()
	var d := _gun(a, Walls.AA_GUN, 300)
	t.check(d.gun_of_kind(Walls.AA_GUN) == Defences.GUN_AA and d.gun_cap(BX, BY) == 300, "aa cap 300")
	var thug := _put(a, "bandit_thug", BF, BX + 2, BY)
	var pb := _put(a, "patrol_boat", BF, BX + 4, BY)
	_run(d, a, 0, 200)
	t.check(a.hp[thug] == a.hpmax[thug] and a.hp[pb] == a.hpmax[pb] and d.turret_ammo(BX, BY) == 300,
		"the AA gun fired at a soldier or a ship")
	var fig := _put(a, "fighter", BF, BX + 5, BY)
	_run(d, a, 200, 400)
	t.check(a.hp[fig] < a.hpmax[fig] and d.turret_ammo(BX, BY) < 300, "the AA gun missed a fighter 5 tiles off")
	# an old gun never aims at a plane
	var a2 = _arena()
	var d2 := _gun(a2, Walls.TURRET, 10)
	var f2 := _put(a2, "fighter", BF, BX + 3, BY)
	_run(d2, a2, 0, 200)
	t.check(a2.hp[f2] == a2.hpmax[f2] and d2.turret_ammo(BX, BY) == 10, "a gun turret shot a plane")

# --- Era gate ---------------------------------------------------------------------------------------------------

func test_navy_era_gate(t) -> void:
	var a = _arena()
	var s := _sim(3, 1)
	a.sim = s
	a.now = 7
	var fa := AD.player_faction(0)
	var de := _put(a, "destroyer", fa, BX, BY)
	t.check(not a._pvp_lands(fa, 1, AD.F_SHORE_FIRE) and not a._pvp_lands(fa, 1, AD.F_ASM_BOMB), "shore / bomb rows ungated")
	t.check(not a._pvp_lands(fa, 1, a.flags[de]), "a destroyer hurt a colony 2 eras down")
	t.check(a._pvp_struct_milli(fa, 1, 5000, AD.F_SHORE_FIRE) == 0, "shore fire hurt a building 2 eras down")
	s.players[1].colony.tech.e = 2
	a.now = 8
	t.check(a._pvp_lands(fa, 1, AD.F_SHORE_FIRE), "shore fire blocked 1 era down")
	# defence guns: the AA gun of pid 0 vs a pid 1 plane
	var b = _arena()
	var sb := _sim(3, 1)
	b.sim = sb
	b.now = 20
	var d := _gun(b, Walls.AA_GUN, 300)
	var fig := _put(b, "fighter", AD.player_faction(1), BX + 3, BY)
	var h0 := _hp(b, fig)
	d._shoot(0, fig, 20, Defences.GUN_AA)
	t.check(_hp(b, fig) == h0, "the AA gun hit a plane 2 eras down")
	sb.players[1].colony.tech.e = 2
	b.now = 21
	d._shoot(0, fig, 21, Defences.GUN_AA)
	t.check(_hp(b, fig) < h0, "the AA gun blocked 1 era down")
	# old guns keep their old rule (no era gate)
	sb.players[1].colony.tech.e = 0
	b.now = 22
	var h1 := _hp(b, fig)
	d._shoot(0, fig, 22, Defences.GUN_TURRET)
	t.check(_hp(b, fig) < h1, "the era gate reached an old gun")

# --- Determinism and saves ------------------------------------------------------------------------------------

static func _scenario() -> PackedInt32Array:
	var a = _arena()
	var w = Walls.new()
	w.place(BX, BY, Walls.COASTAL_GUN, PF, 0)
	w.place(BX, BY + 2, Walls.AA_GUN, PF, 0)
	w.place(BX - 2, BY + 1, Walls.RADAR, PF, 0)
	w.place(BX + 1, BY - 3, Walls.TURRET, PF, 0)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	d.add_turret(BX, BY, 0, 0, true)
	d.add_turret(BX, BY + 2, 0, 0, true)
	d.add_turret(BX + 1, BY - 3, 0, 0, true)
	a.los.walls = w
	var de := _put(a, "destroyer", BF, BX + 14, BY)
	_put(a, "patrol_boat", BF, BX + 18, BY + 4)
	_put(a, "fighter", BF, BX + 6, BY + 2)
	_put(a, "bomber", BF, BX + 7, BY + 3)
	var mil := _put(a, "militia", PF, BX, BY + 1)
	for now in 300:
		a.now = now
		d.tick(now)
		a.shells_step()
		if now % 40 == 0 and a.is_live(mil):
			var dx: int = Defs.wrap_delta_sub(a.x[mil], a.x[de])
			var dy: int = a.y[mil] - a.y[de]
			a.ready[de] = 0
			a.strike(de, mil, dx * dx + dy * dy, false)
	var out := d.canonical()
	out.append_array(w.canonical())
	out.append_array(a.canonical())
	return out

func test_navy_two_runs_same_hash(t) -> void:
	var h1 := _scenario()
	var h2 := _scenario()
	t.check(h1.size() > 20 and h1 == h2, "two runs, same canonical (%d ints)" % h1.size())

func test_navy_save_round_trip(t) -> void:
	var a = _arena()
	var w = Walls.new()
	w.place(BX, BY, Walls.COASTAL_GUN, PF, 0)
	w.place(BX + 3, BY, Walls.AA_GUN, PF, 0)
	w.place(BX + 6, BY, Walls.RADAR, PF, 0)
	var d := Defences.new()
	d.set_walls(w)
	d.set_army(a)
	d.add_turret(BX, BY, 0, 0, true)
	d.add_turret(BX + 3, BY, 0, 0, true)
	var w2 = Walls.from_dict(_json(w.to_dict()))
	t.check(w2.canonical() == w.canonical() and w2.kind_at(BX + 6, BY) == Walls.RADAR and w2.kind_at(BX, BY) == Walls.COASTAL_GUN,
		"walls round trip keeps the navy pieces")
	var e := Defences.new()
	e.load_dict(_json(d.to_dict()))
	e.set_walls(w2)
	t.check(e.canonical() == d.canonical() and e.turret_ammo(BX, BY) == 30 and e.turret_ammo(BX + 3, BY) == 300,
		"defences round trip keeps the navy guns")
	t.check(e.radar_near(BY * Defs.WORLD_W + BX, 0), "radar seen after load (derived, never saved)")
	var de := _put(a, "destroyer", BF, BX - 10, BY)
	var mil := _put(a, "militia", PF, BX, BY + 1)
	_put(a, "fighter", BF, BX - 4, BY)
	a.now = 3
	a.strike(de, mil, _d2(10), false)
	var ad := _json(a.to_dict())
	var b = _arena()
	b.from_dict(ad)
	t.check(b.canonical() == a.canonical() and b.shells_n == 1 and b.shells[Army.SH_FL] == 1, "army round trip keeps the shore shell")

# --- Art: aa_gun / coastal_gun / radar_post sprites (game/art/recipes/army_walls.gd) ----------------------------

const WArt = preload("res://game/art/recipes/army_walls.gd")

static func _key_px(im: Image) -> Array:   # [on-ramp count, off-ramp count]
	var on := 0
	var off := 0
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a < 0.5 or c.r8 != 255 or c.g8 != 0:
				continue
			if c.b8 in [200, 210, 220, 230]: on += 1
			else: off += 1
	return [on, off]

static func _xor(a: Image, b: Image) -> int:
	var n := 0
	for y in a.get_height():
		for x in a.get_width():
			if (a.get_pixel(x, y).a > 0.5) != (b.get_pixel(x, y).a > 0.5): n += 1
	return n

func test_navy_defence_art(t) -> void:
	t.check(WArt.NAVY_DEFENCE_KINDS == ["aa_gun", "coastal_gun", "radar_post"], "NAVY_DEFENCE_KINDS ids")
	t.check(WArt.DEFENCE_KINDS == ["bunker", "mg_nest", "at_gun", "landmine"], "DEFENCE_KINDS untouched")
	var navy: Array = []
	for kind: String in WArt.NAVY_DEFENCE_KINDS:
		var s0 := WArt.defence(kind, 0)
		var s1 := WArt.defence(kind, 1)
		for e: Array in [[s0, "%s s0" % kind], [s1, "%s s1" % kind]]:
			var im: Image = e[0]
			t.check(im.get_size() == WArt.WALL_SIZE, "%s is WALL_SIZE" % e[1])
			t.check(im.get_used_rect().size.x >= 12, "%s is not empty" % e[1])
			var k := _key_px(im)
			t.check(k[1] == 0, "%s: no pixel off the KEY ramp (%d)" % [e[1], k[1]])
			t.check(k[0] >= 2, "%s: carries team KEY pixels (%d)" % [e[1], k[0]])
		t.check(s0.get_data() != s1.get_data(), "%s: damaged stage differs from intact" % kind)
		t.check(WArt.defence(kind, 0).get_data() == s0.get_data(), "%s: same pixels every bake" % kind)
		navy.append([kind, s0]); navy.append([kind, s1])
	var others: Array = []
	for kind: String in WArt.DEFENCE_KINDS:
		for st in 2:
			others.append([kind, WArt.defence(kind, st)])
	var lo := 1 << 30
	for i in navy.size():
		for j in range(i + 1, navy.size()):
			if navy[i][0] == navy[j][0]: continue
			var n := _xor(navy[i][1], navy[j][1])
			lo = mini(lo, n)
			t.check(n >= 40, "%s vs %s silhouettes differ by %d px (>= 40)" % [navy[i][0], navy[j][0], n])
		for o: Array in others:
			var n := _xor(navy[i][1], o[1])
			lo = mini(lo, n)
			t.check(n >= 40, "%s vs %s silhouettes differ by %d px (>= 40)" % [navy[i][0], o[0], n])
	print("    navy defence art: min silhouette XOR %d px" % lo)
