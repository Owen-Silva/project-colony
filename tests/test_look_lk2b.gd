extends RefCounted
## Look-lk2b: every night window band lights only real glass. grade.gdshader makes a pixel of a lit building
## emissive when it lies within 4 art px of a band and its chromaticity is within win_tol of FIRE[2..4] (0.07 at
## 1x, 0.12 zoomed out); its halo taps reach 4 px further. Bands are the bbox of all the glass, so they span the
## roof and walls between windows: before lk2b, 20 of 46 bands lit thatch, canvas, sandstone or brass as if it
## were glass. buildings.gd _glass_safe now swaps those tones for palette.gd's night-safe twins (*_GS).

const P = preload("res://game/art/palette.gd")
const Art = preload("res://game/art/art.gd")
const B = preload("res://game/art/recipes/buildings.gd")

## Bands drawn by recipes outside this lane (game/art/recipes/civic.gd): their band and 4 px reach must be clean
## like every other, but the halo-taps check (the next 4 px out) only reports them. The town hall's clock (brass
## rim, canvas face) sits there; it gets a soft glow edge, never a lit pixel.
const HALO_OTHERS := ["building/town_hall"]

static var _gc := {}

## grade.gdshader glass() at tolerance `tol` (cached per colour: the scans below see a few hundred tones).
static func _glass(c: Color, tol: float) -> float:
	if c.a < 0.5:
		return 0.0
	var key: int = c.to_rgba32() * 1000 + int(tol * 1000.0)
	if _gc.has(key):
		return _gc[key]
	var n := Vector3(c.r, c.g, c.b) / maxf(c.r, 0.05)
	var d := 9.0
	for k: Color in [P.FIRE[2], P.FIRE[3], P.FIRE[4]]:
		d = minf(d, n.distance_to(Vector3(k.r, k.g, k.b) / k.r))
	var g := (1.0 - smoothstep(tol * 0.6, tol, d)) * smoothstep(0.30, 0.55, c.r)
	_gc[key] = g
	return g

static func _is_glass(c: Color) -> bool:
	var w := c.to_rgba32() | 0xff
	return c.a > 0.5 and (w == (P.FIRE[2].to_rgba32() | 0xff) or w == (P.FIRE[3].to_rgba32() | 0xff)
		or w == (P.FIRE[4].to_rgba32() | 0xff))

## [real glass px in the band, false glass in the band at 0.07, at 0.12, false glass within the 4 px emissive
## reach (0.12), any glow (> 0.05) left within the 8 px halo reach].
static func _scan(im: Image, o: Vector2i, band: Rect2i) -> Array:
	var st := [0, 0, 0, 0, 0]
	var r := Rect2i(band.position + o, band.size)
	var full := Rect2i(Vector2i.ZERO, im.get_size())
	var near := r.grow(8).intersection(full)
	var reach := r.grow(4)
	for y in range(near.position.y, near.end.y):
		for x in range(near.position.x, near.end.x):
			var c := im.get_pixel(x, y)
			if c.a < 0.5:
				continue
			var p := Vector2i(x, y)
			if _is_glass(c):
				if r.has_point(p):
					st[0] += 1
				continue
			var g12 := _glass(c, 0.12)
			if r.has_point(p):
				if _glass(c, 0.07) > 0.3:
					st[1] += 1
				if g12 > 0.3:
					st[2] += 1
			if reach.has_point(p) and g12 > 0.3:
				st[3] += 1
			if g12 > 0.05 or _glass(c, 0.07) > 0.05:
				st[4] += 1
	return st

