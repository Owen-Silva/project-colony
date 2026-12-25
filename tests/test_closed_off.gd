extends RefCounted
## Lane closed-off: a finished building whose last way in is built shut (a power pole on the last free tile round it).
## What its card, the status word, the helper's list and the messages say while nobody can get in, and after it is open again.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CH = preload("res://ui/colony_hud.gd")
const SH = preload("res://ui/survival_hud.gd")
const Snap = preload("res://ui/helper/world_snapshot.gd")
const TCW = preload("res://tests/test_coal_way.gd")
const T := Defs.Terrain
const SHUT_TICKS := 7200      # four minutes: more than UNREACH_RETRY_TICKS several times over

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

static func _words(s, b: Dictionary) -> String:
	return "status '%s' | card '%s' | helper '%s'" % [s.colony.building_status(b), CH.alert_line(s, b).replace("\n", " / "),
		Snap._problems(s.colony, b, true)]

## Runs n ticks and says each change of the words, and each new message. [first tick with a red line, first without one].
static func _watch(s, b: Dictionary, n: int, tag: String) -> Array:
	var was := _words(s, b)
	print("  [%s] tick 0: %s" % [tag, was])
	var on := 0 if CH.alert_line(s, b) != "" else -1
	var off := 0 if on < 0 else -1
	var seen := {}
	for e in s.events:
		seen[String(e)] = true
	for i in n:
		s.step()
		for e in s.events:
			if not seen.has(String(e)):
				seen[String(e)] = true
				print("  [%s] tick %d message: %s" % [tag, i + 1, e])
		var now := _words(s, b)
		if now != was:
			was = now
			print("  [%s] tick %d: %s" % [tag, i + 1, now])
		if CH.alert_line(s, b) == "":
			off = i + 1 if off < 0 else off
		else:
			on = i + 1 if on < 0 else on
	return [on, off]

## b works for a while, is shut in by a pole, and is opened again.
static func _shut_and_open(t, s, b: Dictionary, workers: int, tag: String) -> void:
	var c = s.colony
	if workers > 0:
		s.enqueue(Commands.set_workers(s.tick, int(b.id), workers))
	var gap := _one_gap(t, c, b)
	if gap.x < 0:
		return
	for i in 1500:
		s.step()
	t.check(CH.alert_line(s, b) == "", "%s: open, no red line: '%s'" % [tag, CH.alert_line(s, b)])
	var pole := _put(t, c, "power_pole", gap)
	t.check(c._ring_goals(b).is_empty(), "%s: shut in" % tag)
	print("  [%s] shut with %d workers" % [tag, int(b.workers)])
	print("  [%s] shut: first red line at tick %d (-1 never)" % [tag, _watch(s, b, SHUT_TICKS, tag + " shut")[0]])
	if b.kind == "woodcutter":
		print("  [%s] advice for logs: %s" % [tag, SH._short_advice(c, Defs.Res.LOGS)])
	c._remove_building(pole)
	print("  [%s] open: first tick without red line %d (-1 never)" % [tag, _watch(s, b, SHUT_TICKS, tag + " open")[1]])

# --- What is said today ---

func test_closed_off_woodcutter(t) -> void:
	var s = _sim()
	_shut_and_open(t, s, _put(t, s.colony, "woodcutter", _bed(s)), 2, "woodcutter")

func test_closed_off_storage_in_use(t) -> void:
	var s = _sim()
	var q := _bed(s)
	var w := _put(t, s.colony, "woodcutter", q + Vector2i(2, 5))
	s.enqueue(Commands.set_workers(s.tick, int(w.id), 2))
	_shut_and_open(t, s, _put(t, s.colony, "storage", q), 0, "storage")

func test_closed_off_mine(t) -> void:
	var s = _sim()
	var c = s.colony
	c.tech.done["mining"] = true
	for d in TCW._coal(c, Defs.COLONY_RADIUS):
		if TCW._spot(c, d) != TCW.NONE:
			_shut_and_open(t, s, TCW._mine(t, c, d), 3, "mine")
			return
	t.check(false, "no coal near home a mine can stand on")

func test_closed_off_shelter(t) -> void:
	var s = _sim()
	_shut_and_open(t, s, _put(t, s.colony, "shelter", _bed(s)), 0, "shelter")
