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
	_build_tundra_more(s, seed)
	_build_potatoes(s, seed)
	_build_taiga(s, seed)
	_build_wolves(s, seed)
	_build_highlands(s, seed)
	_build_steppe(s, seed)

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

## Even spread of marks over the wrapping 64 px cell (blue noise): hashed darts, each kept only if no earlier
## mark lies within r px and no avoided pixel within avoid_r px, measured across the wrap. No clumps and no
## gaps, so no group of marks is a landmark that an unmirrored cell would repeat every 64 px.
static func _spread(seed: int, r: float, avoid: Array = [], avoid_r: float = 0.0) -> Array:
	var mask := PackedByteArray()
	mask.resize(64 * 64)
	mask.fill(0)
	var pts: Array = []
	for i in avoid.size() + 3000:
		var p: Vector2i
		var rr := r
		if i < avoid.size():
			p = avoid[i]
			rr = avoid_r
		else:
			var h := Px.hash3(i - avoid.size(), 0, seed)
			p = Vector2i(h % 64, (h >> 8) % 64)
			if mask[p.y * 64 + p.x] != 0:
				continue
			pts.append(p)
		var ri := ceili(rr)
		for dy in range(-ri, ri + 1):
			for dx in range(-ri, ri + 1):
				if dx * dx + dy * dy < rr * rr:
					mask[posmod(p.y + dy, 64) * 64 + posmod(p.x + dx, 64)] = 1
	return pts

## Snowy highland (the ridge plateau): the same wind-packed snow as tundra_snow (flat SNOW[3], so it is the
## same white beside it), pocked by the wind: tiny blue pits and two-pixel scratches in the crust, one colour
## only and each kind spread evenly on its own (_spread). A rare mark of another colour would sit on a 64 px
## lattice in the unmirrored cell ("nomirror" lists it) and give the repeat away, so there is none.
static func _highland(seed: int) -> Image:
	var sn: Array = SNOW
	var im := Terrain._base(seed, [sn[3]], [], 12.0)
	var taken: Array = []
	# scratches: two blue pixels on a diagonal
	for p: Vector2i in _spread(seed + 23, 13.0):
		var dy: int = 1 if Px.hash3(p.x, p.y, seed + 22) % 2 == 0 else -1
		for j in 2:
			Terrain._wput(im, p.x + j, p.y + dy * j, sn[2])
			taken.append(Vector2i(p.x + j, p.y + dy * j))
	# pits: single blue pixels
	for p: Vector2i in _spread(seed + 21, 5.5, taken, 5.5):
		Terrain._wput(im, p.x, p.y, sn[2])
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
	var out: Array = [_tundra()]
	for p: Dictionary in [_taiga(), _highlands(), _steppe()]:
		if not p.is_empty():
			out.append(p)
	return out

static func _tundra() -> Dictionary:
	var g := {
		".": ["tundra_snow", 7.0, 6.0, 5.0, SNOW[1]],
		"t": ["tundra_snow", 7.0, 6.0, 5.0, SNOW[1]],
		"m": ["tundra_moss", 5.0, 4.0, 4.0, TUNDRA_GRASS[0]],
		"i": ["ice", 1.0, 0.0, 0.0, P.ICE[0]],
		"^": ["tundra_highland", 9.0, 4.0, 2.0, P.INK],
	}
	g.merge(_t_panel_grounds())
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
	# the stony patch is tundra gravel (the game's tundra rock ground), not the generic mirrored "rock"
	Hub.blob(m, 6.0, 25.0, 2.0, 1.4, "g", 24, 0.3)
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
	_t_grow_map(m)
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
	_t_grow_objects(m, o, over)
	return {"id": "tundra", "title": "Tundra / taiga", "tag": "start planet", "grounds": g, "mountain": "^",
		"cliff_top": SNOW[4], "nomirror": ["cliff", "farmland", "tundra_highland", "tundra_snow",
		"tundra_moss", "tundra_gravel", "tundra_tussock", "tundra_shore", "tundra_ice", "tundra_melt"],
		"map": Hub.rows(m), "objects": o,
		"over": over}

# ==================================================================================================
# PRODUCTION (lane art-cold). Variant machinery is biomes_wet.gd's: build at variant 0, then recolour
# exact rgb24 colours from a channel's v0 ramps to the chosen variant's ramps. Rules the tests enforce:
# every colour a biome draws sits in ONE place (its "fixed" list or one channel's v0 ramps); ramps run
# dark -> light; v0 = the approved sample look (digest-locked); variants differ (mean gap >= 0.05).
# ==================================================================================================

const BIOMES := ["taiga", "tundra", "highlands", "steppe"]
const CHANNELS := ["foliage", "ground", "water"]
## Palette ramps the sample's cold sprites borrow (pine trunk bark, boulders, the ridge rock).
const SAMPLE_FIXED := [P.BARK, P.STONE, P.MOUNTAIN]

static func ramps(biome: String) -> Dictionary:
	match biome:
		"taiga":
			return _taiga_ramps()
		"tundra":
			return _tundra_ramps()
		"highlands":
			return _highlands_ramps()
		"steppe":
			return _steppe_ramps()
	return {}

static func variant_count(biome: String, channel: String) -> int:
	return (ramps(biome).get(channel, []) as Array).size()

static func variant_name(biome: String, channel: String, v: int) -> String:
	var vs: Array = ramps(biome).get(channel, [])
	return String(vs[v].get("name", str(v))) if v >= 0 and v < vs.size() else "?"

## The rgb bytes Image.set_pixel actually stores for c (it truncates; Color.r8 rounds,
## so r8 misses colours like P.SHADOW whose channels are not whole bytes).
static func rgb24(c: Color) -> int:
	var im := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	im.set_pixel(0, 0, Color(c.r, c.g, c.b, 1.0))
	var d := im.get_data()
	return (d[0] << 16) | (d[1] << 8) | d[2]

## rgb24 -> Color for one palette slot (channels left out or 0 keep the sample look).
static func variant_map(biome: String, pal: Dictionary) -> Dictionary:
	var out := {}
	var r := ramps(biome)
	for ch: String in CHANNELS:
		var vs: Array = r.get(ch, [])
		var v: int = pal.get(ch, 0)
		if v <= 0 or v >= vs.size():
			continue
		var base: Dictionary = vs[0]
		var alt: Dictionary = vs[v]
		for k: String in base:
			if k == "name" or not alt.has(k):
				continue
			var a: Array = base[k]
			var b: Array = alt[k]
			for i in mini(a.size(), b.size()):
				out[rgb24(a[i])] = b[i]
	return out

## A recoloured copy (alpha kept; colours not in the map kept).
static func recolour(im: Image, map: Dictionary) -> Image:
	var c := im.duplicate() as Image
	if map.is_empty():
		return c
	if c.get_format() != Image.FORMAT_RGBA8:
		c.convert(Image.FORMAT_RGBA8)
	var to := {}
	for k: int in map:
		to[k] = rgb24(map[k])
	var d := c.get_data()
	for i in range(0, d.size(), 4):
		if d[i + 3] == 0:
			continue
		var k := (d[i] << 16) | (d[i + 1] << 8) | d[i + 2]
		if to.has(k):
			var t: int = to[k]
			d[i] = (t >> 16) & 0xff
			d[i + 1] = (t >> 8) & 0xff
			d[i + 2] = t & 0xff
	return Image.create_from_data(c.get_width(), c.get_height(), false, Image.FORMAT_RGBA8, d)

## Every colour (rgb24 -> true) the biome's sprites and grounds may contain, at variant 0.
static func palette(biome: String) -> Dictionary:
	var all: Array = [P.INK, P.INK_SOFT, P.WHITE, P.SHADOW]
	var r := ramps(biome)
	for e in r.get("fixed", []):
		if e is Color:
			all.append(e)
		else:
			all.append_array(e)
	for ch: String in CHANNELS:
		var vs: Array = r.get(ch, [])
		if vs.is_empty():
			continue
		for k: String in vs[0]:
			if k != "name":
				all.append_array(vs[0][k])
	var out := {}
	for c: Color in all:
		out[rgb24(c)] = true
	return out

static func owns(biome: String, name: String) -> bool:
	return name.begins_with("bio/%s/" % biome) or name.begins_with("ground/%s_" % biome) or name.begins_with(biome + "_")
# ==================================================================================================
# BIOMES_CONTRACT.md section 8 art-recipe interface: grounds(b), variants(b), build_variant(s, seed, b,
# pal). Biome ids and kinds are sim/biomes/biome_defs.gd's (Biomes.TAIGA 5, TUNDRA 6, HIGHLANDS 7,
# STEPPE 10; Biomes.Kind 0-7), kept as literals so art never loads sim code (the test cross-checks).
# ==================================================================================================
const ArtSet = preload("res://game/art/art_set.gd")
const IDS := {5: "taiga", 6: "tundra", 7: "highlands", 10: "steppe"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

## Biomes.key(b) for the cold ids ("" for any other id).
static func key(b: int) -> String:
	return IDS.get(b, "")

## Biomes.Kind -> [ground layer, priority, spread, wobble, edge Color] (terrain_material look() row) for
## the kinds this biome restyles; a missing kind uses slot 0's look.
static func grounds(b: int) -> Dictionary:
	match key(b):
		"taiga":
			return _taiga_grounds()
		"tundra":
			return _tundra_grounds()
		"highlands":
			return _highlands_grounds()
		"steppe":
			return _steppe_grounds()
	return {}

## {"foliage": n, "ground": n, "water": n}: curated ramps per channel (variant 0 = the sample look).
static func variants(b: int) -> Dictionary:
	var k := key(b)
	var out := {}
	for ch: String in CHANNELS:
		out[ch] = variant_count(k, ch) if k != "" else 0
	return out

## The 6-bit palette slot value (contract section 10: foliage bits 0-1, ground 2-3, water 4-5).
static func pal_dict(pal: int) -> Dictionary:
	return {"foliage": pal & 3, "ground": (pal >> 2) & 3, "water": (pal >> 4) & 3}

## Adds biome b's grounds, sprites and animations to s under their build() names, recoloured to palette
## slot value `pal` (pal 0 = build()'s pixels exactly; an index past a channel's count keeps variant 0).
static func build_variant(s, seed: int, b: int, pal: int) -> void:
	var k := key(b)
	if k == "":
		return
	var t = ArtSet.new()
	build(t, seed)
	var map := variant_map(k, pal_dict(pal))
	for i in t.ground_names.size():
		if owns(k, t.ground_names[i]):
			s.add_ground(t.ground_names[i], recolour(t.ground_images[i], map))
	for n: String in t.anims:
		if owns(k, n):
			var a: Dictionary = t.anims[n]
			var fr: Array = []
			for f: String in a["frames"]:
				fr.append(recolour(t.images[f], map))
			s.add_anim(n, fr, a["fps"], a["loop"], t.origins[a["frames"][0]])
	for n: String in t.images:
		if owns(k, n) and not n.contains("#") and not n.begins_with("ground/"):
			s.add(n, recolour(t.images[n], map), t.origins[n])
# --- Shared production helpers (lead-owned; biome lanes read, never edit) -------------------------

## Add a {"img", "origin"} sprite; "sh": [rx, ry, dx, dy] also bakes "<name>.shadow".
static func _add(s, name: String, t: Dictionary) -> void:
	s.add(name, t["img"], t["origin"])
	if t.has("sh"):
		var a: Array = t["sh"]
		var sh := Plants._shadow_sprite(a[0], a[1], a[2], a[3])
		s.add(name + ".shadow", sh["img"], sh["origin"])

## Variant ramp from a space-separated hex list (variant tables only; v0 ramps stay literal consts).
static func _hex(s: String) -> Array:
	var out: Array = []
	for h in s.split(" "):
		out.append(Color("#" + h))
	return out

## Walk gait tables (6 frames, the sheep's / the wet lane's): leg pairs a/b step dx and lift, body bob,
## head bob. Walk anims: 6 frames at 10 fps; idle anims: 6 frames at 5 fps (breathing, ear / tail flick).
const GAIT_ADX := [2, 1, -1, -2, -1, 1]
const GAIT_ALIFT := [0, 0, 0, 0, 1, 1]
const GAIT_BDX := [-2, -1, 1, 2, 1, -1]
const GAIT_BLIFT := [0, 1, 1, 0, 0, 0]
const GAIT_BOB := [0, -1, 0, 0, -1, 0]
const GAIT_HBOB := [0, 0, -1, 0, 0, -1]

# ==================================================================================================
# TUNDRA production (sub-lane tundra: edit only between this banner and the TAIGA banner, plus the
# sample's tundra code above (_snow .. _antler, _tundra()) without changing any variant-0 pixel).
# Also owns the shared potato crop (bio/taiga|tundra|highlands/potato/0..3), the shared iron / coal
# deposits (bio/<all four>/iron|coal/0..3), POTATO_* ramps, _potato_fixed() and _deposit_fixed().
# ==================================================================================================

## Shared potato crop ramps (fixed in every biome that grows it).
const POTATO_LEAF := [Color("#1e3530"), Color("#2f5340"), Color("#4b774a"), Color("#77a05a"), Color("#b4c87a")]
const POTATO_TUBER := [Color("#4a2e2a"), Color("#7a4e3a"), Color("#a97a52"), Color("#d4ac78"), Color("#f0d8a4")]
const POTATO_FLOWER := [Color("#6a5a8a"), Color("#a898c8"), Color("#e8e0f4"), Color("#f4cc50")]
## Ripe haulm: the leaves yellow and die back before the dig.
const POTATO_DRY := [Color("#3f3a2a"), Color("#6b6233"), Color("#9c8c40"), Color("#c9b45a"), Color("#ecdc92")]
## Sprout: H lit leaf, L leaf, M shade leaf, S stem.
const POTATO_SPROUT := ["..H..", ".HLM.", "LM.SL", "..S.."]
## Dug tuber: a glint, b lit skin, c skin, d shade.
const POTATO_TUBER_STAMP := [".ab.", "bccd", ".dd."]

## Every colour the potato rig paints (each potato biome's "fixed" list appends this; grow it here only).
## P.FARMLAND: the hilled rows are drawn in the field's own colours so they sit flush on farmland.
static func _potato_fixed() -> Array:
	return [POTATO_LEAF, POTATO_TUBER, POTATO_FLOWER, POTATO_DRY, P.FARMLAND]

## Shared deposit ramps: rust stain, iron-ore nodules (dark metallic, glint last), coal (glossy black).
const DEP_RUST := [Color("#5c2b27"), Color("#8f442f"), Color("#c1683d"), Color("#e69c5f")]
const DEP_ORE := [Color("#2a1e2e"), Color("#553a48"), Color("#8f5e5c"), Color("#e2bcaa")]
const DEP_COAL := [Color("#110f18"), Color("#221f2d"), Color("#3a374e"), Color("#7a82a8"), Color("#e2eaf8")]
## Rock chunks per depletion stage: [cx, ground y, rx, ry] on a 32x32 canvas (0 = full, 3 = rubble).
const IRON_STAGES := [
	[[15.5, 25.0, 8.5, 8.0], [7.0, 27.0, 4.5, 4.0], [24.5, 26.5, 5.0, 4.5], [19.5, 29.0, 3.0, 2.5]],
	[[15.5, 25.5, 7.5, 6.5], [7.5, 27.5, 4.0, 3.5], [24.0, 27.0, 4.5, 3.5]],
	[[14.5, 26.5, 6.0, 4.5], [22.0, 28.0, 3.5, 2.5], [9.0, 28.5, 2.5, 2.0]],
	[[10.5, 28.0, 2.5, 2.0], [16.0, 27.5, 3.0, 2.5], [21.5, 28.5, 2.5, 2.0], [18.0, 30.0, 2.0, 1.5], [13.0, 30.0, 1.6, 1.2]],
]
const COAL_STAGES := [
	[[16.0, 26.0, 10.0, 7.5], [6.5, 28.0, 3.5, 3.0], [25.5, 28.0, 4.0, 3.5]],
	[[15.5, 26.5, 8.5, 6.0], [24.5, 28.5, 3.5, 3.0], [7.5, 28.5, 2.5, 2.0]],
	[[14.0, 27.5, 6.5, 4.0], [21.5, 28.5, 3.0, 2.5], [8.5, 29.0, 2.5, 2.0]],
	[[10.0, 28.5, 2.5, 2.0], [15.5, 28.0, 3.0, 2.5], [21.0, 29.0, 2.5, 2.0], [17.5, 30.5, 2.0, 1.5]],
]
## Ground-shadow [rx, ry] per stage (centre 11 px below the origin, on the rocks' ground line).
## STONE tone -> ore / coal tone for pure lumps and seams.
const ORE_OF_STONE := [0, 1, 1, 2, 3]
const COAL_LUMP := [0, 1, 2, 2, 3]
const COAL_SEAM := [0, 1, 1, 2, 3]
const DEP_SH := [[12.5, 3.5], [11.5, 3.0], [9.0, 2.5], [7.5, 2.0]]

## Every colour the shared iron / coal deposit rig paints beyond SAMPLE_FIXED (all four biomes append it).
static func _deposit_fixed() -> Array:
	return [DEP_RUST, DEP_ORE, DEP_COAL]

## Iron and coal deposits for all four cold biomes: bio/<b>/iron/0..3 and bio/<b>/coal/0..3 (32x32,
## origin (16, 16), 4 depletion stages, each with a .shadow). Fixed colours only, so the same pixels
## serve every biome. Called by _build_tundra_more.
static func _build_deposits(s, seed: int) -> void:
	for st in 4:
		var iron := _deposit(0, st, seed + 6200 + st * 13)
		var coal := _deposit(1, st, seed + 6260 + st * 13)
		var sh := _dep_shadow(DEP_SH[st][0], DEP_SH[st][1])
		for b in ["taiga", "tundra", "highlands", "steppe"]:
			for pair in [["iron", iron], ["coal", coal]]:
				var nm := "bio/%s/%s/%d" % [b, pair[0], st]
				s.add(nm, pair[1], Vector2i(16, 16))
				s.add(nm + ".shadow", sh["img"], sh["origin"])

## Ground shadow centred 11 px below the origin (the rocks' ground line); origin stays inside the image.
static func _dep_shadow(rx: float, ry: float) -> Dictionary:
	var w := ceili(rx * 2.0) + 4
	var h := ceili(11.0 + ry) + 2
	var im := Px.img(w, h)
	Px.ground_shadow(im, w * 0.5, 11.0, rx, ry)
	return {"img": im, "origin": Vector2i(w >> 1, 0)}

## One deposit stage: kind 0 = iron (rust-stained rock with dark ore nodules), 1 = coal (grey rock cut
## by glossy black seams). Stage 3 = rubble: every other lump is pure ore / coal.
static func _deposit(kind: int, st: int, sd: int) -> Image:
	var c := Px.img(32, 32)
	var chunks: Array = ((IRON_STAGES if kind == 0 else COAL_STAGES)[st] as Array).duplicate()
	chunks.sort_custom(func(a: Array, b: Array) -> bool: return a[1] < b[1])
	var tone := {}
	for i in P.STONE.size():
		tone[(P.STONE[i] as Color).to_rgba32()] = i
	for k in chunks.size():
		var ch: Array = chunks[k]
		var cx: float = ch[0]
		var gy: float = ch[1]
		var rx: float = ch[2]
		var ry: float = ch[3]
		var L := Px.img(32, 32)
		Plants._rock(L, cx, gy, rx, ry, sd + k * 7)
		var whole := st == 3 and k % 2 == 0
		var r := L.get_used_rect()
		var tilt := 0.22 if (sd + k) % 2 == 0 else -0.18
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				var p := L.get_pixel(x, y)
				if p.a < 0.5:
					continue
				var i: int = tone.get(p.to_rgba32(), -1)
				if i < 0:
					continue
				if kind == 0:
					if whole:
						var oi: int = ORE_OF_STONE[i] if i < 4 or Px.rand01(x, y, sd) < 0.5 else 2
						L.set_pixel(x, y, DEP_ORE[oi])
					elif Px.noise(x, y, sd + 11, 3.5) > 0.58:
						L.set_pixel(x, y, DEP_RUST[maxi(i - 1, 0)])
				else:
					if whole:
						var gw: int = 4 if i >= 3 and Px.rand01(x, y, sd + 2) < 0.12 else COAL_LUMP[i]
						L.set_pixel(x, y, DEP_COAL[gw])
						continue
					# two seams dipping across the rock, ~2 px thick, 5 px apart
					var v := y + 0.5 + (x - cx) * tilt + (Px.noise(x, y, sd + 17, 4.0) - 0.5) * 1.6 - (gy - ry * 0.95)
					var m := fposmod(v, 5.0)
					if v > 0.0 and m < 2.2:
						var g: int = COAL_SEAM[i]
						if m < 1.0 and i >= 2:
							g = 3 if Px.rand01(x, y, sd + 3) > 0.15 else 4
						L.set_pixel(x, y, DEP_COAL[g])
		if kind == 0 and not whole:
			var n := int(rx * ry * 0.09) + 1
			for j in n:
				var h := Px.hash3(k, j, sd + 5)
				var nx := roundi(cx + (Px.rand01(k, j, sd + 3) - 0.5) * rx * 1.1)
				var ny := roundi(gy - ry * (0.5 + Px.rand01(k, j, sd + 4) * 0.9))
				if Px.get_a(L, nx, ny) < 0.5 or Px.get_a(L, nx + 1, ny + 1) < 0.5:
					continue
				var big := rx >= 6.0 and h % 2 == 0
				Px.tint(L, nx, ny, DEP_ORE[3] if h % 3 == 0 else DEP_ORE[2])
				Px.tint(L, nx + 1, ny, DEP_ORE[1])
				Px.tint(L, nx, ny + 1, DEP_ORE[1])
				Px.tint(L, nx + 1, ny + 1, DEP_ORE[0])
				if big:
					Px.tint(L, nx + 2, ny + 1, DEP_ORE[0])
					Px.tint(L, nx + 1, ny + 2, DEP_ORE[0])
					Px.tint(L, nx + 2, ny, DEP_ORE[1])
				# rust bleeding down from the nodule
				for q in 2 + h % 3:
					var sx := nx + (q % 2) + (1 if big else 0)
					var sy := ny + 2 + q + (1 if big else 0)
					var i2: int = tone.get(L.get_pixel(sx, sy).to_rgba32(), -1) if Px.inside(L, sx, sy) else -1
					if i2 >= 0:
						L.set_pixel(sx, sy, DEP_RUST[maxi(i2 - 1, 0)])
		Chars._layer_on(c, L, P.STONE[0])
	Chars._ink(c)
	return c

static func _build_tundra_more(s, seed: int) -> void:
	_build_deposits(s, seed)
	s.add_ground("tundra_gravel", _t_gravel(seed + 6001))
	s.add_ground("tundra_shore", _t_shore(seed + 6002))
	s.add_ground("tundra_melt", _t_melt(seed + 6003))
	s.add_ground("tundra_ice", _t_ice(seed + 6004))
	s.add_ground("tundra_tussock", _t_tussock(seed + 6005))
	for n in 2:
		_add(s, "bio/tundra/willow%d" % n, _t_willow(n, seed + 6010 + n))
	for n in 3:
		_add(s, "bio/tundra/cottongrass%d" % n, _t_cotton(n, seed + 6020 + n))
	_add(s, "bio/tundra/lichen0", _t_lichen_rock(seed + 6030))
	_add(s, "bio/tundra/lichen1", _t_reindeer(seed + 6031))
	for n in 2:
		var tf := _t_sedge_more(n)
		s.add("bio/tundra/sedge%d" % (n + 3), tf["img"], tf["origin"])
	# caribou walk (diagonal trot, the shared gait tables) and idle (head nod, tail and ear flick)
	var walk: Array = []
	var idle: Array = []
	for f in 6:
		walk.append(_caribou_pose(GAIT_BOB[f], GAIT_HBOB[f], [GAIT_ADX[f], GAIT_BDX[f], GAIT_BDX[f], GAIT_ADX[f]],
			[GAIT_ALIFT[f], GAIT_BLIFT[f], GAIT_BLIFT[f], GAIT_ALIFT[f]], false, false))
		idle.append(_caribou_pose(CARIBOU_IDLE_BOB[f], CARIBOU_IDLE_HBOB[f], [0, 0, 0, 0], [0, 0, 0, 0], f == 4, f == 1))
	s.add_anim("bio/tundra/caribou/walk", walk, 10.0, true, CARIBOU_ANIM_ORIGIN)
	s.add_anim("bio/tundra/caribou/idle", idle, 5.0, true, CARIBOU_ANIM_ORIGIN)
	var csh := Plants._shadow_sprite(14.0, 3.5, 1.0, 0.0)
	s.add("bio/tundra/caribou/walk.shadow", csh["img"], csh["origin"])
	s.add("bio/tundra/caribou/idle.shadow", csh["img"], csh["origin"])
	# the blizzard storm ambient (over layer)
	var bz: Array = []
	for f in BLIZZARD_FRAMES:
		bz.append(_t_blizzard(f, seed + 6050))
	s.add_anim("bio/tundra/blizzard", bz, 10.0, true, Vector2i.ZERO)

## Potato crop stages 0..3 for taiga, tundra and highlands (one rig, same pixels in each biome):
## 32x32, origin = tile centre (16, 16). 0 sprouts on hilled rows, 1 leafy, 2 flowering, 3 ripe
## (haulm yellowed, tubers dug out onto the ridges).
static func _build_potatoes(s, seed: int) -> void:
	for st in 4:
		var im := _potato(st, seed + 6100 + st * 11)
		for b in ["taiga", "tundra", "highlands"]:
			s.add("bio/%s/potato/%d" % [b, st], im, Vector2i(16, 16))

static func _potato(st: int, sd: int) -> Image:
	var f := P.FARMLAND
	var im := Px.img(32, 32)
	# two hilled rows across the whole tile (fields join left-right), in the field's own colours
	for gy in [12, 28]:
		for x in 32:
			var dug := st == 3 and Px.rand01(x >> 2, gy, sd + 9) < 0.35
			if not dug:
				if Px.rand01(x, gy, sd) > 0.35:
					Px.put(im, x, gy - 3, f[3])
				Px.put(im, x, gy - 2, f[3] if Px.rand01(x, gy, sd + 1) > 0.3 else f[2])
			Px.put(im, x, gy - 1, f[2])
			Px.put(im, x, gy, f[2] if (x + gy) % 3 != 0 else f[1])
			Px.put(im, x, gy + 1, f[0])
	var pl := Px.img(32, 32)
	var lp := {"H": POTATO_LEAF[4], "L": POTATO_LEAF[3], "M": POTATO_LEAF[2], "S": POTATO_LEAF[1]}
	var tp := {"a": POTATO_TUBER[4], "b": POTATO_TUBER[3], "c": POTATO_TUBER[2], "d": POTATO_TUBER[1]}
	for row in 2:
		var gy := 12 + row * 16
		for k in 2:
			var h := Px.hash3(sd, row, k)
			var x := 8 + k * 16 + (h % 3) - 1
			match st:
				0:
					Plants._stamp(pl, x - 2, gy - 5, POTATO_SPROUT, lp)
					if k == 0:
						# a later shoot just breaking the ridge between the two plants
						Px.put(pl, 16 + h % 2, gy - 3, POTATO_LEAF[3])
						Px.put(pl, 17 + h % 2, gy - 3, POTATO_LEAF[2])
				1:
					Plants._clump(pl, x + 0.5, gy - 3.0, 4.5 + (h % 2) * 0.5, 3.5, POTATO_LEAF, 0.3, sd + h % 97, CLEAR, false, 3.0, 0.06)
				2:
					Plants._clump(pl, x + 0.5, gy - 5.0, 7.0, 5.5, POTATO_LEAF, 0.2, sd + h % 97, CLEAR, false, 3.5, 0.06)
				3:
					Plants._clump(pl, x + 0.5, gy - 3.0, 6.0, 3.5, POTATO_DRY, 0.0, sd + h % 97, CLEAR, false, 3.0, 0.08)
			if st >= 1:
				# leaf gaps: dark notches break the dome into compound leaves
				for j in 6 + st * 2:
					var gx := x - 5 + Px.hash3(h, j, 1) % 11
					var gyy := gy - 8 + Px.hash3(h, j, 2) % 7
					if Px.get_a(pl, gx, gyy) > 0.5 and Px.get_a(pl, gx, gyy - 1) > 0.5 and Px.get_a(pl, gx - 1, gyy) > 0.5:
						Px.put(pl, gx, gyy, (POTATO_DRY if st == 3 else POTATO_LEAF)[1])
			if st == 2:
				var lilac := h % 3 == 0
				for j in 3:
					var fx := x - 4 + j * 4 + Px.hash3(h, j, 3) % 2
					var fy := gy - 10 + Px.hash3(h, j, 4) % 3 - (1 if j == 1 else 0)
					var pet: Color = POTATO_FLOWER[1] if lilac else POTATO_FLOWER[2]
					Px.put(pl, fx, fy - 1, pet)
					Px.put(pl, fx - 1, fy, pet)
					Px.put(pl, fx + 1, fy, POTATO_FLOWER[0] if lilac else POTATO_FLOWER[1])
					Px.put(pl, fx, fy + 1, POTATO_FLOWER[0] if lilac else POTATO_FLOWER[1])
					Px.put(pl, fx, fy, POTATO_FLOWER[3])
			if st == 3:
				for j in 2:
					var tx := x - 6 + j * 8 + Px.hash3(h, j, 5) % 2
					Plants._stamp(pl, tx, gy, POTATO_TUBER_STAMP, tp)
	Plants._outline(pl)
	im.blend_rect(pl, Rect2i(0, 0, 32, 32), Vector2i.ZERO)
	return im

# --- Tundra production: grounds, flora, caribou anims, blizzard, panel growth ---------------------

## Frost-sorted gravel and shore stones (ground channel), lake ice and meltwater (water channel),
## dwarf willow leaves (foliage channel), cotton-grass wool and pale reindeer lichen (fixed).
const TUNDRA_GRAVEL := [Color("#3a3640"), Color("#5a5560"), Color("#807a7e"), Color("#a8a19c"), Color("#d0cabe")]
const TUNDRA_ICE := [Color("#3e5a80"), Color("#6688b0"), Color("#94b4d2"), Color("#c4dcec"), Color("#eaf4fa")]
const TUNDRA_MELT := [Color("#1a2440"), Color("#233756"), Color("#2e4f72"), Color("#4a7696"), Color("#86aec4")]
const WILLOW := [Color("#23363a"), Color("#3a5a4e"), Color("#5e8262"), Color("#8eac7c"), Color("#c4d4a4")]
const COTTON := [Color("#98a0c8"), Color("#cedaf2"), Color("#e2f0fe")]
const LICHEN_PALE := [Color("#6e7a6a"), Color("#a2ae96"), Color("#cdd4bc"), Color("#eef0e0")]

## Caribou anims: the sample caribou redrawn per pose on a taller canvas (the antler tips clear the
## top), 5 px lower; origin between the feet. Legs as the sample: far hind, far fore, near hind, near fore.
const CARIBOU_ANIM_SIZE := Vector2i(46, 46)
const CARIBOU_SHIFT := 5
const CARIBOU_ANIM_ORIGIN := Vector2i(20, 42)
const CARIBOU_LEGS := [[12, false], [26, false], [14, true], [28, true]]
## Idle (5 fps): a slow breath lifts the barrel, the head dips to nose the snow, an ear flick, a tail flick.
const CARIBOU_IDLE_BOB := [0, 0, -1, -1, 0, 0]
const CARIBOU_IDLE_HBOB := [0, 0, 0, 1, 1, 0]
const BLIZZARD_FRAMES := 8

## Dwarf willow leaf mats [cx, cy, rx, ry], back to front.
const WILLOW_MATS := [
	[[20.0, 14.0, 7.0, 4.5], [12.0, 16.0, 6.0, 3.5], [28.0, 16.0, 6.5, 3.5], [17.0, 18.0, 5.0, 2.5], [25.0, 18.0, 5.0, 2.5]],
	[[22.0, 13.0, 6.0, 5.0], [16.0, 15.0, 5.0, 3.5], [27.0, 16.0, 4.5, 3.0], [20.0, 18.0, 6.0, 2.5]],
]
## Cotton-grass stems [top dx, height, lean] per variant; heads a lit wool, b wool, c shade.
const COTTON_STEMS := [
	[[-3, 11, -1], [0, 13, 0], [3, 10, 1]],
	[[-5, 9, -1], [-2, 12, 0], [1, 14, 0], [4, 11, 1], [6, 8, 2]],
	[[-2, 10, -1], [2, 12, 1]],
]
const COTTON_HEAD := [".aa.", "aaab", "abbb", ".bc."]
const COTTON_BUD := [".a.", "aab", ".b."]
const REINDEER_MATS := [[9.0, 9.0, 5.0, 3.5], [16.0, 9.5, 4.5, 3.0], [12.5, 10.5, 4.0, 2.5]]
## More sedge: h/l/m/d grass, r rust tips, s dark seed spikes.
const SEDGE_MORE := [
	["..r....h.", ".rl..h.lr", "rlm.hlmlm", "lmrhlmmrl", "lmmmmmmmd"],
	["..s....s.", "..s..s.l.", "..l..s.l.", ".hl..l.l.", "hl.hlm.lh", "lmmlmmmml", "lmmmmmmmd"],
]
## Sedge tussock for the tussock ground: h lit tips, l lit, m mid, d shade, o drop.
const TUSSOCK := ["..h..h.", ".hlh.lh", "hllllmd", "lllmmmd", ".mmmdd.", "..ooo.."]

## Tiling value noise with a tiling domain warp: organic blobs instead of lattice-aligned bars.
static func _t_warped(x: int, y: int, sd: int, cell: float) -> float:
	var wx := (Px.noise(x, y, sd + 101, 9.0, 64) - 0.5) * cell * 0.9
	var wy := (Px.noise(x, y, sd + 102, 9.0, 64) - 0.5) * cell * 0.9
	return Px.noise(x + wx, y + wy, sd, cell, 64)

## Plants._stamp that wraps (ground textures tile).
static func _t_wstamp(im: Image, x: int, y: int, rows: Array, pal: Dictionary) -> void:
	for j in rows.size():
		var row: String = rows[j]
		for i in row.length():
			if row[i] != ".":
				Terrain._wput(im, x + i, y + j, pal[row[i]])

## Frost-sorted gravel: loose grit over the whole tile (no flat fill), small lit pebbles in the polygon
## centres and bigger cobbles sorted into the troughs between them, moss in the troughs, a speck of orange
## lichen here and there. Every stone: one lit top-left pixel, shade on its lower right, one contact
## pixel. Torus distances and wrapped stamps so it tiles.
const GRAVEL_SMALL := [["ab", "cd"], ["abc", "bcd"], ["ab", "bc", ".d"], ["b", "d"]]
const GRAVEL_BIG := [[".abb", "abcc", "bccd", ".cdd"], ["abb.", "bccc", ".cdd"], [".ab.", "abcc", "bccd", "..d."],
	["abbc", "cccd"]]

static func _t_gravel(seed: int) -> Image:
	var gv: Array = TUNDRA_GRAVEL
	var im := Terrain._base(seed, [gv[1], gv[2], gv[2], gv[3]], [0.28, 0.6, 0.86], 5.0)
	var pts: Array = []
	for j in 4:
		for i in 4:
			var h := Px.hash3(i, j, seed)
			pts.append(Vector2i((i * 16 + 1 + h % 14 + (j % 2) * 8) & 63, j * 16 + 1 + (h >> 8) % 14))
	var trough := PackedByteArray()
	trough.resize(64 * 64)
	for y in 64:
		for x in 64:
			var d1 := 1e9
			var d2 := 1e9
			for p: Vector2i in pts:
				var ox: int = posmod(x - p.x + 32, 64) - 32
				var oy: int = posmod(y - p.y + 32, 64) - 32
				var d := sqrt(float(ox * ox + oy * oy))
				if d < d1:
					d2 = d1
					d1 = d
				elif d < d2:
					d2 = d
			var r := Px.rand01(x, y, seed + 2)
			if d2 - d1 < 1.8 + Px.noise(x, y, seed + 1, 4.0, 64) * 1.6:
				trough[y * 64 + x] = 1
				if r < 0.55:
					im.set_pixel(x, y, gv[1] if r < 0.4 else gv[0])
			elif r < 0.3:
				im.set_pixel(x, y, gv[1] if r < 0.12 else (gv[3] if r < 0.26 else gv[4]))
	var pb := {"a": gv[4], "b": gv[3], "c": gv[2], "d": gv[1]}
	for gy in range(0, 64, 4):
		for gx in range(0, 64, 4):
			var h := Px.hash3(gx, gy, seed + 4)
			var x: int = (gx + h % 4) & 63
			var y: int = (gy + (h >> 3) % 4) & 63
			var tr := trough[y * 64 + x] == 1
			if Px.rand01(gx, gy, seed + 5) > (0.62 if tr else 0.4):
				continue
			var st: Array = GRAVEL_BIG[(h >> 6) % 4] if tr and (h >> 9) % 3 != 0 else GRAVEL_SMALL[(h >> 6) % 4]
			_t_wstamp(im, x, y, st, pb)
			var row: String = st[st.size() - 1]
			Terrain._wput(im, x + row.length() - 1 + (h >> 11) % 2, y + st.size(), gv[0])
	for y in 64:
		for x in 64:
			var r := Px.rand01(x, y, seed + 6)
			if trough[y * 64 + x] == 1:
				if Px.noise(x, y, seed + 7, 6.0, 64) > 0.64 and r < 0.6:
					im.set_pixel(x, y, TUNDRA_GRASS[3] if r < 0.18 else TUNDRA_GRASS[2])
			elif r < 0.005:
				im.set_pixel(x, y, LICHEN[2])
				Terrain._wput(im, x + 1, y, LICHEN[1])
	return im

## Lake shore: wet gravel with shallow pools (dark bank edge, lit far rim), rimed cobbles, wash lines
## and stranded sedge.
static func _t_shore(seed: int) -> Image:
	var gv: Array = TUNDRA_GRAVEL
	var mt: Array = TUNDRA_MELT
	var im := Terrain._base(seed, [gv[1], gv[2], gv[3]], [0.4, 0.64], 7.0)
	var pool := PackedByteArray()
	pool.resize(64 * 64)
	for y in 64:
		for x in 64:
			if _t_warped(x, y, seed + 1, 10.0) > 0.75:
				pool[y * 64 + x] = 1
	for y in 64:
		for x in 64:
			if pool[y * 64 + x] == 1:
				var c: Color = mt[3]
				if pool[((y + 63) & 63) * 64 + x] == 0:
					c = mt[2]
				elif pool[((y + 1) & 63) * 64 + x] == 0:
					c = TUNDRA_ICE[3]
				elif Px.rand01(x, y, seed + 2) < 0.05:
					c = mt[4]
				im.set_pixel(x, y, c)
				continue
			for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(2, 0), Vector2i(-2, 0)]:
				if pool[((y + o.y) & 63) * 64 + ((x + o.x) & 63)] == 1:
					im.set_pixel(x, y, gv[1])
					break
	var cb := {"a": gv[4], "b": gv[3], "c": gv[2], "o": gv[0]}
	for gy in range(0, 64, 6):
		for gx in range(0, 64, 6):
			if Px.rand01(gx, gy, seed + 4) > 0.55:
				continue
			var h := Px.hash3(gx, gy, seed + 3)
			var x: int = gx + h % 4
			var y: int = gy + (h >> 4) % 4
			var wet := false
			for j in 4:
				for i in 4:
					if pool[((y + j) & 63) * 64 + ((x + i) & 63)] == 1:
						wet = true
			if wet:
				continue
			cb["a"] = SNOW[4] if h % 3 == 0 else gv[4]
			_t_wstamp(im, x, y, [".ab.", "abbc", ".cc.", ".oo."], cb)
	for k in 10:
		var h := Px.hash3(k, 4, seed + 5)
		var x: int = h % 64
		var y: int = (h >> 6) % 64
		for i in 3 + (h >> 12) % 3:
			if pool[y * 64 + ((x + i) & 63)] == 0:
				Terrain._wput(im, x + i, y, gv[1])
	for k in 8:
		var h := Px.hash3(k, 5, seed + 6)
		var x: int = h % 64
		var y: int = (h >> 6) % 64
		if pool[y * 64 + x] == 0:
			Terrain._wput(im, x, y, TUNDRA_GRASS[1])
			Terrain._wput(im, x + 1, y - 1, TUNDRA_GRASS[1])
			Terrain._wput(im, x + 1, y, TUNDRA_GRASS[2])
	return im

