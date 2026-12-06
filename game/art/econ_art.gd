extends RefCounted
## Code-drawn art for the economy screens (lane econui): officials' portraits (a 24x28 bust in a carved wood frame
## and a 12x12 cameo for list rows), the empty-seat silhouette, up/down arrows, the three stake badges (10 % coin,
## 25 % shield, 50 % crown), the treasury-stake bar, the ticker-tape backdrop, a requirement tick and the stock
## exchange hall pictogram. Everything is drawn at 1x with palette colours only (1 px INK outline, cel shading lit
## from the top-left), uploaded once as an ImageTexture and cached by key. Show a texture with tex_rect(): a
## TextureRect sized in art px (x GameTheme.ui_scale), nearest filter, never stretched off the integer scale.
## Deterministic: a face comes from Px.hash3 of its seed (snapshot `portrait`, else name_seed(name)), never the RNG.
##   EconArt.portrait(seed, role) -> ImageTexture      EconArt.cameo(seed, role)      EconArt.vacant(big)
##   EconArt.arrow(up, on_dark)   EconArt.badge(kind, lit)   EconArt.stake_bar(bp, w)   EconArt.tape_bg()

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const DE = preload("res://sim/econ/defs_econ.gd")

const PORTRAIT := Vector2(24, 28)
const CAMEO := Vector2(12, 12)
const CLEAR := Color(0, 0, 0, 0)
const STAKE_MARKS := [1000, 2500, 5000]
const CACHE_MAX := 512

static var _cache := {}

# --- Cache + display ----------------------------------------------------------------------------------------

static func _tex(key: String) -> ImageTexture:
	return _cache.get(key, null)

static func _keep(key: String, im: Image) -> ImageTexture:
	if _cache.size() >= CACHE_MAX:
		_cache.clear()
	var t := ImageTexture.create_from_image(im)
	_cache[key] = t
	return t

## A TextureRect showing `tex` at exactly ui_scale x its art size (nearest; centred, never stretched).
static func tex_rect(parent: Control, tex: Texture2D, art: Vector2) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex
	r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_min(r, art)
	if parent != null:
		parent.add_child(r)
	return r

## Stable seed from a name (own hash, so engine upgrades never change a face).
static func name_seed(s: String) -> int:
	var h := 5381
	for i in s.length():
		h = Px.hash3(h, s.unicode_at(i), 31)
	return h

# --- Faces ---------------------------------------------------------------------------------------------------

## Traits of a face: skin 0..2, hair colour 0..5 (5 = grey), hair style 0..5, facial hair, glasses, brow, mouth.
static func traits(seed: int, role: int) -> Dictionary:
	var s := seed & 0x7fffffff
	var t := {}
	t.skin = Px.hash3(s, 1, 7717) % 3
	t.age = Px.hash3(s, 2, 7717) % 3
	var hc := Px.hash3(s, 3, 7717) % 5
	if int(t.age) == 2 and Px.hash3(s, 4, 7717) % 3 != 0:
		hc = 5
	t.hair_col = hc
	t.hair = Px.hash3(s, 5, 7717) % 6
	t.facial = Px.hash3(s, 6, 7717) % 5          # 0..2 none, 3 moustache, 4 beard
	if int(t.hair) == 2 or int(t.hair) == 3:
		t.facial = 0
	t.glasses = Px.hash3(s, 7, 7717) % 5 == 0 or (role >= 0 and role < DE.ROLE_COUNT and DE.ROLE_IDS[role] == "statistics")
	t.brow = Px.hash3(s, 8, 7717) % 2
	t.mouth = Px.hash3(s, 9, 7717) % 3
	return t

static func _skin(i: int) -> Array:
	match i:
		0:
			return [P.SKIN[1], P.SKIN[2], P.SKIN[3]]
		1:
			return [P.SKIN[0], P.SKIN[1], P.SKIN[2]]
		_:
			return [P.BARK[1], P.SKIN[0], P.SKIN[1]]

static func _hair(i: int) -> Array:
	match i:
		0:
			return [P.INK_SOFT, P.HAIR[0], P.HAIR[1]]
		1:
			return [P.HAIR[0], P.HAIR[1], P.HAIR[2]]
		2:
			return [P.HAIR[1], P.HAIR[2], P.HAIR[3]]
		3:
			return [P.WHEAT[0], P.WHEAT[1], P.WHEAT[2]]
		4:
			return [P.LEAF_AUTUMN[1], P.LEAF_AUTUMN[2], P.LEAF_AUTUMN[3]]
		_:
			return [P.WOOL[0], P.WOOL[1], P.WOOL[2]]

