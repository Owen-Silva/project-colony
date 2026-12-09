extends RefCounted
## Menu-bar icons for the HUD: the 1-9 bar at the bottom centre that opens the game's menus
## (build, command, map, people, tech, economy, trade, army, more). One 16x16 icon per menu.
##
## Style = game/art/recipes/icons.gd: the icons sit in parchment slot wells at 2-3x, so they must
## read at 32-48 screen px: bold silhouettes, ONE INK outline round the whole icon (Px.outline),
## INK_SOFT seams where one part overlaps another (_layer), cel shading lit from the top-left
## (Px.LIGHT, 3-4 tones per material from game/art/palette.gd ramps). Art stays inside pixels
## 1..14 so the outline fits in the 16x16 cell. Deterministic: no randomness anywhere.
##
## API (static; use via `const MenuIcons = preload("res://game/art/menu_icons.gd")`):
##   IDS                 the 9 ids in bar order
##   image(id) -> Image  a fresh 16x16 RGBA8 image (unknown id = an empty image)
##   sheet() -> Image    all 9 side by side, 144x16, IDS order
##   texture(id)         an AtlasTexture into ONE ImageTexture of sheet(), built once on the first
##                       call and cached (static), so the whole bar batches on one texture;
##                       unknown id = null. The AtlasTextures themselves are cached per id too.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const N := 16
const IDS := ["build", "command", "map", "people", "tech", "economy", "trade", "army", "more"]
## Icons outside the default bar (a mod or world rule re-registers a slot with them). Not in sheet(); texture()
## gives each its own cached 16x16 ImageTexture. lane cit-ui2: "government" = slot 6 in a citizens world.
const EXTRA_IDS := ["government"]

static var _sheet_tex: ImageTexture = null
static var _atlas := {}

# --- API -------------------------------------------------------------------------------------------

static func image(id: String) -> Image:
	var im: Image
	match id:
		"build": im = _build()
		"command": im = _command()
		"map": im = _map()
		"people": im = _people()
		"tech": im = _tech()
		"economy": im = _economy()
		"trade": im = _trade()
		"army": im = _army()
		"more": im = _more()
		"government": im = _government()
		_: return Px.img(N, N)
	_clip(im)
	Px.outline(im, P.INK)
	return im

static func sheet() -> Image:
	var out := Px.img(N * IDS.size(), N)
	for i in IDS.size():
		Px.paste(out, image(IDS[i]), i * N, 0)
	return out

static func texture(id: String) -> Texture2D:
	var i := IDS.find(id)
	if _atlas.has(id):
		return _atlas[id]
	if i < 0:
		if not EXTRA_IDS.has(id):
			return null
		_atlas[id] = ImageTexture.create_from_image(image(id))
		return _atlas[id]
	if _sheet_tex == null:
		_sheet_tex = ImageTexture.create_from_image(sheet())
	var at := AtlasTexture.new()
	at.atlas = _sheet_tex
	at.region = Rect2(i * N, 0, N, N)
	at.filter_clip = true
	_atlas[id] = at
	return at

# --- Helpers (same rules as recipes/icons.gd) ------------------------------------------------------

static func _pts(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, a.size(), 2):
		out.append(Vector2(a[i], a[i + 1]))
	return out

## Clear the 1 px border so the outline always fits inside the cell.
static func _clip(im: Image) -> void:
	for k in N:
		im.set_pixel(k, 0, Color(0, 0, 0, 0))
		im.set_pixel(k, N - 1, Color(0, 0, 0, 0))
		im.set_pixel(0, k, Color(0, 0, 0, 0))
		im.set_pixel(N - 1, k, Color(0, 0, 0, 0))

## Paste `src` over `dst`; where src's edge meets pixels dst already has, draw an INK_SOFT seam.
static func _layer(dst: Image, src: Image) -> void:
	var u := src.get_used_rect().grow(1).intersection(Rect2i(0, 0, N, N))
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			var c := src.get_pixel(x, y)
			if c.a > 0.5:
				dst.set_pixel(x, y, c)
			elif dst.get_pixel(x, y).a > 0.5 and (Px.get_a(src, x - 1, y) > 0.5 \
					or Px.get_a(src, x + 1, y) > 0.5 or Px.get_a(src, x, y - 1) > 0.5 \
					or Px.get_a(src, x, y + 1) > 0.5):
				dst.set_pixel(x, y, P.INK_SOFT)

