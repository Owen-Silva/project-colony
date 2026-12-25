extends RefCounted
## Lane way-out: the advice "build an outpost at ..." names only a place the town can use: it gets there by the rule that
## judges the site, a quarry or mine has a place there, and of a few near places the one with the most to dig. With all the
## land seen and nothing left the words say so, and who sells it. At the most outposts the used-up one is named.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const SD = preload("res://tests/test_stone_dry.gd")
const CW = preload("res://tests/test_coal_way.gd")
const TO = preload("res://tests/test_outposts.gd")
const TW = preload("res://tests/test_words_1222.gd")
const T := Defs.Terrain
const R := Defs.Res
const Z := Vector2i(2, 2)
const LONGEST := 75          # letters of the longest line the way out had before this lane

# --- Helpers ---

static func _loaded(s):
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	return s2

## Steps until the look for rock farther out has its answer.
static func _look(t, s) -> int:
	var c = s.colony
	var n := 0
	while n < 9000 and (not c.rock.has("out") or c.rock.has("look")):
		s.step()
		n += 1
	t.check(n < 9000, "the look ends: %s" % [c.rock])
	return n

## The next day's look, to its end.
static func _day(t, s) -> int:
	s.tick = (s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	SD._steps(s, 35)
	return _look(t, s)

static func _ox(c) -> Vector2i:
	return Vector2i(int(c.rock.get("ox", -1)), int(c.rock.get("oy", -1)))

## The stone an outpost at p takes in.
static func _stone(c, p: Vector2i) -> int:
	var n := 0
	for i in 4:
		n += c._claim_stone(p, i, c._explore())
	return n

## The ground from home to p and 40 tiles round both is open: water and mountains become gravel.
static func _open(s, p: Vector2i) -> void:
	var h: Vector2i = s.colony.home
	var dx := Defs.wrap_dx(p.x, h.x)
	for y in range(mini(h.y, p.y) - 40, maxi(h.y, p.y) + 41):
		for x in range(mini(0, dx) - 40, maxi(0, dx) + 41):
			var q := Vector2i(posmod(h.x + x, Defs.WORLD_W), y)
			if not Defs.is_passable(s.world.tile(q.x, q.y)):
				s.world.set_tile(q.x, q.y, T.GRAVEL)

## A room of open ground (27 x 20 tiles) round p in a mountain. The one way out leaves it on the side away from home,
## through six rows one tile wide: the walk to it is over 150 tiles longer than it looks, so the search from home goes
## over nearly all the open ground first.
static func _maze(s, p: Vector2i) -> void:
	var a := 1 if p.y >= s.colony.home.y else -1
	SD._fill(s, p.x - 18, p.y - 24, p.x + 18, p.y + 24, T.GRAVEL)
	_rows(s, p, a, -15, 15, -15, 19, T.MOUNTAIN)
	_rows(s, p, a, -13, 13, -13, 6, T.GRAVEL)
	for j in 6:
		_rows(s, p, a, -13, 13, 8 + 2 * j, 8 + 2 * j, T.GRAVEL)
	for j in 7:
		var gap := -13 if j % 2 == 0 else 13
		_rows(s, p, a, gap, gap, 7 + 2 * j, 7 + 2 * j, T.GRAVEL)
	s.colony._reach_memo.clear()

static func _rows(s, p: Vector2i, a: int, x0: int, x1: int, y0: int, y1: int, kind: int) -> void:
	SD._fill(s, p.x + x0, p.y + mini(a * y0, a * y1), p.x + x1, p.y + maxi(a * y0, a * y1), kind)

## A dry town whose people have seen all the land as far as it looks, and no rock left in it.
static func _seen_town(t):
	var s = SD._dry_town(t, 0).s
	var h: Vector2i = s.colony.home
	SD._clear(s, h, s.colony.OUT_R + 60)
	s.player(0).explore.reveal_disc(s.world, h.x, h.y, 260)
	s.colony._reach_memo.clear()
	return s

static func _fits(t, w: String) -> void:
	t.check(w.length() <= LONGEST, "%d letters: '%s'" % [w.length(), w])

## Begun outposts far away until the town may have no more. Returns the most it may have.
static func _fill_up(c) -> int:
	var i := 0
	while not TO.Outp.at_cap(c) and i < 20:
		c._add_building(c._new_building("outpost", posmod(c.home.x + 400 + 100 * i, Defs.WORLD_W), c.home.y))
		i += 1
	return c.op_count()

# --- 1: a place the town gets to ---

func test_too_long_a_way_is_not_named(t) -> void:
	var s = SD._dry_town(t, 0).s
	var c = s.colony
	var a := 1 if c.home.y + 200 < Defs.WORLD_H else -1
	var p := Vector2i(posmod(c.home.x + 104, Defs.WORLD_W), c.home.y + a * 104)
	_open(s, p)
	SD._clear(s, p, 90)
	_maze(s, p)
	t.check(SD._paint(s, p, 60) >= 56, "rock in the room")
	s.player(0).explore.reveal_disc(s.world, p.x, p.y, 30)
	c._reach_memo.clear()
	t.check(not c._cut_off(p.x, p.y, Z) and TO.Outp.site_reach_error(c, "outpost", p.x, p.y, Z) == "", "there is a way, if a long one")
	t.check(not c._site_way(p, Z), "too long for the rule that judges a site")
	_look(t, s)
	t.check(int(c.rock.out) == 0 and not c.rock.has("ox"), "not named: %s, room at %s" % [c.rock, p])
	t.check(c.way_out(R.STONE) == SD.GO, "'%s'" % c.way_out(R.STONE))
	c.tech.done["logistics"] = true
	TW._set_town(c, R.LOGS, 300)
	TW._set_town(c, R.STONE, 100)
	t.check(c.place("outpost", p.x, p.y) > 0, "it could be placed: '%s'" % c.placement_error("outpost", p.x, p.y))
	t.check(SD._count(s, "Colonists can't find a way to that outpost") == 1, "but nobody would get there: %s" % SD._said(s))

## What the look takes for reached is reached by the rule that judges a site, and asking costs LOOK_NODES at most: beside
## home nothing, in the maze (too long a way) no more either.
func test_asking_for_a_way_is_cheap_and_never_wrong(t) -> void:
	var s = SD._dry_town(t, 0).s
	var c = s.colony
	var yes := 0
	var asked := 0
	var top := 0
	for d in [24, 60, 96, 128, 150, 170]:
		for u: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
			var p := Vector2i(posmod(c.home.x + u.x * d, Defs.WORLD_W), c.home.y + u.y * d)
			if p.y < 4 or p.y > Defs.WORLD_H - 6 or not s.world.passable(p.x, p.y) or c._cut_off(p.x, p.y, Z):
				continue
			asked += 1
			var n0: int = Pathfind.expanded_total
			var got: bool = c._site_way(p, Z)
			top = maxi(top, Pathfind.expanded_total - n0)
			if got:
				yes += 1
				t.check(_full(c, p) != null, "%d tiles off at %s: the site's rule finds the way too" % [d, p])
	t.check(asked >= 12 and yes * 4 >= asked * 3, "most of the places one gets to count as reached: %d of %d" % [yes, asked])
	var q := Vector2i(posmod(c.home.x + 104, Defs.WORLD_W), c.home.y + (1 if c.home.y + 200 < Defs.WORLD_H else -1) * 104)
	_open(s, q)
	_maze(s, q)
	var n1: int = Pathfind.expanded_total
	t.check(not c._cut_off(q.x, q.y, Z) and not c._site_way(q, Z), "the maze: too long a way")
	top = maxi(top, Pathfind.expanded_total - n1)
	t.check(top <= c.LOOK_NODES + 1, "the dearest question opened %d nodes" % top)
	t.check(_full(c, q) == null, "the site's rule finds none there either")
	t.check(Pathfind.last_expanded > 3 * c.LOOK_NODES, "after %d nodes" % Pathfind.last_expanded)

## The look's own search leaves the people's walks of that tick alone, and there is one such search a tick at most, however
## many goods are looked for (rock, coal and iron ore here, each at the step that asks for the way into the maze).
func test_a_look_takes_no_walk_from_the_people(t) -> void:
	var s = SD._dry_town(t, 0).s
	var c = s.colony
	var p := Vector2i(posmod(c.home.x + 104, Defs.WORLD_W), c.home.y + (1 if c.home.y + 200 < Defs.WORLD_H else -1) * 104)
	_open(s, p)
	SD._clear(s, p, 90)
	_maze(s, p)
	SD._paint(s, p, 60)
	s.player(0).explore.reveal_disc(s.world, p.x, p.y, 30)
	c._reach_memo.clear()
	var n := 0
	while n < 9000 and not (c.rock.has("look") and int(c.rock.look[0]) == c.LOOK_OUT and int(c.rock.look[3]) == -1):
		s.step()
		n += 1
	t.check(n < 9000 and c.port_host == s, "the look for rock is about to ask for the way: %s" % [c.rock])
	for k in ["coal", "iron ore"]:
		c.ways[k] = {"low": 1, "look": [c.WAY_OUT, 0, 1, -1, p.x, p.y]}
	s.look_tick = -1                             # a new tick (by hand: nobody else asks for a walk in it)
	c._paths_left = 4
	var was: int = Pathfind.calls
	c._tick_look()
	t.check(Pathfind.calls == was + 1, "rock: %d searches" % (Pathfind.calls - was))
	t.check(c._paths_left == 4, "rock: %d of 4 walks left for the people" % c._paths_left)
	c._tick_look()
	c._tick_way()
	t.check(Pathfind.calls == was + 1 and int(c.ways["coal"].look[3]) == -1, "no other good searches in that tick: %d" % (Pathfind.calls - was))
	for k in ["coal", "iron ore"]:
		s.look_tick = -1
		was = Pathfind.calls
		c._tick_way()
		c._tick_way()
		c._tick_look()
		t.check(Pathfind.calls == was + 1 and int(c.ways[k].look[3]) == 144, "%s: %d searches, %s" % [k, Pathfind.calls - was, c.ways[k]])
		t.check(c._paths_left == 4, "%s: %d of 4 walks left for the people" % [k, c._paths_left])
		c.ways.erase(k)

## The way to a site at p as the rule that judges it looks for it (place_checked).
static func _full(c, p: Vector2i):
	var b := {"x": p.x, "y": p.y, "w": 2, "h": 2}
	for k in c._ring_goals(c.buildings[0]):
		var from := Defs.key_tile(k)
		return Pathfind.find(c.world, from, c._ring_goals(b), c.center(b), Pathfind.MAX_EXPAND * c._far_weight(from, c.center(b)))
	return null

func test_a_place_that_is_named_is_reached(t) -> void:
	var s = SD._dry_town(t, 0).s
	var c = s.colony
	SD._far(t, s, true)
	_look(t, s)
	t.check(int(c.rock.out) == 1, "named: %s" % [c.rock])
	c.tech.done["logistics"] = true
	TW._set_town(c, R.LOGS, 300)
	TW._set_town(c, R.STONE, 100)
	var o := _ox(c)
	var id: int = c.place("outpost", o.x, o.y)
	t.check(id > 0 and SD._count(s, "Colonists can't find a way") == 0, "an outpost goes there: %s" % SD._said(s))
	c.debug_complete(id)
	t.check(c.quarry_place(c.center(c.building(id)), Defs.OUTPOST_R, c.building(id)).x != -1, "and a quarry beside it")

# --- 2: with a place for the quarry ---

## Rock in lanes one tile wide in a mountain: an outpost finds two tiles of open ground there, a quarry finds none. Then
## with a second such place.
func test_an_outpost_without_a_place_for_its_quarry_is_not_named(t) -> void:
	var s = SD._dry_town(t, 0).s
	var c = s.colony
	var p := Vector2i(posmod(c.home.x + 112, Defs.WORLD_W), c.home.y)
	_open(s, p)
	SD._clear(s, p, 90)
	SD._fill(s, p.x - 45, p.y - 45, p.x + 45, p.y + 45, T.MOUNTAIN)
	SD._fill(s, p.x, p.y, p.x + 1, p.y + 1, T.GRAVEL)
	SD._fill(s, p.x - 46, p.y - 1, p.x + 10, p.y - 1, T.GRAVEL)
	for dx in range(-10, 11, 2):
		SD._fill(s, p.x + dx, p.y - 11, p.x + dx, p.y - 2, T.ROCK)
	s.player(0).explore.reveal_disc(s.world, p.x, p.y, 45)
	c._reach_memo.clear()
	t.check(c._out_stone(p, c._explore()) >= c.OUT_STONE, "stone enough round it: %d" % c._out_stone(p, c._explore()))
	t.check(c._out_error(p) == "" and TO.Outp.site_reach_error(c, "outpost", p.x, p.y, Z) == "", "an outpost can stand there: '%s'" % c._out_error(p))
	var s2 = _loaded(s)
	var c2 = s2.colony
	var o: Dictionary = c2._new_building("outpost", p.x, p.y)
	c2._add_building(o)
	c2.debug_complete(int(o.id))
	t.check(c2.quarry_place(c2.center(o), Defs.OUTPOST_R, o).x == -1, "and then a quarry has no place in its land")
	_look(t, s)
	t.check(int(c.rock.out) == 0, "so it is not named: %s, place at %s" % [c.rock, p])
	SD._fill(s, p.x + 4, p.y, p.x + 5, p.y + 1, T.GRAVEL)
	c._reach_memo.clear()
	_day(t, s)
	t.check(int(c.rock.out) == 1, "with room for a quarry it is, the next day: %s" % [c.rock])

# --- 3: one that lasts ---

func test_the_richer_of_two_places_is_named(t) -> void:
	for rich in [150, 30]:
		var s = SD._dry_town(t, 0).s
		var c = s.colony
		var p := SD._far(t, s, true)
		var p2 := Vector2i(posmod(p.x + 90, Defs.WORLD_W), p.y + 10)
		SD._clear(s, p, 130)
		SD._fill(s, p.x - 14, p.y - 14, p.x + 104, p.y + 26, T.GRAVEL)
		SD._paint(s, p, 60)
		SD._paint(s, p2, rich)
		s.player(0).explore.reveal_disc(s.world, p.x, p.y, 30)
		s.player(0).explore.reveal_disc(s.world, p2.x, p2.y, 30)
		c._reach_memo.clear()
		_look(t, s)
		t.check(int(c.rock.out) == 1, "rich %d: one is named: %s" % [rich, c.rock])
		var o := _ox(c)
		var want := p2 if rich == 150 else p
		var other := p if rich == 150 else p2
		t.check(Defs.tile_dist(o, want) < Defs.tile_dist(o, other), "rich %d: named %s, places %s and %s" % [rich, o, p, p2])
		if rich == 150:
			t.check(_stone(c, o) >= 200 and _stone(c, o) > _stone(c, p), "with more to dig: %d, the nearer one %d" % [_stone(c, o), _stone(c, p)])
		t.check(not c.rock.has("best"), "the list of the look is gone")

func test_how_far_a_better_place_is_looked_for(t) -> void:
	var c = SD._dry_town(t, 0).c
	var at := func(d: int) -> Vector2i: return Vector2i(posmod(c.home.x + d, Defs.WORLD_W), c.home.y)
	var n := {"best": [at.call(120).x, c.home.y, 100]}
	t.check(not c._out_past({}, at.call(170)), "nothing found yet: on to the end")
	t.check(not c._out_past(n, at.call(168)), "48 tiles behind the first: still looked at")
	t.check(c._out_past(n, at.call(169)), "farther: no more")
	for i in 2:
		n.best.append_array([at.call(125).x, c.home.y, 100])
	t.check(c._out_past(n, at.call(125)), "three are enough")

# --- 4: nothing left to find ---

func test_all_land_seen_and_nobody_sells(t) -> void:
	var s = _seen_town(t)
	var c = s.colony
	_look(t, s)
	t.check(int(c.rock.out) == 0 and int(c.rock.get("all", 0)) == 1, "all seen: %s" % [c.rock])
	t.check(c.way_out(R.STONE) == "no more rock is in reach", "'%s'" % c.way_out(R.STONE))
	t.check(SD._count(s, "xplore to find") == 0, "never 'explore': %s" % SD._said(s))
	t.check(SD._count(s, "No more rock is in reach.") == 1 and SD._count(s, "Logistics") == 0, "said, without a research: %s" % SD._said(s))
	_fits(t, c.way_out(R.STONE))
	var s2 = _loaded(s)
	t.check(s2.state_hash() == s.state_hash() and s2.colony.way_out(R.STONE) == c.way_out(R.STONE), "the same after loading: %s" % [s2.colony.rock])

func test_all_land_seen_and_somebody_sells(t) -> void:
	var s0 = _seen_town(t)
	var s = _loaded(s0)
	var h: Vector2i = s.colony.home
	t.check(s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 900, Defs.WORLD_W), h.y)) != null, "a second town")
	_look(t, s)
	t.check(s.colony.way_out(R.STONE) == "no more rock is in reach: trade with another player for stone", "'%s' %s" % [s.colony.way_out(R.STONE), s.colony.rock])
	_fits(t, s.colony.way_out(R.STONE))
	s = _loaded(s0)
	var tr = s.player(0).trade
	for id: int in s.civs.civ_ids():
		var o = tr._cs(s, id)
		if o != null:
			o.goods = int(o.goods) + int(tr._civ_stock(s, o, s.tick)[1][1])      # its stores are full
	var cid := -1
	for id: int in s.civs.civ_ids():
		if tr.offers(s, id).has(R.STONE):
			cid = id
			break
	t.check(cid >= 0, "somebody has stone to sell")
	if cid < 0:
		return
	tr.met[cid] = [int(s.tick), "explored"]
	tr._dist[cid] = 10
	_look(t, s)
	t.check(s.colony.way_out(R.STONE) == "no more rock is in reach: trade with %s for stone" % tr.civ_name(s, cid), "'%s' %s" % [s.colony.way_out(R.STONE), s.colony.rock])

