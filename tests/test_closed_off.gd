extends RefCounted
## Lane closed-off: a finished building whose last way in is built shut (a power pole on the last free tile round it).
## The card, the helper's list, the news and the shortage line say so in the same words, and stop when it is open again.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CH = preload("res://ui/colony_hud.gd")
const SH = preload("res://ui/survival_hud.gd")
const Snap = preload("res://ui/helper/world_snapshot.gd")
const TCW = preload("res://tests/test_coal_way.gd")
const TW = preload("res://tests/test_words_1222.gd")
const ShutIn = preload("res://sim/shut_in.gd")
const T := Defs.Terrain
const LINE := "Nobody can get in: buildings stand all round it.\nTake one of them away to open a way."
const ONE_LINE := "Nobody can get in: buildings stand all round it. Take one of them away to open a way"
const NEWS := "The woodcutter is shut in by buildings: take one away."
const SHUT_TICKS := 2400      # 80 s; the old line stayed 55 s after the way was open

# --- Helpers ---

static func _sim():
	var s = Sim.new()
	s.new_game(424242)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	s.step()
	s.colony.add_colonists(4)
	return s

## Grass round a spot east of the crate, with a stand of trees 6 to 8 tiles east of it.
static func _bed(s) -> Vector2i:
	var q := Vector2i(s.colony.home.x + 9, s.colony.home.y - 1)
	for y in range(q.y - 12, q.y + 14):
		for x in range(q.x - 7, q.x + 14):
			if not s.world.blocked.has(Defs.tkey(x, y)):
				s.world.set_tile(x, y, T.FOREST if x >= q.x + 6 and x <= q.x + 8 and absi(y - q.y) <= 4 else T.GRASS)
	return q

static func _put(t, c, kind: String, p: Vector2i) -> Dictionary:
	var id: int = c.place_checked(kind, p.x, p.y)
	t.check(id > 0, "%s stands at %s" % [kind, p])
	c.debug_complete(id)
	return c.building(id)

static func _ring(b: Dictionary) -> Array:
	var out: Array = []
	for y in range(int(b.y) - 1, int(b.y) + int(b.h) + 1):
		for x in range(int(b.x) - 1, int(b.x) + int(b.w) + 1):
			if x < int(b.x) or x >= int(b.x) + int(b.w) or y < int(b.y) or y >= int(b.y) + int(b.h):
				out.append(Vector2i(posmod(x, Defs.WORLD_W), y))
	return out

## Everything round b is walled but one tile that still joins it to the crate. That tile.
static func _one_gap(t, c, b: Dictionary) -> Vector2i:
	for g: Vector2i in _ring(b):
		if not c.world.passable(g.x, g.y):
			continue
		var put: Array = []
		for q: Vector2i in _ring(b):
			if q != g and c.world.passable(q.x, q.y):
				c.wall_block(q.x, q.y, true)
				put.append(q)
		if c._ring_goals(b).size() == 1 and not c._cut_off(int(b.x), int(b.y), Vector2i(int(b.w), int(b.h))):
			return g
		for q: Vector2i in put:
			c.wall_block(q.x, q.y, false)
	t.check(false, "%s: no tile round it leads to the crate" % b.kind)
	return Vector2i(-1, -1)

## n ticks, the words read each second: each time the red line is `want` (and the helper has it too, or no way word).
## The new messages.
static func _hold(t, s, b: Dictionary, n: int, want: String, tag: String) -> Array:
	var c = s.colony
	var said: Array = []
	var seen := {}
	for e in s.events:
		seen[String(e)] = true
	var wrong := 0
	for i in n + 1:
		if i > 0:
			s.step()
		for e in s.events:
			if not seen.has(String(e)):
				seen[String(e)] = true
				said.append(String(e))
		if i % 30 != 0:
			continue
		var card := CH.alert_line(s, b)
		var helper := Snap._problems(c, b, true)
		var ok: bool = card == want and helper.contains(ONE_LINE) == (want == LINE) and not helper.contains("unreachable")
		if not ok:
			wrong += 1
			if wrong <= 3:
				t.check(false, "%s, tick %d: card '%s' helper '%s'" % [tag, i, card.replace("\n", " / "), helper])
	t.check(wrong == 0, "%s: wrong words %d times" % [tag, wrong])
	return said