## Open meltwater: dark lake water with wind ripples (lit crest, dark trough) and a few pancake floes
## with raised rims casting a shadow on the water.
static func _t_melt(seed: int) -> Image:
	var mt: Array = TUNDRA_MELT
	var ic: Array = TUNDRA_ICE
	var im := Terrain._base(seed, [mt[1], mt[2]], [0.5], 10.0)
	for gy in range(0, 64, 5):
		for gx in range(0, 64, 8):
			if Px.rand01(gx, gy, seed + 1) > 0.7:
				continue
			var h := Px.hash3(gx, gy, seed + 2)
			var x: int = gx + h % 6
			var y: int = gy + (h >> 4) % 4
			for i in 3 + (h >> 8) % 3:
				Terrain._wput(im, x + i, y, mt[3])
				Terrain._wput(im, x + i + 1, y + 1, mt[1])
			if h % 3 == 0:
				Terrain._wput(im, x, y, mt[4])
	for k in 4:
		var h := Px.hash3(k, 7, seed + 3)
		var cx: float = float(h % 64)
		var cy: float = float((h >> 6) % 64)
		var rx: float = 2.6 + float((h >> 12) % 3)
		var ry: float = rx * 0.62
		for y in range(floori(cy - ry) - 1, ceili(cy + ry) + 2):
			for x in range(floori(cx - rx) - 1, ceili(cx + rx) + 1):
				var nx := (x + 0.5 - cx) / rx
				var ny := (y + 0.5 - cy) / ry
				var r2 := nx * nx + ny * ny
				if r2 <= 1.0:
					var c: Color = ic[3]
					if r2 > 0.5:
						c = ic[4] if ny < 0.15 else ic[2]
					Terrain._wput(im, x, y, c)
				else:
					var ny2 := (y - 0.5 - cy) / ry
					if nx * nx + ny2 * ny2 <= 1.0:
						Terrain._wput(im, x, y, mt[0])
	return im

## Lake ice: one calm, flat sheet of pale-blue ice with frost on it: single-pixel frost specks and very short
## diagonal hairlines, each kind spread evenly on its own (_spread), so the unmirrored 64 px cell has no
## cluster to find again one cell over (the open-water hole is tundra_melt; the pond in the sample's 2x view
## is the game's "ice" ground).
static func _t_ice(seed: int) -> Image:
	var ic: Array = TUNDRA_ICE
	var im := Terrain._base(seed, [ic[3]], [], 12.0)
	var taken: Array = []
	# hairline frost cracks: two pixels on a diagonal
	for p: Vector2i in _spread(seed + 31, 14.0):
		var dy: int = 1 if Px.hash3(p.x, p.y, seed + 32) % 2 == 0 else -1
		for j in 2:
			Terrain._wput(im, p.x + j, p.y + dy * j, ic[4])
			taken.append(Vector2i(p.x + j, p.y + dy * j))
	# frost specks
	for p: Vector2i in _spread(seed + 33, 7.5, taken, 7.5):
		Terrain._wput(im, p.x, p.y, ic[4])
	return im

## Wet tussock tundra: sedge tussocks standing in dark meltwater hollows, some with cotton-grass heads.
static func _t_tussock(seed: int) -> Image:
	var g: Array = TUNDRA_GRASS
	var mt: Array = TUNDRA_MELT
	var im := Terrain._base(seed, [g[0], g[1], g[2]], [0.35, 0.62], 6.0)
	var wet := PackedByteArray()
	wet.resize(64 * 64)
	for y in 64:
		for x in 64:
			if Px.noise(x, y, seed + 1, 10.0, 64) < 0.2:
				wet[y * 64 + x] = 1
	for y in 64:
		for x in 64:
			if wet[y * 64 + x] == 0:
				continue
			var c: Color = mt[1]
			if wet[((y + 63) & 63) * 64 + x] == 0:
				c = g[0]
			elif Px.noise(x, y, seed + 1, 10.0, 64) < 0.12:
				c = mt[2]
			elif Px.rand01(x, y, seed + 2) < 0.03:
				c = mt[3]
			im.set_pixel(x, y, c)
	var pal := {"h": g[4], "l": g[3], "m": g[2], "d": g[1], "o": g[0]}
	var hd := {"a": COTTON[2], "b": COTTON[1], "s": g[2]}
	for gy in range(0, 64, 8):
		for gx in range(0, 64, 8):
			if Px.rand01(gx, gy, seed + 3) > 0.62:
				continue
			var h := Px.hash3(gx, gy, seed + 4)
			var x: int = (gx + h % 7 + ((gy >> 3) % 2) * 4) & 63
			var y: int = gy + (h >> 4) % 5
			_t_wstamp(im, x, y, TUSSOCK, pal)
			if h % 5 < 2:
				_t_wstamp(im, x + 2 + (h >> 8) % 3, y - 3, ["ab", "bb", ".s", ".s"], hd)
	return im

## Dwarf (arctic) willow: a knee-high sprawl of leaf mats on creeping stems, with upright catkins
## (woolly white seed catkins and yellow pollen ones).
static func _t_willow(v: int, sd: int) -> Dictionary:
	var c := Px.img(40, 24)
	var w: Array = WILLOW
	for k in 4:
		var h := Px.hash3(sd, k, 1)
		var y0: int = 19 + h % 2
		var x1: int = (3 + h % 4) if k % 2 == 0 else (36 - h % 4)
		var y1: int = 16 + (h >> 4) % 4
		Px.line(c, 20, y0 - 1, x1, y1 - 1, P.BARK[2])
		Px.line(c, 20, y0, x1, y1, P.BARK[1])
	var mats: Array = WILLOW_MATS[v]
	var front: float = mats[mats.size() - 1][1]
	for k in mats.size():
		var m: Array = mats[k]
		Plants._clump(c, m[0], m[1], m[2], m[3], w, -0.5 if m[1] < front - 2.5 else 0.0, sd + k * 7, CLEAR, false, 3.0, 0.05)
	for y in 24:
		for x in 40:
			var col := c.get_pixel(x, y)
			if col.is_equal_approx(w[3]) and Px.rand01(x, y, sd + 1) < 0.12:
				c.set_pixel(x, y, w[4])
			elif col.is_equal_approx(w[2]) and Px.rand01(x, y, sd + 2) < 0.08:
				c.set_pixel(x, y, w[0])
	for j in (5 if v == 0 else 7):
		var h := Px.hash3(sd, j, 3)
		var x: int = 8 + h % 24
		var ty := -1
		for y in 24:
			if c.get_pixel(x, y).a > 0.5 and c.get_pixel(x + 1, y).a > 0.5:
				ty = y
				break
		if ty < 3:
			continue
		var yellow := (h >> 8) % 4 == 0
		var hi: Color = TUNDRA_GRASS[4] if yellow else COTTON[2]
		var mid: Color = TUNDRA_GRASS[3] if yellow else COTTON[1]
		var lo: Color = TUNDRA_GRASS[2] if yellow else COTTON[0]
		Px.put(c, x, ty - 3, hi)
		Px.put(c, x, ty - 2, hi)
		Px.put(c, x + 1, ty - 2, mid)
		Px.put(c, x, ty - 1, mid)
		Px.put(c, x + 1, ty - 1, lo)
		Px.put(c, x, ty, w[1])
	var d := Plants._finish(c, Vector2i(20, 20), Plants.SWAY_M)
	d["sh"] = [15.0, 3.5, 0.0, 0.0] if v == 0 else [10.0, 3.0, 0.0, 0.0]
	return d

## Cotton grass: white woolly heads (some still tight buds) on thin stems over a little sedge tuft.
static func _t_cotton(v: int, sd: int) -> Dictionary:
	var c := Px.img(24, 22)
	var g: Array = TUNDRA_GRASS
	var fx := 12
	var fy := 19
	var hp := {"a": COTTON[2], "b": COTTON[1], "c": COTTON[0]}
	var stems: Array = COTTON_STEMS[v]
	var tops: Array = []
	for k in stems.size():
		var e: Array = stems[k]
		var tx: int = fx + int(e[0]) + int(e[2])
		var ty: int = fy - int(e[1])
		tops.append(Vector2i(tx, ty))
		if Px.hash3(sd, k, 1) % 4 == 0:
			Plants._stamp(c, tx - 1, ty - 2, COTTON_BUD, hp)
		else:
			Plants._stamp(c, tx - 1, ty - 3, COTTON_HEAD, hp)
	Plants._stamp(c, fx - 3, fy - 3, ["h..l..h", ".hlhll.", "lmlmlmd", "mmmmmdd"],
		{"h": g[4], "l": g[3], "m": g[2], "d": g[1]})
	var d := Plants._finish(c, Vector2i(fx, fy), Plants.SWAY_M)
	# thin pale stalks go on after the outline: an inked 1 px stalk reads as a black insect leg
	var im: Image = d["img"]
	var off: Vector2i = d["origin"] - Vector2i(fx, fy)
	# soft wool: the ink ring round each head goes (white heads ringed in black read as a bug); only the
	# ring pixel right under a head stays, in the wool shade
	var w := im.get_width()
	var hgt := im.get_height()
	var src := im.duplicate()
	var ink := P.INK.to_rgba32()
	var wool := [COTTON[0].to_rgba32(), COTTON[1].to_rgba32(), COTTON[2].to_rgba32()]
	var rim: Color = COTTON[0]
	for y in hgt:
		for x in w:
			if src.get_pixel(x, y).to_rgba32() != ink:
				continue
			var by_wool := false
			var by_other := false
			for dv: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var q := Vector2i(x, y) + dv
				if q.x < 0 or q.y < 0 or q.x >= w or q.y >= hgt:
					continue
				var qc: Color = src.get_pixel(q.x, q.y)
				if qc.a < 0.5 or qc.to_rgba32() == ink:
					continue
				if wool.has(qc.to_rgba32()):
					by_wool = true
				else:
					by_other = true
			if by_wool and not by_other:
				var up := y > 0 and wool.has(src.get_pixel(x, y - 1).to_rgba32())
				im.set_pixel(x, y, rim if up else Color(0, 0, 0, 0))
	for k in tops.size():
		var e: Array = stems[k]
		var t: Vector2i = tops[k] + off
		var b := Vector2i(fx + (int(e[0]) >> 1), fy - 3) + off
		var n := maxi(absi(t.y - b.y), 1)
		for i in range(1, n):
			var px := Vector2i(roundi(lerpf(b.x, t.x, float(i) / n)), roundi(lerpf(b.y, t.y, float(i) / n)))
			if px.x >= 0 and px.y >= 0 and px.x < im.get_width() and px.y < im.get_height() and im.get_pixel(px.x, px.y).a < 0.5:
				im.set_pixel(px.x, px.y, g[3] if i > n / 2 else g[2])
	d["sh"] = [6.0, 2.0, 0.0, 0.0]
	return d

## A small stone spotted with orange map-lichen rosettes.
static func _t_lichen_rock(sd: int) -> Dictionary:
	var c := Px.img(28, 18)
	Plants._rock(c, 14.0, 14.0, 9.0, 5.0, sd)
	for k in 5:
		var h := Px.hash3(sd, k, 2)
		var x: int = 8 + h % 12
		var y: int = 6 + (h >> 4) % 4
		Px.tint(c, x, y, LICHEN[2])
		Px.tint(c, x + 1, y, LICHEN[1])
		Px.tint(c, x, y + 1, LICHEN[1])
		if h % 2 == 0:
			Px.tint(c, x - 1, y, LICHEN[3])
	var d := Plants._finish(c, Vector2i(14, 14), 0)
	d["sh"] = [10.0, 3.0, 0.0, 0.0]
	return d

## Reindeer lichen: pale grey-green coral cushions (the caribou's winter food).
static func _t_reindeer(sd: int) -> Dictionary:
	var c := Px.img(26, 14)
	var lp: Array = LICHEN_PALE
	for k in REINDEER_MATS.size():
		var m: Array = REINDEER_MATS[k]
		Plants._clump(c, m[0], m[1], m[2], m[3], lp, 0.0, sd + k * 5, CLEAR, false, 2.5, 0.08)
	for y in 14:
		for x in 26:
			var col := c.get_pixel(x, y)
			if col.a < 0.5:
				continue
			if Px.rand01(x, y, sd + 1) < 0.1:
				c.set_pixel(x, y, lp[0])
			elif col.is_equal_approx(lp[2]) and Px.rand01(x, y, sd + 2) < 0.2:
				c.set_pixel(x, y, lp[3])
	var d := Plants._finish(c, Vector2i(13, 13), 0)
	d["sh"] = [8.0, 2.5, 0.0, 0.0]
	return d

## Two more sedge clumps (rust-tipped, and one in dark seed).
static func _t_sedge_more(v: int) -> Dictionary:
	var c := Px.img(20, 16)
	var g: Array = TUNDRA_GRASS
	var rows: Array = SEDGE_MORE[v]
	var w: int = (rows[0] as String).length()
	Plants._stamp(c, 10 - (w >> 1), 12 - rows.size() + 1, rows,
		{"h": g[4], "l": g[3], "m": g[2], "d": g[1], "r": LICHEN[1], "s": CARIBOU[1]})
	return Plants._finish(c, Vector2i(10, 12), Plants.SWAY_M)

## One caribou anim frame: the sample's standing caribou (same parts, same colours) with the body bobbed,
## the head bobbed again on top, each hoof stepped dx and lifted, an ear flick and a tail flick.
static func _caribou_pose(bob: int, hbob: int, dx: Array, lift: Array, ear: bool, tail: bool) -> Image:
	var cw := CARIBOU_ANIM_SIZE.x
	var ch := CARIBOU_ANIM_SIZE.y
	var b: int = bob + CARIBOU_SHIFT
	var hb: int = bob + hbob + CARIBOU_SHIFT
	var im := Px.img(cw, ch)
	var L: Image
	for k in 4:
		L = Px.img(cw, ch)
		var x: int = CARIBOU_LEGS[k][0]
		var near: bool = CARIBOU_LEGS[k][1]
		var base: Color = CARIBOU[2] if near else CARIBOU[1]
		var top: int = 26 + b
		var fy: int = 40 - int(lift[k])
		var fx: int = x + int(dx[k])
		var span: int = maxi(fy - 4 - top, 1)
		for y in range(top, fy - 3):
			var lx: int = x + roundi(float(fx - x) * float(y - top) / float(span))
			Px.rect(L, lx, y, 2, 1, base)
			if near:
				Px.put(L, lx, y, CARIBOU[3])
		Px.rect(L, fx, fy - 3, 2, 2, CARIBOU_PALE[2] if near else CARIBOU_PALE[1])
		Px.rect(L, fx, fy - 1, 2, 2, CARIBOU[0])
		Chars._layer_on(im, L)
	L = Px.img(cw, ch)
	Px.ellipse(L, 20.0, 24.0 + b, 10.5, 6.0, CARIBOU[2])
	Px.ellipse(L, 25.5, 21.5 + b, 5.0, 5.0, CARIBOU[2])
	Chars._shade_blob(L, 19.0, 22.0 + b, 13.0, 8.5, CARIBOU, 1, 4)
	var src := L.duplicate() as Image
	for y in ch:
		for x in cw:
			if src.get_pixel(x, y).a < 0.5:
				continue
			var yy: int = y - b
			if yy >= 28 and x > 12 and x < 28:
				L.set_pixel(x, y, CARIBOU_PALE[1] if yy == 28 else CARIBOU_PALE[0])
			elif x <= 12 and yy >= 19 and yy <= 25:
				L.set_pixel(x, y, CARIBOU_PALE[3] if yy < 22 else CARIBOU_PALE[2])
	if tail:
		Px.rect(L, 10, 18 + b, 2, 2, CARIBOU_PALE[3])
		Px.put(L, 9, 17 + b, CARIBOU_PALE[2])
	Chars._layer_on(im, L)
	L = Px.img(cw, ch)
	var neck := PackedVector2Array([Vector2(24, 24 + b), Vector2(26, 16 + hb), Vector2(31, 9 + hb), Vector2(36, 10 + hb),
		Vector2(32, 18 + hb), Vector2(30, 27 + b)])
	var hx := 35.0
	var hy := 11.0 + hb
	Px.poly(L, neck, CARIBOU_PALE[2])
	Chars._shade_blob(L, hx - 4.0, hy + 4.0, 8.0, 9.0, CARIBOU_PALE, 0, 3)
	for k in 5:
		Px.rect(L, 27 + k, 23 - k * 2 + hb, 1, 3, CARIBOU_PALE[1])
	Chars._layer_on(im, L, CARIBOU[1])
	L = Px.img(cw, ch)
	_antler(L, hx + 1.0, hy - 2.0, false, ANTLER[1], ANTLER[1])
	Chars._layer_on(im, L)
	L = Px.img(cw, ch)
	Px.shaded_ellipse(L, hx, hy, 3.6, 2.9, CARIBOU, 2, 4, false, 0.6)
	Px.shaded_ellipse(L, hx + 3.4, hy + 1.6, 2.6, 2.0, CARIBOU, 1, 3, false, 0.6)
	Px.put(L, int(hx) + 5, int(hy) + 2, CARIBOU_PALE[2])
	Px.put(L, int(hx) + 1, int(hy) - 1, P.INK)
	Px.put(L, int(hx), int(hy) - 1, CARIBOU_PALE[3])
	if ear:
		Px.rect(L, int(hx) - 5, int(hy) - 2, 3, 1, CARIBOU[3])
	else:
		Px.rect(L, int(hx) - 4, int(hy) - 3, 2, 2, CARIBOU[3])
	Chars._layer_on(im, L)
	L = Px.img(cw, ch)
	_antler(L, hx - 1.0, hy - 2.0, false, ANTLER[2], ANTLER[3])
	Chars._layer_on(im, L)
	Chars._ink(im)
	return im

## Blizzard ambient (bio/tundra/blizzard, 8 frames at 10 fps, a 64 px tile, origin 0,0): unlit,
## wind-driven snow in three stepped-alpha depths over a light whiteout haze (SNOW[3] at 0.1..0.35 in
## drifting sheets, which washes out the busy plateau and mists the pines without hiding them). The tundra ground is near-white,
## so white alone vanishes: every streak and dash carries a cool blue-grey underside (SNOW[1] / SNOW[2]).
## Each depth drifts a whole tile per loop (far 8 px/frame, mid 16, near 24; all 8 down): seamless.
static func _t_blizzard(f: int, sd: int) -> Image:
	var im := Px.img(64, 64)
	var far_lo := Color(SNOW[2], 0.55)
	var far_hi := Color(SNOW[4], 0.65)
	var wisp := Color(SNOW[3], 0.4)
	var wisp_lo := Color(SNOW[2], 0.3)
	var mid_tail := Color(SNOW[3], 0.65)
	var mid := Color(SNOW[4], 0.85)
	var under := Color(SNOW[1], 0.5)
	var under_far := Color(SNOW[2], 0.45)
	var head := Color(SNOW[4], 1.0)
	# far specks, half cool, half lit
	for k in 44:
		var h := Px.hash3(k, 1, sd)
		var x: int = (h % 64 + f * 8) & 63
		var y: int = ((h >> 6) % 64 + ((h >> 12) + f) % 2) & 63
		_t_bz_put(im, x, y, far_lo if k % 2 == 0 else far_hi)
	# spindrift wisps: short dithered bands along the wind (mid speed)
	for k in 3:
		var h := Px.hash3(k, 4, sd)
		var x: int = (h % 64 + f * 16) & 63
		var y: int = ((h >> 6) % 64 + f * 8) & 63
		for i in 10 + (h >> 12) % 5:
			for r in 2:
				if (i + r) % 2 == 0:
					_t_bz_put(im, (x - i) & 63, (y - ((i * 11) >> 5) + r) & 63, wisp if r == 0 else wisp_lo)
	# mid dashes: lit head, pale tail, cool underside
	for k in 24:
		var h := Px.hash3(k, 2, sd)
		var x: int = (h % 64 + f * 16) & 63
		var y: int = ((h >> 6) % 64 + f * 8) & 63
		im.set_pixel(x, y, mid)
		im.set_pixel((x - 1) & 63, y, mid)
		im.set_pixel((x - 2) & 63, y, mid_tail)
		_t_bz_put(im, (x - 1) & 63, (y + 1) & 63, under_far)
		_t_bz_put(im, (x - 2) & 63, (y + 1) & 63, under_far)
	# near streaks along the wind: white head fading to a pale tail, a blue-grey underside beneath
	for k in 14:
		var h := Px.hash3(k, 3, sd)
		var x: int = (h % 64 + f * 24) & 63
		var y: int = ((h >> 6) % 64 + f * 8) & 63
		var n: int = 7 + (h >> 12) % 4
		for j in range(n, -1, -1):
			var px: int = (x - j) & 63
			var py: int = (y - ((j * 11) >> 5)) & 63
			im.set_pixel(px, py, head if j < 2 else (mid if j < 4 else mid_tail))
			if j >= 1 and j < n:
				_t_bz_put(im, px, (py + 1) & 63, under if j < 4 else under_far)
	# the haze under it all: drifting sheets (tiling noise squashed 2:1 along the wind, sliding a whole
	# tile per loop) so the whiteout is patchy and its edge never reads as the 64 px tile grid
	for y in 64:
		for x in 64:
			var sh := Px.noise((x - f * 8) & 63, (2 * (y - f * 8)) & 63, sd + 7, 16.0, 64)
			var va := 0.1 + 0.0625 * clampi(roundi(sh * 4.0), 0, 4)
			var c := im.get_pixel(x, y)
			# a flake keeps its own ramp colour and only gains the haze's cover (palette-only: no blended RGB)
			im.set_pixel(x, y, Color(SNOW[3], va) if c.a <= 0.0 else Color(c, c.a + va * (1.0 - c.a)))
	return im

## Sets a blizzard pixel only where the tile is still empty (undersides never cover a lit flake).
static func _t_bz_put(im: Image, x: int, y: int, c: Color) -> void:
	if im.get_pixel(x, y).a <= 0.0:
		im.set_pixel(x, y, c)

## Panel growth, all outside the sample's hand-laid 2x view (which stays byte-identical): gravel,
## tussock, shore, lake ice and open melt grounds, a potato field, willows, cotton grass, lichens, a
## migrating caribou herd, a wolf, iron and coal, and a blizzard rolling in over the ridge.
static func _t_free(x: int, y: int) -> bool:
	return x <= 10 or x >= 21 or y <= 11 or y >= 24

## Hub.blob limited to tiles outside the 2x view.
static func _t_blob(m: Array, cx: float, cy: float, rx: float, ry: float, ch: String, seed: int,
		rough: float, under: String) -> void:
	for y in range(floori(cy - ry) - 2, ceili(cy + ry) + 3):
		for x in range(floori(cx - rx) - 2, ceili(cx + rx) + 3):
			if x < 0 or y < 0 or x >= Hub.MAP_W or y >= Hub.MAP_H or not _t_free(x, y):
				continue
			var d := Vector2((x + 0.5 - cx) / rx, (y + 0.5 - cy) / ry).length()
			var n := (Px.noise(x, y, seed, 2.5) - 0.5) * 2.0 * rough
			if d < 1.0 + n and under.contains(Hub.at(m, x, y)):
				Hub.put(m, x, y, ch)

static func _t_panel_grounds() -> Dictionary:
	return {
		"g": ["tundra_gravel", 3.0, 4.0, 3.0, TUNDRA_GRAVEL[0]],
		"u": ["tundra_tussock", 4.0, 4.0, 5.0, TUNDRA_GRASS[0]],
		"s": ["tundra_shore", 2.0, 4.0, 3.0, TUNDRA_GRAVEL[1]],
		"I": ["tundra_ice", 1.0, 0.0, 0.0, TUNDRA_ICE[0]],
		"w": ["tundra_melt", 0.0, 0.0, 0.0, TUNDRA_MELT[0]],
		"f": ["farmland", 2.0, 2.0, 1.0, P.FARMLAND[0]],
	}

static func _t_grow_map(m: Array) -> void:
	_t_blob(m, 23.5, 28.0, 5.6, 3.9, "s", 6061, 0.3, ".tm")
	_t_blob(m, 23.5, 28.0, 4.5, 3.0, "I", 23, 0.25, "is")
	# the melt hole: a slanted two-row pool (a round 3x3 blob rendered as a heart)
	for p: Vector2i in [Vector2i(23, 28), Vector2i(24, 28), Vector2i(25, 28), Vector2i(24, 29), Vector2i(25, 29),
			Vector2i(26, 29)]:
		if Hub.at(m, p.x, p.y) == "I":
			Hub.put(m, p.x, p.y, "w")
	_t_blob(m, 9.0, 17.5, 2.6, 1.8, "g", 6063, 0.35, ".tm")
	# tussock: a main blob set low enough that the 2x view cap (row 24) does not square its top, plus two
	# offset lobes so no edge runs straight along a tile row or column
	_t_blob(m, 11.2, 26.7, 3.4, 1.9, "u", 6064, 0.5, ".tm")
	_t_blob(m, 8.4, 25.4, 1.5, 1.2, "u", 6065, 0.45, ".tm")
	_t_blob(m, 14.2, 27.9, 1.7, 1.1, "u", 6066, 0.45, ".tm")
	# stagger the west end so its outline steps (cols 7, 6, 8, 9) instead of running straight down col 7
	for p: Vector2i in [Vector2i(6, 26), Vector2i(9, 28), Vector2i(10, 28)]:
		if ".m".contains(Hub.at(m, p.x, p.y)):
			Hub.put(m, p.x, p.y, "u")
	if Hub.at(m, 7, 27) == "u":
		Hub.put(m, 7, 27, "m")
	for y in range(9, 11):
		for x in range(21, 25):
			Hub.put(m, x, y, "f")

static func _t_grow_objects(m: Array, o: Array, over: Array) -> void:
	var skip := Hub.VIEW_2X.grow(48)
	Hub.scatter(m, "m", ["bio/tundra/willow0", "bio/tundra/willow1"], 0.14, 6070, o, true, skip, 26)
	Hub.scatter(m, ".", ["bio/tundra/willow0"], 0.03, 6071, o, true, skip, 26)
	Hub.scatter(m, "u", ["bio/tundra/cottongrass0", "bio/tundra/cottongrass1", "bio/tundra/cottongrass2"], 0.6, 6072, o,
		true, skip, 24)
	Hub.scatter(m, "u", ["bio/tundra/cottongrass1", "bio/tundra/sedge3"], 0.5, 6073, o, true, skip, 12)
	Hub.scatter(m, "s", ["bio/tundra/willow1", "bio/tundra/cottongrass1", "bio/tundra/lichen0"], 0.3, 6074, o, false, skip, 26)
	Hub.scatter(m, "g", ["bio/tundra/lichen0", "bio/tundra/lichen1"], 0.55, 6075, o, false, skip, 24)
	Hub.scatter(m, "m", ["bio/tundra/lichen1"], 0.12, 6076, o, false, skip, 14)
	Hub.scatter(m, "m.", ["bio/tundra/sedge3", "bio/tundra/sedge4"], 0.12, 6077, o, true, skip, 18)
	for e in [[13.0, 25.8], [15.4, 26.5], [17.9, 25.9], [9.3, 22.8]]:
		o.append(Hub.obj("bio/tundra/caribou/walk", e[0], e[1]))
	o.append(Hub.obj("bio/tundra/caribou/idle", 21.8, 17.5))
	o.append(Hub.obj("bio/tundra/caribou/idle", 22.9, 19.0, true))
	o.append(Hub.obj("bio/tundra/wolf/walk", 10.4, 27.6))
	o.append(Hub.obj("bio/tundra/wolf/idle", 21.4, 24.9, true))
	o.append(Hub.obj("bio/tundra/iron/0", 9.6, 18.6))
	o.append(Hub.obj("bio/tundra/coal/0", 8.4, 16.9))
	for k in 4:
		o.append(["bio/tundra/potato/%d" % k, (21 + k) * 32 + 16, 9 * 32 + 16, false, false])
		o.append(["bio/tundra/potato/%d" % [3, 3, 2, 2][k], (21 + k) * 32 + 16, 10 * 32 + 16, false, false])
	# the blizzard rolls in over the ridge and thins down the far side: core tiles carry their own alpha
	# and two rings of fainter tiles (x0.45, x0.2) feather the haze edge. All tiles sit on one 64 px grid
	# at y = 252 + 64k, so they all show the same anim frame and the tile wraps seamlessly; none touches
	# the 2x view.
	var core := {}
	for k in 8:
		for r in 3:
			core[Vector2i(4 + k, r)] = [0.95, 0.8, 0.65][r]
	for i in 7:
		core[Vector2i(10, 3 + i)] = 0.6 * (1.0 - i * 0.08)
		core[Vector2i(11, 3 + i)] = 0.8 * (1.0 - i * 0.08)
	var view := Rect2(Hub.VIEW_2X)
	for ty in range(-2, 12):
		for tx in range(2, 15):
			var a := 0.0
			for c: Vector2i in core:
				var d: int = maxi(absi(c.x - tx), absi(c.y - ty))
				if d <= 2:
					var fall: float = [1.0, 0.45, 0.2][d]
					a = maxf(a, float(core[c]) * fall)
			if a > 0.0 and not Rect2(tx * 64, 252 + ty * 64, 64, 64).intersects(view):
				over.append(["bio/tundra/blizzard", tx * 64, 252 + ty * 64, a])

static func _tundra_grounds() -> Dictionary:
	return {
		K_OPEN: ["tundra_snow", 7.0, 6.0, 5.0, SNOW[1]],
		K_FOREST: ["tundra_moss", 5.0, 4.0, 4.0, TUNDRA_GRASS[0]],
		K_ROCK: ["tundra_gravel", 3.0, 4.0, 3.0, TUNDRA_GRAVEL[0]],
		K_SHORE: ["tundra_shore", 2.0, 4.0, 3.0, TUNDRA_GRAVEL[1]],
		K_WATER: ["tundra_melt", 0.0, 0.0, 0.0, TUNDRA_MELT[0]],
		K_HIGH: ["tundra_highland", 9.0, 4.0, 2.0, P.INK],
		K_ICE: ["tundra_ice", 1.0, 0.0, 0.0, TUNDRA_ICE[0]],
		K_SPARE: ["tundra_tussock", 4.0, 4.0, 5.0, TUNDRA_GRASS[0]],
	}

static func _tundra_ramps() -> Dictionary:
	return {
		"fixed": [LICHEN, CLOUDBERRY, CARIBOU, CARIBOU_PALE, ANTLER, COTTON, LICHEN_PALE] + _wolf_fixed(WOLF_WHITE) +
			_potato_fixed() + _deposit_fixed() + SAMPLE_FIXED,
		"foliage": [
			{"name": "snow pine", "PINE_HI": Plants.PINE_HI, "TUNDRA_LEAF": TUNDRA_LEAF, "WILLOW": WILLOW},
			{"name": "black spruce", "PINE_HI": _hex("121e2a 1a3038 26463f 3a5e48 5c7c56 8aa070"), "TUNDRA_LEAF": _hex("1a2630 283c3c 3e5848 5e7a56 92a676"), "WILLOW": _hex("1e2a32 324640 4e6650 74885e a8b484")},
			{"name": "autumn rust", "PINE_HI": _hex("1e2a2a 34443a 4e6040 74804a a2a058 d0c070"), "TUNDRA_LEAF": _hex("3a1e22 6a2c26 a0482c cc7a38 ecb458"), "WILLOW": _hex("3a2a1e 6a4a24 9e7a2c cca23c f0d470")},
			{"name": "hoarfrost", "PINE_HI": _hex("24384a 3a5a64 5a7c7e 7ea092 a8c4aa d4e4c8"), "TUNDRA_LEAF": _hex("28384a 42586a 66807e 92a896 c4d4c0"), "WILLOW": _hex("2c3a4a 4a5e66 72887e 9cb09c cad8c4")},
		],
		"ground": [
			{"name": "blue snow", "SNOW": SNOW, "TUNDRA_GRASS": TUNDRA_GRASS, "TUNDRA_GRAVEL": TUNDRA_GRAVEL},
			{"name": "windswept grey", "SNOW": _hex("555a6e 80869c acb2c2 d6dae2 f4f4f2"), "TUNDRA_GRASS": _hex("34363a 545748 7a7c58 a6a370 d0c898"), "TUNDRA_GRAVEL": _hex("3c3a3e 5e5c60 86827e aeaaa2 d6d2c6")},
			{"name": "spring thaw", "SNOW": _hex("525e7a 7e8ca8 a8b8d4 cadaf2 e4f0fe"), "TUNDRA_GRASS": _hex("2e3a2c 4a5e38 6e8640 9cae54 ccd480"), "TUNDRA_GRAVEL": _hex("3e3430 62524a 8a7666 b29e88 d8c8b0")},
			{"name": "polar dusk", "SNOW": _hex("3a3c78 5c64ac 8c96d4 bcc4ec e8eaf8"), "TUNDRA_GRASS": _hex("262a40 3e4652 5e6a5e 868c6e b4b090"), "TUNDRA_GRAVEL": _hex("302c44 4c4664 6e6a86 9894a8 c4c0cc")},
		],
		"water": [
			{"name": "blue lake", "TUNDRA_ICE": TUNDRA_ICE, "TUNDRA_MELT": TUNDRA_MELT},
			{"name": "glacial teal", "TUNDRA_ICE": _hex("2e6a78 4e9aa4 80c4c8 b4e2e0 e4f6f4"), "TUNDRA_MELT": _hex("10303a 164450 1e5e68 2e8488 6abcb6")},
			{"name": "black lake", "TUNDRA_ICE": _hex("343c52 545e78 7e8aa0 aeb8c8 dce2ea"), "TUNDRA_MELT": _hex("0e1220 161c2e 222c42 384660 66788e")},
			{"name": "silt milk", "TUNDRA_ICE": _hex("5a7a7a 84a4a0 aec8c0 d2e4dc eef6f0"), "TUNDRA_MELT": _hex("2a4440 3a5c56 50786c 6e9886 a4c4b0")},
		],
	}