## Land behind a mountain nobody gets to is not land to explore; the same land without the mountain is.
func test_unseen_land_counts_only_if_one_gets_there(t) -> void:
	for wall in [true, false]:
		var s = _seen_town(t)
		var c = s.colony
		var p := Vector2i(c.home.x / 4 * 4, (c.home.y + 120) / 4 * 4)
		SD._fill(s, p.x - 12, p.y - 12, p.x + 15, p.y + 15, T.MOUNTAIN if wall else T.GRAVEL)
		SD._fill(s, p.x - 5, p.y - 5, p.x + 8, p.y + 8, T.GRAVEL)
		var ex = s.player(0).explore
		var cx: int = posmod(p.x, Defs.WORLD_W) / 4
		var ck: int = ex.chunk_of_cell(cx, p.y / 4)
		ex.masks[ck] = ex.chunk_bits(ck)[0] & ~ex.cell_bit(cx, p.y / 4)
		c._reach_memo.clear()
		t.check(not ex.is_explored(p.x, p.y) and ex.is_explored(p.x + 4, p.y), "one spot is not seen")
		if not wall:
			t.check(not c._cut_off(p.x + 4, p.y, Vector2i.ONE), "one gets to it")
		_look(t, s)
		t.check(int(c.rock.out) == 0 and c.rock.has("all") == wall, "wall %s: %s" % [wall, c.rock])
		t.check(c.way_out(R.STONE) == ("no more rock is in reach" if wall else SD.GO), "wall %s: '%s'" % [wall, c.way_out(R.STONE)])