## Cel-shade every opaque pixel of a layer as a pseudo-sphere fitted to its bounding box.
static func _shade(im: Image, ramp: Array, lo: int = 0, hi: int = -1, flat: float = 0.35) -> void:
	if hi < 0:
		hi = ramp.size() - 1
	var u := im.get_used_rect()
	if u.size.x <= 0:
		return
	var cx := u.position.x + u.size.x / 2.0
	var cy := u.position.y + u.size.y / 2.0
	var rx := maxf(u.size.x / 2.0, 0.5)
	var ry := maxf(u.size.y / 2.0, 0.5)
	var l := Px.LIGHT.normalized()
	var steps := hi - lo + 1
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			if im.get_pixel(x, y).a < 0.5:
				continue
			var nx := (x + 0.5 - cx) / rx
			var ny := (y + 0.5 - cy) / ry
			var r2 := minf(nx * nx + ny * ny, 1.0)
			var n := Vector3(nx, ny, sqrt(1.0 - r2) + flat).normalized()
			var sh := clampf((n.dot(l) + 0.15) / 1.15, 0.0, 0.999)
			im.set_pixel(x, y, ramp[clampi(lo + int(sh * steps), lo, hi)])

## A straight bar from a to b, half-width ha at a and hb at b (tools, blades, handles).
static func _bar(a: Vector2, b: Vector2, ha: float, hb: float = -1.0) -> PackedVector2Array:
	if hb < 0.0:
		hb = ha
	var d := (b - a).normalized()
	var n := Vector2(-d.y, d.x)
	return PackedVector2Array([a + n * ha, b + n * hb, b - n * hb, a - n * ha])

## A cog: `teeth` square teeth round a disc, cel-shaded, with a dark hub.
static func _gear(cx: float, cy: float, r: float, teeth: int, ramp: Array) -> Image:
	var im := Px.img(N, N)
	var pts := PackedVector2Array()
	for k in teeth:
		var a := TAU * k / teeth
		var w := PI / teeth * 0.55
		pts.append(Vector2(cx + cos(a - w * 1.6) * (r - 1.2), cy + sin(a - w * 1.6) * (r - 1.2)))
		pts.append(Vector2(cx + cos(a - w) * r, cy + sin(a - w) * r))
		pts.append(Vector2(cx + cos(a + w) * r, cy + sin(a + w) * r))
		pts.append(Vector2(cx + cos(a + w * 1.6) * (r - 1.2), cy + sin(a + w * 1.6) * (r - 1.2)))
	Px.poly(im, pts, ramp[2])
	_shade(im, ramp, 1, 3)
	Px.ellipse(im, cx, cy, 0.9, 0.9, P.INK_SOFT)
	return im

# --- Icons -----------------------------------------------------------------------------------------

## Build: a hammer crossed over a handsaw (saw: wooden D-grip on the left, toothed blade to the right).
static func _build() -> Image:
	var im := Px.img(N, N)
	var saw := Px.img(N, N)
	Px.poly(saw, _pts([5, 6.5, 15, 9, 15, 11, 5, 11]), P.METAL[2])
	_shade(saw, P.METAL, 1, 3)
	for x in range(6, 15, 2):
		Px.put(saw, x, 11, P.METAL[1])
	Px.line(saw, 5, 7, 14, 9, P.METAL[4])
	_layer(im, saw)
	var grip := Px.img(N, N)
	Px.poly(grip, _pts([1, 7, 5, 6, 6, 13, 1, 13]), P.WOOD[3])
	_shade(grip, P.WOOD, 1, 4)
	grip.set_pixel(3, 9, Color(0, 0, 0, 0))
	grip.set_pixel(3, 10, Color(0, 0, 0, 0))
	_layer(im, grip)
	var shaft := Px.img(N, N)
	Px.poly(shaft, _bar(Vector2(5.5, 4.5), Vector2(14.5, 14.5), 1.0), P.WOOD[3])
	_shade(shaft, P.WOOD, 2, 4)
	_layer(im, shaft)
	var head := Px.img(N, N)
	Px.poly(head, _bar(Vector2(1.6, 6.4), Vector2(8.4, 0.6), 1.9), P.METAL[2])
	_shade(head, P.METAL, 1, 4)
	_layer(im, head)
	return im

