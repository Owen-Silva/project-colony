extends RefCounted
## Lane stone-dry: a town whose quarries are empty. The words it gets (with and without a crew, with and without rock
## left near home), the early warning, the last worker let go, and the outpost whose stone part is paid in logs when
## there is neither stone nor a place for a quarry. A town with rock enough keeps no trace of any of it.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const SH = preload("res://ui/survival_hud.gd")
const CH = preload("res://ui/colony_hud.gd")
const PF = preload("res://tests/test_playfix_1222.gd")
const F2 = preload("res://tests/test_simfix2.gd")
const TO = preload("res://tests/test_outposts.gd")
const TW = preload("res://tests/test_words_1222.gd")
const RaidWords = preload("res://sim/army/raid_words.gd")
const T := Defs.Terrain
const R := Defs.Res

const HOUR := 750
const LOOK := 1500                      # ticks the looks near home and farther out may take: one block a tick, 240 ticks for
                                        # the way to a place, up to three places, then the look for land nobody has seen
const NEAR := Defs.COLONY_RADIUS + 14    # past the last tile a quarry on home land reaches

# --- Helpers ---

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

static func _count(s, what: String) -> int:
	var n := 0
	for e in s.events:                   # (the colony writes into the same list)
		if String(e).contains(what):
			n += 1
	return n

static func _said(s) -> String:
	return " | ".join(s.events)

## All rock within r tiles (a square) of p becomes gravel.
static func _clear(s, p: Vector2i, r: int) -> void:
	for y in range(maxi(p.y - r, 0), mini(p.y + r, Defs.WORLD_H - 1) + 1):
		for x in range(p.x - r, p.x + r + 1):
			var tl: int = s.world.tile(x, y)
			if tl == T.ROCK or tl == T.BOULDER:
				s.world.set_tile(posmod(x, Defs.WORLD_W), y, T.GRAVEL)

## Up to n rock tiles round p on open free ground, every third column, so a colonist can stand beside each of them.
static func _paint(s, p: Vector2i, n: int, kind: int = T.ROCK) -> int:
	var got := 0
	for dy in range(-11, 12):
		for dx in range(-9, 10, 3):
			var q := Vector2i(posmod(p.x + 1 + dx, Defs.WORLD_W), p.y + 1 + dy)
			if got >= n or (absi(dx) <= 2 and absi(dy) <= 2) or not s.world.passable(q.x, q.y):
				continue
			s.world.set_tile(q.x, q.y, kind)
			got += 1
	return got

## A town with one finished quarry that has nothing left. `left` rock tiles stay at another place near home (0 = none).
static func _dry_town(t, left := 0, cit := false) -> Dictionary:
	var f = F2.new()
	var s = TW._town(cit)
	var p: Vector2i = f._spot(s, "quarry", s.colony.home)
	t.check(p.x != -1, "a spot for a quarry")
	var c = s.colony
	var id: int = c.place("quarry", p.x, p.y)
	t.check(id > 0, "the quarry stands")
	c.debug_complete(id)
	_clear(s, c.home, NEAR + 16)
	if left > 0:
		var q := Vector2i(-1, -1)
		for off: Vector2i in c._rings(20):
			var w := Vector2i(posmod(c.home.x + off.x * 2, Defs.WORLD_W), c.home.y + off.y * 2)
			if Defs.tile_dist(w, p) < 26 or c._cut_off(w.x, w.y, Vector2i(2, 2)) or c._enclosed(w.x, w.y, Vector2i(2, 2)):
				continue
			var free := true
			for oy in range(-1, 3):
				for ox in range(-1, 3):
					free = free and s.world.passable(w.x + ox, w.y + oy)
			if free:
				q = w
				break
		t.check(q.x != -1, "a second place near home")
		var n := _paint(s, q, left)
		t.check(n >= mini(left, 40), "rock painted: %d" % n)
		t.check(c.placement_error("quarry", q.x, q.y) == "", "a quarry fits there: '%s'" % c.placement_error("quarry", q.x, q.y))
	return {"s": s, "c": c, "q": id}

