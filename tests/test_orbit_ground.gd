extends RefCounted
## Fights in orbit, lane O4 (orbit-plan 4.3 / 4.4): what the ground does about ships overhead, and what a ship does to
## the ground. The sky launcher (needs a radar post and rounds, one shot in 10 s, never aims at anything on the map),
## the AA guns' part in a fall from orbit, and a shell from a ship: soldiers yes, houses and walls never, never a
## player two eras behind, never anybody who is out of the game.
## New names are looked up by text, so this file also loads on a tree without them (its tests fail there, one by one).

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const Defences = preload("res://sim/army/defences.gd")
const Sim = preload("res://sim/sim.gd")
const Contract = preload("res://ui/contract.gd")
const WallInspector = preload("res://ui/wall_inspector.gd")

const BX := 1000
const BY := 5000
const PF := AD.Faction.PLAYER       # player pid 0's faction
const BF := AD.Faction.BANDIT
const LAUNCHER := "sky_launcher"
const CAP := 20                     # rounds a full launcher holds
const CD := 300                     # ticks between two shots (10 s)

# --- Fakes -----------------------------------------------------------------------------------------------------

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
	var lands := true
	func pvp_hit(_pa: int, _pb: int, _now: int) -> bool:
		return lands

class FakeSim:
	extends RefCounted
	var relations = FakeRel.new()
	var players: Array = []
	var tick := 0                   # army.gd stamps a gun turret's supply with it when it is placed
	var gone: Array = []            # pids out of the game
	func player(pid: int):
		return players[pid] if pid >= 0 and pid < players.size() else null
	func online(pid: int) -> bool:
		return not gone.has(pid)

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

static func _put(a, kind: String, fac: int, tx: int, ty: int) -> int:
	return a.spawn(kind, fac, posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, -1)

## Health left in 1/1024 milli-hp (hpf = the damage below one milli-hp).
static func _hp(a, v: int) -> int:
	return (int(a.hp[v]) << AD.FRAC_BITS) - int(a.hpf[v])

static func _json(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))

static func _kind() -> int:
	return Walls.kind_id(LAUNCHER)

static func _const(id: String) -> int:
	return int((Defences as Script).get_script_constant_map().get(id, -1))

## Defences over an empty wall layer (no supply: rounds live in t_ammo).
static func _defences(a) -> Defences:
	var d := Defences.new()
	d.set_walls(Walls.new())
	d.set_army(a)
	return d

## A piece of kind k for pid with its gun and `rounds` rounds (-1 = full). False: the tree has no such piece.
static func _piece(d: Defences, k: int, tx: int, ty: int, pid: int = 0, rounds: int = -1) -> bool:
	if k < 0 or d.walls.place(tx, ty, k, AD.player_faction(pid), pid) != "":
		return false
	if Walls.is_gun(k):
		if d.add_turret(tx, ty, pid, 0, rounds < 0) != "":
			return false
		if rounds >= 0:
			d.set_turret_ammo(tx, ty, rounds)
	return true

static func _shots(d, pid: int, now: int) -> int:
	return int(d.call("sky_shots", pid, now)) if d.has_method("sky_shots") else -1

static func _fall(d, pid: int, x: int, y: int, now: int) -> int:
	return int(d.call("fall_guns", pid, x, y, now)) if d.has_method("fall_guns") else -1

## A shell of player pid's ship on tile (tx, ty), due on tick `land`; a.now is set to it and the shell lands.
static func _boom(a, pid: int, tx: int, ty: int, land: int, go: bool = true, dm: int = 45 * AD.MILLI, foe: int = -1) -> void:
	if a.has_method("shell_from_above"):
		a.call("shell_from_above", AD.player_faction(pid), posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2,
			ty * AD.SUB + AD.SUB / 2, land, dm, foe)
	if go:
		a.now = land
		a.shells_step()

