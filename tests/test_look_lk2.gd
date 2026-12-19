extends RefCounted
## Look-lk2: industry, power and outpost art raised (recipes/industry.gd + recipes/outpost.gd). View only: no sim
## or save state. Auto-discovered by tests/run_tests.gd. Writes nothing to disk.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const IA = preload("res://game/art/recipes/industry.gd")
const OP = preload("res://game/art/recipes/outpost.gd")

const SEED := 20261205   # game/art/art.gd ART_SEED
## Canvas of every kind this lane redrew: unchanged by look-lk2 (footprints, origins and anchors ride on them).
const CANVAS := {
	"research_hut": Vector2i(72, 98), "mine": Vector2i(72, 98), "smelter": Vector2i(72, 98),
	"well": Vector2i(40, 57), "smithy": Vector2i(72, 98), "powder_mill": Vector2i(72, 98),
	"coal_generator": Vector2i(72, 98), "power_pole": Vector2i(40, 69), "wind_turbine": Vector2i(40, 105),
	"machine_shop": Vector2i(104, 141), "arsenal": Vector2i(104, 141), "steel_mill": Vector2i(104, 153),
	"refinery": Vector2i(104, 153), "oil_pump": Vector2i(72, 98), "engine_works": Vector2i(104, 141),
	"arms_factory": Vector2i(136, 145), "vehicle_factory": Vector2i(136, 169), "vehicle_depot": Vector2i(104, 165),
	"outpost": Vector2i(72, 98), "outpost.m": Vector2i(72, 98),
}

static var _set = null

static func _art():
	if _set == null:
		var t0 := Time.get_ticks_msec()
		_set = ArtSet.new()
		IA.build(_set, SEED)
		IA.build_workshops(_set, SEED)
		OP.build(_set, SEED)
		print("    look-lk2: industry + workshops + outpost built in %d ms" % (Time.get_ticks_msec() - t0))
	return _set

static func _same(a: Color, b: Color) -> bool:
	return a.a > 0.5 and (a.to_rgba32() | 0xff) == (b.to_rgba32() | 0xff)

static func _count(im: Image, ramp: Array) -> Array:
	var per := []
	per.resize(ramp.size())
	per.fill(0)
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a < 0.5:
				continue
			for i in ramp.size():
				if _same(c, ramp[i]):
					per[i] += 1
					break
	return per

## grade.gdshader glass() at tolerance `tol` (0.07 at 1x, 0.12 zoomed out: night_overlay.gd).
static func _glass(c: Color, tol: float) -> float:
	if c.a < 0.5:
		return 0.0
	var n := Vector3(c.r, c.g, c.b) / maxf(c.r, 0.05)
	var d := 9.0
	for k: Color in [P.FIRE[2], P.FIRE[3], P.FIRE[4]]:
		d = minf(d, n.distance_to(Vector3(k.r, k.g, k.b) / k.r))
	return (1.0 - smoothstep(tol * 0.6, tol, d)) * smoothstep(0.30, 0.55, c.r)

func test_look_lk2_canvases_kept(t) -> void:
	var s = _art()
	for k: String in CANVAS:
		var name := "building/" + k
		t.check(s.images.has(name), name + " is built")
		if s.images.has(name):
			t.check((s.images[name] as Image).get_size() == CANVAS[k], "%s keeps its %s canvas" % [name, CANVAS[k]])

func test_look_lk2_old_kinds_light_their_windows(t) -> void:
	var s = _art()
	for k: String in IA.OLD_WINDOWS:
		var name := "building/" + k
		t.check(s.windows.has(name), name + " registers a night window band")
		var r: Rect2i = s.windows.get(name, Rect2i())
		var im: Image = s.images[name]
		var o: Vector2i = s.origins[name]
		t.check(r.size.x >= 2 and r.size.y >= 2, "%s window band is a real area (%s)" % [name, r])
		t.check(Rect2i(-o, im.get_size()).encloses(r), "%s window band lies on its canvas (%s)" % [name, r])
	t.check(not s.windows.has("building/powder_mill"), "the powder mill stays dark (no flame near powder)")
	var sr: Rect2i = s.windows.get("building/smithy", Rect2i())
	var area: Rect2i = IA.WINDOW_AREA["smithy"]
	t.check(Rect2i(area.position - s.origins["building/smithy"], area.size).encloses(sr),
		"the smithy band covers its window only (%s), not the hearth and the sandstone between" % sr)