# ==================================================================================================
# TAIGA production (sub-lane taiga: edit only between this banner and the HIGHLANDS banner; the panel
# is _taiga_panel() in here). Also owns the shared wolf rig (bio/taiga|tundra|steppe/wolf/walk and
# /idle), the WOLF_* ramps and _wolf_fixed().
# ==================================================================================================

## Shared wolf coats (fixed in every biome that has the wolf): grey timber, white arctic, tawny steppe.
const WOLF_GREY := [Color("#22202c"), Color("#3c3a48"), Color("#5e5c68"), Color("#8a8890"), Color("#bdbcc0")]
const WOLF_WHITE := [Color("#545a78"), Color("#8890aa"), Color("#bcc2d2"), Color("#e4e6ec"), Color("#faf8f4")]
const WOLF_TAWNY := [Color("#2e2020"), Color("#54382c"), Color("#80583c"), Color("#a8804e"), Color("#d2ae78")]

## Taiga variant-0 ramps (dark -> light). Foliage channel: SPRUCE, LARCH, BIRCH_LEAF, UNDER. Ground channel:
## LITTER, MOSS, TAIGA_LICHEN, GRANITE, SHORE, BOG. Water channel: LAKE, TAIGA_ICE.
const SPRUCE := [Color("#111c28"), Color("#172d35"), Color("#1f4041"), Color("#2c574c"), Color("#43725a"), Color("#77996c")]
const LARCH := [Color("#1f2e2a"), Color("#34452f"), Color("#4f6238"), Color("#6f7f45"), Color("#95a05a"), Color("#bfc283")]
const BIRCH_LEAF := [Color("#1e322e"), Color("#30493a"), Color("#466244"), Color("#627c50"), Color("#8ea068")]
const UNDER := [Color("#1a2a2a"), Color("#28423a"), Color("#3f5e40"), Color("#62804a"), Color("#93a85e")]
const LITTER := [Color("#241a22"), Color("#3a2828"), Color("#563b30"), Color("#76543c"), Color("#987552")]
const MOSS := [Color("#1f3130"), Color("#2e4a3a"), Color("#45663f"), Color("#668448"), Color("#93a75e")]
const TAIGA_LICHEN := [Color("#6f8478"), Color("#9db0a0"), Color("#c9d6c0"), Color("#e8eedc")]
const GRANITE := [Color("#2d2a3c"), Color("#4b4656"), Color("#6f6874"), Color("#988e94"), Color("#c4b8b6")]
const SHORE := [Color("#3a3438"), Color("#5c534e"), Color("#82766a"), Color("#a89a86"), Color("#d0c4aa")]
const BOG := [Color("#2a2228"), Color("#4a3234"), Color("#6e4a3a"), Color("#8c6a44"), Color("#a89a56")]
const LAKE := [Color("#101a2c"), Color("#16283e"), Color("#1e3a52"), Color("#2c5468"), Color("#4d7a86"), Color("#8fb3b4")]
const TAIGA_ICE := [Color("#4e6a96"), Color("#7c9cc4"), Color("#b4cce4"), Color("#e2f0f6")]
## Fixed taiga colours (never recoloured): elk coat + pale legs, birch bark + its black marks, berries,
## cut wood (log / stump end grain).
const ELK := [Color("#1c1418"), Color("#33241f"), Color("#4e3627"), Color("#6e4e34"), Color("#94704a")]
const ELK_PALE := [Color("#5a4c48"), Color("#8a7a6c"), Color("#b8a690"), Color("#ddcdb0")]
const BIRCH_BARK := [Color("#8e8a9c"), Color("#bdb8c4"), Color("#e4e0e2"), Color("#faf6ee")]
const BIRCH_MARK := [Color("#2b2530"), Color("#4a4250")]
const BLUEBERRY := [Color("#1e2048"), Color("#34407a"), Color("#5a70b0"), Color("#a6bce0")]
const LINGONBERRY := [Color("#5a1a2a"), Color("#9a2a34"), Color("#d4483e"), Color("#f6907a")]
const WOOD := [Color("#5e3a30"), Color("#8c5e42"), Color("#b8875a"), Color("#dcb47c")]

static func _build_taiga(s, seed: int) -> void:
	_build_taiga_grounds(s, seed)
	_build_taiga_flora(s, seed)
	_build_elk(s)
	_build_taiga_snow(s, seed)

## bio/taiga/snow: a seamless 64x64 tile of falling snow, 16 frames at 8 fps, origin (0, 0). Near flakes
## (2x2, lit top-left) fall 8 px a frame, far flakes (1 px) 4 px, so both wrap exactly once per loop;
## every flake drifts on its own sine. No outline: the panel lays it over the map as weather.
static func _build_taiga_snow(s, seed: int) -> void:
	var frames: Array = []
	for f in 16:
		var im := Px.img(64, 64)
		for i in 30:
			var near := i % 3 == 0
			var x0 := Px.hash3(i, 1, seed + 5500) % 64
			var y0 := Px.hash3(i, 2, seed + 5500) % 64
			var ph := float(Px.hash3(i, 3, seed + 5500) % 64) / 64.0 * TAU
			var amp := 2.0 if near else 1.0
			var x := posmod(x0 + roundi(amp * sin(TAU * f / 16.0 + ph)), 64)
			var y := posmod(y0 + (8 if near else 4) * f, 64)
			if near:
				im.set_pixel(x, y, P.WHITE)
				im.set_pixel((x + 1) % 64, y, SNOW[4])
				im.set_pixel(x, (y + 1) % 64, SNOW[4])
				im.set_pixel((x + 1) % 64, (y + 1) % 64, SNOW[2])
			else:
				im.set_pixel(x, y, SNOW[3] if i % 2 == 0 else SNOW[4])
		frames.append(im)
	s.add_anim("bio/taiga/snow", frames, 8.0, true, Vector2i.ZERO)

## Elk (the Eurasian moose) cell: faces right, origin between the hooves, hoof row y 46.
const ELK_CELL := Vector2i(60, 48)
const ELK_ORIGIN := Vector2i(27, 46)
## The two palmate antlers as offsets from their burrs: the near palm a broad plate fanning up and back
## over the neck, six short tines on its rim; the far palm rising up and forward over the face. Together
## they open a wide bowl, wider than the head (the moose read at 1x).
const ELK_NEAR_PALM := [Vector2(0.8, 0.6), Vector2(-1.5, -1.0), Vector2(-4.0, -4.0), Vector2(-6.4, -7.2),
	Vector2(-8.6, -8.4), Vector2(-10.6, -10.0), Vector2(-8.4, -9.4), Vector2(-8.8, -12.6), Vector2(-6.8, -11.0),
	Vector2(-5.8, -13.8), Vector2(-4.4, -11.8), Vector2(-2.6, -14.0), Vector2(-1.6, -11.8), Vector2(0.4, -13.4),
	Vector2(0.6, -10.8), Vector2(2.8, -11.8), Vector2(1.8, -9.0), Vector2(1.4, -5.0), Vector2(1.5, -0.5)]
const ELK_FAR_PALM := [Vector2(-1.0, 0.5), Vector2(1.0, -1.0), Vector2(3.5, -3.6), Vector2(5.6, -6.2),
	Vector2(8.0, -7.4), Vector2(6.6, -8.4), Vector2(7.6, -10.4), Vector2(5.4, -9.8), Vector2(5.0, -12.4),
	Vector2(3.4, -10.6), Vector2(2.0, -12.6), Vector2(0.6, -10.2), Vector2(-0.6, -6.0), Vector2(-0.8, -2.0)]

## bio/taiga/elk/walk (10 fps) and idle (5 fps), 6 frames each, plus their ground shadows.
static func _build_elk(s) -> void:
	var walk: Array = []
	var idle: Array = []
	for f in 6:
		walk.append(_elk(f, true))
		idle.append(_elk(f, false))
	s.add_anim("bio/taiga/elk/walk", walk, 10.0, true, ELK_ORIGIN)
	s.add_anim("bio/taiga/elk/idle", idle, 5.0, true, ELK_ORIGIN)
	var sh := Plants._shadow_sprite(17.0, 3.5, 1.0, 0.0)
	s.add("bio/taiga/elk/walk.shadow", sh["img"], sh["origin"])
	s.add("bio/taiga/elk/idle.shadow", sh["img"], sh["origin"])

## One long elk leg: dark upper leg (hind legs set back with a hock), grey-brown stocking below the
## knee, dark hoof on row `bot`. Far legs one step darker.
static func _elk_leg(L: Image, x: int, top: int, bot: int, far: bool, hind: bool) -> void:
	var d := 1 if far else 2
	var kn := top + roundi((bot - top) * 0.45)
	var ux := x + 1 if hind else x
	Px.rect(L, ux, top, 3, kn - top, ELK[d])
	Px.rect(L, ux, top, 1, kn - top, ELK[d + 1])
	if hind:
		Px.put(L, x - 1, kn, ELK[d])
	Px.rect(L, x, kn, 2, bot - kn, ELK[2] if far else ELK_PALE[0])
	Px.rect(L, x, kn, 1, bot - kn, ELK_PALE[0] if far else ELK_PALE[1])
	Px.rect(L, x, bot - 1, 2, 1, ELK[d - 1])
	Px.rect(L, x, bot, 3, 1, ELK[0])

## One palmate antler with its burr at (ax, ay): a tan palm, lit on its upper-left rim, the dish and beam
## near the burr and the lower-right edge dark, the tine tips bleached pale; the far antler a full step
## darker.
static func _elk_antler(L: Image, ax: float, ay: float, near: bool) -> void:
	var pts := PackedVector2Array()
	for p in (ELK_NEAR_PALM if near else ELK_FAR_PALM):
		pts.append(Vector2(ax, ay) + p)
	var fill: Color = ANTLER[1] if near else ANTLER[0]
	var lit: Color = ANTLER[2] if near else ANTLER[1]
	var tip: Color = ANTLER[3] if near else ANTLER[2]
	var dark: Color = ANTLER[0] if near else ELK[1]
	Px.poly(L, pts, fill)
	var src := L.duplicate() as Image
	var ur := src.get_used_rect()
	for y in range(ur.position.y, ur.end.y):
		for x in range(ur.position.x, ur.end.x):
			if src.get_pixel(x, y).a < 0.5:
				continue
			var open_up := Px.get_a(src, x, y - 1) < 0.5
			var side := Px.get_a(src, x - 1, y) < 0.5 or Px.get_a(src, x + 1, y) < 0.5
			if y <= roundi(ay) - 6 and open_up and side:
				L.set_pixel(x, y, tip)
			elif open_up or Px.get_a(src, x - 1, y) < 0.5:
				L.set_pixel(x, y, lit)
			elif Px.get_a(src, x + 1, y) < 0.5 or Px.get_a(src, x, y + 1) < 0.5 or y > roundi(ay) - 5:
				L.set_pixel(x, y, dark)
	Px.rect(L, roundi(ax) - 1, roundi(ay) - 1, 2, 2, ELK[1])

## Elk facing right (60x48, origin (27, 46)): short deep barrel under a tall shoulder hump, the back
## falling to a low rump, long stockinged legs, the head hung low with an overhanging grey muzzle and a
## long throat bell, broad palmate antlers. walk: 6 frames (GAIT_*, 1.5x stride, 2 px lift); idle: the
## head dips to browse, ear flick, blink.
static func _elk(f: int, walk: bool) -> Image:
	var by: int = GAIT_BOB[f] if walk else [0, 0, 0, 1, 1, 0][f]
	var hb: int = GAIT_HBOB[f] if walk else [0, 0, 1, 2, 1, 0][f]
	var im := Px.img(ELK_CELL.x, ELK_CELL.y)
	# legs: far pair darker; gait pairs a = far hind + near fore, b = near hind + far fore
	var far := Px.img(ELK_CELL.x, ELK_CELL.y)
	var near := Px.img(ELK_CELL.x, ELK_CELL.y)
	var lx := [14, 31, 17, 34]
	for i in 4:
		var pa := i == 0 or i == 3
		var dx := 0
		var lift := 0
		if walk:
			dx = roundi((GAIT_ADX[f] if pa else GAIT_BDX[f]) * 1.5)
			lift = (GAIT_ALIFT[f] if pa else GAIT_BLIFT[f]) * 2
		_elk_leg(far if i < 2 else near, lx[i] + dx, 24 + by, 46 - lift, i < 2, i % 2 == 0)
	# body: rump, barrel, shoulder hump, chest and the thick neck that carries the head low, one form
	var hy := 20.5 + by + hb
	var iy := roundi(hy)
	var b := Px.img(ELK_CELL.x, ELK_CELL.y)
	# a short deep barrel; the back falls steeply from the tall shoulder hump to the low rump
	Px.ellipse(b, 16.0, 21.0 + by, 5.5, 5.5, ELK[2])
	Px.ellipse(b, 23.0, 21.5 + by, 8.0, 5.5, ELK[2])
	Px.ellipse(b, 28.5, 15.5 + by, 6.5, 8.5, ELK[2])
	Px.ellipse(b, 33.5, 21.5 + by, 4.5, 5.5, ELK[2])
	Px.poly(b, PackedVector2Array([Vector2(26, 8.0 + by), Vector2(32, 8.5 + by), Vector2(42.5, hy - 3.5),
		Vector2(44, hy + 2.5), Vector2(38, 26.5 + by), Vector2(32, 27.0 + by)]), ELK[2])
	Px.rect(b, 10, 17 + by, 2, 3, ELK[2])
	Chars._shade_blob(b, 25.0, 16.0 + by, 18.0, 11.0, ELK, 1, 3, 0.4)
	var src := b.duplicate() as Image
	var ur := src.get_used_rect()
	for x in range(ur.position.x, ur.end.x):
		var top := -1
		for y in range(ur.position.y, ur.end.y):
			if src.get_pixel(x, y).a > 0.5:
				top = y
				break
		if top < 0:
			continue
		var bot := top
		while bot + 1 < ELK_CELL.y and src.get_pixel(x, bot + 1).a > 0.5:
			bot += 1
		if x >= 23 and x <= 41:   # shaggy dark mane along hump and neck, sunlit on its rising side
			b.set_pixel(x, top + 1, ELK[1])
			b.set_pixel(x, top, ELK[4] if x < 29 else ELK[1])
			if Px.hash3(x, 3, 11) % 2 == 0 and top > 0:
				b.set_pixel(x, top - 1, ELK[1])
		elif x >= 9 and x < 23:   # sunlit back line
			b.set_pixel(x, top, ELK[3])
		if x >= 16 and x <= 33:   # dark belly
			b.set_pixel(x, bot, ELK[0])
			b.set_pixel(x, bot - 1, ELK[1])
	# head hung low off the neck: long sloping face, overhanging grey muzzle, dark throat bell
	var h := Px.img(ELK_CELL.x, ELK_CELL.y)
	Px.ellipse(h, 45.0, hy, 4.2, 3.6, ELK[2])
	Px.poly(h, PackedVector2Array([Vector2(43.5, hy - 3.2), Vector2(48.5, hy - 1.8), Vector2(53, hy + 0.8),
		Vector2(56.2, hy + 3.0), Vector2(57.2, hy + 5.6), Vector2(56.4, hy + 8.6), Vector2(54.0, hy + 7.0),
		Vector2(52.6, hy + 7.8), Vector2(48, hy + 6.8), Vector2(43, hy + 3.4)]), ELK[2])
	Chars._shade_blob(h, 47.0, hy - 0.5, 11.0, 8.0, ELK, 1, 3, 0.45)
	var hs := h.duplicate() as Image
	var hr := hs.get_used_rect()
	for x in range(hr.position.x, hr.end.x):
		var top := -1
		for y in range(hr.position.y, hr.end.y):
			if hs.get_pixel(x, y).a > 0.5:
				top = y
				break
		if top < 0:
			continue
		if x >= 43 and x <= 53:   # sunlit forehead and nose ridge
			h.set_pixel(x, top, ELK[4])
			h.set_pixel(x, top + 1, ELK[3])
		for y in range(top, hr.end.y):   # grey overhanging muzzle
			if x >= 52 and y >= iy + 2 and hs.get_pixel(x, y).a > 0.5:
				var edge := hs.get_pixel(x, y - 1).a < 0.5
				var low := y + 1 >= hr.end.y or hs.get_pixel(x, y + 1).a < 0.5
				h.set_pixel(x, y, ELK_PALE[1] if edge else (ELK[1] if low else ELK_PALE[0]))
	Px.put(h, 55, iy + 4, P.INK_SOFT)
	Px.put(h, 54, iy + 4, ELK[1])
	Px.rect(h, 50, iy + 6, 4, 1, ELK[1])
	Px.poly(h, PackedVector2Array([Vector2(42.5, hy + 3.5), Vector2(45.5, hy + 4.8), Vector2(45.0, hy + 9.5),
		Vector2(44.2, hy + 12.0), Vector2(43.0, hy + 12.2), Vector2(42.0, hy + 7.0)]), ELK[1])
	Px.put(h, 43, iy + 5, ELK[2])
	# ear laid back under the palm (flicks on idle frame 2); eye small and high (blinks on idle frame 4)
	var fl := 1 if (not walk and f == 2) else 0
	Px.poly(h, PackedVector2Array([Vector2(41.5, hy - 1.0), Vector2(36.5, hy - 3.8 - fl), Vector2(37.2, hy - 4.8 - fl),
		Vector2(42.5, hy - 2.8)]), ELK[2])
	Px.put(h, 38, iy - 4 - fl, ELK[3])
	Px.put(h, 39, iy - 4 - fl, ELK[3])
	var blink := not walk and f == 4
	Px.put(h, 45, iy - 2, ELK[3])
	Px.put(h, 46, iy - 1, ELK[1] if blink else P.INK)
	Px.put(h, 47, iy - 1, ELK[1] if blink else ELK[3])
	# antlers: the near palm fanned up and back over the neck, the far one rising up and forward behind
	# the head, together a bowl wider than the head
	var fa := Px.img(ELK_CELL.x, ELK_CELL.y)
	_elk_antler(fa, 47.5, hy - 3.5, false)
	var na := Px.img(ELK_CELL.x, ELK_CELL.y)
	_elk_antler(na, 45.0, hy - 3.0, true)
	Chars._layer_on(im, far, ELK[0])
	Chars._layer_on(im, b, ELK[0])
	Chars._layer_on(im, near, ELK[0])
	Chars._layer_on(im, fa, ELK[0])
	Chars._layer_on(im, h, ELK[0])
	Chars._layer_on(im, na, ELK[0])
	Chars._ink(im)
	return im

## Wolf extras shared by every coat: amber eyes, panting tongue.
const WOLF_EYE := [Color("#b9782a"), Color("#f1c95a")]
const WOLF_MOUTH := [Color("#7a2c3c"), Color("#c95c68")]
## Wolf cell (faces right; origin between the paws, paw row y 27).
const WOLF_CELL := Vector2i(46, 30)
const WOLF_ORIGIN := Vector2i(21, 27)

## The wolf rig in three coats: bio/taiga/wolf (grey), bio/tundra/wolf (white), bio/steppe/wolf (tawny).
static func _build_wolves(s, seed: int) -> void:
	var sh := Plants._shadow_sprite(12.5, 3.0, 1.0, 0.0)
	for e in [["taiga", WOLF_GREY], ["tundra", WOLF_WHITE], ["steppe", WOLF_TAWNY]]:
		var n: String = "bio/%s/wolf/" % e[0]
		var walk: Array = []
		var idle: Array = []
		for f in 6:
			walk.append(_wolf(e[1], f, true))
			idle.append(_wolf(e[1], f, false))
		s.add_anim(n + "walk", walk, 10.0, true, WOLF_ORIGIN)
		s.add_anim(n + "idle", idle, 5.0, true, WOLF_ORIGIN)
		s.add(n + "walk.shadow", sh["img"], sh["origin"])
		s.add(n + "idle.shadow", sh["img"], sh["origin"])

## Every colour one wolf coat paints (the coat plus shared eye / nose / tongue tones); tundra and steppe
## "fixed" lists append _wolf_fixed(their coat). Grow it here only.
static func _wolf_fixed(coat: Array) -> Array:
	return [coat, WOLF_EYE, WOLF_MOUTH]

## One wolf leg: fore legs straight, hind legs with a 1 px hock kink; paw row `bot` (toes forward).
static func _wolf_leg(L: Image, x: int, top: int, bot: int, c: Array, far: bool, hind: bool) -> void:
	var d := 1 if far else 2
	if hind:
		var hk := top + ((bot - top) >> 1)
		Px.rect(L, x + 1, top, 2, hk - top, c[d])
		Px.rect(L, x + 1, top, 1, hk - top, c[d + 1])
		Px.rect(L, x, hk, 2, bot - hk, c[d])
		Px.rect(L, x, hk, 1, bot - hk, c[d + 1])
	else:
		Px.rect(L, x, top, 2, bot - top, c[d])
		Px.rect(L, x, top, 1, bot - top, c[d + 1])
	Px.rect(L, x, bot, 3, 1, c[d - 1] if far else c[d])

## Wolf facing right (46x30, origin (21, 27)): deep chest, darker saddle, pale belly / jaw, bushy tail with
## a dark tip, upright ears. walk: 6 frames (GAIT_*); idle: panting tongue, tail sway, ear flick, blink.
static func _wolf(c: Array, f: int, walk: bool) -> Image:
	var by: int = GAIT_BOB[f] if walk else 0
	var hb: int = GAIT_HBOB[f] if walk else [0, 0, 0, 1, 1, 0][f]
	var im := Px.img(WOLF_CELL.x, WOLF_CELL.y)
	# bushy tail hanging from the rump, swaying
	var tl := Px.img(WOLF_CELL.x, WOLF_CELL.y)
	var sw: float = ([0.0, 1.0, 1.0, 0.0, -1.0, -1.0] if walk else [0.0, 0.0, 1.0, 1.0, 0.0, -1.0])[f]
	var prev := Vector2(10.0, 12.0 + by)
	for i in range(1, 7):
		var u := i / 6.0
		var q := Vector2(10.0 - 6.0 * u - sw * u, 12.0 + by + 9.5 * u - 1.5 * u * u)
		Chars._seg(tl, prev, q, c[2], 3 if i < 6 else 2)
		prev = q
	Chars._shade_blob(tl, 7.0, 14.0 + by, 6.0, 8.0, c, 1, 3, 0.4)
	for y in range(19 + by, WOLF_CELL.y):
		for x in 12:
			if tl.get_pixel(x, y).a > 0.5:
				tl.set_pixel(x, y, c[0] if y > 20 + by else c[1])
	# legs: far pair darker; gait pairs a = far hind + near fore, b = near hind + far fore
	var far := Px.img(WOLF_CELL.x, WOLF_CELL.y)
	var near := Px.img(WOLF_CELL.x, WOLF_CELL.y)
	var lx := [11, 26, 13, 28]
	for i in 4:
		var pa := i == 0 or i == 3
		var dx := 0
		var lift := 0
		if walk:
			dx = GAIT_ADX[f] if pa else GAIT_BDX[f]
			lift = GAIT_ALIFT[f] if pa else GAIT_BLIFT[f]
		_wolf_leg(far if i < 2 else near, lx[i] + dx, 17 + by, 27 - lift, c, i < 2, i % 2 == 0)
	# body: haunch, barrel, deep chest, shaded as one form
	var b := Px.img(WOLF_CELL.x, WOLF_CELL.y)
	Px.ellipse(b, 12.5, 14.8 + by, 5.0, 4.6, c[2])
	Px.ellipse(b, 19.0, 15.2 + by, 9.0, 4.0, c[2])
	Px.ellipse(b, 26.0, 14.4 + by, 5.0, 5.2, c[2])
	Chars._shade_blob(b, 19.0, 11.5 + by, 14.0, 8.0, c, 1, 3, 0.4)
	var src := b.duplicate() as Image
	var ur := src.get_used_rect()
	for x in range(ur.position.x, ur.end.x):
		var top := -1
		for y in range(ur.position.y, ur.end.y):
			if src.get_pixel(x, y).a > 0.5:
				top = y
				break
		if top < 0:
			continue
		var bot := top
		while bot + 1 < WOLF_CELL.y and src.get_pixel(x, bot + 1).a > 0.5:
			bot += 1
		if x >= 10 and x <= 25:   # grizzled dark saddle along the back
			b.set_pixel(x, top + 1, c[1])
			if Px.hash3(x, 1, 7) % 3 != 0:
				b.set_pixel(x, top, c[1] if x > 12 else c[2])
		if x >= 14 and x <= 30:   # pale belly and brisket
			b.set_pixel(x, bot - 1, c[4] if x > 22 else c[3])
			b.set_pixel(x, bot, c[3] if x > 22 else c[2])
	# head and neck
	var h := Px.img(WOLF_CELL.x, WOLF_CELL.y)
	var hy := 10.0 + by + hb
	var iy := roundi(hy)
	Px.poly(h, PackedVector2Array([Vector2(25, 16 + by), Vector2(28, hy - 1.0), Vector2(33, hy - 2.0),
		Vector2(34.5, hy + 3.0), Vector2(31, 18 + by)]), c[2])
	Px.ellipse(h, 34.0, hy, 3.6, 3.1, c[2])
	Px.ellipse(h, 38.0, hy + 1.3, 3.2, 1.7, c[2])
	Chars._shade_blob(h, 33.0, hy - 1.5, 7.5, 6.0, c, 1, 3, 0.45)
	var hs := h.duplicate() as Image
	for y in range(iy + 1, mini(iy + 9, WOLF_CELL.y)):
		for x in range(28, 42):
			if hs.get_pixel(x, y).a > 0.5 and (x >= 33 or y >= iy + 3) and hs.get_pixel(x, y - 1).a > 0.5:
				h.set_pixel(x, y, c[4] if x >= 34 or y < iy + 5 else c[3])
	# ears: far ear darker, near ear lit on its left edge; idle frame 2 flicks the near ear back
	var fl := 1 if (not walk and f == 2) else 0
	Px.poly(h, PackedVector2Array([Vector2(33.5, hy - 2.0), Vector2(35.5, hy - 6.5), Vector2(36.5, hy - 1.5)]), c[1])
	Px.poly(h, PackedVector2Array([Vector2(30.5, hy - 1.5), Vector2(32.0 - fl, hy - 6.5 + fl), Vector2(34.5, hy - 2.0)]), c[2])
	Px.put(h, 31 - fl, iy - 5 + fl, c[3])
	Px.put(h, 32, iy - 3, c[0])
	# eye (blinks on idle frame 5), nose, mouth line, panting tongue on idle frames 0 and 1
	var blink := not walk and f == 5
	Px.put(h, 35, iy - 1, c[1] if blink else P.INK)
	Px.put(h, 36, iy - 1, c[1] if blink else WOLF_EYE[1])
	Px.put(h, 36, iy, WOLF_EYE[0] if not blink else c[2])
	Px.put(h, 40, iy, P.INK)
	Px.put(h, 40, iy + 1, P.INK_SOFT)
	if not walk and f < 2:
		Px.rect(h, 37, iy + 3, 2, 1, WOLF_MOUTH[1])
		Px.put(h, 37, iy + 4, WOLF_MOUTH[0])
	else:
		Px.rect(h, 36, iy + 2, 3, 1, P.INK_SOFT)
	Chars._layer_on(im, tl, c[0])
	Chars._layer_on(im, far, c[0])
	Chars._layer_on(im, b, c[0])
	Chars._layer_on(im, near, c[0])
	Chars._layer_on(im, h, c[0])
	Chars._ink(im)
	return im

static func _taiga_grounds() -> Dictionary:
	return {
		K_OPEN: ["taiga_moss", 6.0, 5.0, 4.0, MOSS[0]],
		K_FOREST: ["taiga_litter", 7.0, 5.0, 5.0, LITTER[0]],
		K_ROCK: ["taiga_granite", 3.0, 4.0, 3.0, GRANITE[0]],
		K_SHORE: ["taiga_shore", 2.0, 3.0, 2.0, SHORE[0]],
		K_WATER: ["taiga_lake", 0.0, 0.0, 0.0, LAKE[0]],
		K_HIGH: ["taiga_snowmoss", 9.0, 5.0, 4.0, SNOW[1]],
		K_ICE: ["taiga_ice", 1.0, 0.0, 0.0, TAIGA_ICE[0]],
		K_SPARE: ["taiga_bog", 4.0, 3.0, 3.0, BOG[0]],
	}

# --- Taiga grounds (64x64, tile on every side: period-64 noise, wrapped scatters) -------------------

static func _build_taiga_grounds(s, seed: int) -> void:
	s.add_ground("taiga_litter", _tg_litter(seed + 5001))
	s.add_ground("taiga_moss", _tg_moss(seed + 5002))
	s.add_ground("taiga_snowmoss", _tg_snowmoss(seed + 5003))
	s.add_ground("taiga_granite", _tg_granite(seed + 5004))
	s.add_ground("taiga_shore", _tg_shore(seed + 5005))
	s.add_ground("taiga_bog", _tg_bog(seed + 5006))
	s.add_ground("taiga_lake", _tg_lake(seed + 5007))
	s.add_ground("taiga_ice", _tg_ice(seed + 5008))

## A wandering hairline crack (dark) with a lit lip one px above it, wrapping.
static func _tg_crack(m: Image, x: int, y: int, h: int, n: int, dark: Color, lit: Color) -> void:
	var cy := y
	for i in n:
		if Px.hash3(h, i, 1) % 3 == 0:
			cy += 1 if Px.hash3(h, i, 2) % 2 == 0 else -1
		Terrain._wput(m, x + i, cy - 1, lit)
		Terrain._wput(m, x + i, cy, dark)

## Three-octave seamless value noise (16/8/4 px, weights w) for organic patch shapes on a 64 px tile.
static func _tg_n3(seed: int, w: Vector3 = Vector3(0.55, 0.3, 0.15)) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(64 * 64)
	for y in 64:
		for x in 64:
			a[y * 64 + x] = (Px.noise(x, y, seed, 16.0, 64) * w.x + Px.noise(x, y, seed + 1, 8.0, 64) * w.y
				+ Px.noise(x, y, seed + 2, 4.0, 64) * w.z)
	return a

## The value below which `frac` of the field lies, so a mask's cover is set exactly, whatever the seed.
static func _tg_q(a: PackedFloat32Array, frac: float) -> float:
	var s := a.duplicate()
	s.sort()
	return s[clampi(int(frac * float(s.size() - 1)), 0, s.size() - 1)]

## Spruce forest floor: brown needle litter under raised feather-moss carpets (lit upper rim, dark lip
## cast onto the needles below), fallen needles, cones and root hollows.
static func _tg_litter(seed: int) -> Image:
	var l := LITTER
	var im := Terrain._base(seed, [l[1], l[2], l[2], l[3]], [0.24, 0.56, 0.84], 8.0)
	var nv := _tg_n3(seed + 3)
	var ms := PackedByteArray()
	ms.resize(64 * 64)
	for i in 64 * 64:
		ms[i] = 1 if nv[i] > 0.55 else 0
	for y in 64:
		for x in 64:
			var up := ms[posmod(y - 1, 64) * 64 + x] == 1
			if ms[y * 64 + x] == 1:
				var c: Color = MOSS[2] if Px.noise(x, y, seed + 7, 4.0, 64) > 0.56 else MOSS[1]
				if not up:
					c = MOSS[3]
				elif ms[posmod(y + 1, 64) * 64 + x] == 0:
					c = MOSS[0]
				im.set_pixel(x, y, c)
			elif up:
				im.set_pixel(x, y, l[0])
	# fallen needles on the bare litter: a lit dash over its own shadow pixel
	Terrain._scatter(im, seed + 4, 4, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		if ms[posmod(y, 64) * 64 + posmod(x, 64)] == 1:
			return
		var d := 1 if h % 2 == 0 else -1
		Terrain._wput(m, x, y, l[4]); Terrain._wput(m, x + d, y + 1, l[3]); Terrain._wput(m, x + d * 2, y + 2, l[0]))
	# spruce cones (lit scale top-left, dark foot)
	Terrain._scatter(im, seed + 6, 13, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, l[4]); Terrain._wput(m, x + 1, y, l[3]); Terrain._wput(m, x, y + 1, l[3])
		Terrain._wput(m, x + 1, y + 1, l[2]); Terrain._wput(m, x, y + 2, l[2]); Terrain._wput(m, x + 1, y + 2, l[1])
		Terrain._wput(m, x + 1, y + 3, l[0]); Terrain._wput(m, x + 2, y + 2, l[0]))
	# dark hollows between roots
	Terrain._scatter(im, seed + 9, 16, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, l[0]); Terrain._wput(m, x + 1, y, l[0]); Terrain._wput(m, x + 2, y, l[1]))
	return im

## Open boreal moss: feather moss, pale reindeer-lichen tufts, the odd lingonberry.
static func _tg_moss(seed: int) -> Image:
	var g := MOSS
	var im := Terrain._base(seed, [g[1], g[2], g[2], g[3]], [0.18, 0.5, 0.84], 9.0)
	Terrain._scatter(im, seed + 4, 5, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, g[3]); Terrain._wput(m, x + 1, y - 1, g[4] if h % 3 == 0 else g[3])
		Terrain._wput(m, x - 1, y - 1, g[3]); Terrain._wput(m, x, y + 1, g[1]); Terrain._wput(m, x + 1, y + 1, g[0]))
	var lc := TAIGA_LICHEN
	Terrain._scatter(im, seed + 7, 11, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, lc[3]); Terrain._wput(m, x + 1, y, lc[2]); Terrain._wput(m, x - 1, y + 1, lc[2])
		Terrain._wput(m, x, y + 1, lc[2]); Terrain._wput(m, x + 1, y + 1, lc[1]); Terrain._wput(m, x + 2, y + 1, lc[1])
		Terrain._wput(m, x, y + 2, lc[0]); Terrain._wput(m, x + 1, y + 2, g[0])
		if h % 2 == 0:
			Terrain._wput(m, x + 2, y, lc[2]); Terrain._wput(m, x + 3, y + 1, lc[0]))
	Terrain._scatter(im, seed + 11, 16, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, LINGONBERRY[3]); Terrain._wput(m, x + 1, y, LINGONBERRY[2])
		Terrain._wput(m, x + 1, y + 1, LINGONBERRY[1]); Terrain._wput(m, x - 1, y + 1, g[3]))
	return im

## Old snow lying over dark moss: broad drifts with ragged edges, each lit along its upper lip, rounded
## off by a blue shaded band at its lower rim, casting a 1 px shadow onto the moss pockets below.
static func _tg_snowmoss(seed: int) -> Image:
	var g := MOSS
	var im := Terrain._base(seed, [g[0], g[1], g[1], g[2]], [0.2, 0.52, 0.86], 9.0)
	# snow lies over about two thirds of the tile; the moss shows in small ragged pockets, not big blots
	var nv := _tg_n3(seed + 3, Vector3(0.3, 0.45, 0.25))
	var cut := _tg_q(nv, 0.34)
	var sn := PackedByteArray()
	sn.resize(64 * 64)
	for i in 64 * 64:
		sn[i] = 1 if nv[i] > cut else 0
	for y in 64:
		for x in 64:
			var here := sn[y * 64 + x] == 1
			var up := sn[posmod(y - 1, 64) * 64 + x] == 1
			var up2 := sn[posmod(y - 2, 64) * 64 + x] == 1
			var dn := sn[posmod(y + 1, 64) * 64 + x] == 1
			var dn2 := sn[posmod(y + 2, 64) * 64 + x] == 1
			if here:
				var c: Color = SNOW[3]
				if not up:
					c = SNOW[4]
				elif not dn:
					c = SNOW[1]
				elif not dn2:
					c = SNOW[2]
				elif not up2 and x % 3 != 0:
					c = SNOW[4]
				elif nv[y * 64 + x] < cut + 0.03 and (x + y) % 2 == 0:
					c = SNOW[2]
				im.set_pixel(x, y, c)
			elif up:
				im.set_pixel(x, y, g[0])
	# moss tips poking through and sparkles on the snow
	Terrain._scatter(im, seed + 6, 7, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		if m.get_pixel(posmod(x, 64), posmod(y, 64)).is_equal_approx(SNOW[3]):
			if h % 3 == 0:
				Terrain._wput(m, x, y, P.WHITE)
			else:
				Terrain._wput(m, x, y, g[3]); Terrain._wput(m, x, y + 1, g[1]); Terrain._wput(m, x + 1, y + 1, SNOW[2]))
	return im

