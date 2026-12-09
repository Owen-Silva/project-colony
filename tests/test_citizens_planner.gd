extends RefCounted
## Lane CIT-LAND: the site planner (sim/citizens/planner.gd) with land.gd on the host stub (CITIZENS_CONTRACT.md
## sections 3 and 5). No facade: the test plays the households, placing each answer with host.cit_place.
## Golden layouts: GOLDEN is empty until the lead pins it from a first run ("GOLDEN pin me: seed N hash H" lines).

const Defs = preload("res://sim/defs.gd")
const DefsCit = preload("res://sim/citizens/defs_cit.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const Land = preload("res://sim/citizens/land.gd")
const Planner = preload("res://sim/citizens/planner.gd")

const GOLDEN := {1: 3597905224, 2: 3890237208, 3: 2765152067}   # seed -> ascii.hash(); pinned 12-08 from cloud run 48209664835 (lane cit1)
const ASCII_HALF := 24

var host = null
var land = null
var planner = null
var tick := 1000                   # clear of an econ slot guard at the start
# budget watch (every step this file makes goes through _step)
var max_full_per_tick := 0
var min_full_gap := 1 << 30
var full_on_slot := 0
var max_cheap := 0
var _last_full_tick := -100000

func _fresh(sd: int, opts: Dictionary) -> void:
	host = HostStub.new(sd, 1, opts)
	land = Land.new()
	land.setup(host)
	planner = Planner.new()
	planner.setup(host, land)
	tick = 1000
	max_full_per_tick = 0
	min_full_gap = 1 << 30
	full_on_slot = 0
	max_cheap = 0
	_last_full_tick = -100000

func _step() -> void:
	tick += 1
	var before: int = host.full_checks
	planner.step(tick)
	var n: int = host.full_checks - before
	max_full_per_tick = maxi(max_full_per_tick, n)
	if n > 0:
		min_full_gap = mini(min_full_gap, tick - _last_full_tick)
		_last_full_tick = tick
		if tick % DefsCit.ECON_SLOT_TICKS <= DefsCit.ECON_SLOT_GUARD:
			full_on_slot += 1
	max_cheap = maxi(max_cheap, int(planner.cheap_last))

## Requests a site and steps until the answer ({} after 5000 ticks).
func _plan(hid: int, kind: String, home: Vector2i) -> Dictionary:
	planner.request(hid, kind, home, tick)
	for k in 5000:
		_step()
		var r: Dictionary = planner.result(hid)
		if not r.is_empty():
			return r
	return {}

## Plans and places; returns the building id (0 = no site or refused).
func _plan_place(hid: int, kind: String, home: Vector2i) -> int:
	var r := _plan(hid, kind, home)
	if r.is_empty() or not bool(r.get("ok", false)):
		return 0
	return int(host.cit_place(kind, int(r["x"]), int(r["y"]), hid))

func _size(kind: String) -> Vector2i:
	var s: Vector2i = Defs.bdef(kind)["size"]
	return s

## Lowest distance (Chebyshev) from the footprint to a path or road tile, up to lim (lim + 1 = none).
func _path_dist(x: int, y: int, sz: Vector2i, lim: int) -> int:
	for d in range(1, lim + 1):
		for ty in range(y - d, y + sz.y + d):
			for tx in range(x - d, x + sz.x + d):
				if int(host.cit_road(tx, ty)) > 0:
					return d
	return lim + 1

## "" when the 1-tile ring round the footprint of building bid holds no other building, else what broke.
func _gap_error(bid: int) -> String:
	var b: Dictionary = host.cit_building(bid)
	var x: int = int(b["x"])
	var y: int = int(b["y"])
	var sz := _size(str(b["kind"]))
	for ty in range(y - 1, y + sz.y + 1):
		for tx in range(x - 1, x + sz.x + 1):
			var o: int = host.cit_blocked(tx, ty)
			if o != 0 and o != bid:
				return "building %d at (%d,%d) touches %d" % [bid, x, y, o]
	return ""

func _on_path(bid: int) -> bool:
	var b: Dictionary = host.cit_building(bid)
	var sz := _size(str(b["kind"]))
	for oy in sz.y:
		for ox in sz.x:
			if int(host.cit_road(int(b["x"]) + ox, int(b["y"]) + oy)) > 0:
				return true
	return false

# --- (a) frontage -----------------------------------------------------------------------------------------------------

func test_citizens_planner_homes_front_the_path(t) -> void:
	_fresh(1, {"path": true})
	var c: Vector2i = host.cit_center()
	var ids: Array = []
	var reasons: Array = []
	for i in 6:
		var r := _plan(i + 1, "shelter", c)
		t.check(bool(r.get("ok", false)), "home %d sited: %s" % [i + 1, r])
		if not bool(r.get("ok", false)):
			return
		reasons.append(str(r["reason"]))
		var bid: int = host.cit_place("shelter", int(r["x"]), int(r["y"]), i + 1)
		t.check(bid > 0, "home %d placed at (%d,%d)" % [i + 1, int(r["x"]), int(r["y"])])
		if bid > 0:
			ids.append(bid)
	var fronting := 0
	for bid in ids:
		var b: Dictionary = host.cit_building(int(bid))
		if _path_dist(int(b["x"]), int(b["y"]), _size("shelter"), 2) <= 2:
			fronting += 1
		t.check(_gap_error(int(bid)) == "", _gap_error(int(bid)))
		t.check(not _on_path(int(bid)), "home %d not on the path" % int(bid))
	t.check(fronting >= 4, "%d of 6 homes front the path" % fronting)
	t.check(str(reasons[0]).begins_with("home: fronts the path"), "reason: %s" % reasons[0])
	print("planner frontage reasons: %s" % [reasons])
	print(host.ascii(c.x + 8, c.y + 4, 14))

# --- (b) rings ------------------------------------------------------------------------------------------------------

func test_citizens_planner_homes_ring_the_centre(t) -> void:
	_fresh(2, {})
	var c: Vector2i = host.cit_center()
	var ids: Array = []
	for i in 6:
		var bid := _plan_place(i + 1, "shelter", c)
		t.check(bid > 0, "home %d sited and placed" % (i + 1))
		if bid > 0:
			ids.append(bid)
	var sz := _size("shelter")
	for bid in ids:
		var b: Dictionary = host.cit_building(int(bid))
		var x: int = int(b["x"])
		var y: int = int(b["y"])
		var far := maxi(maxi(absi(x - c.x), absi(x + sz.x - 1 - c.x)), maxi(absi(y - c.y), absi(y + sz.y - 1 - c.y)))
		t.check(far <= DefsCit.PLAN_HOME_RING_MAX + sz.x - 1, "home %d within %d of the centre (%d)" % [int(bid),
			DefsCit.PLAN_HOME_RING_MAX + sz.x - 1, far])
		t.check(_gap_error(int(bid)) == "", _gap_error(int(bid)))
	t.check(ids.size() == 6, "six homes: %d" % ids.size())

# --- (c) Reserve ----------------------------------------------------------------------------------------------------

func test_citizens_planner_never_in_a_reserve(t) -> void:
	_fresh(3, {"path": true})
	var c: Vector2i = host.cit_center()
	land.paint(c.x - 10, c.y - 10, c.x + 10, c.y + 10, DefsCit.Zone.RESERVE)
	t.check(land.zone_at(c.x + 3, c.y + 2) == DefsCit.Zone.RESERVE, "painted")
	var placed := 0
	for i in 4:
		var r := _plan(i + 1, "shelter", c)
		if not bool(r.get("ok", false)):
			continue
		var x: int = int(r["x"])
		var y: int = int(r["y"])
		var inside := false
		for oy in 2:
			for ox in 2:
				if land.zone_at(x + ox, y + oy) == DefsCit.Zone.RESERVE:
					inside = true
		t.check(not inside, "home %d at (%d,%d) outside the Reserve" % [i + 1, x, y])
		if host.cit_place("shelter", x, y, i + 1) > 0:
			placed += 1
	t.check(placed >= 3, "homes still found room outside the Reserve: %d" % placed)
	land.paint(c.x - 10, c.y - 10, c.x + 10, c.y + 10, DefsCit.Zone.OPEN)
	t.check(land.zone_at(c.x + 3, c.y + 2) == DefsCit.Zone.OPEN, "Open erases")

# --- (d) farm and woodcutter ----------------------------------------------------------------------------------------

func test_citizens_planner_farm_on_soil_woodcutter_by_forest(t) -> void:
	_fresh(3, {})
	var c: Vector2i = host.cit_center()
	var spot: Vector2i = host.free_spot("shelter", c + Vector2i(5, 5))
	var hb: int = host.place_done("shelter", spot.x, spot.y, 1)
	t.check(hb > 0, "fixture home placed at %s" % [spot])
	var home := spot
	var r := _plan(1, "farm", home)
	t.check(bool(r.get("ok", false)), "farm sited: %s" % [r])
	if bool(r.get("ok", false)):
		var x: int = int(r["x"])
		var y: int = int(r["y"])
		var soil := true
		for oy in 2:
			for ox in 2:
				var tt: int = host.cit_terrain(x + ox, y + oy)
				if tt != Defs.Terrain.GRASS and tt != Defs.Terrain.DIRT and tt != Defs.Terrain.FARMLAND:
					soil = false
		t.check(soil, "farm on soil at (%d,%d)" % [x, y])
		t.check(maxi(absi(x - home.x), absi(y - home.y)) <= 21, "farm near home")
		t.check(str(r["reason"]).begins_with("farm: on soil"), "reason: %s" % r["reason"])
		t.check(host.cit_place("farm", x, y, 1) > 0, "farm placed")
	var w := _plan(1, "woodcutter", home)
	t.check(bool(w.get("ok", false)), "woodcutter sited: %s" % [w])
	if bool(w.get("ok", false)):
		var x2: int = int(w["x"])
		var y2: int = int(w["y"])
		var trees := 0
		for ty in range(y2 - 10, y2 + 12):
			for tx in range(x2 - 10, x2 + 12):
				if int(host.cit_terrain(tx, ty)) == Defs.Terrain.FOREST:
					trees += 1
		t.check(trees >= Defs.GATHER_MIN_TILES, "woodcutter has %d trees in reach" % trees)
		t.check(maxi(absi(x2 - home.x), absi(y2 - home.y)) <= DefsCit.PLAN_PATCH_RADIUS + 12, "woodcutter near home")
		t.check(str(w["reason"]).begins_with("woodcutter: densest forest"), "reason: %s" % w["reason"])
	print("planner: %s / %s" % [r.get("reason", ""), w.get("reason", "")])

# --- (e) budget -----------------------------------------------------------------------------------------------------

func test_citizens_planner_budget(t) -> void:
	_fresh(1, {"path": true})
	var c: Vector2i = host.cit_center()
	tick = 700                     # the confirms run across the econ slot at 750..762
	var done := 0
	for rnd in 3:
		for i in 5:
			planner.request(i + 1, "shelter" if i < 4 else "farm", c, tick)
		var guard := 0
		while planner.pending() > 0 and guard < 4000:
			_step()
			guard += 1
		for i in 5:
			var r: Dictionary = planner.result(i + 1)
			if bool(r.get("ok", false)):
				done += 1
				host.cit_place(str(r["kind"]), int(r["x"]), int(r["y"]), i + 1)
	t.check(done >= 10, "searches finished: %d" % done)
	t.check(max_full_per_tick <= 1, "at most one full check a tick: %d" % max_full_per_tick)
	t.check(min_full_gap >= DefsCit.PLAN_FULL_EVERY, "full checks %d+ ticks apart: %d" % [DefsCit.PLAN_FULL_EVERY, min_full_gap])
	t.check(full_on_slot == 0 and int(planner.full_on_slot) == 0, "no full check on an econ slot tick")
	t.check(max_cheap <= DefsCit.PLAN_CHEAP_PER_TICK and int(planner.cheap_max) <= DefsCit.PLAN_CHEAP_PER_TICK,
		"cheap checks <= %d a tick: %d" % [DefsCit.PLAN_CHEAP_PER_TICK, max_cheap])
	t.check(int(planner.full_calls) > 0, "the planner made full checks: %d" % int(planner.full_calls))

# --- (f, g) determinism and golden layouts --------------------------------------------------------------------------

## Six households: a home each, then household 1 adds a farm and a woodcutter near its home.
func _layout(sd: int) -> String:
	_fresh(sd, {"path": true})
	var c: Vector2i = host.cit_center()
	var first := 0
	for i in 6:
		var bid := _plan_place(i + 1, "shelter", c)
		if first == 0:
			first = bid
	var home := c
	if first > 0:
		var b: Dictionary = host.cit_building(first)
		home = Vector2i(int(b["x"]), int(b["y"]))
	_plan_place(1, "farm", home)
	_plan_place(1, "woodcutter", home)
	_plan_place(2, "forager", home)
	return host.ascii(c.x, c.y, ASCII_HALF)

func test_citizens_planner_determinism(t) -> void:
	var a := _layout(1)
	var b := _layout(1)
	t.check(a == b, "same seed, same layout")
	# Planned homes are placed as sites, which ascii() draws lowercase ("h"); count both.
	var homes := a.count("H") + a.count("h")
	t.check(homes >= 6 * 4, "six homes drawn: %d H/h" % homes)

func test_citizens_planner_golden_layouts(t) -> void:
	for sd in [1, 2, 3]:
		var s := _layout(int(sd))
		var h := s.hash()
		print("GOLDEN seed %d\n%s" % [int(sd), s])
		if GOLDEN.is_empty():
			print("GOLDEN pin me: seed %d hash %d" % [int(sd), h])
		else:
			t.check(GOLDEN.has(sd) and int(GOLDEN[sd]) == h, "golden layout seed %d: hash %d" % [int(sd), h])
	t.check(true, "golden layouts printed")

# --- Save mid-search ------------------------------------------------------------------------------------------------

func test_citizens_planner_save_mid_search(t) -> void:
	_fresh(2, {"path": true})
	var c: Vector2i = host.cit_center()
	planner.request(1, "shelter", c, tick)
	planner.request(2, "farm", c, tick)
	for k in 9:
		_step()
	var saved: Dictionary = JSON.parse_string(JSON.stringify(planner.to_save()))
	var p2 = Planner.new()
	p2.setup(host, land)
	p2.from_save(saved)
	t.check(p2.canonical() == planner.canonical(), "canonical survives the round trip")
	var got1: Array = []
	var got2: Array = []
	for k in 3000:
		tick += 1
		planner.step(tick)
		p2.step(tick)
		if planner.pending() == 0 and p2.pending() == 0:
			break
	for hid in [1, 2]:
		got1.append(planner.result(int(hid)))
		got2.append(p2.result(int(hid)))
	t.check(got1 == got2, "a search saved mid-way ends the same: %s vs %s" % [got1, got2])
	t.check(bool(got1[0].get("ok", false)), "the home was found: %s" % [got1[0]])
	planner.request(3, "shelter", c, tick)
	planner.cancel(3)
	t.check(planner.pending() == 0 and planner.result(3).is_empty(), "cancel drops a search")

## Lane cit-perf: a save from before the warm parts (33 planner scalars, no `_warm`) still loads: the candidate under
## its full check redoes its warm parts (the stub has none to do), and the search ends as the unsaved one does.
func test_citizens_planner_old_save_loads(t) -> void:
	_fresh(2, {"path": true})
	var c: Vector2i = host.cit_center()
	planner.request(1, "shelter", c, tick)
	planner.request(2, "farm", c, tick)
	planner.request(3, "forager", c, tick)
	planner.request(4, "shelter", c, tick)
	var k := 0
	while int(planner._warm) == 0 and k < 3000:
		_step()
		k += 1
	t.check(int(planner._warm) > 0, "the search reached a candidate with warm parts done (%d ticks)" % k)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(planner.to_save()))
	t.check(saved["st"].size() == 34, "a save holds 34 planner scalars (%d)" % saved["st"].size())
	saved["st"] = saved["st"].slice(0, 33)
	var p2 = Planner.new()
	p2.setup(host, land)
	p2.from_save(saved)
	t.check(int(p2._warm) == 0, "an old save loads with no warm parts done")
	var a: Array = planner.canonical()
	var b: Array = p2.canonical()
	var at := 1 + 5 * int(a[0]) + 33
	a.remove_at(at)
	b.remove_at(at)
	t.check(a == b, "everything else survives the old save")
	var got1: Array = []
	var got2: Array = []
	for j in 6000:
		tick += 1
		planner.step(tick)
		p2.step(tick)
		if planner.pending() == 0 and p2.pending() == 0:
			break
	for hid in [1, 2, 3, 4]:
		got1.append(planner.result(int(hid)))
		got2.append(p2.result(int(hid)))
	t.check(got1 == got2 and not got1[3].is_empty(), "the old save's search ends the same: %s vs %s" % [got1, got2])

