extends RefCounted
## Lane way-words: the towns of the long space play that followed the advice on the screen and stood still. A: a finished
## public quarry or mine whose good a site or a workshop waits for gets its first hand, and keeps it, while the free half
## of the crew builds; a site nobody can work on keeps nobody free. B: the advice says that an outpost's mine stands empty,
## names a direction to explore in, and never names a place on land nobody has seen.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const CP = preload("res://tests/test_crew_post.gd")
const CW = preload("res://tests/test_coal_way.gd")
const SD = preload("res://tests/test_stone_dry.gd")
const TW = preload("res://tests/test_words_1222.gd")
const SH = preload("res://ui/survival_hud.gd")
const RaidWords = preload("res://sim/army/raid_words.gd")
const R := Defs.Res

# --- Helpers ---

## A town with n crew, food enough, `mill_n` of them at a woodcutter, a quarry with rock and nobody in it, a mason's site
## that waits for stone, and no stone in the public store.
func _crew_town(t, n: int, mill_n: int, site := true) -> Dictionary:
	var cp = CP.new()
	var s = cp._world()
	var c = s.colony
	c.cit.gov.crew_set = true
	c.cit.pub[R.FOOD] = int(c.cit.pub[R.FOOD]) + 1000
	c.cit.gov.food_in = PackedInt32Array([0, 1000, 1000])
	c.tech.unlock_all()
	var crew: Array = cp._crew(s, n)
	t.check(crew.size() == n, "%d crew (%d)" % [n, crew.size()])
	var mill: int = cp._build(s, "woodcutter")
	var quarry: int = cp._build(s, "quarry")
	var mason: int = cp._build(s, "mason", true) if site else 0
	t.check(mill > 0 and quarry > 0 and (mason > 0 or not site), "woodcutter %d, quarry %d, mason %d" % [mill, quarry, mason])
	c.set_workers(quarry, 0)
	c.set_workers(mill, mill_n)
	c.cit.pub[R.STONE] = 0
	c.cit.pub[R.LOGS] = 0
	var h = c.cit_host
	h._need_tick = -1
	t.check(int(c.building(mill).workers) == mill_n and int(c.building(quarry).workers) == 0, "%d at the woodcutter, nobody in the quarry" % mill_n)
	t.check(c.gather_tiles("quarry", int(c.building(quarry).x), int(c.building(quarry).y)) > 0, "the quarry has rock")
	return {"cp": cp, "s": s, "c": c, "h": h, "crew": crew, "mill": mill, "quarry": quarry, "mason": mason}

func _staff(w: Dictionary) -> void:
	w.h._need_tick = -1
	w.h._staff_step(w.h.STAFF_TICKS - 1)

## The looks for a way of one round: every building once (_look_way: one a tick).
func _looks(c) -> void:
	for i in c.buildings.size():
		c.cit_host._look_way(i)

func _at(w: Dictionary, what: String) -> int:
	return int(w.c.building(int(w[what])).workers)

func _free(w: Dictionary) -> int:
	var n := 0
	for aid in w.crew:
		n += int(int(w.c.agent(aid).b) == 0)
	return n

# --- A: the first hand of a quarry or mine whose good is missing ---

func test_a_quarry_gets_its_first_hand_while_a_site_waits_for_stone(t) -> void:
	var w := _crew_town(t, 4, 2)
	t.check(_free(w) == 2 and w.h.staff_keep() == 2, "two free, two kept for the site: %d, %d" % [_free(w), w.h.staff_keep()])
	_staff(w)
	t.check(_at(w, "quarry") == 1, "one hand digs the stone the site waits for: %d" % _at(w, "quarry"))
	for i in 4:
		_staff(w)
	t.check(_at(w, "quarry") == 1 and _free(w) == 2, "one hand only, and half the crew stays free: quarry %d, free %d" % [_at(w, "quarry"), _free(w)])
	w.c.cit.pub[R.STONE] = 30                        # just what the site needs (a full store would close the quarry anyway)
	w.c.cit.pub[R.LOGS] = 40
	w.c.set_workers(w.quarry, 0)
	w.c.set_workers(w.mill, 2)
	_staff(w)
	t.check(_at(w, "quarry") == 0, "stone enough for the site: the free half is kept as before: %d" % _at(w, "quarry"))