## Lichen-crusted granite: pink-grey slabs, lit-lipped cracks, pale lichen rosettes and moss in the seams.
static func _tg_granite(seed: int) -> Image:
	var r := GRANITE
	var im := Terrain._base(seed, [r[1], r[2], r[2], r[3]], [0.22, 0.5, 0.8], 10.0)
	# feldspar speckle
	Terrain._scatter(im, seed + 2, 3, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, r[4] if h % 4 == 0 else (r[1] if h % 4 == 1 else r[3])))
	Terrain._scatter(im, seed + 5, 16, 0.85, func(m: Image, x: int, y: int, h: int) -> void:
		_tg_crack(m, x, y, h, 7 + h % 7, r[0], r[4]))
	var lc := TAIGA_LICHEN
	Terrain._scatter(im, seed + 7, 12, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, lc[3]); Terrain._wput(m, x + 1, y, lc[2]); Terrain._wput(m, x - 1, y, lc[2])
		Terrain._wput(m, x, y - 1, lc[2]); Terrain._wput(m, x, y + 1, lc[1]); Terrain._wput(m, x + 1, y + 1, lc[0])
		if h % 3 == 0:
			Terrain._wput(m, x + 2, y + 1, lc[1]); Terrain._wput(m, x + 2, y, lc[2]))
	Terrain._scatter(im, seed + 9, 16, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, MOSS[3]); Terrain._wput(m, x + 1, y, MOSS[2]); Terrain._wput(m, x + 1, y + 1, MOSS[1])
		Terrain._wput(m, x, y + 1, MOSS[2]))
	return im

## Gravel shore: rounded pebbles, each lit top-left with a dark foot, a few granite cobbles.
static func _tg_shore(seed: int) -> Image:
	var s := SHORE
	var im := Terrain._base(seed, [s[1], s[2], s[2], s[3]], [0.25, 0.55, 0.85], 6.0)
	Terrain._scatter(im, seed + 3, 4, 0.8, func(m: Image, x: int, y: int, h: int) -> void:
		var hi: Color = s[4] if h % 3 != 0 else s[3]
		Terrain._wput(m, x, y, hi); Terrain._wput(m, x + 1, y, s[3]); Terrain._wput(m, x, y + 1, s[2])
		Terrain._wput(m, x + 1, y + 1, s[1]); Terrain._wput(m, x + 2, y + 1, s[0]); Terrain._wput(m, x + 1, y + 2, s[0]))
	Terrain._scatter(im, seed + 6, 14, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		var g := GRANITE
		Terrain._wput(m, x, y, g[4]); Terrain._wput(m, x + 1, y, g[3]); Terrain._wput(m, x + 2, y, g[3])
		Terrain._wput(m, x - 1, y + 1, g[3]); Terrain._wput(m, x, y + 1, g[3]); Terrain._wput(m, x + 1, y + 1, g[2])
		Terrain._wput(m, x + 2, y + 1, g[2]); Terrain._wput(m, x + 3, y + 1, g[1]); Terrain._wput(m, x, y + 2, g[2])
		Terrain._wput(m, x + 1, y + 2, g[1]); Terrain._wput(m, x + 2, y + 2, g[1]); Terrain._wput(m, x + 1, y + 3, g[0])
		Terrain._wput(m, x + 2, y + 3, g[0]); Terrain._wput(m, x + 3, y + 2, g[0]))
	return im

## Sphagnum bog: rusty hummocks with lit crowns, black pools with a sky glint, cotton-grass tufts.
static func _tg_bog(seed: int) -> Image:
	var b := BOG
	var im := Terrain._base(seed, [b[1], b[2], b[2], b[3]], [0.22, 0.52, 0.8], 8.0)
	# black pools over about a third of the peat, broken into many small hollows
	var nv := _tg_n3(seed + 3, Vector3(0.35, 0.42, 0.23))
	var cut := _tg_q(nv, 0.3)
	var deep := _tg_q(nv, 0.12)
	for y in 64:
		for x in 64:
			var v := nv[y * 64 + x]
			if v < cut:
				var up := nv[posmod(y - 1, 64) * 64 + x] >= cut
				var dn := nv[posmod(y + 1, 64) * 64 + x] >= cut
				im.set_pixel(x, y, LAKE[0] if up else (LAKE[3] if dn else (LAKE[1] if v > deep else LAKE[2])))
	Terrain._scatter(im, seed + 4, 6, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		if m.get_pixel(posmod(x, 64), posmod(y, 64)).b > m.get_pixel(posmod(x, 64), posmod(y, 64)).r:
			if h % 2 == 0:
				Terrain._wput(m, x, y, LAKE[4]); Terrain._wput(m, x + 1, y, LAKE[3])
			return
		Terrain._wput(m, x, y, b[4]); Terrain._wput(m, x + 1, y, b[3]); Terrain._wput(m, x - 1, y + 1, b[3])
		Terrain._wput(m, x, y + 1, b[3]); Terrain._wput(m, x + 1, y + 1, b[2]); Terrain._wput(m, x, y + 2, b[0])
		Terrain._wput(m, x + 1, y + 2, b[0]))
	Terrain._scatter(im, seed + 8, 13, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, P.WHITE); Terrain._wput(m, x + 2, y + 1, P.WHITE)
		Terrain._wput(m, x, y + 1, MOSS[3]); Terrain._wput(m, x + 2, y + 2, MOSS[3]); Terrain._wput(m, x + 1, y + 2, MOSS[2]))
	return im

## Dark lake water: deep blue-black with soft swells, broken ripple glints and a rare sky sparkle.
## The deep troughs and lit swells are half-dithered into the body tone, so the 64 px tile's noise
## shapes do not read as a repeating dark stamp across a big lake.
static func _tg_lake(seed: int) -> Image:
	var w := LAKE
	var im := Px.img(64, 64)
	for y in 64:
		for x in 64:
			var v := Px.noise(x, y, seed, 16.0, 64) * 0.7 + Px.noise(x, y, seed + 77, 8.0, 64) * 0.3
			var c: Color = w[1]
			if Px.bayer(x, y) < 0.5:
				c = w[0] if v < 0.22 else (w[2] if v > 0.86 else w[1])
			im.set_pixel(x, y, c)
	Terrain._scatter(im, seed + 3, 8, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 3 + h % 4
		for i in n:
			Terrain._wput(m, x + i, y, w[3] if i > 0 and i < n - 1 else w[2])
		Terrain._wput(m, x + 1, y + 1, w[1]))
	Terrain._scatter(im, seed + 5, 16, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, w[5]); Terrain._wput(m, x + 1, y, w[4]); Terrain._wput(m, x - 1, y, w[4]))
	return im

## Lake ice: pale blue sheet, long lit-lipped cracks, wind-swept snow dust.
static func _tg_ice(seed: int) -> Image:
	var c := TAIGA_ICE
	var im := Terrain._base(seed, [c[1], c[2], c[2], c[2]], [0.3, 0.6, 0.85], 12.0)
	Terrain._scatter(im, seed + 3, 16, 0.8, func(m: Image, x: int, y: int, h: int) -> void:
		_tg_crack(m, x, y, h, 9 + h % 9, c[0], c[3]))
	Terrain._scatter(im, seed + 5, 10, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 4 + h % 5
		for i in n:
			Terrain._wput(m, x + i, y, SNOW[4] if i < n - 2 else SNOW[3])
			if i > 0 and i < n - 1:
				Terrain._wput(m, x + i, y + 1, SNOW[3] if i % 2 == 0 else c[3]))
	Terrain._scatter(im, seed + 7, 13, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, P.WHITE))
	return im

# --- Taiga flora (every sprite bakes a .shadow) -----------------------------------------------------

static func _build_taiga_flora(s, seed: int) -> void:
	for v in 3:
		_add(s, "bio/taiga/spruce%d" % v, _spruce(Px.rng(seed + 5100, v), v, seed + 5110 + v * 7))
	for v in 2:
		_add(s, "bio/taiga/larch%d" % v, _larch(Px.rng(seed + 5200, v), v, seed + 5210 + v * 7))
		_add(s, "bio/taiga/birch%d" % v, _birch(Px.rng(seed + 5300, v), v, seed + 5310 + v * 7))
	_add(s, "bio/taiga/blueberry", _taiga_shrub(seed + 5400, BLUEBERRY, 0.1))
	_add(s, "bio/taiga/lingonberry", _taiga_shrub(seed + 5410, LINGONBERRY, -0.5))
	_add(s, "bio/taiga/fern", _fern(seed + 5420))
	_add(s, "bio/taiga/log", _taiga_log(seed + 5430))
	_add(s, "bio/taiga/stump", _taiga_stump(seed + 5440))

## Norway spruce: a narrow spire of drooping branch tiers (the game's _tier fingers) over a short bare
## trunk; each tier casts onto the one below. v2 carries a thin load of snow on every tier.
static func _spruce(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var hw: float = [15.0, 12.0, 17.0][v] + r.randf_range(-1.0, 1.0)
	var ch: float = [104.0, 80.0, 122.0][v] + r.randf_range(-3.0, 3.0)
	var tiers: int = [7, 6, 8][v]
	var c := Px.img(int(hw * 2.0) + 24, int(ch) + 30)
	var cx := float(c.get_width() / 2)
	var top := 7.0
	var gy := int(top + ch + 8.0)
	Plants._trunk(c, cx, int(top + ch * 0.5), gy, 4.0, 8.0, 0.0, sd, int(top + ch) + 2)
	var tl := ch / tiers
	for k in range(tiers - 1, -1, -1):
		var yb := top + tl * (k + 1)
		var yt := top if k == 0 else yb - tl * 1.9
		var wb := hw * (0.26 + 0.74 * float(k + 1) / tiers)
		var bias := lerpf(1.1, -1.3, float(k) / float(tiers - 1))
		Plants._tier(c, cx, yt, yb, wb, SPRUCE, bias, sd + k, true)
		Plants._tier(c, cx, yt, yb, wb, SPRUCE, bias, sd + k, false)
		if v == 2:
			var sb := yt + (yb - yt) * (0.55 if k == 0 else 0.68)
			Plants._tier(c, cx - 0.5, yt - 1.0, sb, wb * 0.72, SNOW, bias * 0.5 + 0.6, sd + k + 50, false)
	# leader: a thin lit spike above the top tier
	for i in 4:
		Px.put(c, int(cx), int(top) - 1 - i, SPRUCE[5] if i < 2 else SPRUCE[4])
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [hw * 0.9, hw * 0.34, hw * 0.25, 0.0]
	return t

## Siberian larch: a thin trunk carrying airy rows of soft needle tufts with sky between them; each
## tuft shades as a small lit ball, rows darken toward the foot and the right.
static func _larch(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var ch: float = 92.0 + v * 18.0 + r.randf_range(-3.0, 3.0)
	var hw: float = 16.0 + v * 3.0
	var c := Px.img(int(hw * 2.0) + 26, int(ch) + 30)
	var cx := float(c.get_width() / 2)
	var top := 7.0
	var gy := int(top + ch + 10.0)
	Plants._trunk(c, cx, int(top + 2.0), gy, 2.0, 7.0, 0.0, sd, int(top + ch * 0.35))
	var rows := 9 + v * 2
	var tufts: Array = [[cx, top + 1.0, 3.2, 1.0]]
	for j in rows:
		var f := float(j + 1) / rows
		var y := top + 6.0 + (ch - 12.0) * float(j) / float(rows - 1)
		for sgn in [-1.0, 1.0]:
			var span: float = hw * (0.22 + 0.78 * f) * r.randf_range(0.8, 1.1)
			var ex: float = cx + sgn * span
			var ey: float = y + 2.0 + span * 0.1
			Px.line(c, int(cx), int(y), int(ex), int(ey), P.BARK[1])
			Px.put(c, int(ex), int(ey) - 1, P.BARK[1])
			var n := 2 + int(span / 7.0)
			for q in n:
				var u := float(q + 1) / n
				var rad: float = lerpf(3.0, 4.6, sin(u * PI)) + f * 0.8
				var bias: float = lerpf(0.7, -0.9, f) + (0.45 if sgn < 0.0 else -0.35) - u * 0.2
				tufts.append([lerpf(cx, ex, u), lerpf(y, ey, u) - 1.5, rad, bias])
	for i in tufts.size():
		var e: Array = tufts[i]
		var rad: float = e[2]
		Plants._clump(c, e[0], e[1], rad + 1.0, rad * 0.7 + 1.0, LARCH, 0.0, sd + i, LARCH[0], true, 2.5)
		Plants._clump(c, e[0], e[1], rad, rad * 0.7, LARCH, e[3], sd + i, CLEAR, false, 2.5, 0.06)
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [hw * 0.85, hw * 0.3, hw * 0.25, 0.0]
	return t

## Downy birch: slim chalk-white stems lit on the left with black lenticel dashes and a fissured dark
## foot, thin limbs into a loose upright crown of small leaf clumps. v1 is a twin-stemmed clump.
static func _birch(r: RandomNumberGenerator, v: int, sd: int) -> Dictionary:
	var c := Px.img(84, 132)
	var cx := 42.0
	var gy := 120
	var cy := 42.0 + r.randf_range(-2.0, 2.0)
	var crx := 18.0 + v * 4.0
	var cry := 30.0
	var stems: Array = [[0.0, 0.0]] if v == 0 else [[-3.0, -5.0], [3.0, 6.0]]
	for st in stems:
		_birch_stem(c, cx + float(st[0]), int(cy) - 4, gy, float(st[1]), sd + int(st[1]))
	var limb := [[-12.0, -8.0], [-5.0, -20.0], [6.0, -18.0], [13.0, -6.0]]
	for k in limb.size():
		var e: Array = limb[k]
		var lx := int(cx + float(e[0]) * crx / 18.0)
		Px.line(c, int(cx), int(cy) + 12 + k * 2, lx, int(cy + float(e[1])), BIRCH_BARK[1])
		Px.put(c, lx, int(cy + float(e[1])), BIRCH_MARK[1])
	var layout := [[0.0, -0.95, 5.5], [-0.35, -0.6, 7.0], [0.38, -0.55, 7.0], [0.0, -0.3, 7.5],
		[-0.62, -0.1, 7.0], [0.62, -0.05, 7.0], [-0.22, 0.2, 8.0], [0.3, 0.3, 7.5],
		[-0.7, 0.4, 6.0], [0.72, 0.42, 6.0], [-0.4, 0.72, 5.5], [0.35, 0.76, 5.5]]
	for i in layout.size():
		var e: Array = layout[i]
		var ex: float = cx + float(e[0]) * crx + r.randf_range(-1.0, 1.0)
		var ey: float = cy + float(e[1]) * cry * 0.8 + r.randf_range(-1.0, 1.0)
		var rad: float = float(e[2]) + v * 0.6
		var bias: float = 0.3 - float(e[1]) * 0.8 - float(e[0]) * 0.5
		Plants._clump(c, ex, ey, rad + 1.0, rad * 0.85 + 1.0, BIRCH_LEAF, 0.0, sd + i, BIRCH_LEAF[0], true, 3.0)
		Plants._clump(c, ex, ey, rad, rad * 0.85, BIRCH_LEAF, bias, sd + i, CLEAR, false, 3.0, 0.05)
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [crx * 0.8, crx * 0.3, crx * 0.3, 0.0]
	return t

static func _birch_stem(c: Image, cx: float, y0: int, gy: int, lean: float, sd: int) -> void:
	for y in range(y0, gy + 1):
		var t := float(y - y0) / float(gy - y0)
		var hw := lerpf(1.4, 2.7, t * t)
		var xc := cx + lean * (1.0 - t) * (1.0 - t)
		var dash := Px.rand01(y / 2, 7, sd) < 0.16 + 0.3 * t * t
		for x in range(floori(xc - hw), ceili(xc + hw)):
			var u := (x + 0.5 - xc) / hw
			var col: Color = BIRCH_BARK[3] if u < -0.4 else (BIRCH_BARK[2] if u < 0.25 else (BIRCH_BARK[1] if u < 0.7 else BIRCH_BARK[0]))
			if dash and u > -0.5 and Px.hash3(y / 2, x, sd) % 4 != 0:
				col = BIRCH_MARK[1] if u < 0.1 else BIRCH_MARK[0]
			if t > 0.86 and Px.rand01(x, y / 2, sd + 1) < (t - 0.86) * 6.0:
				col = BIRCH_MARK[0] if u > 0.0 else BIRCH_MARK[1]
			Px.put(c, x, y, col)
	Px.put(c, int(cx) - 3, gy, BIRCH_MARK[1])
	Px.put(c, int(cx) + 2, gy, BIRCH_MARK[0])
	Px.put(c, int(cx) + 3, gy, BIRCH_MARK[0])

## Low berry shrub (blueberry / lingonberry): overlapping leaf clumps with dark seams, berries lit
## top-left. A negative `bias` gives the darker, glossier lingonberry.
static func _taiga_shrub(sd: int, berry: Array, bias: float) -> Dictionary:
	var c := Px.img(40, 28)
	var cx := 20.0
	var gy := 22
	var parts := [[-7.0, -5.0, 4.5, 0.4], [6.0, -5.0, 4.5, -0.2], [0.0, -8.0, 5.0, 0.6],
		[-1.0, -3.0, 5.5, -0.2], [9.0, -2.0, 3.5, -0.6], [-10.0, -2.0, 3.5, 0.1]]
	for i in parts.size():
		var p: Array = parts[i]
		var px: float = cx + float(p[0])
		var py: float = gy + float(p[1])
		var pr: float = p[2]
		Plants._clump(c, px, py, pr + 1.0, pr * 0.75 + 1.0, UNDER, 0.0, sd + i, UNDER[0], true, 2.5)
		Plants._clump(c, px, py, pr, pr * 0.75, UNDER, float(p[3]) + bias, sd + i, CLEAR, false, 2.5, 0.05)
	var r := Px.rng(sd, 1)
	for k in 10:
		var bx := int(cx) + r.randi_range(-12, 10)
		var by := gy + r.randi_range(-12, -3)
		if c.get_pixel(clampi(bx, 0, 39), clampi(by, 0, 27)).a < 0.5:
			continue
		Px.put(c, bx, by, berry[3])
		Px.put(c, bx + 1, by, berry[2])
		Px.put(c, bx, by + 1, berry[2])
		Px.put(c, bx + 1, by + 1, berry[1])
	var t := Plants._finish(c, Vector2i(int(cx), gy), 0)
	t["sh"] = [11.0, 3.0, 0.5, 0.0]
	return t

## Arching fern: fronds curve out from one crown, each a dark rachis with paired pinnae tapering to
## the tip; upper pinnae catch the light, back fronds sit a tone darker.
static func _fern(sd: int) -> Dictionary:
	var c := Px.img(52, 34)
	var cx := 26.0
	var gy := 28
	# [dir x, rise, length, back]
	var fronds := [[-0.9, 0.6, 16.0, 1], [0.95, 0.55, 16.0, 1], [-0.3, 1.0, 14.0, 1], [0.35, 1.0, 14.0, 1],
		[-1.0, 0.32, 19.0, 0], [1.0, 0.28, 18.0, 0], [-0.55, 0.85, 18.0, 0], [0.6, 0.8, 17.0, 0]]
	for fi in fronds.size():
		var fr: Array = fronds[fi]
		var d := Vector2(float(fr[0]), -float(fr[1])).normalized()
		var ln: float = fr[2]
		var dk: int = fr[3]
		var steps := int(ln)
		for i in range(2, steps):
			var t := float(i) / steps
			var p := Vector2(cx, gy - 1) + d * ln * t + Vector2(0.0, ln * 0.5 * t * t)
			var tg := (d + Vector2(0.0, t)).normalized()
			var nu := Vector2(tg.y, -tg.x)
			if nu.y > 0.0:
				nu = -nu
			var pl := 4.6 * sin(PI * clampf(t * 1.1, 0.0, 1.0)) * (1.0 - 0.3 * t) + 0.6
			if i % 2 == 0:
				var a := p + nu * pl + tg * pl * 0.6
				var b := p - nu * pl * 0.8 + tg * pl * 0.6
				var lit: int = (4 if d.x < 0.0 else 3) - dk
				Px.line(c, int(p.x), int(p.y), int(b.x), int(b.y), UNDER[2 - dk])
				Px.line(c, int(p.x), int(p.y), int(a.x), int(a.y), UNDER[lit])
			Px.put(c, int(p.x), int(p.y), UNDER[1 - dk])
	Px.rect(c, int(cx) - 1, gy - 2, 3, 3, UNDER[0])
	var t2 := Plants._finish(c, Vector2i(int(cx), gy), 0)
	t2["sh"] = [12.0, 3.0, 0.0, 0.0]
	return t2

## Fallen spruce log: a bark cylinder lit along its top, a sawn end of pale rings facing the light, a
## ragged broken far end, feather moss and a snapped branch stub along the back.
static func _taiga_log(sd: int) -> Dictionary:
	var c := Px.img(62, 26)
	var x0 := 9
	var x1 := 54
	var cy := 14.0
	var ry := 5.5
	for x in range(x0, x1):
		var rag := Px.hash3(x, 1, sd) % 3 if x > x1 - 4 else 0
		for y in range(int(cy - ry) + rag, int(cy + ry) + 1 - rag / 2):
			var vv := (y + 0.5 - cy) / ry
			var i := 3 if vv < -0.6 else (2 if vv < 0.0 else (1 if vv < 0.65 else 0))
			if Px.rand01(x / 4, y, sd) < 0.22:
				i -= 1
			Px.put(c, x, y, P.BARK[clampi(i, 0, 3)])
	# branch stub
	Px.line(c, 36, int(cy - ry), 39, int(cy - ry) - 5, P.BARK[1])
	Px.put(c, 38, int(cy - ry) - 4, P.BARK[3])
	# moss along the top
	for k in 5:
		var mx := float(x0 + 8 + k * 8 + Px.hash3(k, 2, sd) % 3)
		Plants._clump(c, mx, cy - ry + 0.5, 4.2, 2.6, MOSS, 0.0, sd + k, MOSS[0], true, 2.5)
		Plants._clump(c, mx, cy - ry + 0.5, 3.4, 2.0, MOSS, 0.5 - k * 0.15, sd + k, CLEAR, false, 2.5)
	# sawn end: bark rim, pale wood lit top-left, a ring and a heart check
	Px.ellipse(c, x0 + 0.5, cy + 0.5, 3.6, ry + 0.4, P.BARK[1])
	Px.ellipse(c, x0 + 0.5, cy + 0.5, 2.9, ry - 0.3, WOOD[3])
	Px.ellipse(c, x0 + 1.1, cy + 1.1, 2.2, ry - 1.3, WOOD[2])
	Px.ellipse(c, x0 + 1.1, cy + 1.1, 1.1, ry - 3.0, WOOD[1])
	Px.put(c, x0 + 1, int(cy) + 1, WOOD[2])
	Px.line(c, x0 + 1, int(cy) + 1, x0 + 2, int(cy + ry) - 1, WOOD[0])
	var t := Plants._finish(c, Vector2i(31, int(cy + ry)), 0)
	t["sh"] = [24.0, 4.0, 0.0, -1.0]
	return t

## Old stump: a bark drum lit on its left with vertical grooves, flared roots, a sawn top of pale rings
## lit top-left with a radial check, moss creeping up the shaded side.
static func _taiga_stump(sd: int) -> Dictionary:
	var c := Px.img(36, 30)
	var cx := 18.0
	var ty := 10.0
	var gy := 24
	var rx := 7.5
	for sgn in [-1.0, 1.0]:
		Px.poly(c, PackedVector2Array([Vector2(cx + sgn * 5.0, gy - 6), Vector2(cx + sgn * 11.0, gy + 1.0),
			Vector2(cx + sgn * 3.0, gy + 1.0)]), P.BARK[2] if sgn < 0.0 else P.BARK[0])
	for y in range(int(ty), gy + 1):
		for x in range(int(cx - rx), int(cx + rx) + 1):
			var u := (x + 0.5 - cx) / rx
			if absf(u) > 1.0:
				continue
			var i := 3 if u < -0.45 else (2 if u < 0.15 else (1 if u < 0.65 else 0))
			if x % 3 == 0 and Px.rand01(x, y / 3, sd) < 0.6:
				i -= 1
			Px.put(c, x, y, P.BARK[clampi(i, 0, 3)])
	Px.ellipse(c, cx, ty, rx + 0.5, 3.4, P.BARK[2])
	Px.ellipse(c, cx, ty, rx - 0.5, 2.8, WOOD[3])
	Px.ellipse(c, cx + 0.7, ty + 0.4, rx - 1.8, 2.2, WOOD[2])
	Px.ellipse(c, cx + 0.7, ty + 0.4, rx - 4.0, 1.3, WOOD[1])
	Px.ellipse(c, cx + 0.7, ty + 0.4, rx - 5.6, 0.7, WOOD[2])
	Px.line(c, int(cx) + 1, int(ty), int(cx) + 5, int(ty) + 2, WOOD[0])
	Plants._clump(c, cx + 5.0, gy - 3.0, 4.2, 3.2, MOSS, 0.0, sd + 1, MOSS[0], true, 2.5)
	Plants._clump(c, cx + 5.0, gy - 3.0, 3.4, 2.6, MOSS, -0.2, sd + 1, CLEAR, false, 2.5)
	var t := Plants._finish(c, Vector2i(int(cx), gy), 0)
	t["sh"] = [10.0, 3.5, 1.0, 0.0]
	return t

## The taiga panel (id "taiga"; see _tundra() and biomes_wet.gd's panels). {} = skipped.
## A snowy granite ridge along the north, spruce forest in blocks with mossy clearings, a lake in the
## south-east (frozen on its north-east margin), a bog hollow, a potato plot, iron and coal on granite
## outcrops, elk and wolves, snow falling over the 1x view. The 2x view is hand-laid: a clearing under the
## forest edge, an elk walking down to the lake corner.
static func _taiga_panel() -> Dictionary:
	var tg := _taiga_grounds()
	var g := {
		".": tg[K_OPEN], "f": tg[K_FOREST], "r": tg[K_ROCK], "s": tg[K_SHORE], "~": tg[K_WATER],
		"^": tg[K_HIGH], "i": tg[K_ICE], "b": tg[K_SPARE], "F": ["farmland", 5.0, 2.0, 1.0, P.FARMLAND[0]],
	}
	var m := Hub.grid("f")
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var n := Px.noise(x, y, 5601, 4.0)
			if y < 3 + int(n * 3.0) + int(3.0 * clampf((10.0 - x) / 6.0, 0.0, 1.0)):
				Hub.put(m, x, y, "^")
	Hub.blob(m, 13.0, 5.6, 3.2, 1.4, "r", 5602, 0.35, "f")
	Hub.blob(m, 27.0, 4.8, 2.6, 1.3, "r", 5603, 0.35, "f")
	for c in [[5.5, 13.5, 3.2, 2.4], [24.5, 13.0, 3.5, 2.5], [10.5, 25.0, 4.2, 3.2], [16.0, 9.5, 3.0, 2.0],
			[15.5, 32.5, 5.0, 2.5], [3.5, 30.5, 2.5, 2.0]]:
		Hub.blob(m, c[0], c[1], c[2], c[3], ".", 5604, 0.35, "f")
	Hub.blob(m, 24.5, 25.0, 8.2, 6.4, "s", 5605, 0.2, "f.")
	Hub.blob(m, 24.5, 25.0, 7.0, 5.2, "~", 5606, 0.2, "s")
	Hub.blob(m, 27.0, 21.2, 2.8, 1.2, "i", 5607, 0.3, "~")
	Hub.blob(m, 4.5, 22.5, 3.0, 2.2, "b", 5608, 0.35, "f.")
	Hub.blob(m, 9.5, 11.0, 2.4, 1.6, "r", 5609, 0.25)
	Hub.blob(m, 21.5, 10.5, 2.4, 1.5, "r", 5610, 0.25)
	Hub.fill_rect(m, 9, 24, 12, 26, "F")
	# hand-laid 2x view (cols 12..19, rows 14..21): forest edge, clearing, the lake's north-west corner
	Hub.stamp(m, 11, 13, [
		"ffffffffff",
		"ffffffffff",
		"fffff..fff",
		"fff.......",
		"ff........",
		"f.........",
		"f.......ss",
		"ff.....ss~",
		"f.....ss~~",
		"ff...ss~~~",
		"f...ss~~~~",
	])
	var o: Array = []
	var tb := "bio/taiga/"
	# spruce-dominant: about one tree in seven is a larch or birch
	var conifers: Array = []
	for i in 11:
		conifers.append(tb + ("spruce0" if i % 2 == 0 else "spruce1"))
	# wide jitter plus a sparser half-tile-up pass of young spruce, so the stand never lines up in rows
	Hub.scatter(m, "f", conifers + [tb + "larch0", tb + "birch0"], 0.62, 5611, o, true, Hub.VIEW_2X, 26, 9)
	Hub.scatter(m, "f", [tb + "spruce1", tb + "spruce1", tb + "spruce0", tb + "larch0"], 0.24, 5618, o, true,
		Hub.VIEW_2X, 10, 8)
	Hub.scatter(m, "f", [tb + "spruce1", tb + "spruce0", tb + "spruce1", tb + "spruce0", tb + "spruce1",
		tb + "larch1"], 0.4, 5612, o, true, Hub.VIEW_2X, 12, 5)
	Hub.scatter(m, ".", [tb + "blueberry", tb + "lingonberry", tb + "fern", tb + "fern"], 0.22, 5613, o, true,
		Hub.VIEW_2X, 24)
	Hub.scatter(m, ".", [tb + "spruce1", tb + "birch0", tb + "spruce0", tb + "larch1"], 0.05, 5614, o, true)
	Hub.scatter(m, ".", [tb + "stump", tb + "log"], 0.03, 5615, o, false)
	Hub.scatter(m, "^", [tb + "spruce2"], 0.3, 5616, o, true)
	Hub.scatter(m, "b", [tb + "lingonberry", tb + "blueberry", tb + "fern"], 0.3, 5617, o, true, Hub.VIEW_2X, 22)
	# the edge stand sits a tile into the view so its crowns, not just its trunks, frame the clearing
	for t in [["spruce0", 14.2, 15.3], ["spruce1", 18.6, 15.2], ["spruce1", 12.4, 17.4], ["spruce0", 13.3, 16.4],
			["spruce1", 14.4, 16.9], ["larch0", 16.3, 15.9], ["spruce0", 17.9, 16.3], ["spruce1", 19.3, 16.8],
			["birch1", 19.0, 17.9]]:
		o.append(Hub.obj(tb + t[0], t[1], t[2], int(t[1] * 10.0) % 2 == 0, true))
	for t in [["blueberry", 13.2, 17.5], ["lingonberry", 14.8, 17.2], ["fern", 12.9, 19.0], ["fern", 18.9, 18.4],
			["blueberry", 16.9, 21.6], ["lingonberry", 12.8, 21.9], ["fern", 15.6, 21.4]]:
		o.append(Hub.obj(tb + t[0], t[1], t[2], int(t[1] * 10.0) % 2 == 1, true))
	o.append(Hub.obj(tb + "log", 13.6, 20.6))
	o.append(Hub.obj(tb + "stump", 17.6, 17.6))
	o.append(Hub.obj(tb + "elk/walk", 15.6, 19.2))
	# 1x view: iron and coal on the granite outcrops, the potato plot, elk at the lake, wolves on the prowl
	for i in 4:
		o.append(Hub.obj(tb + "iron/%d" % i, [8.6, 10.2, 9.0, 10.7][i], [10.6, 10.4, 11.8, 11.7][i]))
		o.append(Hub.obj(tb + "coal/%d" % i, [20.6, 22.2, 21.0, 22.6][i], [10.1, 10.0, 11.3, 11.2][i]))
	for y in range(24, 27):
		for x in range(9, 13):
			var st := 0 if (x == 12 and y == 26) else 27 - y
			o.append([tb + "potato/%d" % st, x * Hub.TILE + 16, y * Hub.TILE + 16, false, false])
	o.append(Hub.obj(tb + "elk/idle", 21.2, 19.4))
	o.append(Hub.obj(tb + "elk/idle", 24.5, 13.6, true))
	o.append(Hub.obj(tb + "elk/walk", 5.5, 13.8, true))
	o.append(Hub.obj(tb + "wolf/walk", 13.0, 23.5))
	o.append(Hub.obj(tb + "wolf/idle", 7.5, 23.3))
	o.append(Hub.obj(tb + "wolf/idle", 26.0, 32.5, true))
	# snow falling over the 1x view (8 x 10 tiles of 64 px around FOCUS). Flakes over dark open water
	# read as a starfield: none over blocks that are all lake, faint over blocks touching the shore.
	var over: Array = []
	for i in 80:
		var ox := 256 + (i % 8) * 64
		var oy := 256 + (i >> 3) * 64
		var wet := 0
		for d in 4:
			if Hub.at(m, (ox >> 5) + (d & 1), (oy >> 5) + (d >> 1)) == "~":
				wet += 1
		if wet < 4:
			over.append([tb + "snow", ox, oy, 0.7 if wet == 0 else 0.3])
	return {"id": "taiga", "title": "Taiga", "tag": "start planet", "grounds": g, "water": "~",
		"shallow": LAKE[3], "foam": LAKE[5], "mountain": "^", "cliff_top": SNOW[4], "map": Hub.rows(m),
		"objects": o, "over": over}

static func _taiga_ramps() -> Dictionary:
	return {
		"fixed": [SNOW, ELK, ELK_PALE, ANTLER, BIRCH_BARK, BIRCH_MARK, BLUEBERRY, LINGONBERRY, WOOD] +
			_wolf_fixed(WOLF_GREY) + _potato_fixed() + _deposit_fixed() + SAMPLE_FIXED,
		"foliage": [
			{"name": "boreal", "SPRUCE": SPRUCE, "LARCH": LARCH, "BIRCH_LEAF": BIRCH_LEAF, "UNDER": UNDER},
			{"name": "autumn larch", "SPRUCE": _hex("141c24 1c2e30 27423c 365848 4d7052 82946a"),
				"LARCH": _hex("3a2a1e 664020 9a6424 c89030 e8bc4a f8e08a"),
				"BIRCH_LEAF": _hex("3c3020 6a5426 9c7e2c d0b03c f2dc6e"),
				"UNDER": _hex("3a1a24 64242c 902e30 b84a36 d8784a")},
			{"name": "frosted", "SPRUCE": _hex("1e2a3a 2c4250 42606a 62827e 8aa494 c4d4c8"),
				"LARCH": _hex("3e4a4a 5a6c62 7c8e78 a4b096 ccd4ba eceedc"),
				"BIRCH_LEAF": _hex("36464a 52665e 74887a 9eac98 d0d8c6"),
				"UNDER": _hex("2c3440 44525a 627672 8a9a90 b8c4b8")},
			{"name": "black spruce", "SPRUCE": _hex("0a1020 0e1a2c 142638 1a3646 264c52 466a64"),
				"LARCH": _hex("1c2a26 2c4030 44583a 607444 86945a b4b880"),
				"BIRCH_LEAF": _hex("18282a 263e34 3a583e 567448 7e9a5e"),
				"UNDER": _hex("12202a 1c3234 2a4a3e 406248 668458")},
		],
		"ground": [
			{"name": "boreal", "LITTER": LITTER, "MOSS": MOSS, "TAIGA_LICHEN": TAIGA_LICHEN, "GRANITE": GRANITE,
				"SHORE": SHORE, "BOG": BOG},
			{"name": "autumn", "LITTER": _hex("341c1c 582a22 86402a b0603a d0884e"),
				"MOSS": _hex("2e2e24 4a4630 6e6438 948444 b8a85a"), "TAIGA_LICHEN": _hex("8a8470 b4ac90 d8d0b0 f0ead0"),
				"GRANITE": _hex("30283a 52445a 786676 a08c94 c8b4b2"), "SHORE": _hex("3e3230 62504a 887260 ae9478 d4bc96"),
				"BOG": _hex("361e24 5e2a30 8a3a36 a8543c c07a4a")},
			{"name": "hoarfrost", "LITTER": _hex("3a3040 5a4a56 7c6870 a08c90 c4b4b4"),
				"MOSS": _hex("2e3c48 465a60 64787a 8a9c98 b8c6c0"), "TAIGA_LICHEN": _hex("9aa8b4 bcc8d0 dce4ea f2f6f8"),
				"GRANITE": _hex("343448 545468 7a7a8a a2a2ae cccad2"), "SHORE": _hex("403e4c 62606a 88868c aeacae d6d4d0"),
				"BOG": _hex("3a3044 5a4858 7c6670 9c8888 bcacaa")},
			{"name": "dark peat", "LITTER": _hex("1e1420 301e24 482a28 643c30 805640"),
				"MOSS": _hex("14261e 1e3a28 2c5230 426e3a 64904a"), "TAIGA_LICHEN": _hex("506a5e 7a9484 a6bca8 ccdcc4"),
				"GRANITE": _hex("222030 3a3446 5a5262 7e7484 a89ca4"), "SHORE": _hex("2a2628 463e3a 665a50 887a6a b0a088"),
				"BOG": _hex("1e1a1e 342428 50362e 6c4e36 887040")},
		],
		"water": [
			{"name": "dark lake", "LAKE": LAKE, "TAIGA_ICE": TAIGA_ICE},
			{"name": "glacial teal", "LAKE": _hex("0c2430 103c48 16585e 207a74 38a08e 80d0be"),
				"TAIGA_ICE": _hex("3e8094 6cb0bc a4dad8 dcf8f0")},
			{"name": "tannin brown", "LAKE": _hex("1a1416 2a2020 3c2e28 544232 766446 a89a74"),
				"TAIGA_ICE": _hex("6a6478 9690a0 c4c0c6 ece8e6")},
		],
	}

# ==================================================================================================
# HIGHLANDS production (sub-lane highlands: edit only between this banner and the STEPPE banner; the
# panel is _highlands_panel() in here). Predator: "snow_leopard" (biome_defs' highlands PREDATOR is the
# generic "stalker"; tests map stalker -> snow_leopard).
# ==================================================================================================

static func _build_highlands(s, seed: int) -> void:
	s.add_ground("highlands_meadow", _hl_meadow(seed + 7001))
	s.add_ground("highlands_moor", _hl_moor(seed + 7002))
	s.add_ground("highlands_peat", _hl_peat(seed + 7003))
	s.add_ground("highlands_scree", _hl_scree(seed + 7004))
	s.add_ground("highlands_granite", _hl_granite(seed + 7005))
	s.add_ground("highlands_snow", _hl_snow(seed + 7006))
	s.add_ground("highlands_tarn", _hl_tarn(seed + 7007))
	s.add_ground("highlands_cliff", _hl_cliff(seed + 7008))
	var w := "bio/highlands/"
	for v in 3:
		_add(s, w + "heather%d" % v, _hl_heather(v, seed + 7100 + v))
	for v in 2:
		_add(s, w + "juniper%d" % v, _hl_juniper(v, seed + 7120 + v))
	for v in 3:
		_add(s, w + "krummholz%d" % v, _hl_krummholz(v, seed + 7140 + v))
	for v in 3:
		_add(s, w + "flowers%d" % v, _hl_flowers(v, seed + 7160 + v))
	for v in 3:
		_add(s, w + "snowpatch%d" % v, _hl_snowpatch(v, seed + 7200 + v))
	var bsz := [[11.0, 8.0], [8.0, 6.0]]
	for v in 2:
		var b := _snow_rock(seed + 7180 + v, bsz[v][0], bsz[v][1], v)
		b["sh"] = [bsz[v][0] + 2.0, bsz[v][1] * 0.45 + 1.0, 3.0, 0.0]
		_add(s, w + "boulder%d" % v, b)
	_build_hl_goat(s)
	_build_hl_leopard(s)
	for v in 4:
		s.add(w + "wind%d" % v, _hl_wind(v, seed + 7300 + v), Vector2i.ZERO)

static func _highlands_grounds() -> Dictionary:
	return {
		K_OPEN: ["highlands_meadow", 6.0, 5.0, 4.0, HIGH_GRASS[0]],
		K_FOREST: ["highlands_moor", 5.0, 4.0, 4.0, HIGH_MOOR[0]],
		K_ROCK: ["highlands_granite", 3.0, 4.0, 3.0, HIGH_GRANITE[0]],
		K_SHORE: ["highlands_scree", 3.5, 3.0, 3.0, HIGH_GRANITE[0]],
		K_WATER: ["highlands_tarn", 0.0, 0.0, 0.0, HIGH_TARN[0]],
		K_HIGH: ["highlands_snow", 8.0, 5.0, 4.0, HIGH_SNOW[1]],
		K_ICE: ["highlands_snow", 8.0, 5.0, 4.0, HIGH_SNOW[1]],
		K_SPARE: ["highlands_peat", 4.0, 4.0, 4.0, HIGH_PEAT[0]],
	}

# --- Highlands grounds (64x64, tileable: Terrain._base / _scatter / _wput wrap at 64) ---------------

## Alpine meadow: short cool grass in lit tufts, gentian / saxifrage / white star flowers, granite pebbles.
static func _hl_meadow(seed: int) -> Image:
	var g := HIGH_GRASS
	var gr := HIGH_GRANITE
	var im := Terrain._base(seed, [g[1], g[2], g[2], g[3]], [0.16, 0.5, 0.86], 9.0)
	Terrain._scatter(im, seed + 4, 5, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, g[3]); Terrain._wput(m, x + 1, y, g[4] if h % 3 == 0 else g[3])
		Terrain._wput(m, x - 1, y + 1, g[1]); Terrain._wput(m, x, y + 1, g[2]); Terrain._wput(m, x + 1, y + 1, g[1]))
	Terrain._scatter(im, seed + 7, 8, 0.15, func(m: Image, x: int, y: int, h: int) -> void:
		match h % 4:
			0:
				Terrain._wput(m, x, y, HIGH_GENTIAN[2]); Terrain._wput(m, x + 1, y, HIGH_GENTIAN[1])
				Terrain._wput(m, x, y + 1, HIGH_GENTIAN[1]); Terrain._wput(m, x + 1, y + 1, HIGH_GENTIAN[0])
			1:
				Terrain._wput(m, x, y, HIGH_SAXI[2]); Terrain._wput(m, x + 1, y, HIGH_SAXI[1])
				Terrain._wput(m, x + 1, y + 1, HIGH_SAXI[0])
			2:
				Terrain._wput(m, x, y, P.WHITE); Terrain._wput(m, x + 1, y, SNOW[3]); Terrain._wput(m, x, y + 1, SNOW[2])
			_:
				Terrain._wput(m, x, y, HIGH_SAXI[1]); Terrain._wput(m, x + 2, y + 1, HIGH_GENTIAN[1])
		Terrain._wput(m, x - 1, y + 2, g[1]); Terrain._wput(m, x, y + 2, g[0]))
	Terrain._scatter(im, seed + 11, 16, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, gr[4]); Terrain._wput(m, x + 1, y, gr[3]); Terrain._wput(m, x, y + 1, gr[2])
		Terrain._wput(m, x + 1, y + 1, gr[1]); Terrain._wput(m, x + 1, y + 2, g[0]); Terrain._wput(m, x + 2, y + 1, g[0]))
	return im

