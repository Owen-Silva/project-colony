extends RefCounted
## navy-n13f: radar posts in a 2+ player world. There the army's (and defences') walls is sim.gd's WallsView over
## every colony's layer; radar_near must read each layer's posts (it used to read walls.nav_version off the view,
## a SCRIPT ERROR on every AA / coastal reach check, and fall back to the radar-blind reach, so radar did nothing in
## MP). Checks: radar_near is a real true/false on a view (a script error would return null), only the owner's post
## counts, a post placed later is seen (the cache follows the layers), the AA gun gets its full reach and hits a
## plane beyond the blind reach, and the same holds in a real 2-player Sim.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const Defences = preload("res://sim/army/defences.gd")
const Sim = preload("res://sim/sim.gd")

const BX := 1000
const BY := 5000
const PF := AD.Faction.PLAYER       # player pid 0's faction
const BF := AD.Faction.BANDIT

class FakeColony:
	extends RefCounted
	var walls = Walls.new()

class FakePlayer:
	extends RefCounted
	var colony = FakeColony.new()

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

static func _run(d, a, t0: int, t1: int) -> void:
	for now in range(t0, t1):
		a.now = now
		d.tick(now)

## Two fake players' layers behind a WallsView; pid 0's AA gun at (BX, BY) with 300 rounds.
static func _view_gun(a) -> Array:
	var ps: Array = [FakePlayer.new(), FakePlayer.new()]
	ps[0].colony.walls.place(BX, BY, Walls.AA_GUN, PF, 0)
	var v = Sim.WallsView.new(ps)
	var d := Defences.new()
	d.set_walls(v)
	d.set_army(a)
	d.add_turret(BX, BY, 0, 0, false)
	d.set_turret_ammo(BX, BY, 300)
	return [d, ps, v]

static func _full_tiles() -> int:
	return Defences.G_RNG[Defences.GUN_AA] / AD.SUB

func test_radar_mp_view_layers(t) -> void:
	var a = _arena()
	var r := _view_gun(a)
	var d: Defences = r[0]
	var ps: Array = r[1]
	var k := BY * Defs.WORLD_W + BX
	t.check(not (d.walls is Walls) and d.walls.has_method("layers"), "the defences should see a WallsView")
	t.check(d.radar_near(k, 0) == false, "no radar: radar_near %s" % str(d.radar_near(k, 0)))
	ps[1].colony.walls.place(BX + 3, BY, Walls.RADAR, AD.player_faction(1), 1)
	t.check(d.radar_near(k, 0) == false, "player 1's radar (in its own layer) counted for player 0")
	t.check(d.radar_near(k, 1) == true, "player 1's own radar 3 tiles off not seen through the view")
	ps[0].colony.walls.place(BX + 30, BY, Walls.RADAR, PF, 0)
	t.check(d.radar_near(k, 0) == false, "a radar 30 tiles off counted")
	ps[0].colony.walls.place(BX - 4, BY + 2, Walls.RADAR, PF, 0)
	t.check(d.radar_near(k, 0) == true, "own radar placed later (after the cache was built) not seen")
	t.check(d._reach(0, Defences.GUN_AA) == Defences.G_RNG[Defences.GUN_AA], "AA reach with radar %d, want %d"
		% [d._reach(0, Defences.GUN_AA), Defences.G_RNG[Defences.GUN_AA]])
	ps[0].colony.walls.remove(BX - 4, BY + 2)
	t.check(d.radar_near(k, 0) == false, "a removed radar still counted")
	t.check(d._reach(0, Defences.GUN_AA) == Defences.G_RNG[Defences.GUN_AA] * Defences.RADAR_BLIND_PCT / 100,
		"AA reach without radar %d" % d._reach(0, Defences.GUN_AA))

func test_radar_mp_view_aa_hits_far_plane(t) -> void:
	var full := _full_tiles()
	var off := full - 1                                  # beyond the blind reach (60%), inside the full reach
	t.check(off * 100 > full * Defences.RADAR_BLIND_PCT, "test set-up: %d tiles is not past the blind reach" % off)
	# no radar: the plane is out of reach
	var a = _arena()
	var r := _view_gun(a)
	var d: Defences = r[0]
	var fig := _put(a, "fighter", BF, BX + off, BY)
	_run(d, a, 0, 200)
	t.check(a.hp[fig] == a.hpmax[fig] and d.turret_ammo(BX, BY) == 300, "no radar: the AA gun hit a plane %d tiles off" % off)
	# own radar in the view: full reach, the same plane is hit
	var a2 = _arena()
	var r2 := _view_gun(a2)
	var d2: Defences = r2[0]
	r2[1][0].colony.walls.place(BX - 3, BY, Walls.RADAR, PF, 0)
	var fig2 := _put(a2, "fighter", BF, BX + off, BY)
	_run(d2, a2, 0, 200)
	t.check(a2.hp[fig2] < a2.hpmax[fig2] and d2.turret_ammo(BX, BY) < 300,
		"with radar (2-player view) the AA gun missed a plane %d tiles off" % off)

## A real 2-player Sim: player 1's AA gun + radar post in its colony's layer, the sim's own WallsView.
func test_radar_mp_two_player_sim(t) -> void:
	var s = Sim.new()
	s.new_game(7303)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "add_player failed")
	if p == null or s.players.size() != 2:
		return
	var c1 = s.players[1].colony
	var h1: Vector2i = c1.home
	var gx := -1
	var gy := -1
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var x := posmod(h1.x + dx, Defs.WORLD_W)
			var y := h1.y + dy
			if c1.walls.can_place(x, y, Walls.AA_GUN) == "" and c1.walls.can_place(posmod(x + 3, Defs.WORLD_W), y, Walls.RADAR) == "":
				gx = x
				gy = y
				break
		if gx >= 0:
			break
	t.check(gx >= 0, "no free tiles for the gun and radar")
	if gx < 0:
		return
	var f1 := AD.player_faction(1)
	t.check(c1.walls.place(gx, gy, Walls.AA_GUN, f1, 1) == "", "AA gun not placed")
	s._walls_view()
	t.check(s.defences.walls != null and not (s.defences.walls is Walls), "2 players: defences should see a WallsView")
	t.check(s.defences.add_turret(gx, gy, 1, s.tick, true) == "", "AA turret not registered")
	var k := gy * Defs.WORLD_W + gx
	t.check(s.defences.radar_near(k, 1) == false, "no radar yet: radar_near %s" % str(s.defences.radar_near(k, 1)))
	var i: int = s.defences.t_key.bsearch(k)
	var blind: int = Defences.G_RNG[Defences.GUN_AA] * Defences.RADAR_BLIND_PCT / 100
	t.check(s.defences._reach(i, Defences.GUN_AA) == blind, "no radar: AA reach %d, want blind %d" % [s.defences._reach(i, Defences.GUN_AA), blind])
	t.check(c1.walls.place(posmod(gx + 3, Defs.WORLD_W), gy, Walls.RADAR, f1, 1) == "", "radar not placed")
	s._walls_view()
	t.check(s.defences.radar_near(k, 1) == true, "player 1's radar 3 tiles off not seen in a 2-player world")
	t.check(s.defences.radar_near(k, 0) == false, "player 1's radar counted for player 0")
	t.check(s.defences._reach(i, Defences.GUN_AA) == Defences.G_RNG[Defences.GUN_AA], "with radar: AA reach %d, want %d"
		% [s.defences._reach(i, Defences.GUN_AA), Defences.G_RNG[Defences.GUN_AA]])
	for _n in 5:
		s.step()
	t.check(s.defences.radar_near(k, 1) == true, "radar lost after stepping the 2-player sim")