## Players 0 and 1 at war on top of the usual enemies, with their eras; both in the game. `third`: 0 fights player 2 too.
static func _war(a, e0: int = 2, e1: int = 2, third: bool = false) -> FakeSim:
	var n: int = AD.FACTION_MAX
	var f1: int = AD.player_faction(1)
	var f2: int = AD.player_faction(2) if third else f1
	var hos := PackedByteArray()
	hos.resize(n * n)
	var hosm := PackedInt32Array()
	hosm.resize(n)
	for i in n:
		for j in n:
			if i != j and (AD.hostile(i, j) or (i == PF and (j == f1 or j == f2)) or ((i == f1 or i == f2) and j == PF)):
				hos[i * n + j] = 1
				hosm[i] |= 1 << j
	a.set_hostility(hos, hosm)
	var s := FakeSim.new()
	s.players = [FakePlayer.new(), FakePlayer.new(), FakePlayer.new()]
	s.players[0].colony.tech.e = e0
	s.players[1].colony.tech.e = e1
	s.players[2].colony.tech.e = e1
	a.sim = s
	return s

## A short fingerprint of a state, printed so that a Windows and a Linux run can be compared.
static func _mark(id: String, v) -> void:
	print("  [ORBIT4 HASH %s %s]" % [id, str(v).sha256_text().left(16)])

# --- The piece -------------------------------------------------------------------------------------------------

func test_orbit_ground_piece(t) -> void:
	var k := _kind()
	t.check(k == 13, "the sky launcher is wall kind 13, at the end of the list (got %d)" % k)
	t.check(Walls.kind_id("radar_post") == 12 and Walls.kind_id("coastal_gun") == 11 and Walls.kind_id("concrete_wall") == 6,
		"the older kinds keep their numbers")
	if k < 0:
		return
	t.check(Walls.is_gun(k) and not Walls.is_gun(Walls.RADAR), "the launcher is a gun, the radar post is not")
	var c := Walls.cost(LAUNCHER)
	t.check(int(c[Defs.Res.PARTS]) == 30 and int(c[Defs.Res.STEEL]) == 40 and int(c[Defs.Res.ELECTRONICS]) == 10,
		"cost: 30 parts, 40 steel, 10 electronics")
	var w = Walls.new()
	t.check(w.place(BX, BY, k, PF, 0) == "" and w.hpmax_at(BX, BY) == 900 * AD.MILLI, "900 hp")
	t.check(not w.blocks_los(BX, BY), "it does not hide what is behind it")
	var g := _const("GUN_SKY")
	t.check(g == 5 and _const("GUN_COUNT") == 6 and Defences.gun_of_kind(k) == g, "gun kind 5 of 6")
	t.check(int(Defences.G_CD[g]) == CD and int(Defences.G_CAP[g]) == CAP, "a shot in 10 s, 20 rounds")
	t.check(int(Defences.GUN_CLS[g]) == 0, "it can aim at no class at all")
	t.check(Defences.AMMO_GOOD.size() == 6 and Defences.gun_takes(g, "shells") and not Defences.gun_takes(g, "cartridges"),
		"it loads shells")

func test_orbit_ground_restock(t) -> void:
	var d := _defences(_arena())
	t.check(_piece(d, _kind(), BX, BY, 0, 0), "launcher placed")
	if d.t_key.is_empty():
		return
	var key: int = d.t_key[0]
	t.check(d.job_find_v021(0) == key, "an empty launcher asks for rounds")
	t.check(d.job_want_v021(key, 5) == ["shells", CAP], "it asks for 20 shells: %s" % str(d.job_want_v021(key, 5)))
	d.set_turret_ammo(BX, BY, CAP)
	t.check(d.job_find_v021(0) == -1, "a full one asks for nothing")

# --- Shots at ships overhead -------------------------------------------------------------------------------------

func test_orbit_ground_needs_radar(t) -> void:
	var d := _defences(_arena())
	var k := _kind()
	t.check(_piece(d, k, BX, BY), "launcher placed")
	t.check(_shots(d, 0, 10) == 0, "no radar post: no shot (%d)" % _shots(d, 0, 10))
	_piece(d, Walls.RADAR, BX + 2, BY, 1)
	t.check(_shots(d, 0, 10) == 0, "another player's radar post does not help")
	_piece(d, Walls.RADAR, BX + Defences.RADAR_RADIUS + 1, BY, 0)
	t.check(_shots(d, 0, 10) == 0, "a radar post too far off does not help")
	t.check(d.turret_ammo(BX, BY) == CAP, "no shot, no round spent")
	_piece(d, Walls.RADAR, BX + Defences.RADAR_RADIUS, BY, 0)
	t.check(_shots(d, 0, 10) == 1, "a radar post close by: one shot")

