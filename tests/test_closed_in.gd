extends RefCounted
## Lane closed-in: a building put on the last open side of the tile a colonist stands on shut him in for good (every
## town measured had one or two, for weeks). He walks out over the buildings to the nearest open ground he can reach the
## crate from (Colony._climb_out). Pure tests on the real Sim: a painted field of grass by the crate, a gap g of one tile
## with power poles (one tile each) or a generator round it.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Families = preload("res://sim/families.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Hauling = preload("res://sim/hauling.gd")
const TCS = preload("res://tests/test_crew_sail.gd")
const T = Defs.Terrain

const HOUR := Defs.DAY_TICKS / 24
const N4 := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

var _keep: Array = []

## A new game with grass round the crate, 40 of everything: [sim, colony, gap tile].
func _field(gap := Vector2i(10, 6), seam := false) -> Array:
	var s = Sim.new()
	if seam:
		s.new_game(77, Defs.WORLD_W - 3, Sim.seam_row(World.new(77), 12, 16))
	else:
		s.new_game(515151)
	_keep.append(s)
	s.step()
	var c = s.colony
	for y in range(c.home.y - 12, c.home.y + 19):
		for x in range(c.home.x - 8, c.home.x + 27):
			var p := Vector2i(posmod(x, Defs.WORLD_W), y)
			s.world.tile(p.x, p.y)
			if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
				s.world.set_tile(p.x, p.y, T.GRASS)
	c._reach_memo.clear()
	for r in c.stock.size():
		c.stock[r] = maxi(int(c.stock[r]), 40)
	return [s, c, Vector2i(posmod(c.home.x + gap.x, Defs.WORLD_W), c.home.y + gap.y)]

static func _tile(c, a: Dictionary) -> Vector2i:
	return c._agent_tile(a)

static func _to(p: Vector2i, d: Vector2i) -> Vector2i:
	return Vector2i(posmod(p.x + d.x, Defs.WORLD_W), p.y + d.y)

## The nth grown-up, no job and nothing in hand, on tile q. (Typed: its last `return null` made the parser take every
## caller's colonist for null.)
func _stand(c, q: Vector2i, nth := 0) -> Variant:
	for a in c.agents:
		if a.down or int(a.get("ls", 0)) == Families.CHILD:
			continue
		if nth > 0:
			nth -= 1
			continue
		c._release(a)
		a.x = q.x * Defs.SUB + Defs.SUB / 2
		a.y = q.y * Defs.SUB + Defs.SUB / 2
		a.px = a.x
		a.py = a.y
		a.path = []
		a.task = {}
		a.b = 0
		a.carry = -1
		a.amt = 0
		a.wait = 0
		return a
	return null

## Power poles on the given sides of q; `built` of them finished, the others stay sites. [building ids]
static func _poles(c, q: Vector2i, sides: Array, built: int) -> Array:
	var ids := []
	for d: Vector2i in sides:
		var p := _to(q, d)
		var id: int = c.place_checked("power_pole", p.x, p.y)
		ids.append(id)
		if ids.size() <= built:
			c.debug_complete(id)
	return ids

## Are all four sides of his tile closed? (the test's own look: the old rule's file has none)
static func _closed(c, a: Dictionary) -> bool:
	for d: Vector2i in N4:
		var p := _to(_tile(c, a), d)
		if c.world.passable(p.x, p.y):
			return false
	return true

## May he walk to the crate from here?
static func _home_way(c, a: Dictionary) -> bool:
	var p := _tile(c, a)
	return c.world.passable(p.x, p.y) and Pathfind.find(c.world, p, c._ring_goals(c.buildings[0]), c.home) != null

## Steps until he stands on open ground with a way to the crate, at most `ticks`: the ticks it took, -1 = never.
static func _until_out(s, c, a: Dictionary, ticks: int) -> int:
	for i in ticks:
		s.step()
		if a.path.is_empty() and _home_way(c, a):
			return i + 1
	return -1

func _out(t, s, c, a: Dictionary, what: String, ticks: int = HOUR) -> int:
	var n := _until_out(s, c, a, ticks)
	t.check(n > 0, "%s: out within %d ticks (stands on %s, task %s, pf %d, wait %d)" % [what, ticks, _tile(c, a), a.task, int(a.get("pf", 0)), int(a.wait)])
	return n

