extends RefCounted
## Army tactical rules (stage 5): small fights that pin one rule each. A 1-tile gap holds one man (fighters queue
## for it, marchers squeeze by only after a long wait, so files never lock); a squad is caught between two fires
## only by a foe squad on its back, never by its own head-on foes wrapping round its line.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Core = preload("res://tests/test_army_core.gd")

const BX := 1000
const BY := 5000

## A water row at y = BY from BX - 8 to BX + 8 with one open tile at BX: the 1-tile gap.
static func _gap_arena(lod: int):
	var a = Core._arena(BX, BY, lod)
	for xx in range(BX - 8, BX + 9):
		if xx != BX:
			a.los.world.set_tile(xx, BY, Defs.Terrain.WATER)
	return a

static func _in_tile(a, tx: int, ty: int) -> int:
	var k := Defs.tkey(tx, ty)
	var c := 0
	for u in a.n:
		var st: int = a.state[u]
		if st != AD.St.FREE and st != AD.St.DOWNED and a.tk[u] == k:
			c += 1
	return c

## 8 thugs fight their way at 2 guards holding just past a 1-tile gap: never two men standing in the gap at once
## (before the rule, two thugs stood in it side by side), in HOT and in WARM; and the thugs do get into it.
func test_army_gap_holds_one_man(t) -> void:
	for lod in [AD.Lod.HOT, AD.Lod.WARM]:
		var a = _gap_arena(lod)
		var g: int = Core._squad_of(a, AD.Faction.PLAYER, "guard", 2, BX - 1, BY + 1, 2)
		a.set_order(g, AD.Op.HOLD, BX, BY + 1)
		var th: int = Core._squad_of(a, AD.Faction.BANDIT, "bandit_thug", 8, BX - 2, BY - 5, 4)
		Core._engage(a, th, BX, BY + 2)
		var most := 0
		var seen := 0
		for i in 900:
			a.tick(null)
			var c := _in_tile(a, BX, BY)
			most = maxi(most, c)
			if c > 0:
				seen += 1
			if Core._standing(a, AD.Faction.PLAYER) == 0 or Core._standing(a, AD.Faction.BANDIT) == 0:
				break
		t.check(most <= 1, "lod %d: %d men stood in the 1-tile gap at once" % [lod, most])
		t.check(seen > 0, "lod %d: nobody ever stood in the gap (the test fight never reached it)" % lod)

## Two men marching opposite ways down a 1-wide pass three tiles long meet inside it: each waits for the other's
## tile, then one squeezes by after GAP_SQUEEZE ticks, so both get through (a file never locks the pass).
func test_army_gap_marchers_never_lock(t) -> void:
	for lod in [AD.Lod.HOT, AD.Lod.WARM]:
		var a = Core._arena(BX, BY, lod)
		for yy in [BY - 1, BY, BY + 1]:
			for xx in range(BX - 4, BX + 5):
				if xx != BX:
					a.los.world.set_tile(xx, yy, Defs.Terrain.WATER)
		var n: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 1, BX, BY + 3, 1)
		var s: int = Core._squad_of(a, AD.Faction.PLAYER, "militia", 1, BX, BY - 3, 1)
		a.set_order(n, AD.Op.MOVE, BX, BY - 3)
		a.set_order(s, AD.Op.MOVE, BX, BY + 3)
		var un: int = a.squads.members[n][0]
		var us: int = a.squads.members[s][0]
		var ok := false
		for i in 900:
			a.tick(null)
			if (a.y[un] >> 8) == BY - 3 and (a.y[us] >> 8) == BY + 3:
				ok = true
				break
		t.check(ok, "lod %d: the two marchers locked in the pass (north-goer at row %d, south-goer at row %d)" % [lod,
			(a.y[un] >> 8) - BY, (a.y[us] >> 8) - BY])

## Head on, a longer line wraps round a shorter one's ends: no "two fires" for either. A second foe squad
## closing on a line's back while it fights in front: two fires (squads.flank) for that line.
func test_army_two_fires_only_from_a_squad_on_the_back(t) -> void:
	var a = Core._arena(BX, BY)
	var sa: int = Core._squad_of(a, AD.Faction.PLAYER, "swordsman", 6, BX - 3, BY, 6)
	var sb: int = Core._squad_of(a, AD.Faction.BANDIT, "swordsman", 9, BX - 4, BY - 3, 9)
	Core._engage(a, sa, BX, BY - 3)
	Core._engage(a, sb, BX, BY)
	var two := [0, 0]
	for i in 240:
		a.tick(null)
		two[0] = maxi(two[0], a.squads.flank[sa])
		two[1] = maxi(two[1], a.squads.flank[sb])
	t.check(two[0] == 0 and two[1] == 0, "head-on fight flagged two fires (A %d, B %d)" % [two[0], two[1]])
	var b = Core._arena(BX, BY)
	var la: int = Core._squad_of(b, AD.Faction.PLAYER, "swordsman", 6, BX - 3, BY, 6)
	var lb: int = Core._squad_of(b, AD.Faction.BANDIT, "swordsman", 6, BX - 3, BY - 3, 6)
	var hm: int = Core._squad_of(b, AD.Faction.BANDIT, "swordsman", 3, BX - 1, BY + 5, 3)
	Core._engage(b, la, BX, BY - 3)
	b.set_order(lb, AD.Op.HOLD, BX, BY - 3)
	Core._engage(b, hm, BX, BY)
	var hit := false
	for i in 360:
		b.tick(null)
		if b.squads.alive[la] != 0 and b.squads.flank[la] != 0:
			hit = true
			break
	t.check(hit, "a line pinned in front with a foe squad on its back was never caught between two fires")
