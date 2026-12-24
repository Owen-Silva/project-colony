extends RefCounted
## Lane farm-levels: an upgraded farm grows more food (research/building-levels.md 2.4). L1-L3 work 12 / 18 / 24 fields
## within 3 / 4 / 5 tiles; from L4 a farm grows indoors, on power, with no fields.
## A step up never takes another farm's field, a road, foreign land or ground under a building, and never loses a good
## field it had. A world saved before this gets the fields once. A company's farm counts its level in the books alone.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Colony = preload("res://sim/colony.gd")
const Industry = preload("res://sim/industry.gd")
const Sim = preload("res://sim/sim.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const TB = preload("res://tests/test_bridges.gd")
const R = Defs.Res
const T = Defs.Terrain

class Land:   # foreign land east of tile column x0
	var x0 := 0
	func owner_at(x: int, _y: int) -> int:
		return 0 if x >= x0 else -1

# --- Helpers -------------------------------------------------------------------------------------------------------

static func _open(seed_v: int) -> Array:
	var a: Array = TB.arena(seed_v)
	TB.paint(a[0].world, a[2].x + 8, a[2].y - 20, a[2].x + 40, a[2].y + 20, T.GRASS)
	return a

static func _put(c, kind: String, x: int, y: int):
	c.sandbox = true
	var id: int = c.place(kind, x, y)
	c.sandbox = false
	if id <= 0:
		return null
	c.debug_complete(id)
	return c.building(id)

## Finish the steps up to level `to`, as an upgrade's last builder does.
static func _raise(c, b, to: int) -> void:
	for lv in range(Levels.lv(b) + 1, to + 1):
		var z: Vector2i = Levels.size("farm", lv)
		if z.x != int(b.w) or z.y != int(b.h):
			Levels._grow(c, b, Levels.grow_anchor(c, b, lv), z)
		b.up = lv
		b.up_by = 0
		Levels.finish_upgrade(c, b)

static func _agent(c, task: Dictionary) -> Dictionary:
	var a: Dictionary = c.agents[0].duplicate(true)
	a.task = task
	a.work = 0
	a.path = []
	a.wait = 0
	return a

static func _keys(list: Array) -> Dictionary:
	var out := {}
	for tk in list:
		out[int(tk)] = true
	return out

static func _shared(x: Array, y: Array) -> int:
	var d := _keys(x)
	var n := 0
	for tk in y:
		n += int(d.has(int(tk)))
	return n

static func _far(b, list: Array) -> int:   # the widest ring a field lies on, from the farm's centre
	var c := Vector2i(int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) / 2)
	var far := 0
	for tk in list:
		var p := Defs.key_tile(int(tk))
		far = maxi(far, maxi(absi(Defs.wrap_dx(p.x, c.x)), absi(p.y - c.y)))
	return far

## What the game picked before there were levels (Colony._pick_field, de30a0bfc).
static func _old_pick(c, b) -> Array:
	var out: Array = []
	var m: Vector2i = c.center(b)
	for off: Vector2i in Colony._rings(3):
		if out.size() >= 12:
			break
		var x := m.x + off.x
		var y := m.y + off.y
		var tk := Defs.tkey(x, y)
		if c.world.blocked.has(tk):
			continue
		var rx := Defs.wrap_dx(x, b.x)
		if rx >= -1 and rx <= b.w and y >= b.y - 1 and y <= b.y + b.h:
			continue
		var g: int = c.world.tile(x, y)
		if Colony.TILLABLE.has(g) or g == T.FARMLAND or g == T.CROP or g == T.RIPE:
			out.append(tk)
	return out

# --- Fields --------------------------------------------------------------------------------------------------------