func test_closed_in_last_building(t) -> void:
	var f := _field()
	var s = f[0]
	var c = f[1]
	var g: Vector2i = f[2]
	_poles(c, g, [N4[0], N4[1], N4[2]], 3)
	var a = _stand(c, g)
	t.check(_home_way(c, a), "three sides built: the way is open")
	var last: int = _poles(c, g, [N4[3]], 1)[0]
	t.check(_closed(c, a), "the last side built: shut in")
	var far := 0
	var x0 := int(a.x)
	var y0 := int(a.y)
	var n := -1
	for i in HOUR:
		s.step()
		far = maxi(far, absi(int(a.x) - x0) + absi(int(a.y) - y0))
		x0 = int(a.x)
		y0 = int(a.y)
		if a.path.is_empty() and _home_way(c, a):
			n = i + 1
			break
	t.check(n > 0, "out within one game hour (stands on %s, task %s, wait %d)" % [_tile(c, a), a.task, int(a.wait)])
	t.check(far > 0 and far <= Defs.SUB / 2, "he walks, no jump: at most %d of a tile's %d in one tick" % [far, Defs.SUB])
	t.check(c.building(last) != null and c.building(last).done, "the building stays")
	var site: int = c.place_checked("storage", posmod(c.home.x + 18, Defs.WORLD_W), c.home.y)
	var work := ""
	for i in 4 * HOUR:
		s.step()
		var k := String(a.task.get("k", ""))
		if k != "" and k != "wander" and k != "shelter":
			work = k
			break
	t.check(site > 0 and work != "", "he works again (%s)" % work)

func test_closed_in_sites_all_round(t) -> void:
	var f := _field()
	var a = _stand(f[1], f[2])
	_poles(f[1], f[2], N4, 0)
	t.check(_closed(f[1], a), "sites on all four sides: shut in")
	_out(t, f[0], f[1], a, "four sites")

func test_closed_in_keeps_his_load(t) -> void:
	var f := _field()
	var a = _stand(f[1], f[2])
	_poles(f[1], f[2], N4, 4)
	for r in f[1].stock.size():        # (the field's 40 of everything overfill the crate: see the next test)
		f[1].stock[r] = 0
	a.carry = Defs.Res.LOGS
	a.amt = 3
	t.check(f[1].room_for(Defs.Res.LOGS) >= 3, "the crate has room for his logs (%d)" % f[1].room_for(Defs.Res.LOGS))
	_out(t, f[0], f[1], a, "with a load")
	t.check(int(a.carry) == Defs.Res.LOGS and int(a.amt) == 3, "his 3 logs are still in his hands (%d of %d)" % [int(a.amt), int(a.carry)])

## The store is full and nobody wants logs: he sets them down where he stands, as everywhere in the game, and then walks
## out. They lie in the gap: none is lost.
func test_closed_in_full_store_sets_load_down(t) -> void:
	var f := _field()
	var a = _stand(f[1], f[2])
	_poles(f[1], f[2], N4, 4)
	a.carry = Defs.Res.LOGS
	a.amt = 3
	t.check(f[1].room_for(Defs.Res.LOGS) == 0, "no room for logs (%d)" % f[1].room_for(Defs.Res.LOGS))
	_out(t, f[0], f[1], a, "with a load, store full")
	var p = f[1].ground.get_pile(Defs.tkey(f[2].x, f[2].y))
	t.check(int(a.carry) == -1 and p != null and int(p[Hauling.K]) == Defs.Res.LOGS and int(p[Hauling.N]) == 3, "his 3 logs lie in the gap (%s)" % [p])

## A save made by the game before this rule: weeks of failed searches, a long wait. No new key: it frees him by itself.
func test_closed_in_old_save(t) -> void:
	var f := _field()
	var a = _stand(f[1], f[2])
	_poles(f[1], f[2], N4, 4)
	a["pf"] = 3690
	a.wait = 600
	var id := int(a.id)
	var s2 = Sim.new()
	_keep.append(s2)
	s2.from_dict(JSON.parse_string(JSON.stringify(f[0].to_dict())))
	var b: Variant = null
	for x in s2.colony.agents:
		if int(x.id) == id:
			b = x
	t.check(b != null and _closed(s2.colony, b) and int(b.get("pf", 0)) == 3690, "loaded, shut in, 3690 failed searches")
	if b != null:
		_out(t, s2, s2.colony, b, "old save", 2 * HOUR)
		t.check(not b.has("pf"), "the count of failed searches is gone")

