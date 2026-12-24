extends RefCounted
## Lane rock-path: a quarry of the town's that counts rock its crew can't walk to (every walk to it failed). It is marked,
## says so once, keeps no crew, gets one new try a day (or when ground in its range opens), and works again when a way is
## found. A used-up quarry, other gatherers and a family's quarry stay as they were.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Commands = preload("res://sim/commands.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const Automation = preload("res://sim/automation.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Dry = preload("res://tests/test_stone_dry.gd")
const F2 = preload("res://tests/test_simfix2.gd")
const F4 = preload("res://tests/test_simfix4.gd")
const TW = preload("res://tests/test_words_1222.gd")
const CW = preload("res://tests/test_crew_wage.gd")
const ToastT = preload("res://tests/test_toast_screens.gd")
const T := Defs.Terrain
const R := Defs.Res

const HOUR := 750
const FAR := 3
const LINE := "Colonists can't get to the rest of the rock from here. Build a quarry closer to it."

# --- Helpers ---

static func _dry(b) -> int:
	return int(b.get("dry", 0))

## The rock tiles the quarry (or trees the woodcutter) counts now.
static func _spots(c, b) -> Array:
	var o: Vector2i = c.center(b)
	var r := int(c.def(b.kind).radius)
	var reach: PackedByteArray = c._gather_reach(b.kind, b.x, b.y)
	var out: Array = []
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var p := Vector2i(posmod(o.x + dx, Defs.WORLD_W), o.y + dy)
			if reach[(dy + r) * (2 * r + 1) + dx + r] == 1 and c.def(b.kind).gather.has(c.world.tile(p.x, p.y)):
				out.append(p)
	return out

## As if a walk to each of them had failed just now.
static func _fail_all(c, b) -> void:
	b.skip.clear()
	for p: Vector2i in _spots(c, b):
		b.skip.append([Defs.tkey(p.x, p.y), -c.world_mark()])

## A town whose only rock is 12 tiles on open ground round its one finished quarry.
static func _open_town(t, cit := false) -> Dictionary:
	var s = TW._town(cit)
	var p: Vector2i = F2.new()._spot(s, "quarry", s.colony.home)
	t.check(p.x != -1, "a spot for a quarry")
	var c = s.colony
	var id: int = c.place("quarry", p.x, p.y)
	c.debug_complete(id)
	Dry._clear(s, c.home, Dry.NEAR + 16)
	t.check(Dry._paint(s, p, 12) == 12, "rock round it")
	var b = c.building(id)
	t.check(_spots(c, b).size() >= 8, "it counts rock (%d)" % _spots(c, b).size())
	return {"s": s, "c": c, "q": id, "b": b}

## 24 hours after the quarry's last try, so the next hourly look makes the next one (the hours between are jumped over).
static func _day_later(s, b) -> void:
	s.tick = maxi(s.tick, (int(b.noway[0]) if b.has("noway") else int(s.tick)) + Defs.DAY_TICKS)

static func _crew(c, b) -> void:
	c.set_workers(int(b.id), 2)
	if int(b.workers) == 0:              # citizens, just landed: no family works for the town yet, so by hand
		for a in c.agents:
			if int(b.workers) == 0 and int(a.b) == 0 and c.Families.can_work(a):
				a.b = int(b.id)
				b.workers += 1

## A quarry marked by the hourly look.
static func _marked(t, cit := false) -> Dictionary:
	var d := _open_town(t, cit)
	_fail_all(d.c, d.b)
	Dry._steps(d.s, HOUR)
	t.check(_dry(d.b) == FAR, "marked: dry=%d" % _dry(d.b))
	return d