func test_farm_levels_fields(t) -> void:
	var a := _open(11)
	var c = a[1]
	var h: Vector2i = a[2]
	var b = _put(c, "farm", h.x + 20, h.y)
	t.check(b != null, "farm placed")
	if b == null:
		return
	t.check(b.field == _old_pick(c, b), "L1 works the very same fields as before")
	t.check(not b.has("fl"), "a farm at L1 has nothing new in it")
	var first: Array = b.field.duplicate()
	var want := {1: [12, 3], 2: [18, 4], 3: [24, 5]}
	for lv: int in want:
		_raise(c, b, lv)
		print("FARMLV fields L%d lot=%dx%d n=%d far=%d" % [lv, b.w, b.h, b.field.size(), _far(b, b.field)])
		t.check(Levels.lv(b) == lv and b.field.size() == int(want[lv][0]), "L%d: %d fields (got %d)" % [lv, want[lv][0], b.field.size()])
		t.check(_far(b, b.field) <= int(want[lv][1]), "L%d: none further than %d" % [lv, want[lv][1]])
	# Going indoors: the fields go back to plain ground, but for one a neighbour works too, one under a road, one under
	# a pile and one where a tree stands by now.
	var near = _put(c, "farm", h.x + 30, h.y + 14)
	t.check(near != null, "neighbour placed")
	if near == null:
		return
	var old: Array = b.field.duplicate()
	var inner: Array = first.filter(func(k) -> bool: return not old.has(k) and not c.world.blocked.has(int(k)))
	for k in inner:                                # the crops it left standing beside the house when its lot grew
		c.world.set_tile(Defs.key_tile(int(k)).x, Defs.key_tile(int(k)).y, T.RIPE)
	t.check(not inner.is_empty(), "the bigger lot left some of the first fields (%d)" % inner.size())
	for i in old.size():
		var q := Defs.key_tile(int(old[i]))
		c.world.set_tile(q.x, q.y, [T.FARMLAND, T.CROP, T.RIPE][i % 3])
		if i % 3 == 1:
			c.regrow[int(old[i])] = [c.tick + 5000, T.CROP, T.RIPE]
	near.field.append(old[0])
	c.roads[int(old[1])] = 1
	var under := Defs.key_tile(int(old[2]))
	c.world.set_tile(under.x, under.y, T.DIRT)     # logs never fall on a field: they lay there before the crop
	var pile: int = c.ground.drop(c, Defs.Res.LOGS, 1, under)
	c.world.set_tile(under.x, under.y, T.RIPE)
	var tree := Defs.key_tile(int(old[3]))
	c.world.set_tile(tree.x, tree.y, T.FOREST)
	var farmer: Dictionary = c.agents[0]
	farmer.task = {"k": "farm", "s": "go", "op": "till", "t": int(old[6]), "b": int(b.id)}
	c.reserved[int(old[6])] = farmer.id
	var stay := {int(old[0]): T.FARMLAND, int(old[1]): T.CROP, int(old[2]): T.RIPE, int(old[3]): T.FOREST}
	t.check(pile == int(old[2]), "the pile lies on the third field")
	_raise(c, b, 4)
	t.check(b.field.is_empty(), "L4 grows indoors: no fields (got %d)" % b.field.size())
	var left := 0
	for k in old:
		var q := Defs.key_tile(int(k))
		var now: int = c.world.tile(q.x, q.y)
		if stay.has(int(k)):
			t.check(now == int(stay[int(k)]), "field %d is left as it was (%d, now %d)" % [old.find(k), int(stay[int(k)]), now])
			continue
		var made: int = c.world.base_tile(q.x, q.y)
		left += int(now != (made if Colony.TILLABLE.has(made) else T.DIRT) or c.regrow.has(int(k)))
	print("FARMLV indoors: %d fields, %d kept, %d not cleared" % [old.size(), stay.size(), left])
	var wild := 0
	for k in inner:
		wild += int(c.world.tile(Defs.key_tile(int(k)).x, Defs.key_tile(int(k)).y) in [T.FARMLAND, T.CROP, T.RIPE])
	t.check(wild == 0, "nor is one of the first fields still a crop (%d of %d are)" % [wild, inner.size()])
	t.check(left == 0, "the other old fields are plain ground again (%d are not)" % left)
	t.check(farmer.task.is_empty() and not c.reserved.has(int(old[6])), "nobody goes on to till one")
	t.check(c.building_status(b) != "no fields", "a greenhouse does not ask for fields")
	t.check(c.placement_error("farm", h.x + 30, h.y, 4) != "no soil for fields here", "nor does its place")

