extends RefCounted
## Biome sample: TUNDRA / TAIGA (start planet). Snow with sedge and lichen tundra showing through,
## snow-laden pines (the game's pine tiers with a second, smaller snow skirt on each tier: its drooping
## fingers read as clumps of snow), cloudberry bushes (food), a lichen-crusted snowy boulder (stone),
## caribou (grazing / alert), a snowy ridge with a real cliff face (the panel's mountain char) and a
## frozen pond (the game's ice ground). Blowing snow is a few unlit dashes in the "over" layer.
## Same hand as plants.gd / characters.gd: reuses their helpers, top-left light, one INK outline.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Chars = preload("res://game/art/recipes/characters.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")
const CLEAR := Color(0, 0, 0, 0)

# --- New ramps (a later lane moves these into palette.gd) -----------------------------------------
const SNOW := [Color("#4b578e"), Color("#7689c4"), Color("#a8bce4"), Color("#d5e3f4"), Color("#f6f6f0")]
const TUNDRA_GRASS := [Color("#2c3a40"), Color("#4b5c4a"), Color("#74824f"), Color("#a3a661"), Color("#d2c98a")]
const TUNDRA_LEAF := [Color("#1b2f37"), Color("#2a4c45"), Color("#45704e"), Color("#73985a"), Color("#b0c47c")]
const LICHEN := [Color("#7a3f2e"), Color("#b8663a"), Color("#e09a4a"), Color("#f4cf7a")]
const CLOUDBERRY := [Color("#6b2a22"), Color("#bd552c"), Color("#ef8f38"), Color("#ffd27a")]
const CARIBOU := [Color("#2b1f2e"), Color("#4a3438"), Color("#71533f"), Color("#9c7a58"), Color("#c6a57c")]
const CARIBOU_PALE := [Color("#7d7387"), Color("#b9afb0"), Color("#e4dccd"), Color("#fbf4e4")]
const ANTLER := [Color("#5a4636"), Color("#9b8162"), Color("#d4bf98"), Color("#f2e6c4")]

const CELL := Vector2i(46, 42)
const ORIGIN := Vector2i(20, 37)

static func build(s, seed: int) -> void:
	s.add_ground("tundra_snow", _snow(seed + 1))
	s.add_ground("tundra_moss", _moss(seed + 2))
	s.add_ground("tundra_highland", _highland(seed + 3))
	for n in 3:
		var t := _snow_pine(Px.rng(seed + 31, n), n, seed * 7 + n)
		s.add("bio/tundra/pine%d" % n, t["img"], t["origin"])
		var sh := Plants._shadow_sprite(t["sh"][0], t["sh"][1], t["sh"][2], 1.0)
		s.add("bio/tundra/pine%d.shadow" % n, sh["img"], sh["origin"])
	var cb := _cloudberry(seed + 40)
	s.add("bio/tundra/cloudberry", cb["img"], cb["origin"])
	var cbs := Plants._shadow_sprite(12.0, 4.5, 3.0, 0.0)
	s.add("bio/tundra/cloudberry.shadow", cbs["img"], cbs["origin"])
	var bsz := [[12.0, 9.0], [9.0, 6.5]]
	for n in 2:
		var b := _snow_rock(seed + 50 + n, bsz[n][0], bsz[n][1], n)
		s.add("bio/tundra/boulder%d" % n, b["img"], b["origin"])
		var bs := Plants._shadow_sprite(bsz[n][0] + 2.0, bsz[n][1] * 0.45 + 1.0, 3.0, 0.0)
		s.add("bio/tundra/boulder%d.shadow" % n, bs["img"], bs["origin"])
	s.add("bio/tundra/caribou_stand", _caribou(false), ORIGIN)
	s.add("bio/tundra/caribou_graze", _caribou(true), ORIGIN)
	for n in 3:
		var tf := _sedge(n)
		s.add("bio/tundra/sedge%d" % n, tf["img"], tf["origin"])
	for n in 3:
		var d := _drift(n)
		s.add("bio/tundra/drift%d" % n, d, Vector2i(d.get_width() / 2, d.get_height() / 2))