func test_a_the_last_hand_is_not_taken_back_while_stone_is_missing(t) -> void:
	var w := _crew_town(t, 2, 1)
	w.c.set_workers(w.quarry, 1)
	w.c.cit.pub[R.LOGS] = 40                         # logs enough: only the stone is missing
	t.check(_free(w) == 0 and _at(w, "quarry") == 1, "everybody at a job")
	_staff(w)
	t.check(_at(w, "quarry") == 1 and _at(w, "mill") == 0, "the woodcutter gives one back, not the quarry: %d, %d" % [_at(w, "quarry"), _at(w, "mill")])
	w.c.cit.pub[R.STONE] = 30
	w.c.set_workers(w.mill, 1)
	_staff(w)
	t.check(_at(w, "quarry") == 0, "stone enough: the newer one gives back as before: %d" % _at(w, "quarry"))

func test_a_a_workshop_without_its_good_counts_too(t) -> void:
	var w := _crew_town(t, 4, 2, true)
	w.c.debug_complete(w.mason)                      # the mason itself now needs stone to work
	var well: int = w.cp._build(w.s, "woodcutter", true)      # an open site that needs no stone
	t.check(well > 0, "another site")
	w.c.set_workers(w.mason, 0)
	w.c.set_workers(w.quarry, 0)
	w.c.set_workers(w.mill, 2)
	w.c.cit.pub[R.STONE] = 0
	w.h._need_tick = -1
	t.check(w.h._site_need(0, R.STONE) == 0, "no site waits for stone")
	_staff(w)
	t.check(_at(w, "quarry") == 1, "the mason waits for it: %d" % _at(w, "quarry"))

func test_a_someone_stays_free_to_build(t) -> void:
	var w := _crew_town(t, 2, 0)
	var second: int = w.cp._build(w.s, "quarry")
	t.check(second > 0, "a second quarry")
	w.c.set_workers(second, 0)
	w.c.cit.pub[R.STONE] = 0
	for i in 4:
		_staff(w)
	t.check(_free(w) == 1, "two crew, two empty quarries: one digs, one builds: %d free" % _free(w))
	w.c.set_workers(w.quarry, 1)
	w.c.set_workers(second, 1)
	t.check(_free(w) == 0, "both dig")
	_staff(w)
	t.check(_free(w) == 1, "one of them is given back for the site: %d free" % _free(w))

func test_a_a_site_nobody_can_work_on_keeps_nobody_free(t) -> void:
	for how in ["fire", "unreach"]:
		var w := _crew_town(t, 4, 0)
		t.check(w.h.staff_keep() == 2, "an open site keeps half the crew free: %d" % w.h.staff_keep())
		w.c.building(w.mason)[how] = int(w.s.tick) + 100000
		w.h._need_tick = -1
		t.check(w.h.staff_keep() == 0, "%s: nobody is kept for it: %d" % [how, w.h.staff_keep()])

## The crew town with its quarry shut by hand and an outpost far off, its quarry on rock, nobody in either.
func _far_town(t, n: int, mill_n: int) -> Dictionary:
	var w := _crew_town(t, n, mill_n)
	var pair: Array = SD._op_town(t, w.s, SD._far(t, w.s, true))
	w["op"] = int(pair[0].id)
	w["far"] = int(pair[1].id)
	w.c.set_workers(w.op, 0)
	w.c.set_workers(w.far, 0)
	w.c.set_workers(w.quarry, 0)
	w.c.set_workers(w.mill, mill_n)
	w.h.held[int(w.quarry)] = 0
	w.c.cit.pub[R.STONE] = 0
	w.c.cit.pub[R.LOGS] = 40                         # only the stone is missing
	_lay(w, 0)
	t.check(_at(w, "op") == 0 and _at(w, "far") == 0 and _at(w, "mill") == mill_n, "nobody at the outpost, %d at the woodcutter" % mill_n)
	return w