## Saved in the middle of the climb, on top of a building: the loaded game goes the same way as the one that ran on.
func test_closed_in_saved_on_the_way(t) -> void:
	var f := _field()
	var s = f[0]
	var c = f[1]
	var a = _stand(c, f[2])
	_poles(c, f[2], N4, 4)
	var on := false
	for i in HOUR:
		s.step()
		var p := _tile(c, a)
		if not s.world.passable(p.x, p.y):
			on = true
			break
	t.check(on, "he is on top of a building")
	var s2 = Sim.new()
	_keep.append(s2)
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	for i in 200:
		s.step()
		s2.step()
	t.check(s.state_hash() == s2.state_hash(), "200 ticks later both games are equal")
	t.check(on and _home_way(c, a), "and he is out")
	for b in s2.colony.agents:
		if int(b.id) == int(a.id):
			t.check(_home_way(s2.colony, b), "in the loaded game too")

func test_closed_in_two_in_one_gap(t) -> void:
	var f := _field()
	var a = _stand(f[1], f[2])
	var b = _stand(f[1], f[2], 1)
	_poles(f[1], f[2], N4, 4)
	_out(t, f[0], f[1], a, "the first")
	_out(t, f[0], f[1], b, "the second")

## Ten or more in one gap: at most one look for a way out per tick, everybody gets his turn. [sim, colony, gap, people]
func _crowd(t) -> Array:
	var f := _field()
	f[1].add_colonists(7)
	var l: Array = []
	for i in f[1].agents.size():
		var a = _stand(f[1], f[2], i)
		if a != null:
			l.append(a)
	t.check(l.size() >= 10, "%d people in the gap" % l.size())
	return [f[0], f[1], f[2], l]

func test_closed_in_crowd_gets_out_one_by_one(t) -> void:
	var f := _crowd(t)
	var s = f[0]
	_poles(f[1], f[2], N4, 4)
	var s2: Variant = null
	var most := 0
	var first := {}
	for i in HOUR:
		s.step()
		if s2 != null:
			s2.step()
		var n := 0
		for a in f[3]:
			if not first.has(a.id) and String(a.task.get("s", "")) == "out":
				first[a.id] = i
				n += 1
		most = maxi(most, n)
		if s2 == null and first.size() == 3:   # saved while the others still wait for their turn
			s2 = Sim.new()
			_keep.append(s2)
			s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(most == 1, "at most one starts his way out per tick (%d)" % most)
	t.check(first.size() == f[3].size(), "all %d got their turn (%d, ticks %s)" % [f[3].size(), first.size(), first.values()])
	t.check(s2 != null and s.state_hash() == s2.state_hash(), "saved in the middle of the queue: both games equal")
	var home := 0
	for a in f[3]:
		home += 1 if _tile(f[1], a) != f[2] else 0
	t.check(home == f[3].size(), "all out of the gap (%d)" % home)

func test_closed_in_crowd_looks_one_by_one(t) -> void:
	var f := _crowd(t)
	var s = f[0]
	var c = f[1]
	var g: Vector2i = f[2]
	for y in range(-3, 4):
		for x in range(-3, 4):
			if Vector2i(x, y) != Vector2i.ZERO and Vector2i(x, y) != N4[0]:
				var p := _to(g, Vector2i(x, y))
				s.world.set_tile(p.x, p.y, T.WATER)
	_poles(c, g, [N4[0]], 1)
	c._reach_memo.clear()
	var most := 0
	var looks := {}
	for i in 2 * HOUR:
		s.step()
		var n := 0
		for a in f[3]:
			if int(a.wait) == 600:         # set this tick: he looked in vain
				n += 1
				looks[a.id] = int(looks.get(a.id, 0)) + 1
		most = maxi(most, n)
	t.check(most == 1, "at most one looks per tick, the first time and later (%d)" % most)
	t.check(looks.size() == f[3].size() and looks.values().min() >= 2, "everybody looked, and again later (%s)" % [looks.values()])

## A gap of two tiles: no side test sees it, his failed searches do (Colony.PF_HOME).
func test_closed_in_gap_of_two(t) -> void:
	var f := _field()
	var g: Vector2i = f[2]
	var g2 := _to(g, Vector2i(1, 0))
	var a = _stand(f[1], g)
	_poles(f[1], g, [N4[1], N4[2], N4[3]], 3)
	_poles(f[1], g2, [N4[0], N4[2], N4[3]], 3)
	t.check(not _closed(f[1], a) and not _home_way(f[1], a), "one side open, no way home")
	_out(t, f[0], f[1], a, "gap of two", 6 * HOUR)

func test_closed_in_at_the_seam(t) -> void:
	for x: int in [0, Defs.WORLD_W - 1]:
		var f := _field(Vector2i(0, 7), true)
		var g := Vector2i(x, int(f[2].y))
		var a = _stand(f[1], g)
		_poles(f[1], g, N4, 4)
		_out(t, f[0], f[1], a, "gap at column %d" % x)