func test_look_lk2b_every_band_lights_only_glass(t) -> void:
	var s = Art.get_set()
	var names: Array = s.windows.keys()
	names.sort()
	t.check(names.size() >= 46, "every lit building registers a band (%d)" % names.size())
	var leaking := 0
	for name: String in names:
		var band: Rect2i = s.windows[name]
		var st := _scan(s.images[name], s.origins[name], band)
		t.check(st[0] > 0, "%s band still holds lit glass (%d px)" % [name, st[0]])
		t.check(st[1] == 0 and st[2] == 0, "%s band lights no wall or roof (%d px at 0.07, %d at 0.12)" % [name, st[1], st[2]])
		t.check(st[3] == 0, "%s lights nothing in the 4 px reach round its band (%d px)" % [name, st[3]])
		if HALO_OTHERS.has(name):
			print("    look-lk2b: %s (not this lane's recipe) halo reach %d px glass-like" % [name, st[4]])
		else:
			t.check(st[4] == 0, "%s leaves nothing glass-like in the 8 px halo reach (%d px)" % [name, st[4]])
		if st[1] + st[2] + st[3] > 0 or (st[4] > 0 and not HALO_OTHERS.has(name)):
			leaking += 1
	print("    look-lk2b: %d bands, %d with false glass" % [names.size(), leaking])

## Every palette tone the glass test would take (other than the glass itself) has a twin, and every twin is
## night-safe at both tolerances and close to its tone (the same material by day).
func test_look_lk2b_twins_cover_every_glass_tone(t) -> void:
	var pairs := B._glass_safe_pairs()
	var from := {}
	for k in range(0, pairs.size(), 2):
		from[pairs[k]] = pairs[k + 1]
	var pal: Dictionary = (load("res://game/art/palette.gd") as Script).get_script_constant_map()
	for nm in pal:
		var ramp = pal[nm]
		# lv-port: KEYED holds the level art's reserved lit colours (LIT, NEON, BEACON); they glow by design, like FIRE.
		if not (ramp is Array) or String(nm) == "FIRE" or String(nm) == "KEYED" or String(nm).ends_with("_GS"):
			continue
		for c in ramp:
			if c is Color and _glass(c, 0.12) > 0.05:
				t.check(from.has(B._word(c)), "%s tone #%s has a night-safe twin" % [nm, (c as Color).to_html(false)])
	for k in range(0, pairs.size(), 2):
		var a := _color(pairs[k])
		var b := _color(pairs[k + 1])
		t.check(_glass(b, 0.12) == 0.0 and _glass(b, 0.07) == 0.0, "twin #%s never reads as glass" % b.to_html(false))
		var dm := maxi(absi(a.r8 - b.r8), maxi(absi(a.g8 - b.g8), absi(a.b8 - b.b8)))
		t.check(dm <= 28, "twin #%s stays within 28 levels of #%s (%d)" % [b.to_html(false), a.to_html(false), dm])

static func _color(w: int) -> Color:
	return Color8(w & 0xff, (w >> 8) & 0xff, (w >> 16) & 0xff, 255)

## A sprite with nothing glass-like near its band is left byte-for-byte; one with thatch by the window gets
## the twin everywhere (no seam), and its glass is untouched.
func test_look_lk2b_glass_safe_swaps_only_when_needed(t) -> void:
	var clean := Image.create(40, 40, false, Image.FORMAT_RGBA8)
	clean.fill_rect(Rect2i(4, 4, 30, 30), P.STONE[2])
	clean.fill_rect(Rect2i(10, 10, 4, 4), P.FIRE[3])
	clean.fill_rect(Rect2i(0, 36, 40, 4), P.THATCH[2])   # far from the band: no reason to touch the sprite
	var before := clean.get_data()
	B._glass_safe(clean, Vector2i(20, 39), B._window_band(clean, Vector2i(20, 39)))
	t.check(clean.get_data() == before, "a sprite with clean surroundings is left as drawn")
	var lit := Image.create(40, 40, false, Image.FORMAT_RGBA8)
	lit.fill_rect(Rect2i(4, 4, 30, 30), P.THATCH[2])
	lit.fill_rect(Rect2i(10, 10, 4, 4), P.FIRE[3])
	var o := Vector2i(20, 39)
	var band := B._window_band(lit, o)
	B._glass_safe(lit, o, band)
	t.check(lit.get_pixel(12, 12).is_equal_approx(P.FIRE[3]), "the glass keeps its colour")
	t.check(lit.get_pixel(30, 30).is_equal_approx(P.THATCH_GS[2]), "thatch far from the window gets the twin too (no seam)")
	t.check(lit.get_pixel(15, 12).is_equal_approx(P.THATCH_GS[2]), "thatch by the window is night-safe")
	t.check(B._window_band(lit, o) == band, "the swap leaves the band where it was")