## Heather moor: a carpet of low heather on dusky peaty soil, in irregular tufts 2-5 px across and 1-3 rows
## tall (lit top-left, darker underside, a dark pixel or two under them) that bloom purple in loose drifts: on a
## blooming tuft most top pixels are pink, and single bloom pixels lie between the tufts. Tufts and bloom sit on
## mirror-safe blue noise (_hl_marks) and are blob-shaped, so the mirrored cells show no grid, rows or rings.
static func _hl_moor(seed: int) -> Image:
	var m0 := HIGH_MOOR
	var hh := HIGH_HEATHER
	var bl := HIGH_BLOOM
	var im := Terrain._base(seed, [m0[1], hh[1], hh[1], hh[2]], [0.16, 0.42, 0.8], 8.0)
	# bloom drifts: 8 px patches, levelled so every row and column of the cell blooms the same on average; a
	# bare (or pink) row at the cell edge would meet its mirror twin and stripe the moor every 64 px
	var dr := PackedFloat32Array()
	dr.resize(64 * 64)
	var rs := PackedFloat32Array()
	rs.resize(64)
	rs.fill(0.0)
	var cs := PackedFloat32Array()
	cs.resize(64)
	cs.fill(0.0)
	var tot := 0.0
	for iy in 64:
		for ix in 64:
			var v := Px.noise(ix, iy, seed + 5, 8.0, 64) * 0.75 + Px.rand01(ix, iy, seed + 6) * 0.35
			dr[iy * 64 + ix] = v
			rs[iy] += v
			cs[ix] += v
			tot += v
	for iy in 64:
		for ix in 64:
			dr[iy * 64 + ix] += 0.55 + tot / 4096.0 - (rs[iy] + cs[ix]) / 64.0
	var drift := func(x: int, y: int) -> float:
		return dr[posmod(y, 64) * 64 + posmod(x, 64)]
	for p: Vector2i in _hl_marks(seed + 3, 5.0, 2.0):
		var h := Px.hash3(p.x, p.y, seed + 4)
		var rx := 1.2 + float(h % 100) / 100.0 * 1.0
		var ry := 1.0 + float((h >> 7) % 100) / 100.0 * 0.6
		var bloom: bool = float(drift.call(p.x, p.y)) > 0.52
		var inside := func(dx: int, dy: int) -> bool:
			var q := (dx / rx) * (dx / rx) + (dy / ry) * (dy / ry)
			return q + (Px.rand01(p.x + dx, p.y + dy, h) - 0.5) * 0.9 < 1.0
		for dy in range(-2, 3):
			for dx in range(-3, 4):
				if not inside.call(dx, dy):
					continue
				var r := Px.rand01(p.x + dx, p.y + dy, seed + 7)
				var c: Color = hh[2]
				if not inside.call(dx, dy - 1):
					c = hh[3] if dx <= 0 else hh[2]
					if bloom and r < 0.7:
						c = bl[4] if (dx < 0 and r < 0.08) else (bl[3] if dx <= 0 else bl[2])
				elif not inside.call(dx, dy + 1):
					c = bl[1] if (bloom and r < 0.3) else hh[1]
					if not inside.call(dx, dy + 2) and r > 0.3:
						Terrain._wput(im, p.x + dx, p.y + dy + 1, hh[0])
				elif bloom and r < 0.3:
					c = bl[2]
				Terrain._wput(im, p.x + dx, p.y + dy, c)
	# loose bloom between the tufts: single pink pixels, some with a dark pixel under them, in the drifts only;
	# right up to the seam (a twin there is a 2 px pink dash, like any tuft top, where a margin left a bare lane)
	for p: Vector2i in _hl_marks(seed + 8, 3.0, 0.0):
		if float(drift.call(p.x, p.y)) < 0.56:
			continue
		var r := Px.rand01(p.x, p.y, seed + 9)
		Terrain._wput(im, p.x, p.y, bl[3] if r < 0.45 else bl[2])
		if r > 0.6:
			Terrain._wput(im, p.x, p.y + 1, bl[1])
	for p: Vector2i in _hl_marks(seed + 10, 12.0, 2.0):
		if Px.rand01(p.x, p.y, seed + 11) < 0.4:
			continue
		Terrain._wput(im, p.x, p.y, HIGH_GRASS[3]); Terrain._wput(im, p.x, p.y + 1, HIGH_GRASS[2])
		Terrain._wput(im, p.x + 2, p.y + 1, HIGH_GRASS[3]); Terrain._wput(im, p.x + 2, p.y + 2, HIGH_GRASS[1])
	return im

## Marks for a mirrored highlands ground: _spread's even blue noise with no centre within e px (the mark's own
## half-size) of a cell edge, so a mark never merges with its mirrored twin across a seam. The edge band is
## blocked before the spread (one-pixel avoid points), not culled after it: a culled point would still have
## kept its r-wide neighbourhood empty and left a bare lane along every seam. The noise has no rows or columns,
## so the twins never line up into stripes or rings.
static func _hl_marks(seed: int, r: float, e: float) -> Array:
	var edge: Array = []
	for y in 64:
		for x in 64:
			if minf(x, 63 - x) < e or minf(y, 63 - y) < e:
				edge.append(Vector2i(x, y))
	return _spread(seed, r, edge, 0.5)

## Peat bog: dark wet peat with soft sheen glints of uneven length (some step a row, a few shadow pixels under
## them; no open water), rounded sphagnum hummocks of mixed size (green, some rusty red) and rare small
## clusters of cotton grass on stems, all on mirror-safe blue noise (_hl_marks), the hummocks thinned into
## clumps and open peat: no grid, no rows and no stripes.
static func _hl_peat(seed: int) -> Image:
	var p := HIGH_PEAT
	var g := HIGH_GRASS
	var im := Terrain._base(seed, [p[0], p[1], p[1], p[2]], [0.2, 0.55, 0.86], 9.0)
	for q: Vector2i in _hl_marks(seed + 9, 11.0, 2.0):
		var h := Px.hash3(q.x, q.y, seed + 10)
		var ln := 2 + h % 5
		var x := q.x - ln / 2
		var y := q.y
		for i in ln:
			if i > 0 and ((h >> (5 + i)) & 7) == 0:
				y += 1 if ((h >> 13) & 1) == 0 else -1
			var mid := i > 0 and i < ln - 1 and ((h >> (16 + i)) % 3) != 0
			Terrain._wput(im, x + i, y, p[3] if mid else p[2])
			if ((h >> (8 + i)) % 3) == 0:
				Terrain._wput(im, x + i + 1, y + 1, p[0])
	for q: Vector2i in _hl_marks(seed + 5, 5.0, 2.5):
		# clumps: a two-octave field thins the blue noise into carpets and open peat (no even lattice, no rows);
		# hummocks grow big only in the clump cores, the fringes keep small ones
		var c := Px.noise(q.x, q.y, seed + 15, 16.0, 64) * 0.6 + Px.noise(q.x, q.y, seed + 16, 9.0, 64) * 0.3 \
			+ Px.rand01(q.x, q.y, seed + 17) * 0.3
		if c < 0.6:
			continue
		var h := Px.hash3(q.x, q.y, seed + 6)
		var size := h % 10
		if c < 0.66:
			size = mini(size, 4)
		elif c < 0.72:
			size = mini(size, 7)
		if minf(q.x, 63 - q.x) < 4 or minf(q.y, 63 - q.y) < 4:
			size = mini(size, 7)
		var red := ((h >> 5) % 4) == 0
		var hi: Color = LICHEN[1] if red else g[3]
		var bo: Color = LICHEN[0] if red else g[2]
		var lo: Color = p[3] if red else g[1]
		var cw := 3 if size < 3 else (6 if size > 7 else 4 + ((h >> 8) % 2))
		var rows := 2 if size < 3 else 3
		var x := q.x - cw / 2
		var y := q.y - rows / 2
		var nick := (h >> 10) % 3
		for i in range(1, cw - 1):
			if not (i == cw - 2 and nick == 0 and cw > 4):
				Terrain._wput(im, x + i, y, hi if i == 1 else bo)
		for i in cw:
			Terrain._wput(im, x + i, y + 1, hi if i == 0 else (bo if i < cw - 1 else lo))
		if rows == 3:
			for i in range(0 if nick != 1 else 1, cw):
				Terrain._wput(im, x + i, y + 2, bo if i < 2 else lo)
		for i in range(1, cw + (1 if nick != 2 else 0)):
			if ((h >> (14 + i)) % 4) != 0:
				Terrain._wput(im, x + i, y + rows, p[0])
	for q: Vector2i in _hl_marks(seed + 13, 18.0, 3.0):
		var h := Px.hash3(q.x, q.y, seed + 14)
		if h % 5 < 2:
			continue
		for k in 2 + h % 2:
			var hx := q.x - 2 + k * 2
			var hy := q.y + (k + h) % 2
			Terrain._wput(im, hx, hy, HIGH_SNOW[3]); Terrain._wput(im, hx, hy + 1, g[2]); Terrain._wput(im, hx, hy + 2, g[1])
	return im

## Scree: loose angular granite stones of mixed sizes heaped on dark grit; each stone has a lit top facet and
## left face, a dark right face and a cast shadow down-right. Small chips first, big blocks on top.
static func _hl_scree(seed: int) -> Image:
	var gr := HIGH_GRANITE
	var im := Terrain._base(seed, [gr[0], gr[1], gr[1], gr[2]], [0.18, 0.5, 0.84], 7.0)
	Terrain._scatter(im, seed + 2, 2, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, gr[2] if h % 3 == 0 else gr[0]))
	var stone := func(m: Image, x: int, y: int, sw: int, sh: int, cut: int) -> void:
		for j in sh:
			var l := x
			var r := x + sw - 1
			if j == 0 and sh > 1:
				if cut == 0: l += 1
				elif cut == 1: r -= 1
				else:
					l += 1; r -= 1
			elif j == sh - 1 and sh > 2:
				if cut == 0: r -= 1
				elif cut == 1: l += 1
			for i in range(l, r + 1):
				var c: Color = gr[2]
				if j == 0:
					c = gr[4] if i < r else gr[3]
				elif i == r:
					c = gr[1]
				elif i == l or (j == 1 and sh > 2 and i < l + (sw >> 1)):
					c = gr[3]
				elif j == sh - 1:
					c = gr[1] if sh > 2 else gr[2]
				Terrain._wput(m, i, y + j, c)
			Terrain._wput(m, r + 1, y + j + 1, gr[0])
		for i in range(x + 1, x + sw + 1):
			Terrain._wput(m, i, y + sh, gr[0])
	Terrain._scatter(im, seed + 37, 4, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		stone.call(m, x, y, 2, 1 + (h >> 3) % 2, h % 3))
	Terrain._scatter(im, seed + 20, 8, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		stone.call(m, x, y, 3 + h % 2, 2 + (h >> 3) % 2, (h >> 5) % 3))
	Terrain._scatter(im, seed + 3, 16, 0.85, func(m: Image, x: int, y: int, h: int) -> void:
		stone.call(m, x, y, 5 + h % 3, 3 + (h >> 3) % 2, (h >> 5) % 3))
	Terrain._scatter(im, seed + 41, 12, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, LICHEN[2]); Terrain._wput(m, x + 1, y, LICHEN[1]))
	return im

## Bare granite: broad slabs with grain speckle, joints (dark groove, lit lower lip) and lichen rosettes.
static func _hl_granite(seed: int) -> Image:
	var gr := HIGH_GRANITE
	var im := Terrain._base(seed, [gr[2], gr[2], gr[3], gr[3]], [0.3, 0.5, 0.78], 14.0)
	Terrain._scatter(im, seed + 2, 3, 0.45, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, gr[1] if h % 3 == 0 else (gr[4] if h % 3 == 1 else gr[2])))
	Terrain._scatter(im, seed + 6, 13, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 7 + h % 8
		var dir := 1 if (h >> 4) % 2 == 0 else -1
		var deep := h % 3 == 0
		for i in ln:
			var oy := dir * (i / 3)
			Terrain._wput(m, x + i, y + oy, gr[0] if deep or i % 3 == 1 else gr[1])
			Terrain._wput(m, x + i, y + oy + 1, gr[4] if deep and i % 3 == 0 else gr[3])
			if deep:
				Terrain._wput(m, x + i, y + oy - 1, gr[1]))
	Terrain._scatter(im, seed + 9, 11, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		if h % 2 == 0:
			Terrain._wput(m, x, y, HIGH_GRASS[3]); Terrain._wput(m, x + 1, y, HIGH_GRASS[2])
			Terrain._wput(m, x, y + 1, HIGH_GRASS[2]); Terrain._wput(m, x + 1, y + 1, HIGH_GRASS[1])
		else:
			Terrain._wput(m, x, y, LICHEN[2]); Terrain._wput(m, x + 1, y, LICHEN[1]); Terrain._wput(m, x, y + 1, LICHEN[1]))
	return im

## Snowfield: plain white snow (rare faint hollows, drawn unmirrored, so no blotch lattice) and a few sparse, gently arched drift ridges (lit crest
## over a blue-grey lee that fades out). Low density and irregular lengths, so no dot lattice.
static func _hl_snow(seed: int) -> Image:
	var sn := HIGH_SNOW
	var im := Terrain._base(seed, [sn[3], sn[4]], [0.14], 14.0)
	Terrain._scatter(im, seed + 3, 16, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 8 + h % 15
		var arch := 1.0 + float((h >> 4) % 3)
		for i in ln:
			var u := float(i) / float(ln)
			var oy := -roundi(sin(u * PI) * arch)
			Terrain._wput(m, x + i, y + oy, sn[4])
			if i > 1 and i < ln - 2 and u > 0.3 and u < 0.7:
				Terrain._wput(m, x + i, y + oy + 1, sn[2])
			else:
				Terrain._wput(m, x + i, y + oy + 1, sn[3]))
	return im

## Tarn: deep cold water, wind ripples (lit crest over a dark trough) and sparse sky glints.
static func _hl_tarn(seed: int) -> Image:
	var w := HIGH_TARN
	var im := Terrain._base(seed, [w[2], w[2], w[2], w[3]], [0.25, 0.6, 0.84], 16.0)
	Terrain._scatter(im, seed + 2, 9, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 2 + h % 8
		for i in ln:
			Terrain._wput(m, x + i, y, w[4] if i == 1 and h % 5 == 0 else w[3])
			if i > 0 and (h >> 6) % 3 != 0:
				Terrain._wput(m, x + i, y + 1, w[1]))
	Terrain._scatter(im, seed + 6, 19, 0.22, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, w[4]); Terrain._wput(m, x + 1, y, w[3]))
	return im

## Cliff face under the snow ridge (the panel's "cliff" layer, never mirrored), drawn as a sheet of four 16 px
## pieces: the shader (cliff_cells = 4) picks one per 16 px world column by hash, so a long cliff never repeats in
## step. Rows 8-31 are the face under the ink line, rows 32-51 the foot that spills into the tile below
## (transparent outside the rock); rows 0-7 and 52-63 are unused. Each piece is built from smooth profiles that
## reach the same joint values at both edges, so any two pieces meet: a snow drape of varying depth (lit left
## flanks, drips, a bare notch or a deep lobe), granite with lit facets, slanting ledges (some snow-capped) and
## fissures, a ragged base line, and below it an even grit spill, small talus fans, fallen blocks and a contact shadow.
static func _hl_cliff(seed: int) -> Image:
	var gr := HIGH_GRANITE
	var sn := HIGH_SNOW
	var shade: Color = gr[0]
	var im := Px.img(64, 64)
	var prof := func(x: int, bumps: Array) -> float:
		var v := 0.0
		for b: Array in bumps:
			var t: float = (float(x) - float(b[0])) / float(b[1])
			v += float(b[2]) * exp(-t * t)
		return v * clampf(minf(float(x) + 0.5, 15.5 - float(x)) / 3.0, 0.0, 1.0)
	# drape/base/facet: profile bumps [x, width, height]; ledges: [row, shift bumps, strength bumps];
	# fis: fissures [x, top row, length]; drips: columns; fans: [apex x, half width, height]; blocks: [x, w, h]
	var pieces: Array = [
		{"drape": [[6, 2.2, 5], [12.5, 1.6, -2]], "base": [[4, 2, 1.5], [11, 2.5, -1.5]],
			"facet": [[3, 2, 0.7], [9, 2, -0.6], [13.5, 1.5, 0.5]],
			"ledges": [[16, [[5, 3, 2]], [[3, 2, 0.9], [13, 1.5, 0.6]]], [24, [[11, 3, -1.5]], [[10, 2.5, 1.0]]]],
			"fis": [[8, 21, 9], [12, 13, 6]], "drips": [5, 8], "fans": [[4, 4, 8]], "blocks": []},
		{"drape": [[8.5, 2.2, -4], [2.5, 1.4, 2], [13.5, 1.2, 1.5]], "base": [[3, 2, -1.5], [10, 3, 2]],
			"facet": [[9, 3, 0.6], [2, 1.5, -0.5]],
			"ledges": [[16, [[9, 2.5, -2]], [[9, 3, 1]]], [24, [[4, 3, 1.5]], [[5, 2, 0.7]]]],
			"fis": [[11, 12, 9], [3, 22, 6]], "drips": [], "fans": [[11, 3, 7]], "blocks": []},
		{"drape": [[4, 2, 2.5], [10.5, 2.5, -1.5], [14, 1.2, 1]], "base": [[7, 2, 1.5], [13, 1.5, -1]],
			"facet": [[6, 2.5, -0.6], [12, 2, 0.6]],
			"ledges": [[16, [[12, 2, 1.5]], [[7, 3, 1]]], [24, [[6, 3.5, 2]], [[4, 2, 0.8]]]],
			"fis": [[6, 14, 8], [10, 23, 10]], "drips": [4, 13], "fans": [[12, 3, 7]], "blocks": []},
		{"drape": [[10, 2.2, 4], [4, 1.8, -2]], "base": [[2.5, 2, 1], [9, 3, -2]],
			"facet": [[3, 2, 0.6], [9, 3, -0.5]],
			"ledges": [[16, [[3, 2.5, -1.5]], [[4, 2.5, 0.9]]], [24, [[10, 3, -2]], [[10, 3, 1]]]],
			"fis": [[5, 18, 7], [12, 17, 6]], "drips": [10], "fans": [], "blocks": [[5, 3, 2], [12, 2, 2]]},
	]
	for k in pieces.size():
		var pc: Dictionary = pieces[k]
		var ox := k * 16
		var hk := seed + 101 * (k + 1)
		var dep: Array[int] = []
		var base: Array[int] = []
		for x in 16:
			var inner := x > 0 and x < 15
			var jd: int = [0, 0, 0, 1, -1][Px.hash3(x, k, hk) % 5] if inner else 0
			var jb: int = [0, 0, 1, -1][Px.hash3(x, k, hk + 1) % 4] if inner else 0
			dep.append(clampi(3 + roundi(float(prof.call(x, pc["drape"]))) + jd, 0, 10))
			base.append(clampi(37 + roundi(float(prof.call(x, pc["base"]))) + jb, 33, 43))
		# granite: noise facets (lit share set by the facet profile), then the two ledges
		for x in 16:
			var sx := ox + x
			var lit := 0.45 + 0.25 * float(prof.call(x, pc["facet"]))
			for y in 8:
				im.set_pixel(sx, y, sn[3])
			for y in range(8, base[x]):
				var v := Px.noise(sx, y * 1.6, hk + 3, 2.5, 64) * 0.75 + Px.rand01(sx, y, hk + 4) * 0.25
				var c: Color = gr[2] if v < lit else gr[1]
				if v < lit * 0.25:
					c = gr[3]
				elif v > 0.92:
					c = gr[0]
				im.set_pixel(sx, y, c)
			for ld: Array in pc["ledges"]:
				var st := float(prof.call(x, ld[2]))
				var ly: int = int(ld[0]) + roundi(float(prof.call(x, ld[1])))
				if st < 0.12 or ly <= 8 + dep[x] or ly + 1 >= base[x]:
					continue
				var r := Px.rand01(sx, ly, hk + 5)
				if st < 0.3:
					if r < 0.5:
						im.set_pixel(sx, ly, gr[1])
					continue
				var top: Color = gr[2]
				if st > 0.65 and r < 0.45:
					top = sn[3]
				elif st > 0.45:
					top = gr[3]
				im.set_pixel(sx, ly, top)
				im.set_pixel(sx, ly + 1, gr[0] if st > 0.45 else gr[1])
		# fissures: dark cracks that wander a pixel every 3 rows, lit on the left lip
		for f: Array in pc["fis"]:
			var fx: int = f[0]
			var fh := Px.hash3(k, fx, hk + 6)
			var y0: int = f[1]
			var ln: int = f[2]
			for i in ln:
				var y := y0 + i
				if i > 0 and i % 3 == 0:
					fx = clampi(fx + (1 if ((fh >> i) & 1) == 1 else -1), 2, 13)
				if y >= base[fx]:
					break
				if y < 8 + dep[fx] or Px.rand01(fx, y, hk + 14) < 0.15:
					continue
				im.set_pixel(ox + fx, y, gr[1] if i == ln - 1 else gr[0])
				if Px.rand01(fx, y, hk + 7) < 0.35:
					im.set_pixel(ox + fx - 1, y, gr[3])
		# snow drape from the lip: lit top row and left flanks, shaded bottom and right flanks, drips, cast shadow
		for x in 16:
			var sx := ox + x
			var d: int = dep[x]
			var dl: int = dep[x - 1] if x > 0 else 3
			var dr: int = dep[x + 1] if x < 15 else 3
			if d == 0:
				im.set_pixel(sx, 8, gr[3])
				continue
			for i in d:
				var c: Color = sn[2]
				if i == 0 or (d > dl and i >= dl):
					c = sn[3]
				elif (d > dr and i >= dr) or i == d - 1:
					c = sn[1]
				im.set_pixel(sx, 8 + i, c)
			var n := 0
			if (pc["drips"] as Array).has(x):
				n = 1 + Px.hash3(x, k, hk + 8) % 3
			for i in n:
				im.set_pixel(sx, 8 + d + i, sn[1] if i == n - 1 else sn[2])
			var sy := 8 + d + n
			if sy < base[x]:
				im.set_pixel(sx, sy, gr[0])
			if d + n >= 5 and sy + 1 < base[x]:
				im.set_pixel(sx, sy + 1, gr[1])
		# talus fans: grit thinning downwards and outwards from an apex at the wall foot, a few lit stones on top
		for fan: Array in pc["fans"]:
			var cx: int = fan[0]
			var hw: float = fan[1]
			var ht: int = fan[2]
			var ap: int = base[cx] - 1
			for t in ht + 1:
				var y := ap + t
				if y > 51:
					break
				var u := float(t) / float(ht)
				var h := 0.7 + hw * pow(u, 0.65)
				for x in range(maxi(1, cx - ceili(h)), mini(14, cx + ceili(h)) + 1):
					var e := absf(float(x - cx)) / h
					if y < base[x] - 1 or e > 1.0:
						continue
					if Px.rand01(ox + x, y, hk + 9) > 0.9 - 0.75 * u - 0.55 * e * e:
						continue
					var r2 := Px.rand01(ox + x, y, hk + 10)
					var c: Color = gr[1]
					if r2 < 0.1:
						c = gr[0]
					elif r2 > 0.9:
						c = gr[3]
					elif r2 < (0.55 if x < cx else 0.35):
						c = gr[2]
					im.set_pixel(ox + x, y, c)
			for s in int(hw * ht * 0.35):
				var sh := Px.hash3(s, cx, hk + 11)
				var t := 1 + sh % ht
				var y := ap + t
				var hl := 0.7 + hw * pow(float(t) / float(ht), 0.65)
				var x := clampi(cx + roundi((float((sh >> 8) % 1000) / 500.0 - 1.0) * hl * 0.8), 1, 13)
				var w := 1 + (sh >> 20) % 2
				if y > 50 or y < base[x] or y < base[x + w - 1]:
					continue
				for i in w:
					im.set_pixel(ox + x + i, y, gr[4] if (i == 0 and ((sh >> 22) & 1) == 0) else gr[3])
					im.set_pixel(ox + x + i, y + 1, gr[1])
			if hw >= 5.0:
				var py := ap + ht / 3
				im.set_pixel(ox + cx - 2, py, sn[3])
				im.set_pixel(ox + cx - 1, py, sn[2])
		# fallen blocks against the wall foot: lit top and left face, dark right face and bottom, shadow under
		for b: Array in pc["blocks"]:
			var bx: int = b[0]
			var bw: int = b[1]
			var bh: int = b[2]
			var by := base[bx] - 1
			for j in bh:
				for i in bw:
					var c: Color = gr[1]
					if j == 0:
						c = gr[4] if i == 0 else gr[3]
					elif i == 0:
						c = gr[2]
					elif i == bw - 1 or j == bh - 1:
						c = gr[0]
					im.set_pixel(ox + bx + i, by + j, c)
			for i in range(1, bw + 1):
				if im.get_pixel(ox + bx + i, by + bh).a == 0.0:
					im.set_pixel(ox + bx + i, by + bh, Color(shade, 0.55))
		# an even spill of grit along the whole foot (same in every piece, so no 16 px rhythm), thinning downwards
		for x in 16:
			for t in 7:
				var y: int = base[x] + t
				var pr := 0.65 * pow(1.0 - float(t) / 7.0, 2.0)
				if im.get_pixel(ox + x, y).a > 0.0 or Px.rand01(ox + x, y, hk + 15) > pr:
					continue
				var r3 := Px.rand01(ox + x, y, hk + 16)
				im.set_pixel(ox + x, y, gr[2] if r3 < 0.45 else (gr[3] if r3 > 0.88 else gr[1]))
		# a few stray stones out on the foot
		for s in 4:
			var sh := Px.hash3(s, k, hk + 12)
			var x := sh % 15
			var y: int = base[x] + 2 + (sh >> 8) % 6
			if y > 50 or im.get_pixel(ox + x, y).a > 0.0:
				continue
			im.set_pixel(ox + x, y, gr[3] if ((sh >> 12) & 1) == 0 else gr[2])
			im.set_pixel(ox + x, y + 1, gr[0])
		# soft contact shadow where the wall meets the ground (transparent pixels only)
		for x in 16:
			var sx := ox + x
			if im.get_pixel(sx, base[x]).a == 0.0:
				im.set_pixel(sx, base[x], Color(shade, 0.55))
			if im.get_pixel(sx, base[x] + 1).a == 0.0 and Px.rand01(sx, base[x], hk + 13) < 0.6:
				im.set_pixel(sx, base[x] + 1, Color(shade, 0.3))
	return im

# --- Highlands flora -------------------------------------------------------------------------------

## Snow dusting on the top edge of every column above row ymax (the sample cloudberry's look).
static func _hl_dust(c: Image, sd: int, ymax: int, split_x: float, every: int) -> void:
	var src := c.duplicate() as Image
	for x in c.get_width():
		for y in range(0, ymax):
			if src.get_pixel(x, y).a > 0.5:
				if Px.hash3(x, 3, sd) % every != 0:
					c.set_pixel(x, y, HIGH_SNOW[4] if x < split_x else HIGH_SNOW[3])
					if Px.hash3(x, 4, sd) % 2 == 0 and y + 1 < ymax and src.get_pixel(x, y + 1).a > 0.5:
						c.set_pixel(x, y + 1, HIGH_SNOW[2])
				break

## Lingering snow patch lying flat on the meadow (origin on its top-centre row, so anything standing on it
## sorts in front): a ragged melting outline with a few holes, lit upper lip and top-left surface, a blue
## shaded lower rim (its thickness), a 1 px shadow on the grass below and grass tips poking through.
static func _hl_snowpatch(v: int, sd: int) -> Dictionary:
	var sizes := [[76, 32], [58, 26], [44, 20]]
	var sz: Array = sizes[v]
	var w: int = sz[0]
	var h: int = sz[1]
	var sn := HIGH_SNOW
	var g := HIGH_GRASS
	var c := Px.img(w, h)
	var cx := w * 0.5
	var cy := h * 0.46
	var rx := w * 0.5 * 0.8
	var ry := h * 0.5 * 0.74
	var inside := PackedByteArray()
	inside.resize(w * h)
	var mv := PackedFloat32Array()
	mv.resize(w * h)
	for y in h:
		for x in w:
			var dx := (x + 0.5 - cx) / rx
			var dy := (y + 0.5 - cy) / ry
			var k := (1.0 - (dx * dx + dy * dy) + (Px.noise(x, y, sd, 9.0) - 0.5) * 0.75
				+ (Px.noise(x, y, sd + 9, 3.0) - 0.5) * 0.3)
			mv[y * w + x] = k
			var on := k > 0.0 and x > 0 and x < w - 1 and y > 0 and y < h - 2
			if on and k < 0.1 and (x + y) % 2 == 0:
				on = false
			if on and k < 0.7 and Px.noise(x, y, sd + 21, 4.0) > 0.8:
				on = false
			inside[y * w + x] = 1 if on else 0
	for y in h:
		for x in w:
			var here := inside[y * w + x] == 1
			var up := y > 0 and inside[(y - 1) * w + x] == 1
			if not here:
				if up:
					c.set_pixel(x, y, g[0])
				continue
			var dn := y + 1 < h and inside[(y + 1) * w + x] == 1
			var dn2 := y + 2 < h and inside[(y + 2) * w + x] == 1
			var lf := x > 0 and inside[y * w + x - 1] == 1
			var lit := (x - cx) / rx + (y - cy) / ry * 1.3
			var col: Color = sn[3]
			if not up:
				col = sn[4]
			elif not dn:
				col = sn[1]
			elif not dn2:
				col = sn[2]
			elif not lf and lit < 0.3:
				col = sn[4]
			elif lit < -0.55 or (lit < -0.2 and (x + y) % 2 == 0):
				col = sn[4]
			elif lit > 0.75 or (lit > 0.45 and (x + y) % 2 == 0):
				col = sn[2]
			c.set_pixel(x, y, col)
	# grass tips through the thin melting margin
	for i in w / 6:
		var tx := 2 + Px.hash3(i, 1, sd) % (w - 4)
		var ty := 2 + Px.hash3(i, 2, sd) % (h - 5)
		var k: float = mv[ty * w + tx]
		if inside[ty * w + tx] == 1 and inside[(ty + 1) * w + tx] == 1 and k < 0.35:
			c.set_pixel(tx, ty, g[3])
			c.set_pixel(tx, ty + 1, g[2])
	return {"img": c, "origin": Vector2i(w / 2, 0)}