## The rock lies behind a river. The one ford is so far off that the count still joins both banks and a walk's search
## no longer does (Pathfind._region: blocks of 8 tiles, 3 round the walk; the count's square is wider).
static func _river_town(t) -> Dictionary:
	var s = F4.new()._sim()
	var c = s.colony
	var w = s.world
	Dry._clear(s, c.home, Dry.NEAR + 16)
	var q := Vector2i(c.home.x + 9, c.home.y - 1)
	var m := q + Vector2i(1, 1)
	var ford := (floori((m.y + 1) / 8.0) + 4) * 8 + 3
	for y in range(m.y - 16, ford + 3):
		for x in range(m.x - (16 if y < m.y + 17 else 3), m.x + (17 if y < m.y + 17 else 10)):
			if not w.blocked.has(Defs.tkey(x, y)):
				w.set_tile(posmod(x, Defs.WORLD_W), y, T.GRASS)
	for y in range(m.y - 100, m.y + 101):
		for x in [m.x + 3, m.x + 4]:
			if y != ford:
				w.set_tile(posmod(x, Defs.WORLD_W), y, T.WATER)
	for y in range(m.y - 4, m.y):
		for x in range(m.x + 6, m.x + 9):
			w.set_tile(posmod(x, Defs.WORLD_W), y, T.ROCK)
	var id: int = c.place("quarry", q.x, q.y)
	t.check(id > 0, "the quarry stands: '%s'" % c.placement_error("quarry", q.x, q.y))
	c.debug_complete(id)
	var b = c.building(id)
	var spots := _spots(c, b)
	t.check(spots.size() == 12, "it counts the rock behind the river (%d)" % spots.size())
	var ways := 0
	for p: Vector2i in spots:
		for k in c._ring_goals(b):
			ways += 1 if Pathfind.find(w, Defs.key_tile(k), c._tile_goals(p, false), p) != null else 0
	t.check(ways == 0, "no walk from the quarry finds it (%d do)" % ways)
	return {"s": s, "c": c, "q": id, "b": b, "ford": [Vector2i(m.x + 3, m.y - 2), Vector2i(m.x + 4, m.y - 2)]}

# --- 1: marked, said once, the crew goes free ---

func test_rock_path_marked_said_once_and_crew_free(t) -> void:
	for cit in [false, true]:
		var d := _open_town(t, cit)
		var s = d.s
		var c = d.c
		_fail_all(c, d.b)
		_crew(c, d.b)
		t.check(int(d.b.workers) > 0, "citizens %s: it has a crew" % cit)
		var stone: int = c.produced[R.STONE]
		var spots := _spots(c, d.b).size()
		Dry._steps(s, HOUR)
		t.check(_spots(c, d.b).size() == spots and int(c.produced[R.STONE]) == stone, "citizens %s: setup: nothing was cut" % cit)
		t.check(_dry(d.b) == FAR, "citizens %s: marked: dry=%d" % [cit, _dry(d.b)])
		t.check(int(d.b.workers) == 0, "citizens %s: the crew is free (%d)" % [cit, int(d.b.workers)])
		t.check(Dry._count(s, LINE) == 1, "citizens %s: said: %s" % [cit, Dry._said(s)])
		t.check(Dry._count(s, "run out of rock") == 0, "citizens %s: not called used up" % cit)
		var most := 0
		for i in 6:
			Dry._steps(s, HOUR / 2)
			most = maxi(most, int(d.b.workers))
		t.check(most == 0 and Dry._count(s, LINE) <= 1, "citizens %s: nobody is sent back (%d), said once" % [cit, most])

func test_rock_path_part_of_the_rock_left(t) -> void:
	var d := _open_town(t)
	_fail_all(d.c, d.b)
	d.b.skip.pop_back()                    # one tile nobody tried yet
	Dry._steps(d.s, HOUR)
	t.check(_dry(d.b) == 0 and Dry._count(d.s, LINE) == 0, "rock it can still try: no mark, no line")

# --- 2: no coming and going ---