## Dress by office: [coat ramp (dark -> light), shirt, accent, extra]. Candidates wear the office they apply for.
static func outfit(role: int) -> Array:
	var rid: String = DE.ROLE_IDS[role] if role >= 0 and role < DE.ROLE_COUNT else ""
	match rid:
		"governor":
			return [[P.CLOTH_TEAL[0], P.CLOTH_TEAL[1], P.CLOTH_TEAL[2]], P.CLOTH_CREAM[3], P.BRASS[2], "chain"]
		"finance":
			return [[P.INK_SOFT, P.UI_WOOD[1], P.UI_WOOD[2]], P.CLOTH_CREAM[3], P.BRASS[3], "watch"]
		"works":
			return [[P.LEATHER[0], P.LEATHER[1], P.LEATHER[2]], P.CANVAS[2], P.ROOF[2], "scarf"]
		"labour":
			return [[P.CANVAS[0], P.CANVAS[1], P.CANVAS[2]], P.CLOTH_CREAM[3], P.CLOTH_RED[2], "scarf"]
		"trade":
			return [[P.CLOTH_TEAL[1], P.CLOTH_TEAL[2], P.CLOTH_TEAL[3]], P.WHITE, P.BRASS[2], "pin"]
		"planning":
			return [[P.STONE[0], P.STONE[1], P.STONE[2]], P.CLOTH_CREAM[3], P.ROOF[3], "tie"]
		"energy":
			return [[P.UI_WOOD[0], P.UI_WOOD[1], P.UI_WOOD[2]], P.CANVAS[2], P.FIRE[3], "tie"]
		"industry":
			return [[P.METAL[0], P.METAL[1], P.METAL[2]], P.CANVAS[2], P.BRASS[2], "goggles"]
		"food":
			return [[P.LEAF[1], P.LEAF[2], P.LEAF[3]], P.CLOTH_CREAM[3], P.WHEAT[2], "scarf"]
		"transport":
			return [[P.CLOTH_TEAL[0], P.CLOTH_TEAL[1], P.CLOTH_TEAL[2]], P.CANVAS[2], P.BRASS[2], "cap"]
		"fund":
			return [[P.INK_SOFT, P.STALKER[1], P.STALKER[2]], P.WHITE, P.BRASS[3], "tie"]
		"regulator":
			return [[P.GRAVEL[0], P.GRAVEL[1], P.GRAVEL[2]], P.WHITE, P.INK_SOFT, "tie"]
		"anticorruption":
			return [[P.INK, P.INK_SOFT, P.STALKER[1]], P.CANVAS[2], P.METAL[3], "badge"]
		"statistics":
			return [[P.WOOL[0], P.WOOL[1], P.WOOL[2]], P.WHITE, P.CLOTH_TEAL[2], "tie"]
		"defence":
			return [[P.PINE[0], P.PINE[1], P.PINE[2]], P.PINE[3], P.BRASS[2], "epaulettes"]
		"foreign":
			return [[P.CLOTH_CREAM[0], P.CLOTH_CREAM[1], P.CLOTH_CREAM[2]], P.WHITE, P.CLOTH_RED[2], "sash"]
		_:
			return [[P.CLOTH_TEAL[0], P.CLOTH_TEAL[1], P.CLOTH_TEAL[2]], P.CLOTH_CREAM[3], P.BRASS[2], ""]

## 24x28 framed bust of a person (cached per seed + office).
static func portrait(seed: int, role: int) -> ImageTexture:
	var key := "p:%d:%d" % [seed, role]
	var t := _tex(key)
	return t if t != null else _keep(key, portrait_image(seed, role))

## 12x12 framed head for list rows (same traits as the bust, so the two read as one person).
static func cameo(seed: int, role: int) -> ImageTexture:
	var key := "c:%d:%d" % [seed, role]
	var t := _tex(key)
	return t if t != null else _keep(key, cameo_image(seed, role))