# --- Grounds ---------------------------------------------------------------------------------------

static func _snow(seed: int) -> Image:
	var sn := SNOW
	var g := TUNDRA_GRASS
	var im := Terrain._base(seed, [sn[3], sn[3], sn[3], sn[3]], [0.2, 0.5, 0.74], 12.0)
	# wind-packed drift ridges: a lit crest over a cool shadow line, gently stepped
	Terrain._scatter(im, seed, 9, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		var len := 5 + h % 4
		for i in len:
			var oy := -1 if i >= 2 and i < len - 1 else 0
			Terrain._wput(m, x + i, y + oy, sn[4])
			Terrain._wput(m, x + i, y + oy + 1, sn[2]))
	# sedge stalks poking through the snow
	Terrain._scatter(im, seed + 9, 16, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, g[3]); Terrain._wput(m, x, y + 1, g[2]); Terrain._wput(m, x + 2, y - 1, g[3])
		Terrain._wput(m, x + 2, y, g[2]); Terrain._wput(m, x + 1, y + 2, sn[1]); Terrain._wput(m, x + 2, y + 2, sn[2]))
	# rare sparkles
	Terrain._scatter(im, seed + 5, 11, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, P.WHITE))
	return im

static func _moss(seed: int) -> Image:
	var g := TUNDRA_GRASS
	var im := Terrain._base(seed, [g[1], g[2], g[2], g[3]], [0.16, 0.5, 0.86], 9.0)
	# sedge clumps (lit tips, shaded foot)
	Terrain._scatter(im, seed + 4, 5, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, g[3]); Terrain._wput(m, x + 1, y, g[4] if h % 3 == 0 else g[3])
		Terrain._wput(m, x - 1, y + 1, g[1]); Terrain._wput(m, x, y + 1, g[2]); Terrain._wput(m, x + 1, y + 1, g[1]))
	# orange crust lichen blots
	Terrain._scatter(im, seed + 7, 12, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		var l := LICHEN
		Terrain._wput(m, x, y, l[3]); Terrain._wput(m, x + 1, y, l[2]); Terrain._wput(m, x, y + 1, l[2])
		Terrain._wput(m, x + 1, y + 1, l[1])
		if h % 2 == 0:
			Terrain._wput(m, x + 2, y + 1, l[2]); Terrain._wput(m, x + 2, y + 2, l[0]))
	# old snow flecks in the hollows
	Terrain._scatter(im, seed + 11, 12, 0.25, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, SNOW[4]); Terrain._wput(m, x + 1, y, SNOW[3]); Terrain._wput(m, x, y + 1, SNOW[2])
		Terrain._wput(m, x + 1, y + 1, SNOW[1]))
	return im

## Snowy highland (the ridge plateau): grey rock with wind-scoured snow fields; each field has a lit
## upper lip and casts a 1 px shadow line onto the rock below it.
static func _highland(seed: int) -> Image:
	var mt := P.MOUNTAIN
	var im := Terrain._base(seed, [mt[2], mt[3], mt[3], mt[4]], [0.3, 0.62, 0.86], 9.0)
	var snow := Px.img(64, 64)
	for y in 64:
		for x in 64:
			var v := Px.noise(x, y, seed + 3, 16.0, 64) * 0.7 + Px.noise(x, y, seed + 4, 6.0, 64) * 0.3
			if v > 0.46:
				snow.set_pixel(x, y, SNOW[3])
	for y in 64:
		for x in 64:
			var here := snow.get_pixel(x, y).a > 0.5
			var up := snow.get_pixel(x, posmod(y - 1, 64)).a > 0.5
			var up2 := snow.get_pixel(x, posmod(y - 2, 64)).a > 0.5
			if here:
				im.set_pixel(x, y, SNOW[4] if not up else (SNOW[4] if not up2 and x % 3 != 0 else SNOW[3]))
			elif up:
				im.set_pixel(x, y, mt[0])
			elif up2:
				im.set_pixel(x, y, mt[1])
	# loose rock crumbs on the bare patches
	Terrain._scatter(im, seed, 9, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		if m.get_pixel(posmod(x, 64), posmod(y, 64)) != SNOW[3]:
			Terrain._wput(m, x, y, mt[4]); Terrain._wput(m, x + 1, y, mt[3]); Terrain._wput(m, x, y + 1, mt[1]))
	return im