func test_rock_path_new_buildings_do_not_bring_the_crew_back(t) -> void:
	var d := _marked(t)
	var s = d.s
	var c = d.c
	s.events.clear()
	var swings := 0
	for i in 20:                           # under a day, a new building each hour: the skip list is void each time
		var p: Vector2i = F2.new()._spot(s, "campfire", c.home)
		var mark: int = c.world_mark()
		if p.x != -1 and i < 8:
			c.place("campfire", p.x, p.y)
			t.check(c.world_mark() != mark, "a building more")
		Dry._steps(s, HOUR)
		swings += 1 if _dry(d.b) != FAR or int(d.b.workers) > 0 else 0
	t.check(not Automation._can_work(c, d.b), "auto-fill, the state and the works crew send nobody")
	t.check(swings == 0, "stays marked and without a crew (%d of 20 hours not)" % swings)
	t.check(Dry._count(s, LINE) == 0, "and says nothing more")

## The player may still send people by hand. One of them seeing rock to try is not a way found.
func test_rock_path_a_look_is_not_a_way(t) -> void:
	var d := _marked(t)
	var had: int = d.c.produced[R.STONE]
	d.b.skip.clear()
	d.c.set_workers(d.q, 2)
	var going := false
	for i in 300:
		d.s.step()
		if int(d.c.produced[R.STONE]) != had:
			break
		going = d.c.agents.any(func(a): return int(a.b) == int(d.q) and a.get("task") is Dictionary and a.task.get("k", "") == "gather")
		if going:
			break
	t.check(going, "somebody sets out for the rock")
	t.check(_dry(d.b) == FAR, "and it is still marked: dry=%d" % _dry(d.b))

func test_rock_path_one_try_a_day_and_one_line(t) -> void:
	var d := _marked(t)
	var s = d.s
	var c = d.c
	s.events.clear()
	var at: int = s.tick
	var opened := 0
	for i in 3:
		_day_later(s, d.b)
		Dry._steps(s, HOUR)                # the ground is open, so this day's try finds the way
		opened += 1 if _dry(d.b) == 0 else 0
		t.check(d.b.skip.is_empty() or _dry(d.b) != 0, "the list is empty with it")
		_fail_all(c, d.b)                  # ... and the crew's own walks fail again
		Dry._steps(s, HOUR)
		t.check(_dry(d.b) == FAR, "day %d: marked again" % i)
		var back := 0
		for h in 6:
			Dry._steps(s, HOUR)
			back += 1 if _dry(d.b) != FAR else 0
		t.check(back == 0, "day %d: no second try that day (%d)" % [i, back])
	t.check(s.tick - at > 2 * Defs.DAY_TICKS and opened == 3, "one try a day found it (%d of 3)" % opened)
	t.check(Dry._count(s, LINE) == 0, "no second line while no stone was cut: %s" % Dry._said(s))

func test_rock_path_river_opens(t) -> void:
	var d := _river_town(t)
	var s = d.s
	var c = d.c
	var b = d.b
	_fail_all(c, b)
	Dry._steps(s, HOUR)
	t.check(_dry(b) == FAR and Dry._count(s, LINE) == 1, "marked and said: %s" % Dry._said(s))
	var first: int = b.get("noway", [-1, 0])[0]
	_day_later(s, b)
	Dry._steps(s, HOUR)
	t.check(_dry(b) == FAR and int(b.workers) == 0, "the day's try fails: it stays marked")
	t.check(int(b.get("noway", [-1, 0])[0]) > first, "and the try is noted")
	for p: Vector2i in d.ford:
		s.world.set_tile(posmod(p.x, Defs.WORLD_W), p.y, T.GRASS)
	Dry._steps(s, HOUR)
	t.check(_dry(b) == 0, "ground opened in its range: tried within the hour, not a day later")
	s.events.clear()
	c.set_workers(d.q, 2)
	var stone: int = c.produced[R.STONE]
	for i in 12:
		if int(c.produced[R.STONE]) == stone:
			Dry._steps(s, HOUR)
	t.check(int(c.produced[R.STONE]) > stone, "stone is cut again")
	t.check(not b.has("noway") and _dry(b) == 0, "and the old mark is gone")
	c.set_workers(d.q, 0)
	Dry._steps(s, HOUR)
	for p: Vector2i in d.ford:
		s.world.set_tile(posmod(p.x, Defs.WORLD_W), p.y, T.WATER)
	_fail_all(c, b)
	Dry._steps(s, HOUR)
	t.check(_dry(b) == FAR and Dry._count(s, LINE) == 1, "cut off once more after real work: said once more (%d)" % Dry._count(s, LINE))