## Empty seat: the frame with a pale silhouette (big = 24x28, else the 12x12 cameo size).
static func vacant(big: bool) -> ImageTexture:
	var key := "v:%d" % int(big)
	var t := _tex(key)
	if t != null:
		return t
	var w := 24 if big else 12
	var h := 28 if big else 12
	var im := _frame(w, h)
	var fig := Px.img(w, h)
	var pale := [P.CANVAS[1], P.CANVAS[1], P.CANVAS[1]]
	if big:
		Px.shaded_ellipse(fig, 11.5, 29.0, 10.5, 8.5, pale, 0, 2, false, 0.6)
		Px.rect(fig, 10, 17, 4, 5, P.CANVAS[1])
		Px.shaded_ellipse(fig, 11.5, 12.0, 5.6, 6.6, pale, 0, 2, false, 0.7)
	else:
		Px.shaded_ellipse(fig, 5.5, 13.5, 5.0, 3.8, pale, 0, 2, false, 0.6)
		Px.shaded_ellipse(fig, 5.5, 6.0, 3.0, 3.4, pale, 0, 2, false, 0.7)
	Px.outline(fig, P.CANVAS[0])
	_clip(fig, Rect2i(2, 2, w - 4, h - 4) if big else Rect2i(1, 1, w - 2, h - 2))
	Px.paste(im, fig, 0, 0)
	return _keep(key, im)

## Frame: INK edge, carved wood bevel (big only), canvas backdrop lit from the top-left.
static func _frame(w: int, h: int) -> Image:
	var im := Px.img(w, h)
	im.fill(P.INK)
	var b := 2 if w >= 20 else 1
	if b == 2:
		Px.rect(im, 1, 1, w - 2, h - 2, P.UI_WOOD[2])
		Px.rect(im, 1, 1, w - 2, 1, P.UI_WOOD[4])
		Px.rect(im, 1, 1, 1, h - 2, P.UI_WOOD[3])
		Px.rect(im, 1, h - 2, w - 2, 1, P.UI_WOOD[1])
		Px.rect(im, w - 2, 2, 1, h - 3, P.UI_WOOD[1])
	Px.rect(im, b, b, w - 2 * b, h - 2 * b, P.CANVAS[2])
	for y in range(b, h - b):
		for x in range(b, w - b):
			var d := 0.5 * float(x - b) / float(w - 2 * b) + 0.5 * float(y - b) / float(h - 2 * b)
			if d > 0.62 + (Px.bayer(x, y) - 0.5) * 0.24:
				im.set_pixel(x, y, P.CANVAS[1])
	return im

## Make every pixel of `im` outside `r` transparent.
static func _clip(im: Image, r: Rect2i) -> void:
	for y in im.get_height():
		for x in im.get_width():
			if not r.has_point(Vector2i(x, y)):
				im.set_pixel(x, y, CLEAR)

static func _is_skin(c: Color, sk: Array) -> bool:
	for s in sk:
		if c.is_equal_approx(s):
			return true
	return false