## The bigger lot of L2 takes the farm's nearest fields from it: no crop is left standing there that nobody cuts.
func test_farm_levels_left(t) -> void:
	var a := _open(12)
	var c = a[1]
	var h: Vector2i = a[2]
	var b = _put(c, "farm", h.x + 20, h.y)
	t.check(b != null, "farm placed")
	if b == null:
		return
	var first: Array = b.field.duplicate()
	for k in first:
		c.world.set_tile(Defs.key_tile(int(k)).x, Defs.key_tile(int(k)).y, T.RIPE)
	var z: Vector2i = Levels.size("farm", 2)
	Levels._grow(c, b, Levels.grow_anchor(c, b, 2), z)
	var ripe := func(k) -> bool: return c.world.tile(Defs.key_tile(int(k)).x, Defs.key_tile(int(k)).y) == T.RIPE
	var gone: Array = first.filter(func(k) -> bool: return not b.field.has(k) and not c.world.blocked.has(int(k)))
	t.check(gone.size() >= 2 and gone.all(ripe), "the lot took %d fields; until the step is done their crops stand" % gone.size())
	if gone.size() < 2:
		return
	c.reserved[int(gone[0])] = c.agents[0].id      # somebody is at work on this one
	_raise(c, b, 2)
	print("FARMLV left: %d of %d first fields given up" % [gone.size(), first.size()])
	t.check(Levels.lv(b) == 2 and b.field.size() == 18, "L2 with its 18 fields (%d)" % b.field.size())
	t.check(not gone.slice(1).any(ripe), "L2: the fields it gave up are plain ground (%d still ripe)" % gone.slice(1).filter(ripe).size())
	t.check(ripe.call(gone[0]), "but for the one somebody is at work on")
	t.check(first.all(func(k) -> bool: return not b.field.has(k) or ripe.call(k)), "the crops on the fields it kept stand")
	c.reserved.erase(int(gone[0]))
	_raise(c, b, 3)
	t.check(not ripe.call(gone[0]), "L3 clears that one too")

## On open ground the ring at 3 tiles alone holds 24 fields; where water leaves only a strip, a bigger farm reaches further.
func test_farm_levels_reach(t) -> void:
	var a := _open(17)
	var c = a[1]
	var h: Vector2i = a[2]
	var b = _put(c, "farm", h.x + 20, h.y)
	t.check(b != null, "farm placed")
	if b == null:
		return
	for dy in range(-8, 10):
		if dy < 0 or dy > 2:
			for dx in range(-9, 12):
				a[0].world.set_tile(posmod(int(b.x) + dx, Defs.WORLD_W), int(b.y) + dy, T.WATER)
	for lv in [2, 3]:
		_raise(c, b, lv)
		t.check(_far(b, b.field) == lv + 2, "L%d reaches %d tiles (got %d, %d fields)" % [lv, lv + 2, _far(b, b.field), b.field.size()])

func test_farm_levels_keep_and_lot(t) -> void:
	var a := _open(12)
	var c = a[1]
	var h: Vector2i = a[2]
	var b = _put(c, "farm", h.x + 20, h.y)
	# A house on ground a bigger farm would like: no field under it, at any level.
	var o = _put(c, "storage", h.x + 24, h.y)
	t.check(b != null and o != null, "placed")
	if b == null or o == null:
		return
	for lv in [2, 3]:
		var had := _keys(b.field)
		_raise(c, b, lv)
		var lost := 0
		for tk in had:
			var p := Defs.key_tile(int(tk))
			var near: bool = Defs.wrap_dx(p.x, b.x) >= -1 and Defs.wrap_dx(p.x, b.x) <= b.w and p.y >= b.y - 1 and p.y <= b.y + b.h
			var built: bool = c.world.blocked.has(tk)   # the storage came to stand on a field: that one goes
			lost += int(not near and not built and not _keys(b.field).has(tk))
		t.check(lost == 0, "L%d keeps the fields it had (lost %d)" % [lv, lost])
		var under := 0
		for tk in b.field:
			var p := Defs.key_tile(int(tk))
			for q in [b, o]:
				var dx := Defs.wrap_dx(p.x, q.x)
				under += int(dx >= 0 and dx < q.w and p.y >= q.y and p.y < q.y + q.h)
		t.check(under == 0, "L%d: no field under a building (%d)" % [lv, under])
		t.check(_keys(b.field).size() == b.field.size(), "no field twice")