## The sample's two-pass shrub: a flat dark back rim per lobe, then lit lobes painted over it.
static func _hl_shrub(c: Image, cx: float, gy: float, parts: Array, ramp: Array, sd: int, lobe: float,
		speck: float) -> void:
	for i in parts.size():
		var p: Array = parts[i]
		var pr: float = p[2]
		Plants._clump(c, cx + p[0], gy + p[1], pr + 1.0, pr * 0.8 + 1.0, ramp, 0.0, sd + i, ramp[1], false, lobe)
	for i in parts.size():
		var p: Array = parts[i]
		var pr: float = p[2]
		Plants._clump(c, cx + p[0], gy + p[1], pr, pr * 0.8, ramp, p[3], sd + i, CLEAR, true, lobe, speck)

const HL_HEATHER_PARTS := [
	[[-6.0, -5.0, 5.0, 0.3], [5.0, -5.0, 5.0, 0.1], [0.0, -8.0, 5.5, 0.5], [-9.0, -2.0, 4.0, -0.3],
		[9.0, -2.0, 4.0, -0.4], [0.0, -3.0, 6.0, -0.2]],
	[[-3.0, -4.0, 4.5, 0.3], [3.0, -5.0, 4.5, 0.4], [0.0, -2.0, 5.0, -0.2]],
	[[-10.0, -3.0, 4.0, 0.1], [-4.0, -5.0, 5.0, 0.4], [3.0, -5.0, 5.0, 0.3], [9.0, -3.0, 4.5, -0.2],
		[-1.0, -2.0, 6.0, -0.3], [13.0, -1.0, 3.5, -0.4]],
]

## Heather clump: a low olive mound, its lit upper half carrying purple bloom spikes (2 px tall), each
## spike taking the bloom tone of the heather tone under it so the light stays one form.
static func _hl_heather(v: int, sd: int) -> Dictionary:
	var c := Px.img(40, 30)
	var cx := 20.0
	var gy := 24
	_hl_shrub(c, cx, gy, HL_HEATHER_PARTS[v], HIGH_HEATHER, sd, 3.0, 0.04)
	var tone := {}
	for i in HIGH_HEATHER.size():
		var hc: Color = HIGH_HEATHER[i]
		tone[(hc.r8 << 16) | (hc.g8 << 8) | hc.b8] = HIGH_BLOOM[i]
	var pct: int = [45, 55, 38][v]
	var src := c.duplicate() as Image
	for y in range(0, gy - 7):
		for x in c.get_width():
			var pc := src.get_pixel(x, y)
			if pc.a < 0.5:
				continue
			var k := (pc.r8 << 16) | (pc.g8 << 8) | pc.b8
			if tone.has(k) and Px.hash3(x, y >> 1, sd + 9) % 100 < pct:
				c.set_pixel(x, y, tone[k])
	var t := Plants._finish(c, Vector2i(int(cx), gy), 0)
	var rx: float = [12.0, 7.5, 15.0][v]
	t["sh"] = [rx, rx * 0.32, 2.0, 0.0]
	return t

const HL_JUNIPER_PARTS := [
	[[-12.0, -3.0, 5.0, 0.2], [-5.0, -6.0, 6.0, 0.4], [4.0, -6.0, 6.0, 0.3], [12.0, -3.0, 5.0, -0.1],
		[0.0, -3.0, 7.0, -0.3], [-17.0, -1.0, 3.5, -0.2], [17.0, -1.0, 3.5, -0.4]],
	[[-5.0, -8.0, 5.5, 0.4], [4.0, -9.0, 5.5, 0.3], [0.0, -13.0, 5.0, 0.6], [-7.0, -3.0, 5.0, -0.2],
		[7.0, -3.0, 5.0, -0.3], [0.0, -4.0, 7.0, -0.2]],
]

## Juniper: low, dense, blue-green needle mat (fine lobes, needle specks) with dusky blue berries (2x2,
## lit top-left); variant 1 is a rounder bush with a snow dusting.
static func _hl_juniper(v: int, sd: int) -> Dictionary:
	var c := Px.img(50, 30)
	var cx := 25.0
	var gy := 24
	_hl_shrub(c, cx, gy, HL_JUNIPER_PARTS[v], HIGH_JUNIPER, sd, 2.6, 0.07)
	if v == 1:
		_hl_dust(c, sd, gy - 9, cx + 3.0, 4)
	var berries: Array = [[-13, -5], [-7, -9], [-2, -7], [5, -9], [9, -5], [14, -3], [-17, -2], [1, -3]] if v == 0 \
		else [[-5, -11], [2, -14], [5, -9], [-2, -7], [-7, -5], [7, -4], [0, -3]]
	for e in berries:
		var bx: int = int(cx) + e[0]
		var by: int = gy + e[1]
		if c.get_pixel(bx, by).a < 0.5 or c.get_pixel(bx + 1, by + 1).a < 0.5:
			continue
		Px.put(c, bx, by, HIGH_BERRY[3]); Px.put(c, bx + 1, by, HIGH_BERRY[2])
		Px.put(c, bx, by + 1, HIGH_BERRY[1]); Px.put(c, bx + 1, by + 1, HIGH_BERRY[0])
	var t := Plants._finish(c, Vector2i(int(cx), gy), 0)
	t["sh"] = [20.0 if v == 0 else 11.0, 4.5 if v == 0 else 3.5, 2.0, 0.0]
	return t

## Krummholz specs: [trunk height, lean east, twist, crown tiers [[dx from the trunk, height, rx, ry, bias]]
## (low -> high), skirt lobes [[dx, height, rx, ry]], windward dead stubs [[height, length]], shadow].
## Every tier reaches ~3.5 px west of the trunk so the crown hides it (no bare pole), and the lowest tier
## sits high enough that a short, thick stretch of trunk shows between the skirt and the crown.
const HL_KRUMM := [
	[24.0, 3.0, 1.2, [[7.0, 15.0, 9.5, 4.2, 0.0], [6.0, 19.0, 8.5, 3.9, 0.2], [4.5, 22.5, 6.5, 3.5, 0.4],
		[2.2, 25.5, 4.2, 2.8, 0.6]],
		[[-5.0, 1.8, 5.0, 2.8], [4.0, 1.8, 7.0, 2.8], [11.0, 2.0, 6.0, 3.0], [17.0, 1.2, 3.5, 2.0]],
		[[8.0, 4.0]], [15.0, 4.5, 6.0, 1.0]],
	[16.0, 2.0, 0.8, [[5.0, 10.0, 7.5, 3.6, 0.0], [2.5, 13.5, 5.0, 3.0, 0.4]],
		[[-6.0, 1.6, 4.5, 2.6], [1.0, 2.4, 6.5, 3.4], [9.0, 2.6, 7.0, 3.4], [17.0, 1.8, 5.0, 2.6],
			[22.5, 1.0, 2.8, 1.8]],
		[[6.0, 3.0]], [15.0, 4.0, 7.0, 1.0]],
	[32.0, 4.0, 1.8, [[7.0, 15.0, 9.5, 4.2, -0.1], [6.5, 19.5, 9.0, 4.0, 0.1], [5.0, 24.0, 7.5, 3.8, 0.3],
		[3.5, 28.0, 6.0, 3.4, 0.5], [1.5, 31.5, 4.0, 2.6, 0.7]],
		[[-6.0, 1.8, 5.0, 2.8], [3.0, 1.8, 6.5, 2.8], [10.0, 1.8, 6.0, 2.8]],
		[[8.0, 4.0], [14.0, 5.0]], [16.0, 4.5, 7.0, 1.0]],
]

## Krummholz: a stunted, wind-flagged conifer (wind from the west). A short thick trunk with a twisted
## grain (bleached on its windward face, a dead stub or two), a dense dark crown of needle tiers swept
## east (each tier shading the one below, needle tips combed out downwind), a low skirt of branches
## hugging the ground, and a snow cap on the windward top.
static func _hl_krummholz(v: int, sd: int) -> Dictionary:
	var c := Px.img(64, 60)
	var sp: Array = HL_KRUMM[v]
	var ht: float = sp[0]
	var lean: float = sp[1]
	var twist: float = sp[2]
	var cx := 24.0
	var gy := 52
	var tx := func(h: float) -> float:
		var u := clampf(h / ht, 0.0, 1.0)
		return cx + lean * pow(u, 1.4) + twist * sin(u * PI * 1.6)
	# trunk: thick, tapering, flared at the root; spiral grain grooves
	for y in range(gy - int(ht) + 1, gy + 1):
		var h := float(gy - y)
		var hw := lerpf(2.7, 1.4, h / ht) + (1.0 if h < 1.5 else 0.0)
		var xc: float = tx.call(h)
		var x0 := floori(xc - hw)
		var x1 := ceili(xc + hw)
		for x in range(x0, x1):
			var col: Color = P.BARK[1]
			if x == x0:
				col = P.BARK[3] if Px.hash3(y, 1, sd) % 3 != 0 else P.BARK[2]
			elif x == x1 - 1:
				col = P.BARK[0]
			elif posmod(x - roundi(xc) + roundi(h * 0.7), 4) == 0:
				col = P.BARK[0]
			elif x == x0 + 1:
				col = P.BARK[2]
			c.set_pixel(x, y, col)
	for st in sp[5]:
		var sx := floori(tx.call(st[0]) - 2.0)
		var sy := gy - int(st[0])
		for i in int(st[1]):
			Px.put(c, sx - i, sy - (i + 1) / 2, P.BARK[3] if i < 2 else P.BARK[2])
	# crown tiers on their own layer, low -> high, each upper tier shading the one below it. The body
	# sits +0.6 tone up and the cast shade is tone 2, so a stand reads dark green at 1x, not near-black
	# (tone 1 stays the tier seam only).
	var f := Px.img(64, 60)
	var tiers: Array = sp[3]
	for i in tiers.size():
		var ti: Array = tiers[i]
		var x: float = tx.call(ti[1]) + ti[0]
		var y: float = gy - ti[1]
		if i > 0:
			Plants._clump(f, x + 1.0, y + 2.0, ti[2], ti[3], HIGH_KRUMM, 0.0, sd + i, HIGH_KRUMM[2], true, 2.6)
		Plants._clump(f, x, y, ti[2] + 1.0, ti[3] + 1.0, HIGH_KRUMM, 0.0, sd + i, HIGH_KRUMM[1], false, 2.6)
		Plants._clump(f, x, y, ti[2], ti[3], HIGH_KRUMM, ti[4] + 0.6, sd + i, CLEAR, true, 2.6, 0.06)
	# needle tips combed out downwind on the lee edge
	var fu := f.get_used_rect()
	for y in range(fu.position.y + 1, fu.end.y - 1):
		var hh := Px.hash3(y, 5, sd)
		if y % 2 != 0 or hh % 3 == 0:
			continue
		var xe := fu.end.x - 1
		while xe > fu.position.x and f.get_pixel(xe, y).a < 0.5:
			xe -= 1
		var n := 1 + (hh >> 3) % 3
		for i in n:
			Px.put(f, xe + 1 + i, y, HIGH_KRUMM[1] if i < n - 1 else HIGH_KRUMM[0])
	# the crown shades the trunk just under it
	fu = f.get_used_rect()
	for y in range(maxi(fu.position.y, 2), mini(fu.end.y + 2, 60)):
		for x in range(maxi(fu.position.x, 1), fu.end.x):
			if f.get_pixel(x, y).a < 0.5 and c.get_pixel(x, y).a > 0.5 \
					and (f.get_pixel(x, y - 1).a > 0.5 or f.get_pixel(x - 1, y - 2).a > 0.5):
				c.set_pixel(x, y, P.BARK[0])
	# skirt: low branches hugging the ground, spreading mostly downwind
	var sk := Px.img(64, 60)
	var skirt: Array = sp[4]
	for i in skirt.size():
		var p: Array = skirt[i]
		Plants._clump(sk, cx + p[0], gy - p[1], p[2] + 1.0, p[3] + 1.0, HIGH_KRUMM, 0.0, sd + 30 + i,
			HIGH_KRUMM[1], false, 2.6)
	for i in skirt.size():
		var p: Array = skirt[i]
		Plants._clump(sk, cx + p[0], gy - p[1], p[2], p[3], HIGH_KRUMM, 0.0, sd + 30 + i, CLEAR, true, 2.6, 0.06)
	# a small drift against the windward foot
	Px.ellipse(c, cx + float(skirt[0][0]) - 2.0, gy + 0.4, 3.5, 1.4, HIGH_SNOW[2])
	for y in 60:
		for x in 64:
			var fc := f.get_pixel(x, y)
			if fc.a > 0.5:
				c.set_pixel(x, y, fc)
			elif sk.get_pixel(x, y).a > 0.5:
				c.set_pixel(x, y, sk.get_pixel(x, y))
	# snow cap: the exposed tops of the windward half of the crown, and of the skirt west of the trunk
	var widest := 0.0
	for tr in tiers:
		widest = maxf(widest, float(tr[0]) + float(tr[2]))
	var split: float = tx.call(ht) + widest * 0.5
	for x in 64:
		for y in range(1, 59):
			var on_f := f.get_pixel(x, y).a > 0.5
			var on_s := sk.get_pixel(x, y).a > 0.5 and not on_f
			if not (on_f or on_s) or c.get_pixel(x, y - 1).a > 0.5:
				continue
			if (on_f and x >= split) or (on_s and x >= cx - 1.0):
				continue
			var hh := Px.hash3(x, y, sd + 7)
			if hh % 5 == 0:
				continue
			var lim := split - 3.0 if on_f else cx - 5.0
			c.set_pixel(x, y, HIGH_SNOW[4] if x < lim else HIGH_SNOW[3])
			if hh % 2 == 0 and c.get_pixel(x, y + 1).a > 0.5:
				c.set_pixel(x, y + 1, HIGH_SNOW[2])
	var t := Plants._finish(c, Vector2i(int(cx), gy), 1)
	t["sh"] = sp[6]
	return t

## Alpine flowers: a low cushion with blooms. 0 gentian (blue trumpets), 1 moss campion (pink stars),
## 2 saxifrage (yellow stars on a blue-green rosette mat).
static func _hl_flowers(v: int, sd: int) -> Dictionary:
	var c := Px.img(28, 20)
	var cx := 14.0
	var gy := 15
	var ramp: Array = HIGH_JUNIPER if v == 2 else HIGH_KRUMM
	var parts: Array = [[[-3.0, -3.0, 3.5, 0.3], [3.0, -2.0, 3.5, 0.0]], [[0.0, -3.0, 5.0, 0.3], [-5.0, -1.5, 3.0, 0.0]],
		[[-4.0, -2.0, 3.0, 0.2], [2.0, -3.0, 3.5, 0.4], [6.0, -1.5, 2.5, 0.0]]][v]
	_hl_shrub(c, cx, gy, parts, ramp, sd, 2.4, 0.05)
	match v:
		0:
			for e in [[-6, -9], [-2, -10], [2, -9], [5, -7], [-1, -6]]:
				var bx: int = int(cx) + e[0]
				var by: int = gy + e[1]
				Px.put(c, bx, by + 2, ramp[2]); Px.put(c, bx, by + 3, ramp[1])
				Px.put(c, bx - 1, by, HIGH_GENTIAN[2]); Px.put(c, bx, by, HIGH_GENTIAN[2]); Px.put(c, bx + 1, by, HIGH_GENTIAN[1])
				Px.put(c, bx, by + 1, HIGH_GENTIAN[1]); Px.put(c, bx + 1, by + 1, HIGH_GENTIAN[0])
		1:
			for e in [[-6, -4], [-3, -7], [1, -8], [4, -6], [-1, -4], [3, -3], [-4, -2]]:
				var bx: int = int(cx) + e[0]
				var by: int = gy + e[1]
				if c.get_pixel(bx, by).a < 0.5:
					continue
				Px.put(c, bx, by, HIGH_BLOOM[4]); Px.put(c, bx + 1, by, HIGH_BLOOM[3]); Px.put(c, bx, by + 1, HIGH_BLOOM[2])
		_:
			for e in [[-5, -6], [-1, -4], [2, -7], [6, -4], [-3, -2], [8, -2]]:
				var bx: int = int(cx) + e[0]
				var by: int = gy + e[1]
				Px.put(c, bx, by - 1, HIGH_SAXI[2]); Px.put(c, bx - 1, by, HIGH_SAXI[2]); Px.put(c, bx, by, HIGH_SAXI[1])
				Px.put(c, bx + 1, by, HIGH_SAXI[1]); Px.put(c, bx, by + 1, HIGH_SAXI[0])
	var t := Plants._finish(c, Vector2i(int(cx), gy), 0)
	t["sh"] = [8.0, 2.5, 1.0, 0.0]
	return t

# --- Highlands fauna -------------------------------------------------------------------------------

const HL_GOAT_CELL := Vector2i(44, 34)
const HL_GOAT_ORIGIN := Vector2i(20, 31)

static func _build_hl_goat(s) -> void:
	var g := "bio/highlands/goat/"
	var walk: Array = []
	var idle: Array = []
	for f in 6:
		walk.append(_hl_goat(f, true))
		idle.append(_hl_goat(f, false))
	s.add_anim(g + "walk", walk, 10.0, true, HL_GOAT_ORIGIN)
	s.add_anim(g + "idle", idle, 5.0, true, HL_GOAT_ORIGIN)
	var sh := Plants._shadow_sprite(11.5, 3.0, 1.0, 0.0)
	s.add(g + "walk.shadow", sh["img"], sh["origin"])
	s.add(g + "idle.shadow", sh["img"], sh["origin"])

## Hanging fur strands: sparse 2 px dashes one tone lighter (above ymid) or darker (below) over each coat
## tone, so a coat reads shaggy without turning to noise.
static func _hl_strands(im: Image, ramp: Array, sd: int, ymid: float, every: int) -> void:
	var idx := {}
	for i in ramp.size():
		var rc: Color = ramp[i]
		idx[rc.to_rgba32()] = i
	var src := im.duplicate() as Image
	for y in range(1, im.get_height() - 2):
		for x in im.get_width():
			var pc := src.get_pixel(x, y)
			if pc.a < 0.5 or src.get_pixel(x, y - 1).a < 0.5 or Px.hash3(x, y, sd) % every != 0:
				continue
			var key := pc.to_rgba32()
			if not idx.has(key):
				continue
			var k: int = idx[key]
			var k2 := clampi(k + (1 if y < ymid else -1), 0, ramp.size() - 1)
			im.set_pixel(x, y, ramp[k2])
			if src.get_pixel(x, y + 1).to_rgba32() == key and src.get_pixel(x, y + 2).a > 0.5:
				im.set_pixel(x, y + 1, ramp[k2])

## Goat leg: coat-toned above the knee / hock, dark below (ibex socks), a dark cloven hoof.
static func _hl_hoof_leg(L: Image, x: int, top: int, bot: int, c: Array, far: bool, hind: bool) -> void:
	var d := 0 if far else 1
	var kn := top + ((bot - top) >> 1)
	if hind:
		Px.rect(L, x + 1, top, 2, kn - top, c[d + 1])
		Px.rect(L, x + 1, top, 1, kn - top, c[d + 2])
	else:
		Px.rect(L, x, top, 2, kn - top, c[d + 1])
		Px.rect(L, x, top, 1, kn - top, c[d + 2])
	Px.rect(L, x, kn, 2, bot - kn, c[d])
	Px.rect(L, x, kn, 1, bot - kn, c[d + 1])
	Px.rect(L, x, bot, 2, 1, HIGH_HORN[0])
	Px.put(L, x + 2, bot, HIGH_HORN[0] if far else HIGH_HORN[1])

## One ridged scimitar horn: an arc about ctr (radius r) from the brow sweeping up and back; ridges on
## the lit outer edge, a dark inner edge and tip. dk = 1 for the far horn (one tone darker).
static func _hl_horn(L: Image, ctr: Vector2, r: float, hr: Array, dk: int) -> void:
	var n := 30
	for i in n + 1:
		var t := i / float(n)
		var a := deg_to_rad(lerpf(40.0, 166.0, t))
		var p := ctr + Vector2(cos(a), -sin(a)) * r
		var th := lerpf(1.6, 0.8, t)
		Px.ellipse(L, p.x, p.y, th, th, hr[2 - dk])
	var u := L.get_used_rect()
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			if L.get_pixel(x, y).a < 0.5:
				continue
			var d := Vector2(x + 0.5, y + 0.5) - ctr
			var ang := rad_to_deg(atan2(-d.y, d.x))
			var off := d.length() - r
			var col: Color = hr[2 - dk]
			if off > 0.35:
				col = hr[3 - dk] if int(ang / 11.0) % 2 == 0 else hr[2 - dk]
			elif off < -0.6:
				col = hr[1 - dk]
			if ang > 148.0:
				col = hr[1 - dk]
			L.set_pixel(x, y, col)

## Goat facing right (44x34, origin (20, 31)): a shaggy taupe ibex with a dark dorsal stripe and a ragged
## winter hem, dark socks, pale muzzle / throat bib / beard, and ridged scimitar horns swept back over
## the neck. walk: 6 frames (GAIT_*); idle: head dips to chew, ear flick, tail flick, blink.
static func _hl_goat(f: int, walk: bool) -> Image:
	var c: Array = HIGH_GOAT
	var pl: Array = HIGH_GOAT_PALE
	var hr: Array = HIGH_HORN
	var W := HL_GOAT_CELL.x
	var H := HL_GOAT_CELL.y
	var by: int = GAIT_BOB[f] if walk else 0
	# idle (5 fps): breathes in over f1-f3, lifts its head and flicks an ear at f2-f3, flicks the tail,
	# chews at f4 (jaw drops, beard wags), blinks at f5
	var hb: int = GAIT_HBOB[f] if walk else [0, 0, -1, -1, 0, 0][f]
	var br: float = 0.0 if walk else [0.0, 1.0, 1.0, 1.0, 0.0, 0.0][f]
	var im := Px.img(W, H)
	# short upturned tail (idle flicks it up)
	var tl := Px.img(W, H)
	var tf: int = 0 if walk else [0, 1, 2, 1, 0, 0][f]
	Px.ellipse(tl, 8.5, 12.0 + by - tf, 2.0, 1.5, c[1])
	Px.put(tl, 7, 11 + by - tf, c[2])
	Px.put(tl, 9, 13 + by - tf, c[0])
	# legs: far pair darker; gait pairs a = far hind + near fore, b = near hind + far fore
	var far := Px.img(W, H)
	var near := Px.img(W, H)
	var lx := [12, 26, 14, 28]
	for i in 4:
		var pa := i == 0 or i == 3
		var dx := 0
		var lift := 0
		if walk:
			dx = GAIT_ADX[f] if pa else GAIT_BDX[f]
			lift = GAIT_ALIFT[f] if pa else GAIT_BLIFT[f]
		_hl_hoof_leg(far if i < 2 else near, lx[i] + dx, 19 + by, 31 - lift, c, i < 2, i % 2 == 0)
	# body: haunch, barrel, deep chest as one form; dark dorsal stripe; ragged winter hem (V locks)
	var b := Px.img(W, H)
	Px.ellipse(b, 13.0, 16.5 + by, 5.2, 5.0, c[2])
	Px.ellipse(b, 20.0, 17.0 + by - br * 0.5, 8.5, 4.6 + br * 0.5, c[2])
	Px.ellipse(b, 27.0, 16.0 + by - br * 0.5, 5.0, 5.6 + br * 0.5, c[2])
	Chars._shade_blob(b, 20.0, 12.5 + by, 13.5, 8.0, c, 1, 3, 0.4)
	_hl_strands(b, c, 31, 16.0 + by, 6)
	var src := b.duplicate() as Image
	var ur := src.get_used_rect()
	for x in range(ur.position.x, ur.end.x):
		var top := -1
		for y in range(ur.position.y, ur.end.y):
			if src.get_pixel(x, y).a > 0.5:
				top = y
				break
		if top < 0:
			continue
		var bot := top
		while bot + 1 < H and src.get_pixel(x, bot + 1).a > 0.5:
			bot += 1
		if x >= 11 and x <= 28:
			b.set_pixel(x, top, c[1])
		if x >= 10 and x <= 30:
			var n: int = 1 + Px.hash3(x >> 1, 5, 17) % 3 - (x & 1)
			for k in n:
				b.set_pixel(x, bot + 1 + k, c[0] if k == n - 1 else c[1])
	# head and neck, held high; muzzle angled down
	var h := Px.img(W, H)
	var hy := 8.0 + by + hb
	var iy := roundi(hy)
	var chew: int = 1 if (not walk and f == 4) else 0
	Px.poly(h, PackedVector2Array([Vector2(24.5, 16.0 + by), Vector2(28.0, hy + 1.0), Vector2(32.0, hy - 1.5),
		Vector2(35.0, hy + 2.5), Vector2(31.5, 19.0 + by)]), c[2])
	Px.ellipse(h, 33.8, hy, 3.0, 2.7, c[2])
	Px.ellipse(h, 37.0, hy + 2.0 + chew * 0.6, 2.5, 1.7 + chew * 0.6, c[2])
	Chars._shade_blob(h, 33.0, hy - 1.5, 7.0, 6.0, c, 1, 3, 0.45)
	var hs := h.duplicate() as Image
	for y in range(iy, mini(iy + 13, H)):
		for x in range(26, 41):
			if hs.get_pixel(x, y).a < 0.5:
				continue
			if x >= 38:
				h.set_pixel(x, y, c[3] if y < iy + 3 else c[2])           # pale muzzle
			elif y >= iy + 4 and hs.get_pixel(x + 1, y).a < 0.5:
				h.set_pixel(x, y, pl[1])                                   # throat bib
				if hs.get_pixel(x - 1, y).a > 0.5:
					h.set_pixel(x - 1, y, pl[0])
	# ear swept back (idle frames 2-3 flick it up)
	var fl: int = 0 if walk else [0, 0, 3, 1, 0, 0][f]
	Px.poly(h, PackedVector2Array([Vector2(31.5, hy - 0.5), Vector2(27.5 + fl * 0.6, hy + 0.5 - fl),
		Vector2(31.0, hy + 2.0)]), c[1])
	Px.put(h, 29 + roundi(fl * 0.4), iy - fl + (1 if fl > 1 else 0), c[3])
	# eye (amber, blinks on idle frame 5), nostril, mouth (chews on idle frames 1 and 3), beard
	var blink := not walk and f == 5
	Px.put(h, 34, iy - 1, c[1] if blink else hr[3])
	Px.put(h, 35, iy - 1, c[1] if blink else P.INK)
	Px.put(h, 39, iy + 1, P.INK)
	Px.rect(h, 37, iy + 3, 2, 1, P.INK_SOFT)
	if chew > 0:
		Px.put(h, 38, iy + 4, P.INK_SOFT)
	var sway: int = (1 if walk and f % 3 == 1 else 0) + (0 if walk else [0, 0, 0, 0, 1, -1][f])
	for i in 3:
		var ln: int = [3, 5, 3][i]
		for k in ln:
			var col: Color = [pl[2], pl[1], pl[0]][i]
			if k == ln - 1:
				col = pl[0] if i < 2 else c[1]
			Px.put(h, 35 + i + (sway if k >= 2 else 0), iy + 3 + k + (chew if k >= 1 else 0), col)
	# horns: far horn behind the head, near horn over it
	var hf := Px.img(W, H)
	var hn := Px.img(W, H)
	_hl_horn(hf, Vector2(30.8, hy + 1.6), 6.3, hr, 1)
	_hl_horn(hn, Vector2(29.6, hy + 2.4), 7.0, hr, 0)
	Chars._layer_on(im, tl, c[0])
	Chars._layer_on(im, far, c[0])
	Chars._layer_on(im, b, c[0])
	Chars._layer_on(im, near, c[0])
	Chars._layer_on(im, hf, c[0])
	Chars._layer_on(im, h, c[0])
	Chars._layer_on(im, hn, c[0])
	Chars._ink(im)
	return im

const HL_LEO_CELL := Vector2i(64, 30)
const HL_LEO_ORIGIN := Vector2i(34, 27)

static func _build_hl_leopard(s) -> void:
	var g := "bio/highlands/snow_leopard/"
	var walk: Array = []
	var idle: Array = []
	for f in 6:
		walk.append(_hl_leopard(f, true))
		idle.append(_hl_leopard(f, false))
	s.add_anim(g + "walk", walk, 10.0, true, HL_LEO_ORIGIN)
	s.add_anim(g + "idle", idle, 5.0, true, HL_LEO_ORIGIN)
	var sh := Plants._shadow_sprite(14.0, 2.8, 1.0, 0.0)
	s.add(g + "walk.shadow", sh["img"], sh["origin"])
	s.add(g + "idle.shadow", sh["img"], sh["origin"])

## Snow-leopard markings, laid by hand so they read at 1x: open dark rosettes ([x, y, size]: 4 = a 4x4
## ring around a 2x2 open centre with one gap, 3 = a ring around one pixel) on the haunch and flank, and a
## solid spot on the rump. Laid in the coat between the back line, the pale belly and the seams the near
## legs and neck draw at every gait offset; only painted where the pixel and its 4 neighbours are coat.
const HL_LEO_ROSETTES := [[22, 13, 4], [27, 15, 3], [31, 16, 4]]
const HL_LEO_DOTS := [[20, 17]]
const HL_RING4 := [Vector2i(1, 0), Vector2i(2, 0), Vector2i(0, 1), Vector2i(3, 1), Vector2i(0, 2), Vector2i(3, 2),
	Vector2i(1, 3), Vector2i(2, 3)]
const HL_RING3 := [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(2, 1), Vector2i(1, 2), Vector2i(2, 2)]

static func _hl_leo_marks(b: Image, c: Array, by: int) -> void:
	var src := b.duplicate() as Image
	var pts: Array = []
	for r in HL_LEO_ROSETTES:
		var ring: Array = HL_RING4 if r[2] == 4 else HL_RING3
		var gap: int = Px.hash3(r[0], r[1], 41) % 8 if r[2] == 4 else -1
		for j in ring.size():
			if j != gap:
				pts.append(Vector2i(r[0], r[1] + by) + (ring[j] as Vector2i))
	for d in HL_LEO_DOTS:
		pts.append(Vector2i(d[0], d[1] + by))
	for q in pts:
		var ok := true
		for e in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var n: Vector2i = q + e
			if not Px.inside(src, n.x, n.y) or src.get_pixel(n.x, n.y).a < 0.5:
				ok = false
		if ok:
			b.set_pixel(q.x, q.y, c[0])

## Snow-leopard leg: thick, a hock kink on the hind legs, a broad pale paw, one spot.
static func _hl_paw_leg(L: Image, x: int, top: int, bot: int, c: Array, far: bool, hind: bool) -> void:
	var d := 1 if far else 2
	if hind:
		var hk := top + ((bot - top) >> 1)
		Px.rect(L, x + 1, top, 3, hk - top, c[d])
		Px.rect(L, x + 1, top, 1, hk - top, c[d + 1])
		Px.rect(L, x, hk, 3, bot - hk, c[d])
		Px.rect(L, x, hk, 1, bot - hk, c[d + 1])
	else:
		Px.rect(L, x, top, 3, bot - top, c[d])
		Px.rect(L, x, top, 1, bot - top, c[d + 1])
	Px.rect(L, x, bot, 4, 1, c[d] if far else c[d + 1])
	Px.put(L, x + 3, bot, c[d - 1])
	Px.put(L, x + 1, top + 2, c[d - 1])

## Snow leopard facing right (64x30, origin (34, 27)): smoky grey, low-slung, rolling shoulder blades
## above a level, lowered head (the stalk), a long thick tail trailing low and curling up at its dark tip,
## rosettes on body and tail, pale belly and muzzle, pale green eyes. walk: 6 frames (GAIT_*), the head
## counter-bobs so it stays level; idle: tail-tip twitch, ear flick, blink.
static func _hl_leopard(f: int, walk: bool) -> Image:
	var c: Array = HIGH_LEO
	var W := HL_LEO_CELL.x
	var H := HL_LEO_CELL.y
	var by: int = GAIT_BOB[f] if walk else 0
	var im := Px.img(W, H)
	# tail: a cubic path, tube-shaded per pixel, rosette bands, dark tip
	var tl := Px.img(W, H)
	var tw: float = ([0.0, 0.5, 1.0, 1.0, 0.5, 0.0] if walk else [0.0, 0.0, 1.0, 2.0, 1.0, 0.0])[f]
	var p0 := Vector2(20.0, 15.0 + by)
	var p1 := Vector2(12.0, 23.5 + by)
	var p2 := Vector2(4.5, 24.0)
	var p3 := Vector2(2.5 + tw * 0.5, 19.5 - tw)
	var pts: Array = []
	for i in 25:
		var t := i / 24.0
		var q: Vector2 = p0 * pow(1.0 - t, 3) + p1 * (3.0 * pow(1.0 - t, 2) * t) + p2 * (3.0 * (1.0 - t) * t * t) \
			+ p3 * pow(t, 3)
		pts.append(q)
		Px.ellipse(tl, q.x, q.y, 2.4 + 0.5 * t, 2.2 + 0.4 * t, c[2])
	var tsrc := tl.duplicate() as Image
	var tu := tsrc.get_used_rect()
	for y in range(tu.position.y, tu.end.y):
		for x in range(tu.position.x, tu.end.x):
			if tsrc.get_pixel(x, y).a < 0.5:
				continue
			var pp := Vector2(x + 0.5, y + 0.5)
			var bi := 0
			var bd := 1e9
			for i in pts.size():
				var dd := pp.distance_squared_to(pts[i])
				if dd < bd:
					bd = dd
					bi = i
			var o: Vector2 = (pp - (pts[bi] as Vector2)) / (2.4 + 0.5 * bi / 24.0)
			var k := clampi(2 + roundi(-(o.x * 0.5 + o.y * 0.9) * 1.3), 1, 4)
			if bi >= 20:
				k = 0 if k <= 2 else 1
			elif bi in [5, 6, 10, 11, 15, 16]:
				k = 0 if k <= 3 else 1                            # dark tail rings
			tl.set_pixel(x, y, c[k])
	# legs: far pair darker; gait pairs a = far hind + near fore, b = near hind + far fore
	var far := Px.img(W, H)
	var near := Px.img(W, H)
	var lx := [22, 37, 24, 39]
	for i in 4:
		var pa := i == 0 or i == 3
		var dx := 0
		var lift := 0
		if walk:
			dx = GAIT_ADX[f] if pa else GAIT_BDX[f]
			lift = GAIT_ALIFT[f] if pa else GAIT_BLIFT[f]
		_hl_paw_leg(far if i < 2 else near, lx[i] + dx, 19 + by, 27 - lift, c, i < 2, i % 2 == 0)
	# body: long and low; the shoulder blades roll with the gait
	var b := Px.img(W, H)
	Px.ellipse(b, 24.5, 17.2 + by, 5.6, 4.8, c[2])
	Px.ellipse(b, 32.0, 18.4 + by, 9.0, 3.8, c[2])
	Px.ellipse(b, 39.5, 17.4 + by, 5.0, 4.8, c[2])
	var sl: int = [0, 0, -1, -1, 0, 0][f] if walk else 0
	var sx: float = GAIT_ADX[f] * 0.5 if walk else 0.0
	Px.ellipse(b, 38.5 + sx, 13.6 + by + sl, 3.2, 2.0, c[2])
	Chars._shade_blob(b, 32.0, 13.5 + by, 14.0, 7.5, c, 1, 3, 0.4)
	var src := b.duplicate() as Image
	var ur := src.get_used_rect()
	for x in range(ur.position.x, ur.end.x):
		var bot := -1
		for y in range(ur.end.y - 1, ur.position.y - 1, -1):
			if src.get_pixel(x, y).a > 0.5:
				bot = y
				break
		if bot >= 0 and x >= 21 and x <= 43:                       # pale belly
			b.set_pixel(x, bot - 1, c[4] if x > 25 else c[3])
			b.set_pixel(x, bot, c[3])
	_hl_leo_marks(b, c, by)
	# head and neck, held low and level
	var h := Px.img(W, H)
	var hy := 16.0 + (0 if walk else by)
	var iy := roundi(hy)
	Px.poly(h, PackedVector2Array([Vector2(37.0, 14.5 + by), Vector2(43.0, hy - 2.5), Vector2(46.0, hy + 2.5),
		Vector2(41.0, 21.0 + by)]), c[2])
	Px.ellipse(h, 46.6, hy, 3.4, 2.9, c[2])
	Px.ellipse(h, 49.8, hy + 1.2, 2.3, 1.8, c[2])
	Chars._shade_blob(h, 46.0, hy - 1.5, 7.0, 5.5, c, 1, 3, 0.45)
	var hs := h.duplicate() as Image
	for y in range(iy, mini(iy + 8, H)):
		for x in range(40, 54):
			if hs.get_pixel(x, y).a < 0.5:
				continue
			if x >= 49 or (y >= iy + 2 and hs.get_pixel(x, y + 1).a < 0.5):
				h.set_pixel(x, y, c[4] if y < iy + 2 else c[3])   # pale muzzle, chin, throat
	for e in [[44, -2], [46, -3], [43, 0], [45, 1], [41, -1]]:
		Px.put(h, e[0], iy + e[1], c[1])                        # head spots
	# ears: small and rounded (idle frame 4 flattens the near ear)
	var fl := 1 if (not walk and f == 4) else 0
	Px.ellipse(h, 48.4, hy - 3.0, 1.2, 1.1, c[1])
	Px.ellipse(h, 45.2, hy - 3.3 + fl, 1.5, 1.3, c[2])
	Px.put(h, 44, iy - 4 + fl, c[3])
	Px.put(h, 45, iy - 3 + fl, c[0])
	# eye (pale green, blinks on idle frame 5), nose, mouth
	var blink := not walk and f == 5
	Px.put(h, 48, iy - 1, c[1] if blink else HIGH_LEO_EYE[1])
	Px.put(h, 49, iy - 1, c[1] if blink else P.INK)
	Px.put(h, 48, iy, c[2] if blink else HIGH_LEO_EYE[0])
	Px.put(h, 51, iy, P.INK_SOFT)
	Px.rect(h, 49, iy + 2, 2, 1, P.INK_SOFT)
	Chars._layer_on(im, tl, c[0])
	Chars._layer_on(im, far, c[0])
	Chars._layer_on(im, b, c[0])
	Chars._layer_on(im, near, c[0])
	Chars._layer_on(im, h, c[0])
	Chars._ink(im)
	return im