static func portrait_image(seed: int, role: int) -> Image:
	var w := 24
	var h := 28
	var t := traits(seed, role)
	var o := outfit(role)
	var coat: Array = o[0]
	var shirt: Color = o[1]
	var acc: Color = o[2]
	var extra: String = o[3]
	var sk := _skin(int(t.skin))
	var hr := _hair(int(t.hair_col))
	var fig := Px.img(w, h)
	# shoulders + coat (lit top-left), neck, shirt V and lapel shadows
	Px.shaded_ellipse(fig, 11.5, 29.0, 10.5, 8.5, coat, 0, 2, false, 0.6)
	Px.rect(fig, 10, 17, 4, 5, sk[1])
	for i in 5:
		var vw: int = 6 - ((i + 1) / 2) * 2
		var x0: int = 12 - vw / 2
		Px.rect(fig, x0, 21 + i, vw, 1, shirt)
		Px.put(fig, x0 - 1, 21 + i, coat[0])
		Px.put(fig, x0 + vw, 21 + i, coat[0])
	match extra:
		"tie", "badge":
			Px.rect(fig, 11, 21, 2, 1, acc)
			Px.rect(fig, 11, 22, 2, 4, acc)
			if extra == "badge":
				Px.put(fig, 12, 22, coat[0])
			if extra == "badge":
				Px.rect(fig, 6, 23, 2, 2, P.METAL[3])
				Px.put(fig, 6, 23, P.METAL[4])
		"chain":
			for i in 4:
				Px.put(fig, 7 + i, 21 + i, P.BRASS[3])
				Px.put(fig, 16 - i, 21 + i, P.BRASS[3])
			Px.rect(fig, 11, 25, 2, 2, P.BRASS[2])
			Px.put(fig, 11, 25, P.BRASS[3])
		"watch":
			Px.rect(fig, 11, 21, 2, 2, acc)
			Px.put(fig, 15, 24, P.BRASS[3])
			Px.put(fig, 16, 25, P.BRASS[2])
			Px.put(fig, 17, 25, P.BRASS[3])
		"scarf":
			Px.rect(fig, 8, 20, 8, 2, acc)
			Px.rect(fig, 13, 22, 2, 3, acc)
		"pin":
			Px.put(fig, 7, 23, P.BRASS[3])
		"epaulettes":
			Px.rect(fig, 4, 23, 3, 2, P.BRASS[2])
			Px.rect(fig, 17, 23, 3, 2, P.BRASS[1])
			Px.rect(fig, 11, 21, 2, 1, acc)
		"sash":
			for i in 12:
				var sx := 5 + i
				var sy := 22 + i * 5 / 11
				Px.tint(fig, sx, sy, acc)
				Px.tint(fig, sx, sy + 1, acc)
	# chin shadow on the neck, then the head (cel shaded) and ears
	Px.rect(fig, 10, 18, 4, 2, sk[0])
	Px.shaded_ellipse(fig, 11.5, 12.0, 5.6, 6.6, sk, 0, 2, false, 0.7)
	Px.rect(fig, 5, 11, 1, 3, sk[1])
	Px.rect(fig, 17, 11, 1, 3, sk[0])
	# hair layer
	var hl := Px.img(w, h)
	match int(t.hair):
		0:   # short crop
			Px.shaded_ellipse(hl, 11.5, 10.0, 6.2, 5.6, hr, 0, 2, false, 0.4)
			hl.fill_rect(Rect2i(7, 9, 10, 10), CLEAR)
			hl.fill_rect(Rect2i(0, 13, w, 10), CLEAR)
		1:   # side part, fringe swept to one side
			Px.shaded_ellipse(hl, 11.5, 10.0, 6.3, 5.7, hr, 0, 2, false, 0.4)
			hl.fill_rect(Rect2i(7, 10, 10, 9), CLEAR)
			hl.fill_rect(Rect2i(12, 9, 5, 1), CLEAR)
			hl.fill_rect(Rect2i(0, 13, w, 10), CLEAR)
			Px.rect(hl, 9, 5, 1, 3, hr[0])
		2:   # long, falling to the shoulders
			Px.shaded_ellipse(hl, 11.5, 10.5, 6.6, 6.2, hr, 0, 2, false, 0.4)
			Px.rect(hl, 4, 11, 3, 11, hr[1])
			Px.rect(hl, 17, 11, 3, 11, hr[0])
			Px.rect(hl, 4, 11, 1, 10, hr[2])
			hl.fill_rect(Rect2i(7, 9, 10, 10), CLEAR)
		3:   # bun
			Px.shaded_ellipse(hl, 11.5, 10.0, 6.2, 5.6, hr, 0, 2, false, 0.4)
			Px.shaded_ellipse(hl, 11.5, 4.0, 3.2, 2.4, hr, 0, 2, false, 0.4)
			hl.fill_rect(Rect2i(7, 9, 10, 10), CLEAR)
			hl.fill_rect(Rect2i(0, 13, w, 10), CLEAR)
		4:   # receding: sides only
			Px.shaded_ellipse(hl, 11.5, 10.0, 6.2, 5.6, hr, 0, 2, false, 0.4)
			hl.fill_rect(Rect2i(7, 3, 10, 16), CLEAR)
			hl.fill_rect(Rect2i(0, 14, w, 10), CLEAR)
		_:   # curly
			Px.shaded_ellipse(hl, 11.5, 9.6, 6.6, 5.8, hr, 0, 2, false, 0.4)
			for a in 7:
				var ang := PI + float(a) * PI / 6.0
				Px.shaded_ellipse(hl, 11.5 + cos(ang) * 6.2, 9.8 + sin(ang) * 5.4, 1.7, 1.7, hr, 0, 2, false, 0.4)
			hl.fill_rect(Rect2i(7, 10, 10, 9), CLEAR)
			hl.fill_rect(Rect2i(0, 14, w, 10), CLEAR)
	Px.paste(fig, hl, 0, 0)
	# face: eyes, brows, nose shadow (light top-left), mouth, age lines, facial hair, glasses
	var ey := 12
	Px.rect(fig, 9, ey, 1, 2, P.INK)
	Px.rect(fig, 14, ey, 1, 2, P.INK)
	var by := 10 - int(t.brow)
	Px.rect(fig, 8, by, 2, 1, hr[0])
	Px.rect(fig, 14, by, 2, 1, hr[0])
	Px.put(fig, 12, 14, sk[0])
	match int(t.mouth):
		0:
			Px.rect(fig, 10, 16, 3, 1, sk[0])
		1:
			Px.rect(fig, 10, 16, 3, 1, sk[0])
			Px.put(fig, 13, 15, sk[0])
		_:
			Px.put(fig, 10, 15, sk[0])
			Px.rect(fig, 11, 16, 2, 1, sk[0])
			Px.put(fig, 13, 15, sk[0])
	if int(t.age) == 2:
		Px.put(fig, 7, 15, sk[0])
		Px.put(fig, 16, 15, sk[0])
	match int(t.facial):
		3:
			Px.rect(fig, 10, 15, 4, 1, hr[1])
		4:
			for y in range(15, 19):
				for x in range(6, 18):
					if _is_skin(fig.get_pixel(x, y), sk):
						fig.set_pixel(x, y, hr[1] if y < 18 else hr[0])
			Px.rect(fig, 10, 16, 3, 1, hr[0])
	if bool(t.glasses):
		for gx in [9, 14]:
			for p in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(1, 0),
					Vector2i(-1, 1), Vector2i(1, 1), Vector2i(-1, 2), Vector2i(0, 2), Vector2i(1, 2)]:
				Px.put(fig, int(gx) + p.x, ey + p.y, P.METAL[1])
		Px.rect(fig, 11, ey, 2, 1, P.METAL[1])
		Px.put(fig, 9, ey, P.METAL[4])
	match extra:
		"goggles":
			Px.rect(fig, 6, 8, 12, 1, P.LEATHER[1])
			Px.rect(fig, 8, 7, 3, 2, P.BRASS[2])
			Px.rect(fig, 13, 7, 3, 2, P.BRASS[1])
			Px.put(fig, 8, 7, P.METAL[4])
			Px.put(fig, 13, 7, P.METAL[3])
		"cap":
			Px.shaded_ellipse(fig, 11.5, 7.5, 6.4, 3.6, coat, 0, 2, false, 0.4)
			fig.fill_rect(Rect2i(5, 8, 14, 3), CLEAR)
			Px.rect(fig, 5, 8, 14, 1, coat[0])
			Px.put(fig, 11, 5, P.BRASS[3])
	Px.outline(fig, P.INK)
	_clip(fig, Rect2i(2, 2, w - 4, h - 4))
	var im := _frame(w, h)
	Px.paste(im, fig, 0, 0)
	return im