# --- Plants ----------------------------------------------------------------------------------------

## The game's pine (plants.gd _pine) carrying snow: after each green tier, a smaller snow skirt on its
## upper slope. Upper tiers overlap the lower snow, so every tier reads as a loaded branch layer.
static func _snow_pine(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(110, 130)
	var tiers := 4 + (v % 2)
	var hw := 21.0 + r.randf_range(-1.0, 1.0) - v * 1.5
	var ch := 62.0 + r.randf_range(-2.0, 2.0) + v * 7.0
	var cx := 55.0
	var top := 6.0
	var gy := int(top + ch + 9.0)
	Plants._trunk(c, cx, int(top + ch * 0.6), gy, 5.0, 9.0, 0.0, sd, int(top + ch) + 2)
	var tl := ch / tiers
	var snow_hi := [SNOW[0], SNOW[1], SNOW[2], SNOW[3], SNOW[4]]
	for k in range(tiers - 1, -1, -1):
		var yb := top + tl * (k + 1)
		var yt := top if k == 0 else yb - tl * 1.75
		var wb := hw * (0.4 + 0.6 * float(k + 1) / tiers)
		var bias := lerpf(1.4, -1.2, float(k) / float(maxi(tiers - 1, 1)))
		Plants._tier(c, cx, yt, yb, wb, Plants.PINE_HI, bias, sd + k, true)
		Plants._tier(c, cx, yt, yb, wb, Plants.PINE_HI, bias, sd + k, false)
		var sb := yt + (yb - yt) * (0.62 if k == 0 else 0.8)
		Plants._tier(c, cx - 0.5, yt - 1.0, sb, wb * 0.88, snow_hi, bias * 0.5 + 0.9, sd + k + 50, false)
	c.set_pixel(int(cx), int(top) - 2, SNOW[4])
	c.set_pixel(int(cx), int(top) - 3, SNOW[3])
	# snow heaped round the foot
	Px.ellipse(c, cx + 0.5, gy + 0.5, 9.0, 2.6, SNOW[2])
	Px.ellipse(c, cx - 0.5, gy - 0.3, 7.5, 1.8, SNOW[3])
	Px.rect(c, int(cx) - 5, gy - 1, 3, 1, SNOW[4])
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [hw * 0.95, hw * 0.4, hw * 0.3]
	return t

static func _cloudberry(sd: int) -> Dictionary:
	var c := Px.img(44, 34)
	var cx := 22.0
	var gy := 26
	var lf := TUNDRA_LEAF
	var parts := [[-6.0, -7.0, 5.0, 0.3], [5.0, -8.0, 5.0, 0.2], [-0.5, -10.0, 5.5, 0.6],
		[-8.0, -3.0, 4.5, -0.3], [8.0, -3.0, 4.5, -0.5], [0.0, -4.0, 6.5, -0.2]]
	for i in parts.size():
		var p: Array = parts[i]
		var px: float = cx + p[0]
		var py: float = gy + p[1]
		var pr: float = p[2]
		Plants._clump(c, px, py, pr + 1.0, pr * 0.8 + 1.0, lf, 0.0, sd + i, lf[1], true, 4.0)
		Plants._clump(c, px, py, pr, pr * 0.8, lf, p[3], sd + i, CLEAR, false, 4.0)
	# a dusting of snow on the top edges
	var src := c.duplicate() as Image
	for x in c.get_width():
		for y in range(0, gy - 6):
			if src.get_pixel(x, y).a > 0.5:
				if Px.hash3(x, 3, sd) % 5 != 0:
					c.set_pixel(x, y, SNOW[4] if x < cx + 4 else SNOW[3])
					if Px.hash3(x, 4, sd) % 2 == 0 and y + 1 < gy:
						c.set_pixel(x, y + 1, SNOW[2])
				break
	# cloudberries: fat 3 px amber drupes with a warm highlight
	for e in [[-9, -6], [-4, -9], [3, -11], [7, -6], [-2, -4], [9, -3], [-7, -2], [3, -5]]:
		var bx: int = int(cx) + e[0]
		var by: int = gy + e[1]
		Px.rect(c, bx, by, 3, 3, CLOUDBERRY[2])
		Px.put(c, bx, by, CLOUDBERRY[3])
		Px.put(c, bx + 2, by + 2, CLOUDBERRY[1])
		Px.put(c, bx + 2, by, CLOUDBERRY[2])
		Px.put(c, bx, by + 2, CLOUDBERRY[1])
		Px.put(c, bx + 1, by + 3, lf[0])
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

## The game's faceted boulder with a snow cap and orange crust lichen.
static func _snow_rock(sd: int, rx: float, ry: float, v: int) -> Dictionary:
	var c := Px.img(48, 40)
	var cx := 24.0
	var gy := 32
	if v == 0:
		Plants._rock(c, cx + rx * 0.62, gy, rx * 0.5, ry * 0.55, sd + 50)
		Plants._rock(c, cx - 2.0, gy - 1, rx * 0.85, ry, sd)
	else:
		Plants._rock(c, cx, gy, rx, ry, sd)
	var src := c.duplicate() as Image
	for x in c.get_width():
		for y in c.get_height():
			if src.get_pixel(x, y).a > 0.5:
				var depth := 2 + Px.hash3(x / 2, 7, sd) % 3
				for k in depth:
					if y + k < gy - 2 and src.get_pixel(x, y + k).a > 0.5:
						c.set_pixel(x, y + k, SNOW[4] if k == 0 and x < cx else (SNOW[3] if k < depth - 1 else SNOW[2]))
				break
	for e in [[-5, -4], [2, -3], [-1, -1], [6, -5]]:
		var lx: int = int(cx) + e[0]
		var ly: int = gy + e[1]
		Px.tint(c, lx, ly, LICHEN[2]); Px.tint(c, lx + 1, ly, LICHEN[1]); Px.tint(c, lx, ly - 1, LICHEN[3])
	return Plants._finish(c, Vector2i(int(cx), gy), 0)

const SEDGE := [
	["..h..h..", ".hl.hl.h", "hlm.lmhl", "lmmmmmmd"],
	["...h...", ".h.l.h.", "hl.lmlm", "lmmmmmd"],
	[".h....h.", "hl.hh.lh", "lmhlml.l", "lmmmmmmd"],
]

static func _sedge(v: int) -> Dictionary:
	var c := Px.img(20, 14)
	var rows: Array = SEDGE[v]
	var w: int = (rows[0] as String).length()
	var g := TUNDRA_GRASS
	Plants._stamp(c, 10 - w / 2, 10 - rows.size() + 1, rows, {"h": g[4], "l": g[3], "m": g[2], "d": g[1]})
	if v == 1:
		Px.put(c, 9, 7, SNOW[4]); Px.put(c, 10, 7, SNOW[3])
	return Plants._finish(c, Vector2i(10, 10), Plants.SWAY_M)

## Blowing snow: unlit, un-inked dashes (drawn in the over layer, semi-transparent).
static func _drift(v: int) -> Image:
	var im := Px.img(10, 3)
	match v:
		0:
			Px.rect(im, 2, 1, 6, 1, SNOW[4]); Px.rect(im, 0, 1, 2, 1, SNOW[2]); Px.put(im, 8, 0, SNOW[3])
		1:
			Px.rect(im, 3, 1, 4, 1, SNOW[4]); Px.put(im, 2, 1, SNOW[2])
		_:
			Px.rect(im, 4, 0, 2, 2, SNOW[4]); Px.put(im, 5, 1, SNOW[2])
	return im

# --- Caribou (46x42 cell, faces right, origin (20, 37) between the feet) ----------------------------

static func _caribou(down: bool) -> Image:
	var im := Px.img(CELL.x, CELL.y)
	var L: Image
	# legs: far pair darker, near pair lit on the left; pale socks above dark hooves
	var legs := [[12, false], [26, false], [14, true], [28, true]]
	for e in legs:
		L = Px.img(CELL.x, CELL.y)
		var x: int = e[0]
		var near: bool = e[1]
		var base: Color = CARIBOU[2] if near else CARIBOU[1]
		Px.rect(L, x, 26, 2, 10, base)
		if near:
			Px.rect(L, x, 26, 1, 6, CARIBOU[3])
		Px.rect(L, x, 32, 2, 2, CARIBOU_PALE[2] if near else CARIBOU_PALE[1])
		Px.rect(L, x, 34, 2, 2, CARIBOU[0])
		Chars._layer_on(im, L)
	# body barrel + shoulder hump
	L = Px.img(CELL.x, CELL.y)
	Px.ellipse(L, 20.0, 24.0, 10.5, 6.0, CARIBOU[2])
	Px.ellipse(L, 25.5, 21.5, 5.0, 5.0, CARIBOU[2])
	Chars._shade_blob(L, 19.0, 22.0, 13.0, 8.5, CARIBOU, 1, 4)
	# pale belly line and white rump
	var src := L.duplicate() as Image
	for y in CELL.y:
		for x in CELL.x:
			if src.get_pixel(x, y).a < 0.5:
				continue
			if y >= 28 and x > 12 and x < 28:
				L.set_pixel(x, y, CARIBOU_PALE[1] if y == 28 else CARIBOU_PALE[0])
			elif x <= 12 and y >= 19 and y <= 25:
				L.set_pixel(x, y, CARIBOU_PALE[3] if y < 22 else CARIBOU_PALE[2])
	Chars._layer_on(im, L)
	# neck with the pale mane hanging under it
	L = Px.img(CELL.x, CELL.y)
	var neck: PackedVector2Array
	var hx: float
	var hy: float
	if down:
		neck = PackedVector2Array([Vector2(25, 19), Vector2(29, 18), Vector2(35, 27), Vector2(34, 31), Vector2(30, 31), Vector2(24, 26)])
		hx = 35.0; hy = 30.5
	else:
		neck = PackedVector2Array([Vector2(24, 24), Vector2(26, 16), Vector2(31, 9), Vector2(36, 10), Vector2(32, 18), Vector2(30, 27)])
		hx = 35.0; hy = 11.0
	Px.poly(L, neck, CARIBOU_PALE[2])
	Chars._shade_blob(L, hx - 4.0, hy + (-3.0 if down else 4.0), 8.0, 9.0, CARIBOU_PALE, 0, 3)
	if not down:
		for k in 5:   # shaggy mane fringe
			Px.rect(L, 27 + k, 23 - k * 2, 1, 3, CARIBOU_PALE[1])
	Chars._layer_on(im, L, CARIBOU[1])
	# far antler (behind the head)
	L = Px.img(CELL.x, CELL.y)
	_antler(L, hx + 1.0, hy - 2.0, down, ANTLER[1], ANTLER[1])
	Chars._layer_on(im, L)
	# head + muzzle
	L = Px.img(CELL.x, CELL.y)
	if down:
		Px.shaded_ellipse(L, hx, hy, 3.4, 3.0, CARIBOU, 2, 4, false, 0.6)
		Px.shaded_ellipse(L, hx + 1.2, hy + 3.2, 2.4, 2.2, CARIBOU, 1, 3, false, 0.6)
		Px.put(L, int(hx) + 1, int(hy) + 4, CARIBOU_PALE[2])
		Px.put(L, int(hx) + 1, int(hy) - 1, P.INK)
	else:
		Px.shaded_ellipse(L, hx, hy, 3.6, 2.9, CARIBOU, 2, 4, false, 0.6)
		Px.shaded_ellipse(L, hx + 3.4, hy + 1.6, 2.6, 2.0, CARIBOU, 1, 3, false, 0.6)
		Px.put(L, int(hx) + 5, int(hy) + 2, CARIBOU_PALE[2])
		Px.put(L, int(hx) + 1, int(hy) - 1, P.INK)
		Px.put(L, int(hx), int(hy) - 1, CARIBOU_PALE[3])
	Px.rect(L, int(hx) - 4, int(hy) - (1 if down else 3), 2, 2, CARIBOU[3])   # ear
	Chars._layer_on(im, L)
	# near antler
	L = Px.img(CELL.x, CELL.y)
	_antler(L, hx - 1.0, hy - 2.0, down, ANTLER[2], ANTLER[3])
	Chars._layer_on(im, L)
	Chars._ink(im)
	return im

## Antler from the crown (x, y): a beam sweeping back and up with forward tines and a brow tine.
static func _antler(L: Image, x: float, y: float, down: bool, c: Color, hi: Color) -> void:
	var pts: Array
	if down:   # head lowered: beam rises forward-up from the crown
		pts = [[Vector2(0, 0), Vector2(-1, -5)], [Vector2(-1, -5), Vector2(-4, -10)], [Vector2(-4, -10), Vector2(-3, -14)],
			[Vector2(-1, -5), Vector2(3, -8)], [Vector2(-4, -10), Vector2(0, -13)], [Vector2(0, -1), Vector2(4, -2)]]
	else:
		pts = [[Vector2(0, 0), Vector2(-2, -4)], [Vector2(-2, -4), Vector2(-6, -7)], [Vector2(-6, -7), Vector2(-8, -10)],
			[Vector2(-2, -4), Vector2(1, -8)], [Vector2(-6, -7), Vector2(-4, -11)], [Vector2(0, -1), Vector2(3, -1)]]
	for seg in pts:
		var a: Vector2 = Vector2(x, y) + seg[0]
		var b: Vector2 = Vector2(x, y) + seg[1]
		Px.line(L, roundi(a.x), roundi(a.y), roundi(b.x), roundi(b.y), c)
	var src := L.duplicate() as Image
	for yy in L.get_height():
		for xx in L.get_width():
			if src.get_pixel(xx, yy).a > 0.5 and Px.get_a(src, xx, yy - 1) < 0.5 and Px.get_a(src, xx - 1, yy) < 0.5:
				L.set_pixel(xx, yy, hi)

# --- Panel -----------------------------------------------------------------------------------------

static func panels() -> Array:
	return [_tundra()]

static func _tundra() -> Dictionary:
	var g := {
		".": ["tundra_snow", 7.0, 6.0, 5.0, SNOW[1]],
		"t": ["tundra_snow", 7.0, 6.0, 5.0, SNOW[1]],
		"m": ["tundra_moss", 5.0, 4.0, 4.0, TUNDRA_GRASS[0]],
		"r": ["rock", 3.0, 4.0, 3.0, P.STONE[0]],
		"i": ["ice", 1.0, 0.0, 0.0, P.ICE[0]],
		"^": ["tundra_highland", 9.0, 4.0, 2.0, P.INK],
	}
	var m := Hub.grid(".")
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var n := Px.noise(x, y, 21, 4.0)
			var n2 := Px.noise(x, y, 22, 3.0)
			if y < 4 + int(n * 4.0) or (x < 18 and y < 11 + int(n * 3.0)):
				Hub.put(m, x, y, "^")
			elif n < 0.34 or (x > 25 and n < 0.5):
				Hub.put(m, x, y, "t")
			elif n2 > 0.6:
				Hub.put(m, x, y, "m")
	Hub.blob(m, 23.5, 28.0, 4.5, 3.0, "i", 23, 0.25)
	Hub.blob(m, 6.0, 25.0, 2.0, 1.4, "r", 24, 0.3)
	Hub.stamp(m, 11, 11, [
		"^^^^^^^ttt",
		"^^^^^^.ttt",
		"^^^^^..ttt",
		"^^^^...ttt",
		"....mm..tt",
		"...mmmm.tt",
		"..mmmm....",
		"...mm...ii",
		".......iii",
		"......iiii",
		"......iii.",
		"..........",
	])
	var o: Array = []
	var pines := ["bio/tundra/pine0", "bio/tundra/pine1", "bio/tundra/pine2"]
	Hub.scatter(m, "t", pines, 0.85, 31, o, true)
	Hub.scatter(m, "m", ["bio/tundra/cloudberry"], 0.07, 32, o, false, Hub.VIEW_2X, 28)
	Hub.scatter(m, ".", ["bio/tundra/boulder0", "bio/tundra/boulder1"], 0.025, 33, o, false, Hub.VIEW_2X, 28)
	for e in [[6.0, 20.0, false], [7.5, 21.2, true], [25.0, 21.0, true]]:
		o.append(Hub.obj("bio/tundra/caribou_graze" if e[2] else "bio/tundra/caribou_stand", e[0], e[1], e[2]))
		o.append(Hub.obj("shadow/l", e[0], e[1]))
	# hand-laid view (cols 12..19, rows 14..21)
	for t in [["bio/tundra/pine1", 18.2, 15.6], ["bio/tundra/pine0", 19.5, 15.4], ["bio/tundra/pine2", 18.95, 16.75],
			["bio/tundra/pine0", 20.1, 17.6], ["bio/tundra/pine1", 17.3, 14.6]]:
		o.append(Hub.obj(t[0], t[1], t[2], int(t[1] * 10.0) % 2 == 0, true))
	o.append(Hub.obj("bio/tundra/cloudberry", 15.1, 15.85))
	o.append(Hub.obj("bio/tundra/cloudberry", 13.6, 17.6, true))
	o.append(Hub.obj("bio/tundra/boulder0", 16.9, 17.3))
	o.append(Hub.obj("bio/tundra/boulder1", 12.7, 21.4, true))
	o.append(Hub.obj("bio/tundra/caribou_graze", 15.2, 19.3))
	o.append(Hub.obj("shadow/l", 15.0, 19.3))
	o.append(Hub.obj("bio/tundra/caribou_stand", 16.9, 21.25, true))
	o.append(Hub.obj("shadow/l", 17.0, 21.25))
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if m[y][x] == "m" and Px.rand01(x, y, 34) < 0.45:
				var h := Px.hash3(x, y, 35)
				o.append(["bio/tundra/sedge%d" % (h % 3), x * 32 + 5 + h % 22, y * 32 + 9 + (h >> 5) % 20, h % 2 == 0, true])
	# blowing snow across the view
	var over: Array = []
	for k in 26:
		var h := Px.hash3(k, 5, 36)
		over.append(["bio/tundra/drift%d" % (h % 3), Hub.VIEW_2X.position.x + h % Hub.VIEW_2X.size.x,
			Hub.VIEW_2X.position.y + (h >> 8) % Hub.VIEW_2X.size.y, 0.8])
	return {"id": "tundra", "title": "Tundra / taiga", "tag": "start planet", "grounds": g, "mountain": "^",
		"cliff_top": SNOW[4], "map": Hub.rows(m), "objects": o, "over": over}