# --- 5: at the most outposts ---

func test_the_used_up_outpost_is_the_one_to_give_up(t) -> void:
	for dug in [true, false]:
		var s = SD._dry_town(t, 0).s
		var c = s.colony
		var p := SD._far(t, s, true)
		var pair := SD._op_town(t, s, p)
		if dug:
			SD._clear(s, p, 60)
		SD._steps(s, 2 * (SD.HOUR + SD.LOOK))
		var most := _fill_up(c)
		var words := "your %d outposts are the most for now" % most
		var at: Vector2i = c.center(pair[0])
		var want: String = words + (": give up the one " + c._from_home(at.x, at.y) if dug else "")
		t.check(c.way_out(R.STONE) == want, "dug %s: '%s' %s" % [dug, c.way_out(R.STONE), c.rock])
		_fits(t, c.way_out(R.STONE))
		if dug:
			t.check(c.deconstruct(int(pair[1].id)) == "" and c.deconstruct(int(pair[0].id)) == "", "it can be given up")
			SD._steps(s, SD.LOOK)
			t.check(not TO.Outp.at_cap(c) and not c.way_out(R.STONE).begins_with("your"), "and then another may be built: '%s'" % c.way_out(R.STONE))

func test_the_outpost_with_a_used_up_mine_is_the_one_to_give_up(t) -> void:
	var w := CW._town(t, 500)
	var s = w.s
	var c = w.c
	CW._show(s, c.OUT_R)
	CW._day(t, s)
	var n := CW._note(c)
	var far: Array = CW._coal(c, c.OUT_R).filter(func(d): return int(d.cx) == int(n.get("ox", -1)) and int(d.cy) == int(n.get("oy", -1)))
	t.check(far.size() == 1, "coal farther out: %s" % [n])
	if far.is_empty():
		return
	var o := CW._outpost(t, s, far[0])
	CW._mine(t, c, far[0])
	for d in CW._coal(c, c.OUT_R):
		if int(d.id) != int(w.d.id) and int(d.id) != int(far[0].id):
			CW._leave(c, d, 0)
	var words := "your %d outposts are the most for now" % _fill_up(c)
	CW._day(t, s)
	t.check(not c.way_out(R.COAL).contains("give up"), "while its mine digs: '%s' %s" % [c.way_out(R.COAL), CW._note(c)])
	CW._leave(c, far[0], 0)
	CW._day(t, s)
	var at: Vector2i = c.center(o)
	t.check(c.way_out(R.COAL) == words + ": give up the one " + c._from_home(at.x, at.y), "used up: '%s' %s" % [c.way_out(R.COAL), CW._note(c)])