static func cameo_image(seed: int, role: int) -> Image:
	var t := traits(seed, role)
	var o := outfit(role)
	var coat: Array = o[0]
	var sk := _skin(int(t.skin))
	var hr := _hair(int(t.hair_col))
	var fig := Px.img(12, 12)
	Px.shaded_ellipse(fig, 5.5, 13.5, 5.0, 3.8, coat, 0, 2, false, 0.6)
	Px.rect(fig, 5, 10, 2, 1, o[1])
	Px.shaded_ellipse(fig, 5.5, 6.0, 3.0, 3.4, sk, 0, 2, false, 0.7)
	var hl := Px.img(12, 12)
	match int(t.hair):
		2:
			Px.shaded_ellipse(hl, 5.5, 4.8, 3.5, 2.7, hr, 0, 2, false, 0.4)
			Px.rect(hl, 2, 5, 1, 4, hr[1])
			Px.rect(hl, 8, 5, 1, 4, hr[0])
		3:
			Px.shaded_ellipse(hl, 5.5, 4.8, 3.4, 2.6, hr, 0, 2, false, 0.4)
			Px.rect(hl, 5, 1, 2, 1, hr[1])
		4:
			Px.rect(hl, 2, 5, 1, 2, hr[1])
			Px.rect(hl, 8, 5, 1, 2, hr[0])
		_:
			Px.shaded_ellipse(hl, 5.5, 4.8, 3.4, 2.6, hr, 0, 2, false, 0.4)
	hl.fill_rect(Rect2i(3, 6, 6, 5), CLEAR)
	if int(t.hair) != 4:
		hl.fill_rect(Rect2i(4, 5, 4, 1), CLEAR)
	Px.paste(fig, hl, 0, 0)
	if String(o[3]) == "cap":
		Px.rect(fig, 2, 2, 8, 2, coat[1])
		Px.rect(fig, 2, 4, 8, 1, coat[0])
	Px.put(fig, 4, 6, P.INK)
	Px.put(fig, 7, 6, P.INK)
	if int(t.facial) == 4:
		Px.rect(fig, 4, 8, 4, 1, hr[1])
	elif int(t.facial) == 3:
		Px.rect(fig, 4, 7, 4, 1, hr[1])
	if bool(t.glasses):
		Px.put(fig, 5, 6, P.METAL[1])
		Px.put(fig, 6, 6, P.METAL[1])
	Px.outline(fig, P.INK)
	_clip(fig, Rect2i(1, 1, 10, 10))
	var im := _frame(12, 12)
	Px.paste(im, fig, 0, 0)
	return im