func test_farm_levels_take_nothing(t) -> void:
	var a := _open(13)
	var c = a[1]
	var h: Vector2i = a[2]
	var one = _put(c, "farm", h.x + 14, h.y)
	var two = _put(c, "farm", h.x + 20, h.y)
	t.check(one != null and two != null, "two farms side by side")
	if one == null or two == null:
		return
	var before: Array = one.field.duplicate()
	var mine := _shared(before, two.field)   # what the two shared from the start (L1 picks as it always did)
	_raise(c, two, 3)
	t.check(one.field == before, "the neighbour's list is untouched")
	t.check(_shared(before, two.field) <= mine, "no field of the neighbour taken (%d, before %d)" % [_shared(before, two.field), mine])
	_raise(c, one, 3)
	t.check(_shared(one.field, two.field) <= mine, "nor by the neighbour's own step (%d)" % _shared(one.field, two.field))
	# Roads and foreign land, on a farm of its own.
	var b = _put(c, "farm", h.x + 30, h.y - 12)
	t.check(b != null, "third farm")
	if b == null:
		return
	var road: Array = []
	for i in range(-6, 8):
		var tk := Defs.tkey(b.x + i, b.y - 2)
		c.roads[tk] = 1
		road.append(tk)
	_raise(c, b, 2)
	t.check(b.field.size() > 0 and _shared(road, b.field) == 0, "no field on a road (%d of %d)" % [_shared(road, b.field), b.field.size()])
	var land := Land.new()
	land.x0 = posmod(int(b.x) + 3, Defs.WORLD_W)
	var kept = c.civs
	c.civs = land
	b.lv = 3
	var got: Array = c._pick_field(b, true)
	c.civs = kept
	var over := 0
	for tk in got:
		over += int(land.owner_at(Defs.key_tile(int(tk)).x, 0) >= 0)
	t.check(got.size() > 0 and over == 0, "no field on foreign land (%d of %d)" % [over, got.size()])

# --- Growing -------------------------------------------------------------------------------------------------------

func test_farm_levels_indoors(t) -> void:
	var a := _open(15)
	var c = a[1]
	var h: Vector2i = a[2]
	var b = _put(c, "farm", h.x + 20, h.y)
	var m = _put(c, "mill", h.x + 30, h.y + 6)
	t.check(b != null and m != null, "farm and mill placed")
	if b == null or m == null:
		return
	# level: [ticks a batch, food, wheat]
	for row: Array in [[4, 600, 2, 3], [5, 300, 2, 3], [6, 150, 2, 3], [7, 150, 4, 6]]:
		_raise(c, b, int(row[0]))
		b.fire = 0
		b.pw = 0
		var w := _agent(c, {})
		c._think_worker(w, b)
		t.check(w.task.is_empty(), "L%d without power grows nothing: %s" % [row[0], str(w.task)])
		for wheat in [false, true]:
			m.workers = 1 if wheat else 0
			c.stock[R.WHEAT] = 0
			b.pw = 1
			b.out.fill(0)
			w = _agent(c, {})
			c._think_worker(w, b)
			t.check(String(w.task.get("k", "")) == "craft", "L%d with power grows: %s" % [row[0], str(w.task)])
			if String(w.task.get("k", "")) != "craft":
				continue
			var res: int = R.WHEAT if wheat else R.FOOD
			var was: int = int(c.produced[res])
			Industry.arrive_craft(c, w)
			var ticks: int = int(w.work) / 100
			Industry.finish_craft(c, w)
			var n: int = int(row[3] if wheat else row[2])
			t.check(ticks == int(row[1]), "L%d: %d ticks (got %d)" % [row[0], row[1], ticks])
			t.check(int(b.out[res]) == n and int(c.produced[res]) - was == n, "L%d: %d %s (got %d)" % [row[0], n, Defs.RES_NAMES[res], b.out[res]])
		m.workers = 0

func test_farm_levels_day(t) -> void:
	var want := [0, 48, 72, 96, 150, 295, 570, 1160]   # measured: tools/qa/farm_levels.gd
	var best := [0, 60, 90, 150, 240, 480, 960, 1920]   # never a minute lost
	for lv in range(1, 8):
		t.check(Levels.farm_day(lv) == int(want[lv]), "L%d: about %d food a day (got %d)" % [lv, want[lv], Levels.farm_day(lv)])
		t.check(Levels.out_pct("farm", lv) == int(want[lv]) * 100 / 48, "L%d in %% of L1" % lv)
		t.check(Levels.farm_day(lv) <= int(best[lv]), "L%d says no more than can be" % lv)
	t.check(Levels.out_pct("sawmill", 3) == 400, "other works as before")
	for lv in [1, 2, 3]:
		t.check(Levels.power_use("farm", lv) == 0, "L%d fields need no power" % lv)
	t.check([Levels.power_use("farm", 4), Levels.power_use("farm", 5), Levels.power_use("farm", 6), Levels.power_use("farm", 7)] == [10, 20, 60, 120], "indoor power")

# --- Old worlds, the economy, words --------------------------------------------------------------------------------