## Inside a window band only the FIRE glass may read as glass to grade.gdshader, at 1x and zoomed out: any other
## colour that does (lit sandstone, brass, parchment) would glow at night as if it were a window.
func test_look_lk2_window_bands_hold_only_glass(t) -> void:
	var s = _art()
	var names := []
	for k: String in IA.OLD_WINDOWS:
		names.append("building/" + k)
	names.append_array(["building/outpost", "building/outpost.m"])
	for name: String in names:
		if not s.windows.has(name):
			continue
		var r: Rect2i = s.windows[name]
		var im: Image = s.images[name]
		var o: Vector2i = s.origins[name]
		var leak := 0
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				var c := im.get_pixel(o.x + x, o.y + y)
				if c.a < 0.5 or _same(c, P.FIRE[2]) or _same(c, P.FIRE[3]) or _same(c, P.FIRE[4]):
					continue
				if _glass(c, 0.12) > 0.3:
					leak += 1
		t.check(leak == 0, "%s window band holds no false glass (%d px)" % [name, leak])

func test_look_lk2_ramps(t) -> void:
	var bs: Array = IA._brick_shade()
	var sl: Array = IA._stone_lite()
	t.check(bs.size() == 5 and sl.size() == 5, "masonry ramps have 5 tones")
	for c: Color in bs:
		t.check(P.BRICK.has(c), "_brick_shade tones come from P.BRICK")
	for c: Color in sl:
		t.check(P.STONE.has(c), "_stone_lite tones come from P.STONE")
	t.check(sl[3] != sl[2] and bs[3] != bs[2], "the lit brick tone differs from the mid tone (not a flat ramp)")

func test_look_lk2_smithy_slate_and_brick(t) -> void:
	var s = _art()
	var im: Image = s.images["building/smithy"]
	var slate := _count(im, P.SLATE)
	var used := 0
	var total := 0
	for n: int in slate:
		total += n
		used += 1 if n > 0 else 0
	t.check(total >= 150, "the smithy roof is slate (%d px)" % total)
	t.check(used >= 3, "the slate roof uses a 3+ tone ramp (%d tones)" % used)
	var brick := _count(im, P.BRICK)
	t.check(brick[1] + brick[2] + brick[3] >= 40, "the smithy stack and hearth are brick (%s)" % [brick])

func test_look_lk2_outpost_logs_pales_pelt(t) -> void:
	var s = _art()
	var im: Image = s.images["building/outpost"]
	var bark := _count(im, P.BARK)
	t.check(bark[1] + bark[2] + bark[3] >= 300, "the palisade stakes keep their bark (%s)" % [bark])
	var wood := _count(im, P.WOOD)
	t.check(wood[4] >= 20, "the storehouse logs are peeled (lit WOOD[4] crowns: %d px)" % wood[4])
	var hide := _count(im, P.LEATHER)
	t.check(hide[2] >= 20, "the laced pelt shows (%d px of hide)" % hide[2])
	var flag_clear := true
	for y in range(0, 20):
		for x in range(58, 72):
			if _same(im.get_pixel(x, y), P.BRASS[4]):
				flag_clear = false
	t.check(flag_clear, "no BRASS[4] next to the outpost flag")

func test_look_lk2_mesh_cache_same_pixels(t) -> void:
	var want := Px.img(72, 98)
	for xx in range(6, 67):
		for yy in range(37, 52):
			if (xx + yy) % 4 == 0 or (xx - yy + 400) % 4 == 0:
				Px.put(want, xx, yy, P.METAL[2])
	var got := Px.img(72, 98)
	got.blend_rect(OP._mesh(), Rect2i(0, 0, 61, 15), Vector2i(6, 37))
	t.check(Px.digest(got) == Px.digest(want), "the cached depot mesh lays the same pixels as the per-pixel loop")
	t.check(OP._mesh() == OP._mesh(), "the depot mesh is built once")

func test_look_lk2_rock_cracks(t) -> void:
	var body := [10, 90, 20, 50, 50, 45, 62, 90]
	var top := [20, 50, 35, 44, 50, 45, 40, 56, 22, 58]
	var side := [50, 45, 62, 90, 52, 90]
	var plain := B._canvas(2, 2, B.R2)
	IA._rock(plain, body, top, side)
	var cracked := B._canvas(2, 2, B.R2)
	IA._rock(cracked, body, top, side, [30, 70, 34, 78, 1])
	t.check(Px.digest(plain) != Px.digest(cracked), "_rock draws its cracks")
	t.check(_same(cracked.get_pixel(30, 70), P.MOUNTAIN[1]), "a crack is a MOUNTAIN[1] groove")
	t.check(_same(cracked.get_pixel(31, 71), P.MOUNTAIN[3]) or _same(cracked.get_pixel(32, 72), P.MOUNTAIN[3]),
		"with a lit MOUNTAIN[3] lip under it")