# --- Small icons ---------------------------------------------------------------------------------------------

## 5x3 triangle: up (green) or down (red); on_dark = the bright tones for the ticker tape.
static func arrow(up: bool, on_dark: bool) -> ImageTexture:
	var key := "a:%d:%d" % [int(up), int(on_dark)]
	var t := _tex(key)
	if t != null:
		return t
	var c: Color
	if on_dark:
		c = P.STAMINA[3] if up else P.HEALTH[3]
	else:
		c = P.LEAF[2] if up else P.CLOTH_RED[1]
	var im := Px.img(5, 3)
	for r in 3:
		var y := 2 - r if up else r
		Px.rect(im, r, y, 5 - 2 * r, 1, c)
	return _keep(key, im)

## 9x9 stake badge: kind 0 = coin (10 %: dividends + board report), 1 = shield (25 %: blocking), 2 = crown
## (50 %: control). lit = reached (brass / steel), else a pale parchment shape.
static func badge(kind: int, lit: bool) -> ImageTexture:
	var key := "b:%d:%d" % [kind, int(lit)]
	var t := _tex(key)
	if t != null:
		return t
	var im := Px.img(9, 9)
	var gold := [P.BRASS[1], P.BRASS[2], P.BRASS[3]] if lit else [P.PARCHMENT[0], P.PARCHMENT[1], P.PARCHMENT[2]]
	var steel := [P.METAL[1], P.METAL[2], P.METAL[3]] if lit else gold
	match kind:
		0:
			Px.shaded_ellipse(im, 4.5, 4.5, 3.6, 3.6, gold, 0, 2, false, 0.5)
			Px.rect(im, 4, 3, 1, 3, gold[0])
		1:
			for y in range(1, 8):
				var hw := 3 if y < 5 else (2 if y == 5 else (1 if y == 6 else 0))
				for x in range(4 - hw, 5 + hw):
					im.set_pixel(x, y, steel[2] if x < 4 else (steel[1] if x == 4 else steel[0]))
			if lit:
				Px.rect(im, 4, 2, 1, 4, P.ROOF[2])
		_:
			Px.rect(im, 1, 4, 7, 3, gold[1])
			Px.rect(im, 1, 4, 7, 1, gold[2])
			Px.rect(im, 1, 6, 7, 1, gold[0])
			for sx in [1, 4, 7]:
				Px.rect(im, sx, 2 if sx != 4 else 1, 1, 3 if sx != 4 else 3, gold[2])
			Px.rect(im, 2, 3, 1, 1, gold[1])
			Px.rect(im, 6, 3, 1, 1, gold[1])
			if lit:
				Px.put(im, 4, 5, P.ROOF[2])
	Px.outline(im, P.INK if lit else P.PARCHMENT[0])
	return _keep(key, im)