static func _next_day(s) -> void:
	s.tick = (s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	_steps(s, 3 + LOOK)

# --- 1: true words, once ---

func test_empty_quarry_without_a_crew_says_so_once(t) -> void:
	var d := _dry_town(t, 60)
	var s = d.s
	var b = d.c.building(d.q)
	t.check(int(b.workers) == 0, "no crew")
	_steps(s, HOUR + LOOK)
	t.check(int(b.get("dry", 0)) == 1, "marked dry without a crew")
	t.check(_count(s, "The quarry has run out of rock in range: build another one near rock.") == 1, "another near rock: %s" % _said(s))
	_steps(s, 2 * HOUR)
	t.check(_count(s, "run out of rock") <= 1, "said once: %s" % _said(s))

func test_empty_quarry_with_no_rock_near_home(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	_steps(s, HOUR + LOOK)
	t.check(_count(s, "run out of rock in range, and no rock is left near home for another one") == 1, "no rock left: %s" % _said(s))
	t.check(_count(s, "E" + _go(s.colony).substr(1) + ". Research Logistics first.") == 1, "and the way out: %s" % _said(s))
	t.check(_count(s, "near rock.") == 0, "never 'another one near rock' when there is no place")
	_next_day(s)
	_steps(s, HOUR)
	t.check(_count(s, "then build an outpost and a quarry there") <= 1, "the way out is said once: %s" % _said(s))

func test_empty_quarry_lets_its_crew_go(t) -> void:
	for cit in [false, true]:
		var d := _dry_town(t, 0, cit)
		var s = d.s
		var c = d.c
		c.set_workers(d.q, 2)
		var b = c.building(d.q)
		if cit:                                      # just landed: no family works for the town yet, so by hand
			for a in c.agents:
				if int(b.workers) == 0 and int(a.b) == 0 and c.Families.can_work(a):
					a.b = int(d.q)
					b.workers += 1
		t.check(int(b.workers) > 0, "citizens %s: it has a crew (%d)" % [cit, int(b.workers)])
		_steps(s, HOUR + LOOK)
		t.check(int(b.workers) == 0, "citizens %s: the crew is free again (%d)" % [cit, int(b.workers)])
		var on := 0
		for a in c.agents:
			on += 1 if int(a.b) == int(d.q) else 0
		t.check(on == 0, "citizens %s: nobody belongs to it (%d)" % [cit, on])
		var back := 0
		for i in 6:
			_steps(s, HOUR / 2)
			back = maxi(back, int(b.workers))
		t.check(back == 0, "citizens %s: nobody is sent back (%d)" % [cit, back])

func test_warning_before_the_rock_is_gone(t) -> void:
	var d := _dry_town(t, 100)
	var s = d.s
	d.c.produced[R.STONE] = 10
	_next_day(s)
	t.check(_count(s, "Rock near home is running low") == 1, "warned: %s" % _said(s))
	t.check(_count(s, "20 stone") == 1, "with the stone an outpost needs: %s" % _said(s))
	t.check(_count(s, "Logistics") == 1, "and the research it needs first: %s" % _said(s))
	_next_day(s)
	t.check(_count(s, "running low") <= 1, "said once")
	t.check(int(d.c.rock.get("none", 0)) == 0, "a place is left")

func test_rich_town_keeps_no_trace(t) -> void:
	var s = TW._town()
	var c = s.colony
	c.produced[R.STONE] = 10
	_next_day(s)
	t.check(c.rock.is_empty(), "nothing noted: %s" % [c.rock])
	t.check(not c.to_dict().has("rock") and not c.canonical_keys().has("rock"), "nor saved or hashed")
	t.check(_count(s, "running low") == 0, "nor said")

func test_place_comes_back(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	_steps(s, HOUR + LOOK)
	t.check(int(d.c.rock.get("none", 0)) == 1, "none left")
	var b = d.c.building(d.q)
	_paint(s, Vector2i(b.x, b.y), 60)
	_next_day(s)
	t.check(int(d.c.rock.get("none", 0)) == 0, "rock again: the note goes")
	_steps(s, HOUR + LOOK)                             # each quarry is looked at once an hour
	t.check(int(b.get("dry", 0)) == 0, "and the quarry works again")

func test_store_line_says_the_same(t) -> void:
	var d := _dry_town(t, 60)
	var c = d.c
	_steps(d.s, HOUR + LOOK)
	c.stock[R.STONE] = 0
	TW._site(c, "mill", 6)
	t.check(SH.short_text(c, R.STONE).ends_with("The quarry has no rock left in reach: build a new one on grey rock."), "'%s'" % SH.short_text(c, R.STONE))
	d = _dry_town(t, 0)
	c = d.c
	_steps(d.s, HOUR + LOOK)
	c.stock[R.STONE] = 0
	TW._site(c, "mill", 6)
	t.check(SH.short_text(c, R.STONE).ends_with("No rock is left near home: %s." % _go(c)), "'%s'" % SH.short_text(c, R.STONE))

# --- 1b: the next step that is true ---

## The way out "explore", in the direction of the unseen land the note keeps (test_coal_way.gd).
static func _go(c) -> String:
	return preload("res://tests/test_coal_way.gd")._go(c, R.STONE)


## The place the town noted, as the lines name it: "the rock 96 tiles south-east" ("?" = it noted none).
static func _where(c) -> String:
	if not c.rock.has("ox"):
		return "?"
	var p := Vector2i(int(c.rock.ox), int(c.rock.oy))
	return "the rock %d tiles %s" % [Defs.tile_dist(p, c.home), RaidWords.way([p.x, p.y], [c.home.x, c.home.y])]

static func _seen(c) -> String:
	return "build an outpost at %s and a quarry there" % _where(c)

## Rock at a place beyond home an outpost can stand at; `show` = the player has explored it.
static func _far(t, s, show: bool) -> Vector2i:
	var c = s.colony
	var y: int = TO._row(c)
	var p := Vector2i(-1, -1)
	for off: Vector2i in c._rings(20):
		var q := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), y + off.y)
		var free := true
		for oy in range(-1, 3):
			for ox in range(-1, 3):
				free = free and s.world.passable(q.x + ox, q.y + oy)
		if free and not c._enclosed(q.x, q.y, Vector2i(2, 2)) and not c._cut_off(q.x, q.y, Vector2i(2, 2)):
			p = q
			break
	t.check(p.x != -1, "a place beyond home")
	var n := _paint(s, p, 60)
	t.check(n >= 56, "rock painted there, a quarry's worth: %d" % n)
	if show:
		s.player(0).explore.reveal_disc(s.world, p.x, p.y, 30)
	return p

func test_way_out_says_explore_until_rock_is_seen(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var c = d.c
	var p := _far(t, s, false)
	_steps(s, HOUR + LOOK)
	t.check(int(c.rock.get("out", -1)) == 0, "rock nobody has seen is not told: %s" % [c.rock])
	t.check(c.rock_way() == _go(c), "'%s'" % c.rock_way())
	s.player(0).explore.reveal_disc(s.world, p.x, p.y, 30)
	_next_day(s)
	t.check(int(c.rock.get("out", -1)) == 1, "explored: the answer turns within a day: %s" % [c.rock])
	t.check(c.rock_way() == _seen(c), "'%s'" % c.rock_way())
	c.stock[R.STONE] = 0
	TW._site(c, "mill", 6)
	t.check(SH.short_text(c, R.STONE).ends_with("No rock is left near home: %s." % _seen(c)), "the store's line too: '%s'" % SH.short_text(c, R.STONE))
	t.check(_count(s, "then build an outpost and a quarry there") == 1, "the event is said once: %s" % _said(s))

## Rock seen farther out counts from a quarry's worth on (112 stone; a rock tile gives 2, a boulder 3): less is not worth
## an outpost, and the words stay "explore".
func test_poor_rock_farther_out_is_not_told(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var c = d.c
	var p := _far(t, s, true)
	for row in [[50, T.ROCK, 0], [60, T.ROCK, 1], [36, T.BOULDER, 0], [40, T.BOULDER, 1]]:
		var what := "%d tiles of %d stone" % [row[0], Defs.GATHER[row[1]][1]]
		_clear(s, p, 60)
		t.check(_paint(s, p, row[0], row[1]) == row[0], "painted: %s" % what)
		if not c.rock.has("out"):
			_steps(s, HOUR + LOOK)
		else:
			_next_day(s)
		t.check(int(c.rock.get("out", -1)) == row[2], "%s: %s" % [what, c.rock])
		t.check(c.rock_way() == (_seen(c) if row[2] == 1 else _go(c)), "%s: '%s'" % [what, c.rock_way()])

## The land beside the rock is explored, the rock itself is not.
func test_rock_in_the_dark_is_not_told(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var p := _far(t, s, false)
	var ex = s.player(0).explore
	ex.reveal_disc(s.world, p.x, p.y, 30)
	for y in range(p.y - 40, p.y + 41):
		for x in range(p.x - 40, p.x + 41):
			var tl: int = s.world.tile(x, y)
			if (tl == T.ROCK or tl == T.BOULDER) and ex.is_explored(x, y):
				var cx: int = posmod(x, Defs.WORLD_W) / ex.CELL
				var ck: int = ex.chunk_of_cell(cx, y / ex.CELL)
				ex.masks[ck] = ex.chunk_bits(ck)[0] & ~ex.cell_bit(cx, y / ex.CELL)
	_steps(s, HOUR + LOOK)
	t.check(ex.is_explored(p.x, p.y) or ex.is_explored(p.x + 4, p.y) or ex.is_explored(p.x, p.y + 4) or ex.is_explored(p.x - 4, p.y) or ex.is_explored(p.x, p.y - 4), "some of the land there is seen")
	t.check(int(d.c.rock.get("out", -1)) == 0, "rock in the dark is not told: %s" % [d.c.rock])

## Seen rock with a mountain wall all round it and no shore: nobody gets there, so it is not told.
func test_rock_nobody_gets_to_is_not_told(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var p := _far(t, s, true)
	for y in range(-26, 27):
		for x in range(-26, 27):
			var q := Vector2i(posmod(p.x + x, Defs.WORLD_W), p.y + y)
			if maxi(absi(x), absi(y)) >= 25:
				s.world.set_tile(q.x, q.y, T.MOUNTAIN)
			elif s.world.tile(q.x, q.y) == T.WATER:
				s.world.set_tile(q.x, q.y, T.GRAVEL)
	_clear(s, p, 60)
	_paint(s, p, 60)                                   # the only rock out there
	d.c._reach_memo.clear()       # _far asked before the wall stood; in play the ground never changes like this
	t.check(d.c._cut_off(p.x, p.y, Vector2i(2, 2)), "the place is cut off")
	var tried := false
	var n := 0
	while n < 8000 and not d.c.rock.has("out"):
		s.step()
		n += 1
		tried = tried or (d.c.rock.has("look") and int(d.c.rock.look[0]) == 2 and int(d.c.rock.look[3]) > 0)
	t.check(tried, "the way there was asked for")
	t.check(int(d.c.rock.get("out", -1)) == 0, "no way there, not told: %s" % [d.c.rock])

## Two seen places, the farther one north (first in the old order) and walled in: the nearer one is asked for first, so
## the town's line doesn't wait 240 ticks for every place nobody gets to.
func test_nearest_rock_farther_out_is_asked_for_first(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var c = d.c
	var p := _far(t, s, true)
	var w := Vector2i(c.home.x, c.home.y - 150)
	t.check(p.y > c.home.y and Defs.tile_dist(p, c.home) < 140, "the good place is nearer, and south: %s of %s" % [p, c.home])
	for y in range(-26, 27):
		for x in range(-26, 27):
			s.world.set_tile(posmod(w.x + x, Defs.WORLD_W), w.y + y, T.MOUNTAIN if maxi(absi(x), absi(y)) >= 25 else T.GRAVEL)
	t.check(_paint(s, w, 60) == 60, "rock painted behind the wall")
	s.player(0).explore.reveal_disc(s.world, w.x, w.y, 30)
	c._reach_memo.clear()
	t.check(c._out_error(w) == "" and TO.Outp.site_reach_error(c, "outpost", w.x, w.y, Vector2i(2, 2)) != "", "only the way there is missing")
	var n := 0
	for i in 8000:
		if c.rock.has("out"):
			break
		s.step()
		n += int(c.rock.has("look") and int(c.rock.look[0]) == 2 and not c.rock.has("best"))   # until the first good place
	t.check(int(c.rock.get("out", -1)) == 1, "the good place is found: %s" % [c.rock])
	t.check(n > 240 and n < 480, "after one wait, not two: %d ticks" % n)

func test_way_out_names_the_rock_already_seen(t) -> void:
	var d := _dry_town(t, 0)
	var p := _far(t, d.s, true)
	_steps(d.s, HOUR + LOOK)
	var o := Vector2i(int(d.c.rock.get("ox", 0)), int(d.c.rock.get("oy", 0)))
	t.check(d.c._out_stone(o, d.c._explore()) >= d.c.OUT_STONE, "a quarry's worth of seen rock is worked from the place told: %s, painted %s" % [d.c.rock, p])
	t.check(TO.Outp.site_reach_error(d.c, "outpost", o.x, o.y, Vector2i(2, 2)) == "", "and one gets there: %s" % o)
	t.check(_count(d.s, "Build an outpost at %s and a quarry there. Research Logistics first." % _where(d.c)) == 1, "%s" % _said(d.s))
	t.check(_count(d.s, "xplore to find") == 0, "never 'explore' when rock is seen: %s" % _said(d.s))

func test_early_warning_says_the_true_step(t) -> void:
	for seen in [false, true]:
		var d := _dry_town(t, 100)
		_far(t, d.s, seen)
		d.c.produced[R.STONE] = 10
		_next_day(d.s)
		var want := "Keep 20 stone for an outpost at %s, and build a quarry there. Research Logistics first." % _where(d.c) if seen \
			else "Keep 20 stone for an outpost, and explore %s to find rock for it. Research Logistics first." % _go(d.c).get_slice(" ", 1)
		t.check(_count(d.s, want) == 1, "seen %s: %s" % [seen, _said(d.s)])

## As many outposts begun as the town may have: no "explore" and no "build an outpost". One lost: looked at again.
func test_way_out_when_no_outpost_may_be_built(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var c = d.c
	_far(t, s, true)
	var cap: int = Defs.OUTPOST_MAX + int(c.tech.era())
	var ids: Array = []
	for i in cap:
		var b: Dictionary = c._new_building("outpost", posmod(c.home.x + 400 + 100 * i, Defs.WORLD_W), c.home.y)
		c._add_building(b)
		ids.append(int(b.id))
	_steps(s, HOUR + LOOK)
	t.check(c.rock_way() == "your %d outposts are the most for now" % cap, "'%s'" % c.rock_way())
	t.check(_count(s, "Your %d outposts are the most for now." % cap) == 1, "%s" % _said(s))
	t.check(_count(s, "xplore to find") == 0 and _count(s, "uild an outpost") == 0, "nothing he can't do: %s" % _said(s))
	t.check(not c.rock.has("out"), "and no look for it: %s" % [c.rock])
	t.check(c.cancel(ids[0]), "one is given up")
	_steps(s, HOUR + LOOK)
	t.check(c.rock_way() == _seen(c), "one more may be built: '%s' %s" % [c.rock_way(), c.rock])

func test_begun_outpost_is_looked_past(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var c = d.c
	var p := _far(t, s, true)
	_steps(s, HOUR + LOOK)
	t.check(int(c.rock.get("out", -1)) == 1, "seen: %s" % [c.rock])
	_clear(s, p, 60)
	_paint(s, p, 60)                                   # the only rock out there
	c._add_building(c._new_building("outpost", p.x, p.y))
	_steps(s, HOUR + LOOK)
	t.check(int(c.rock.get("out", -1)) == 0, "that rock is taken: %s" % [c.rock])

func test_saved_in_the_middle_of_the_look_farther_out(t) -> void:
	for seen in [false, true]:
		var s = _dry_town(t, 0).s
		_far(t, s, seen)
		if not seen:                                    # explored land without rock: the look goes over it block by block
			_clear(s, Vector2i(s.colony.home.x, TO._row(s.colony)), 70)
			s.player(0).explore.reveal_disc(s.world, s.colony.home.x, TO._row(s.colony), 30)
		var n := 0
		while n < HOUR + LOOK and not (s.colony.rock.has("look") and int(s.colony.rock.look[0]) == 2 and int(s.colony.rock.look[2 if not seen else 3]) > 0):
			s.step()
			n += 1
		t.check(n < HOUR + LOOK and _count(s, "run out of rock") == 0, "seen %s: the line waits: %s" % [seen, s.colony.rock])
		var s2 = Sim.new()
		s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
		t.check(s2.state_hash() == s.state_hash(), "seen %s: the same hash after loading" % seen)
		_steps(s, LOOK)
		_steps(s2, LOOK)
		var want := _seen(s.colony) if seen else _go(s.colony)
		t.check(s.colony.rock_way() == want and s2.colony.rock_way() == want, "seen %s: %s | %s" % [seen, s.colony.rock, s2.colony.rock])
		t.check(_count(s, "run out of rock") == 1 and _count(s2, "run out of rock") == 1, "seen %s: said in both" % seen)
		t.check(s2.state_hash() == s.state_hash(), "seen %s: and the same hash" % seen)

## A save from before the look farther out: words that claim nothing, and the answer within an hour.
func test_old_save_without_the_answer(t) -> void:
	var d := _dry_town(t, 0)
	_steps(d.s, HOUR + LOOK)
	var o: Dictionary = JSON.parse_string(JSON.stringify(d.s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(o)
	s2.colony.rock.erase("out")
	s2.colony.rock.erase("ops")
	t.check(s2.colony.rock_way() == "build an outpost at rock farther away and a quarry there", "'%s'" % s2.colony.rock_way())
	_steps(s2, HOUR + LOOK)
	t.check(s2.colony.rock_way() == _go(s2.colony), "'%s'" % s2.colony.rock_way())

# --- 1c: what the second reader found ---

## "No place near home" goes as soon as any building or site is given up: its ground may take a quarry. Until the new
## look has an answer the outpost costs its stone again.
func test_a_site_given_up_ends_the_old_answer(t) -> void:
	var d := _dry_town(t, 60)
	var s = d.s
	var c = d.c
	TW._set_town(c, R.STONE, 0)
	for look in [[], [1, 0, 60 << 8, 0], [2, 0, 0, 0]]:
		var b: Dictionary = TW._site(c, "mill", 6)
		c.rock = {"low": 1, "none": 1, "told": 1, "ops": 0}
		if not look.is_empty():
			c.rock["look"] = look.duplicate()
		t.check(int(c.outpost_cost()[R.STONE]) == 0, "look %s: logs only while there is no place" % [look])
		t.check(c.cancel(int(b.id)), "look %s: the site is given up" % [look])
		t.check(not c.rock.has("none"), "look %s: the old answer goes: %s" % [look, c.rock])
		t.check(int(c.outpost_cost()[R.STONE]) == 20, "look %s: and the price in stone is back: %s" % [look, c.outpost_cost()])
		_steps(s, 120)
		t.check(not c.rock.has("none") and c.rock.has("x"), "look %s: the look starts over and finds the place: %s" % [look, c.rock])
		c.rock.erase("look")
	t.check(_count(s, "No place for another quarry") == 0, "and nothing untrue is said: %s" % _said(s))

func test_a_site_given_up_where_there_is_no_place(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var c = d.c
	_steps(s, HOUR + LOOK)
	var said: int = s.events.size()
	var b: Dictionary = TW._site(c, "mill", 6)
	t.check(c.cancel(int(b.id)), "given up")
	_steps(s, 120)
	t.check(int(c.rock.get("none", 0)) == 1, "still none two seconds later: %s" % [c.rock])
	_steps(s, LOOK)
	t.check(_count(s, "then build an outpost and a quarry there") == 1 and _count(s, "No place for another quarry") == 0, "nothing said twice (%d lines before): %s" % [said, _said(s)])

## A finished outpost at p and a finished quarry in its land: [outpost, quarry].
static func _op_town(t, s, p: Vector2i) -> Array:
	var c = s.colony
	c.tech.done["logistics"] = true
	var o: Dictionary = c._new_building("outpost", p.x, p.y)
	c._add_building(o)
	c.debug_complete(int(o.id))
	var w: Vector2i = c.quarry_place(c.center(o), Defs.OUTPOST_R, o)
	t.check(w.x != -1, "a place for a quarry at the outpost")
	var q: Dictionary = c._new_building("quarry", w.x, w.y)
	c._add_building(q)
	c.debug_complete(int(q.id))
	t.check(c.claim_op(q) == int(o.id), "the quarry is the outpost's")
	return [o, q]

func test_early_warning_with_an_outpost_at_work(t) -> void:
	var d := _dry_town(t, 100)
	var s = d.s
	_op_town(t, s, _far(t, s, true))
	d.c.produced[R.STONE] = 10
	_next_day(s)
	t.check(_count(s, "Rock near home is running low: about ") == 1, "warned: %s" % _said(s))
	t.check(_count(s, "stone for an outpost") == 0 and _count(s, "Build a quarry at your outpost") == 0, "and no advice he has followed: %s" % _said(s))
	_next_day(s)
	t.check(_count(s, "running low") <= 1, "said once")

## An outpost whose rock is used up is not "build a quarry at your outpost", with its empty quarry or without it.
func test_outpost_without_rock_is_not_the_way(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var c = d.c
	var p := _far(t, s, true)
	var pair := _op_town(t, s, p)
	_clear(s, p, 60)
	_steps(s, 2 * (HOUR + LOOK))
	t.check(int(pair[1].get("dry", 0)) == 1, "the outpost's quarry is empty")
	t.check(c.deconstruct(int(pair[1].id)) == "", "and taken down")
	for i in 3:
		t.check(c.rock_way() != "build a quarry at your outpost", "%d: '%s' %s" % [i, c.rock_way(), c.rock])
		_steps(s, LOOK)
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(s2.state_hash() == s.state_hash() and s2.colony.rock_way() == c.rock_way(), "the same after loading: %s" % [s2.colony.rock])
	_paint(s, p, 60)                                   # (in play: ground a building stood on)
	var b: Dictionary = c._new_building("mill", posmod(p.x + 4, Defs.WORLD_W), p.y)
	c._add_building(b)
	t.check(c.cancel(int(b.id)), "a site there is given up")
	_steps(s, LOOK)
	t.check(c.rock_way() == "build a quarry at your outpost", "a place again: '%s' %s" % [c.rock_way(), c.rock])

static func _fill(s, x0: int, y0: int, x1: int, y1: int, kind: int) -> void:
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			s.world.set_tile(posmod(x, Defs.WORLD_W), y, kind)

## 160 stone in one quarry's range, 80 on each bank of a river: no quarry there gets 112. The same rock without the river
## is told.
func test_rock_split_by_a_river_is_not_told(t) -> void:
	for river in [true, false]:
		var d := _dry_town(t, 0)
		var s = d.s
		var c = d.c
		var p := _far(t, s, true)
		_clear(s, p, 90)
		_fill(s, p.x - 14, p.y - 32, p.x + 36, p.y + 32, T.GRAVEL)
		for dx in [-9, -6, 7, 10]:
			_fill(s, p.x + dx, p.y - 9, p.x + dx, p.y + 10, T.ROCK)
		if river:                                      # all round the east bank
			_fill(s, p.x + 2, p.y - 30, p.x + 4, p.y + 30, T.WATER)
			_fill(s, p.x + 32, p.y - 30, p.x + 34, p.y + 30, T.WATER)
			_fill(s, p.x + 2, p.y - 30, p.x + 34, p.y - 28, T.WATER)
			_fill(s, p.x + 2, p.y + 28, p.x + 34, p.y + 30, T.WATER)
		c._reach_memo.clear()
		var n := 0
		while n < 8000 and (not c.rock.has("out") or c.rock.has("look")):   # and where to explore
			s.step()
			n += 1
		t.check(int(c.rock.get("out", -1)) == (0 if river else 1), "river %s: %s after %d ticks" % [river, c.rock, n])
		t.check(c.rock_way() == (_go(c) if river else _seen(c)), "river %s: '%s'" % [river, c.rock_way()])

## One block of land is seen. Its first places lie in a walled strip nobody gets to; the good ones are farther down.
func test_a_refused_place_leaves_the_rest_of_its_block(t) -> void:
	var d := _dry_town(t, 0)
	var s = d.s
	var c = d.c
	var p := _far(t, s, false)
	_clear(s, p, 90)
	var b := Vector2i(p.x / 16 * 16, p.y / 16 * 16)
	_fill(s, b.x - 16, b.y - 12, b.x + 72, b.y + 30, T.GRAVEL)
	_fill(s, b.x - 4, b.y - 4, b.x + 64, b.y + 6, T.MOUNTAIN)
	_fill(s, b.x - 2, b.y - 2, b.x + 62, b.y + 4, T.GRAVEL)
	for dx in [1, 4, 7, 10, 13]:
		_fill(s, b.x + dx, b.y + 8, b.x + dx, b.y + 15, T.BOULDER)
	var ex = s.player(0).explore
	for y in range(b.y, b.y + 16, 4):
		for x in range(b.x, b.x + 16, 4):
			var cx: int = posmod(x, Defs.WORLD_W) / 4
			var ck: int = ex.chunk_of_cell(cx, y / 4)
			ex.masks[ck] = ex.chunk_bits(ck)[0] | ex.cell_bit(cx, y / 4)
	c._reach_memo.clear()
	var z := Vector2i(2, 2)
	t.check(c._out_error(b + Vector2i(2, 2)) == "" and TO.Outp.site_reach_error(c, "outpost", b.x + 2, b.y + 2, z) != "", "nobody gets to the strip")
	t.check(c._out_error(b + Vector2i(2, 9)) == "" and TO.Outp.site_reach_error(c, "outpost", b.x + 2, b.y + 9, z) == "", "but to the rock below it: '%s'" % c._out_error(b + Vector2i(2, 9)))
	var n := 0
	for i in 8000:
		if c.rock.has("out"):
			break
		s.step()
		n += int(c.rock.has("look") and int(c.rock.look[0]) == 2 and not c.rock.has("best"))   # until the first good place
	t.check(int(c.rock.get("out", -1)) == 1 and int(c.rock.get("oy", 0)) > b.y + 6, "the good place is found: %s, block %s" % [c.rock, b])
	t.check(n > 240 and n < 400, "after one wait and a short one: %d ticks" % n)

# --- 2: an outpost without stone ---

static func _op_site(s) -> Vector2i:
	var c = s.colony
	c.tech.done["logistics"] = true
	var y: int = TO._row(c)
	s.player(0).explore.reveal_disc(s.world, c.home.x, y, 30)
	for off: Vector2i in c._rings(20):
		if s.placement_error("outpost", c.home.x + off.x, y + off.y) == "":
			return Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), y + off.y)
	return Vector2i(-1, -1)

func test_outpost_in_logs_only_when_there_is_no_other_way(t) -> void:
	for cit in [false, true]:
		var tag := "citizens %s" % cit
		var d := _dry_town(t, 0, cit)
		var s = d.s
		var c = d.c
		TW._set_town(c, R.LOGS, 200)
		TW._set_town(c, R.STONE, 40)
		var p := _op_site(s)
		t.check(p.x != -1, "%s: a site for an outpost" % tag)
		_steps(s, HOUR + LOOK)
		TW._set_town(c, R.LOGS, 200)
		TW._set_town(c, R.STONE, 20)
		var base: Array = Defs.bdef("outpost").cost
		t.check(int(c.rock.get("none", 0)) == 1, "%s: no place left at home" % tag)
		t.check(c.outpost_cost() == base, "%s: with 20 stone the usual price: %s" % [tag, c.outpost_cost()])
		TW._set_town(c, R.STONE, 0)
		var cost: Array = c.outpost_cost()
		t.check(int(cost[R.LOGS]) == 80 and int(cost[R.STONE]) == 0, "%s: 80 logs and no stone: %s" % [tag, cost])
		t.check(int(base[R.LOGS]) == 40 and int(base[R.STONE]) == 20, "%s: the table itself is untouched" % tag)
		t.check(c.outpost_short() == "", "%s: not refused: '%s'" % [tag, c.outpost_short()])
		TW._set_town(c, R.LOGS, 0)
		t.check(c.outpost_short() == "no logs, an outpost needs 80", "%s: '%s'" % [tag, c.outpost_short()])
		TW._set_town(c, R.LOGS, 200)
		t.check(s.placement_error("outpost", p.x, p.y) == "", "%s: '%s'" % [tag, s.placement_error("outpost", p.x, p.y)])
		var keep: int = c.rock.none
		c.rock.erase("none")
		t.check(s.placement_error("outpost", p.x, p.y) == "no stone, an outpost needs 20", "%s: a place left at home: stone it is ('%s')" % [
			tag, s.placement_error("outpost", p.x, p.y)])
		c.rock.none = keep
		var id: int = c.place("outpost", p.x, p.y)
		var b = c.building(id)
		t.check(b != null and int(Defs.cost_of(b)[R.LOGS]) == 80 and int(Defs.cost_of(b)[R.STONE]) == 0, "%s: the site asks for logs only" % tag)
		TW._set_town(c, R.STONE, 40)
		t.check(int(Defs.cost_of(b)[R.STONE]) == 0, "%s: a price once shown stays" % tag)
		c.debug_complete(id)
		TW._set_town(c, R.STONE, 0)
		t.check(c.deconstruct(id) == "", "%s: taken down again" % tag)
		t.check(int(c.stock[R.STONE]) == 0, "%s: taking it down gives no stone (%d)" % [tag, int(c.stock[R.STONE])])

func test_outpost_price_in_a_rich_town_and_a_sandbox(t) -> void:
	var s = TW._town()
	var c = s.colony
	c.stock[R.STONE] = 0
	t.check(c.outpost_cost() == Defs.bdef("outpost").cost, "rock near home: the usual price")
	c.rock = {"low": 1, "none": 1}
	c.sandbox = true
	t.check(c.outpost_cost() == Defs.bdef("outpost").cost, "a sandbox: the usual price")

## At 0 stone nobody may get stone out of an outpost he paid in logs: a cancelled site gives the logs back, and every
## place that asks what the site still needs (carriers, families, the town's shopping list) asks for logs only.
func test_outpost_in_logs_cancelled_gives_the_logs_back(t) -> void:
	for cit in [false, true]:
		var tag := "citizens %s" % cit
		var d := _dry_town(t, 0, cit)
		var s = d.s
		var c = d.c
		TW._set_town(c, R.LOGS, 200)
		TW._set_town(c, R.STONE, 40)
		var p := _op_site(s)
		t.check(p.x != -1, "%s: a site for an outpost" % tag)
		_steps(s, HOUR + LOOK)
		TW._set_town(c, R.LOGS, 90)
		TW._set_town(c, R.STONE, 0)
		var id: int = c.place("outpost", p.x, p.y)
		var b = c.building(id)
		t.check(b != null and int(Defs.cost_of(b)[R.LOGS]) == 80, "%s: started in logs" % tag)
		b.delivered[R.LOGS] = 50                      # what carriers brought so far
		TW._set_town(c, R.LOGS, 40)
		if cit:
			var nr: Array = c.cit_host.cit_building(id).need_res
			t.check(int(nr[R.LOGS]) == 30 and int(nr[R.STONE]) == 0, "%s: the site asks for 30 logs and no stone: %d, %d" % [tag, int(nr[R.LOGS]), int(nr[R.STONE])])
		t.check(not c._supplied(b), "%s: not all there yet" % tag)
		var s2 = Sim.new()
		s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
		var b2 = s2.colony.building(id)
		t.check(Defs.cost_of(b2) == Defs.cost_of(b), "%s: loaded, the half-built site keeps its price: %s" % [tag, Defs.cost_of(b2)])
		t.check(s2.state_hash() == s.state_hash(), "%s: the same hash after loading" % tag)
		for w in [s, s2]:
			var wc = w.colony
			t.check(wc.cancel(id), "%s: cancelled" % tag)
			t.check(wc.building(id) == null, "%s: the site is gone" % tag)
			t.check(int(wc.stock[R.LOGS]) == 90, "%s: all 90 logs are back: %d" % [tag, int(wc.stock[R.LOGS])])
			t.check(int(wc.stock[R.STONE]) == 0, "%s: and still no stone: %d" % [tag, int(wc.stock[R.STONE])])
		t.check(s2.state_hash() == s.state_hash(), "%s: and the same hash after cancelling" % tag)

func test_outpost_in_logs_is_finished_with_logs_alone(t) -> void:
	var d := _dry_town(t, 0)
	var c = d.c
	TW._set_town(c, R.LOGS, 200)
	TW._set_town(c, R.STONE, 40)
	var p := _op_site(d.s)
	_steps(d.s, HOUR + LOOK)
	TW._set_town(c, R.LOGS, 200)
	TW._set_town(c, R.STONE, 0)
	var b = c.building(c.place("outpost", p.x, p.y))
	b.delivered[R.LOGS] = 79
	t.check(not c._supplied(b), "79 logs are not enough")
	b.delivered[R.LOGS] = 80
	t.check(c._supplied(b), "80 logs are")

## left-fix 6: an outpost begun in stone that then finds none pays the stone still missing in logs, and only that: what was
## brought or is on its way counts, it is done once, and cancelling gives back what was brought.
func test_outpost_begun_in_stone_goes_on_in_logs(t) -> void:
	for cit in [false, true]:
		var tag := "citizens %s" % cit
		var d := _dry_town(t, 0, cit)
		var s = d.s
		var c = d.c
		TW._set_town(c, R.LOGS, 200)
		TW._set_town(c, R.STONE, 40)
		var p := _op_site(s)
		_steps(s, HOUR + LOOK)
		t.check(int(c.rock.get("none", 0)) == 1, "%s: no place left at home" % tag)
		TW._set_town(c, R.LOGS, 90)
		TW._set_town(c, R.STONE, 20)
		var b = c.building(c.place("outpost", p.x, p.y))
		t.check(b != null and Defs.cost_of(b) == Defs.bdef("outpost").cost, "%s: begun at the usual price" % tag)
		b.delivered[R.LOGS] = 30
		b.delivered[R.STONE] = 6
		b.incoming[R.STONE] = 2
		TW._set_town(c, R.STONE, 12)
		var now: int = c.tick
		while c.tick / 30 % 25 != c.pid % 25:
			c.tick += 30
		c.rock["look"] = [0, 0, 0, 0]                 # (no new look starts here)
		c._tick_rock()
		t.check(int(Defs.cost_of(b)[R.STONE]) == 20, "%s: the town still has the 12 stone: nothing changes" % tag)
		TW._set_town(c, R.STONE, 0)
		var keep: int = c.rock.none
		c.rock.erase("none")
		c._tick_rock()
		t.check(int(Defs.cost_of(b)[R.STONE]) == 20, "%s: a place for a quarry left at home: stone it is" % tag)
		c.rock.none = keep
		c._tick_rock()
		var cost: Array = Defs.cost_of(b)
		t.check(int(cost[R.STONE]) == 8 and int(cost[R.LOGS]) == 64, "%s: 12 missing stone = 24 logs more: %s" % [tag, cost])
		t.check(_count(s, "logs replace the 12 stone still missing") == 1, "%s: and it says so: %s" % [tag, _said(s)])
		c._tick_rock()
		t.check(Defs.cost_of(b) == cost, "%s: once" % tag)
		t.check(int(Defs.bdef("outpost").cost[R.STONE]) == 20, "%s: the table itself is untouched" % tag)
		c.rock.erase("look")
		c.tick = now
		b.delivered[R.STONE] = 8
		b.incoming[R.STONE] = 0
		b.delivered[R.LOGS] = 63
		t.check(not c._supplied(b), "%s: 63 logs and 8 stone are not enough" % tag)
		b.delivered[R.LOGS] = 64
		t.check(c._supplied(b), "%s: 64 logs and 8 stone are" % tag)
		var s2 = Sim.new()
		s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
		t.check(s2.state_hash() == s.state_hash() and Defs.cost_of(s2.colony.building(b.id)) == cost, "%s: loaded, the same" % tag)
		TW._set_town(c, R.LOGS, 0)
		t.check(c.cancel(b.id), "%s: cancelled" % tag)
		t.check(int(c.stock[R.LOGS]) == 64 and int(c.stock[R.STONE]) == 8, "%s: 64 logs and 8 stone are back: %d, %d" % [
			tag, int(c.stock[R.LOGS]), int(c.stock[R.STONE])])

## The kept list of quarries is the town's quarries, whatever is built or taken down.
func test_kept_quarries_are_the_towns_quarries(t) -> void:
	var d := _dry_town(t, 60)
	var c = d.c
	var ids := func(l: Array) -> Array: return l.map(func(b): return int(b.id))
	t.check(ids.call(c._quarries()) == [int(d.q)], "one: %s" % [ids.call(c._quarries())])
	var p: Vector2i = c.quarry_place(c.home, Defs.COLONY_RADIUS)
	TW._set_town(c, R.LOGS, 200)
	TW._set_town(c, R.STONE, 200)
	var id: int = c.place("quarry", p.x, p.y)
	t.check(ids.call(c._quarries()) == [int(d.q), id], "two: %s" % [ids.call(c._quarries())])
	t.check(c.deconstruct(int(d.q)) == "", "the old one comes down")
	t.check(ids.call(c._quarries()) == [id], "one again: %s" % [ids.call(c._quarries())])
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(d.s.to_dict())))
	t.check(ids.call(s2.colony._quarries()) == [id], "and after loading: %s" % [ids.call(s2.colony._quarries())])

# --- Save and load ---

func test_note_is_saved_and_a_loaded_town_goes_on_the_same(t) -> void:
	for left in [100, 0]:
		var d := _dry_town(t, left)
		var s = d.s
		d.c.produced[R.STONE] = 10
		_next_day(s)
		_steps(s, 40)
		t.check(not d.c.rock.is_empty(), "%d: noted: %s" % [left, d.c.rock])
		var s2 = Sim.new()
		s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
		t.check(s2.colony.rock == d.c.rock, "%d: loaded %s, was %s" % [left, s2.colony.rock, d.c.rock])
		t.check(d.c.canonical_keys().has("rock") and d.c.canonical_part("rock") == JSON.stringify(d.c.to_dict().rock, "", true),
			"%d: the players' games compare it: %s" % [left, d.c.canonical_part("rock")])
		t.check(s2.state_hash() == s.state_hash(), "%d: the same hash after loading" % left)
		_steps(s, HOUR + LOOK)
		_steps(s2, HOUR + LOOK)
		t.check(s2.state_hash() == s.state_hash(), "%d: and an hour later" % left)
		d.c.rock["low"] = 7
		t.check(s2.state_hash() != s.state_hash(), "%d: the note is in the hash" % left)

## Saved in the middle of a look, with the quarry's line still to come: the loaded town says the same at the same time.
func test_saved_in_the_middle_of_a_look(t) -> void:
	for left in [60, 0]:
		var s = _dry_town(t, left).s
		var n := 0
		while n < HOUR + LOOK and not (s.colony.rock.has("look") and int(s.colony.rock.look[2]) > 0):
			s.step()
			n += 1
		t.check(s.colony.rock.has("say") and _count(s, "run out of rock") == 0, "%d: the line waits: %s" % [left, s.colony.rock])
		var s2 = Sim.new()
		s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
		t.check(s2.state_hash() == s.state_hash(), "%d: the same hash after loading" % left)
		_steps(s, LOOK)
		_steps(s2, LOOK)
		t.check(_count(s, "run out of rock") == 1 and _count(s2, "run out of rock") == 1, "%d: said in both: %s | %s" % [left, _said(s), _said(s2)])
		t.check(not s.colony.rock.has("look") and not s.colony.rock.has("say"), "%d: the look is over: %s" % [left, s.colony.rock])
		t.check(s2.state_hash() == s.state_hash(), "%d: and the same hash" % left)

## Two towns that look on the same ticks: one of them a tick does the dear part, the other waits, and both get their
## answer. A game saved while one waits goes on the same.
func test_two_towns_look_in_turns(t) -> void:
	var s = _dry_town(t, 0).s
	var h: Vector2i = s.colony.home
	t.check(s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y)) != null, "a second town")
	while s.tick % 30 != 0:
		s.step()
	var towns: Array = s.players.map(func(p): return p.colony)
	for c in towns:
		c.rock = {"low": 1, "look": [c.LOOK_PLACE, 0, 0, 0]}
	var place: Vector2i = towns[1].quarry_place(towns[1].home, Defs.COLONY_RADIUS)
	var s2 = null
	var both := 0                                   # ticks on which more than one town did the dear part
	var waited := 0
	for i in 8000:
		var was: Array = []
		for c in towns:
			var l: Array = c.rock.get("look", [])
			was.append("" if l.is_empty() or (int(l[0]) >= c.LOOK_OUT and int(l[3]) > 1) else str(l))
		if not towns[0].rock.has("look") and not towns[1].rock.has("look"):
			break
		s.step()
		if s2 != null:
			s2.step()
		var went := 0
		for j in 2:
			went += int(was[j] != "" and was[j] != str(towns[j].rock.get("look", [])))
		both += int(went > 1)
		waited += int(went == 1 and was[0] != "" and was[1] != "")
		if waited == 10 and s2 == null:
			s2 = Sim.new()
			s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
			t.check(s2.state_hash() == s.state_hash(), "the same hash after loading")
	t.check(both == 0, "one town a tick: %d ticks with two" % both)
	t.check(waited >= 10, "they did look at the same time: %d ticks" % waited)
	t.check(towns[0].rock.has("none") and not towns[0].rock.has("look"), "the dry town's answer: %s" % [towns[0].rock])
	t.check(not towns[1].rock.has("look") and towns[1].rock.has("none") == (place.x < 0), "the other town's answer, %s: %s" % [place, towns[1].rock])
	t.check(s2 != null and s2.state_hash() == s.state_hash(), "loaded while one waited: the same hash at the end")

# --- What it costs ---

func test_what_the_look_costs(t) -> void:
	for left in [-1, 60, 0]:
		var s
		if left < 0:
			s = TW._town()
		else:
			s = _dry_town(t, left).s
		var c = s.colony
		var t0 := Time.get_ticks_usec()
		var at := 0
		var stone := 0
		while at >= 0:
			var part: Array = c._count_step(c.home, Defs.COLONY_RADIUS, null, at)
			at = part[0]
			stone += int(part[1])
		var t1 := Time.get_ticks_usec()
		var p: Vector2i = c.quarry_place(c.home, Defs.COLONY_RADIUS)
		var t2 := Time.get_ticks_usec()
		print("STONEDRY cost left=%d stone=%d count=%d us place=%d us at=%s" % [left, stone, t1 - t0, t2 - t1, p])
		t.check((stone >= c.ROCK_LOW) == (left < 0), "left %d: stone %d" % [left, stone])
		t.check((p.x >= 0) == (left != 0), "left %d: place %s" % [left, p])
		if p.x >= 0:
			t.check(c.placement_error("quarry", p.x, p.y) == "", "left %d: and it is one: '%s'" % [left, c.placement_error("quarry", p.x, p.y)])

# --- What the player reads before the click ---

func scene_test_price_and_reason_before_the_click(t) -> void:
	var keep: int = PF.GameTheme.ui_scale
	for vp: Vector2i in TW.SIZES:
		var h := PF.new()
		var m = h._main_at(t, vp)
		var c = m.sim.colony
		c.tech.done["logistics"] = true
		c.stock[R.LOGS] = 100
		c.stock[R.STONE] = 0
		var said: String = m.ghost_price("outpost", -1)
		t.check(said == "Outpost: 40 logs, 20 stone", "%s: the usual price '%s'" % [vp, said])
		c.rock = {"low": 1, "none": 1}
		said = m.ghost_price("outpost", -1)
		t.check(said == "Outpost: 80 logs\nNo rock left near home: logs replace the 20 stone.", "%s: '%s'" % [vp, said])
		var dock = m.build_mode.dock
		dock.refresh(m.sim)
		t.check(String(dock._cost_text["outpost"]) == "80 logs", "%s: the build menu says '%s'" % [vp, dock._cost_text["outpost"]])
		t.check(not dock._short.has("outpost"), "%s: and it is not short: %s" % [vp, dock._short.get("outpost", "")])
		t.check(String(dock.rows["outpost"].tooltip_text).contains("logs replace the 20 stone"), "%s: its tip says why: '%s'" % [vp, dock.rows["outpost"].tooltip_text])
		var line: Label = dock._costs["outpost"]
		t.check(line.text.replace("\n", " ") == "80 logs no rock left near home", "%s: the row says why too: '%s'" % [vp, line.text])
		var need: int = line.get_combined_minimum_size().x
		# the column is _text_w wide and every line in it is that wide at least; _wrap_w (2 less) is where the words wrap
		t.check(need <= dock._text_w * PF.GameTheme.ui_scale, "%s: and it fits its column: %d of %d" % [vp, need, dock._text_w * PF.GameTheme.ui_scale])
		c.stock[R.STONE] = 20
		dock.refresh(m.sim)
		t.check(String(dock._cost_text["outpost"]) == "40 logs, 20 stone", "%s: back to '%s'" % [vp, dock._cost_text["outpost"]])
		t.check(line.text.replace("\n", " ") == "40 logs, 20 stone", "%s: and no reason under it: '%s'" % [vp, line.text])
		h._drop(m, keep)