## (An empty store has no row, as store_take leaves it; a loaded game drops an empty one, so it would be another game.)
func _lay(w: Dictionary, n: int) -> void:
	if n > 0:
		w.c.building(w.op)["ostore"] = {R.STONE: n}
	else:
		w.c.building(w.op).erase("ostore")

## Water all round building bid, three tiles off it, and rock inside with it: nobody walks there any more (as with its
## bridge gone), and it is not for want of rock that nobody digs. The bridge that goes is a building change, which is when
## the colony asks for its ways again; water painted by a test is none, so the kept answers are dropped by hand.
func _ring(t, c, bid: int) -> void:
	var b: Dictionary = c.building(bid)
	var size := Vector2i(int(b.w), int(b.h))
	t.check(not c._cut_off(int(b.x), int(b.y), size), "the crew walks there")
	for y in range(-3, size.y + 3):
		for x in range(-3, size.x + 3):
			var at := Vector2i(posmod(int(b.x) + x, Defs.WORLD_W), int(b.y) + y)
			if x == -3 or y == -3 or x == size.x + 2 or y == size.y + 2:
				c.world.set_tile(at.x, at.y, Defs.Terrain.WATER)
			elif x == -2 and c.world.passable(at.x, at.y):
				c.world.set_tile(at.x, at.y, Defs.Terrain.ROCK)
	c._reach_memo.clear()
	t.check(c._cut_off(int(b.x), int(b.y), size), "and now nobody does")
	_looks(c)
	t.check(c.gather_tiles("quarry", int(b.x), int(b.y)) > 0, "with rock left to dig")

func test_a_a_quarry_nobody_gets_to_has_no_claim_on_a_hand(t) -> void:
	for how in ["water", "unreach"]:                 # an outpost's quarry with water round it; one at home with no way to it
		for n in [4, 2]:
			var w := _far_town(t, n, n / 2) if how == "water" else _crew_town(t, n, n / 2)
			var what := "far" if how == "water" else "quarry"
			if how == "water":
				_ring(t, w.c, w.far)
			else:
				w.c.building(w.quarry)["unreach"] = int(w.s.tick) + 1000
			if n == 4:
				_staff(w)
				t.check(_at(w, what) == 0 and _at(w, "mill") == 2, "%s: no first hand for it: quarry %d, woodcutter %d" % [how, _at(w, what), _at(w, "mill")])
				t.check(w.h.pub_staff_why(w[what]) != "", "%s: and the panel promises none" % how)
			else:
				w.c.set_workers(w[what], 1)
				t.check(_at(w, what) == 1 and _free(w) == 0, "%s: one digs there, nobody is free" % how)
				_staff(w)
				t.check(_at(w, what) == 0 and _at(w, "mill") == 1, "%s: it does not keep the last one: quarry %d, woodcutter %d" % [how, _at(w, what), _at(w, "mill")])

## The pass itself searches no way (12 ms with six outposts, after every building that went up): one building a tick is
## looked at, and what was found is a mark on it, the same on every computer whether it searched before or loaded just now.
## Where two games' states differ first ("" = nowhere): for the message of a failed check.
static func _apart(a, b, path := "") -> String:
	if typeof(a) != typeof(b):
		return " | %s: %s / %s" % [path, type_string(typeof(a)), type_string(typeof(b))]
	if a is Array:
		for i in mini(a.size(), b.size()):
			var d := _apart(a[i], b[i], "%s.%d" % [path, i])
			if d != "":
				return d
		return "" if a.size() == b.size() else " | %s: %d / %d long" % [path, a.size(), b.size()]
	if a is Dictionary:
		for k in a:
			var d := _apart(a[k], b.get(k), "%s.%s" % [path, k])
			if d != "":
				return d
		return "" if a.size() == b.size() else " | %s: %d / %d keys" % [path, a.size(), b.size()]
	if a == b:
		return ""
	var x := str(a)
	var y := str(b)
	var at := 0
	while at < mini(x.length(), y.length()) and x[at] == y[at]:
		at += 1
	return " | %s at %d: ..%s / ..%s" % [path, at, x.substr(maxi(0, at - 50), 110), y.substr(maxi(0, at - 50), 110)]