## Wind: unlit stepped-alpha streaks and mist wisps (origin (0, 0)) for the panel's "over" layer.
## 0-1 gust streaks (a long line and a short echo line under it), 2-3 mist wisps trailing a streak.
static func _hl_wind(v: int, sd: int) -> Image:
	var tiers := [0.22, 0.4, 0.58]
	var w: int = [48, 30, 64, 40][v]
	var h: int = [6, 5, 14, 10][v]
	var c := Px.img(w, h)
	if v < 2:
		for x in w:
			var u := (x + 0.5) / w
			var k := 2 if (u > 0.3 and u < 0.75) else (1 if (u > 0.12 and u < 0.9) else 0)
			var y := roundi(1.0 + 1.5 * sin(u * PI) * (1.0 if v == 0 else 0.6))
			c.set_pixel(x, h - 1 - y, Color(HIGH_SNOW[4].r, HIGH_SNOW[4].g, HIGH_SNOW[4].b, tiers[k]))
			if k == 2:
				c.set_pixel(x, h - y, Color(HIGH_SNOW[3].r, HIGH_SNOW[3].g, HIGH_SNOW[3].b, tiers[0]))
			if u > 0.45 and u < 0.85:
				c.set_pixel(x, h - 1 - y + 2 if h - 1 - y + 2 < h else h - 1, Color(HIGH_SNOW[3].r, HIGH_SNOW[3].g, HIGH_SNOW[3].b, tiers[0]))
		return c
	for x in w:
		var u := (x + 0.5) / w * 2.0 - 1.0
		var env := clampf(1.0 - pow(absf(u), 3.0), 0.0, 1.0)
		var lump := Px.noise(x, 0, sd, 8.0) * 0.6 + Px.noise(x, 3, sd + 1, 4.0) * 0.4
		var th := env * (h - 4) * (0.35 + 0.6 * lump) * (1.0 - 0.5 * maxf(u, 0.0))
		var bot := h - 3
		var top := roundi(bot - th)
		for y in range(top, bot + 1):
			var depth := (y - top) / maxf(th, 1.0)
			var k := 0 if (depth < 0.3 or th < 3.0) else (1 if (depth < 0.65 or th < 6.0) else 2)
			c.set_pixel(x, y, Color(HIGH_SNOW[4].r, HIGH_SNOW[4].g, HIGH_SNOW[4].b, tiers[k]))
		if u > -0.2:
			c.set_pixel(x, h - 1, Color(HIGH_SNOW[4].r, HIGH_SNOW[4].g, HIGH_SNOW[4].b, tiers[1] if u < 0.6 else tiers[0]))
	return c

## The highlands panel (id "highlands"): a snow ridge with a cliff along the top, scree fans and granite
## outcrops under it (iron up top, coal low on the right), a cirque tarn with a scree shore, a peat bog
## below it, heather moor and alpine meadow, krummholz stands ("k": moor ground, dense stunted trees), late
## snow patches, a potato plot, goats on the ledges and the meadow, a snow leopard stalking them. Wind gusts
## and mist wisps blow through the "over" layer.
static func _highlands_panel() -> Dictionary:
	var hg := _highlands_grounds()
	var g := {
		".": hg[K_OPEN], "h": hg[K_FOREST], "k": hg[K_FOREST], "r": hg[K_ROCK], "s": hg[K_SHORE],
		"~": hg[K_WATER], "^": hg[K_HIGH], "n": hg[K_OPEN], "p": hg[K_SPARE],
		"F": ["farmland", 5.0, 2.0, 1.0, P.FARMLAND[0]],
	}
	var m := Hub.grid(".")
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var n := Px.noise(x, y, 7401, 4.0)
			var dip := 3.0 * clampf((11.0 - x) / 7.0, 0.0, 1.0) + 2.0 * clampf((x - 25.0) / 5.0, 0.0, 1.0)
			if y < 8 + int(n * 3.0) + int(dip):
				Hub.put(m, x, y, "^")
	for c in [[11.0, 20.5, 5.0, 3.5], [26.0, 19.0, 3.4, 2.4], [5.0, 28.5, 4.5, 3.0], [25.0, 30.5, 5.0, 3.0],
			[15.0, 33.5, 4.5, 2.0], [3.0, 18.0, 2.5, 2.0], [17.5, 26.0, 2.5, 1.4]]:
		Hub.blob(m, c[0], c[1], c[2], c[3], "h", 7402, 0.35, ".")
	for c in [[6.0, 14.6, 4.0, 1.6], [24.0, 22.6, 2.2, 1.4], [6.5, 22.0, 1.8, 1.3], [27.5, 28.0, 2.4, 1.5],
			[16.5, 30.0, 2.8, 1.6], [29.0, 16.0, 1.8, 1.4]]:
		Hub.blob(m, c[0], c[1], c[2], c[3], "k", 7403, 0.3, ".h")
	Hub.blob(m, 15.2, 11.2, 4.4, 1.8, "s", 7404, 0.35, ".hk")
	for c in [[14.2, 10.9, 2.2, 1.1], [10.2, 16.4, 1.3, 0.9], [20.0, 24.8, 1.9, 1.2], [3.0, 24.0, 1.8, 1.2],
			[28.0, 26.5, 1.6, 1.1]]:
		Hub.blob(m, c[0], c[1], c[2], c[3], "r", 7405, 0.25, ".hks")
	Hub.blob(m, 22.4, 13.6, 4.0, 2.9, "s", 7406, 0.2, ".hks")
	Hub.blob(m, 22.4, 13.7, 3.0, 2.1, "~", 7407, 0.2, "s")
	Hub.blob(m, 21.4, 20.0, 2.4, 1.5, "p", 7408, 0.3, ".h")
	Hub.blob(m, 4.5, 32.0, 2.2, 1.4, "p", 7409, 0.3, ".h")
	for c in [[4.0, 19.5, 1.6, 0.9], [28.5, 22.0, 1.5, 1.0], [17.5, 27.6, 1.4, 0.8]]:
		Hub.blob(m, c[0], c[1], c[2], c[3], "n", 7410, 0.3, ".")
	# hand-laid 2x view (the page shows cols ~13.1..18.9, rows ~14.7..22.1 under the plaque): a krummholz
	# stand on the moor top-left, the tarn's west arm top-right with a granite ledge below it, meadow in
	# the middle, the peat bog's edge bottom-right
	Hub.stamp(m, 12, 13, [
		"hhhh.s~~",
		"hhhh.s~~",
		"hkkks~~~",
		"hkkk.s~~",
		"hhk...s~",
		"hh...rrs",
		"h....rr.",
		"hh.....p",
		"hhh..ppp",
		"hhhhhhpp",
	])
	Hub.fill_rect(m, 9, 23, 12, 25, "F")
	var o: Array = []
	var w := "bio/highlands/"
	# krummholz stands: mixed variants, loose jitter, 0-2 per tile, never mirrored (the wind is from the
	# west); a few singletons out on the moor
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var ch: String = m[y][x]
			if Hub.VIEW_2X.has_point(Vector2i(x * Hub.TILE + 16, y * Hub.TILE + 16)):
				continue
			var hk := Px.hash3(x, y, 7411)
			var n := 0
			if ch == "k":
				n = 1 + int(hk % 4 == 0) - int(hk % 7 == 0)
			elif ch == "h" and hk % 19 == 0:
				n = 1
			for i in n:
				var hi := Px.hash3(x, y, 7420 + i)
				o.append([w + "krummholz%d" % [0, 2, 1, 0, 2, 1, 2][hi % 7], x * Hub.TILE + 16 + (hi >> 4) % 21 - 10,
					y * Hub.TILE + 26 + (hi >> 9) % 13 - 6 + i * 5, false, true])
	Hub.scatter(m, "h", [w + "heather0", w + "heather1", w + "heather2", w + "heather0", w + "heather1",
		w + "juniper0"], 0.6, 7412, o, true)
	Hub.scatter(m, ".", [w + "flowers0", w + "flowers1", w + "flowers2", w + "juniper0", w + "juniper1",
		w + "flowers0"], 0.14, 7413, o, true, Hub.VIEW_2X, 24)
	Hub.scatter(m, "s", [w + "boulder0", w + "boulder1", w + "boulder1"], 0.18, 7414, o, false)
	Hub.scatter(m, "r", [w + "boulder1"], 0.15, 7415, o, false)
	Hub.scatter(m, "p", [w + "heather1", w + "heather2"], 0.25, 7416, o, true)
	Hub.scatter(m, "^", [w + "boulder0", w + "boulder1"], 0.04, 7417, o, false)
	for t in [["krummholz0", 13.4, 16.8], ["krummholz2", 14.7, 16.4], ["krummholz1", 13.9, 18.1],
			["heather0", 13.3, 19.5], ["heather2", 13.6, 21.1], ["heather1", 14.5, 22.0], ["heather0", 15.7, 22.3],
			["heather1", 18.3, 21.5], ["heather2", 17.4, 22.2], ["juniper0", 16.1, 17.5], ["juniper1", 15.6, 20.5],
			["flowers0", 16.3, 19.1], ["flowers1", 15.5, 18.5], ["flowers2", 16.9, 20.3], ["flowers0", 14.9, 21.1]]:
		o.append(Hub.obj(w + t[0], t[1], t[2], int(t[1] * 10.0) % 2 == 0 and not t[0].begins_with("krumm"), true))
	# lingering snow patches on the meadow ("n" = meadow kept clear of scatter): 2-3 flat patch sprites each
	for t in [["snowpatch0", 4.4, 19.2], ["snowpatch2", 5.6, 20.0], ["snowpatch1", 3.4, 20.1],
			["snowpatch1", 28.6, 21.6], ["snowpatch0", 29.6, 22.2], ["snowpatch2", 27.7, 22.6],
			["snowpatch1", 18.0, 27.6], ["snowpatch2", 1.6, 13.1]]:
		o.append(Hub.obj(w + t[0], t[1], t[2]))
	o.append(Hub.obj(w + "boulder1", 16.6, 16.7, true))
	o.append(Hub.obj(w + "boulder0", 17.1, 19.7))
	# the goat stands on the ledge watching the leopard stalk in from the stand; a second goat grazes below
	o.append(Hub.obj(w + "goat/idle", 17.9, 18.6, true))
	o.append(Hub.obj(w + "snow_leopard/walk", 14.7, 19.9))
	o.append(Hub.obj(w + "goat/walk", 16.9, 21.6))
	# 1x view: iron on the outcrop under the ridge, coal low on the right, the potato plot, more goats, the
	# leopard watching from a rock on the left
	for i in 4:
		o.append(Hub.obj(w + "iron/%d" % i, [13.2, 14.8, 13.6, 15.2][i], [10.9, 10.7, 12.0, 11.9][i]))
		o.append(Hub.obj(w + "coal/%d" % i, [19.0, 20.6, 19.4, 21.0][i], [24.4, 24.2, 25.5, 25.4][i]))
	for y in range(23, 26):
		for x in range(9, 13):
			var st := 0 if (x == 12 and y == 25) else 26 - y
			o.append([w + "potato/%d" % st, x * Hub.TILE + 16, y * Hub.TILE + 16, false, false])
	o.append(Hub.obj(w + "goat/idle", 17.2, 11.8, true))
	o.append(Hub.obj(w + "goat/walk", 21.0, 17.2))
	o.append(Hub.obj(w + "goat/idle", 24.6, 18.2, true))
	o.append(Hub.obj(w + "snow_leopard/idle", 10.4, 16.2))
	o.append(Hub.obj(w + "snow_leopard/walk", 6.0, 30.0, true))
	# wind over the 1x view: gusts and mist wisps (alpha already stepped in the sprites)
	var over: Array = []
	for i in 18:
		var h := Px.hash3(i, 3, 7420)
		over.append([w + "wind%d" % ((h >> 4) % 4), 260 + h % 480, 300 + (h >> 9) % 540, 1.0])
	return {"id": "highlands", "title": "Highlands", "tag": "start planet", "grounds": g, "water": "~",
		"shallow": HIGH_TARN[3], "foam": HIGH_TARN[5], "mountain": "^", "cliff": "highlands_cliff",
		"cliff_top": HIGH_SNOW[4], "cliff_cells": 4, "nomirror": ["highlands_cliff", "cliff", "farmland", "highlands_snow"],
		"map": Hub.rows(m), "objects": o, "over": over}

## Highlands colours (v0 = cold upland moor). Foliage: heather (olive stems + purple bloom), juniper
## (blue-green), krummholz (6 tones, Plants._tier's ramp length). Ground: alpine meadow grass, heather-moor
## soil, peat, granite. Water: a dark tarn (5 water tones + a sky glint). Snow and lichen are the sample's.
const HIGH_HEATHER := [Color("#1f2530"), Color("#323a38"), Color("#4b5540"), Color("#6c7450"), Color("#949460")]
const HIGH_BLOOM := [Color("#35213f"), Color("#5a2d63"), Color("#874785"), Color("#b46aa8"), Color("#dca0cc")]
const HIGH_JUNIPER := [Color("#15252e"), Color("#1f3d44"), Color("#2f5c5a"), Color("#4c8074"), Color("#82ab98")]
const HIGH_KRUMM := [Color("#121c26"), Color("#1a3034"), Color("#25463e"), Color("#36604a"), Color("#53805a"),
	Color("#86a46c")]
const HIGH_GRASS := [Color("#26323a"), Color("#3d5046"), Color("#5e7350"), Color("#87985e"), Color("#b6bb7e")]
const HIGH_MOOR := [Color("#251f2c"), Color("#3e3240"), Color("#5a4a4e"), Color("#7c6a5c"), Color("#a29074")]
const HIGH_PEAT := [Color("#16151e"), Color("#262229"), Color("#3a3232"), Color("#54483e")]
const HIGH_GRANITE := [Color("#2c2c3c"), Color("#484a5a"), Color("#6a6b78"), Color("#908f98"), Color("#bcb8b8")]
const HIGH_TARN := [Color("#101a2a"), Color("#182a40"), Color("#24405a"), Color("#386078"), Color("#6a96aa"),
	Color("#b4d2dc")]
## Highlands snow (fixed): the sample SNOW ramp pre-compensated for the world grade (warmth + day tint cut blue
## ~15%, so SNOW[4] f6f6f0 lands cream). These land cool white (dddfda) over blue-grey shades in the game.
const HIGH_SNOW := [Color("#50629c"), Color("#7890c8"), Color("#a0b6ea"), Color("#bed2fc"), Color("#d0e0fe")]
## Fixed (never recoloured): goat coat / pale beard + belly / horn, snow leopard coat + eye, juniper berries,
## alpine flowers (gentian blue, saxifrage yellow).
const HIGH_GOAT := [Color("#262430"), Color("#463e42"), Color("#6e6054"), Color("#998670"), Color("#c6b496")]
const HIGH_GOAT_PALE := [Color("#8c8478"), Color("#c8bfae"), Color("#ece4d2")]
const HIGH_HORN := [Color("#3a3030"), Color("#6a5a4c"), Color("#a08c70"), Color("#d0c0a0")]
const HIGH_LEO := [Color("#3a3a4a"), Color("#63646f"), Color("#9294a0"), Color("#c4c4c8"), Color("#ecebe6")]
const HIGH_LEO_EYE := [Color("#6f8a6a"), Color("#c8d8a8")]
const HIGH_BERRY := [Color("#1e2448"), Color("#3a4880"), Color("#7a8cc0"), Color("#c4d0ec")]
const HIGH_GENTIAN := [Color("#22307a"), Color("#3e5cc8"), Color("#8aaaf2")]
const HIGH_SAXI := [Color("#a87a1a"), Color("#e8c040"), Color("#fff0a0")]

static func _highlands_ramps() -> Dictionary:
	return {
		"fixed": [SNOW, HIGH_SNOW, LICHEN, HIGH_GOAT, HIGH_GOAT_PALE, HIGH_HORN, HIGH_LEO, HIGH_LEO_EYE, HIGH_BERRY,
			HIGH_GENTIAN, HIGH_SAXI] + _potato_fixed() + _deposit_fixed() + SAMPLE_FIXED,
		"foliage": [
			{"name": "moor", "HIGH_HEATHER": HIGH_HEATHER, "HIGH_BLOOM": HIGH_BLOOM, "HIGH_JUNIPER": HIGH_JUNIPER,
				"HIGH_KRUMM": HIGH_KRUMM},
			{"name": "autumn bracken", "HIGH_HEATHER": _hex("241c22 3e2a28 5e3f30 82593a a87c4e"),
				"HIGH_BLOOM": _hex("3a1f2a 5e2c36 8a4644 b06a54 d49a74"),
				"HIGH_JUNIPER": _hex("1c2226 2e3a34 4a5640 6c7650 9c9c6c"),
				"HIGH_KRUMM": _hex("181a1e 262c26 383f2c 50573a 6e744a 9c9c64")},
			{"name": "hoar frost", "HIGH_HEATHER": _hex("232838 3a4252 56606c 7a848c a8b0b4"),
				"HIGH_BLOOM": _hex("2e2a44 4a4468 6e6890 9a94b4 c8c4dc"),
				"HIGH_JUNIPER": _hex("1a2838 2a4252 44626e 6a8a94 a2bcc4"),
				"HIGH_KRUMM": _hex("141c2a 1e2e3c 2c4250 405c66 5e7c82 9cb4b8")},
			{"name": "high bloom", "HIGH_HEATHER": _hex("1e2a26 2e4434 46603e 668048 92a45a"),
				"HIGH_BLOOM": _hex("3e1a46 6c2470 9c3c98 cc64bc f09ae0"),
				"HIGH_JUNIPER": _hex("122a2a 1a4844 286a5c 40927a 78c09e"),
				"HIGH_KRUMM": _hex("0e2020 163628 1f4e30 2e6a3a 46884a 7cb05c")},
		],
		"ground": [
			{"name": "granite moor", "HIGH_GRASS": HIGH_GRASS, "HIGH_MOOR": HIGH_MOOR, "HIGH_PEAT": HIGH_PEAT,
				"HIGH_GRANITE": HIGH_GRANITE},
			{"name": "wet moss", "HIGH_GRASS": _hex("1e2e2e 30483e 486648 66864e 92a85e"),
				"HIGH_MOOR": _hex("1e1c24 32303a 4a4448 66604e 8a8262"),
				"HIGH_PEAT": _hex("121418 1e2222 2c3230 404a3e"),
				"HIGH_GRANITE": _hex("26282e 3c3f46 585c62 7a7e80 a4a8a4")},
			{"name": "red granite", "HIGH_GRASS": _hex("22343a 365240 557548 7c9c58 a8c47c"),
				"HIGH_MOOR": _hex("2a1c22 462c30 66403a 8a5c46 b0845e"),
				"HIGH_PEAT": _hex("1c1418 2e2022 44302a 5e4634"),
				"HIGH_GRANITE": _hex("3a2230 64384a 905660 b87e7c e0aea6")},
			{"name": "limestone", "HIGH_GRASS": _hex("2c3a3e 4a5c52 708262 9aa87a c8d0a4"),
				"HIGH_MOOR": _hex("2e2c36 4a4650 6a6468 8e8880 b6b0a2"),
				"HIGH_PEAT": _hex("1e1e26 30303a 46464c 62625e"),
				"HIGH_GRANITE": _hex("3c4050 5e6270 868a94 b0b2b6 dcdcd8")},
		],
		"water": [
			{"name": "tarn", "HIGH_TARN": HIGH_TARN},
			{"name": "peat stained", "HIGH_TARN": _hex("120a0c 281610 44260f 7a4a1c b49c80 e4dccc")},
			{"name": "glacial", "HIGH_TARN": _hex("0e2a36 14424e 1e6068 34868a 6ab4b0 bce4dc")},
			{"name": "storm steel", "HIGH_TARN": _hex("16181e 262a34 3a404c 56606a 848e96 c4ccd0")},
		],
	}

# ==================================================================================================
# STEPPE production (sub-lane steppe: edit only between this banner and the PANELS banner; the panel
# is _steppe_panel() in here)
# ==================================================================================================

## Cold continental grassland: silver feather grass, grazed short grass, loess blowouts, a salt pan,
## gravel bars, a slate river with poplar windbreaks, barley and a dun steppe horse. Ramps dark -> light.
# Ground channel (variant 0).
const STEPPE_FEATHER := [Color("#3e3f30"), Color("#66654a"), Color("#908a60"), Color("#bcb486"), Color("#e4dfc0")]
const STEPPE_GRASS := [Color("#33382a"), Color("#4e5634"), Color("#6f7642"), Color("#969a5a")]
const STEPPE_LOESS := [Color("#584436"), Color("#86684a"), Color("#ad8c62"), Color("#d0b282"), Color("#ead2a4")]
const STEPPE_SALT := [Color("#5c5866"), Color("#8c8794"), Color("#bdbac0"), Color("#e8e8e4")]
const STEPPE_GRAVEL := [Color("#3e3a3c"), Color("#5e5856"), Color("#837c74"), Color("#aaa294")]
# Water channel (variant 0).
const STEPPE_RIVER := [Color("#22364a"), Color("#2f5068"), Color("#47708a"), Color("#6e98aa"), Color("#a8c8cc")]
# Foliage channel (variant 0).
const STEPPE_POPLAR := [Color("#1e3230"), Color("#2e4e3c"), Color("#4a7044"), Color("#7a9a52"), Color("#b4c272")]
const STEPPE_WORMWOOD := [Color("#56665a"), Color("#7c8f7e"), Color("#a2b29c"), Color("#c6d0ba")]
# Fixed (creature, crop): never recoloured.
const STEPPE_HORSE := [Color("#3a2622"), Color("#6e4a32"), Color("#a2764a"), Color("#cc9e64"), Color("#ead096")]
const STEPPE_HORSE_DARK := [Color("#241c1e"), Color("#3c2c2a"), Color("#5a4234")]
const STEPPE_BARLEY := [Color("#263a2c"), Color("#3a5a34"), Color("#587c40"), Color("#84a250"), Color("#b8c876")]
const STEPPE_BARLEY_GOLD := [Color("#5e4224"), Color("#94682e"), Color("#c49a42"), Color("#e4c266"), Color("#f6e2a0")]

static func _build_steppe(s, seed: int) -> void:
	var sd := seed + 10000
	s.add_ground("steppe_feather", _st_feather_ground(sd + 1))
	s.add_ground("steppe_short", _st_short_ground(sd + 2))
	s.add_ground("steppe_loess", _st_loess_ground(sd + 3))
	s.add_ground("steppe_salt", _st_salt_ground(sd + 4))
	s.add_ground("steppe_gravel", _st_gravel_ground(sd + 5))
	s.add_ground("steppe_shore", _st_shore_ground(sd + 6))
	s.add_ground("steppe_river", _st_river_ground(sd + 7))
	var b := "bio/steppe/"
	for v in 3:
		_add(s, b + "feather%d" % v, _st_feather(sd + 20 + v, v))
	for v in 2:
		_add(s, b + "wormwood%d" % v, _st_wormwood(sd + 30 + v, v))
	for v in 3:
		_add(s, b + "poplar%d" % v, _st_poplar(sd + 40 + v, v))
	for st in 4:
		var im := _st_barley(sd + 50 + st, st)
		s.add(b + "barley/%d" % st, im, Vector2i(17, im.get_height() - 16))
	_st_horse(s, b + "horse")
	s.add_anim(b + "wind", _st_wind(sd + 70), 6.0, true, Vector2i.ZERO)

# --- steppe helpers ------------------------------------------------------------------------------

## Jittered-grid points [x, y, hash] on a step that divides 64 (stamped through Terrain._wput they tile).
static func _st_pts(sd: int, step: int, chance: float) -> Array:
	var out: Array = []
	for gy in range(0, 64, step):
		for gx in range(0, 64, step):
			if Px.rand01(gx, gy, sd) <= chance:
				var h := Px.hash3(gx, gy, sd + 1)
				out.append([gx + h % step, gy + (h >> 8) % step, h])
	return out

## Tone index of Terrain._base's two-octave noise at (x, y) (wraps at 64).
static func _st_level(x: int, y: int, sd: int, cuts: Array, cell: float) -> int:
	var v := Px.noise(x, y, sd, cell, 64) * 0.7 + Px.noise(x, y, sd + 77, cell * 0.5, 64) * 0.3
	var i := 0
	while i < cuts.size() and v > float(cuts[i]):
		i += 1
	return i

static func _st_px(im: Image, p: Vector2, c: Color) -> void:
	var x := roundi(p.x)
	var y := roundi(p.y)
	if x >= 0 and y >= 0 and x < im.get_width() and y < im.get_height():
		im.set_pixel(x, y, c)

## First opaque row of column x (-1 if none).
static func _st_top(im: Image, x: int) -> int:
	for y in im.get_height():
		if im.get_pixel(x, y).a > 0.5:
			return y
	return -1

static func _st_seg_dist(p: Vector2, path: Array) -> float:
	var best := 1e9
	for i in path.size() - 1:
		var a: Vector2 = path[i]
		var ab: Vector2 = path[i + 1] - a
		var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		best = minf(best, p.distance_to(a + ab * t))
	return best

# --- steppe grounds (64 x 64, every stamp wraps) -------------------------------------------------

## Feather-grass sward: straw-silver tones, wind sheen streaks, blade ticks, plumes streaming east.
static func _st_feather_ground(sd: int) -> Image:
	var f := STEPPE_FEATHER
	var l := STEPPE_LOESS
	var im := Px.img(64, 64)
	for y in 64:
		for x in 64:
			# One even straw sward: base f[2] with a fine random grain of lit and shaded single pixels.
			# The slow tone drift (small cells) and the wind sheen only nudge the grain's density by a
			# few percent, so at 1x there are no blotches, just a faint drift under the grain.
			var lv := _st_level(x, y, sd, [0.38, 0.66], 8.0)
			var w := Px.noise(x * 0.5, y * 1.5, sd + 5, 6.0, 32)
			var rn := Px.rand01(x, y, sd + 9)
			var hi := 0.07 + (0.05 if lv == 2 else 0.0) + (0.06 if w > 0.68 else 0.0)
			var lo := 0.05 + (0.04 if lv == 0 else 0.0)
			var t := 2
			if rn < hi:
				t = 3
			elif rn > 1.0 - lo:
				t = 1
			im.set_pixel(x, y, f[t])
	# blade ticks: a lit tip over a shaded foot (fine vertical grain)
	for p: Array in _st_pts(sd + 11, 4, 0.6):
		var x: int = p[0]
		var y: int = p[1]
		var h: int = p[2]
		if h % 2 == 0:
			Terrain._wput(im, x, y + 1, f[1])
		Terrain._wput(im, x, y, f[3] if h % 3 else f[2])
	# short wind-combed awns lying east: two lit pixels, one silver
	for p: Array in _st_pts(sd + 12, 8, 0.4):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x, y, f[3])
		Terrain._wput(im, x + 1, y, f[4] if (p[2] as int) % 3 == 0 else f[3])
	# a few small bare loess scuffs (warm, no dark rim)
	for p: Array in _st_pts(sd + 13, 32, 0.4):
		var x: int = p[0]
		var y: int = p[1]
		for i in 3:
			Terrain._wput(im, x + i, y, l[2])
		Terrain._wput(im, x + 1, y + 1, l[3])
	return im

## Grazed short grass: olive lawn clumps, dark tussocks, straw flecks.
static func _st_short_ground(sd: int) -> Image:
	var g := STEPPE_GRASS
	var f := STEPPE_FEATHER
	var im := Px.img(64, 64)
	for y in 64:
		for x in 64:
			var lv := _st_level(x, y, sd, [0.3, 0.72], 9.0)
			var c: Color = g[1] if lv == 0 else g[2]
			if lv == 2 and Px.bayer(x, y) < 0.25:
				c = g[3]
			im.set_pixel(x, y, c)
	for p: Array in _st_pts(sd + 11, 4, 0.7):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x, y, g[3])
		Terrain._wput(im, x + 1, y, g[3])
		Terrain._wput(im, x - 1, y + 1, g[1])
		Terrain._wput(im, x, y + 1, g[2])
		Terrain._wput(im, x + 1, y + 1, g[1])
	for p: Array in _st_pts(sd + 12, 16, 0.8):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x + 1, y - 1, g[2])
		Terrain._wput(im, x, y, g[1])
		Terrain._wput(im, x + 1, y, g[2])
		Terrain._wput(im, x + 2, y, g[1])
		for i in 3:
			Terrain._wput(im, x + i, y + 1, g[0])
	for p: Array in _st_pts(sd + 13, 8, 0.5):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x, y, f[3])
		Terrain._wput(im, x + 1, y + 1, f[2])
	return im

## Bare loess blowout: pale silt with wind ripples, small cracks, pebbles and a few grass sprigs.
static func _st_loess_ground(sd: int) -> Image:
	var l := STEPPE_LOESS
	var gv := STEPPE_GRAVEL
	var g := STEPPE_GRASS
	var im := Px.img(64, 64)
	for y in 64:
		for x in 64:
			var lv := _st_level(x, y, sd, [0.32, 0.7], 12.0)
			var c: Color = l[1] if lv == 0 else l[2]
			if lv == 2 and Px.bayer(x, y) < 0.5:
				c = l[3]
			im.set_pixel(x, y, c)
	for p: Array in _st_pts(sd + 11, 8, 0.7):
		var x: int = p[0]
		var y: int = p[1]
		var h: int = p[2]
		var n := 4 + h % 3
		for i in n:
			var dy := 1 if (i + h) % 4 == 0 else 0
			Terrain._wput(im, x + i, y + dy + 1, l[1])
			Terrain._wput(im, x + i, y + dy, l[4] if i == n / 2 and h % 2 == 0 else l[3])
	for p: Array in _st_pts(sd + 12, 16, 0.5):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x, y, l[0])
		Terrain._wput(im, x + 1, y, l[0])
		Terrain._wput(im, x + 2, y + 1, l[0])
		Terrain._wput(im, x + 3, y + 1, l[0])
	for p: Array in _st_pts(sd + 13, 16, 0.6):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x, y, gv[2])
		Terrain._wput(im, x + 1, y + 1, gv[0])
	for p: Array in _st_pts(sd + 14, 32, 0.7):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x, y, g[1])
		Terrain._wput(im, x, y - 1, g[2])
		Terrain._wput(im, x + 1, y - 2, g[3])
		Terrain._wput(im, x - 1, y - 1, g[2])
	return im

## Salt pan: a flat white crust of small periodic Voronoi plates (8 px cells, some merged) split by
## hairline pale ridges with a white crest, faint damp dither, white glints. No bevel shading.
static func _st_salt_ground(sd: int) -> Image:
	var c := STEPPE_SALT
	var im := Px.img(64, 64)
	var cells: Array = []
	for j in 8:
		for i in 8:
			var h := Px.hash3(i, j, sd)
			cells.append(Vector2(i * 8 + 1.5 + h % 6, j * 8 + 1.5 + (h >> 8) % 6))
	# Pass 1: hairline ridges between small crust plates (some plate pairs merge: no ridge), wrapped.
	var ridge := PackedByteArray()
	ridge.resize(4096)
	for y in 64:
		for x in 64:
			var q := Vector2(x + 0.5, y + 0.5)
			var d1 := 1e9
			var d2 := 1e9
			var id1 := 0
			var id2 := 0
			for oy in range(-1, 2):
				for ox in range(-1, 2):
					var gx := (x >> 3) + ox
					var gy := (y >> 3) + oy
					var id := posmod(gy, 8) * 8 + posmod(gx, 8)
					var sp: Vector2 = cells[id]
					sp += Vector2((gx - posmod(gx, 8)) * 8, (gy - posmod(gy, 8)) * 8)
					var d := sp.distance_to(q)
					if d < d1:
						d2 = d1
						id2 = id1
						d1 = d
						id1 = id
					elif d < d2:
						d2 = d
						id2 = id
			if d2 - d1 < 1.0 and Px.hash3(mini(id1, id2), maxi(id1, id2), sd + 5) % 3 != 0:
				ridge[y * 64 + x] = 1
	# Pass 2: flat white crust, faint grey damp dither, pale ridges with a white lit crest up-left.
	for y in 64:
		for x in 64:
			var col: Color = c[3]
			if ridge[y * 64 + x]:
				col = c[2]
			elif ridge[posmod(y + 1, 64) * 64 + posmod(x + 1, 64)]:
				col = P.WHITE
			elif _st_level(x, y, sd + 3, [0.28], 14.0) == 0 and Px.rand01(x, y, sd + 8) < 0.14:
				col = c[2]
			elif Px.rand01(x, y, sd + 9) < 0.03:
				col = P.WHITE
			im.set_pixel(x, y, col)
	return im

## Gravel bar: grey shingle of lit-top-left pebbles, some warm loess stones, sparse sprigs.
static func _st_gravel_ground(sd: int) -> Image:
	var gv := STEPPE_GRAVEL
	var l := STEPPE_LOESS
	var g := STEPPE_GRASS
	var im := Px.img(64, 64)
	for y in 64:
		for x in 64:
			im.set_pixel(x, y, gv[1 + _st_level(x, y, sd, [0.55], 8.0)])
	for p: Array in _st_pts(sd + 11, 4, 0.8):
		var x: int = p[0]
		var y: int = p[1]
		var h: int = p[2]
		var k := (h >> 4) % 5
		var hi: Color = l[3] if k == 4 else gv[3]
		var mid: Color = l[2] if k == 4 else gv[2]
		if k == 0:
			Terrain._wput(im, x, y, hi)
			Terrain._wput(im, x + 1, y + 1, gv[0])
		elif k == 3:
			Terrain._wput(im, x, y, hi)
			Terrain._wput(im, x + 1, y, mid)
			Terrain._wput(im, x, y + 1, mid)
			Terrain._wput(im, x + 1, y + 1, gv[1])
			Terrain._wput(im, x + 2, y + 1, gv[0])
			Terrain._wput(im, x + 1, y + 2, gv[0])
			Terrain._wput(im, x + 2, y + 2, gv[0])
		else:
			Terrain._wput(im, x, y, hi)
			Terrain._wput(im, x + 1, y, mid)
			Terrain._wput(im, x, y + 1, gv[0])
			Terrain._wput(im, x + 1, y + 1, gv[0])
	for p: Array in _st_pts(sd + 12, 16, 0.35):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x, y, g[1])
		Terrain._wput(im, x, y - 1, g[2])
		Terrain._wput(im, x + 1, y - 2, g[3])
	return im

## River bank: wet dark loess with ripple marks, pebbles and small glinting puddles.
static func _st_shore_ground(sd: int) -> Image:
	var l := STEPPE_LOESS
	var gv := STEPPE_GRAVEL
	var r := STEPPE_RIVER
	var im := Px.img(64, 64)
	for y in 64:
		for x in 64:
			var lv := _st_level(x, y, sd, [0.38, 0.75], 10.0)
			var c: Color = l[0] if lv == 0 else l[1]
			if lv == 2 and Px.bayer(x, y) < 0.5:
				c = l[2]
			im.set_pixel(x, y, c)
	for p: Array in _st_pts(sd + 11, 8, 0.6):
		var x: int = p[0]
		var y: int = p[1]
		var h: int = p[2]
		for i in 4 + h % 3:
			var dy := 1 if (i + h) % 3 == 0 else 0
			Terrain._wput(im, x + i, y + dy + 1, l[0])
			Terrain._wput(im, x + i, y + dy, l[2])
	for p: Array in _st_pts(sd + 12, 8, 0.4):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x, y, gv[3] if (p[2] as int) % 2 else gv[2])
		Terrain._wput(im, x + 1, y, gv[2])
		Terrain._wput(im, x, y + 1, gv[0])
		Terrain._wput(im, x + 1, y + 1, gv[0])
	for p: Array in _st_pts(sd + 13, 16, 0.45):
		var x: int = p[0]
		var y: int = p[1]
		for i in range(1, 3):
			Terrain._wput(im, x + i, y - 1, l[0])
		for i in 4:
			Terrain._wput(im, x + i, y, r[3] if i == 1 else r[2])
	return im