# --- 6: coal by the same rule ---

func test_coal_behind_too_long_a_way_is_not_named(t) -> void:
	var w := CW._town(t, 500)
	var s = w.s
	var c = w.c
	CW._show(s, c.OUT_R)
	CW._day(t, s)
	var n := CW._note(c).duplicate(true)
	t.check(int(n.get("out", -1)) == 1, "coal farther out: %s" % [n])
	# Far enough off to both sides that the search from home can't go over all the ground: more than it may, half as much again.
	var far: Array = CW._coal(c, 130).filter(func(d):
		var x := absi(Defs.wrap_dx(int(d.cx), c.home.x))
		var y := absi(int(d.cy) - c.home.y)
		return maxi(x, y) > 80 and maxi(x, y) < 130 and (x + 50) * (y + 50) > 8500 * mini(c.FAR_W_MAX, 1 + maxi(x, y) / c.FAR_D))
	t.check(not far.is_empty(), "coal to the side and up or down: %s" % [CW._coal(c, c.OUT_R).map(func(d): return [Defs.wrap_dx(int(d.cx), c.home.x), int(d.cy) - c.home.y])])
	if far.is_empty():
		return
	for d in CW._coal(c, c.OUT_R + 40):
		if int(d.id) != int(w.d.id) and int(d.id) != int(far[0].id):
			CW._leave(c, d, 0)
	_open(s, Vector2i(int(far[0].cx), int(far[0].cy)))
	_maze(s, Vector2i(int(far[0].cx), int(far[0].cy)))
	s.player(0).explore.reveal_disc(s.world, int(far[0].cx), int(far[0].cy), 60)
	c._reach_memo.clear()
	var m: Vector2i = c._way_spot(R.COAL, far[0], c._explore())
	# No outpost fits in the room, one does outside it: so it is the mine's way alone that is too long.
	var a := 1 if int(far[0].cy) >= c.home.y else -1
	for i in 144:
		var p: Vector2i = c._way_op(m, i)
		if absi(Defs.wrap_dx(p.x, int(far[0].cx))) <= 13 and a * (p.y - int(far[0].cy)) in range(-14, 8) and c._out_error(p) == "":
			SD._fill(s, p.x + 1, p.y, p.x + 1, p.y, T.MOUNTAIN)
	c._reach_memo.clear()
	t.check(m.x >= 0 and not c._cut_off(m.x, m.y, Z), "a mine could stand there, if one got there: %s" % m)
	t.check(c._way_spot(R.COAL, far[0], c._explore()) == m, "the same place as before")
	t.check(not c._site_way(m, Z), "too long for the rule that judges a site")
	var op := Vector2i(-1, -1)
	for i in 144:
		var p: Vector2i = c._way_op(m, i)
		if op.x < 0 and Vector2i(Defs.wrap_dx(p.x + 1, m.x), p.y + 1 - m.y).length_squared() <= c.WAY_REACH * c.WAY_REACH \
				and c._out_error(p) == "" and TO.Outp.site_reach_error(c, "outpost", p.x, p.y, Z) == "":
			op = p
	t.check(op.x >= 0 and c._site_way(op, Z), "the nearest place for an outpost is reached: %s" % op)
	CW._day(t, s)
	n = CW._note(c)
	t.check(int(n.get("out", -1)) == 0 and not n.has("ox"), "not named: %s" % [n])