func test_orbit_ground_rounds_and_reload(t) -> void:
	var d := _defences(_arena())
	var k := _kind()
	_piece(d, Walls.RADAR, BX, BY + 2)
	t.check(_piece(d, k, BX, BY, 0, 2), "launcher placed")
	t.check(_shots(d, 0, 100) == 1 and d.turret_ammo(BX, BY) == 1, "one shot, one round")
	t.check(_shots(d, 0, 100) == 0 and _shots(d, 0, 100 + CD - 1) == 0, "it reloads for 10 s")
	t.check(d.turret_ammo(BX, BY) == 1, "nothing spent while it reloads")
	t.check(_shots(d, 0, 100 + CD) == 1 and d.turret_ammo(BX, BY) == 0, "ready again after 10 s")
	t.check(_shots(d, 0, 100 + 2 * CD) == 0 and _shots(d, 0, 100 + 9 * CD) == 0, "out of rounds: no shot")
	d.set_turret_ammo(BX, BY, 1)
	t.check(_shots(d, 0, 100 + 9 * CD) == 1, "loaded again: it fires")

func test_orbit_ground_counts_own_launchers(t) -> void:
	var d := _defences(_arena())
	var k := _kind()
	_piece(d, Walls.RADAR, BX, BY + 2)
	_piece(d, Walls.RADAR, BX + 1, BY + 2, 1)
	for i in 3:
		t.check(_piece(d, k, BX + i, BY), "launcher %d placed" % i)
	_piece(d, k, BX + 5, BY, 1)
	_piece(d, Walls.AA_GUN, BX + 6, BY)
	_piece(d, Walls.COASTAL_GUN, BX + 7, BY)
	t.check(_shots(d, 0, 50) == 3, "three own launchers: three shots")
	t.check(d.turret_ammo(BX + 5, BY) == CAP, "the other player's launcher stayed quiet")
	t.check(d.turret_ammo(BX + 6, BY) == 300 and d.turret_ammo(BX + 7, BY) == 30, "no other gun shoots at the sky")
	t.check(_shots(d, 1, 50) == 1 and _shots(d, 2, 50) == 0, "player 1 has one, player 2 none")
	d.walls.damage(BX + 1, BY, 1 << 30)
	t.check(_shots(d, 0, 50 + CD) == 2, "a launcher that was destroyed does not shoot")
	t.check(_shots(Defences.new(), 0, 50) == 0, "no walls at all: no shot")

func test_orbit_ground_never_aims_at_the_map(t) -> void:
	var a = _arena()
	var d := _defences(a)
	_piece(d, Walls.RADAR, BX, BY + 2)
	t.check(_piece(d, _kind(), BX, BY), "launcher placed")
	if d.t_key.is_empty():
		return
	var foes := [_put(a, "bandit_thug", BF, BX + 1, BY), _put(a, "fighter", BF, BX + 2, BY), _put(a, "destroyer", BF, BX + 3, BY)]
	var h0 := []
	for v in foes:
		h0.append(_hp(a, v))
	for now in range(0, 2 * CD):
		a.now = now
		d.tick(now)
	t.check(d.t_tgt[0] == -1 and d.turret_ammo(BX, BY) == CAP, "it took a target on the map or spent a round")
	for i in foes.size():
		t.check(_hp(a, foes[i]) == int(h0[i]), "it hurt unit %d on the map" % i)
	t.check(_shots(d, 0, 2 * CD) == 1, "and it is still ready for a ship")

func test_orbit_ground_save_and_hash(t) -> void:
	var a = _arena()
	var d := _defences(a)
	_piece(d, Walls.RADAR, BX, BY + 2)
	t.check(_piece(d, _kind(), BX, BY), "launcher placed")
	_shots(d, 0, 100)
	var b = Defences.from_dict(_json(d.to_dict()))
	var w = Walls.from_dict(_json(d.walls.to_dict()))
	b.set_walls(w)
	b.set_army(a)
	t.check(w.kind_at(BX, BY) == _kind() and w.canonical() == d.walls.canonical(), "the piece comes back from a save")
	t.check(b.canonical() == d.canonical() and b.turret_ammo(BX, BY) == CAP - 1, "gun, rounds and hash come back from a save")
	t.check(_shots(b, 0, 100 + CD - 1) == 0 and _shots(b, 0, 100 + CD) == 1, "the reload time comes back from a save")
	_mark("guns", b.canonical())

