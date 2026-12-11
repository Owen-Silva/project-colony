extends RefCounted
## Lane v021-qol2 part 2: digging stumps out on purpose (Defs.DIG). The hero by hand ("gather" on a stump), a target
## order, a "stumps" work area: the tile becomes plain ground, the stump's regrowth is cancelled, 1 log comes out.
## Woodcutters, chop and clear areas never dig a stump.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Orders = preload("res://sim/orders.gd")
const T = Defs.Terrain
const R = Defs.Res

const SEED := 4242

func _new_sim(seed: int = SEED):
	var s = Sim.new()
	s.new_game(seed)
	return s

static func _at(s, dx: int, dy: int) -> Vector2i:
	var h: Vector2i = s.colony.home
	return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)

static func _clear(s, dx0: int, dy0: int, dx1: int, dy1: int) -> void:
	for dy in range(dy0, dy1 + 1):
		for dx in range(dx0, dx1 + 1):
			var p := _at(s, dx, dy)
			if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
				s.world.set_tile(p.x, p.y, T.GRASS)

## A stump at crate + each offset, with the regrowth a felled tree leaves (skips building tiles).
static func _stumps(s, offs: Array) -> Array:
	var out: Array = []
	for off in offs:
		var p := _at(s, off.x, off.y)
		var tk := Defs.tkey(p.x, p.y)
		if not s.world.blocked.has(tk):
			s.world.set_tile(p.x, p.y, T.STUMP)
			s.colony.regrow[tk] = [s.tick + Defs.STUMP_REGROW_TICKS, T.STUMP, T.FOREST]
			out.append(p)
	return out

static func _ids(s) -> Array:
	var out: Array = []
	for a in s.colony.agents:
		out.append(int(a.id))
	out.sort()
	return out

static func _until(s, max_ticks: int, f: Callable) -> int:
	for i in max_ticks:
		s.step()
		if f.call():
			return i + 1
	return -1

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

static func _count(s, tiles: Array, terrain: int) -> int:
	var n := 0
	for p in tiles:
		if s.world.tile(p.x, p.y) == terrain:
			n += 1
	return n

static func _place_done(s, kind: String, offs: Array) -> int:
	for off in offs:
		var p := _at(s, off.x, off.y)
		if s.placement_error(kind, p.x, p.y) == "":
			var id: int = s.colony.place(kind, p.x, p.y)
			s.colony.debug_complete(id)
			return id
	return 0

# --- the hero digs a stump ------------------------------------------------------------------------

func test_qol2_hero_digs_stump(t) -> void:
	var s = _new_sim()
	_clear(s, -8, -6, 8, 6)
	var h: Vector2i = s.hero_tile()
	var p := Vector2i(posmod(h.x + 2, Defs.WORLD_W), h.y)
	var tk := Defs.tkey(p.x, p.y)
	s.world.set_tile(p.x, p.y, T.STUMP)
	s.colony.regrow[tk] = [s.tick + Defs.STUMP_REGROW_TICKS, T.STUMP, T.FOREST]
	t.check(s.hero_step(p) == "cut", "a stump is not a hero step (got '%s')" % s.hero_step(p))
	var logs0: int = s.pack_count(R.LOGS)
	s.enqueue(Commands.gather(s.tick, p.x, p.y))
	var n := _until(s, 400, func(): return s.hero_gather < 0 and s.tick > 2)
	t.check(n > 0, "the hero's dig never ended")
	t.check(s.world.tile(p.x, p.y) == T.GRASS, "the dug tile is %d, want plain ground %d" % [s.world.tile(p.x, p.y), T.GRASS])
	t.check(not s.colony.regrow.has(tk), "the dug stump still has a regrowth entry")
	t.check(s.pack_count(R.LOGS) == logs0 + int(Defs.DIG[T.STUMP][1]), "logs in the pack %d, want %d" % [s.pack_count(R.LOGS), logs0 + int(Defs.DIG[T.STUMP][1])])
	t.check(s.colony.ground.get_pile(tk) == null, "the root's log was left on the ground")
	t.check(n <= int(Defs.DIG[T.STUMP][3]) + 4, "the dig took %d ticks, want about 2 s (%d)" % [n, int(Defs.DIG[T.STUMP][3])])
	# Save and load: same hash, and the regrowth stays cancelled.
	var l = Sim.new()
	var err := SaveSystem.from_json(SaveSystem.to_json(s, 1), l)
	t.check(err == "", "the save after a dig failed to load: " + err)
	t.check(l.state_hash() == s.state_hash(), "the hash differs across save/load after a dig")
	for i in 300:
		s.step()
		l.step()
	t.check(l.state_hash() == s.state_hash(), "a loaded save drifts from the original after a dig")
	t.check(not l.colony.regrow.has(tk) and l.world.tile(p.x, p.y) == T.GRASS, "the loaded save brought the stump back")