# --- 3: what stays as it was ---

func test_rock_path_used_up_keeps_its_own_line(t) -> void:
	var d := Dry._dry_town(t, 60)
	Dry._steps(d.s, HOUR + Dry.LOOK)
	t.check(_dry(d.c.building(d.q)) == 1, "used up")
	t.check(Dry._count(d.s, "run out of rock in range") == 1 and Dry._count(d.s, LINE) == 0, "its own line: %s" % Dry._said(d.s))

func test_rock_path_only_the_towns_quarries(t) -> void:
	var s = TW._town()
	var c = s.colony
	var p: Vector2i = F2.new()._spot(s, "woodcutter", c.home)
	var id: int = c.place("woodcutter", p.x, p.y)
	c.debug_complete(id)
	var b = c.building(id)
	t.check(_spots(c, b).size() > 0, "trees round the woodcutter")
	c.set_workers(id, 1)
	_fail_all(c, b)
	Dry._steps(s, HOUR)
	t.check(_dry(b) == 0 and int(b.workers) == 1 and Dry._count(s, LINE) == 0, "a woodcutter is not touched")
	var d := _open_town(t, true)
	d.b["own"] = int(d.c.cit.household_ids()[0])
	_fail_all(d.c, d.b)
	Dry._steps(d.s, HOUR)
	t.check(_dry(d.b) == 0 and Dry._count(d.s, LINE) == 0, "nor a family's quarry")

# --- 4: the same on every machine and after a load ---

func test_rock_path_save_and_joiner(t) -> void:
	var d := _marked(t, true)
	var s = d.s
	var h: int = s.state_hash()
	t.check(d.b.has("noway"), "the try is kept on the building")
	if not d.b.has("noway"):
		return
	d.b.noway[0] += 1
	t.check(s.state_hash() != h, "the try is in the hash")
	d.b.noway[0] -= 1
	t.check(s.state_hash() == h, "same again")
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(s2.state_hash() == h, "the save has all of it")
	var b2 = s2.colony.building(d.q)
	t.check(_dry(b2) == FAR and b2.noway == d.b.noway, "mark and try: %s %s" % [b2.noway, d.b.noway])
	var bad := -1
	for x in [s, s2]:                      # both go through the next day's try, which finds the way
		_day_later(x, x.colony.building(d.q))
	for i in 2 * HOUR:
		s.step()
		s2.step()
		if i % 50 == 0 and bad < 0 and s.state_hash() != s2.state_hash():
			bad = i
	t.check(bad < 0 and s.state_hash() == s2.state_hash(), "step for step the same (first difference at %d)" % bad)
	t.check(_dry(d.b) == 0 and _dry(b2) == 0, "and the try was made on both")

# --- rock-home: no walk to rock whose stone can't be carried home ---