## A gun whose piece is gone, or is somebody else's now, is silent before the next tick has tidied it away.
func test_orbit_ground_knocked_down(t) -> void:
	for k in [_kind(), Walls.AA_GUN]:
		var sky: bool = k != Walls.AA_GUN
		var d := _defences(_arena())
		_piece(d, Walls.RADAR, BX, BY + 2)
		t.check(_piece(d, k, BX, BY), "gun placed")
		var ask := func(now: int) -> int: return _shots(d, 0, now) if sky else _fall(d, 0, BX, BY, now)
		t.check(ask.call(50) == 1, "%s: it shoots while it stands" % ["AA gun", "launcher"][int(sky)])
		d.walls.damage(BX, BY, 1 << 30)
		t.check(d.walls.kind_at(BX, BY) < 0 and d.has_turret(BX, BY), "knocked down, not tidied away yet")
		t.check(ask.call(50 + CD) == 0, "%s: knocked down, it does not shoot" % ["AA gun", "launcher"][int(sky)])
		t.check(k >= 0 and d.walls.place(BX, BY, k, AD.player_faction(1), 1) == "", "player 1 builds one on that tile")
		t.check(ask.call(50 + 2 * CD) == 0, "%s: another player's piece does not shoot for player 0" % ["AA gun", "launcher"][int(sky)])

# --- AA guns against soldiers who fall from orbit ----------------------------------------------------------------

func test_orbit_ground_fall_guns(t) -> void:
	var d := _defences(_arena())
	t.check(_piece(d, Walls.AA_GUN, BX, BY), "AA gun placed")
	t.check(_fall(d, 0, BX + 9, BY, 5) == 1 and d.turret_ammo(BX, BY) == 299, "a loaded gun in reach: one gun, one round")
	t.check(_fall(d, 0, BX + 12, BY, 5) == 0, "no radar post: 12 tiles are too far")
	_piece(d, Walls.RADAR, BX, BY + 2)
	t.check(_fall(d, 0, BX + 12, BY, 5) == 1 and _fall(d, 0, BX + 17, BY, 5) == 0, "with radar 12 tiles are fine, 17 are not")
	t.check(_fall(d, 1, BX + 2, BY, 5) == 0, "only the guns of the player who is attacked count")
	t.check(d.turret_ammo(BX, BY) == 298, "only shots cost rounds (%d)" % d.turret_ammo(BX, BY))
	d.set_turret_ammo(BX, BY, 0)
	t.check(_fall(d, 0, BX + 2, BY, 5) == 0, "an empty gun does not count")
	_piece(d, Walls.COASTAL_GUN, BX + 1, BY)
	_piece(d, Walls.MG_NEST, BX + 2, BY)
	_piece(d, _kind(), BX + 3, BY)
	t.check(_fall(d, 0, BX + 2, BY, 5) == 0, "no other kind of gun counts")
	t.check(_fall(Defences.new(), 0, BX, BY, 5) == 0, "no walls at all: no gun")

func test_orbit_ground_fall_guns_five_at_most(t) -> void:
	var d := _defences(_arena())
	for i in 7:
		_piece(d, Walls.AA_GUN, BX + i, BY, 0, 10)
	t.check(_fall(d, 0, BX + 3, BY + 2, 5) == 5, "seven guns in reach count as five")
	var spent := 0
	for i in 7:
		spent += 10 - d.turret_ammo(BX + i, BY)
	t.check(spent == 5, "five guns shot, so five rounds are gone (%d)" % spent)
	var e := _defences(_arena())
	_piece(e, Walls.AA_GUN, 1, BY)
	t.check(_fall(e, 0, Defs.WORLD_W - 2, BY, 5) == 1, "the reach goes round the world")

# --- A shell from a ship -------------------------------------------------------------------------------------------

