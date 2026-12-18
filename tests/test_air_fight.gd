extends RefCounted
## navy-af: planes can be shot down (briefs/navy-af.md). Pure sim tests, no nodes (test_air.gd's air_arena world).
## 1 a fighter on PATROL takes on an enemy plane it meets on its beat (air.gd tick -> _engage, the _station way).
## 2 a destroyer's AA (air.gd _aa -> combat.gd strike: a shell gun never shells a plane, its blow at one is direct)
##   hits a fighter holding over a point near it, with no order of its own; no shell is fired at the plane.
## 3 a fighter duel ends (one plane down or its crew breaking off for home) inside 300 ticks of the first shot.

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Air = preload("res://sim/army/air.gd")
const TA = preload("res://tests/test_air.gd")
const T = Defs.Terrain

const BF := AD.Faction.BANDIT

## A hostile (bandit) row of kind at tile p: no airport, so air.gd never flies it; a plane hangs where it is put.
static func foe(a, kind: String, p: Vector2i) -> int:
	return a.spawn(kind, BF, posmod(p.x, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, p.y * AD.SUB + AD.SUB / 2, -1)

static func hp(a, u: int) -> int:
	return int(a.hp[u]) / AD.MILLI

static func gone(a, u: int) -> bool:
	return a.state[u] == AD.St.FREE or a.state[u] == AD.St.DOWNED

func test_air_fight_patrol_engages(t) -> void:
	var d := TA.air_arena()
	if not TA.ok(t, d):
		return
	var p := TA.one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var sq: int = p[3]
	var h: Vector2i = d[2]
	var pt := Vector2i(h.x + 40, h.y + 10)
	var v := foe(a, "fighter", pt)
	t.check(v >= 0 and (int(a.flags[v]) & AD.F_AIRBORNE) != 0, "a bandit fighter hangs over the beat's point")
	var h0 := hp(a, v)
	t.check(TA.fly(s, sq, "patrol", pt.x, pt.y) == "", "a patrol order flies")
	var k := TA.steps_until(s, 90 * AD.TPS, func(): return int(a.target[u]) == v)
	t.check(k >= 0, "the patrol takes the enemy plane on (%d ticks)" % k)
	k = TA.steps_until(s, 30 * AD.TPS, func(): return gone(a, v) or hp(a, v) < h0)
	t.check(k >= 0 and (gone(a, v) or hp(a, v) < h0), "and hits it (%d ticks, hp %d -> %d)" % [k, h0,
		-1 if gone(a, v) else hp(a, v)])
	t.check((int(a.vwp[u]) & 15) == Air.OP_PATROL or gone(a, v), "still on patrol while it fights")

func test_air_fight_destroyer_aa(t) -> void:
	var d := TA.air_arena()
	if not TA.ok(t, d):
		return
	var p := TA.one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var sq: int = p[3]
	var h: Vector2i = d[2]
	var wt := TA.water_near(a, h + Vector2i(20, 0))
	t.check(a.los.tile(wt.x, wt.y) == T.WATER, "open water for the destroyer at %s" % wt)
	var de := foe(a, "destroyer", wt)
	t.check(de >= 0 and (int(a.flags[de]) & AD.F_AA) != 0, "a bandit destroyer (F_AA) at sea")
	var pt := wt + Vector2i(0, 2)
	t.check(TA.fly(s, sq, "go", pt.x, pt.y) == "", "the fighter flies to hold 2 tiles off it")
	var h0 := hp(a, u)
	var f0: int = a.fired[de]
	var k := TA.steps_until(s, 120 * AD.TPS, func(): return gone(a, u) or hp(a, u) < h0)
	t.check(k >= 0, "the destroyer's AA hits the plane (%d ticks, hp %d -> %d)" % [k, h0, -1 if gone(a, u) else hp(a, u)])
	t.check(int(a.fired[de]) != f0, "the destroyer fired")
	var dx: int = Defs.wrap_delta_sub(a.x[u], a.x[de])
	var dy: int = int(a.y[u]) - int(a.y[de])
	t.check(gone(a, u) or dx * dx + dy * dy <= Air.AA_R * AD.SUB * Air.AA_R * AD.SUB, "within AA_R of the ship")
	# the blow at a plane is direct: strike never shells an airborne target
	var h1 := hp(a, u)
	if not gone(a, u):
		a.ready[de] = 0
		a.strike(de, u, dx * dx + dy * dy, false)
		t.check(hp(a, u) < h1, "a destroyer's strike at a plane lands at once (no shell): %d -> %d" % [h1, hp(a, u)])

func test_air_fight_duel_ends(t) -> void:
	var d := TA.air_arena()
	if not TA.ok(t, d):
		return
	var p := TA.one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var sq: int = p[3]
	var h: Vector2i = d[2]
	var pt := Vector2i(h.x + 40, h.y + 10)
	var v := foe(a, "fighter", pt)
	t.check(TA.fly(s, sq, "go", pt.x, pt.y) == "", "the fighter flies at the enemy plane")
	var h0 := hp(a, v)
	var k := TA.steps_until(s, 90 * AD.TPS, func(): return gone(a, v) or hp(a, v) < h0)
	t.check(k >= 0, "first blood (%d ticks)" % k)
	var ends := func(): return gone(a, v) or gone(a, u) or (int(a.vwp[u]) & 15) == Air.OP_HOME
	k = TA.steps_until(s, 300, ends)
	t.check(k >= 0, "the duel ends inside 300 ticks of the first hit (%d ticks: foe %s, ours %s, op %d)" % [k,
		"down" if gone(a, v) else "hp %d" % hp(a, v), "down" if gone(a, u) else "hp %d" % hp(a, u), int(a.vwp[u]) & 15])