func test_closed_in_child(t) -> void:
	var f := _field()
	var a = _stand(f[1], f[2])
	a["ls"] = Families.CHILD
	_poles(f[1], f[2], N4, 4)
	_out(t, f[0], f[1], a, "a child")

func test_closed_in_at_night(t) -> void:
	var f := _field()
	var s = f[0]
	var c = f[1]
	var night := false
	for i in Defs.DAY_TICKS:
		s.step()
		var n := 0
		for x in c.agents:
			n += 1 if String(x.task.get("k", "")) == "shelter" else 0
		if n * 2 > c.agents.size():
			night = true
			break
	t.check(night, "the evening call")
	var a = _stand(c, f[2])
	_poles(c, f[2], N4, 4)
	_out(t, s, c, a, "at night")

## Shut in by the building he works in. `fuel` full: he only waits by it and never tries a walk (pf 0), as the power
## station workers of town 2 did for 13 days.
func _stoker(t, fuel: bool) -> void:
	var f := _field()
	var s = f[0]
	var c = f[1]
	var g: Vector2i = f[2]
	var id: int = c.place_checked("coal_generator", posmod(g.x + 1, Defs.WORLD_W), g.y)
	c.debug_complete(id)
	var a = _stand(c, g)
	a.b = id
	_poles(c, g, [N4[1], N4[2], N4[3]], 3)
	t.check(_closed(c, a) and c._ring_goals(c.building(id)).has(Defs.tkey(g.x, g.y)), "shut in beside his own generator")
	var n := -1
	var pf := 0
	for i in HOUR:
		if fuel:
			c.building(id)["fuel"] = Defs.GEN_FUEL_MAX
		s.step()
		pf = maxi(pf, int(a.get("pf", 0)))
		if a.path.is_empty() and _home_way(c, a):
			n = i + 1
			break
	t.check(n > 0, "out within one game hour (task %s, pf %d, wait %d)" % [a.task, int(a.get("pf", 0)), int(a.wait)])
	t.check(int(a.b) == id, "still his job")
	if fuel:
		t.check(pf == 0, "without one failed search (%d)" % pf)

func test_closed_in_by_his_own_work(t) -> void:
	_stoker(t, false)

func test_closed_in_worker_who_never_walks(t) -> void:
	_stoker(t, true)

## No way out: he stays, and asks seldom. `make` closes the sides of g.
func _stays(t, what: String, make: Callable) -> void:
	var f := _field()
	var s = f[0]
	var c = f[1]
	var g: Vector2i = f[2]
	var a = _stand(c, g)
	make.call(s, c, g)
	c._reach_memo.clear()
	var asks := 0
	var w := int(a.wait)
	var moved := false
	for i in 4 * HOUR:
		s.step()
		asks += 1 if int(a.wait) > w else 0
		w = int(a.wait)
		moved = moved or _tile(c, a) != g
	t.check(not moved, "%s: he stays in the gap (stands on %s)" % [what, _tile(c, a)])
	print("closed_in %s: %d looks in %d ticks" % [what, asks, 4 * HOUR])
	if c.world.blocked.has(Defs.tkey(_to(g, N4[0]).x, g.y)) and what.begins_with("a pole"):
		t.check(asks <= 4 * HOUR / 600 + 2, "%s: he looks at most every 600 ticks (%d looks)" % [what, asks])

func test_closed_in_not_over_water(t) -> void:
	_stays(t, "a pole on an islet", func(s, c, g):
		for y in range(-3, 4):
			for x in range(-3, 4):
				if Vector2i(x, y) != Vector2i.ZERO and Vector2i(x, y) != N4[0]:
					var p := _to(g, Vector2i(x, y))
					s.world.set_tile(p.x, p.y, T.WATER)
		_poles(c, g, [N4[0]], 1))

func test_closed_in_not_over_walls(t) -> void:
	_stays(t, "walls", func(_s, c, g):
		for d: Vector2i in N4:
			c.wall_block(_to(g, d).x, g.y + d.y, true))

func test_closed_in_not_over_strangers(t) -> void:
	_stays(t, "buildings of another colony", func(s, _c, g):
		for d: Vector2i in N4:
			var p := _to(g, d)
			s.world.blocked[Defs.tkey(p.x, p.y)] = 999999)