## b works for a while, is shut in by a pole, and is opened again. [the messages while shut, those after].
static func _shut_and_open(t, s, b: Dictionary, workers: int, tag: String) -> Array:
	var c = s.colony
	if workers > 0:
		s.enqueue(Commands.set_workers(s.tick, int(b.id), workers))
	var gap := _one_gap(t, c, b)
	if gap.x < 0:
		return [[], []]
	for i in 1500:
		s.step()
	t.check(not ShutIn.shut_in(c, b), "%s: one free side is not shut in" % tag)
	_hold(t, s, b, 0, "", tag + " open")
	var pole := _put(t, c, "power_pole", gap)
	t.check(c._ring_goals(b).is_empty() and ShutIn.shut_in(c, b), "%s: shut in" % tag)
	var shut := _hold(t, s, b, SHUT_TICKS, LINE, tag + " shut")
	if b.kind == "woodcutter":
		t.check(int(b.get("dry", 0)) == 2, "woodcutter: the town knows its trees can't be reached (%d)" % int(b.get("dry", 0)))
		t.check(SH._short_advice(c, Defs.Res.LOGS) == NEWS, "advice for logs: '%s'" % SH._short_advice(c, Defs.Res.LOGS))
	var mark := int(b.get("unreach", 0))
	c._remove_building(pole)
	print("  [%s] mark %d when opened" % [tag, mark])
	if tag == "storage":
		t.check(mark != 0 and c.building_status(b) == "unreachable", "storage: the town's own mark is still up, the card must not follow it")
	var after := _hold(t, s, b, SHUT_TICKS, "", tag + " open again")
	if b.kind == "woodcutter":
		t.check(not SH._short_advice(c, Defs.Res.LOGS).contains("shut in"), "open again, advice: '%s'" % SH._short_advice(c, Defs.Res.LOGS))
		print("  [%s] workers %d dry %d advice '%s'" % [tag, int(b.workers), int(b.get("dry", 0)), SH._short_advice(c, Defs.Res.LOGS)])
	print("  [%s] said shut %s, open %s" % [tag, shut, after])
	return [shut, after]

# --- The four that were measured ---

func test_woodcutter(t) -> void:
	var s = _sim()
	var said := _shut_and_open(t, s, _put(t, s.colony, "woodcutter", _bed(s)), 2, "woodcutter")
	t.check(said[0].count(NEWS) == 1 and not said[0].any(func(e): return e.contains("can't reach any more")), "news %s" % [said[0]])

func test_storage_in_use(t) -> void:
	var s = _sim()
	var q := _bed(s)
	var w := _put(t, s.colony, "woodcutter", q + Vector2i(2, 5))
	s.enqueue(Commands.set_workers(s.tick, int(w.id), 2))
	_shut_and_open(t, s, _put(t, s.colony, "storage", q), 0, "storage")

func test_mine(t) -> void:
	var s = _sim()
	var c = s.colony
	c.tech.done["mining"] = true
	for d in TCW._coal(c, Defs.COLONY_RADIUS):
		if TCW._spot(c, d) != TCW.NONE:
			_shut_and_open(t, s, TCW._mine(t, c, d), 3, "mine")
			return
	t.check(false, "no coal near home a mine can stand on")

func test_shelter(t) -> void:
	var s = _sim()
	_shut_and_open(t, s, _put(t, s.colony, "shelter", _bed(s)), 0, "shelter")

# --- What is not "shut in" ---

## Each free side by itself is a way in.
func test_one_free_side(t) -> void:
	var s = _sim()
	var c = s.colony
	var b := _put(t, c, "storage", _bed(s))
	var ring := _ring(b)
	for g: Vector2i in ring:
		c.wall_block(g.x, g.y, true)
	t.check(ShutIn.shut_in(c, b), "all sides built on")
	for g: Vector2i in ring:
		var side: bool = (g.x >= int(b.x) and g.x < int(b.x) + int(b.w)) or (g.y >= int(b.y) and g.y < int(b.y) + int(b.h))
		if not side:
			continue                         # a corner: no step from there into a building between two others
		c.wall_block(g.x, g.y, false)
		t.check(ShutIn.look(c, b) == ShutIn.OPEN and CH.alert_line(s, b) == "", "free at %s: %d" % [g, ShutIn.look(c, b)])
		c.wall_block(g.x, g.y, true)