## Command: a red banner with a swallowtail on a wooden pole, brass finial and emblem.
static func _command() -> Image:
	var im := Px.img(N, N)
	var pole := Px.img(N, N)
	Px.rect(pole, 2, 3, 2, 12, P.WOOD[2])
	Px.rect(pole, 2, 3, 1, 12, P.WOOD[4])
	_layer(im, pole)
	var flag := Px.img(N, N)
	Px.poly(flag, _pts([4, 3, 15, 4, 11.5, 7.5, 15, 11, 4, 10]), P.CLOTH_RED[2])
	_shade(flag, P.CLOTH_RED, 1, 3)
	Px.rect(flag, 4, 3, 1, 7, P.CLOTH_RED[1])
	# a fold in the cloth
	Px.line(flag, 9, 4, 9, 9, P.CLOTH_RED[1])
	Px.line(flag, 8, 4, 8, 9, P.CLOTH_RED[3])
	# brass emblem
	Px.rect(flag, 5, 5, 2, 2, P.BRASS[3])
	Px.put(flag, 5, 5, P.BRASS[4])
	Px.put(flag, 6, 6, P.BRASS[1])
	_layer(im, flag)
	var top := Px.img(N, N)
	Px.shaded_ellipse(top, 3.0, 2.5, 1.6, 1.6, P.BRASS, 1, 4)
	_layer(im, top)
	return im

## Map: a three-panel folded parchment map with a dashed red route ending in an X.
static func _map() -> Image:
	var im := Px.img(N, N)
	Px.poly(im, _pts([1, 3, 6, 2, 6, 12, 1, 13]), P.PARCHMENT[3])
	Px.poly(im, _pts([6, 2, 10, 3, 10, 13, 6, 12]), P.PARCHMENT[1])
	Px.poly(im, _pts([10, 3, 15, 2, 15, 12, 10, 13]), P.PARCHMENT[2])
	Px.edge_light(im, Color(0, 0, 0, 0), P.PARCHMENT[0])
	# a little green land patch on the far panel
	Px.rect(im, 11, 9, 2, 2, P.LEAF[3])
	Px.put(im, 12, 10, P.LEAF[2])
	# dashed route
	for p in [Vector2i(2, 11), Vector2i(3, 10), Vector2i(4, 8), Vector2i(5, 7), Vector2i(7, 7),
			Vector2i(8, 8), Vector2i(9, 9)]:
		Px.put(im, p.x, p.y, P.CLOTH_RED[2])
	# X marks the spot
	for p in [Vector2i(10, 4), Vector2i(12, 4), Vector2i(11, 5), Vector2i(10, 6), Vector2i(12, 6)]:
		Px.put(im, p.x, p.y, P.CLOTH_RED[1])
	Px.put(im, 13, 5, P.CLOTH_RED[2])
	return im

## One colonist: teal shoulders, skin head, dark hair cap.
static func _person(cx: float, hy: float, hr: float, by: float, brx: float, bry: float,
		lo: int, hi: int) -> Image:
	var im := Px.img(N, N)
	Px.shaded_ellipse(im, cx, by, brx, bry, P.CLOTH_TEAL, lo, hi)
	var head := Px.img(N, N)
	Px.shaded_ellipse(head, cx, hy, hr, hr, P.SKIN, 1, 3)
	# hair: the top row, plus the outer pixels of the next row
	var u := head.get_used_rect()
	for y in range(u.position.y, u.position.y + 2):
		for x in range(u.position.x, u.end.x):
			var edge := Px.get_a(head, x - 1, y) < 0.5 or Px.get_a(head, x + 1, y) < 0.5
			if y == u.position.y or edge:
				Px.tint(head, x, y, P.HAIR[1] if x >= cx else P.HAIR[2])
	_layer(im, head)
	return im