# --- Land ------------------------------------------------------------------------------------------------------------

func test_citizens_land_trails_and_value(t) -> void:
	_fresh(1, {"path": true})
	var c: Vector2i = host.cit_center()
	for k in DefsCit.TRAIL_WORN:
		land.walked(c.x - 3, c.y - 6)
	t.check(land.trail(c.x - 3, c.y - 6) == DefsCit.TRAIL_WORN, "worn: %d" % land.trail(c.x - 3, c.y - 6))
	t.check(land.trail(c.x + 5000, c.y) == 0, "outside the radius reads 0")
	land.walked(c.x + 5000, c.y)       # ignored, no error
	for k in 400:
		land.walked(c.x - 4, c.y - 6)
	t.check(land.trail(c.x - 4, c.y - 6) == DefsCit.TRAIL_MAX, "capped at TRAIL_MAX")
	# A full decay sweep takes one wear off every tile.
	var rad: int = host.cit_radius()
	var tiles := (2 * rad + 1) * (2 * rad + 1)
	var sweeps := (tiles + DefsCit.TRAIL_DECAY_PER_TICK - 1) / DefsCit.TRAIL_DECAY_PER_TICK
	for k in sweeps:
		land.step(k)
	t.check(land.trail(c.x - 3, c.y - 6) == DefsCit.TRAIL_WORN - 1, "decayed by one a sweep: %d" % land.trail(c.x - 3, c.y - 6))
	# Value: after a full refresh, a cell on the path near the centre beats a far, empty one.
	for k in 400:
		land.step(k)
	var near_path: int = land.value_at(c.x + 6, c.y)
	var far: int = land.value_at(c.x - 40, c.y - 40)
	t.check(near_path > far, "path near the centre %d > far corner %d" % [near_path, far])
	t.check(near_path <= 100 and far >= 0, "value in 0..100")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(land.to_save()))
	var l2 = Land.new()
	l2.setup(host)
	l2.from_save(saved)
	t.check(l2.trail(c.x - 4, c.y - 6) == land.trail(c.x - 4, c.y - 6) and l2.value_at(c.x + 6, c.y) == near_path,
		"land round-trips")
	t.check(l2.canonical() == land.canonical(), "land canonical (value sweep included) survives the round trip")