## A tree the hero fells leaves a stump; digging that one cancels the real regrowth entry.
func test_qol2_hero_fell_then_dig(t) -> void:
	var s = _new_sim()
	_clear(s, -8, -6, 8, 6)
	var h: Vector2i = s.hero_tile()
	var p := Vector2i(posmod(h.x + 2, Defs.WORLD_W), h.y)
	var tk := Defs.tkey(p.x, p.y)
	s.world.set_tile(p.x, p.y, T.FOREST)
	s.enqueue(Commands.gather(s.tick, p.x, p.y))
	var n := _until(s, 600, func(): return s.hero_gather < 0 and s.tick > 2)
	t.check(n > 0 and s.world.tile(p.x, p.y) == T.STUMP, "the felled tree left no stump")
	t.check(s.colony.regrow.has(tk), "the felled tree has no regrowth entry")
	s.enqueue(Commands.gather(s.tick, p.x, p.y))
	n = _until(s, 400, func(): return s.hero_gather < 0 and s.world.tile(p.x, p.y) != T.STUMP)
	t.check(n > 0 and s.world.tile(p.x, p.y) == T.GRASS, "the second click did not dig the stump out")
	t.check(not s.colony.regrow.has(tk), "the felled tree's regrowth survived the dig")

# --- a colonist order digs a stump ----------------------------------------------------------------

func test_qol2_target_order_digs_stump(t) -> void:
	var s = _new_sim()
	_clear(s, -6, -6, 9, 6)
	var p: Vector2i = _stumps(s, [Vector2i(5, 0)])[0]
	var tk := Defs.tkey(p.x, p.y)
	var id: int = _ids(s)[0]
	var made0: int = s.colony.produced[R.LOGS]
	s.enqueue(Commands.order(s.tick, "target", [id], p.x, p.y))
	var n := _until(s, 900, func(): return s.world.tile(p.x, p.y) != T.STUMP)
	t.check(n > 0, "an ordered colonist never dug the stump out")
	t.check(s.world.tile(p.x, p.y) == T.GRASS, "the ordered dig left tile %d" % s.world.tile(p.x, p.y))
	t.check(not s.colony.regrow.has(tk), "the ordered dig left the regrowth entry")
	t.check(s.colony.produced[R.LOGS] == made0 + int(Defs.DIG[T.STUMP][1]), "the ordered dig produced %d logs" % (s.colony.produced[R.LOGS] - made0))

## A "stumps" work area digs every stump in it; a clear area over stumps and trees fells the trees and leaves every
## stump (so cleared land still regrows, as before).
func test_qol2_stumps_area_and_clear_area(t) -> void:
	var s = _new_sim()
	_clear(s, -6, -6, 9, 6)
	var st: Array = _stumps(s, [Vector2i(4, -1), Vector2i(5, -1), Vector2i(6, -1), Vector2i(4, 1), Vector2i(6, 1)])
	var ids := _ids(s)
	var a := _at(s, 4, -1)
	var b := _at(s, 6, 1)
	s.enqueue(Orders.cmd_area(s.tick, "stumps", a.x, a.y, b.x, b.y, [ids[0], ids[1]]))
	var n := _until(s, 2400, func(): return _count(s, st, T.STUMP) == 0)
	t.check(n > 0, "a stumps area left %d of %d stumps" % [_count(s, st, T.STUMP), st.size()])
	t.check(_count(s, st, T.GRASS) == st.size(), "a stumps area left something other than ground")
	for p in st:
		t.check(not s.colony.regrow.has(Defs.tkey(p.x, p.y)), "a dug stump kept its regrowth")
	# A clear area (and a chop area) never digs stumps.
	var s2 = _new_sim()
	_clear(s2, -6, -6, 9, 6)
	var st2: Array = _stumps(s2, [Vector2i(4, -1), Vector2i(6, -1), Vector2i(5, 1)])
	for off in [Vector2i(5, -1), Vector2i(4, 1)]:
		var q := _at(s2, off.x, off.y)
		s2.world.set_tile(q.x, q.y, T.FOREST)
	var ids2 := _ids(s2)
	var a2 := _at(s2, 4, -1)
	var b2 := _at(s2, 6, 1)
	s2.enqueue(Orders.cmd_area(s2.tick, "clear", a2.x, a2.y, b2.x, b2.y, [ids2[0], ids2[1]]))
	_steps(s2, 2400)
	t.check(_count(s2, st2, T.STUMP) == st2.size(), "a clear area dug out %d stumps" % (st2.size() - _count(s2, st2, T.STUMP)))

# --- woodcutters never dig stumps -----------------------------------------------------------------

func test_qol2_woodcutter_never_digs_stump(t) -> void:
	var s = _new_sim()
	_clear(s, -10, -8, 12, 8)
	var wc := _place_done(s, "woodcutter", [Vector2i(-6, -1), Vector2i(-6, 3), Vector2i(8, 3), Vector2i(8, -4)])
	t.check(wc > 0, "test setup: no woodcutter placed")
	var b = s.colony.building(wc)
	var bp: Vector2i = Vector2i(int(b.x), int(b.y))
	var offs: Array = []
	for d in [Vector2i(-2, 0), Vector2i(3, 0), Vector2i(0, -2), Vector2i(0, 3), Vector2i(-2, -2), Vector2i(3, 3)]:
		offs.append(bp - s.colony.home + d)
	var st: Array = _stumps(s, offs)
	t.check(st.size() >= 4, "test setup: only %d stumps by the woodcutter" % st.size())
	s.colony.set_workers(wc, 2)
	_steps(s, 1800)
	t.check(_count(s, st, T.STUMP) == st.size(), "a woodcutter dug out %d stumps" % (st.size() - _count(s, st, T.STUMP)))
	for p in st:
		t.check(s.colony.regrow.has(Defs.tkey(p.x, p.y)), "a stump by the woodcutter lost its regrowth")