func test_a_the_pass_searches_no_way_itself(t) -> void:
	var w := _far_town(t, 4, 2)
	var c = w.c
	_looks(c)
	var plain = CW._loaded(w.s)
	t.check(plain.state_hash() == w.s.state_hash(), "the town by itself loads as the same game" + _apart(w.s.state_array(), plain.state_array()))
	t.check(not c.building(w.far).has("cut") and not c.building(w.op).has("cut"), "they walk there: no mark")
	c._reach_memo.clear()
	w.h._need_tick = -1
	w.h._staff_step(w.h.STAFF_TICKS * c.buildings.size() - 1)
	t.check(_at(w, "far") == 1, "the outpost's quarry gets its first hand: %d" % _at(w, "far"))
	var asked := 0
	for what in ["far", "op", "quarry"]:
		var b: Dictionary = c.building(w[what])
		if c.buildings.back() != b:                  # (the one building this tick looks at)
			asked += int(c._reach_memo.has(-(Defs.tkey(int(b.x), int(b.y)) * 16 + int(b.w) * 4 + int(b.h)) - 1))
	t.check(asked == 0, "and no way was searched for it: %d" % asked)
	var was := {}
	var f: Dictionary = c.building(w.far)
	for y in range(-3, int(f.h) + 3):
		for x in range(-3, int(f.w) + 3):
			var at := Vector2i(posmod(int(f.x) + x, Defs.WORLD_W), int(f.y) + y)
			was[at] = c.world.tile(at.x, at.y)
	_ring(t, c, w.far)
	t.check(int(f.get("cut", 0)) == 1 and not c.building(w.op).has("cut"), "water round the quarry: it has the mark, its outpost none")
	f.erase("cut")
	SD._steps(w.s, c.buildings.size() + 1)
	t.check(int(f.get("cut", 0)) == 1, "the game's own steps find it within one round")
	var s2 = CW._loaded(w.s)
	t.check(int(s2.colony.building(w.far).get("cut", 0)) == 1, "a loaded game knows it at once")
	t.check(s2.state_hash() == w.s.state_hash(), "and is the same game" + _apart(w.s.state_array(), s2.state_array()))
	SD._steps(w.s, 2 * w.h.STAFF_TICKS)
	SD._steps(s2, 2 * w.h.STAFF_TICKS)
	t.check(s2.state_hash() == w.s.state_hash(), "two passes later too" + _apart(w.s.state_array(), s2.state_array()))
	var kept: String = str(w.s.state_hash())
	f.erase("cut")
	t.check(str(w.s.state_hash()) != kept, "the mark is in the hash")
	f["cut"] = 1
	for at in was:
		c.world.set_tile(at.x, at.y, was[at])
	c._reach_memo.clear()
	_looks(c)
	t.check(not f.has("cut"), "the way is open again: the mark is gone")

func test_a_the_outposts_porter_comes_with_its_digger_and_stays(t) -> void:
	for mill_n in [0, 2]:
		var w := _far_town(t, 4, mill_n)
		_staff(w)
		if mill_n == 0:
			t.check(_at(w, "far") == 1 and _at(w, "op") == 1, "hands enough: both at once: %d, %d" % [_at(w, "far"), _at(w, "op")])
		for i in 2:
			_staff(w)
		for i in 6:
			t.check(_at(w, "far") == 1 and _at(w, "op") == 1, "%d at the woodcutter, step %d: one digs, one brings it home: %d, %d" % [mill_n, i, _at(w, "far"), _at(w, "op")])
			t.check(_free(w) == 2, "and half the crew stays free: %d" % _free(w))
			_staff(w)