## w x 8 bar: the treasury's stake (brass fill) with notches at 10, 25 and 50 %.
static func stake_bar(bp: int, w: int) -> ImageTexture:
	var b := clampi(bp, 0, 10000)
	var key := "s:%d:%d" % [b, w]
	var t := _tex(key)
	if t != null:
		return t
	var h := 8
	var im := Px.img(w, h)
	im.fill(P.INK)
	Px.rect(im, 1, 1, w - 2, h - 2, P.PARCHMENT[1])
	Px.rect(im, 1, 1, w - 2, 1, P.PARCHMENT[0])
	var fw := (w - 2) * b / 10000
	if fw > 0:
		Px.rect(im, 1, 1, fw, 1, P.BRASS[3])
		Px.rect(im, 1, 2, fw, 3, P.BRASS[2])
		Px.rect(im, 1, 5, fw, 2, P.BRASS[1])
	for m in STAKE_MARKS:
		var x: int = 1 + (w - 2) * int(m) / 10000
		var on := x < 1 + fw
		for y in range(1, h - 1):
			im.set_pixel(x, y, P.BRASS[0] if on else P.PARCHMENT[0])
	return _keep(key, im)

## 1 x 13 strip stretched across the ticker tape: ink edges, brass rails, dark wood.
static func tape_bg() -> ImageTexture:
	var t := _tex("tape")
	if t != null:
		return t
	var rows := [P.INK, P.BRASS[1], P.UI_WOOD[1], P.UI_WOOD[0], P.UI_WOOD[0], P.UI_WOOD[0], P.UI_WOOD[0],
		P.UI_WOOD[0], P.UI_WOOD[0], P.UI_WOOD[0], P.UI_WOOD[0], P.BRASS[0], P.INK]
	var im := Px.img(1, rows.size())
	for y in rows.size():
		im.set_pixel(0, y, rows[y])
	return _keep("tape", im)

## 7x6 requirement mark: a green tick when met, an empty box when not.
static func check(ok: bool) -> ImageTexture:
	var key := "k:%d" % int(ok)
	var t := _tex(key)
	if t != null:
		return t
	var im := Px.img(7, 6)
	if ok:
		for p in [Vector2i(1, 3), Vector2i(2, 4), Vector2i(3, 3), Vector2i(4, 2), Vector2i(5, 1)]:
			im.set_pixel(p.x, p.y, P.LEAF[2])
		im.set_pixel(1, 2, P.LEAF[3])
		im.set_pixel(2, 3, P.LEAF[3])
		Px.outline(im, P.INK)
	else:
		Px.rect(im, 1, 0, 5, 5, P.PARCHMENT[0])
		Px.rect(im, 2, 1, 3, 3, P.PARCHMENT[2])
	return _keep(key, im)

## 32x24 stock exchange hall (columns, pediment, brass coin emblem, steps), for the "not built yet" card.
static func hall() -> ImageTexture:
	var t := _tex("hall")
	if t != null:
		return t
	var im := Px.img(32, 24)
	Px.poly(im, PackedVector2Array([Vector2(3, 8), Vector2(16, 1), Vector2(29, 8)]), P.STONE[3])
	Px.poly(im, PackedVector2Array([Vector2(16, 1), Vector2(29, 8), Vector2(16, 8)]), P.STONE[2])
	Px.rect(im, 3, 8, 26, 2, P.STONE[2])
	Px.rect(im, 3, 8, 26, 1, P.STONE[4])
	for i in 4:
		var cx := 6 + i * 6
		Px.rect(im, cx, 10, 3, 9, P.STONE[2])
		Px.rect(im, cx, 10, 1, 9, P.STONE[4])
		Px.rect(im, cx + 2, 10, 1, 9, P.STONE[1])
	for i in 3:
		Px.rect(im, 9 + i * 6, 10, 3, 9, P.STONE[0])
	Px.rect(im, 2, 19, 28, 2, P.STONE[2])
	Px.rect(im, 2, 19, 28, 1, P.STONE[3])
	Px.rect(im, 1, 21, 30, 2, P.STONE[1])
	Px.shaded_ellipse(im, 16.0, 5.6, 1.8, 1.8, [P.BRASS[1], P.BRASS[2], P.BRASS[3]], 0, 2, false, 0.5)
	Px.outline(im, P.INK)
	return _keep("hall", im)