func test_farm_levels_old_save(t) -> void:
	var a := _open(16)
	var s = a[0]
	var c = a[1]
	var h: Vector2i = a[2]
	var b = _put(c, "farm", h.x + 20, h.y)
	var small = _put(c, "farm", h.x + 14, h.y - 12)
	if b == null or small == null:
		t.check(false, "farms placed")
		return
	_raise(c, b, 3)
	b.field = _old_pick(c, b)   # as the released game left it
	b.erase("fl")
	var id := int(b.id)
	var l1: Array = small.field.duplicate()
	var host = _load(s.to_dict())
	var f = host.players[0].colony.building(id)
	t.check(b.field.size() == 12 and f.field.size() == 24, "the L3 farm gets its fields on loading (%d)" % f.field.size())
	t.check(_ints(host.players[0].colony.building(int(small.id)).field) == _ints(l1), "the L1 farm keeps its own")
	var again = _load(s.to_dict())
	t.check(host.state_hash() == again.state_hash(), "every computer loading it gets the same")
	var joiner = _load(host.to_dict())
	t.check(_ints(joiner.players[0].colony.building(id).field) == _ints(f.field), "a joiner has the host's fields")
	t.check(joiner.state_hash() == host.state_hash(), "a joiner's world is the host's")
	f.field.pop_back()          # fields change while they play: nobody picks again on loading
	var later = _load(host.to_dict())
	t.check(later.players[0].colony.building(id).field.size() == 23 and later.state_hash() == host.state_hash(), "once only")
	for i in 60:
		host.step()
		later.step()
	t.check(later.state_hash() == host.state_hash(), "and they stay the same, 60 ticks on")

static func _ints(l: Array) -> Array:
	var out: Array = []
	for v in l:
		out.append(int(v))
	return out

static func _load(d: Dictionary):
	var s = Sim.new()
	s.from_dict(JSON.parse_string(JSON.stringify(d)))
	return s

func test_farm_levels_company(t) -> void:
	var a := _open(17)
	var c = a[1]
	var b = _put(c, "farm", a[2].x + 20, a[2].y)
	if b == null:
		t.check(false, "farm placed")
		return
	t.check(c._econ_level(b, 2) and Levels.lv(b) == 2, "the economy raises a farm")
	t.check(b.field.size() == 18, "its land follows (%d)" % b.field.size())
	var si := -1
	for i in DE.SECTORS.size():
		if String(DE.SECTORS[i].kind) == "farm":
			si = i
	t.check(si >= 0, "farm sector")
	for lv in range(1, 6):
		t.check(DE.level_mult_bp(si, lv) == 10000 * Levels.out_mult("farm", lv), "the books count level %d once" % lv)
		if lv < 5:
			t.check(LevelsPanel.stat_lines("farm", lv, lv + 1, true).has("Output x%d -> x%d" % [1 << (lv - 1), 1 << lv]), "a company's card L%d" % lv)

func test_farm_levels_words(t) -> void:
	for row: Array in [[1, "Workers 2 -> 3|Most fields 12 -> 18|Food a day, about 48 -> 72"],
			[2, "Workers 3 -> 4|Most fields 18 -> 24|Food a day, about 72 -> 96"],
			[3, "Most fields 24 -> none, it grows indoors|Food a day, about 96 -> 150|Uses power 0 -> 10"],
			[4, "Food a day, about 150 -> 295|Uses power 10 -> 20"]]:
		var got := "|".join(LevelsPanel.stat_lines("farm", int(row[0]), int(row[0]) + 1))
		t.check(got == String(row[1]), "L%d card: %s" % [row[0], got])
	var a := _open(18)
	var s = a[0]
	var c = a[1]
	var b = _put(c, "farm", a[2].x + 20, a[2].y)
	if b == null:
		t.check(false, "farm placed")
		return
	_raise(c, b, 2)
	var said := "\n".join(ColonyHud.building_lines(s, b))
	t.check(said.contains("Fields 18: "), "window L2: " + said)
	_raise(c, b, 4)
	said = "\n".join(ColonyHud.building_lines(s, b))
	print("FARMLV window L4: %s" % said.replace("\n", " | "))
	t.check(said.contains("Grows indoors: no fields") and not said.contains("Fields 0"), "window L4: " + said)
	t.check(said.contains("Each worker: 2 food every 20 s"), "window L4 says the pace: " + said)
	# Two researches of a stage that is shut: the card asks for the stage once.
	c.tech.sandbox = false
	c.tech.chartered = false
	var asks := []
	for row in LevelsPanel.checklist(c, b, 4):
		asks.append(String(row[0]))
	t.check(Levels.gate_techs("farm", 4).size() == 2 and asks.count("Stage 4 open (sign the town charter)") == 1, "the stage is asked for once: " + ", ".join(asks))
