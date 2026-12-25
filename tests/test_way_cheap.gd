extends RefCounted
## Lane way-cheap: the look farther out works a way out ahead, a piece a tick (sim/way_ahead.gd). What it knows is always
## what the whole search (Pathfind.find) says in that very tick, on every map and whatever changed since; and a computer
## that has nothing worked out plays the same game.

const Defs = preload("res://sim/defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const WayAhead = preload("res://sim/way_ahead.gd")
const Outp = preload("res://sim/outposts.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const SD = preload("res://tests/test_stone_dry.gd")
const CW = preload("res://tests/test_coal_way.gd")
const WO = preload("res://tests/test_way_out.gd")
const T := Defs.Terrain
const R := Defs.Res
const Z := Vector2i(2, 2)
const SIDE := 200                  # half the side of a made-up map

static func _ring(world, p: Vector2i) -> Dictionary:
	var out := {}
	for y in range(p.y - 1, p.y + 3):
		for x in range(p.x - 1, p.x + 3):
			if (x < p.x or x > p.x + 1 or y < p.y or y > p.y + 1) and y >= 0 and y < Defs.WORLD_H and world.passable(x, y):
				out[Defs.tkey(x, y)] = true
	return out

## Works everything out that has been asked for; the pieces it took.
static func _work(wa, world) -> int:
	var n := 0
	while n < 5000 and wa.jobs.values().any(func(j): return j.state == WayAhead.OPEN):
		wa.work(world, n)
		n += 1
	return n

## A piece of the world with walls after rule `kind`; every tile round `mid` is written.
static func _map(world, mid: Vector2i, kind: int, rng: RandomNumberGenerator) -> void:
	for y in range(maxi(mid.y - SIDE, 0), mini(mid.y + SIDE, Defs.WORLD_H)):
		for x in range(mid.x - SIDE, mid.x + SIDE):
			var wall := false
			match kind:
				0: wall = rng.randi() % 100 < 33                                  # scattered
				1: wall = y % 9 == 0 and posmod(x, 97) != (0 if y % 2 == 0 else 60)   # long halls
				2: wall = (x % 12 == 0 and y % 12 != 5) or (y % 12 == 0 and x % 12 != 7) # rooms, all joined
				3: wall = (x % 12 == 0 and (y % 12 != 5 or rng.randi() % 100 < 30)) or (y % 12 == 0 and (x % 12 != 7 or rng.randi() % 100 < 30))
			world.set_tile(posmod(x, Defs.WORLD_W), y, T.MOUNTAIN if wall else T.GRAVEL)

func test_the_same_answer_everywhere(t) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1225
	var s = Sim.new()
	s.new_game(1)
	var world = s.world
	var asked := 0
	var known := 0
	var bad := 0
	var yes := 0
	var no := 0
	# Natural land, four made-up maps; the date line and the top edge of the world lie in two of them.
	var mids := [s.colony.home, Vector2i(3000, 2000), Vector2i(20, 5000), Vector2i(9000, 60), Vector2i(12000, 4000)]
	for m in mids.size():
		var mid: Vector2i = mids[m]
		if m > 0:
			_map(world, mid, m - 1, rng)
		for i in 220:
			var at := func(r: int) -> Vector2i:
				return Vector2i(posmod(mid.x + rng.randi_range(-r, r), Defs.WORLD_W), clampi(mid.y + rng.randi_range(-r, r), 2, Defs.WORLD_H - 4))
			var from: Vector2i = at.call(20 if i % 3 > 0 else 90)
			var to: Vector2i = at.call([15, 60, 110, 175][i % 4])
			var goals := _ring(world, to)
			if goals.is_empty() or goals.has(Defs.tkey(from.x, from.y)) or not world.passable(from.x, from.y):
				continue
			if i % 5 == 0:                       # a building or two in the way: their tiles alone, nothing logged
				for w in 12:
					var q := Vector2i(posmod(to.x - 6 + w, Defs.WORLD_W), to.y + 3)
					if world.passable(q.x, q.y) and not goals.has(Defs.tkey(q.x, q.y)) and q != from:
						world.blocked[Defs.tkey(q.x, q.y)] = 1
			var most: int = [300, 6000, 24000][rng.randi() % 3]
			var wa = WayAhead.new()
			wa.want(from, goals, to + Vector2i.ONE, most, 0, 0).ready = 0
			var whole := i % 2 == 0
			if whole:
				_work(wa, world)
			else:                                # asked in the middle of it
				for n in rng.randi() % 20:
					wa.work(world, n)
			var got: int = wa.answer(world, from, goals, to + Vector2i.ONE, most)
			var want := int(Pathfind.find(world, from, goals, to + Vector2i.ONE, most, false, false) != null)
			asked += 1
			known += int(got >= 0)
			if got >= 0 and got != want:
				bad += 1
				t.check(false, "map %d: %s to %s, %d nodes: %d, the whole search says %d" % [m, from, to, most, got, want])
			if got >= 0 and got == want and wa._expanded != Pathfind.last_expanded:
				bad += 1
				t.check(false, "map %d: %s to %s: %d nodes opened, the whole search %d" % [m, from, to, wa._expanded, Pathfind.last_expanded])
			yes += want
			no += 1 - want
	print("way_cheap: asked=%d known=%d yes=%d no=%d different=%d" % [asked, known, yes, no, bad])
	t.check(asked >= 700 and known * 100 >= asked * 85, "%d places asked, %d known" % [asked, known])
	t.check(yes >= 150 and no >= 150, "both answers are there often: %d yes, %d no" % [yes, no])
	t.check(bad == 0, "%d answers differ" % bad)

## An open field with one place in it, behind a wall with one gap. The gap shuts or opens at every stage of the search, by
## the ground or by a building nobody logs.
func test_the_map_changes_while_it_waits(t) -> void:
	var s = Sim.new()
	s.new_game(1)
	var world = s.world
	var from := Vector2i(3000, 2000)
	var to := Vector2i(3050, 2000)
	SD._fill(s, 2960, 1960, 3090, 2040, T.MOUNTAIN)
	SD._fill(s, 2980, 1980, 3070, 2020, T.GRAVEL)
	SD._fill(s, 3030, 1980, 3030, 2020, T.MOUNTAIN)
	var gap := Vector2i(3030, 1985)
	var gk := Defs.tkey(gap.x, gap.y)
	var goals := _ring(world, to)
	var ways := [0, 0]
	for house in [false, true]:
		for open_first in [true, false]:
			for before in [0, 3, 6, 200]:            # pieces done when it changes
				for after in [0, 2, 200]:            # and until it is asked
					for back in [false, true]:       # changed, and changed back again
						world.set_tile(gap.x, gap.y, T.GRAVEL)
						world.blocked.erase(gk)
						var open: bool = open_first
						var turn := func(o: bool) -> void:
							if house and o:
								world.blocked.erase(gk)
							elif house:
								world.blocked[gk] = 1
							else:
								world.set_tile(gap.x, gap.y, T.GRAVEL if o else T.MOUNTAIN)
						turn.call(open)
						var wa = WayAhead.new()
						wa.want(from, goals, to + Vector2i.ONE, 24000, 0, 0).ready = 0
						for n in before:
							wa.work(world, n)
						open = not open
						turn.call(open)
						for n in after:
							wa.work(world, before + n)
						if back:
							open = not open
							turn.call(open)
						var got: int = wa.answer(world, from, goals, to + Vector2i.ONE, 24000)
						var want := int(Pathfind.find(world, from, goals, to + Vector2i.ONE, 24000, false, false) != null)
						t.check(want == int(open), "the gap is what decides")
						var what := "house %s, open first %s, %d + %d pieces, back %s" % [house, open_first, before, after, back]
						t.check(got < 0 or got == want, "%s: %d, the whole search says %d" % [what, got, want])
						if after == 200 and not back:
							t.check(got == want, "%s: worked out again: %d" % [what, got])
							ways[want] += 1
	t.check(ways == [8, 8], "both ways: %s" % [ways])

## Runs s and a twin that has never anything worked out, to the end of the look; the pieces a tick are counted.
static func _twins(t, s, looks: Callable, what: String, least := 0) -> void:
	var s2 = WO._loaded(s)
	s.events.clear()                             # lines for the screen: not in a save
	s.event_to.clear()
	var n := 0
	var most := 0
	while n < 9000:
		s2.world.way_ahead = null
		var wa = s.world.way_ahead
		var p0: int = wa.pieces if wa != null else 0
		s.step()
		s2.step()
		n += 1
		if s.world.way_ahead != null:
			most = maxi(most, s.world.way_ahead.pieces - p0)
		if s.events != s2.events or (n % 20 == 0 and s.state_hash() != s2.state_hash()):
			t.check(false, "%s: another game after %d ticks: %s, without it %s" % [what, n, s.events, s2.events])
			return
		if n == 150:                             # a third one joins in the middle of the wait
			var s3 = WO._loaded(s)
			s.events.clear()
			s.event_to.clear()
			t.check(s3.world.way_ahead == null and s3.state_hash() == s.state_hash(), what + ": nothing of it is in the save")
			s2 = s3
		if n >= least and not looks.call(s):
			break
	t.check(n > 240 and n < 9000, "%s: it looked, and the look ended: %d ticks" % [what, n])
	if s.world.way_ahead == null:
		t.check(false, what + ": nothing was worked out ahead")
		return
	t.check(s.state_hash() == s2.state_hash(), what + ": the same hash at the end")
	var st: PackedInt64Array = s.world.way_ahead.stats
	print("way_cheap %s: ticks=%d known=%d ended_when_asked=%d not_known=%d begun=%d again=%d" % [what, n, st[0], st[1], st[2], st[3], st[4]])
	t.check(st[0] > 0 and st[2] == 0 and st[1] == 0, "%s: every way was worked out before it was asked: %s" % [what, st])
	t.check(most == 1, "%s: %d pieces in one tick" % [what, most])

static func _rock_looks(s) -> bool:
	return not s.colony.rock.has("out") or s.colony.rock.has("look")

static func _way_looks(s) -> bool:
	return s.players.any(func(p): return p.colony.ways.values().any(func(w): return w.has("look")))

func test_the_same_game_without_it_rock(t) -> void:
	var s = SD._dry_town(t, 0).s
	SD._far(t, s, true)
	var stale: int = s.colony.reach_stats[3]
	Colony.reach_verify = true                   # every answer kept from the wait is worked out afresh beside it
	_twins(t, s, _rock_looks, "rock")
	Colony.reach_verify = false
	t.check(s.colony.reach_stats[3] == stale, "%d kept answers were stale" % (s.colony.reach_stats[3] - stale))
	t.check(int(s.world.way_ahead.ops.get([0, R.STONE], [0, 0, 0])[2]) == Colony.ROCK_READY, "the wait got all of it ready: %s" % [s.world.way_ahead.ops])
	t.check(int(s.colony.rock.get("out", -1)) == 1, "a place: %s" % [s.colony.rock])

func test_the_same_game_without_it_coal(t) -> void:
	var w := CW._town(t, 500)
	CW._show(w.s, w.c.OUT_R)
	w.s.tick = (w.s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	_twins(t, w.s, _way_looks, "coal", 370)
	t.check(int(CW._note(w.c).get("out", -1)) == 1, "a place: %s" % [w.c.ways])

## The stone in the land of a place, kept from the wait: a wall that goes up or comes down since counts at once.
func test_the_land_is_asked_again_after_a_wall(t) -> void:
	var s = SD._dry_town(t, 0).s
	var c = s.colony
	var p := Vector2i(posmod(c.home.x + 112, Defs.WORLD_W), c.home.y)
	WO._open(s, p)
	SD._clear(s, p, 60)
	SD._fill(s, p.x - 44, p.y - 80, p.x + 44, p.y + 80, T.GRAVEL)
	SD._fill(s, p.x + 14, p.y - 80, p.x + 14, p.y + 80, T.MOUNTAIN)
	SD._fill(s, p.x + 14, p.y - 80, p.x + 44, p.y - 80, T.MOUNTAIN)
	SD._fill(s, p.x + 14, p.y + 80, p.x + 44, p.y + 80, T.MOUNTAIN)
	SD._fill(s, p.x + 44, p.y - 80, p.x + 44, p.y + 80, T.MOUNTAIN)
	var gap := Vector2i(posmod(p.x + 14, Defs.WORLD_W), p.y - 9)
	s.world.set_tile(gap.x, gap.y, T.GRAVEL)
	SD._fill(s, p.x + 18, p.y - 12, p.x + 21, p.y - 6, T.ROCK)
	SD._fill(s, p.x + 18, p.y + 6, p.x + 21, p.y + 12, T.ROCK)
	s.player(0).explore.reveal_disc(s.world, p.x, p.y, 60)
	var all: int = WO._stone(c, p)
	t.check(all == WO._stone(WO._loaded(s).colony, p) and all > 0, "through the gap: %d" % all)
	var calls: int = Pathfind.reach_calls
	t.check(WO._stone(c, p) == all and Pathfind.reach_calls == calls, "and kept")
	var b: Dictionary = c._new_building("palisade", gap.x, gap.y)
	c._add_building(b)
	c.debug_complete(int(b.id))
	t.check(WO._stone(WO._loaded(s).colony, p) == 0, "a wall in the gap: nobody gets there")
	t.check(WO._stone(c, p) == 0, "and the kept answer knows: %d" % WO._stone(c, p))
	c._remove_building(b)
	t.check(WO._stone(c, p) == all, "the wall is gone again: %d of %d" % [WO._stone(c, p), all])

## Towns with nothing left near home, all of them looking for these goods on the same ticks.
static func _towns(n: int, goods: Array):
	var s = Sim.new()
	s.new_game(1)
	var h: Vector2i = s.colony.home
	for i in range(1, n):
		s.add_player("Town %d" % i, "", i, s.find_landing(posmod(h.x + 400 * i, Defs.WORLD_W), h.y))
	SD._steps(s, 60)
	for p in s.players:
		var c = p.colony
		p.explore.reveal_disc(s.world, c.home.x, c.home.y, c.OUT_R + 90)
		c.tech.done["mining"] = true
		for d in s.world.deposits_in_rect(c.home.x - 80, c.home.y - 80, 161, 161):
			c.mined[int(d.id)] = int(d.amount)
		for r: int in goods:
			c._way_start(r, {"say": 1})
	s.step()
	return s

## Towns that look on the same ticks share the one piece a tick, and each has its ways in time.
func test_towns_that_look_at_once(t) -> void:
	_twins(t, _towns(4, [R.COAL]), _way_looks, "four towns")

## Six towns, two goods each: the searches of the first towns leave the later ones time for their questions.
## Not every way has to be ready here: one that isn't costs one whole search in the tick that asks, and the answer is the
## same. Twelve looks begun on one tick are the worst case we could make up, so what counts is that late ways stay few
## and that no tick has to pay for two. When this was written 38 ways were asked, 34 of them ready; the limit is 31, so that
## a change of the land or of the looks' order doesn't turn it red.
func test_towns_that_look_for_two_goods(t) -> void:
	var s = _towns(6, [R.COAL, R.IRON_ORE])
	var n := 0
	var late := 0                            # ways that were not ready when they were asked
	var most := 0                            # and the most of them in one tick
	while n < 9000 and _way_looks(s):
		var wa = s.world.way_ahead
		var bad: int = wa.stats[1] + wa.stats[2] if wa != null else 0
		s.step()
		n += 1
		wa = s.world.way_ahead
		if wa != null:
			var now: int = wa.stats[1] + wa.stats[2] - bad
			late += now
			most = maxi(most, now)
	var st: PackedInt64Array = s.world.way_ahead.stats if s.world.way_ahead != null else PackedInt64Array([0, 0, 0, 0, 0])
	var ready: int = st[0] - st[1]           # (one finished in the tick that asks is in both)
	print("way_cheap two goods: ticks=%d asked=%d ready=%d late=%d most=%d stats=%s" % [n, st[0] + st[2], ready, late, most, st])
	t.check(n > 240 and n < 9000, "they looked, %d ticks: %s" % [n, st])
	t.check(ready >= 31, "at least 31 of the ways were ready when asked: %d of %d" % [ready, st[0] + st[2]])
	t.check(most <= 1, "never two late ones in a tick: %d" % most)

## While questions and searches both wait they get every other tick each, whoever comes first in the tick; one kind alone
## gets every tick.
func test_questions_and_searches_take_turns(t) -> void:
	for order: Array in [[1, 0], [0, 1], [1], [0]]:
		var s = Sim.new()
		s.new_game(1)
		var c = s.colony
		t.check(c.port_host != null, "a town in a game")
		var got := [0, 0]
		for n in 40:
			c.tick += 1
			for kind: int in order:
				got[kind] += int(c._ahead_turn(kind))
		for kind: int in order:
			t.check(got[kind] >= 40 / order.size() - 1, "kind %d of %s: %d of 40 ticks" % [kind, order, got[kind]])

## The look farther out alone, a tick at a time, from its start to its end: floods and searches in the ticks that ask.
static func _look_alone(s) -> Vector2i:
	var c = s.colony
	c.rock = {"low": 1, "none": 1, "told": 1}
	c._out_start()
	var floods := 0
	var asks := 0
	for n in 6000:
		if not c.rock.has("look"):
			break
		var l: Array = c.rock.look
		var ask: bool = int(l[0]) == Colony.LOOK_OUT and (int(l[3]) == 1 or int(l[3]) < 0)
		var calls: int = Pathfind.reach_calls
		c.tick += 1
		s.look_tick = -1
		s.ahead_tick = -1
		c._tick_look()
		if ask:
			asks += 1
			floods += Pathfind.reach_calls - calls
	return Vector2i(floods, asks)

## The look for coal: the ticks that ask about the mine and the outpost's place work nothing out themselves.
func test_a_mines_questions_are_ready(t) -> void:
	var w := CW._town(t, 500)
	var s = w.s
	var c = w.c
	CW._show(s, c.OUT_R)
	c.ways = {}
	c._way_start(R.COAL, {"say": 1})
	c._reach_memo.clear()
	var asks := 0
	var worked := 0
	var both := 0
	var held := 0                            # ticks of the wait in which another town made ground ready
	var beside := 0                          # ticks in which the outpost's place was known and the mine's way still searched
	for n in 6000:
		var l: Array = CW._note(c).get("look", [])
		if l.is_empty():
			break
		var far: bool = int(l[0]) == Colony.WAY_OUT and int(l[4]) + int(l[5]) > 0
		var ask: bool = far and (int(l[2]) == 1 or int(l[2]) < 0)
		var st: PackedInt64Array = c.reach_stats.duplicate()
		c.tick += 1
		s.look_tick = -1
		s.ahead_tick = -1
		if far and not ask and n % 3 != 0 and held < 60 and s.world.way_ahead != null and s.world.way_ahead.jobs.values().any(func(j): return j.ready >= 0):
			held += 1
			s.world.way_ahead.warmed = c.tick
		c._tick_way()
		var did: int = c.reach_stats[1] + c.reach_stats[2] - st[1] - st[2]
		if far and not ask:
			var size: Vector2i = c.def(Colony.WAYS[R.COAL].kind).size
			var aim: Vector2i = c.center({"x": int(l[4]), "y": int(l[5]), "w": size.x, "h": size.y})
			var e: Array = s.world.way_ahead.ops.get([c.pid, R.COAL], []) if s.world.way_ahead != null else []
			if not e.is_empty() and int(e[3]) >= 0 and s.world.way_ahead.jobs.values().any(func(j): return j.aim == aim and j.state == WayAhead.OPEN):
				beside += 1
		if ask:
			asks += 1
			worked += did
		elif far and did > 0 and s.world.way_ahead.warmed == c.tick:
			both += 1
	t.check(int(CW._note(c).get("out", -1)) == 1 and asks >= 3, "a place, after %d ticks that ask: %s" % [asks, c.ways])
	t.check(worked == 0, "%d answers worked out in the ticks that ask" % worked)
	t.check(held == 60, "%d ticks with other ground made ready" % held)
	t.check(both == 0, "%d worked out in a tick that made ground ready" % both)
	t.check(beside > 0, "the outpost's place is asked beside the mine's search: %d ticks" % beside)

## A second look comes to the place of the first one: it works everything out again, the old answers are gone.
func test_a_second_look_is_ready_too(t) -> void:
	var s = SD._dry_town(t, 0).s
	SD._far(t, s, true)
	for turn in 2:
		var got := _look_alone(s)
		t.check(int(s.colony.rock.get("out", -1)) == 1 and got.y >= 7, "look %d finds the place: %s, %d asking ticks" % [turn, s.colony.rock, got.y])
		t.check(got.x == 0, "look %d: %d floods in the ticks that ask" % [turn, got.x])
		var st: PackedInt64Array = s.world.way_ahead.stats
		t.check(st[0] == turn + 1 and st[1] == 0 and st[2] == 0, "look %d: every way was known: %s" % [turn, st])

## One block of land is seen: its first places lie in a walled strip nobody gets to, the rock is farther down
## (as test_stone_dry's test_a_refused_place_leaves_the_rest_of_its_block). The block's corner.
static func _strip(t, s) -> Vector2i:
	var c = s.colony
	var p: Vector2i = SD._far(t, s, false)
	SD._clear(s, p, 90)
	var b := Vector2i(p.x / 16 * 16, p.y / 16 * 16)
	SD._fill(s, b.x - 16, b.y - 12, b.x + 72, b.y + 30, T.GRAVEL)
	SD._fill(s, b.x - 4, b.y - 4, b.x + 64, b.y + 6, T.MOUNTAIN)
	SD._fill(s, b.x - 2, b.y - 2, b.x + 62, b.y + 4, T.GRAVEL)
	for dx in [1, 4, 7, 10, 13]:
		SD._fill(s, b.x + dx, b.y + 8, b.x + dx, b.y + 15, T.BOULDER)
	_seen(s, Rect2i(b, Vector2i(16, 16)))
	c._reach_memo.clear()
	return b

## The tiles of r (in fours) are explored land.
static func _seen(s, r: Rect2i) -> void:
	var ex = s.player(0).explore
	for y in range(r.position.y, r.end.y, 4):
		for x in range(r.position.x, r.end.x, 4):
			var cx: int = posmod(x, Defs.WORLD_W) / 4
			var ck: int = ex.chunk_of_cell(cx, y / 4)
			ex.masks[ck] = ex.chunk_bits(ck)[0] | ex.cell_bit(cx, y / 4)

func test_after_a_refused_place_all_is_ready(t) -> void:
	var s = SD._dry_town(t, 0).s
	var b := _strip(t, s)
	var got := _look_alone(s)
	t.check(int(s.colony.rock.get("out", -1)) == 1 and int(s.colony.rock.get("oy", 0)) > b.y + 6 and got.y >= 8,
		"one place refused, the good one found: %s, %d asking ticks" % [s.colony.rock, got.y])
	t.check(got.x == 0, "%d floods in the ticks that ask" % got.x)

func test_the_same_game_without_it_refused(t) -> void:
	var s = SD._dry_town(t, 0).s
	_strip(t, s)
	var stale: int = s.colony.reach_stats[3]
	Colony.reach_verify = true
	_twins(t, s, _rock_looks, "refused")
	Colony.reach_verify = false
	t.check(s.colony.reach_stats[3] == stale, "%d kept answers were stale" % (s.colony.reach_stats[3] - stale))
	t.check(int(s.colony.rock.get("out", -1)) == 1, "a place: %s" % [s.colony.rock])

## The rock is dug away once the wait has everything ready: the look goes on as in a game that had nothing ready.
func test_the_rock_goes_while_it_waits(t) -> void:
	var s = SD._dry_town(t, 0).s
	var b := _strip(t, s)
	var s2 = WO._loaded(s)
	var dug := false
	var n := 0
	while n < 9000 and _rock_looks(s):
		s2.world.way_ahead = null
		s2.colony._sum_memo.clear()
		s.step()
		s2.step()
		n += 1
		if not dug and s.world.way_ahead != null and int(s.world.way_ahead.ops.get([0, R.STONE], [0, 0, 0])[2]) == Colony.ROCK_READY:
			dug = true
			t.check(int(s.colony.rock.look[3]) > 1, "in the first wait: %s" % [s.colony.rock])
			for g in [s, s2]:
				SD._fill(g, b.x, b.y + 8, b.x + 15, b.y + 15, T.GRAVEL)
				for dx in [1, 4, 7, 10, 13]:     # there is as much of it farther down
					SD._fill(g, b.x + dx, b.y + 19, b.x + dx, b.y + 26, T.BOULDER)
				_seen(g, Rect2i(b.x, b.y + 16, 16, 12))
		if n % 5 == 0 and s.state_hash() != s2.state_hash():
			t.check(false, "another game after %d ticks: %s, without it %s" % [n, s.colony.rock, s2.colony.rock])
			return
	t.check(dug and n < 9000 and s.state_hash() == s2.state_hash(), "the same to the end, %d ticks: %s" % [n, s.colony.rock])

## The look's own shore question (Colony._by_water, from sums) says what the rule for a shore says, everywhere.
func test_the_shore_from_sums(t) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 26
	var s = Sim.new()
	s.new_game(1)
	var bad := 0
	var yes := 0
	var no := 0
	for q: Vector2i in [Vector2i(3008, 2000), Vector2i(0, 5008), Vector2i(Defs.WORLD_W - 16, 5104), Vector2i(9008, 0), Vector2i(9104, Defs.WORLD_H - 16)]:
		for part in [1, 4, 30]:
			for y in range(q.y - 1, q.y + 18):
				for x in range(q.x - 1, q.x + 18):
					if y >= 0 and y < Defs.WORLD_H:
						s.world.set_tile(posmod(x, Defs.WORLD_W), y, T.WATER if rng.randi() % 100 < part else T.GRAVEL)
			var sums: PackedInt32Array = s.colony._water_sums(q.x - 1, q.y - 1, Colony.LOOK_PLACE_B + 3)
			for i in 256:
				var p := Vector2i(posmod(q.x + i % 16, Defs.WORLD_W), q.y + i / 16)
				var want: bool = Outp._coastal(s.world, p.x, p.y, Z)
				yes += int(want)
				no += int(not want)
				bad += int(Colony._by_water(sums, i % 16, i / 16) != want)
	t.check(bad == 0 and yes >= 500 and no >= 500, "%d places differ (%d at a shore, %d not)" % [bad, yes, no])

## A long search is under way, others are asked sooner, one after the other: each is there in its time and every answer is
## the whole search's, also when the ground changes while one waits half done, or that one is asked itself.
func test_the_one_asked_sooner_goes_first(t) -> void:
	var s = Sim.new()
	s.new_game(1)
	var world = s.world
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var mid := Vector2i(3000, 1992)         # a corner of a room (12 x 12, a door in every wall)
	_map(world, mid, 2, rng)
	var from := mid + Vector2i(3, 3)
	var tos := [mid + Vector2i(111, 75), mid + Vector2i(-69, 51), mid + Vector2i(39, -57)]
	for at in tos:                       # rooms' middles: nothing of them is a wall
		SD._fill(s, at.x - 2, at.y - 2, at.x + 3, at.y + 3, T.GRAVEL)
	var known := [0, 0]
	for how in ["", "wall", "far wall", "asked"]:
		var wa = WayAhead.new()
		var q := func(i: int, due: int, tick: int):
			var j = wa.want(from, _ring(world, tos[i]), tos[i] + Vector2i.ONE, 24000, due, tick)
			j.ready = 0
			return j
		var js := []
		var check := func(i: int) -> void:
			var goals := _ring(world, tos[i])
			var got: int = wa.answer(world, from, goals, tos[i] + Vector2i.ONE, 24000)
			var want := int(Pathfind.find(world, from, goals, tos[i] + Vector2i.ONE, 24000, false, false) != null)
			t.check(got == want, "%s, place %d: %d, the whole search says %d" % [how, i, got, want])
			known[want] += int(got >= 0)
			if got >= 0:
				t.check(js[i].opened == Pathfind.last_expanded, "%s, place %d: %d nodes, the whole search %d" % [how, i, js[i].opened, Pathfind.last_expanded])
		var a = q.call(0, 5000, 0)
		for n in 20:
			wa.work(world, n)
		var b = q.call(1, 300, 20)
		for n in range(20, 30):
			wa.work(world, n)
		var c = q.call(2, 200, 30)
		for n in range(30, 34):
			wa.work(world, n)
		js.append_array([a, b, c])
		t.check(a.opened > 0 and b.opened > 0 and c.opened > 0 and a.state + b.state + c.state == 0 and is_same(wa._on, c),
			"%s: three searches half done, the soonest under way: %s" % [how, [a.opened, b.opened, c.opened, a.state, b.state, c.state]])
		if how == "wall":                    # the first room is shut: no way from there to anywhere
			SD._fill(s, mid.x, mid.y, mid.x + 12, mid.y + 12, T.MOUNTAIN)
			SD._fill(s, mid.x + 1, mid.y + 1, mid.x + 11, mid.y + 11, T.GRAVEL)
		elif how == "far wall":              # only the longest one gets to this ground
			SD._fill(s, tos[0].x - 4, tos[0].y - 4, tos[0].x + 5, tos[0].y - 4, T.MOUNTAIN)
		elif how == "asked":                 # before its time: the one that waits longest
			check.call(0)
			t.check(wa.stats[1] == 1, "it was finished there: %s" % [wa.stats])
		for n in range(34, 200):
			wa.work(world, n)
		t.check(c.state != WayAhead.OPEN, "%s: the soonest is there in its time" % how)
		check.call(2)
		for n in range(200, 300):
			wa.work(world, n)
		t.check(b.state != WayAhead.OPEN, "%s: the second too" % how)
		check.call(1)
		if how != "asked":
			for n in range(300, 1000):
				wa.work(world, n)
			t.check(a.state != WayAhead.OPEN, "%s: and the first" % how)
			check.call(0)
		t.check(wa.jobs.is_empty() and wa._on == null and wa._aside.is_empty() and wa._spare.size() <= WayAhead.ASIDE_MOST, "%s: nothing is left over" % how)
		_map(world, mid, 2, rng)
		for at in tos:
			SD._fill(s, at.x - 2, at.y - 2, at.x + 3, at.y + 3, T.GRAVEL)
	t.check(known == [3, 9], "both answers: %s" % [known])