func test_a_one_hand_for_two_takes_turns(t) -> void:
	var w := _far_town(t, 2, 0)
	_staff(w)
	t.check(_at(w, "far") == 1 and _at(w, "op") == 0 and _free(w) == 1, "nothing lies there: he digs: %d, %d" % [_at(w, "far"), _at(w, "op")])
	_lay(w, 3)
	_staff(w)
	t.check(_at(w, "far") == 1, "not a load yet: he digs on")
	_lay(w, 20)
	_staff(w)
	t.check(_at(w, "far") == 0 and _at(w, "op") == 1 and _free(w) == 1, "loads lie there: he brings them home: %d, %d" % [_at(w, "far"), _at(w, "op")])
	_staff(w)
	t.check(_at(w, "op") == 1, "and keeps at it")
	_lay(w, 0)
	var porter: Dictionary = {}
	for a in w.c.agents:
		if int(a.b) == int(w.op):
			porter = a
	porter["carry"] = R.STONE
	porter["amt"] = 4
	_staff(w)
	t.check(_at(w, "op") == 1, "the last load in his hands: he brings it home first")
	porter["carry"] = -1
	porter["amt"] = 0
	_staff(w)
	t.check(_at(w, "far") == 1 and _at(w, "op") == 0 and _free(w) == 1, "nothing left there: he digs again: %d, %d" % [_at(w, "far"), _at(w, "op")])
	w.h.held[int(w.op)] = 0
	_lay(w, 20)
	_staff(w)
	t.check(_at(w, "far") == 1 and _at(w, "op") == 0, "no porter wanted by hand: he digs on")

func test_a_a_lone_porter_goes_first_where_stone_lies(t) -> void:
	var w := _far_town(t, 2, 0)
	_lay(w, 20)
	t.check(w.h.pub_staff_why(w.op) == "", "the panel: its porter comes: '%s'" % w.h.pub_staff_why(w.op))
	_staff(w)
	t.check(_at(w, "op") == 1 and _at(w, "far") == 0, "stone lies there: the porter first: %d, %d" % [_at(w, "op"), _at(w, "far")])
	w.c.cit.pub[R.STONE] = 30
	w.c.set_workers(w.mill, 1)
	_staff(w)
	t.check(_at(w, "op") == 0, "stone enough at home: he is given back for the site as before: %d" % _at(w, "op"))

func test_a_a_pinned_digger_keeps_his_place(t) -> void:
	var w := _far_town(t, 2, 0)
	t.check(w.cp._post(w.s, w.crew[0], w.far) == "", "put there by hand")
	_lay(w, 20)
	_staff(w)
	t.check(_at(w, "far") == 1 and int(w.c.agent(w.crew[0]).b) == int(w.far), "he stays: %d" % _at(w, "far"))

func test_a_food_comes_before_the_outpost(t) -> void:
	var w := _far_town(t, 2, 0)
	var food: int = w.cp._build(w.s, "forager")
	t.check(food > 0, "a food job")
	w.c.set_workers(food, 0)
	w.c.set_workers(w.far, 1)
	w.c.set_workers(w.op, 1)
	w.c.cit.pub[R.FOOD] = 0
	w.c.cit.gov.food_in = PackedInt32Array([0, 0, 0])
	t.check(w.h.food_low() and _free(w) == 0, "no food, everybody at a job")
	_staff(w)
	t.check(int(w.c.building(food).workers) == 1, "one of them goes to the food: %d" % int(w.c.building(food).workers))

func test_a_what_stays_as_it_was(t) -> void:
	var w := _crew_town(t, 4, 2)
	w.h.held[int(w.quarry)] = 0
	_staff(w)
	t.check(_at(w, "quarry") == 0, "set to 0 by hand: stays 0")
	w.h.held.erase(int(w.quarry))
	for aid in w.crew:                               # everybody where the player put them
		w.cp._post(w.s, aid, w.mill)
	var pinned: int = _at(w, "mill")
	_staff(w)
	t.check(_at(w, "mill") == pinned and pinned == 2, "a pin stays: %d" % _at(w, "mill"))