## The quarry and its rock lie on the far bank of a river without a ford; home and its store on the near one. Two people
## stand on the far bank by the quarry: they get to the rock, nobody gets from it to the store.
static func _bank_town(t, crew := true) -> Dictionary:
	var s = F4.new()._sim()
	var c = s.colony
	var w = s.world
	Dry._clear(s, c.home, Dry.NEAR + 16)
	var q := Vector2i(c.home.x + 9, c.home.y - 1)
	var m := q + Vector2i(1, 1)
	for y in range(m.y - 16, m.y + 17):
		for x in range(m.x - 16, m.x + 17):
			if not w.blocked.has(Defs.tkey(x, y)):
				w.set_tile(posmod(x, Defs.WORLD_W), y, T.GRASS)
	for y in range(m.y - 4, m.y):               # (a quarry is only placed with rock in its range)
		for x in range(m.x + 6, m.x + 9):
			w.set_tile(posmod(x, Defs.WORLD_W), y, T.ROCK)
	var id: int = c.place("quarry", q.x, q.y)
	t.check(id > 0, "the quarry stands: '%s'" % c.placement_error("quarry", q.x, q.y))
	c.debug_complete(id)
	for y in range(m.y - 100, m.y + 101):
		for x in [m.x - 4, m.x - 3]:
			w.set_tile(posmod(x, Defs.WORLD_W), y, T.WATER)
	var d := {"s": s, "c": c, "q": id, "b": c.building(id), "m": m,
		"ford": [Vector2i(m.x - 4, m.y - 2), Vector2i(m.x - 3, m.y - 2)]}
	var spots := _spots(c, d.b)
	t.check(spots.size() == 12, "it counts its rock (%d)" % spots.size())
	var there := 0
	var back := 0
	var store = c._nearest_storage({"x": m.x * Defs.SUB, "y": m.y * Defs.SUB})
	t.check(store != null, "the town has a store")
	for p: Vector2i in spots:
		var path = Pathfind.find(w, m + Vector2i(3, 0), c._tile_goals(p, false), p)
		if path != null and not path.is_empty():
			there += 1
			back += 1 if Pathfind.find(w, Defs.key_tile(int(path[0])), c._ring_goals(store), c.center(store)) != null else 0
	t.check(there > 0 and back == 0, "setup: %d rocks can be walked to, from %d of them one gets home" % [there, back])
	if crew:
		_send(d)
	return d

## Two people work there and stand on the quarry's bank.
static func _send(d: Dictionary) -> void:
	d.c.set_workers(d.q, 2)
	var i := 0
	for a in d.c.agents:
		if int(a.b) == int(d.q):
			_put(d.c, a, d.m + Vector2i(3, i))
			i += 1

