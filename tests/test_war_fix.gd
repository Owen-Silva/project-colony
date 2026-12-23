extends RefCounted
## Nine small war faults found by two readers before the release (lane war-fix), one test each.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const TF = preload("res://tests/test_town_fight.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const DAY := Defs.DAY_TICKS

## The first tile of a house of the town where one can stand while there is no fight.
static func _house(s, lay: Dictionary) -> Vector2i:
	for h in lay.buildings:
		var sz: Vector2i = CD.ROLE_SIZE[h[0]]
		if sz.x > 1 and sz.y > 1 and s.world.passable(posmod(int(h[1]), Defs.WORLD_W), int(h[2])):
			return Vector2i(posmod(int(h[1]), Defs.WORLD_W), int(h[2]))
	return Vector2i(-1, -1)

# --- 1. Who is down or on a craft holds no tile ----------------------------------------------------

func test_down_where_a_house_comes_up(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var h := _house(s, s.civs.layout(sid))
	t.check(h.x >= 0, "a house to lie in")
	var sq: int = TF._troops(s, 6, h.x, h.y)[0]
	var u: int = s.army.squads.members[sq][0]
	s.army._down(u, -1)
	TF._steps(s, 30 - s.tick % 30 + 1)
	t.check(s.town_fight.fighting(sid) and s.army.state[u] == AD.St.DOWNED, "a fight, and he is still down")
	t.check(TF._tile(s, u) != Defs.tkey(h.x, h.y), "he does not lie under the house")
	var b = TF._copy(s)
	t.check(b.army.occ == s.army.occ, "a loaded game sees the same tiles taken")
	TF._steps(s, 1800)
	TF._steps(b, 1800)
	t.check(b.state_hash() == s.state_hash(), "a minute later both are the same")
	t.check(b.army.occ == s.army.occ and TF._copy(s).army.occ == s.army.occ, "and so are the tiles taken")

func test_rider_where_a_house_comes_up(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var h := _house(s, s.civs.layout(sid))
	var mine := TF._troops(s, 2, w[3], w[4])
	TF._steps(s, 30 - s.tick % 30 + 1)
	t.check(s.town_fight.fighting(sid), "a fight")
	var a = s.army
	var m: Array = Array(a.squads.members[mine[0]])
	var u: int = m[0]
	a._occ_dec(a.tk[u])            # as board() takes him off the map
	a.spatial.remove(u)
	a.ships.riding[u] = m[1]
	a._ride = true
	a.x[u] = h.x * AD.SUB + AD.SUB / 2
	a.y[u] = h.y * AD.SUB + AD.SUB / 2
	a.tk[u] = Defs.tkey(h.x, h.y)
	var before: Dictionary = a.occ.duplicate()
	s.town_fight.solid._push_out(s, sid)
	t.check(a.occ == before and TF._tile(s, u) == Defs.tkey(h.x, h.y), "a rider over a house stays with his craft and takes no tile")