func test_a_the_panel_does_not_say_wait_for_a_building(t) -> void:
	var w := _crew_town(t, 4, 2)
	t.check(w.h.pub_staff_why(w.quarry) == "", "its first hand comes at once: '%s'" % w.h.pub_staff_why(w.quarry))
	w.c.cit.pub[R.STONE] = 30
	w.h._need_tick = -1
	t.check(w.h.pub_staff_why(w.quarry) == "Free crew finish a building first.", "with stone enough: '%s'" % w.h.pub_staff_why(w.quarry))

# --- B1: an outpost's mine without workers ---

const IDLE_MINE := "your outpost's mine has no workers: "

func test_b1_an_outposts_empty_mine_is_said(t) -> void:
	var w := CW._town(t, 500)
	var s = w.s
	var c = w.c
	CW._show(s, c.OUT_R)
	CW._day(t, s)
	var n := CW._note(c)
	var far: Array = CW._coal(c, c.OUT_R).filter(func(d): return int(d.cx) == int(n.get("ox", -1)) and int(d.cy) == int(n.get("oy", -1)))
	t.check(far.size() == 1, "coal seen farther out: %s" % [n])
	if far.is_empty():
		return
	CW._outpost(t, s, far[0])
	var mine := CW._mine(t, c, far[0])
	CW._steps(s, 800)
	CW._end(t, s)
	t.check(int(mine.workers) == 0, "nobody works there")
	t.check(c.way_out(R.COAL) == IDLE_MINE + "put some in it", "said: '%s' %s" % [c.way_out(R.COAL), CW._note(c)])
	t.check(c._way_line(R.COAL) == "Your outpost's mine has no workers: put some in it.", "the line: '%s'" % c._way_line(R.COAL))
	t.check(c.way_out(R.COAL).length() <= 75, "fits")
	var s2 = CW._loaded(s)
	t.check(s2.state_hash() == s.state_hash() and s2.colony.way_out(R.COAL) == c.way_out(R.COAL), "the same after loading")
	c.set_workers(int(mine.id), 1)
	t.check(int(mine.workers) == 1 and not c.way_out(R.COAL).begins_with(IDLE_MINE), "gone with a worker: '%s'" % c.way_out(R.COAL))
	c.set_workers(int(mine.id), 0)
	CW._leave(c, far[0], 0)
	t.check(not c.way_out(R.COAL).begins_with(IDLE_MINE), "nor for a mine with nothing left: '%s'" % c.way_out(R.COAL))

func test_b1_why_the_outposts_quarry_is_empty(t) -> void:
	var d := SD._dry_town(t, 0, true)
	var s = d.s
	var c = d.c
	c.cit.gov.crew_set = true
	var pair := SD._op_town(t, s, SD._far(t, s, true))
	SD._steps(s, SD.HOUR + SD.LOOK)
	var q: Dictionary = pair[1]
	var idle := "your outpost's quarry has no workers: "
	c.cit_host.held.erase(int(q.id))
	c.set_workers(int(q.id), 0)
	c.cit_host.held.erase(int(q.id))
	t.check(int(q.workers) == 0 and int(q.get("dry", 0)) == 0, "rock left, nobody there")
	if c.cit.crew_ids().is_empty():
		t.check(c.rock_way() == idle + "the town has no crew", "no crew: '%s'" % c.rock_way())
	c.cit_host.held[int(q.id)] = 0
	t.check(c.rock_way() == idle + "you set it to 0", "by hand: '%s'" % c.rock_way())
	c.cit_host.held.erase(int(q.id))
	var cp = CP.new()
	var crew: Array = cp._crew(s, 2)
	t.check(crew.size() == 2, "two crew")
	var mill := 0
	for i in 8:                                    # the town had crew of its own: all of them to work
		if Array(c.cit.crew_ids()).any(func(aid): return c.cit_host._free_crew(c.agent(int(aid)))):
			mill = cp._build(s, "woodcutter")
			c.set_workers(mill, Levels.crew_max(c.building(mill)))
	t.check(mill > 0 and not Array(c.cit.crew_ids()).any(func(aid): return c.cit_host._free_crew(c.agent(int(aid)))), "nobody on the crew is free")
	t.check(int(q.workers) == 0, "and nobody at the outpost's quarry")
	t.check(c.rock_way().begins_with(idle + "all crew are busy"), "all at work: '%s'" % c.rock_way())
	t.check(c.rock_way().length() <= 75, "fits: %d" % c.rock_way().length())
	c.set_workers(mill, 0)
	c.set_workers(int(q.id), 1)
	t.check(int(q.workers) == 1 and not c.rock_way().begins_with(idle), "gone with a worker: '%s'" % c.rock_way())