## People: three colonists, the front one bigger.
static func _people() -> Image:
	var im := Px.img(N, N)
	_layer(im, _person(3.5, 5.0, 2.3, 12.5, 3.1, 5.2, 0, 2))
	_layer(im, _person(12.5, 5.0, 2.3, 12.5, 3.1, 5.2, 0, 2))
	_layer(im, _person(8.0, 5.5, 2.9, 14.0, 4.6, 5.6, 1, 3))
	return im

## Tech: a glass flask of glowing green tonic with bubbles, a brass cog behind it.
static func _tech() -> Image:
	var im := Px.img(N, N)
	_layer(im, _gear(11.0, 4.6, 3.6, 6, P.BRASS))
	var glass := Px.img(N, N)
	Px.rect(glass, 5, 1, 5, 1, P.ICE[2])
	Px.rect(glass, 6, 2, 3, 4, P.ICE[2])
	Px.poly(glass, _pts([6, 6, 9, 6, 13.5, 13, 12.5, 14, 2.5, 14, 1.5, 13]), P.ICE[2])
	_shade(glass, P.ICE, 1, 3)
	# liquid
	var liq := Px.img(N, N)
	Px.poly(liq, _pts([3.9, 9, 11.1, 9, 13.5, 13, 12.5, 14, 2.5, 14, 1.5, 13]), P.STAMINA[2])
	_shade(liq, P.STAMINA, 1, 3)
	Px.rect(liq, 4, 9, 7, 1, P.STAMINA[3])
	Px.put(liq, 6, 11, P.WHITE)
	Px.put(liq, 9, 12, P.STAMINA[3])
	Px.put(liq, 8, 10, P.WHITE)
	var u := liq.get_used_rect()
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			if liq.get_pixel(x, y).a > 0.5:
				glass.set_pixel(x, y, liq.get_pixel(x, y))
	# glass glint
	Px.put(glass, 6, 3, P.WHITE)
	Px.put(glass, 6, 4, P.WHITE)
	Px.put(glass, 4, 8, P.WHITE)
	_layer(im, glass)
	return im

## One coin seen from above-front: a dark rim band under a lit face.
static func _coin(cx: float, ty: float) -> Image:
	var im := Px.img(N, N)
	Px.ellipse(im, cx, ty + 1.0, 4.5, 1.7, P.BRASS[1])
	Px.ellipse(im, cx, ty, 4.5, 1.7, P.BRASS[3])
	Px.ellipse(im, cx - 0.8, ty - 0.3, 2.4, 0.9, P.BRASS[4])
	return im

## Economy: a stack of gold coins with one big coin standing in front.
static func _economy() -> Image:
	var im := Px.img(N, N)
	for k in 4:
		_layer(im, _coin(6.0, 11.5 - k * 2.0))
	var face := Px.img(N, N)
	Px.shaded_ellipse(face, 11.0, 10.5, 3.6, 3.6, P.BRASS, 1, 4)
	Px.ellipse(face, 11.5, 11.0, 2.0, 2.0, P.BRASS[2])
	Px.ellipse(face, 11.0, 10.5, 2.0, 2.0, P.BRASS[3])
	Px.rect(face, 11, 9, 1, 3, P.BRASS[1])
	_layer(im, face)
	return im

## Government (citizens worlds): a stone town hall: pediment with a brass seal, three columns on a dark
## porch, two steps. The coin stack stays Economy's.
static func _government() -> Image:
	var im := Px.img(N, N)
	var porch := Px.img(N, N)
	Px.rect(porch, 3, 7, 10, 5, P.STONE[0])
	_layer(im, porch)
	var cols := Px.img(N, N)
	for x0 in [3, 7, 11]:
		Px.rect(cols, x0, 7, 2, 5, P.STONE[2])
		Px.rect(cols, x0, 7, 1, 5, P.STONE[4])
	_layer(im, cols)
	var base := Px.img(N, N)
	Px.rect(base, 2, 12, 12, 1, P.STONE[3])
	Px.rect(base, 1, 13, 14, 1, P.STONE[2])
	Px.rect(base, 1, 14, 14, 1, P.STONE[1])
	_layer(im, base)
	var top := Px.img(N, N)
	Px.poly(top, _pts([1, 6, 8, 1.5, 15, 6]), P.STONE[3])
	_shade(top, P.STONE, 2, 4)
	Px.rect(top, 1, 6, 14, 1, P.STONE[2])
	Px.rect(top, 2, 6, 12, 1, P.STONE[3])
	_layer(im, top)
	var seal := Px.img(N, N)
	Px.shaded_ellipse(seal, 8.0, 4.4, 1.4, 1.2, P.BRASS, 1, 4)
	_layer(im, seal)
	return im

