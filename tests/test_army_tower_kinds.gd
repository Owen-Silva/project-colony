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

# --- retraining in a tower ----------------------------------------------------------------------------------------

## A game with an own tower and n riflemen with soldier records beside it, all told to climb in: {s, at, men, sq}.
static func _manned(t, n: int) -> Dictionary:
	var s = D2._solo(RC.SEED)
	var c = s.colony
	var at: Vector2i = D2._free_block(s, c, 5, 1)
	if at.x < 0:
		t.check(false, "no free run")
		return {}
	D2._apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	c.tech.unlock_all(true)
	if c.mil == null:
		c.mil = CA.new()
	if c.arms == null:
		c.arms = ArmsScr.new()
	for i in ArmsScr.ARMS_COUNT:
		c.arms.add(i, 1, 9)
	var fac: int = AD.player_faction(0)
	var sq: int = s.army.squads.create(fac)
	var men := PackedInt32Array()
	for i in n:
		var u: int = RC._put(s.army, "rifleman", fac, at.x + 1 + i % 3, at.y, sq)
		var r: Array = [B.cls_index("rifleman"), 0, 0, -1, {"id": 9000 + i}]
		CA._pad_rec(r)
		c.mil.sol[u] = r
		men.append(u)
	D2._apply_now(s, [Commands.garrison(0, at.x, at.y, Array(men))])
	return {"s": s, "at": at, "men": men, "sq": sq}

static func _ids(s) -> Array:
	var ks: Array = s.colony.mil.sol.keys()
	ks.sort()
	return ks

func test_tower_retrain_keeps_his_place(t) -> void:
	var n: int = Defences.GARRISON_SLOTS
	var f := _manned(t, n)
	if f.is_empty():
		return
	var s = f.s
	var a = s.army
	var key := Defs.tkey(f.at.x, f.at.y)
	t.check(s.defences.garrison_count(f.at.x, f.at.y) == n, "fixture: the tower is full")
	D2._apply_now(s, [Commands.retrain(0, Array(f.men), "trooper")])
	var now := _ids(s)
	t.check(now.size() == n, "all still soldiers (%s)" % D2._last_event(s))
	var plain: int = RC._put(a, "trooper", AD.player_faction(0), f.at.x + 1, f.at.y, a.squads.create(AD.player_faction(0)))
	for u in now:
		t.check(int(s.colony.mil.sol[u][0]) == B.cls_index("trooper"), "retrained (%s)" % D2._last_event(s))
		t.check(s.defences.garrison_tower(u) == key and int(a.tk[u]) == key, "still in the tower")
		t.check(int(a.state[u]) == AD.St.GARRISON, "holds it (state %d)" % int(a.state[u]))
		t.check(int(a.rng[u]) == int(a.rng[plain]) + Defences.GARRISON_RANGE, "with the tower's reach")
		t.check(int(a.squad[u]) == int(f.sq), "in his squad")
	t.check(s.defences.garrison_count(f.at.x, f.at.y) == n and s.defences.g_u.size() == n, "no place lost, none held by the old rows")
	RC._joins_alike(t, s, "retrained in the tower")
	D2._apply_now(s, [Commands.ungarrison(0, now)])
	for u in now:
		if a.is_live(u):
			t.check(s.defences.garrison_tower(u) < 0 and int(a.rng[u]) == int(a.rng[plain]) and int(a.tk[u]) != key, "called down: reach back, off the tower")

## Into a kind that has no place up there: refused, for the whole order, and allowed once he is down.
func test_tower_retrain_to_a_kind_that_cannot_climb(t) -> void:
	var f := _manned(t, 1)
	if f.is_empty():
		return
	var s = f.s
	var u: int = f.men[0]
	var row := [s.defences.garrison_tower(u), int(s.army.state[u]), int(s.army.rng[u])]
	t.check(int(row[0]) >= 0, "fixture: he is in")
	D2._apply_now(s, [Commands.retrain(0, [u], "rocket_soldier")])
	t.check(D2._last_event(s).contains("call him down first"), "told why (%s)" % D2._last_event(s))
	t.check(s.army.is_live(u) and s.colony.mil.sol.has(u) and int(s.colony.mil.sol[u][0]) == B.cls_index("rifleman"), "still a rifleman")
	t.check([s.defences.garrison_tower(u), int(s.army.state[u]), int(s.army.rng[u])] == row, "still in his place")
	D2._apply_now(s, [Commands.ungarrison(0, [u]), Commands.retrain(0, [u], "rocket_soldier")])
	var now := _ids(s)
	t.check(now.size() == 1 and int(s.colony.mil.sol[now[0]][0]) == B.cls_index("rocket_soldier"), "called down he is retrained (%s)" % D2._last_event(s))

## The Retrain button counts whom the sim takes: not a man in a tower for a kind that cannot climb, nor one on a ship.
func scene_test_tower_retrain_button_says_the_same(t) -> void:
	var f := _manned(t, 1)
	if f.is_empty():
		return
	var s = f.s
	var scr = AS.new()._screen(t, s)
	var up: Array = scr._retrain_ids(f.sq, B.cls_index("trooper"))
	t.check(up[0] == [f.men[0]], "trooper: the man in the tower counts (%s)" % [up])
	var no: Array = scr._retrain_ids(f.sq, B.cls_index("rocket_soldier"))
	t.check((no[0] as Array).is_empty() and String(no[1]).contains("call him down first"), "rocket soldier: not from the tower, and why (%s)" % [no])
	D2._apply_now(s, [Commands.ungarrison(0, [f.men[0]])])
	no = scr._retrain_ids(f.sq, B.cls_index("rocket_soldier"))
	t.check(no[0] == [f.men[0]], "called down he counts (%s)" % [no])
	scr.queue_free()
	var g := RC._scene(t)
	if g.is_empty():
		return
	var c = g.s.colony
	if c.mil == null:
		c.mil = CA.new()
	for u in g.men:
		var r: Array = [B.cls_index("rifleman"), 0, 0, -1, {"id": 9000 + u}]
		CA._pad_rec(r)
		c.mil.sol[u] = r
	scr = AS.new()._screen(t, g.s)
	no = scr._retrain_ids(g.sq, B.cls_index("trooper"))
	t.check((no[0] as Array).is_empty() and String(no[1]).contains("aboard"), "men on a landing craft do not count (%s)" % [no])
	scr.queue_free()