# --- B2: a direction to explore in ---

func _dir_said(t, s, r: int, n: Dictionary, what: String, kind: String) -> void:
	var c = s.colony
	var ex = c._explore()
	t.check(n.has("ex") and n.has("ey"), "the edge is kept: %s" % [n])
	var at := Vector2i(int(n.get("ex", 0)), int(n.get("ey", 0)))
	t.check(at.y >= 0 and not ex.is_explored(at.x, at.y), "nobody has seen the land at %s" % at)
	t.check([Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4)].any(func(o): return ex.is_explored(at.x + o.x, at.y + o.y)), "and it begins there")
	var want := "explore %s to find %s, then build an outpost and a %s there" % [RaidWords.way([at.x, at.y], [c.home.x, c.home.y]), what, kind]
	t.check(c.way_out(r) == want, "'%s', wanted '%s'" % [c.way_out(r), want])
	t.check(c.way_out(r).length() <= 75, "fits: %d" % c.way_out(r).length())
	var s2 = CW._loaded(s)
	t.check(s2.state_hash() == s.state_hash() and s2.colony.way_out(r) == c.way_out(r), "the same after loading: '%s'" % s2.colony.way_out(r))

func test_b2_explore_names_a_direction_for_coal(t) -> void:
	var w := CW._town(t, 500)
	CW._day(t, w.s)
	_dir_said(t, w.s, R.COAL, CW._note(w.c), "coal", "mine")

func test_b2_explore_names_a_direction_for_rock(t) -> void:
	var d := SD._dry_town(t, 0)
	SD._steps(d.s, SD.HOUR + SD.LOOK)
	SD._next_day(d.s)
	_dir_said(t, d.s, R.STONE, d.c.rock, "rock", "quarry")