## A shared world, shut in half by his own town's poles and half by a friend's: only over his own town's.
func _friend(t) -> Array:
	var f := _field()
	var c2: Variant = null
	if f[0].add_player("Ada", "Ada's folk", 1) != null:
		c2 = f[0].players[1].colony
	t.check(c2 != null and c2 != f[1], "a second town in the world")
	return [f[0], f[1], f[2], c2]

func test_closed_in_half_by_a_friend(t) -> void:
	var f := _friend(t)
	var s = f[0]
	var c = f[1]
	var g: Vector2i = f[2]
	if f[3] == null:
		return
	var a = _stand(c, g)
	_poles(f[3], g, [N4[1], N4[3]], 2)      # the friend's: west and north, the way to the crate
	_poles(c, g, [N4[0], N4[2]], 2)
	t.check(_closed(c, a), "shut in, half by a friend")
	var over := false
	var n := -1
	for i in HOUR:
		s.step()
		var p := _tile(c, a)
		var k := int(s.world.blocked.get(Defs.tkey(p.x, p.y), 0))
		over = over or (k != 0 and c.building(k) == null)
		if a.path.is_empty() and _home_way(c, a):
			n = i + 1
			break
	t.check(n > 0, "out within one game hour (task %s, wait %d)" % [a.task, int(a.wait)])
	t.check(not over, "never over the friend's buildings")

## His own pole leads only to the friend's: no way out. He stays and asks seldom.
func test_closed_in_by_a_friend_for_good(t) -> void:
	var f := _friend(t)
	var s = f[0]
	var c = f[1]
	var g: Vector2i = f[2]
	if f[3] == null:
		return
	var a = _stand(c, g)
	_poles(f[3], g, [N4[1], N4[2], N4[3]], 3)
	_poles(c, g, [N4[0]], 1)
	_poles(f[3], _to(g, N4[0]), [N4[0], N4[2], N4[3]], 3)
	var asks := 0
	var w := int(a.wait)
	var moved := false
	for i in 4 * HOUR:
		s.step()
		asks += 1 if int(a.wait) > w else 0
		w = int(a.wait)
		moved = moved or _tile(c, a) != g
	t.check(not moved, "he stays in the gap (stands on %s)" % _tile(c, a))
	t.check(asks <= 4 * HOUR / 600 + 2, "he looks at most every 600 ticks (%d looks in %d)" % [asks, 4 * HOUR])

## Six building tiles are climbed, seven are not (every tile round the gap stands for one pole).
func test_closed_in_six_tiles(t) -> void:
	for r: int in [6, 7]:
		var f := _field(Vector2i(12, 8))
		var c = f[1]
		var g: Vector2i = f[2]
		var a = _stand(c, g)
		var id: int = _poles(c, g, [N4[0]], 1)[0]
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				var p := _to(g, Vector2i(x, y))
				if p != g and not f[0].world.blocked.has(Defs.tkey(p.x, p.y)):
					f[0].world.blocked[Defs.tkey(p.x, p.y)] = id
		c._reach_memo.clear()
		var n := _until_out(f[0], c, a, HOUR)
		t.check((n > 0) == (r == 6), "%d building tiles: %s" % [r, "out after %d ticks" % n if n > 0 else "stays"])

## On an island he climbs out of the gap onto the island, by its outpost, not over the water.
func test_closed_in_on_an_island(t) -> void:
	var d := TCS.island(616161, false)
	var s = d[0]
	var c = d[1]
	_keep.append(s)
	t.check(int(d[3]) > 0, "outpost site on the island")
	if int(d[3]) <= 0:
		return
	c.debug_complete(int(d[3]))
	var g := _to(d[2], Vector2i(84, 4))
	var a = _stand(c, g)
	_poles(c, g, N4, 4)
	t.check(_closed(c, a), "shut in on the island")
	var out := false
	var x0 := 0
	for i in HOUR:
		s.step()
		var p := _tile(c, a)
		if s.world.passable(p.x, p.y) and p != g:
			out = true
			x0 = posmod(p.x - int(d[2].x), Defs.WORLD_W)
			break
	t.check(out and x0 >= 76 and x0 <= 100, "out of the gap, on the island (column %d)" % x0)

## Beside buildings with one side open the look says no.
func test_closed_in_open_side_is_no_gap(t) -> void:
	var f := _field()
	var a = _stand(f[1], f[2])
	_poles(f[1], f[2], [N4[0], N4[1], N4[2]], 3)
	if not f[1].has_method("_shut_in"):
		t.check(false, "no look at all")
		return
	t.check(not f[1]._shut_in(a), "one side open: not shut in")
	t.check(f[1]._way_out(f[2]).is_empty(), "and no way over the buildings is given")