static func _put(c, a: Dictionary, p: Vector2i) -> void:
	c._release(a)
	a.path = []
	a.wait = 0
	a.x = posmod(p.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	a.y = p.y * Defs.SUB + Defs.SUB / 2
	a.px = a.x
	a.py = a.y

## Colonist a sets out for tile p of gatherer bid; returns the searches that took.
static func _set_out(c, a: Dictionary, p: Vector2i, bid: int) -> int:
	var tk := Defs.tkey(p.x, p.y)
	c.reserved[tk] = a.id
	a.task = {"k": "gather", "s": "go", "b": bid, "t": tk}
	c._paths_left = c.PATHS_PER_TICK
	var had := Pathfind.calls
	c._go(a)
	return Pathfind.calls - had

func test_rock_home_no_way_back_is_marked(t) -> void:
	var d := _bank_town(t)
	var c = d.c
	t.check(int(d.b.workers) == 2, "it has a crew (%d)" % int(d.b.workers))
	var stone: int = c.produced[R.STONE]
	for i in 3:
		if _dry(d.b) != FAR:
			Dry._steps(d.s, HOUR)
	t.check(_dry(d.b) == FAR, "marked: dry=%d" % _dry(d.b))
	Dry._steps(d.s, HOUR)                  # the hourly look sends the crew off
	t.check(int(d.b.workers) == 0, "an hour later the crew is free (%d)" % int(d.b.workers))
	t.check(int(c.produced[R.STONE]) == stone, "no stone was cut that nobody can carry home (%d)" % (int(c.produced[R.STONE]) - stone))
	t.check(Dry._count(d.s, LINE) == 1, "said once: %s" % Dry._said(d.s))

func test_rock_home_daily_try_asks_the_way_back(t) -> void:
	var d := _bank_town(t, false)
	var s = d.s
	var b = d.b
	_fail_all(d.c, b)
	Dry._steps(s, HOUR)
	t.check(_dry(b) == FAR, "marked: dry=%d" % _dry(b))
	if _dry(b) != FAR:
		return
	for i in 2:
		var first: int = b.noway[0]
		_day_later(s, b)
		Dry._steps(s, HOUR)
		t.check(int(b.noway[0]) > first, "day %d: the try was made" % i)
		t.check(_dry(b) == FAR and int(b.workers) == 0, "day %d: a way there and none back brings nobody: dry=%d" % [i, _dry(b)])
	for p: Vector2i in d.ford:
		s.world.set_tile(posmod(p.x, Defs.WORLD_W), p.y, T.GRASS)
	Dry._steps(s, HOUR)
	t.check(_dry(b) == 0, "a ford: the way home is found within the hour: dry=%d" % _dry(b))
	_send(d)
	var stone: int = d.c.produced[R.STONE]
	for i in 12:
		if int(d.c.produced[R.STONE]) == stone:
			Dry._steps(s, HOUR)
	t.check(int(d.c.produced[R.STONE]) > stone, "and stone is cut")

## The refused walk: every reservation, claim and job as before it, the tile on the quarry's skip list.
func test_rock_home_refused_tile_leaves_nothing(t) -> void:
	var d := _bank_town(t)
	var c = d.c
	var a = c.agents.filter(func(x): return int(x.b) == int(d.q))[0]
	d.b.skip.clear()
	var tiles: Dictionary = c.reserved.duplicate()
	var before := JSON.stringify([c.ground.to_dict(), c.stock_reserved, d.b.out_res, d.b.workers, a.b])
	var refused := 0
	for p: Vector2i in _spots(c, d.b):
		var n := _set_out(c, a, p, d.q)
		t.check(n <= 2, "at most one search more (%d)" % n)
		t.check(a.task.is_empty() and a.path.is_empty() and int(a.wait) == 30, "%s: no job left: %s" % [p, a.task])
		if n == 2:
			refused += 1
			t.check(d.b.skip.any(func(e): return e[0] == Defs.tkey(p.x, p.y) and e[1] == -c.world_mark()), "%s: on the skip list" % p)
	t.check(refused > 0, "some were refused for the way back (%d)" % refused)
	t.check(c.reserved == tiles, "no tile stays reserved (%d, %d before)" % [c.reserved.size(), tiles.size()])
	t.check(JSON.stringify([c.ground.to_dict(), c.stock_reserved, d.b.out_res, d.b.workers, a.b]) == before, "nor a pile, stock or place")

func test_rock_home_one_search_more_and_only_for_the_towns_quarry(t) -> void:
	for cit in [false, true]:
		var d := _open_town(t, cit)
		var c = d.c
		var a = c.agents[0]
		var went := 0
		for p: Vector2i in _spots(c, d.b):
			_put(c, a, c.center(d.b) + Vector2i(0, 3))
			var n := _set_out(c, a, p, d.q)
			t.check(n <= 2, "citizens %s: at most one search more (%d)" % [cit, n])
			if not a.task.is_empty():
				went += 1
				t.check(n == 2 and c._paths_left == c.PATHS_PER_TICK - 1, "citizens %s: two searches, only the walk is paid (%d, %d left)" % [cit, n, c._paths_left])
		t.check(went > 0, "citizens %s: somebody sets out (%d)" % [cit, went])
		c._release(a)
		if cit:
			d.b["own"] = int(c.cit.household_ids()[0])
			_put(c, a, c.center(d.b) + Vector2i(0, 3))
			t.check(_set_out(c, a, _spots(c, d.b)[0], d.q) == 1, "a family's quarry: one search as before")

func test_rock_home_normal_quarry_works_on(t) -> void:
	var d := _open_town(t)
	_crew(d.c, d.b)
	var stone: int = d.c.produced[R.STONE]
	for i in 10:
		Dry._steps(d.s, HOUR)
	t.check(int(d.c.produced[R.STONE]) > stone, "stone is cut (%d)" % (int(d.c.produced[R.STONE]) - stone))
	t.check(not d.b.has("noway") and Dry._count(d.s, LINE) == 0, "no mark, no line")

func test_rock_home_joiner_runs_the_same(t) -> void:
	var d := _bank_town(t)
	var s = d.s
	Dry._steps(s, 40)                      # in the middle of the refused walks
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(s2.state_hash() == s.state_hash(), "the save has all of it")
	var bad := -1
	for i in 2 * HOUR:
		s.step()
		s2.step()
		if i % 50 == 0 and bad < 0 and s.state_hash() != s2.state_hash():
			bad = i
	t.check(bad < 0 and s.state_hash() == s2.state_hash(), "step for step the same (first difference at %d)" % bad)
	t.check(_dry(d.b) == FAR and _dry(s2.colony.building(d.q)) == FAR, "and marked on both")

# --- 5: the works list adds up ---

func test_rock_rows_add_up_to_the_places(t) -> void:
	var s = CW._town(CW.SEED, true)
	var c = s.colony
	var h = c.cit_host
	var p: Vector2i = F2.new()._spot(s, "quarry", c.home)
	t.check(p.x != -1, "a spot for a quarry")
	var id: int = c.place("quarry", p.x, p.y)
	c.debug_complete(id)
	var b = c.building(id)
	for v in [0, 1, 2, FAR]:
		b["dry"] = v
		h.recount_places()
		var sum := 0
		var row := {}
		for r in UiApi.pub_staff(s):
			sum += int(r.get("places", r.want))
			if int(r.id) == id:
				row = r
		t.check(sum == h.pub_staff_jobs(), "dry %d: the rows add up to the places (%d, %d)" % [v, sum, h.pub_staff_jobs()])
		t.check(int(row.want) == int(row.cap) and int(row.want) > 0, "dry %d: its count is kept" % v)
		var says: String = GovScreen.pub_row_text(row)
		t.check((says == "No places now") == (v != 0), "dry %d: the row says '%s'" % [v, says])
	t.check(h.pub_staff_why(id) == "The crew cannot get to its rock. Build a quarry closer to the rock.", "why: '%s'" % h.pub_staff_why(id))
	t.check(GovScreen.pub_row_text({"staff": 0, "want": 0, "cap": 2, "places": 0}) == GovScreen.PUB_STOPPED, "stopped by hand stays 'stopped'")

# --- 6: the line on small screens ---

func scene_test_rock_path_line_shows_whole(t) -> void:
	for vp: Vector2i in [Vector2i(320, 568), Vector2i(568, 320), Vector2i(393, 852), Vector2i(1280, 720)]:
		var m = ToastT.new()._main_at(t, vp)
		m.hud.clear_news()
		m.hud._toast_until = 0
		m.hud.news(LINE)
		for i in 4:
			for r in [m.hud_colony.root, m.hud_survival.root, m.hud.root]:
				ToastT._sort(r)
			m.hud._place_toast()
		var l: Label = m.hud._toast_label
		var box: Rect2 = m.hud.toast_box.get_global_rect()
		var view: Rect2 = m.get_viewport().get_visible_rect().grow(0.5)
		var font: Font = l.get_theme_font("font")
		var word := 0.0
		for w in LINE.split(" "):
			word = maxf(word, font.get_string_size(w, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x)
		print("ROCKPATH toast %s: '%s' box %s label %s longest word %d lines %d of %d" % [vp, l.text, box, l.get_global_rect(), int(word),
			l.get_visible_line_count(), l.get_line_count()])
		t.check(l.text == LINE and m.hud.toast_box.visible, "%s: shown: '%s'" % [vp, l.text])
		t.check(view.encloses(box) and box.grow(0.5).encloses(l.get_global_rect()), "%s: inside the window: %s" % [vp, box])
		t.check(word <= l.size.x and l.get_visible_line_count() == l.get_line_count(), "%s: every line shows: %d of %d" % [vp, l.get_visible_line_count(), l.get_line_count()])
		m.get_viewport().queue_free()