## Trade: a balance scale: wooden post and foot, metal beam, brass pans, brass knob.
static func _trade() -> Image:
	var im := Px.img(N, N)
	var post := Px.img(N, N)
	Px.rect(post, 7, 4, 2, 9, P.WOOD[2])
	Px.rect(post, 7, 4, 1, 9, P.WOOD[3])
	Px.rect(post, 5, 12, 6, 1, P.WOOD[3])
	Px.rect(post, 4, 13, 8, 1, P.WOOD[1])
	Px.rect(post, 5, 13, 5, 1, P.WOOD[2])
	_layer(im, post)
	var beam := Px.img(N, N)
	Px.rect(beam, 1, 4, 14, 1, P.METAL[3])
	Px.rect(beam, 1, 5, 14, 1, P.METAL[1])
	Px.line(beam, 3, 6, 3, 8, P.METAL[2])
	Px.line(beam, 12, 6, 12, 8, P.METAL[2])
	_layer(im, beam)
	for cx in [3, 12]:
		var pan := Px.img(N, N)
		Px.rect(pan, cx - 2, 9, 5, 1, P.BRASS[3])
		Px.rect(pan, cx - 2, 10, 5, 1, P.BRASS[2])
		Px.rect(pan, cx - 1, 11, 3, 1, P.BRASS[1])
		Px.put(pan, cx - 2, 9, P.BRASS[4])
		_layer(im, pan)
	var knob := Px.img(N, N)
	Px.shaded_ellipse(knob, 8.0, 2.5, 1.6, 1.6, P.BRASS, 1, 4)
	_layer(im, knob)
	return im

## One sword: pommel at (hx, hy), blade up to the tip at (tx, ty); lit edge on the light side.
static func _sword(hx: float, hy: float, tx: float, ty: float) -> Image:
	var im := Px.img(N, N)
	var h := Vector2(hx, hy)
	var t := Vector2(tx, ty)
	var d := (t - h).normalized()
	var n := Vector2(-d.y, d.x)
	var g := h + d * 3.0
	var blade := Px.img(N, N)
	Px.poly(blade, _bar(g, t, 1.2, 0.6), P.METAL[2])
	_shade(blade, P.METAL, 1, 3)
	var m0 := g + d * 1.0
	var m1 := t - d * 1.5
	Px.line(blade, roundi(m0.x - 0.5), roundi(m0.y - 0.5), roundi(m1.x - 0.5), roundi(m1.y - 0.5), P.METAL[4])
	_layer(im, blade)
	var grip := Px.img(N, N)
	Px.poly(grip, _bar(h, g, 0.75), P.LEATHER[2])
	_shade(grip, P.LEATHER, 1, 3)
	_layer(im, grip)
	var guard := Px.img(N, N)
	Px.poly(guard, _bar(g + n * 2.7, g - n * 2.7, 0.85), P.BRASS[2])
	_shade(guard, P.BRASS, 1, 4)
	_layer(im, guard)
	return im

## Army: two crossed swords (steel blades, brass guards, leather grips).
static func _army() -> Image:
	var im := Px.img(N, N)
	_layer(im, _sword(13.5, 13.5, 1.8, 1.8))
	_layer(im, _sword(2.5, 13.5, 14.2, 1.8))
	return im

## More: three round pewter studs in a row ("more / options").
static func _more() -> Image:
	var im := Px.img(N, N)
	for cx in [3.0, 8.0, 13.0]:
		var dot := Px.img(N, N)
		Px.shaded_ellipse(dot, cx, 8.0, 1.95, 1.95, P.METAL, 1, 4)
		_layer(im, dot)
	return im