func test_all_land_seen_and_no_coal_left(t) -> void:
	var w := CW._town(t, 500)
	var s = w.s
	var c = w.c
	CW._show(s, 260)
	for d in CW._coal(c, c.OUT_R + 40):
		if int(d.id) != int(w.d.id):
			CW._leave(c, d, 0)
	CW._day(t, s)
	var n := CW._note(c)
	t.check(int(n.get("out", -1)) == 0 and n.has("all"), "all seen: %s" % [n])
	t.check(c.way_out(R.COAL) == "no more coal is in reach", "'%s'" % c.way_out(R.COAL))
	t.check(CW._count(s, CW.LOW + "500 left. No more coal is in reach.") == 1 and CW._count(s, "Research") == 0, "%s" % CW._said(s))
	n["buy"] = -1
	t.check(c.way_out(R.COAL) == "no more coal is in reach: trade with another player for it", "'%s'" % c.way_out(R.COAL))
	_fits(t, c.way_out(R.COAL))

func test_a_poor_deposit_gives_way_to_a_richer_one(t) -> void:
	var was := Vector2i(-1, -1)
	for poor in [false, true]:
		var w := CW._town(t, 500)
		var s = w.s
		var c = w.c
		CW._show(s, c.OUT_R)
		if poor:
			for d in CW._coal(c, c.OUT_R):
				if int(d.cx) == was.x and int(d.cy) == was.y:
					CW._leave(c, d, 100)
		CW._day(t, s)
		var n := CW._note(c)
		var at := Vector2i(int(n.get("ox", -1)), int(n.get("oy", -1)))
		t.check(int(n.get("out", -1)) == 1 and not n.has("best"), "poor %s: named: %s" % [poor, n])
		if poor:
			t.check(at != was, "the poor one at %s is not named, the one at %s is" % [was, at])
			t.check(Defs.tile_dist(at, c.home) <= Defs.tile_dist(was, c.home) + c.OUT_ON + 16, "and it isn't far behind")
		was = at