## A free yard with a fence round it: shut in; with a gate in the fence: not.
func test_a_yard(t) -> void:
	var s = _sim()
	var c = s.colony
	var b := _put(t, c, "storage", _bed(s))
	var yard := {"x": int(b.x) - 1, "y": int(b.y) - 1, "w": int(b.w) + 2, "h": int(b.h) + 2}
	var fence := _ring(yard)
	for g: Vector2i in fence:
		c.wall_block(g.x, g.y, true)
	t.check(ShutIn.shut_in(c, b), "a closed yard")
	c.wall_block(fence[2].x, fence[2].y, false)
	t.check(ShutIn.look(c, b) == ShutIn.OPEN, "a gate: %d" % ShutIn.look(c, b))

## Water round it, also with a pole on the one dry tile: the words about a path or a bridge stay.
func test_water_keeps_its_words(t) -> void:
	var s = _sim()
	var c = s.colony
	var b := _put(t, c, "storage", _bed(s))
	var ring := _ring(b)
	for g: Vector2i in ring:
		s.world.set_tile(g.x, g.y, T.WATER)
	b["unreach"] = s.tick + 100
	var old := "Workers can't reach this building\n" + CH.UNREACH_STEP
	t.check(CH.alert_line(s, b) == old, "water: '%s'" % CH.alert_line(s, b))
	t.check(Snap._problems(c, b, true).contains("unreachable"), "helper: '%s'" % Snap._problems(c, b, true))
	for g: Vector2i in _ring({"x": int(b.x) - 1, "y": int(b.y) - 1, "w": int(b.w) + 2, "h": int(b.h) + 2}):
		s.world.set_tile(g.x, g.y, T.WATER)
	s.world.set_tile(ring[2].x, ring[2].y, T.GRASS)
	t.check(CH.alert_line(s, b) == old, "one dry tile: '%s'" % CH.alert_line(s, b))
	_put(t, c, "power_pole", ring[2])
	t.check(CH.alert_line(s, b) == old, "a pole on it: '%s'" % CH.alert_line(s, b))

## A way in, but water round the only trees: the old words stay, also with the town's mark up.
func test_trees_out_of_reach(t) -> void:
	var s = _sim()
	var c = s.colony
	var q := _bed(s)
	var b := _put(t, c, "woodcutter", q)
	var r := int(Defs.bdef("woodcutter").radius) + 3
	var stand := Rect2i(q.x + 6, q.y - 4, 3, 9)
	for y in range(q.y - r, q.y + r + 1):
		for x in range(q.x - r, q.x + r + 1):
			if stand.has_point(Vector2i(x, y)):
				continue
			if stand.grow(1).has_point(Vector2i(x, y)):
				s.world.set_tile(x, y, T.WATER)
			elif s.world.tile(x, y) in [T.FOREST, T.STUMP]:
				s.world.set_tile(x, y, T.GRASS)
	t.check(c.gather_tiles("woodcutter", b.x, b.y) == 0 and c.gather_count("woodcutter", b.x, b.y, false) > 0, "trees, none to walk to")
	for mark in [0, s.tick + 100]:
		b["unreach"] = mark
		t.check(ShutIn.look(c, b) == ShutIn.OPEN and CH.alert_line(s, b) == "Workers can't reach anything to gather", "mark %d: '%s'" % [
			mark, CH.alert_line(s, b)])

# --- The game does not notice the asking ---

func test_the_game_is_the_same(t) -> void:
	var sims: Array = []
	for k in 2:
		var s = _sim()
		var c = s.colony
		var q := _bed(s)
		var w := _put(t, c, "woodcutter", q + Vector2i(2, 5))
		s.enqueue(Commands.set_workers(s.tick, int(w.id), 2))
		var b := _put(t, c, "storage", q)
		sims.append([s, b, _one_gap(t, c, b), {}])
	var asked := 0
	var differ := -1
	for i in Defs.DAY_TICKS:
		for k in 2:
			var e: Array = sims[k]
			if i == 1500:
				e[3] = _put(t, e[0].colony, "power_pole", e[2])
			elif i == 9000:
				e[0].colony._remove_building(e[3])
			e[0].step()
		if i % 30 == 0:
			var c = sims[0][0].colony
			var had := [c._reach_memo.hash(), c.world.gen_count]
			for b in c.buildings:
				ShutIn.look(c, b)
				asked += 1
			t.check(had == [c._reach_memo.hash(), c.world.gen_count], "tick %d: the asking left something behind" % i)
			for b in c.buildings:
				ShutIn.status(c, b)
		if differ < 0 and i % 300 == 299 and sims[0][0].state_hash() != sims[1][0].state_hash():
			differ = i
	t.check(asked > 1000 and differ < 0, "a day, asked %d times: hashes differ at tick %d" % [asked, differ])