func test_orbit_ground_shell_hits_soldiers(t) -> void:
	var a = _arena()
	_war(a)
	var f1: int = AD.player_faction(1)
	var foe := _put(a, "rifleman", f1, BX, BY)
	var thug := _put(a, "bandit_thug", BF, BX, BY)
	var own := _put(a, "rifleman", PF, BX, BY)
	var friend := _put(a, "rifleman", AD.player_faction(2), BX, BY)
	var far := _put(a, "rifleman", f1, BX + 5, BY)
	var fig := _put(a, "fighter", f1, BX, BY)
	var h := [_hp(a, foe), _hp(a, thug), _hp(a, own), _hp(a, friend), _hp(a, far), _hp(a, fig)]
	_boom(a, 0, BX, BY, 10, false)
	t.check(a.shells_n == 1, "one shell in the air")
	a.now = 9
	a.shells_step()
	t.check(_hp(a, foe) == int(h[0]), "it does not land early")
	a.now = 10
	a.shells_step()
	t.check(a.shells_n == 0, "it landed")
	t.check(_hp(a, foe) < int(h[0]) and _hp(a, thug) < int(h[1]), "the enemy's soldier and the bandit are hurt")
	t.check(_hp(a, own) == int(h[2]), "the shooter's own soldier is not")
	t.check(_hp(a, friend) == int(h[3]), "a player he is not at war with is not")
	t.check(_hp(a, far) == int(h[4]) and _hp(a, fig) == int(h[5]), "nobody 5 tiles off, and no plane in the air")
	var lost: int = int(h[0]) - _hp(a, foe)
	var hp1: int = AD.MILLI << AD.FRAC_BITS
	t.check(lost == 30 * hp1, "a shell of 45 takes the most one hit may take of a rifleman, 30 hp (%d)" % (lost / hp1))

## At war with two players, he attacks one of them from orbit: his shells hurt that one and the raiders, never the
## other, whose soldiers take up no place among those it hits either; also when it was saved in the air.
func test_orbit_ground_shell_hurts_who_it_was_meant_for(t) -> void:
	for saved in [false, true]:
		var a = _arena()
		_war(a, 2, 2, true)
		var others := []
		for i in AD.SPLASH_MAX:
			others.append(_put(a, "rifleman", AD.player_faction(2), BX, BY))
		var foe := _put(a, "rifleman", AD.player_faction(1), BX, BY)
		var thug := _put(a, "bandit_thug", BF, BX, BY)
		var h := [_hp(a, foe), _hp(a, thug), _hp(a, others[0])]
		_boom(a, 0, BX, BY, 30, false, 45 * AD.MILLI, 1)
		if saved:
			var b = _arena()
			_war(b, 2, 2, true)
			b.from_dict(_json(a.to_dict()))
			t.check(b.canonical() == a.canonical(), "it comes back from a save with the one it was meant for")
			a = b
		a.now = 30
		a.shells_step()
		t.check(_hp(a, foe) < int(h[0]) and _hp(a, thug) < int(h[1]), "the player it was meant for and the bandit are hurt (saved: %s)" % saved)
		t.check(others.all(func(v): return _hp(a, v) == int(h[2])), "the other player he is at war with is not (saved: %s)" % saved)
		_boom(a, 0, BX, BY, 31)
		t.check(_hp(a, others[0]) < int(h[2]), "a shell meant for nobody hurts them all, as before")

func test_orbit_ground_shell_kills(t) -> void:
	var a = _arena()
	_war(a)
	var foe := _put(a, "rifleman", AD.player_faction(1), BX, BY)
	for i in 8:
		_boom(a, 0, BX, BY, 10 + i)
	t.check(a.state[foe] == AD.St.DOWNED or a.state[foe] == AD.St.FREE, "eight shells put a rifleman out")