# --- 7: saves ---

## A save from before this lane, in the middle of a look for coal: its place for an outpost counts from -1.
func test_an_old_look_for_coal_goes_on(t) -> void:
	var w := CW._town(t, 500)
	var s = w.s
	CW._show(s, w.c.OUT_R)
	s.tick = (s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	var n := 0
	while n < 9000 and not (CW._note(w.c).has("look") and int(CW._note(w.c).look[0]) == w.c.WAY_OUT and int(CW._note(w.c).look[2]) > 1):
		s.step()
		n += 1
	t.check(n < 9000, "the look farther out: %s" % [w.c.ways])
	var s2 = _loaded(s)
	CW._note(s2.colony).look[3] = -1
	CW._end(t, s)
	CW._end(t, s2)
	t.check(int(CW._note(s2.colony).get("out", -1)) == 1 and s2.colony.way_out(R.COAL) == w.c.way_out(R.COAL), "the same answer: '%s', '%s'" % [s2.colony.way_out(R.COAL), w.c.way_out(R.COAL)])

## Saved and loaded once in each step of a look, the copies stepped beside the town: the same hash then and at the end.
func _each_step(t, s, look: Callable, want: Array, what: String) -> void:
	var copies := {}
	var n := 0
	var ended := false
	while n < 9000 and not ended:
		var l: Array = look.call(s.colony)
		var key := ""
		if not l.is_empty():
			key = "%d" % int(l[0])
			var at := int(l[3]) if int(l[0]) != 1 or what == "rock" else int(l[2])
			key += " " + ("wait" if at > 1 else str(at))
		if want.has(key) and not copies.has(key):
			copies[key] = _loaded(s)
			t.check(copies[key].state_hash() == s.state_hash(), "%s %s: the same hash after loading" % [what, key])
		s.step()
		for k in copies:
			copies[k].step()
		n += 1
		ended = copies.size() == want.size() and look.call(s.colony).is_empty()
	t.check(copies.size() == want.size(), "%s: every step was seen: %s of %s" % [what, copies.keys(), want])
	for k in copies:
		t.check(copies[k].state_hash() == s.state_hash(), "%s, saved at %s: the same hash at the end" % [what, k])

func test_saved_in_each_step_of_a_look_for_rock(t) -> void:
	var look := func(c) -> Array: return c.rock.get("look", [])
	var s = SD._dry_town(t, 0).s
	SD._far(t, s, true)
	_each_step(t, s, look, ["2 wait", "2 1", "2 -1", "2 -2", "2 -3"], "rock")
	t.check(int(s.colony.rock.get("out", -1)) == 1, "a place: %s" % [s.colony.rock])
	s = SD._dry_town(t, 0).s
	SD._clear(s, s.colony.home, 200)
	_each_step(t, s, look, ["3 wait", "3 1"], "rock")
	t.check(int(s.colony.rock.get("out", -1)) == 0, "none: %s" % [s.colony.rock])

func test_saved_in_each_step_of_a_look_for_coal(t) -> void:
	var look := func(c) -> Array: return CW._note(c).get("look", [])
	var w := CW._town(t, 500)
	CW._show(w.s, w.c.OUT_R)
	w.s.tick = (w.s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	_each_step(t, w.s, look, ["1 wait", "1 1", "1 -1"], "coal")
	t.check(int(CW._note(w.c).get("out", -1)) == 1, "a place: %s" % [w.c.ways])
	w = CW._town(t, 500)
	w.s.tick = (w.s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	_each_step(t, w.s, look, ["2 wait", "2 1"], "coal")
	t.check(int(CW._note(w.c).get("out", -1)) == 0, "none: %s" % [w.c.ways])

## A place that was good yesterday and has a mountain round it today is not named while the next look still goes on.
func test_a_named_place_that_is_refused_is_forgotten(t) -> void:
	var s = SD._dry_town(t, 0).s
	var c = s.colony
	var p := SD._far(t, s, true)
	SD._clear(s, p, 60)
	SD._paint(s, p, 60)
	_look(t, s)
	var o := _ox(c)
	t.check(int(c.rock.out) == 1, "named: %s" % [c.rock])
	for y in range(-28, 29):
		for x in range(-28, 29):
			if maxi(absi(x), absi(y)) >= 27:
				s.world.set_tile(posmod(p.x + x, Defs.WORLD_W), p.y + y, T.MOUNTAIN)
	c._reach_memo.clear()
	s.tick = (s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	SD._steps(s, 35)
	var early := false
	var n := 0
	while n < 9000 and c.rock.has("look"):
		s.step()
		n += 1
		early = early or (c.rock.has("look") and int(c.rock.look[0]) == c.LOOK_OUT and not c.rock.has("ox"))
	t.check(early, "%s is forgotten as soon as it is refused" % o)
	t.check(int(c.rock.get("out", -1)) == 0 and not c.rock.has("ox"), "and not named after: %s" % [c.rock])
