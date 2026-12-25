extends RefCounted
## Lane coal-way: a town whose coal near home runs out. One warning with one next step that is true in this world (a mine on
## the other deposit at home, a mine at the outpost, an outpost at the coal seen farther out, or explore), the words of a
## used-up mine and of a generator without fuel, and a town with coal enough that keeps no trace of any of it.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Industry = preload("res://sim/industry.gd")
const CH = preload("res://ui/colony_hud.gd")
const TW = preload("res://tests/test_words_1222.gd")
const TO = preload("res://tests/test_outposts.gd")
const RaidWords = preload("res://sim/army/raid_words.gd")
const R := Defs.Res
const NONE := Vector2i(-1, -1)

const LOW := "Coal near home is running low: about "
const END := "A deposit of coal is used up: the mine has nothing left to dig. Hold left click on it to remove it (refund)."
const OLD_END := "A deposit is used up: the mine has nothing left to dig. Hold left click on it to remove it (refund), then build on another deposit."

# --- Helpers ---

## "Explore" for good r as the game must say it: in the direction of the unseen land its note keeps (none kept = words nobody says).
static func _go(c, r := R.COAL) -> String:
	var n: Dictionary = c._way_note(r)
	var way: String = RaidWords.way([int(n.ex), int(n.ey)], [c.home.x, c.home.y]) if n.has("ex") else "nowhere"
	return "explore %s to find %s, then build an outpost and a %s there" % [way, c.WAYS[r].what, c.WAYS[r].kind]

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

static func _count(s, what: String) -> int:
	return s.events.filter(func(e): return String(e).contains(what)).size()

static func _said(s) -> String:
	return " | ".join(s.events.filter(func(e): return String(e).contains("coal") or String(e).contains("Coal") or String(e).contains("deposit")))

static func _loaded(s):
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	return s2

static func _coal(c, r: int, dep := Defs.Deposit.COAL) -> Array:
	return c.world.deposits_in_rect(c.home.x - r, c.home.y - r, 2 * r + 1, 2 * r + 1).filter(
		func(d): return int(d.kind) == dep and c.deposit_left(int(d.id)) > 0)

## The test's own look: where a mine can be built on deposit d, by the question the build menu asks.
static func _spot(c, d: Dictionary) -> Vector2i:
	for q: Vector2i in d.tiles:
		for oy in [0, -1]:
			for ox in [0, -1]:
				var p := Vector2i(posmod(q.x + ox, Defs.WORLD_W), q.y + oy)
				if c.placement_error("mine", p.x, p.y) == "" and Industry.mine_deposit(c, p.x, p.y, Vector2i(2, 2), 1 << int(d.kind)) == int(d.id):
					return p
	return NONE

static func _leave(c, d: Dictionary, n: int) -> void:
	c.mined[int(d.id)] = int(d.amount) - n

static func _mine(t, c, d: Dictionary) -> Dictionary:
	var p := _spot(c, d)
	var id: int = c.place("mine", p.x, p.y)
	t.check(id > 0, "a mine stands at %s" % p)
	c.debug_complete(id)
	var b: Dictionary = c.building(id)
	t.check(int(b.get("dep", -1)) == int(d.id), "on deposit %d: %s" % [int(d.id), b.get("dep")])
	return b

## A town that may build mines, with `left` coal (or ore) under its one mine and `free` in a second deposit (-1: none),
## which the town has seen (way-words: one on land nobody has seen is never named) unless `seen` is false.
static func _town(t, left: int, free := -1, seed_n := 1, dep := Defs.Deposit.COAL, seen := true) -> Dictionary:
	var s = Sim.new()
	s.new_game(seed_n)
	var c = s.colony
	c.tech.done["mining"] = true
	var rows: Array = _coal(c, Defs.COLONY_RADIUS, dep).filter(func(d): return _spot(c, d) != NONE)
	t.check(rows.size() >= (1 if free < 0 else 2), "seed %d: deposits a mine can stand on: %d" % [seed_n, rows.size()])
	var b := _mine(t, c, rows[0])
	for d in rows:
		_leave(c, d, 0)
	_leave(c, rows[0], left)
	if free >= 0:
		_leave(c, rows[1], free)
		if seen:
			s.player(0).explore.reveal_disc(s.world, int(rows[1].cx), int(rows[1].cy), 10)
	return {"s": s, "c": c, "b": b, "d": rows[0], "free": rows[1] if free >= 0 else {}, "rows": rows}