# --- The card, in real time ---

## The open card, refreshed 4 times a second as the game does: the line comes and goes within a second, and is not asked
## at every refresh.
func scene_test_card_follows_within_a_second(t) -> void:
	var m = t._new_main()
	var s = m.sim
	var c = s.colony
	var b := _put(t, c, "storage", _bed(s))
	var gap := _one_gap(t, c, b)
	m.hud_colony.show_building(s, int(b.id))
	var al = m.hud_colony.panel.find_child("WhyLine", true, false)
	t.check(al != null and not al.visible, "open: no red line")
	var pole := {}
	for want in [true, false]:
		if want:
			pole = _put(t, c, "power_pole", gap)
		else:
			c._remove_building(pole)
		m.hud_colony.show_building(s, int(b.id))
		t.check(al.visible != want, "asked again at once: every refresh would pay for it")
		var n := 0
		while al.visible != want and n < 12:
			OS.delay_msec(250)
			m.hud_colony.show_building(s, int(b.id))
			n += 1
		t.check(n <= 4 and al.visible == want and (not want or al.text == LINE), "shut %s: after %d refreshes of 250 ms: %s '%s'" % [
			want, n, al.visible, al.text])
	pole = _put(t, c, "power_pole", gap)
	m.hud_colony.show_building(s, int(c.buildings[0].id))
	m.hud_colony.show_building(s, int(b.id))
	t.check(al.visible and al.text == LINE, "opened anew: said at once")
	m.queue_free()

static func _told(s, b: Dictionary) -> String:
	return Snap.new().build_ctx({"sim": s, "me": 0, "selected_id": int(b.id)})

## The line stands with the other reasons the building stands still, first and once. A quarry shut in does not ask for
## a second quarry: its crew cannot get to the rock because nobody gets out.
func scene_test_card_says_it_with_the_other_reasons(t) -> void:
	var m = t._new_main()
	var s = m.sim
	var c = s.colony
	c.tech.unlock_all()
	var q := _bed(s)
	for y in range(q.y - 4, q.y + 5):
		for x in range(q.x + 6, q.x + 9):
			if c.world.tile(x, y) == T.FOREST:
				s.world.set_tile(x, y, T.ROCK)
	var why = m.hud_colony.panel.find_child("WhyLine", true, false)
	var red = m.hud_colony.panel.find_child("UnreachableLine", true, false)
	var b := _put(t, c, "quarry", q + Vector2i(2, 5))
	b["dry"] = 2                                     # as the town marks it when its crew finds no way to the rock
	b.workers = 0
	b.target = 5                                     # and the town has stone enough: the card would else say "paused"
	TW._set_town(c, Defs.Res.STONE, 90)
	m.hud_colony.show_building(s, int(b.id))
	t.check(why.text == CH.ROCK_FAR, "a way in: its own reason: '%s'" % why.text)
	t.check(_told(s, b).contains(CH.ROCK_FAR), "the helper has it too")
	_put(t, c, "power_pole", _one_gap(t, c, b))
	t.check(CH.building_parts(s, b)[0] == [CH.ROCK_FAR], "shut in, its own reason alone: %s" % [CH.building_parts(s, b)[0]])
	m.deselect()
	m.hud_colony.show_building(s, int(b.id))
	t.check(why.visible and why.text == LINE, "shut in: '%s'" % why.text)
	t.check(not red.visible, "said once: '%s'" % red.text)
	var told := _told(s, b)
	t.check(told.contains(ONE_LINE) and not told.contains(CH.ROCK_FAR), "the helper says the same")
	b["fire"] = 1
	m.hud_colony.show_building(s, int(b.id))
	t.check(why.text.begins_with(LINE + "\n") and why.text.count("Nobody") == 1, "with a fire: '%s'" % why.text)
	m.queue_free()