## The land the look waits for a way to is seen meanwhile: it goes on to land nobody has seen.
func test_e_land_seen_during_the_look_is_not_named(t) -> void:
	var w := CW._town(t, 500)
	var s = w.s
	var c = w.c
	s.tick = (s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	var l := []
	for i in 9000:
		s.step()
		l = CW._note(c).get("look", [])
		if not l.is_empty() and int(l[0]) == c.WAY_EDGE and int(l[3]) > 2:
			break
	t.check(not l.is_empty() and int(l[0]) == c.WAY_EDGE and int(l[3]) > 2, "it waits for a way: %s" % [l])
	if l.is_empty():
		return
	var p: Vector2i = c._edge_at(int(l[2]))
	c._explore().reveal_disc(s.world, p.x, p.y, 12)
	CW._end(t, s)
	_dir_said(t, s, R.COAL, CW._note(c), "coal", "mine")

# --- B3: no place on land nobody has seen ---

static func _seen(c, dep: Dictionary) -> bool:
	return dep.tiles.any(func(q): return c._explore().is_explored(q.x, q.y))

func test_b3_coal_nobody_has_seen_is_not_named(t) -> void:
	var w := CW._town(t, 300, 250, 1, Defs.Deposit.COAL, false)
	var s = w.s
	var c = w.c
	t.check(not _seen(c, w.free), "the second deposit lies on land nobody has seen")
	CW._day(t, s)
	t.check(not CW._note(c).has("dep"), "no place is kept: %s" % [CW._note(c)])
	t.check(c.way_out(R.COAL) == "explore to find coal near home", "'%s'" % c.way_out(R.COAL))
	t.check(CW._count(s, "Build a mine on the coal") == 0, "nor told: %s" % CW._said(s))
	var s2 = CW._loaded(s)
	t.check(s2.state_hash() == s.state_hash() and s2.colony.way_out(R.COAL) == c.way_out(R.COAL), "the same after loading")
	CW._show(s, Defs.COLONY_RADIUS + 14)
	t.check(_seen(c, w.free), "now he has seen it")
	CW._day(t, s)
	t.check(int(CW._note(c).get("dep", -1)) == int(w.free.id) and c.way_out(R.COAL).begins_with("build a mine on the coal "), "and it is told: '%s'" % c.way_out(R.COAL))

## One corner of coal farther out seen, and a mountain there: a mine could stand on the rest of it, which nobody has seen.
func test_d_a_place_for_a_mine_in_the_dark_is_not_named(t) -> void:
	var w := CW._town(t, 500)
	var c = w.c
	var ex = c._explore()
	var found := false
	for d in CW._coal(c, c.OUT_R):
		if Defs.tile_dist(Vector2i(int(d.cx), int(d.cy)), c.home) <= Defs.COLONY_RADIUS + 20 or _seen(c, d):
			continue
		var q: Vector2i = d.tiles[0] / 4 * 4
		SD._fill(w.s, q.x, q.y, q.x + 3, q.y + 3, Defs.Terrain.MOUNTAIN)
		ex.reveal_disc(w.s.world, q.x + 1, q.y + 1, 1)
		var was: Dictionary = ex.masks.duplicate()
		ex.reveal_disc(w.s.world, int(d.cx), int(d.cy), 12)
		c._reach_memo.clear()
		found = c._way_spot(R.COAL, d, ex).x >= 0
		ex.masks = was
		if found:
			t.check(_seen(c, d), "a corner of it is seen")
			t.check(c._way_spot(R.COAL, d, ex).x < 0, "no place in the dark: %s" % c._way_spot(R.COAL, d, ex))
			break
	t.check(found, "there is such coal")
	CW._day(t, w.s)
	t.check(int(CW._note(c).get("out", -1)) == 0 and c.way_out(R.COAL) == CW._go(c), "'%s' %s" % [c.way_out(R.COAL), CW._note(c)])

func test_b3_the_card_names_only_coal_he_has_seen(t) -> void:
	var w := CW._town(t, 0, 5000, 1, Defs.Deposit.COAL, false)                    # the mine is empty, the coal nobody has seen is plenty: no note at all
	var c = w.c
	t.check(not _seen(c, w.free), "the second deposit lies on land nobody has seen")
	t.check(c.way_card(R.COAL) == "Explore to find coal near home.", "'%s'" % c.way_card(R.COAL))
	CW._show(w.s, Defs.COLONY_RADIUS + 14)
	t.check(c.way_card(R.COAL) == "Build a mine at the coal near home.", "seen: '%s'" % c.way_card(R.COAL))

# --- B4: no stone while there is rock near home: the screen does say what to do (green before the repairs) ---

func test_b4_no_stone_with_rock_near_home_is_told(t) -> void:
	var w := _crew_town(t, 3, 1)
	TW._set_town(w.c, R.STONE, 0)
	TW._set_town(w.c, R.LOGS, 100)
	t.check(SH.short_good(w.c) == R.STONE, "stone is the good to speak of: %d" % SH.short_good(w.c))
	t.check(SH.short_text(w.c, R.STONE) == "No stone. 1 site waits for it. Put workers in the quarry.", "'%s'" % SH.short_text(w.c, R.STONE))

func test_b5_no_second_quarry_while_the_first_has_room(t) -> void:
	var w := _crew_town(t, 3, 1)
	TW._set_town(w.c, R.STONE, 0)
	TW._set_town(w.c, R.LOGS, 100)
	var b = w.c.building(w.quarry)
	b.workers = 1
	t.check(SH.short_text(w.c, R.STONE).ends_with("Put more workers in the quarry."), "one at work, posts open: '%s'" % SH.short_text(w.c, R.STONE))
	b.workers = Levels.crew_max(b)
	t.check(b.workers > 1 and SH.short_text(w.c, R.STONE).contains("Your quarry is too slow: build another one"), "every post taken: '%s'" % SH.short_text(w.c, R.STONE))