func test_orbit_ground_shell_never_hits_buildings(t) -> void:
	var a = _arena()
	_war(a)
	var f1: int = AD.player_faction(1)
	var tur := _put(a, "gun_turret", f1, BX, BY)
	var foe := _put(a, "rifleman", f1, BX, BY)
	var w = Walls.new()
	w.place(BX, BY, 0, f1, 1)
	w.place(BX + 1, BY, Walls.AA_GUN, f1, 1)
	a.los.walls = w
	var h := [_hp(a, tur), w.hp_at(BX, BY), w.hp_at(BX + 1, BY), _hp(a, foe)]
	for i in 3:
		_boom(a, 0, BX, BY, 10 + i)
	t.check(_hp(a, foe) < int(h[3]), "the soldier beside them is hurt")
	t.check(_hp(a, tur) == int(h[0]), "a gun turret is never hurt from above")
	t.check(w.hp_at(BX, BY) == int(h[1]) and w.hp_at(BX + 1, BY) == int(h[2]), "a wall piece is never hurt from above")

func test_orbit_ground_shell_era_rule(t) -> void:
	for e in [[2, 0, false], [3, 1, false], [2, 1, true], [2, 2, true], [2, 3, true]]:
		var a = _arena()
		_war(a, int(e[0]), int(e[1]))
		var foe := _put(a, "rifleman", AD.player_faction(1), BX, BY)
		var h := _hp(a, foe)
		_boom(a, 0, BX, BY, 10)
		t.check((_hp(a, foe) < h) == bool(e[2]), "shooter in era %d, target in era %d: hurt should be %s" % [e[0], e[1], e[2]])

func test_orbit_ground_shell_asks_the_war_rule(t) -> void:
	var a = _arena()
	var s := _war(a)
	s.relations.lands = false
	var foe := _put(a, "rifleman", AD.player_faction(1), BX, BY)
	var h := _hp(a, foe)
	_boom(a, 0, BX, BY, 10)
	t.check(_hp(a, foe) == h and a.shells_n == 0, "the first days' shield and peace hold when it lands")

## Nobody is hurt while out of the game, and nobody hurts others while out of it: asked when the shell lands.
func test_orbit_ground_shell_when_a_player_left(t) -> void:
	for who in [0, 1, 2]:
		var a = _arena()
		var s := _war(a)
		var foe := _put(a, "rifleman", AD.player_faction(1), BX, BY)
		var thug := _put(a, "bandit_thug", BF, BX, BY)
		var h := _hp(a, foe)
		var hb := _hp(a, thug)
		_boom(a, 0, BX, BY, 10, false)
		t.check(a.shells_n == 1, "the shell is on its way")
		s.gone = [who]              # leaves while it flies
		a.now = 10
		a.shells_step()
		t.check(a.shells_n == 0, "the shell is over")
		t.check((_hp(a, foe) < h) == (who == 2), "player %d left: is player 1's soldier hurt? %s" % [who, _hp(a, foe) < h])
		t.check((_hp(a, thug) < hb) == (who != 0), "player %d left: is the bandit hurt? %s" % [who, _hp(a, thug) < hb])

func test_orbit_ground_shell_saved_in_flight(t) -> void:
	var a = _arena()
	_war(a)
	var foe := _put(a, "rifleman", AD.player_faction(1), BX, BY)
	var h := _hp(a, foe)
	_boom(a, 0, BX, BY, 30, false)
	var b = _arena()
	_war(b)
	b.from_dict(_json(a.to_dict()))
	t.check(b.shells_n == 1 and b.canonical() == a.canonical(), "a shell in the air comes back from a save")
	for x in [a, b]:
		x.now = 30
		x.shells_step()
	t.check(_hp(a, foe) < h and _hp(b, foe) == _hp(a, foe), "and lands the same")
	t.check(b.canonical() == a.canonical(), "the same hash after it landed")
	_mark("shell", b.canonical())

func test_orbit_ground_shell_with_nobody_there(t) -> void:
	var a = _arena()
	_war(a)
	_boom(a, 0, BX, BY, 10, false)
	t.check(a.has_method("shell_from_above") and a.shells_n == 0, "no soldier in the world: no shell is kept")

# --- The real game -------------------------------------------------------------------------------------------------

