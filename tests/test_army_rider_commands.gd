extends RefCounted
## A soldier aboard a landing craft is off the map (no hash cell, no tile count): the commands that take soldier ids
## or squads must leave him where he is. garrison and retrain did not ask; discharge, army_order and ungarrison did.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const CA = preload("res://sim/colony_army.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const D2 = preload("res://tests/test_army_wire_defences2.gd")

const SEED := 5151

## A game with an own watchtower, a beached landing craft two tiles from it, two riflemen aboard and a third on the
## ground beside it: {s, at (tower tile), craft, men (aboard), dry, sq (the men's squad)}; {} = no room.
static func _scene(t) -> Dictionary:
	var s = D2._solo(SEED)
	var at: Vector2i = D2._free_block(s, s.colony, 7, 3)
	if at.x < 0:
		t.check(false, "no free 7 x 3 block")
		return {}
	at.y += 1
	D2._apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	var a = s.army
	var fac: int = AD.player_faction(0)
	var csq: int = a.squads.create(fac)
	var isq: int = a.squads.create(fac)
	var dsq: int = a.squads.create(fac)
	var c: int = _put(a, "landing_craft", fac, at.x + 2, at.y, csq)
	var men := PackedInt32Array([_put(a, "rifleman", fac, at.x + 3, at.y, isq), _put(a, "rifleman", fac, at.x + 3, at.y + 1, isq)])
	var dry: int = _put(a, "rifleman", fac, at.x + 1, at.y + 1, dsq)
	t.check(c >= 0 and men[0] >= 0 and men[1] >= 0 and dry >= 0, "fixture: craft and men stand")
	t.check(a.board(c, isq) == 2 and a.ships.riding.has(men[0]) and a.ships.riding.has(men[1]), "fixture: two men aboard")
	return {"s": s, "at": at, "craft": c, "men": men, "dry": dry, "sq": isq}

static func _put(a, kind: String, fac: int, tx: int, ty: int, sq: int) -> int:
	return a.spawn(kind, fac, posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)

static func _sorted(d: Dictionary) -> Array:
	var ks: Array = d.keys()
	ks.sort()
	var out: Array = []
	for k in ks:
		out.append([k, d[k]])
	return out

## What a rider's place is made of: cargo, state, tile, tile counts.
static func _place(s, c: int, men: PackedInt32Array) -> Array:
	var a = s.army
	var out: Array = [Array(a.ships.cargo.get(c, PackedInt32Array())), _sorted(a.occ), _sorted(a._mix)]
	for u in men:
		out.append([a.is_live(u), int(a.ships.riding.get(u, -1)), int(a.state[u]), int(a.tk[u]), int(a.rng[u]), s.defences.garrison_tower(u)])
	return out

## A friend who joins now counts the tiles as we do, and both games are the same 200 ticks later.
static func _joins_alike(t, s, what: String) -> void:
	var copy = D2._roundtrip(t, s, what)
	t.check(_sorted(copy.army.occ) == _sorted(s.army.occ) and _sorted(copy.army._mix) == _sorted(s.army._mix), what + ": a friend who joins counts the tiles alike")
	for i in 200:
		s.step()
		copy.step()
	t.check(_sorted(copy.army.occ) == _sorted(s.army.occ), what + ": tile counts alike 200 ticks later")
	t.check(copy.state_hash() == s.state_hash(), what + ": same hash 200 ticks later")

func test_rider_garrison_refused(t) -> void:
	var f := _scene(t)
	if f.is_empty():
		return
	var s = f.s
	var before := _place(s, f.craft, f.men)
	var ne: int = s.events.size()
	D2._apply_now(s, [Commands.garrison(0, f.at.x, f.at.y, [f.men[0]])])
	t.check(s.defences.garrison_tower(f.men[0]) < 0, "a man aboard does not climb into the tower")
	t.check(_place(s, f.craft, f.men) == before, "cargo, state, tile and tile counts stay")
	t.check(s.events.size() == ne + 1 and D2._last_event(s).contains("that soldier is on a ship"), "told why (%s)" % D2._last_event(s))
	_joins_alike(t, s, "after a refused rider")

func test_rider_refused_the_man_ashore_climbs_in(t) -> void:
	var f := _scene(t)
	if f.is_empty():
		return
	var s = f.s
	D2._apply_now(s, [Commands.garrison(0, f.at.x, f.at.y, [f.men[0], f.dry])])
	t.check(s.defences.garrison_tower(f.dry) >= 0, "the man ashore is in the tower")
	t.check(s.defences.garrison_tower(f.men[0]) < 0 and s.army.ships.riding.has(f.men[0]), "the man aboard stays aboard")
	_joins_alike(t, s, "one in, one aboard")

func test_rider_ashore_again_may_climb_in(t) -> void:
	var f := _scene(t)
	if f.is_empty():
		return
	var s = f.s
	s.army._sland(f.men[0])
	D2._apply_now(s, [Commands.garrison(0, f.at.x, f.at.y, [f.men[0]])])
	t.check(s.defences.garrison_tower(f.men[0]) >= 0, "set ashore, he climbs in (%s)" % D2._last_event(s))

func test_rider_other_commands_leave_him(t) -> void:
	var f := _scene(t)
	if f.is_empty():
		return
	var s = f.s
	var before := _place(s, f.craft, f.men)
	for op in ["move", "engage", "hold", "retreat", "stop"]:
		D2._apply_now(s, [Commands.army_order(0, [f.sq], op, f.at.x + 5, f.at.y)])
		t.check(_place(s, f.craft, f.men) == before, "%s: a man aboard stays aboard" % op)
	D2._apply_now(s, [Commands.ungarrison(0, [f.men[0]])])
	t.check(_place(s, f.craft, f.men) == before, "ungarrison: nothing changes")
	t.check(s.army.discharge_block(f.men[0]) != "", "discharge asks")
	_joins_alike(t, s, "after orders to a squad aboard")