static func _note(c) -> Dictionary:
	return c.ways.get("coal", {})

## The next day's look, to its end.
static func _day(t, s) -> int:
	s.tick = (s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	_steps(s, 370)
	return _end(t, s)

static func _end(t, s) -> int:
	var n := 0
	while n < 9000 and s.players.any(func(p): return p.colony.ways.values().any(func(w): return w.has("look"))):
		s.step()
		n += 1
	t.check(n < 9000, "every look ends: %s" % [s.colony.ways])
	return n

static func _dir(c, x: int, y: int) -> String:
	return "%d tiles %s" % [Defs.tile_dist(Vector2i(x, y), c.home), RaidWords.way([x, y], [c.home.x, c.home.y])]

static func _cap(w: String) -> String:
	return w[0].to_upper() + w.substr(1)

static func _show(s, r: int) -> void:
	s.player(0).explore.reveal_disc(s.world, s.colony.home.x, s.colony.home.y, r)

## An outpost whose land holds deposit d, finished.
static func _outpost(t, s, d: Dictionary) -> Dictionary:
	var c = s.colony
	c.tech.done["logistics"] = true
	TW._set_town(c, R.LOGS, 300)
	TW._set_town(c, R.STONE, 100)
	for off: Vector2i in c._rings(18):
		var p := Vector2i(posmod(int(d.cx) + off.x * 2, Defs.WORLD_W), int(d.cy) + off.y * 2)
		if s.placement_error("outpost", p.x, p.y) == "":
			var id: int = c.place("outpost", p.x, p.y)
			t.check(id > 0, "an outpost stands at %s" % p)
			c.debug_complete(id)
			return c.building(id)
	t.check(false, "no place for an outpost near %s" % [d.id])
	return {}

# --- A: the warning and its one next step ---

func test_warned_once_with_the_other_deposit_at_home(t) -> void:
	var w := _town(t, 300, 250)
	var s = w.s
	var c = w.c
	_day(t, s)
	var n := _note(c)
	t.check(int(n.get("dep", -1)) == int(w.free.id) and int(n.get("op", -1)) == 0, "the free deposit is known: %s" % [n])
	t.check(c.placement_error("mine", int(n.get("x", 0)), int(n.get("y", 0))) == "", "and a mine can be built there")
	var way := "build a mine on the coal %s" % _dir(c, int(n.get("x", 0)), int(n.get("y", 0)))
	t.check(c.way_out(R.COAL) == way, "'%s', wanted '%s'" % [c.way_out(R.COAL), way])
	t.check(_count(s, LOW + "550 left. " + _cap(way) + ".") == 1, "said: %s" % _said(s))
	_day(t, s)
	_day(t, s)
	t.check(_count(s, LOW) == 1, "once: %s" % _said(s))
	_mine(t, c, w.free)
	t.check(c.way_out(R.COAL) == "", "not to be built twice: '%s'" % c.way_out(R.COAL))
	_steps(s, 800)
	_end(t, s)
	t.check(c.way_out(R.COAL) == _go(c), "the next step is another one within an hour: '%s' %s" % [c.way_out(R.COAL), _note(c)])
	t.check(_count(s, LOW) == 1, "still once: %s" % _said(s))

func test_warned_below_600(t) -> void:
	for left in [600, 599]:
		var w := _town(t, left)
		_day(t, w.s)
		t.check(_count(w.s, LOW + "599 left") == int(left == 599) and _count(w.s, LOW) == int(left == 599), "%d left: %s" % [left, _said(w.s)])
		t.check(w.c.ways.is_empty() == (left == 600), "%d left, the note: %s" % [left, w.c.ways])

func test_town_with_coal_enough_keeps_no_trace(t) -> void:
	var s = Sim.new()
	s.new_game(1)
	s.colony.tech.done["mining"] = true
	_day(t, s)
	t.check(s.colony.ways.is_empty() and not s.colony.canonical_keys().has("ways") and not s.colony.to_dict().has("ways"), "%s" % [s.colony.ways])
	t.check(_count(s, "coal") + _count(s, "Coal") == 0, "nothing said: %s" % _said(s))

func test_warning_goes_when_there_is_coal_again(t) -> void:
	var w := _town(t, 300)
	_day(t, w.s)
	t.check(int(_note(w.c).get("low", 0)) == 1, "low: %s" % [w.c.ways])
	_leave(w.c, w.d, 900)
	_day(t, w.s)
	t.check(w.c.ways.is_empty(), "no note: %s" % [w.c.ways])

func test_explore_then_the_coal_seen_then_the_outposts_mine(t) -> void:
	var w := _town(t, 500)
	var s = w.s
	var c = w.c
	_day(t, s)
	t.check(int(_note(c).get("out", -1)) == 0 and c.way_out(R.COAL) == _go(c), "nothing seen: '%s' %s" % [c.way_out(R.COAL), _note(c)])
	t.check(_count(s, LOW + "500 left. " + _cap(_go(c)) + "." + c._op_lock()) == 1, "said: %s" % _said(s))
	t.check(c._op_lock().begins_with(" Research "), "and what an outpost needs first: '%s'" % c._op_lock())
	_show(s, c.OUT_R)
	var ticks := _day(t, s)
	var n := _note(c)
	var way := "build an outpost at the coal %s and a mine there" % _dir(c, int(n.get("ox", 0)), int(n.get("oy", 0)))
	t.check(int(n.get("out", -1)) == 1 and c.way_out(R.COAL) == way, "explored: '%s', wanted '%s' %s" % [c.way_out(R.COAL), way, n])
	t.check(_count(s, LOW) == 1, "said once: %s" % _said(s))
	var far: Array = _coal(c, c.OUT_R).filter(func(d): return int(d.cx) == int(n.get("ox", -1)) and int(d.cy) == int(n.get("oy", -1)))
	t.check(far.size() == 1, "there is a deposit of coal: %s" % [far.size()])
	if far.is_empty():
		return
	var dist := Defs.tile_dist(Vector2i(int(far[0].cx), int(far[0].cy)), c.home)
	t.check(dist > Defs.COLONY_RADIUS, "beyond home")
	print("COALWAY far seed=1 dist=%d ticks=%d" % [dist, ticks])
	_outpost(t, s, far[0])                           # the words are true: an outpost there takes the deposit in
	t.check(_spot(c, far[0]) != NONE, "a mine can be built on it then")
	_steps(s, 800)
	_end(t, s)
	t.check(c.way_out(R.COAL) == "build a mine at your outpost", "the outpost stands: '%s' %s" % [c.way_out(R.COAL), _note(c)])
	n = _note(c)
	t.check(c.placement_error("mine", int(n.get("x", 0)), int(n.get("y", 0))) == "", "at the place it knows")
	for d in _coal(c, c.OUT_R):                       # its other coal is gone: only this deposit counts
		if int(d.id) != int(far[0].id) and int(d.id) != int(w.d.id) and _spot(c, d) != NONE:
			_leave(c, d, 0)
	_mine(t, c, far[0])
	_steps(s, 800)
	_end(t, s)
	t.check(c.way_out(R.COAL).begins_with("your outpost's mine has no workers"), "nobody digs there: '%s'" % c.way_out(R.COAL))
	c.set_workers(int(c.buildings.back().id), 1)
	t.check(int(_note(c).get("ok", 0)) == 1 and c.way_out(R.COAL) == "", "the outpost's mine digs: nothing to add: '%s' %s" % [c.way_out(R.COAL), _note(c)])
	_leave(c, far[0], 0)
	_day(t, s)
	t.check(not _note(c).has("ok") and c.way_out(R.COAL) != "", "and that is used up too: '%s' %s" % [c.way_out(R.COAL), _note(c)])

## Ground seen beside the coal is not the coal: only a deposit the player has seen himself may be named.
func test_coal_beside_seen_ground_is_not_told(t) -> void:
	var w := _town(t, 500)
	var c = w.c
	var ex = w.s.player(0).explore
	var near := 0
	for d in _coal(c, c.OUT_R):
		var x: int = int(d.cx) / Defs.DEPOSIT_CELL * Defs.DEPOSIT_CELL
		var y: int = int(d.cy) / Defs.DEPOSIT_CELL * Defs.DEPOSIT_CELL
		for at: Vector2i in [Vector2i(x + 1, y + 1), Vector2i(x + 14, y + 1), Vector2i(x + 1, y + 14), Vector2i(x + 14, y + 14)]:
			if Defs.tile_dist(at, c.home) > Defs.COLONY_RADIUS + 20 and d.tiles.all(func(q): return Defs.tile_dist(q, at) > 7):
				ex.reveal_disc(w.s.world, at.x, at.y, 1)
				near += int(ex.seen_block(int(d.cx), int(d.cy)) and not d.tiles.any(func(q): return ex.is_explored(q.x, q.y)))
				break
	t.check(near >= 1, "deposits with only the ground beside them seen: %d" % near)
	_day(t, w.s)
	t.check(int(_note(c).get("out", -1)) == 0 and c.way_out(R.COAL) == _go(c), "'%s' %s" % [c.way_out(R.COAL), _note(c)])

func test_coal_nobody_gets_to_is_not_counted(t) -> void:
	var w := _town(t, 500, -1, 4)
	var c = w.c
	var lost: int = _coal(c, Defs.COLONY_RADIUS).filter(func(d): return int(d.id) != int(w.d.id) and Defs.tile_dist(Vector2i(int(d.cx), int(d.cy)), c.home) <= Defs.COLONY_RADIUS).size()
	t.check(lost >= 1, "coal at home that no mine can stand on: %d" % lost)
	_day(t, w.s)
	t.check(_count(w.s, LOW + "500 left. ") == 1, "%s" % _said(w.s))
	t.check(not _note(c).has("dep"), "and no mine is told for it: %s" % [_note(c)])

func test_no_warning_without_mines_or_in_a_sandbox(t) -> void:
	for how in ["not researched", "sandbox", "town"]:
		var w := _town(t, 300)
		w.c.deconstruct(int(w.b.id))
		if how == "not researched":
			w.c.tech.done.erase("mining")
		w.c.sandbox = how == "sandbox"
		_day(t, w.s)
		t.check(_count(w.s, LOW) == int(how == "town") and w.c.ways.is_empty() == (how != "town"), "%s: %s %s" % [how, _said(w.s), w.c.ways])

func test_no_outpost_is_told_when_none_may_be_built(t) -> void:
	var w := _town(t, 500)
	var c = w.c
	_show(w.s, c.OUT_R)
	var cap: int = Defs.OUTPOST_MAX + int(c.tech.era())
	for i in cap:
		c._add_building(c._new_building("outpost", posmod(c.home.x + 400 + 100 * i, Defs.WORLD_W), c.home.y))
	_day(t, w.s)
	t.check(c.way_out(R.COAL) == "your %d outposts are the most for now" % cap, "'%s'" % c.way_out(R.COAL))
	t.check(_count(w.s, "uild an outpost") == 0 and _count(w.s, LOW + "500 left. Your %d outposts" % cap) == 1, "%s" % _said(w.s))

func test_a_place_that_is_taken_is_not_told_for_long(t) -> void:
	var w := _town(t, 300, 250)
	var c = w.c
	_day(t, w.s)
	var n := _note(c).duplicate(true)
	c._add_building(c._new_building("power_pole", int(n.x), int(n.y)))
	t.check(c.placement_error("mine", int(n.x), int(n.y)) != "", "something stands there now")
	_steps(w.s, 800)
	_end(t, w.s)
	var m := _note(c)
	t.check(not m.has("dep") or c.placement_error("mine", int(m.x), int(m.y)) == "", "within an hour another: %s, was %s" % [m, n])

# --- 2: a deposit ends ---

func test_a_mine_digs_the_last_coal_of_its_deposit(t) -> void:
	var w := _town(t, 2, 900)
	var s = w.s
	var c = w.c
	c.set_workers(int(w.b.id), 2)
	var n := 0
	while n < 12000 and c.deposit_left(int(w.d.id)) > 0:
		s.step()
		n += 1
	t.check(c.deposit_left(int(w.d.id)) == 0, "dug out after %d ticks" % n)
	_end(t, s)
	t.check(_count(s, END + " Build a mine on the coal ") == 1, "the free deposit is the next step: %s" % _said(s))
	t.check(_count(s, "build on another deposit") == 0, "and not the old words: %s" % _said(s))
	t.check(c.ways.is_empty() and _count(s, LOW) == 0, "900 left: no warning and no note: %s" % [c.ways])

func test_the_last_deposit_at_home_ends(t) -> void:
	var w := _town(t, 0)
	w.c.deposit_ended(R.COAL)
	_end(t, w.s)
	t.check(_count(w.s, END + " " + _cap(_go(w.c)) + ".") == 1, "said with the way out: %s" % _said(w.s))
	t.check(_count(w.s, "build on another deposit") == 0 and _count(w.s, LOW) == 0 and _count(w.s, "There is no coal") == 0, "one line: %s" % _said(w.s))
	_day(t, w.s)
	t.check(w.s.events.filter(func(e): return String(e).contains(" to find coal, then build an outpost")).size() == 1, "said once: %s" % _said(w.s))

## (ore-way: iron ore has the town's words too now, tests/test_ore_way.gd; only a sandbox keeps the old ones.)
func test_a_sandbox_keeps_the_old_words(t) -> void:
	var w := _town(t, 900)
	w.c.sandbox = true
	w.c.deposit_ended(R.COAL)
	t.check(_count(w.s, OLD_END) == 1 and w.c.ways.is_empty(), "%s" % _said(w.s))

# --- 3: the panel ---

func test_words_of_a_generator_without_coal(t) -> void:
	var w := _town(t, 500)
	var c = w.c
	var g := TW._site(c, "coal_generator", 6)
	c.debug_complete(int(g.id))
	TW._set_town(c, R.COAL, 5)
	t.check(Industry.status(c, g) == "no fuel", "'%s'" % Industry.status(c, g))
	var card := func() -> Array: return CH.building_lines(w.s, g)
	var lines: Array = card.call()
	t.check(lines[0] == "Status: no fuel" and lines.any(func(l): return String(l).begins_with("Fuel ")), "coal in the store: why it stands still comes first: %s" % [lines])
	TW._set_town(c, R.COAL, 0)
	lines = card.call()
	t.check(lines[0] == "No coal in the store." and not "\n".join(lines).contains("Status:"), "why it stands still comes first, once: %s" % [lines])
	_day(t, w.s)
	TW._set_town(c, R.COAL, 0)
	lines = card.call()
	var way := "No coal in the store. " + _cap(_go(c)) + "."
	t.check(c._op_lock().begins_with(" Research ") and lines[0] == way + c._op_lock(), "with the way out and what it needs first: %s" % [lines])
	c.tech.done[String(Defs.bdef(c.Outp.KIND).tech)] = true
	lines = card.call()
	t.check(lines[0] == way, "researched: %s" % [lines])

func test_words_of_a_used_up_mine(t) -> void:
	var w := _town(t, 0, 250)
	var c = w.c
	t.check(CH.status_words(c, w.b, "deposit used up") == "deposit used up. Build a mine at the coal near home.", "not looked yet: '%s'" % CH.status_words(c, w.b, "deposit used up"))
	_day(t, w.s)
	var lines: Array = CH.s3_lines(w.s, w.b, Defs.bdef("mine"))
	t.check(lines[0] == "Status: deposit used up. " + _cap(c.way_out(R.COAL)) + "." and c.way_out(R.COAL).begins_with("build a mine on the coal "), "first, with the way: %s" % [lines])

# --- Saves, players, turns ---

func test_the_note_is_saved_and_compared(t) -> void:
	var w := _town(t, 300, 250)
	_day(t, w.s)
	var s2 = _loaded(w.s)
	t.check(s2.colony.ways == w.c.ways and not w.c.ways.is_empty(), "loaded %s, was %s" % [s2.colony.ways, w.c.ways])
	t.check(w.c.canonical_keys().has("ways") and w.c.canonical_part("ways") == JSON.stringify(w.c.to_dict().ways, "", true), "the players' games compare it: %s" % w.c.canonical_part("ways"))
	t.check(s2.state_hash() == w.s.state_hash(), "the same hash")
	_steps(w.s, 1500)
	_steps(s2, 1500)
	t.check(s2.state_hash() == w.s.state_hash() and s2.colony.way_out(R.COAL) == w.c.way_out(R.COAL), "and two hours later")
	w.c.ways.coal["low"] = 7
	t.check(s2.state_hash() != w.s.state_hash(), "the note is in the hash")

func test_saved_in_the_middle_of_a_look(t) -> void:
	for far in [false, true]:
		var w := _town(t, 0)
		var s = w.s
		if far:
			_show(s, w.c.OUT_R)
		w.c.deposit_ended(R.COAL)
		var n := 0
		while n < 9000 and not (_note(w.c).has("look") and int(_note(w.c).look[0]) == int(far) and int(_note(w.c).look[3 if far else 2]) > 0):
			s.step()
			n += 1
		t.check(n < 9000 and _count(s, "used up") == 0, "far %s: the line waits: %s" % [far, w.c.ways])
		var s2 = _loaded(s)
		t.check(s2.state_hash() == s.state_hash(), "far %s: the same hash after loading" % far)
		_steps(s, 1500)
		_steps(s2, 1500)
		t.check(not _note(w.c).has("look") and _count(s, END) == 1 and _count(s2, END) == 1, "far %s: said in both: %s | %s" % [far, _said(s), _said(s2)])
		t.check(s2.state_hash() == s.state_hash(), "far %s: and the same hash" % far)

## Two towns that look for coal and stone on the same ticks: one dear step a tick between them all. The second looks for
## coal only, so it waits through the first one's look for stone and for coal.
func test_two_towns_look_for_stone_and_coal_in_turns(t) -> void:
	var s = _town(t, 300, 250).s
	var h: Vector2i = s.colony.home
	t.check(s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y)) != null, "a second town")
	while s.tick % 30 != 0:
		s.step()
	var towns: Array = s.players.map(func(p): return p.colony)
	for c in towns:
		c.tech.done["mining"] = true
		c._way_start(R.COAL, {"say": 1})
	towns[0].rock = {"low": 1, "look": [towns[0].LOOK_PLACE, 0, 0, 0]}
	var both := 0
	var waited := 0
	var n := 0
	while n < 9000 and towns.any(func(c): return c.rock.has("look") or _note(c).has("look")):
		var was: Array = []
		for c in towns:
			var a: Array = c.rock.get("look", [])
			var b: Array = _note(c).get("look", [])
			was.append("" if a.is_empty() or (int(a[0]) >= c.LOOK_OUT and int(a[3]) > 1) else str(a))
			was.append("" if b.is_empty() or (int(b[0]) == c.WAY_OUT and int(b[2]) > 1) or (int(b[0]) == c.WAY_EDGE and int(b[3]) > 1) else str(b))
		s.step()
		n += 1
		var went := 0
		for j in 4:
			var c = towns[j / 2]
			went += int(was[j] != "" and was[j] != str((_note(c) if j % 2 == 1 else c.rock).get("look", [])))
		both += int(went > 1)
		waited += int(went == 1 and was[0] + was[1] != "" and was[2] + was[3] != "")
	t.check(n < 9000 and both == 0, "one dear step a tick: %d ticks with more, %d in all" % [both, n])
	t.check(waited >= 10, "they did look at the same time: %d ticks" % waited)
	t.check(_count(s, END) == 2, "both towns got their line: %s" % _said(s))