## The Sim's own supply holds the rounds and its WallsView the pieces of both players.
func test_orbit_ground_real_sim(t) -> void:
	var s = Sim.new()
	s.new_game(7303)
	var h0: Vector2i = s.players[0].colony.home
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h0.x + 400, Defs.WORLD_W), h0.y))
	t.check(p != null and s.players.size() == 2, "add_player failed")
	var k := _kind()
	if p == null or k < 0:
		t.check(k >= 0, "no launcher")
		return
	var c1 = s.players[1].colony
	var g := Vector2i(-1, -1)
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var x := posmod(c1.home.x + dx, Defs.WORLD_W)
			var y: int = c1.home.y + dy
			if g.x < 0 and c1.walls.can_place(x, y, k) == "" and c1.walls.can_place(posmod(x + 3, Defs.WORLD_W), y, Walls.RADAR) == "":
				g = Vector2i(x, y)
	t.check(g.x >= 0, "no free tiles for the launcher and the radar post")
	if g.x < 0:
		return
	var f1: int = AD.player_faction(1)
	c1.walls.place(g.x, g.y, k, f1, 1)
	c1.walls.place(posmod(g.x + 3, Defs.WORLD_W), g.y, Walls.RADAR, f1, 1)
	s._walls_view()
	t.check(s.defences.add_turret(g.x, g.y, 1, s.tick, true) == "", "launcher not registered")
	t.check(s.defences.supply != null and s.defences.turret_ammo(g.x, g.y) == CAP, "the supply holds 20 rounds")
	t.check(_shots(s.defences, 1, s.tick) == 1 and s.defences.turret_ammo(g.x, g.y) == CAP - 1, "one shot, one round of the supply")
	t.check(_shots(s.defences, 1, s.tick) == 0 and _shots(s.defences, 0, s.tick) == 0, "it reloads; player 0 has none")
	for _n in 40:
		s.step()
	t.check(s.defences.has_turret(g.x, g.y) and s.defences.turret_ammo(g.x, g.y) == CAP - 1, "40 ticks later: still there, no round lost")
	var q = Sim.new()
	q.from_dict(_json(s.to_dict()))
	t.check(q.state_hash() == s.state_hash(), "the same hash after a save")
	_mark("game", q.state_hash())
	t.check(q.defences.turret_ammo(g.x, g.y) == CAP - 1 and _shots(q.defences, 1, q.tick + CD) == 1, "it shoots after a load too")

# --- The menus --------------------------------------------------------------------------------------------------------

func test_orbit_ground_menus(t) -> void:
	t.check(Contract.NAVY_DEFENCES.has(LAUNCHER) and Contract.NAVY_DEFENCES[Contract.NAVY_DEFENCES.size() - 1] == LAUNCHER,
		"the launcher is last in the list of defences to build")
	var ids := []
	for e in Contract.catalog_navy_defences():
		ids.append(e.id)
	t.check(ids.has("radar_post") and ids.has(LAUNCHER) == Defs.BUILDINGS_ARMY.has(LAUNCHER),
		"it is offered as soon as the rules list it, and the menu works without it")
	t.check(WallInspector.pretty(LAUNCHER) == "Sky launcher", "its name")
	var f := {"hp": 900, "hp_max": 900, "slots": 0, "garrison": 0, "gun_cap": CAP, "ammo": 3, "pending": -1, "up_to": -1,
		"note": "Needs a radar post close by"}
	var txt: String = WallInspector.card_text(f)
	t.check(txt.contains("Rounds 3/20") and txt.contains("Needs a radar post close by"), "the card says what it needs: %s" % txt)
	f.erase("note")
	t.check(not WallInspector.card_text(f).contains("radar"), "and nothing when it has one")

# --- Cost of a tick -----------------------------------------------------------------------------------------------------

## Prints the time of one defences tick with 80 guns and 60 enemies near them and NO launcher (compare trees by it).
func test_orbit_ground_tick_time(t) -> void:
	var best := 1 << 40
	for _r in 5:
		var a = _arena()
		var d := _defences(a)
		for i in 40:
			_piece(d, Walls.TURRET, BX - 20 + i, BY)
			_piece(d, Walls.AA_GUN, BX - 20 + i, BY + 2)
		for i in 60:
			_put(a, "bandit_thug", BF, BX - 30 + i, BY + 30)     # out of reach: every gun keeps looking
		var t0 := Time.get_ticks_usec()
		for now in 1500:
			a.now = now
			d.tick(now)
		best = mini(best, Time.get_ticks_usec() - t0)
	print("  [ORBIT4 TICK 80 guns, no launcher: %d ns a tick]" % (best * 1000 / 1500))
	t.check(best > 0, "timed")