## River bed: slate water with horizontal current dashes and rare glints.
static func _st_river_ground(sd: int) -> Image:
	var r := STEPPE_RIVER
	var im := Px.img(64, 64)
	for y in 64:
		for x in 64:
			im.set_pixel(x, y, r[1 + _st_level(x, y, sd, [0.5], 16.0)])
	for p: Array in _st_pts(sd + 11, 8, 0.6):
		var x: int = p[0]
		var y: int = p[1]
		var n: int = 3 + (p[2] as int) % 4
		for i in n:
			Terrain._wput(im, x + i, y + 1, r[0] if i > 0 and i < n - 1 else r[1])
		for i in n:
			Terrain._wput(im, x + i, y, r[3] if i > 0 and i < n - 1 else r[2])
	for p: Array in _st_pts(sd + 12, 16, 0.5):
		var x: int = p[0]
		var y: int = p[1]
		Terrain._wput(im, x, y, r[4])
		Terrain._wput(im, x + 1, y, r[3])
	return im

# --- steppe flora --------------------------------------------------------------------------------

## One Stipa plume on a quadratic curve p0 -> p1 -> p2: a hair-thin pale culm (stem colour) for the first
## fifth, then a long silky awn that swells and tapers: ragged straw fuzz either side first, then an
## unbroken silver-white spine over it. No ink and no shade line, so it reads as a light-catching wisp.
static func _st_plume(c: Image, p0: Vector2, p1: Vector2, p2: Vector2, w: float, f: Array, stem: Color) -> void:
	var spine: Array = []
	for k in 73:
		var t := k / 72.0
		var a := p0.lerp(p1, t)
		var b := p1.lerp(p2, t)
		var p := a.lerp(b, t)
		if t < 0.2:
			_st_px(c, p, stem)
			continue
		spine.append([p, f[4] if t > 0.28 else f[3]])
		var d := (b - a).normalized()
		var n := Vector2(d.y, -d.x)
		if n.y > 0.0:
			n = -n
		var hw := w * 0.5 * sin(PI * pow(clampf((t - 0.2) / 0.8, 0.0, 1.0), 0.65))
		var o := 0.5
		while o <= hw + 0.01:
			var rag := o > hw - 0.6 and (k + roundi(o * 2.0)) % 3 == 0
			if not rag:
				_st_px(c, p + n * o, f[4] if o < hw * 0.6 else f[3])
				_st_px(c, p - n * o, f[3])
			o += 0.5
	for e: Array in spine:
		_st_px(c, e[0], e[1])

## Feather-grass tussock (Stipa): a faint leaf fan in light olive and straw (never darker than the sward,
## no ink) under two or three silver-straw plumes that rise as an upright fan leaning east and arch over
## at their tips, so a drift of tufts reads as pale wisps catching the light, never as dark hooks.
static func _st_feather(sd: int, v: int) -> Dictionary:
	var g := STEPPE_GRASS
	var f := STEPPE_FEATHER
	var c := Px.img(46, 34)
	var fx := 12
	var gy := 29
	var tw: float = [3.5, 3.0, 4.0][v]
	var r := Px.rng(sd, v)
	for i in 7:
		var s := (i - 3) / 3.0
		var root := Vector2(fx + s, gy)
		var tip := Vector2(fx + s * (tw + 1.0) + 0.5, gy - 4 - r.randi_range(0, 2) + absf(s) * 1.5)
		Chars._seg(c, root, tip, f[3] if i % 3 == 1 else g[3])
	var fan: Array = [[-0.10, 0.30, 0.62], [0.02, 0.45], [-0.18, 0.18, 0.5]][v]
	var lens: Array = [[19.0, 18.0, 15.0], [20.0, 16.0], [17.0, 19.0, 14.0]][v]
	for i in fan.size():
		var a: float = float(fan[i]) + r.randf_range(-0.06, 0.06)
		var ln: float = float(lens[i]) + r.randi_range(-1, 1)
		var d := Vector2(sin(a), -cos(a))
		var p0 := Vector2(fx + i - 1, gy - 2)
		var p1 := p0 + d * ln * 0.72
		var p2 := p0 + d * ln + Vector2(2.5 + ln * 0.12, 1.0 + a * 4.0)
		_st_plume(c, p0, p1, p2, 2.8, f, g[3])
	# same crop and sway margin as Plants._finish, but no outline anywhere
	var u := c.get_used_rect()
	var m := 1 + Plants.SWAY_M
	var im := Px.img(u.size.x + m * 2, u.size.y + 2)
	im.blit_rect(c, u, Vector2i(m, 1))
	var t := {"img": im, "origin": Vector2i(fx, gy) - u.position + Vector2i(m, 1)}
	t["sh"] = [tw, 1.0, 1.0, 0.0]
	return t

## Wormwood (Artemisia): a low, soft silver-sage bush of many small speckled lobes, its top broken by
## feathery frond sprigs and a few flower spikes. Its edge is a soft sage line; darker sage and one row of
## plum ink stay only at ground contact, so it reads as a soft bush, not a stone.
static func _st_wormwood(sd: int, v: int) -> Dictionary:
	var w := STEPPE_WORMWOOD
	var c := Px.img(34, 26)
	var cx := 17.0
	var gy := 22
	var k: float = [1.0, 0.82][v]
	var lobes := [[-6.0, -4.0, 4.0, 3.5, -0.5], [-2.0, -7.0, 4.5, 4.0, -0.3], [3.0, -7.5, 4.5, 4.0, -0.1],
		[6.5, -4.0, 4.0, 3.5, 0.1], [0.0, -3.0, 6.5, 3.5, 0.15]]
	for i in lobes.size():
		var lb: Array = lobes[i]
		var lx: float = cx + float(lb[0]) * k
		var ly: float = gy + float(lb[1]) * k
		var rx: float = float(lb[2]) * k
		var ry: float = float(lb[3]) * k
		if i > 0:
			Plants._clump(c, lx, ly, rx + 1.0, ry + 1.0, w, 0.0, sd + i, w[1], true, 2.0, 0.0)
		Plants._clump(c, lx, ly, rx, ry, w, float(lb[4]), sd + i, CLEAR, false, 2.0, 0.14)
	var r := Px.rng(sd, v)
	# feathery frond sprigs along the top (1-2 px), every third one a taller pale flower spike
	for j in 9:
		var x := roundi(cx - 8.5 * k + j * 2.1 * k) + r.randi_range(0, 1)
		var top := _st_top(c, x)
		if top < 3:
			continue
		var tall := 2 + (1 if j % 3 == 1 else 0)
		for s in range(1, tall + 1):
			c.set_pixel(x + (1 if s == tall and j % 2 == 0 else 0), top - s, w[3] if s == tall else w[2])
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	var im: Image = t["img"]
	var src := im.duplicate() as Image
	var ink := P.INK.to_rgba32()
	var hgt := im.get_height()
	for y in hgt:
		for x in im.get_width():
			if src.get_pixel(x, y).to_rgba32() != ink:
				continue
			var up: Color = src.get_pixel(x, y - 1) if y > 0 else CLEAR
			var under := up.a > 0.5 and up.to_rgba32() != ink
			if under and y == hgt - 1:
				continue
			im.set_pixel(x, y, w[0] if under and y == hgt - 2 else w[1])
	t["sh"] = [7.5 * k, 2.0, 1.0, 0.0]
	return t

## Lombardy-style poplar: a tall flame-shaped column of leaf tiers on a short trunk (windbreaks). Tiers
## are laid top-down so each lower tier's lit crown overlaps the one above with a seam.
static func _st_poplar(sd: int, v: int) -> Dictionary:
	var pr := STEPPE_POPLAR
	var hgt: int = [96, 80, 66][v]
	var hw: float = [10.0, 11.5, 8.0][v]
	var c := Px.img(40, hgt + 16)
	var gy := hgt + 12
	var cb := hgt + 4
	var cx := 20.0
	Plants._trunk(c, cx, cb - 14, gy, 2.0, 4.5, 0.0, sd, cb + 1)
	var n := maxi(int(hgt / 5.5), 6)
	for i in n:
		var u := 1.0 - (i + 0.5) / n
		var p := sin(PI * pow(0.15 + 0.85 * u, 0.8))
		var rx := maxf(hw * p, 2.5)
		var ry := clampf(rx * 0.9, 4.0, 7.5)
		var y := (cb - 4) - u * (hgt - 8)
		var x := cx + (0.1 * rx if i % 2 else -0.1 * rx) + (Px.hash3(i, v, sd) % 3 - 1) * 0.5
		var bias := lerpf(-0.5, 0.4, u)
		if i > 0:
			Plants._clump(c, x, y, rx + 1.0, ry + 1.0, pr, 0.0, sd + i, pr[1], true, 4.0, 0.0)
		Plants._clump(c, x, y, rx, ry, pr, bias, sd + i, CLEAR, false, 4.0, 0.03)
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [hw + 3.0, 4.0, 3.0, 1.0]
	return t

# --- steppe barley -------------------------------------------------------------------------------

## Barley on a farmland tile, 4 brick rows of 4 plants; the tile is the image's bottom 32 rows (x 1..32)
## and stems rise above it. 0 sprouts, 1 green shoots, 2 golden bearded ears on green stems, 3 ripe gold
## with nodding ears. Each row is its own layer (seam between rows), one INK outline.
static func _st_barley(sd: int, st: int) -> Image:
	var hgt: int = [8, 14, 22, 20][st]
	var H := 28 + hgt
	var c := Px.img(34, H)
	var seam: Color = STEPPE_BARLEY[0] if st < 2 else STEPPE_BARLEY_GOLD[0]
	for row in 4:
		var yb := H - 32 + 6 + row * 8
		var lay := Px.img(34, H)
		for k in 4:
			var x := 5 + k * 7 + (2 if row % 2 else 0) - (2 if st == 3 else 0)
			_st_barley_plant(lay, x, yb, st, Px.hash3(k, row, sd))
		Chars._layer_on(c, lay, seam)
	Plants._outline(c)
	return c

static func _st_barley_plant(im: Image, x: int, yb: int, st: int, h: int) -> void:
	var g := STEPPE_BARLEY
	var o := STEPPE_BARLEY_GOLD
	var by := float(yb)
	if st == 0:
		_st_blade(im, Vector2(x, by), Vector2(x - 1, by - 3 - h % 2), g[2], g[3])
		_st_blade(im, Vector2(x, by), Vector2(x + 1, by - 4), g[3], g[4])
		if h % 3 == 0:
			_st_blade(im, Vector2(x, by), Vector2(x + 2, by - 2), g[2], g[3])
		return
	if st == 1:
		var lean := h % 3 - 1
		_st_leaf(im, Vector2(x, by), Vector2(x - 2, by - 4), Vector2(x - 3, by - 2), g[1])
		_st_leaf(im, Vector2(x, by), Vector2(x - 2, by - 8), Vector2(x - 3, by - 6), g[2])
		_st_leaf(im, Vector2(x, by), Vector2(x + 2, by - 8), Vector2(x + 3, by - 6), g[2])
		_st_leaf(im, Vector2(x, by), Vector2(x + 1, by - 10), Vector2(x + 3, by - 9), g[3])
		_st_leaf(im, Vector2(x, by), Vector2(x + lean, by - 10), Vector2(x + lean, by - 13), g[3])
		_st_px(im, Vector2(x + lean, by - 13), g[4])
		return
	if st == 2:
		_st_leaf(im, Vector2(x, by - 1), Vector2(x - 2, by - 5), Vector2(x - 3, by - 3), g[2])
		_st_leaf(im, Vector2(x, by - 2), Vector2(x + 2, by - 7), Vector2(x + 3, by - 5), g[3])
		for s in 3:
			var sx := x - 1 + s
			var top := Vector2(sx + (s - 1) * 1.2, by - 11 - (s % 2) * 2 - h % 2)
			Chars._seg(im, Vector2(sx, by), top, g[2] if s == 1 else g[1])
			_st_ear(im, roundi(top.x), roundi(top.y), o, false)
		return
	_st_leaf(im, Vector2(x, by - 1), Vector2(x - 2, by - 4), Vector2(x - 2, by - 2), o[1])
	for s in 3:
		var sx := x - 1 + s
		var th: int = [11, 13, 10][s] + h % 2
		Chars._seg(im, Vector2(sx, by), Vector2(sx, by - th + 2), o[1] if s == 0 else o[2])
		Chars._seg(im, Vector2(sx, by - th + 2), Vector2(sx + 1, by - th), o[2])
		_st_ear(im, sx + 2, int(by) - th, o, true)

## A blade: segment a -> b in `c`, a lighter tip pixel.
static func _st_blade(im: Image, a: Vector2, b: Vector2, c: Color, tip: Color) -> void:
	Chars._seg(im, a, b, c)
	_st_px(im, b, tip)

## An arching leaf: base -> bend -> drooping tip.
static func _st_leaf(im: Image, a: Vector2, m: Vector2, b: Vector2, c: Color) -> void:
	Chars._seg(im, a, m, c)
	Chars._seg(im, m, b, c)

## A barley ear 2 px wide, 5 long with notched kernels and awns. Upright ears stand on (x, y) (bottom
## px y); nodding ears hang down-right from (x, y).
static func _st_ear(im: Image, x: int, y: int, o: Array, nod: bool) -> void:
	if nod:
		for j in 5:
			var ex := x + j / 2
			var ey := y + j
			_st_px(im, Vector2(ex, ey), o[4] if j % 2 == 0 else o[3])
			_st_px(im, Vector2(ex + 1, ey), o[2])
		_st_px(im, Vector2(x - 1, y - 1), o[3])
		_st_px(im, Vector2(x + 2, y - 1), o[4])
		_st_px(im, Vector2(x + 3, y - 2), o[3])
		_st_px(im, Vector2(x + 4, y + 1), o[3])
		return
	for j in 5:
		_st_px(im, Vector2(x, y - j), o[4] if j % 2 == 1 else o[3])
		_st_px(im, Vector2(x + 1, y - j), o[2])
	Chars._seg(im, Vector2(x, y - 5), Vector2(x - 1, y - 8), o[4])
	Chars._seg(im, Vector2(x + 1, y - 5), Vector2(x + 2, y - 8), o[3])

# --- steppe horse --------------------------------------------------------------------------------

## Dun steppe horse (Przewalski type): stocky barrel, short dark legs, erect dark mane, dorsal stripe,
## mealy muzzle. 6-frame walk (10 fps, GAIT_* tables: pair A = far hind + near fore, pair B = far fore +
## near hind) and idle (5 fps: breathing, head dip, ear and tail flick). 58 x 46 frames facing right,
## origin between the feet; one INK outline.
static func _st_horse(s, name: String) -> void:
	var walk: Array = []
	var idle: Array = []
	for f in 6:
		var bob: int = GAIT_BOB[f]
		var hb: int = GAIT_HBOB[f]
		var sway: int = [0, 1, 1, 0, -1, -1][f]
		walk.append(_st_horse_frame(bob, bob + hb, GAIT_ADX[f], GAIT_ALIFT[f], GAIT_BDX[f], GAIT_BLIFT[f], 0.0,
			sway, false))
		var dip: int = [0, 0, 0, 1, 1, 0][f]
		var br: float = [0.0, 0.0, 0.5, 1.0, 0.5, 0.0][f]
		var tl: int = [0, -1, -2, -1, 0, 0][f]
		idle.append(_st_horse_frame(0, dip, 0, 0, 0, 0, br, tl, f == 4))
	var org := Vector2i(27, 42)
	s.add_anim(name + "/walk", walk, 10.0, true, org)
	s.add_anim(name + "/idle", idle, 5.0, true, org)
	var sh := Plants._shadow_sprite(17.0, 3.5, 2.0, 0.0)
	s.add(name + "/walk.shadow", sh["img"], sh["origin"])
	s.add(name + "/idle.shadow", sh["img"], sh["origin"])

## One leg: 3 px coat forearm / gaskin from (x, y0) to the knee / hock, 2 px dark cannon, dark hoof on
## row 42 - 2 * lift. Far legs sit one tone darker.
static func _st_hleg(c: Image, x: int, y0: int, dx: int, lift: int, hind: bool, far: bool) -> void:
	var co := STEPPE_HORSE
	var dk := STEPPE_HORSE_DARK
	var s := 1 if far else 0
	var jy := (35 if hind else 36) - lift
	var jx := x + dx / 2 + (-2 - lift if hind else lift)
	var fy := 42 - lift * 2
	var fx := x + dx + (-1 if hind else -lift)
	for y in range(y0, jy + 1):
		var t := float(y - y0) / maxf(jy - y0, 1)
		var xc := roundi(lerpf(x, jx, t))
		c.set_pixel(xc - 1, y, co[3 - s])
		c.set_pixel(xc, y, co[2 - s])
		c.set_pixel(xc + 1, y, co[1 - s])
	for y in range(jy + 1, fy):
		var t := float(y - jy) / maxf(fy - 1 - jy, 1)
		var xc := roundi(lerpf(jx, fx, t))
		c.set_pixel(xc, y, dk[2 - s])
		c.set_pixel(xc + 1, y, dk[1 - s])
	for i in 3:
		c.set_pixel(fx - 1 + i, fy, dk[0])
	c.set_pixel(fx, fy - 1, dk[0])
	c.set_pixel(fx + 1, fy - 1, dk[1 - s])

static func _st_horse_frame(b: int, h: int, adx: int, alift: int, bdx: int, blift: int, br: float,
		tw: int, ear: bool) -> Image:
	var co := STEPPE_HORSE
	var dk := STEPPE_HORSE_DARK
	var base: Color = co[2]
	var c := Px.img(58, 46)
	# Far legs, behind everything.
	_st_hleg(c, 15, 30 + b, adx, alift, true, true)
	_st_hleg(c, 33, 30 + b, bdx, blift, false, true)
	# Tail: coat dock, long dark hair.
	var tl := Px.img(58, 46)
	Px.poly(tl, PackedVector2Array([Vector2(10, 19 + b), Vector2(12, 22 + b), Vector2(9, 30 + b),
		Vector2(7 + tw, 38), Vector2(4 + tw, 39), Vector2(4 + tw, 32), Vector2(6, 22 + b)]), dk[1])
	Chars._seg(tl, Vector2(7, 24 + b), Vector2(5 + tw, 36), dk[2])
	for y in range(18 + b, 23 + b):
		for x in range(5, 13):
			if tl.get_pixel(x, y).a > 0.5:
				tl.set_pixel(x, y, co[2] if y < 21 + b else co[1])
	Chars._layer_on(c, tl, dk[0])
	# Body (rump, barrel, chest, neck) shaded as one form; dorsal stripe; near legs.
	var bd := Px.img(58, 46)
	Px.ellipse(bd, 16, 25 + b, 8.5, 7.5, base)
	Px.ellipse(bd, 26, 26 + b, 12, 6.5 + br * 0.6, base)
	Px.ellipse(bd, 35, 25 + b, 7, 7, base)
	Px.poly(bd, PackedVector2Array([Vector2(30, 21 + b), Vector2(39, 10 + h), Vector2(45, 12 + h),
		Vector2(42, 28 + b)]), base)
	Chars._shade_blob(bd, 26, 22 + b, 21, 11, co, 1, 4)
	for x in range(11, 32):
		var top := _st_top(bd, x)
		if top >= 0:
			bd.set_pixel(x, top + 1, dk[2])
	_st_hleg(bd, 19, 31 + b, bdx, blift, true, false)
	_st_hleg(bd, 37, 31 + b, adx, alift, false, false)
	Chars._layer_on(c, bd, co[0])
	# Head: cranium, face down to the muzzle, ears.
	var hd := Px.img(58, 46)
	var et := -1 if ear else 0
	Px.poly(hd, PackedVector2Array([Vector2(39, 8 + h), Vector2(40 + et, 4 + h), Vector2(42, 7 + h)]), base)
	Px.ellipse(hd, 45, 11 + h, 5, 4.2, base)
	Px.poly(hd, PackedVector2Array([Vector2(43, 8 + h), Vector2(49, 9 + h), Vector2(54, 15 + h),
		Vector2(54, 18 + h), Vector2(51, 19 + h), Vector2(44, 15 + h)]), base)
	Px.poly(hd, PackedVector2Array([Vector2(41, 8 + h), Vector2(43 + et, 3 + h), Vector2(45, 7 + h)]), base)
	Chars._shade_blob(hd, 46, 11 + h, 8, 7, co, 1, 4)
	for y in range(13 + h, 20 + h):
		for x in range(50, 56):
			if hd.get_pixel(x, y).a > 0.5:
				hd.set_pixel(x, y, co[4] if y < 18 + h else co[3])
	hd.set_pixel(53, 16 + h, dk[1])
	hd.set_pixel(51, 18 + h, dk[1])
	hd.set_pixel(52, 18 + h, dk[1])
	hd.set_pixel(45, 10 + h, P.INK)
	hd.set_pixel(44, 13 + h, co[1])
	hd.set_pixel(45, 14 + h, co[1])
	hd.set_pixel(46, 14 + h, co[1])
	Chars._layer_on(c, hd, co[0])
	# Erect mane along the crest, spiky, lit tips.
	var mn := Px.img(58, 46)
	var a := Vector2(41, 8 + h)
	var e := Vector2(30, 20 + b)
	var nrm := Vector2(-(e - a).y, (e - a).x).normalized()
	if nrm.y > 0.0:
		nrm = -nrm
	for k in 25:
		var p := a.lerp(e, k / 24.0)
		var top := 3.0 if k % 3 else 4.0
		var o := -1.0
		while o <= top:
			_st_px(mn, p + nrm * o, dk[2] if o > top - 1.2 else dk[1])
			o += 0.5
	Chars._layer_on(c, mn, dk[0])
	Chars._ink(c)
	return c

# --- steppe ambient ------------------------------------------------------------------------------

## Wind: thin pale streaks and drifting seed fluff blowing east across a 64 px tile (wraps, 6 frames,
## loops). Unlit, stepped alpha (0.56 / 0.36 / 0.2; fluff 0.42 / 0.16), for a panel's "over" layer.
static func _st_wind(sd: int) -> Array:
	var W := P.WHITE
	var out: Array = []
	for f in 6:
		var im := Px.img(64, 64)
		var shift := roundi(f * 64.0 / 6.0)
		for k in 5:
			var h := Px.hash3(k, 7, sd)
			var y0 := 4 + k * 13 + h % 5
			var x0 := (h >> 4) % 64
			var n := 16 + (h >> 10) % 10
			for i in n:
				var m := absf(i - n * 0.5)
				var al := 0.56 if m < n * 0.2 else (0.36 if m < n * 0.36 else 0.2)
				var yy := y0 + roundi(1.6 * sin(i * 0.33 + k * 1.7 + f * TAU / 6.0))
				im.set_pixel(posmod(x0 + shift + i, 64), posmod(yy, 64), Color(W.r, W.g, W.b, al))
		for k in 3:
			var h := Px.hash3(k, 9, sd)
			var x := posmod(h % 64 + roundi(f * 64.0 / 3.0), 64)
			var y := posmod(10 + k * 21 + (h >> 8) % 8 + roundi(sin(f * TAU / 6.0 + k) * 1.5), 64)
			im.set_pixel(x, y, Color(W.r, W.g, W.b, 0.42))
			im.set_pixel(posmod(x + 1, 64), y, Color(W.r, W.g, W.b, 0.42))
			im.set_pixel(posmod(x - 1, 64), y, Color(W.r, W.g, W.b, 0.16))
			im.set_pixel(posmod(x - 2, 64), y, Color(W.r, W.g, W.b, 0.16))
		out.append(im)
	return out

# --- steppe contract -----------------------------------------------------------------------------

static func _steppe_grounds() -> Dictionary:
	return {
		K_OPEN: ["steppe_feather", 6.0, 6.0, 5.0, STEPPE_FEATHER[1]],
		K_FOREST: ["steppe_short", 5.0, 4.0, 4.0, STEPPE_GRASS[0]],
		K_ROCK: ["steppe_gravel", 3.0, 4.0, 3.0, STEPPE_GRAVEL[0]],
		K_SHORE: ["steppe_shore", 2.0, 3.0, 3.0, STEPPE_LOESS[0]],
		K_WATER: ["steppe_river", 0.0, 0.0, 0.0, STEPPE_RIVER[0]],
		K_HIGH: ["steppe_loess", 4.0, 4.0, 3.0, STEPPE_LOESS[1]],
		K_ICE: ["steppe_salt", 2.5, 3.0, 2.0, STEPPE_SALT[0]],
	}

## The steppe panel (id "steppe"): a slate river with poplar windbreaks winding through silver feather
## grass; barley plots by the river (every stage in view) and a ripe field west; a salt pan in a loess
## ring, gravel bars, a dun herd, wind.
static func _steppe_panel() -> Dictionary:
	var gr := _steppe_grounds()
	var g := {".": gr[K_OPEN], ",": gr[K_FOREST], "g": gr[K_ROCK], "s": gr[K_SHORE], "~": gr[K_WATER],
		"l": gr[K_HIGH], "w": gr[K_ICE], "F": ["farmland", 5.0, 2.0, 1.0, P.FARMLAND[0]]}
	var m := Hub.grid(".")
	Hub.blob(m, 7, 15, 4.5, 3.5, ",", 10101)
	Hub.blob(m, 26, 21, 4, 5, ",", 10102)
	Hub.blob(m, 12, 30, 5, 3.5, ",", 10103)
	Hub.blob(m, 4.5, 7, 3.5, 2.5, "l", 10104)
	Hub.blob(m, 28, 10, 3, 2.5, "l", 10105)
	Hub.blob(m, 7, 28, 4.5, 3, "l", 10106)
	Hub.blob(m, 7, 28, 3.2, 2, "w", 10107)
	Hub.blob(m, 10, 4, 2, 1.5, "g", 10108)
	Hub.blob(m, 28, 31, 2.5, 2, "g", 10109)
	var path := [Vector2(25, -1), Vector2(23, 5), Vector2(21, 10), Vector2(19.6, 14), Vector2(19.2, 17),
		Vector2(19.8, 20), Vector2(22, 24), Vector2(23.5, 29), Vector2(21.5, 33), Vector2(19.5, 37)]
	var dist := {}
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var d := _st_seg_dist(Vector2(x + 0.5, y + 0.5), path) + (Px.noise(x, y, 10110, 3.0) - 0.5) * 0.8
			dist[Vector2i(x, y)] = d
			if d < 1.25:
				Hub.put(m, x, y, "~")
			elif d < 2.0:
				Hub.put(m, x, y, "s")
			elif d < 3.6 and Hub.at(m, x, y) == ".":
				Hub.put(m, x, y, ",")
	Hub.blob(m, 21.5, 17.5, 1.3, 1.0, "g", 10111, 0.2, "s,")
	Hub.blob(m, 20.5, 29, 1.4, 1.1, "g", 10112, 0.2, "s~")
	Hub.blob(m, 18, 21, 1.1, 0.9, "g", 10116, 0.2, "s,.")
	var b := "bio/steppe/"
	var objs: Array = []
	# Barley plots by the river: every stage side by side in the 2x view.
	for i in 4:
		var st2: int = [1, 2, 3, 3][i]
		Hub.put(m, 12 + i, 15, "F")
		Hub.put(m, 12 + i, 16, "F")
		objs.append([b + "barley/%d" % i, (12 + i) * 32 + 16, 15 * 32 + 16, false, false])
		objs.append([b + "barley/%d" % st2, (12 + i) * 32 + 16, 16 * 32 + 16, false, false])
	# A ripe field out west behind a poplar windbreak.
	Hub.fill_rect(m, 3, 20, 8, 22, "F")
	for y in range(20, 23):
		for x in range(3, 9):
			objs.append([b + "barley/%d" % (3 if (x + y) % 5 else 2), x * 32 + 16, y * 32 + 16, false, false])
	for i in 6:
		objs.append(Hub.obj(b + "poplar%d" % (i % 3), 3.4 + i * 1.05, 19.3 + (i % 2) * 0.15, i % 2 == 1, true))
	# Poplars along the river banks (hand-laid in view, scattered elsewhere).
	objs.append(Hub.obj(b + "poplar1", 16.9, 15.0, false, true))
	objs.append(Hub.obj(b + "poplar0", 17.0, 18.2, true, true))
	objs.append(Hub.obj(b + "poplar2", 22.6, 20.6, false, true))
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			var d: float = dist[Vector2i(x, y)]
			var at := Vector2i(x * 32 + 16, y * 32 + 28)
			if d > 2.3 and d < 3.2 and Hub.at(m, x, y) != "F" and not Hub.VIEW_2X.has_point(at) \
					and Px.rand01(x, y, 10113) < 0.42:
				objs.append([b + "poplar%d" % (Px.hash3(x, y, 10114) % 3), at.x, at.y, Px.hash3(x, y, 10115) % 2 == 0, true])
	# The herd: four in view, a band grazing north-west, one by the far bank.
	objs.append(Hub.obj(b + "horse/idle", 13.6, 18.7))
	objs.append(Hub.obj(b + "horse/walk", 15.6, 19.9))
	objs.append(Hub.obj(b + "horse/idle", 13.0, 20.9, true))
	objs.append(Hub.obj(b + "horse/walk", 16.8, 21.4, true))
	for e: Array in [[6.2, 12.4, false, "idle"], [8.4, 13.1, true, "walk"], [9.8, 12.0, false, "idle"],
			[7.0, 14.2, true, "idle"], [24.5, 7.0, true, "walk"]]:
		objs.append(Hub.obj(b + "horse/" + e[3], e[0], e[1], e[2]))
	# A wolf stalking the herd (another resting east of the river); iron and coal on the gravel.
	objs.append(Hub.obj(b + "wolf/walk", 14.9, 17.4))
	objs.append(Hub.obj(b + "wolf/idle", 25.4, 26.3, true))
	objs.append(Hub.obj(b + "iron/0", 18.2, 21.5))
	objs.append(Hub.obj(b + "iron/2", 10.4, 4.3))
	objs.append(Hub.obj(b + "coal/0", 28.3, 31.2))
	objs.append(Hub.obj(b + "coal/1", 9.4, 3.8))
	# Feather-grass tufts in drifts on the open sward (about 0.3 a tile, denser and sparser by a slow
	# noise; never flipped: the wind blows east); wormwood in loose clumps on short grass and loess.
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if Hub.at(m, x, y) != ".":
				continue
			var dens := Px.noise(x, y, 10122, 4.0)
			if Px.rand01(x, y, 10120) > clampf(0.3 + (dens - 0.5) * 1.3, 0.0, 0.7):
				continue
			var h := Px.hash3(x, y, 10121)
			objs.append([b + "feather%d" % (h % 3), x * 32 + 3 + (h >> 4) % 26, y * 32 + 6 + (h >> 9) % 24, false, true])
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if not ",l".contains(Hub.at(m, x, y)) or Hub.VIEW_2X.has_point(Vector2i(x * 32 + 16, y * 32 + 16)):
				continue
			var dens := Px.noise(x, y, 10131, 3.5)
			if Px.rand01(x, y, 10130) > clampf(0.22 + (dens - 0.5) * 1.4, 0.0, 0.65):
				continue
			var h := Px.hash3(x, y, 10132)
			var wx := x * 32 + 6 + h % 20
			var wy := y * 32 + 14 + (h >> 5) % 14
			objs.append([b + "wormwood%d" % ((h >> 10) % 2), wx, wy, (h >> 12) % 2 == 0, true])
			if dens > 0.62 and (h >> 13) % 2 == 0:
				objs.append([b + "wormwood1", wx + 7 - (h >> 15) % 15, wy + 4 + (h >> 19) % 4, (h >> 14) % 2 == 0, true])
	objs.append(Hub.obj(b + "wormwood0", 16.3, 17.2, false, true))
	objs.append(Hub.obj(b + "wormwood1", 12.2, 19.6, true, true))
	var over: Array = []
	for p: Array in [[400, 460], [480, 560], [420, 640], [540, 470], [90, 120], [700, 200], [260, 330],
			[820, 520], [150, 800], [640, 900], [880, 1000], [330, 1050]]:
		over.append([b + "wind", p[0], p[1], 0.8])
	return {"id": "steppe", "title": "Cold steppe", "tag": "start planet", "grounds": g, "water": "~",
		"shallow": STEPPE_RIVER[3], "foam": STEPPE_RIVER[4], "map": Hub.rows(m), "objects": objs, "over": over}

static func _steppe_ramps() -> Dictionary:
	return {
		"fixed": [STEPPE_HORSE, STEPPE_HORSE_DARK, STEPPE_BARLEY, STEPPE_BARLEY_GOLD] + _wolf_fixed(WOLF_TAWNY) +
			_deposit_fixed() + SAMPLE_FIXED,
		"foliage": [
			{"name": "high summer", "STEPPE_POPLAR": STEPPE_POPLAR, "STEPPE_WORMWOOD": STEPPE_WORMWOOD},
			{"name": "autumn gold", "STEPPE_POPLAR": _hex("3e3226 6a5228 a07e2e d4b040 f2dc82"),
				"STEPPE_WORMWOOD": _hex("6a6153 938671 b9ad94 ddd3ba")},
			{"name": "spring", "STEPPE_POPLAR": _hex("22382a 36603a 569048 8cbc5c cce48a"),
				"STEPPE_WORMWOOD": _hex("50665a 77967e a1bea2 c9dfc3")},
			{"name": "drought dust", "STEPPE_POPLAR": _hex("2e3230 4a4e3e 6e7050 989864 c8c492"),
				"STEPPE_WORMWOOD": _hex("686660 928e86 b8b4aa dcd8cf")},
		],
		"ground": [
			{"name": "late summer", "STEPPE_FEATHER": STEPPE_FEATHER, "STEPPE_GRASS": STEPPE_GRASS,
				"STEPPE_LOESS": STEPPE_LOESS, "STEPPE_SALT": STEPPE_SALT, "STEPPE_GRAVEL": STEPPE_GRAVEL},
			{"name": "spring green", "STEPPE_FEATHER": _hex("2c3e2c 44603c 66844c 98ac6a d0d8a8"),
				"STEPPE_GRASS": _hex("263424 38502e 52703a 7a9648"),
				"STEPPE_LOESS": _hex("4a3a30 6e5640 927656 b89a74 d8c09a"),
				"STEPPE_SALT": _hex("4e5662 7a8490 aab4bc dce4e6"), "STEPPE_GRAVEL": _hex("363a3a 545a56 787e74 a0a496")},
			{"name": "autumn rust", "STEPPE_FEATHER": _hex("4c3428 7c5438 a67650 c89e6c e8cc9e"),
				"STEPPE_GRASS": _hex("3a3228 584a32 786640 9c8a52"),
				"STEPPE_LOESS": _hex("5e3e30 8c5c40 b48058 d6a676 eccaa0"),
				"STEPPE_SALT": _hex("645456 988488 c6b6b4 ece4dc"), "STEPPE_GRAVEL": _hex("443834 66544c 8a7868 b0a08a")},
			{"name": "first frost", "STEPPE_FEATHER": _hex("4c4a44 74705e a09a80 c8c4ac eeece0"),
				"STEPPE_GRASS": _hex("3a3c3a 565a50 767a68 9a9c88"),
				"STEPPE_LOESS": _hex("4e4844 746a60 9a8e7e c0b4a0 e0d8c8"),
				"STEPPE_SALT": _hex("686a76 9c9ea8 cccfd4 f2f2f0"), "STEPPE_GRAVEL": _hex("3a3c44 585c64 7c8088 a4a8ac")},
		],
		"water": [
			{"name": "slate", "STEPPE_RIVER": STEPPE_RIVER},
			{"name": "meltwater teal", "STEPPE_RIVER": _hex("1e3e46 285e64 3c8482 66aea4 a6dccc")},
			{"name": "silty loess", "STEPPE_RIVER": _hex("1c2421 343e37 515b48 878b66 cfcdae")},
			{"name": "deep cobalt", "STEPPE_RIVER": _hex("182a54 1f437c 2c64a2 4e8ec2 94c4e0")},
		],
	}

# ==================================================================================================
# PANELS (lead-owned dispatch; each lane builds its panel in its own region as _<biome>_panel()).
# ==================================================================================================

## TAIGA panel (taiga lane).
static func _taiga() -> Dictionary:
	return _taiga_panel()

## HIGHLANDS panel (highlands lane).
static func _highlands() -> Dictionary:
	return _highlands_panel()

## STEPPE panel (steppe lane).
static func _steppe() -> Dictionary:
	return _steppe_panel()
