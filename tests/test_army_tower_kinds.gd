extends RefCounted
## Who may stand in a watchtower: only the kinds the wall card offers (a hand-made order could put a tank in), and a man
## who is retrained up there keeps his place (his new row stood on the tower's tile, outside the garrison).

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const CA = preload("res://sim/colony_army.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const Defences = preload("res://sim/army/defences.gd")
const WallInspector = preload("res://ui/wall_inspector.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const D2 = preload("res://tests/test_army_wire_defences2.gd")
const RC = preload("res://tests/test_army_rider_commands.gd")
const AS = preload("res://tests/test_army_screen.gd")

# --- which kinds ------------------------------------------------------------------------------------------------

## Every unit row of the game beside an own tower: in when the card offers its class, else told no and left alone.
func test_tower_takes_only_the_cards_kinds(t) -> void:
	var s = D2._solo(RC.SEED)
	var at: Vector2i = D2._free_block(s, s.colony, 4, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return
	D2._apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	var a = s.army
	var fac: int = AD.player_faction(0)
	var took := 0
	var refused := 0
	for k in AD.UNITS.size():
		var id := String(AD.UNITS[k].id)
		var u: int = RC._put(a, id, fac, at.x + 1, at.y, a.squads.create(fac))
		var was := [int(a.state[u]), int(a.tk[u]), int(a.rng[u])]
		D2._apply_now(s, [Commands.garrison(0, at.x, at.y, [u])])
		var inside: bool = s.defences.garrison_tower(u) >= 0
		if int(AD.UNITS[k].cls) in WallInspector.FOOT:
			t.check(inside, "%s climbs in (%s)" % [id, D2._last_event(s)])
			took += 1
		else:
			t.check(not inside and [int(a.state[u]), int(a.tk[u]), int(a.rng[u])] == was, "%s stays where it is" % id)
			t.check(D2._last_event(s).contains("that kind of unit cannot climb in"), "%s: told why (%s)" % [id, D2._last_event(s)])
			refused += 1
		a.kill(u)
		t.check(s.defences.garrison_count(at.x, at.y) == 0, "%s gone, the tower is empty" % id)
	t.check(took >= 5 and refused >= 5, "both sorts were tried (%d in, %d refused)" % [took, refused])

func test_tower_mixed_order_takes_the_men_only(t) -> void:
	var s = D2._solo(RC.SEED)
	var at: Vector2i = D2._free_block(s, s.colony, 4, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return
	D2._apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	var a = s.army
	var fac: int = AD.player_faction(0)
	var tank: int = RC._put(a, "heavy_tank", fac, at.x + 1, at.y, a.squads.create(fac))
	var man: int = RC._put(a, "archer", fac, at.x + 2, at.y, a.squads.create(fac))
	D2._apply_now(s, [Commands.garrison(0, at.x, at.y, [tank, man])])
	t.check(s.defences.garrison_tower(tank) < 0 and s.defences.garrison_tower(man) >= 0, "the archer is in, the tank is not")
	RC._joins_alike(t, s, "a tank refused, an archer in")
