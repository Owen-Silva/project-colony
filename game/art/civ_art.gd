extends RefCounted
## Other civilizations' art (lane civs, 2026-12-05): one sprite atlas per art style (CD.STYLES).
## Humans (timber, stone, brick, adobe) differ by building material and roof form; aliens (hive, crystal,
## spore) by shape and material (chitin pods/domes/termite spires, faceted crystal, fungal caps on stalks).
## House style (palette.gd header): 32 px per tile, 1 px INK outline round every part (so parts get the
## Tiny-Swords internal part lines), light from the top-left, 3-4 tone hue-shifted cel ramps, SHADOW.
##
## Contract
##   build_style(style) -> {"image": Image (RGBA8 atlas, mipmaps), "sprites": {name: {"rect": Rect2i (atlas),
##     "origin": Vector2i, "windows": [Rect2i], "smoke": [Vector2i], "lights": [Vector2i]}}, "glow": Image
##     (same layout: only the glass / flame pixels of the window rects and fire boxes), "ms": float}
##     Pure + deterministic (Image only, own integer hashing): safe on a worker thread.
##   get_style(style) -> the same dict + "tex" / "gtex": ImageTexture (mipmapped); main-thread cache, lazy.
##   origin / windows / smoke / lights are sprite-local px (the sprite rect's top-left = (0, 0)).
## Names (every style has all of them):
##   "<role>/<tech>"  every CD.ROLES role x tech 0..CD.TECH_MAX. Footprint = CD.ROLE_SIZE[role] tiles;
##                    origin = bottom-centre of the footprint; roofs/spires rise above; soft shadow baked in.
##   "wall/<k>/h|v|post"  k = 1..CD.WALL_KINDS (fence, palisade, stone wall, great wall). One tile each,
##                    origin = bottom-centre of the tile. The wall runs along the tile's centre line:
##                    h = 32 px wide, tiles seamlessly side by side (columns 0-15 / 16-31 are the W / E
##                    half: draw a half where a run ends at a post); v = narrow, its strip covers the
##                    tile's 32 rows raised by the wall height plus the end face below (the next tile
##                    south covers that face), so runs tile seamlessly; post = pillar centred on the tile.
##   "prop/<p>"       every CD.PROPS prop, 1 tile, origin bottom-centre.
##   "ground/road|road2|plaza|field/0|field/1|field/2"  32x32 tileable, origin (0, 0); the atlas
##                    gutter round them repeats the tile (mipmaps stay seamless).
##   "person/<v>/<f>" v 0..2 variants, f 0..1 walk frames, ~13x20, facing right, origin = feet.
## Lane civs2 (shrinking towns, fallen civs; windows / smoke / lights always empty):
##   "<role>/<tech>/a"  ABANDONED "<role>/<tech>": same size and origin (swapped in pixel for pixel), darker and
##                    greyer, glass dark (humans: boarded; aliens: dead, cracked), doors boarded / sealed,
##                    holes in the roof (aliens: punctures and cracks), fires out.
##   "<role>/<tech>/r"  RUIN of it after the civ fell: same footprint and origin convention, roofless broken
##                    walls of the tier's materials (rectangular buildings: floor, back + side wall stubs),
##                    rubble, fallen beams; aliens: cracked husks / shattered shards / rotted caps.
##   "wall/<k>/hr|vr|postr|rubble"  broken h tile (full-height ends: meets an intact h cleanly), v tile
##                    breached at its south end (end face + rubble), post stub, 1-tile heap of the wall.
##   "prop/rubble"    1 tile debris heap of the style's main material (where a ruin's prop stood).
## Lane ruins (lazy derelict art): the names above marked civs2 are NOT in build_style's atlas any more. They
## live in a separate, much smaller "derelict set" per (style, tech), built only when a settlement of that
## style and tech first needs one (it shrank or fell), from the live atlas, on the same worker path:
##   build_derelict(style, tech, live) -> same dict shape as build_style (own atlas "image", "sprites", "ms",
##     + "tech"); live = build_style(style)'s dict (its "image" + "sprites": the tech's buildings, walls,
##     props and ground tiles are cut back out of the live atlas, so nothing is drawn twice). Pure: worker-safe.
##   get_derelict(style, tech) -> + "tex"; main-thread cache (_dcache, key style * 8 + tech), lazy.
## A derelict set holds, for its tech t only:
##   "<role>/<t>/a"     abandoned (as above);
##   "<role>/<t>/r<v>"  v < RUIN_SHAPES: ruin collapse shapes of the building (as "/r" above; each its own
##                    break: missing roof, broken walls, stones / timber scattered, weeds and saplings);
##   "<role>/<t>/rb<v>" v < RUIN_BURNT: burned ruins (darker scorch, charred timber);
##   "wall/<k>/hr|vr|postr|rubble", "prop/rubble" (as above);
##   "prop/debris/<v>"  v < DEBRIS_N: scattered stones / timber / broken goods on a street, 1 tile, origin
##                    bottom-centre (low: lies on the ground);
##   "prop/weeds/<v>"   v < WEEDS_N: weeds, a bush, a young tree growing through a street, 1 tile, origin
##                    bottom-centre;
##   "ground/<g>/w<v>", "ground/<g>/o<v>"  g = road | road2 | plaza, v < WEAR_N: worn street tiles (cracks,
##                    gaps where the paving is gone (transparent: the terrain shows), grass in the joints,
##                    grit) and overgrown ones (mostly grass, a few stones of the paving left); 32x32, origin
##                    (0, 0), same convention as the live ground tiles.
## civ_layer picks every variant from the settlement / building / tile id (Px.hash3): the same world always
## looks the same.

const CD = preload("res://sim/civs/civ_defs.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const CW := 140          # building canvas (fits the 4x3 hall + margins); sprites are cropped afterwards
const CH := 200
const GB := 191          # ground line on the building canvas = the footprint's bottom row
const ML := 6            # footprint left edge on the building canvas
const PAD := 4           # atlas gutter (mipmaps never bleed between sprites)
const SEED := 4219
## Roof materials (their tone shifts per building, hashed from role + tech: no two neighbours alike).
const ROOF_KINDS := ["thatch", "reed", "slate", "tile", "shingle", "dshingle", "turf", "hide"]
const ROOF_TONE := [0, -1, 0, 1]
const CLEAR := Color(0, 0, 0, 0)

# --- Extra ramps (dark -> light, hue-shifted like palette.gd) --------------------------------------
const SLATE := [Color("#1f2438"), Color("#323b57"), Color("#4b5878"), Color("#6f83a3"), Color("#a6bad0")]
const BRICK := [Color("#3d1a2b"), Color("#6c2932"), Color("#9a3c37"), Color("#c25a44"), Color("#e08a62")]
const TERRA := [Color("#4d2130"), Color("#8a3b2e"), Color("#c4643a"), Color("#e8914c"), Color("#f8c07c")]
const MUD := [Color("#4a2628"), Color("#7a3f34"), Color("#a86046"), Color("#cc8b5e"), Color("#e8b483")]
const ADOBE := [Color("#6b4334"), Color("#a26a4b"), Color("#cf9a66"), Color("#e9c189"), Color("#f8e2b2")]
const WASH := [Color("#7d7488"), Color("#b5adb4"), Color("#e2d9cc"), Color("#faf3e4"), Color("#fffbf2")]
const HIDE := [Color("#4a2c2c"), Color("#7b5039"), Color("#a97b52"), Color("#d2a772"), Color("#eed39e")]
const WSTONE := [Color("#3b3445"), Color("#5f5862"), Color("#8a827f"), Color("#b3a99c"), Color("#d8cfbe")]
const TEAL := [Color("#163448"), Color("#1f5a72"), Color("#2f8a98"), Color("#5cc0b8"), Color("#a8e8d2")]
const GREEN := [Color("#1e3a34"), Color("#2c5a3a"), Color("#3f7e3e"), Color("#5fa24a"), Color("#9ccc5a")]
const CHITIN := [Color("#1b1030"), Color("#352052"), Color("#55357e"), Color("#8a5bc4"), Color("#bb98e8")]
const CHITIN_GLOW := [Color("#2f6a2a"), Color("#6fc040"), Color("#b6f060"), Color("#efffb0")]
const CRYSTAL := [Color("#15384f"), Color("#1d6580"), Color("#2e9fb0"), Color("#4fd1d9"), Color("#a6f2ee"), Color("#effffb")]
const CRYSTAL_GLOW := [Color("#2e8fb0"), Color("#6fe3ec"), Color("#c4fbf8"), Color("#ffffff")]
const ROCK := [Color("#231f33"), Color("#3a3350"), Color("#574d6a"), Color("#7a6e88"), Color("#a596a8")]
const CAP := [Color("#55201f"), Color("#93441f"), Color("#c46f26"), Color("#e0a030"), Color("#f6d277")]
const STALK := [Color("#5e4f58"), Color("#9a8a85"), Color("#cdbfa8"), Color("#efe5cd"), Color("#fffaea")]
const SPORE_GLOW := [Color("#8a5a8a"), Color("#e07ab0"), Color("#ffb0d8"), Color("#ffe8f4")]

# --- Lane ruins: derelict set variant counts (civ_layer reads these) -------------------------------------
const RUIN_SHAPES := 3   # "<role>/<tech>/r<v>"
const RUIN_BURNT := 2    # "<role>/<tech>/rb<v>"
const DEBRIS_N := 4      # "prop/debris/<v>"
const WEEDS_N := 4       # "prop/weeds/<v>"
const WEAR_N := 3        # "ground/<road|road2|plaza>/w<v>" and "/o<v>"

static var _cache := {}
static var _dcache := {}     # style * 8 + tech -> build_derelict dict + "tex" (main-thread cache)

## Main-thread cache: the style's atlas as an ImageTexture plus build_style()'s dict. Lazy.
static func get_style(style: int) -> Dictionary:
	if _cache.has(style):
		return _cache[style]
	var d := build_style(style)
	d["tex"] = ImageTexture.create_from_image(d["image"])
	d["gtex"] = ImageTexture.create_from_image(d["glow"])
	_cache[style] = d
	return d

## Pure: builds every sprite of one style into one mipmapped atlas (see the header for the contract).
static func build_style(style: int) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var c := _ctx(style)
	_buildings(c)
	_walls(c)
	_props(c)
	_grounds(c)
	_people(c)
	var out := _pack(c)
	out["ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	return out

## Main-thread cache of a derelict set (lazy; builds the style's live art first if needed).
static func get_derelict(style: int, tech: int) -> Dictionary:
	var key := style * 8 + tech
	if _dcache.has(key):
		return _dcache[key]
	var d := build_derelict(style, tech, get_style(style))
	d["tex"] = ImageTexture.create_from_image(d["image"])
	_dcache[key] = d
	return d

## The derelict set of `style` at `tech` (header): the tech's live buildings, every wall, prop and ground
## tile are cut back out of the live atlas (`live` = build_style(style)'s dict, read only), the derelict
## recipes run on them, and only the derelict sprites are packed. Pure + deterministic: worker-safe.
static func build_derelict(style: int, tech: int, live: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var c := _ctx(style)
	tech = clampi(tech, 0, CD.TECH_MAX)
	var atlas: Image = live["image"]
	var src: Dictionary = live["sprites"]
	var tag := "/%d" % tech
	var seeded := PackedStringArray()
	for n: String in src:
		var slash := n.find("/")
		var head := n.substr(0, slash)
		if head == "person" or (CD.ROLE_SIZE.has(head) and n.substr(slash) != tag):
			continue
		var e: Dictionary = src[n]
		var r: Rect2i = e["rect"]
		var img := Image.create_empty(r.size.x, r.size.y, false, Image.FORMAT_RGBA8)
		img.blit_rect(atlas, r, Vector2i.ZERO)
		c["out"][n] = {"img": img, "origin": e["origin"], "windows": e["windows"], "smoke": e["smoke"],
			"lights": e["lights"], "doors": e.get("doors", []), "fires": e.get("fires", [])}
		seeded.append(n)
	_derelict_set(c, tech)
	for n in seeded:
		c["out"].erase(n)
		c["ground"].erase(n)
	var out := _pack(c)
	out["tech"] = tech
	out["ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	return out

# --- Context ------------------------------------------------------------------------------------------

static func _ctx(style: int) -> Dictionary:
	var st: Dictionary = CD.STYLES[clampi(style, 0, CD.STYLES.size() - 1)]
	return {
		"s": style, "id": st["id"], "alien": st["species"] == "alien", "seed": SEED + style * 7919,
		"acc": _ramp_from(int(st["map"])),
		"im": Px.img(CW, CH), "sl": _filled(BIG), "sr": _filled(-BIG), "sy": [BIG, -1] as Array[int],
		"bb": Rect2i(), "pats": {},
		"win": [], "smoke": [], "lights": [], "doors": [], "fires": [], "out": {}, "ground": {},
	}

static func _filled(v: int) -> Array[int]:
	var a: Array[int] = []
	a.resize(CH)
	a.fill(v)
	return a

## 4-tone accent ramp from a 0xRRGGBB colour: darker tones lean cool (purple), lighter ones warm.
static func _ramp_from(hex: int) -> Array:
	var b := Color8((hex >> 16) & 255, (hex >> 8) & 255, hex & 255)
	var out := []
	for k in [-2, -1, 0, 1]:
		var h := b.h
		var s := b.s
		var v := b.v
		if k < 0:
			h = _hue_toward(h, 0.75, 0.05 * -k)
			v *= 1.0 + 0.24 * k
			s = minf(s * (1.0 - 0.06 * k), 1.0)
		elif k > 0:
			h = _hue_toward(h, 0.14, 0.04)
			v = minf(v * 1.2, 1.0)
			s *= 0.78
		out.append(Color.from_hsv(h, s, v))
	return out

static func _hue_toward(h: float, target: float, amt: float) -> float:
	var d := fposmod(target - h + 0.5, 1.0) - 0.5
	return fposmod(h + clampf(d, -amt, amt), 1.0)

## Own string hash (Godot's hash() may change between versions).
static func _sh(s: String) -> int:
	var h := 7
	for i in s.length():
		h = (h * 31 + s.unicode_at(i)) & 0xffffff
	return h

static func _hv(c: Dictionary, a: int, b: int = 0) -> int:
	return Px.hash3(a, b, c["seed"])

# --- Canvas primitives (all draw on c.im and grow the sprite bounds c.bb) ---------------------------------

static func _grow(c: Dictionary, r: Rect2i) -> void:
	var b: Rect2i = c["bb"]
	c["bb"] = r if b.size.x <= 0 else b.merge(r)

static func _r(c: Dictionary, x: int, y: int, w: int, h: int, col: Color) -> void:
	if w > 0 and h > 0:
		c["im"].fill_rect(Rect2i(x, y, w, h), col)
		_grow(c, Rect2i(x, y, w, h))

## Rect with a 1 px INK outline (4-neighbour, like Px.outline).
static func _ri(c: Dictionary, x: int, y: int, w: int, h: int, col: Color) -> void:
	_r(c, x - 1, y, w + 2, h, P.INK)
	_r(c, x, y - 1, w, h + 2, P.INK)
	_r(c, x, y, w, h, col)

static func _px(c: Dictionary, x: int, y: int, col: Color) -> void:
	_r(c, x, y, 1, 1, col)

## Line of width w (w > 1 = a parallelogram), one fill per row.
static func _ln(c: Dictionary, x0: int, y0: int, x1: int, y1: int, col: Color, w: int = 1) -> void:
	_mline(c, x0, y0, x1, y1, w)
	_paint(c, col, 0, false)

static func _mline(c: Dictionary, x0: int, y0: int, x1: int, y1: int, w: int = 1) -> void:
	var L: Array[int] = c["sl"]
	var R: Array[int] = c["sr"]
	var Y: Array[int] = c["sy"]
	if y0 > y1:
		var t := x0
		x0 = x1
		x1 = t
		t = y0
		y0 = y1
		y1 = t
	var h0 := (w - 1) / 2
	var dx := x1 - x0
	var dy := y1 - y0
	var steep := absi(dx) <= dy
	var ya := maxi(y0 - h0, 0)
	var yb := mini(y1 + w - h0, CH)
	var kx := float(dx) / maxi(dy, 1)
	for y in range(ya, yb):
		var a: int
		var b: int
		if steep:
			var x := x0 + roundi(kx * (clampi(y, y0, y1) - y0))
			a = x - h0
			b = x - h0 + w
		else:
			var yc := clampi(y, y0, y1)
			var lo := mini(x0, x1)
			var hi := maxi(x0, x1)
			if dy > 0:
				var p := x0 + kx * (yc - 0.5 - y0)
				var q := x0 + kx * (yc + 0.5 - y0)
				lo = clampi(roundi(minf(p, q)), mini(x0, x1), maxi(x0, x1))
				hi = clampi(roundi(maxf(p, q)), mini(x0, x1), maxi(x0, x1))
			a = lo - h0
			b = hi + 1 + w - 1 - h0
		if a < L[y]:
			L[y] = a
		if b > R[y]:
			R[y] = b
	if yb > ya:
		Y[0] = mini(Y[0], ya)
		Y[1] = maxi(Y[1], yb - 1)

static func _el(c: Dictionary, cx: float, cy: float, rx: float, ry: float, col: Color) -> void:
	Px.ellipse(c["im"], cx, cy, rx, ry, col)
	_grow(c, Rect2i(floori(cx - rx) - 1, floori(cy - ry) - 1, ceili(rx * 2) + 3, ceili(ry * 2) + 3))

## Pattern rect copied straight from the style's pattern sheet (no outline).
static func _pr(c: Dictionary, x: int, y: int, w: int, h: int, kind: String, tone: int = 0) -> void:
	if w > 0 and h > 0:
		c["im"].blit_rect(_pat(c, kind, tone), Rect2i(x, y, w, h), Vector2i(x, y))
		_grow(c, Rect2i(x, y, w, h))

## Bevelled block of a material: INK outline, mid pattern, lit left column, dark right columns.
static func _block(c: Dictionary, x: int, y: int, w: int, h: int, kind: String, eave: int = 0) -> void:
	_r(c, x - 1, y, w + 2, h, P.INK)
	_r(c, x, y - 1, w, h + 2, P.INK)
	_pr(c, x, y, w, h, kind, 0)
	_pr(c, x, y, 1, h, kind, 1)
	_pr(c, x + w - 2, y, 2, h, kind, -1)
	if eave > 0:
		_pr(c, x, y, w, eave, kind, -1)

# --- Shapes as row spans: add shapes (union = per-row min/max), then _paint() fills them -------------------
# (pattern or colour, optional 1 px INK rim = 4-neighbour dilation). One fill per row: much faster than
# Px.poly / blit_rect_mask in GDScript. Every shape used is convex per row, or a union that stays so.

const BIG := 1 << 20

## Span state: c.sl / c.sr = per-row [left, right) (Array[int], shared by reference), c.sy = [y0, y1].
static func _span(c: Dictionary, y: int, a: int, b: int) -> void:
	if y < 0 or y >= CH or b <= a:
		return
	var L: Array[int] = c["sl"]
	var R: Array[int] = c["sr"]
	var Y: Array[int] = c["sy"]
	if a < L[y]:
		L[y] = a
	if b > R[y]:
		R[y] = b
	if y < Y[0]:
		Y[0] = y
	if y > Y[1]:
		Y[1] = y

static func _mrect(c: Dictionary, x: int, y: int, w: int, h: int) -> void:
	if w <= 0:
		return
	var L: Array[int] = c["sl"]
	var R: Array[int] = c["sr"]
	var Y: Array[int] = c["sy"]
	var ya := maxi(y, 0)
	var yb := mini(y + h, CH)
	for yy in range(ya, yb):
		if x < L[yy]:
			L[yy] = x
		if x + w > R[yy]:
			R[yy] = x + w
	if yb > ya:
		Y[0] = mini(Y[0], ya)
		Y[1] = maxi(Y[1], yb - 1)

static func _mpoly(c: Dictionary, pts: PackedVector2Array) -> void:
	var L: Array[int] = c["sl"]
	var R: Array[int] = c["sr"]
	var Y: Array[int] = c["sy"]
	var n := pts.size()
	for i in n:
		var a := pts[i]
		var b := pts[(i + 1) % n]
		if a.y == b.y:
			continue
		if a.y > b.y:
			var t := a
			a = b
			b = t
		var k := (b.x - a.x) / (b.y - a.y)
		var ya := maxi(ceili(a.y - 0.5), 0)
		var yb := mini(ceili(b.y - 0.5), CH)
		var x := a.x + (ya + 0.5 - a.y) * k
		for y in range(ya, yb):
			var xi := roundi(x)
			if xi < L[y]:
				L[y] = xi
			if xi > R[y]:
				R[y] = xi
			x += k
		if yb > ya:
			Y[0] = mini(Y[0], ya)
			Y[1] = maxi(Y[1], yb - 1)

static func _mell(c: Dictionary, cx: float, cy: float, rx: float, ry: float) -> void:
	if rx <= 0.0 or ry <= 0.0:
		return
	var L: Array[int] = c["sl"]
	var R: Array[int] = c["sr"]
	var Y: Array[int] = c["sy"]
	var ya := maxi(floori(cy - ry), 0)
	var yb := mini(ceili(cy + ry) + 1, CH)
	for y in range(ya, yb):
		var dy := (y + 0.5 - cy) / ry
		if absf(dy) > 1.0:
			continue
		var hw := rx * sqrt(1.0 - dy * dy)
		var a := roundi(cx - hw)
		var b := roundi(cx + hw)
		if b <= a:
			continue
		L[y] = mini(L[y], a)
		R[y] = maxi(R[y], b)
		Y[0] = mini(Y[0], y)
		Y[1] = maxi(Y[1], y)

## Upper half of an ellipse standing on the line y = by (a dome).
static func _mhalf(c: Dictionary, cx: float, by: float, rx: float, ry: float) -> void:
	var L: Array[int] = c["sl"]
	var R: Array[int] = c["sr"]
	var Y: Array[int] = c["sy"]
	var ya := maxi(floori(by - ry), 0)
	var yb := mini(roundi(by), CH)
	for y in range(ya, yb):
		var dy := (by - (y + 0.5)) / ry
		if dy > 1.0:
			continue
		var hw := rx * sqrt(1.0 - dy * dy)
		var a := roundi(cx - hw)
		var b := roundi(cx + hw)
		if b <= a:
			continue
		L[y] = mini(L[y], a)
		R[y] = maxi(R[y], b)
		Y[0] = mini(Y[0], y)
		Y[1] = maxi(Y[1], y)

## Fill the spans: optional 1 px INK rim, then a pattern kind (String) or a Color. Clears the spans.
## One pass: row y gets its INK span (rows y-1..y+1 dilated), then its fill; row y-1 is reset after.
static func _paint(c: Dictionary, src, tone: int = 0, ink: bool = true) -> void:
	var L: Array[int] = c["sl"]
	var R: Array[int] = c["sr"]
	var Y: Array[int] = c["sy"]
	var y0 := Y[0]
	var y1 := Y[1]
	if y1 < y0:
		return
	var im: Image = c["im"]
	if src is String and int(c.get("rt", 0)) != 0 and ROOF_KINDS.has(src):
		tone += int(c["rt"])
	var pat: Image = _pat(c, src, tone) if src is String else null
	var col: Color = P.INK if pat != null else src
	# cel light from the top-left on a building's outlined masses: lit left rim + top row, shaded right side
	var bev: bool = ink and pat != null and bool(c.get("bevel", false))
	var lt: Image = _pat(c, src, tone + 1) if bev else null
	var dk: Image = _pat(c, src, tone - 1) if bev else null
	var xa := BIG
	var xb := -BIG
	var ya := maxi(y0 - 1, 0) if ink else y0
	var yb := mini(y1 + 2, CH) if ink else y1 + 1
	for y in range(ya, yb):
		var l := L[y]
		var r := R[y]
		if ink:
			var a := l - 1 if r > l else BIG
			var b := r + 1 if r > l else -BIG
			if y > 0 and R[y - 1] > L[y - 1]:
				a = mini(a, L[y - 1])
				b = maxi(b, R[y - 1])
			if y + 1 < CH and R[y + 1] > L[y + 1]:
				a = mini(a, L[y + 1])
				b = maxi(b, R[y + 1])
			if b > a:
				im.fill_rect(Rect2i(a, y, b - a, 1), P.INK)
			if y > y0:
				L[y - 1] = BIG
				R[y - 1] = -BIG
		if r > l:
			if pat != null:
				im.blit_rect(pat, Rect2i(l, y, r - l, 1), Vector2i(l, y))
				if bev and r - l >= 4:
					var k := clampi((r - l) / 6, 1, 4)
					im.blit_rect(dk, Rect2i(r - k, y, k, 1), Vector2i(r - k, y))
					if y == y0:
						im.blit_rect(lt, Rect2i(l, y, r - l - k, 1), Vector2i(l, y))
					else:
						im.blit_rect(lt, Rect2i(l, y, 1, 1), Vector2i(l, y))
			else:
				im.fill_rect(Rect2i(l, y, r - l, 1), col)
			if l < xa:
				xa = l
			if r > xb:
				xb = r
		if not ink:
			L[y] = BIG
			R[y] = -BIG
	if ink:
		L[y1] = BIG
		R[y1] = -BIG
	Y[0] = BIG
	Y[1] = -1
	if xb > xa:
		_grow(c, Rect2i(xa - 1, y0 - 1, xb - xa + 2, y1 - y0 + 3))

## Ragged straw ends hanging below an eave (thatch / turf / reed): teeth replace the eave's INK line.
static func _fringe(c: Dictionary, x0: int, x1: int, y: int, kind: String) -> void:
	var key := "fringe_" + kind
	if not c["pats"].has(key):
		var f := Px.img(CW, 3)
		var lo: Color = _ramp(c, kind)[1]
		for x in CW:
			var h := Px.hash3(x, 5, c["seed"]) % 5
			if h == 0:
				continue
			f.set_pixel(x, 0, lo)
			if h >= 3:
				f.set_pixel(x, 1, lo)
				f.set_pixel(x, 2, P.INK)
			else:
				f.set_pixel(x, 1, P.INK)
		c["pats"][key] = f
	x0 = maxi(x0, 0)
	x1 = mini(x1, CW)
	if x1 > x0:
		c["im"].blend_rect(c["pats"][key], Rect2i(x0, 0, x1 - x0, 3), Vector2i(x0, y))
		_grow(c, Rect2i(x0, y, x1 - x0, 3))

static func _pv(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, a.size(), 2):
		out.append(Vector2(a[i], a[i + 1]))
	return out

## Cone silhouette (apex + the front half of its base ellipse), or a slice of it (u0..u1 in -1..1).
static func _cone_pts(cx: float, ay: float, by: float, rx: float, ry: float, u0: float = -1.0, u1: float = 1.0) -> PackedVector2Array:
	var pts := PackedVector2Array([Vector2(cx + (u0 + u1) * 0.5 * rx * 0.08, ay)])
	for i in 9:
		var u := lerpf(u0, u1, i / 8.0)
		pts.append(Vector2(cx + u * rx, by + ry * sqrt(maxf(1.0 - u * u, 0.0))))
	return pts

# --- Patterns: one canvas-sized sheet per (material, tone), tiled from a small periodic tile -------------

static func _ramp(c: Dictionary, kind: String) -> Array:
	match kind:
		"plaster": return P.CANVAS
		"wash": return WASH
		"logs": return P.WOOD
		"planks", "shingle": return P.PLANK
		"dshingle": return P.WOOD
		"stone", "ashlar", "cobble": return P.STONE if c["id"] == "stone" else WSTONE
		"brick": return BRICK
		"mudbrick", "mud": return MUD
		"adobe": return ADOBE
		"thatch", "reed": return P.THATCH
		"slate": return SLATE
		"tile": return TERRA
		"hide": return HIDE
		"turf": return GREEN
		"chitin", "plates": return CHITIN
		"crystal": return CRYSTAL
		"rock": return ROCK
		"cap": return CAP
		"stalk", "gill": return STALK
		"acc": return c["acc"]
		"teal": return TEAL
		"wood": return P.WOOD
		"metal": return P.METAL
		"char": return CHAR
	return P.STONE

static func _pat(c: Dictionary, kind: String, tone: int) -> Image:
	var key := "%s%d" % [kind, tone]
	if c["pats"].has(key):
		return c["pats"][key]
	var t := _tile(c, kind, tone)
	var p := Px.img(CW, CH)
	var tw := t.get_width()
	var th := t.get_height()
	var src := Rect2i(0, 0, tw, th)
	var row := 0
	for y in range(0, CH, th):
		var sx := -((row * 7) % tw) if kind == "stone" or kind == "rock" else 0
		for x in range(sx, CW, tw):
			p.blit_rect(t, src, Vector2i(x, y))
		row += 1
	c["pats"][key] = p
	return p

static func _tile(c: Dictionary, kind: String, tone: int) -> Image:
	var R: Array = _ramp(c, kind)
	var n := R.size()
	var b := clampi(2 + tone, 0, n - 1)
	var hi: Color = R[mini(b + 1, n - 1)]
	var md: Color = R[b]
	var lo: Color = R[maxi(b - 1, 0)]
	var lo2: Color = R[maxi(b - 2, 0)]
	var sd: int = _sh(kind) + c["seed"]
	var im: Image
	match kind:
		"plaster", "wash", "adobe", "mud":
			im = Px.img(32, 16)
			im.fill(md)
			for i in 7:
				var h := Px.hash3(i, 1, sd)
				im.fill_rect(Rect2i(h % 32, (h >> 5) % 16, 2 + (h >> 9) % 4, 1), hi if i < 4 else lo)
		"logs":
			im = Px.img(32, 12)
			im.fill(md)
			for r in 2:
				var y := r * 6
				im.fill_rect(Rect2i(0, y, 32, 1), hi)
				im.fill_rect(Rect2i(0, y + 1, 32, 1), R[mini(b + 1, n - 1)].lerp(md, 0.5))
				im.fill_rect(Rect2i(0, y + 4, 32, 1), lo)
				im.fill_rect(Rect2i(0, y + 5, 32, 1), P.INK_SOFT)
				var jx := 9 + r * 14
				im.fill_rect(Rect2i(jx, y, 1, 5), P.INK_SOFT)
				im.fill_rect(Rect2i(jx + 1, y + 1, 2, 3), hi)
				im.fill_rect(Rect2i((jx + 12) % 32, y + 2, 2, 1), lo)
		"planks":
			im = Px.img(16, 16)
			im.fill(md)
			for k in 4:
				im.fill_rect(Rect2i(k * 4, 0, 1, 16), P.INK_SOFT)
				im.fill_rect(Rect2i(k * 4 + 1, 0, 1, 16), hi)
				im.fill_rect(Rect2i(k * 4 + 1, (k * 5 + 3) % 16, 3, 1), lo)
		"stone", "rock", "cobble":
			im = Px.img(32, 18)
			im.fill(lo2 if kind == "cobble" else P.INK_SOFT)
			for r in 3:
				var y := r * 6
				var x := 0
				var i := 0
				while x < 32:
					var h := Px.hash3(i, r, sd)
					var w := 5 + h % 5
					if 32 - (x + w) < 4:
						w = 32 - x
					var cc: Color = md if h % 5 > 1 else (lo if h % 5 == 0 else hi)
					im.fill_rect(Rect2i(x, y, w - 1, 5), cc)
					im.fill_rect(Rect2i(x, y, w - 1, 1), hi if cc != hi else R[mini(b + 2, n - 1)])
					im.fill_rect(Rect2i(x, y, 1, 4), hi)
					im.fill_rect(Rect2i(x + w - 2, y + 2, 1, 3), lo)
					x += w
					i += 1
		"ashlar":
			im = Px.img(32, 12)
			im.fill(P.INK_SOFT)
			for r in 2:
				for k in 3:
					var x := k * 16 - r * 8
					var h := Px.hash3(k, r, sd)
					var cc: Color = md if h % 4 != 0 else hi
					for xx in [x, x + 24]:
						im.fill_rect(Rect2i(xx, r * 6, 15, 5), cc)
						im.fill_rect(Rect2i(xx, r * 6, 15, 1), hi if cc == md else R[mini(b + 2, n - 1)])
						im.fill_rect(Rect2i(xx, r * 6 + 4, 15, 1), lo)
		"brick", "mudbrick":
			var bw := 8
			var bh := 4 if kind == "brick" else 5
			im = Px.img(bw * 4, bh * 2)
			im.fill(lo2 if kind == "brick" else lo)
			for r in 2:
				for k in 5:
					var x := k * bw - r * (bw / 2)
					var h := Px.hash3(k, r, sd)
					var cc: Color = md if h % 5 > 1 else (lo if h % 5 == 0 else hi)
					im.fill_rect(Rect2i(x, r * bh, bw - 1, bh - 1), cc)
					im.fill_rect(Rect2i(x, r * bh, bw - 1, 1), hi if cc != hi else R[mini(b + 2, n - 1)])
		"thatch", "reed":
			im = Px.img(32, 8)
			im.fill(md)
			for r in 2:
				var y := r * 4
				for k in 8:
					var h := Px.hash3(k, r, sd)
					var x := (k * 4 + r * 2 + h % 2) % 32
					im.fill_rect(Rect2i(x, y + 1, 1, 3), lo)
					im.fill_rect(Rect2i((x + 2) % 32, y, 1, 2), hi)
				im.fill_rect(Rect2i(0, y + 3, 32, 1), lo)
				for k in 5:
					im.fill_rect(Rect2i((Px.hash3(k, r + 5, sd) % 30), y + 3, 2, 1), lo2)
		"shingle", "dshingle", "slate", "tile":
			var sw := 6 if kind != "tile" else 4
			var rh := 4 if kind != "tile" else 5
			im = Px.img(sw * 4, rh * 2)
			im.fill(md)
			for r in 2:
				var y := r * rh
				im.fill_rect(Rect2i(0, y + rh - 1, sw * 4, 1), lo2 if kind != "shingle" else lo)
				im.fill_rect(Rect2i(0, y, sw * 4, 1), hi)
				for k in 5:
					var x := k * sw - (r * sw / 2 if kind != "tile" else 0)
					var h := Px.hash3(k, r, sd)
					if kind == "tile":
						im.fill_rect(Rect2i(x, y, 1, rh - 1), hi)
						im.fill_rect(Rect2i(x + 3, y, 1, rh - 1), lo)
					else:
						im.fill_rect(Rect2i(x, y, 1, rh - 1), lo)
						if h % 4 == 0:
							im.fill_rect(Rect2i(x + 1, y + 1, sw - 2, rh - 2), lo if h % 8 == 0 else hi)
		"hide":
			im = Px.img(24, 24)
			im.fill(md)
			for i in 6:
				var h := Px.hash3(i, 2, sd)
				im.fill_rect(Rect2i(h % 24, (h >> 5) % 24, 3 + h % 3, 2), hi if i % 2 == 0 else lo)
			for k in range(0, 24, 3):
				im.fill_rect(Rect2i(11, k, 1, 2), lo2)
				im.fill_rect(Rect2i(k, 15, 2, 1), lo2)
		"turf":
			im = Px.img(16, 8)
			im.fill(md)
			for i in 8:
				var h := Px.hash3(i, 3, sd)
				im.fill_rect(Rect2i(h % 16, (h >> 4) % 8, 1, 2), hi if i % 2 == 0 else lo)
		"chitin", "plates":
			im = Px.img(32, 7)
			im.fill(md)
			im.fill_rect(Rect2i(0, 0, 32, 1), hi)
			im.fill_rect(Rect2i(0, 1, 32, 1), md.lerp(hi, 0.5))
			im.fill_rect(Rect2i(0, 5, 32, 1), lo)
			im.fill_rect(Rect2i(0, 6, 32, 1), P.INK_SOFT)
			for k in 3:
				im.fill_rect(Rect2i(4 + k * 11, 2, 2, 1), hi)
		"crystal":
			im = Px.img(32, 32)
			im.fill(md)
			for k in 4:
				Px.line(im, k * 8, 0, k * 8 + 16, 31, hi if k % 2 == 0 else lo)
				Px.line(im, k * 8 - 32, 0, k * 8 - 16, 31, hi if k % 2 == 0 else lo)
			im.set_pixel(5, 4, R[n - 1])
			im.set_pixel(17, 15, R[n - 1])
		"cap":
			im = Px.img(24, 12)
			im.fill(md)
			for i in 6:
				var h := Px.hash3(i, 4, sd)
				im.fill_rect(Rect2i(h % 24, (h >> 5) % 12, 2 + h % 3, 1), hi if i % 3 != 0 else lo)
		"char":
			# charcoal: alligator cracks, a few grey ash glints
			im = Px.img(16, 8)
			im.fill(md)
			for i in 6:
				var h := Px.hash3(i, 6, sd)
				im.fill_rect(Rect2i(h % 16, (h >> 4) % 8, 2 + h % 3, 1), lo)
			for i in 3:
				var h := Px.hash3(i, 7, sd)
				im.set_pixel(h % 16, (h >> 4) % 8, hi)
		"stalk", "gill":
			im = Px.img(16, 16)
			im.fill(md)
			for k in 4:
				var x := k * 4 + 1
				im.fill_rect(Rect2i(x, (k * 5) % 12, 1, 6), lo if kind == "stalk" else lo2)
				if kind == "stalk":
					im.fill_rect(Rect2i(x + 1, (k * 7 + 3) % 12, 1, 3), hi)
		_:
			im = Px.img(8, 8)
			im.fill(md)
			im.fill_rect(Rect2i(0, 0, 8, 1), hi)
			im.fill_rect(Rect2i(0, 7, 8, 1), lo)
	return im

# --- Sprite emit + atlas ----------------------------------------------------------------------------------

static func _shadow(c: Dictionary, x0: int, x1: int, by: int, depth: int) -> void:
	var s := P.SHADOW
	var a1 := s.a * 0.55
	_rrect(c["im"], x0 + 3, by - depth, x1 - x0 + 2, depth + 5, 5.0, Color(s.r, s.g, s.b, a1))
	_rrect(c["im"], x0 + 6, by - depth + 2, x1 - x0 - 4, depth + 1, 4.0, Color(s.r, s.g, s.b, a1 + s.a * 0.6 * (1.0 - a1)))
	_grow(c, Rect2i(x0 + 3, by - depth, x1 - x0 + 2, depth + 5))

static func _rrect(im: Image, x: int, y: int, w: int, h: int, rad: float, col: Color) -> void:
	var full := Rect2i(0, 0, im.get_width(), im.get_height())
	for yy in range(y, y + h):
		var d := 0.0
		var k := minf(float(yy - y), float(y + h - 1 - yy))
		if k < rad:
			var dy := rad - k - 0.5
			d = rad - sqrt(maxf(rad * rad - dy * dy, 0.0))
		var ins := roundi(d)
		var rr := Rect2i(x + ins, yy, w - 2 * ins, 1).intersection(full)
		if rr.size.x > 0 and rr.size.y > 0:
			im.fill_rect(rr, col)

## Crop the canvas to what was drawn, store the sprite (origin/points made sprite-local), reset the canvas.
static func _emit(c: Dictionary, name: String, origin: Vector2i) -> void:
	var im: Image = c["im"]
	var u: Rect2i = c["bb"]
	u = u.intersection(Rect2i(0, 0, im.get_width(), im.get_height()))
	var off := u.position
	var spr := im.get_region(u)
	var win := []
	for r: Rect2i in c["win"]:
		win.append(Rect2i(r.position - off, r.size))
	var smoke := []
	for p: Vector2i in c["smoke"]:
		smoke.append((p - off).clamp(Vector2i.ZERO, u.size - Vector2i.ONE))
	var lights := []
	for p: Vector2i in c["lights"]:
		lights.append((p - off).clamp(Vector2i.ZERO, u.size - Vector2i.ONE))
	var doors := []
	for d: Array in c["doors"]:
		doors.append([Rect2i(d[0].position - off, d[0].size), d[1]])
	var fires := []
	for r: Rect2i in c["fires"]:
		fires.append(Rect2i(r.position - off, r.size))
	c["out"][name] = {"img": spr, "origin": origin - off, "windows": win, "smoke": smoke, "lights": lights,
		"doors": doors, "fires": fires}
	im.fill_rect(u, CLEAR)
	c["bb"] = Rect2i()
	c["win"] = []
	c["smoke"] = []
	c["lights"] = []
	c["doors"] = []
	c["fires"] = []

## Shelf-pack every sprite (tallest first, then by name) into one atlas, width chosen for the least area.
static func _pack(c: Dictionary) -> Dictionary:
	var out: Dictionary = c["out"]
	# tallest first, then by name: one native sort of "<9999 - height>|<name>" keys
	var keyed := PackedStringArray()
	for n: String in out:
		keyed.append("%04d|%s" % [9999 - (out[n]["img"] as Image).get_height(), n])
	keyed.sort()
	var names := PackedStringArray()
	var sizes: Array[Vector2i] = []
	for k: String in keyed:
		var n := k.substr(5)
		names.append(n)
		sizes.append((out[n]["img"] as Image).get_size())
	var best_w := 512
	var best_area := 1 << 40
	var spots: Array[Vector2i] = []
	for aw in [512, 576, 640, 704, 768, 832, 896, 960, 1024, 1152, 1280, 1536]:
		var hgt := _shelf(sizes, aw, spots)
		if aw * hgt < best_area:
			best_area = aw * hgt
			best_w = aw
	var h := _shelf(sizes, best_w, spots)
	h = (h + 3) / 4 * 4
	var atlas := Px.img(best_w, h)
	var glow := Px.img(best_w, h)
	var gkeys := _glass_keys(c)
	var sprites := {}
	for i in names.size():
		var n := names[i]
		var e: Dictionary = out[n]
		var r := Rect2i(spots[i], sizes[i])
		var img: Image = e["img"]
		atlas.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), r.position)
		var wins := _glow_cut(glow, img, r.position, e, gkeys)
		if c["ground"].has(n):
			_wrap_gutter(atlas, img, r.position)
		sprites[n] = {"rect": r, "origin": e["origin"], "windows": wins, "smoke": e["smoke"], "lights": e["lights"],
			"doors": e.get("doors", []), "fires": e.get("fires", [])}     # (doors / fires: build_derelict's input)
	atlas.generate_mipmaps()
	glow.generate_mipmaps()
	return {"image": atlas, "glow": glow, "sprites": sprites}

## Colours that really light at night: the style's glass and the fire ramp (+ glow / white cores).
static func _glass_keys(c: Dictionary) -> Dictionary:
	var k := {}
	for g: Color in _glass(c):
		k[g.to_rgba32() | 0xff] = true
	for f: Color in P.FIRE:
		k[f.to_rgba32() | 0xff] = true
	for w: Color in [P.GLOW, P.WHITE]:
		k[w.to_rgba32() | 0xff] = true
	return k

## The night-glow mask of one sprite (into `glow` at p): only the glass / flame pixels inside its window
## rects and fire boxes (civ_layer's emissive redraw reads this, so frames, sills and walls stay dark).
## Returns the windows that show glass: one a later wall or tower covers whole (a cathedral's towers over
## its nave lancets) has no pane to light, so it gets no halo either.
static func _glow_cut(glow: Image, img: Image, p: Vector2i, e: Dictionary, keys: Dictionary) -> Array:
	var full := Rect2i(Vector2i.ZERO, img.get_size())
	var wins: Array = e["windows"]
	var boxes: Array = wins.duplicate()
	for lp: Vector2i in e["lights"]:
		boxes.append(Rect2i(lp - Vector2i(5, 7), Vector2i(10, 9)))
	var seen: Array = []
	for i in boxes.size():
		var b: Rect2i = boxes[i]
		var q := b.intersection(full)
		var lit := false
		for y in range(q.position.y, q.end.y):
			for x in range(q.position.x, q.end.x):
				var col := img.get_pixel(x, y)
				if col.a >= 0.5 and keys.has(col.to_rgba32() | 0xff):
					glow.set_pixel(p.x + x, p.y + y, col)
					lit = true
		if lit and i < wins.size():
			seen.append(b)
	return seen

## Shelf layout of `sizes` (in order) at atlas width aw: fills `spots` with each top-left, returns the height.
static func _shelf(sizes: Array[Vector2i], aw: int, spots: Array[Vector2i]) -> int:
	spots.resize(sizes.size())
	var x := PAD
	var y := PAD
	var row_h := 0
	for i in sizes.size():
		var s := sizes[i]
		if x + s.x + PAD > aw:
			x = PAD
			y += row_h + PAD
			row_h = 0
		spots[i] = Vector2i(x, y)
		x += s.x + PAD
		row_h = maxi(row_h, s.y)
	return y + row_h + PAD

## Fill the gutter round a tileable ground sprite with its wrapped edges.
static func _wrap_gutter(atlas: Image, img: Image, p: Vector2i) -> void:
	var w := img.get_width()
	var h := img.get_height()
	for oy in [-1, 0, 1]:
		for ox in [-1, 0, 1]:
			if ox == 0 and oy == 0:
				continue
			var sx := w - PAD if ox < 0 else 0
			var sy := h - PAD if oy < 0 else 0
			var sw := PAD if ox != 0 else w
			var sh := PAD if oy != 0 else h
			var dx := p.x - PAD if ox < 0 else (p.x + w if ox > 0 else p.x)
			var dy := p.y - PAD if oy < 0 else (p.y + h if oy > 0 else p.y)
			atlas.blit_rect(img, Rect2i(sx, sy, sw, sh), Vector2i(dx, dy))

# === RECIPES ================================================================================================

# --- Shared detail parts ----------------------------------------------------------------------------------

## Glow ramp of the style's windows (dark -> bright): warm lamplight for humans, the alien glow otherwise.
static func _glass(c: Dictionary) -> Array:
	match c["id"]:
		"hive": return CHITIN_GLOW
		"crystal": return CRYSTAL_GLOW
		"spore": return SPORE_GLOW
	return [P.FIRE[1], P.FIRE[2], P.FIRE[3], P.FIRE[4]]

## Window: INK rim, glowing glass (lit left half), cross mullion, sill. Recorded for the night glow.
static func _win(c: Dictionary, x: int, y: int, w: int, h: int, trim: Array = P.WOOD) -> void:
	var g := _glass(c)
	_r(c, x - 1, y - 1, w + 2, h + 2, P.INK)
	_r(c, x, y, w, h, g[2])
	_r(c, x + w / 2, y, w - w / 2, h, g[1])
	_r(c, x, y, w, 1, g[0])
	_px(c, x + 1, y + 1, g[3])
	if w >= 5 and h >= 6:
		_r(c, x + w / 2, y, 1, h, trim[1])
		_r(c, x, y + h / 2, w, 1, trim[1])
	_r(c, x - 1, y + h + 1, w + 2, 1, trim[3])
	c["win"].append(Rect2i(x, y, w, h))

## Tall narrow arched window (temples): lancet with a glowing pane.
static func _lancet(c: Dictionary, cx: int, y: int, w: int, h: int) -> void:
	var g := _glass(c)
	_mrect(c, cx - w / 2, y + w / 2, w, h - w / 2)
	_mell(c, cx - w / 2 + w / 2.0, y + w / 2.0, w / 2.0, w / 2.0)
	_paint(c, g[2])
	_r(c, cx - w / 2 + w / 2, y + 2, w - w / 2, h - 2, g[1])
	_px(c, cx - w / 2, y + w / 2, g[3])
	c["win"].append(Rect2i(cx - w / 2, y, w, h))

## Plank door (optionally arched): INK rim, boards with seams, lit left column, brass knob.
static func _door(c: Dictionary, cx: int, by: int, w: int, h: int, ramp: Array = P.WOOD, arch: bool = false) -> void:
	var x := cx - w / 2
	var top := by - h
	if arch:
		_mrect(c, x, top + w / 2, w, h - w / 2)
		_mell(c, x + w / 2.0, top + w / 2.0, w / 2.0, w / 2.0)
	else:
		_mrect(c, x, top, w, h)
	_paint(c, ramp[1])
	for bx in range(x + 3, x + w - 1, 3):
		_r(c, bx, top + (w / 3 if arch else 1), 1, h - (w / 3 if arch else 1), P.INK_SOFT)
	_r(c, x, top + (w / 3 if arch else 0), 1, h - (w / 3 if arch else 0), ramp[2])
	if w >= 6:
		_px(c, x + w - 3, by - h / 2, P.BRASS[3])
	c["doors"].append([Rect2i(x, top, w, h), 0])

## Dark doorway with a round top (huts, tents, domes).
static func _hole(c: Dictionary, cx: int, by: int, w: int, h: int, col: Color = P.INK_SOFT) -> void:
	var x := cx - w / 2
	_mrect(c, x, by - h + w / 2, w, h - w / 2)
	_mell(c, x + w / 2.0, by - h + w / 2.0, w / 2.0, w / 2.0)
	_paint(c, col)
	_r(c, x + 1, by - h + w / 2, w - 2, 1, P.INK)
	c["doors"].append([Rect2i(x, by - h, w, h), col.to_rgba32()])

## Chimney stack with a cap; smoke rises from its top.
static func _chim(c: Dictionary, x: int, top: int, w: int, h: int, kind: String) -> void:
	_block(c, x, top, w, h, kind)
	var R := _ramp(c, kind)
	_ri(c, x - 1, top - 2, w + 2, 2, R[1])
	_r(c, x - 1, top - 2, w + 2, 1, R[3])
	c["smoke"].append(Vector2i(x + w / 2, top - 4))

## Upright pole with an INK rim (lines of any angle).
static func _pole(c: Dictionary, x0: int, y0: int, x1: int, y1: int, ramp: Array = P.WOOD, w: int = 1) -> void:
	_mline(c, x0, y0, x1, y1, w)
	_paint(c, ramp[2])

## Flag on a pole in the style colour (swallow-tailed), finial on top.
static func _banner(c: Dictionary, x: int, top: int, ph: int, fw: int = 12, fh: int = 8) -> void:
	var A: Array = c["acc"]
	_ri(c, x, top, 2, ph, P.WOOD[2])
	_r(c, x, top, 1, ph, P.WOOD[3])
	_ri(c, x, top - 2, 2, 2, P.BRASS[3])
	_mpoly(c, _pv([x + 2, top + 1, x + 2 + fw, top + 1, x + fw - 2, top + 1 + fh / 2.0, x + 2 + fw, top + 1 + fh, x + 2, top + 1 + fh]))
	_paint(c, A[2])
	_r(c, x + 2, top + 1, fw - 1, 1, A[3])
	_r(c, x + 2, top + fh, fw - 3, 1, A[1])
	_r(c, x + 5, top + 3, 3, fh - 4, A[3])

## Fire pit: ring of stones, crossed logs, a small static flame (lights + smoke points).
static func _fire(c: Dictionary, cx: int, by: int, big: bool = false) -> void:
	var rx := 8.0 if big else 6.0
	_el(c, cx, by - 2, rx + 1, 4, P.INK)
	_el(c, cx, by - 2, rx, 3, P.INK_SOFT)
	for k in 7:
		var a := PI * (k / 6.0)
		var sx := cx + roundi(cos(a) * rx)
		var sy := by - 2 - roundi(sin(a) * 2.5)
		if k == 0 or k == 6 or sin(a) > 0.2:
			_ri(c, sx - 1, sy - 1, 3, 2, P.STONE[2])
			_px(c, sx - 1, sy - 1, P.STONE[3])
	_pole(c, cx - 5, by - 1, cx + 4, by - 4, P.WOOD)
	_pole(c, cx - 4, by - 4, cx + 5, by - 1, P.WOOD)
	var fh := 11 if big else 8
	_mpoly(c, _pv([cx - 4, by - 2, cx - 3, by - fh / 2, cx - 1, by - fh + 2, cx, by - fh, cx + 2, by - fh / 2 - 1, cx + 4, by - 2]))
	_paint(c, P.FIRE[2], 0, false)
	_mpoly(c, _pv([cx - 2, by - 2, cx - 1, by - fh / 2, cx, by - fh + 3, cx + 2, by - 2]))
	_paint(c, P.FIRE[3], 0, false)
	_r(c, cx - 1, by - 4, 2, 2, P.FIRE[4])
	c["fires"].append(Rect2i(cx - 4, by - fh, 9, fh - 1))
	for k in [-1, 1]:
		var sx: int = cx + roundi(rx) * k
		_ri(c, sx - 1, by - 1, 3, 2, P.STONE[2])
		_px(c, sx - 1, by - 1, P.STONE[3])
	_ri(c, cx - 2, by, 4, 2, P.STONE[2])
	_r(c, cx - 2, by, 4, 1, P.STONE[3])
	c["lights"].append(Vector2i(cx, by - 4))
	c["smoke"].append(Vector2i(cx, by - fh - 2))

## Crate (3/4 view): lit lid, plank front, frame seam, nails.
static func _crate(c: Dictionary, x: int, by: int, w: int, h: int) -> void:
	_ri(c, x, by - h, w, h, P.PLANK[1])
	_r(c, x, by - h, w, 3, P.PLANK[3])
	_r(c, x, by - h + 3, w, 1, P.PLANK[0])
	_r(c, x + w / 2, by - h + 4, 1, h - 4, P.INK_SOFT)
	_r(c, x, by - h + 4, 1, h - 4, P.PLANK[2])
	_px(c, x + 1, by - 2, P.METAL[3])
	_px(c, x + w - 2, by - 2, P.METAL[3])

## Grain sack: lumpy canvas body, tied neck.
static func _sack(c: Dictionary, cx: int, by: int, w: int, h: int) -> void:
	_mell(c, cx, by - h / 2.0, w / 2.0, h / 2.0)
	_mrect(c, cx - 1, by - h - 2, 3, 3)
	_paint(c, P.CANVAS[2])
	_el(c, cx + w / 4.0, by - h / 2.0 + 1, w / 4.0, h / 3.0, P.CANVAS[1])
	_r(c, cx - w / 4, by - h + 2, 2, 2, P.CANVAS[3])
	_r(c, cx - 1, by - h, 3, 1, P.ROPE[1])

## Storage jar (clay): round belly, neck, rim, painted band.
static func _jar(c: Dictionary, cx: int, by: int, r: int, kind: String = "mud") -> void:
	var R := _ramp(c, kind)
	_mell(c, cx, by - r, r, r)
	_mrect(c, cx - r / 2, by - 2 * r - 3, r, 4)
	_paint(c, kind)
	_el(c, cx + r * 0.35, by - r + 1, r * 0.55, r * 0.75, R[1])
	_el(c, cx - r * 0.4, by - r * 1.3, r * 0.3, r * 0.3, R[3])
	_ri(c, cx - r / 2 - 1, by - 2 * r - 4, r + 2, 2, R[3])
	_r(c, cx - r + 1, by - r - 1, 2 * r - 2, 2, c["acc"][1])

## Hay stack: thatch dome with a rope band.
static func _haystack(c: Dictionary, cx: int, by: int, rx: int, h: int, kind: String = "thatch") -> void:
	_dome(c, cx, by, rx, h, kind)
	_r(c, cx - rx + 2, by - h / 2, 2 * rx - 4, 1, _ramp(c, kind)[0])

# --- Shapes -----------------------------------------------------------------------------------------------

## Dome on the ground line by: dark crescent lower right, lit cap upper left (nested, no gradients).
static func _dome(c: Dictionary, cx: float, by: float, rx: float, ry: float, kind: String, ink: bool = true) -> void:
	_mhalf(c, cx, by, rx, ry)
	_paint(c, kind, -1, ink)
	_mhalf(c, cx - rx * 0.1, by, rx * 0.86, ry * 0.92)
	_paint(c, kind, 0, false)
	_mell(c, cx - rx * 0.32, by - ry * 0.56, rx * 0.4, ry * 0.3)
	_paint(c, kind, 1, false)

## Cone (tent / round roof): lit left wedge, dark right wedge; `fringe` = ragged thatch eave.
static func _cone(c: Dictionary, cx: float, ay: float, by: float, rx: float, ry: float, kind: String, fringe: bool = false) -> void:
	_mpoly(c, _cone_pts(cx, ay, by, rx, ry))
	_paint(c, kind, 0)
	if fringe:
		var n := 7
		var xs := roundi(cx - rx) + 1
		var span := roundi(2 * rx) - 2
		for i in n:
			var a := xs + span * i / n
			var b := xs + span * (i + 1) / n
			var u := ((a + b) * 0.5 - cx) / rx
			_fringe(c, a, b, roundi(by + ry * sqrt(maxf(1.0 - u * u, 0.0))) - 1, kind)
	_mpoly(c, _cone_pts(cx, ay + 2, by - 1, rx - 1, ry - 1, -1.0, -0.45))
	_paint(c, kind, 1, false)
	_mpoly(c, _cone_pts(cx, ay + 2, by - 1, rx - 1, ry - 1, 0.4, 1.0))
	_paint(c, kind, -1, false)

## Round wall (cylinder seen from the front): lit left band, dark right band, curved foot.
static func _cyl(c: Dictionary, cx: int, top: int, by: int, rx: int, kind: String) -> void:
	_mrect(c, cx - rx, top, 2 * rx, by - top - 3)
	_mell(c, cx, by - 3, rx, 3)
	_paint(c, kind, 0)
	_pr(c, cx - rx, top, maxi(rx / 3, 2), by - top - 4, kind, 1)
	_pr(c, cx + rx - rx / 3, top, rx / 3, by - top - 4, kind, -1)

## Pointed spire / steep pyramid roof: lit left half, dark right half, eave band, finial.
static func _spire(c: Dictionary, cx: int, by: int, w: int, h: int, kind: String, finial: bool = true) -> void:
	var x0 := cx - w / 2
	_mpoly(c, _pv([x0, by, cx, by - h, x0 + w, by]))
	_paint(c, kind, 0)
	_mpoly(c, _pv([cx, by - h + 2, x0 + w - 1, by - 1, cx, by - 1]))
	_paint(c, kind, -1, false)
	_mpoly(c, _pv([cx - 1, by - h + 3, x0 + 2, by - 1, x0 + 4, by - 1]))
	_paint(c, kind, 1, false)
	_ri(c, x0 - 1, by - 1, w + 2, 2, _ramp(c, kind)[1])
	if finial:
		_ri(c, cx, by - h - 5, 1, 5, P.BRASS[2])
		_ri(c, cx - 1, by - h - 7, 3, 2, P.BRASS[3])

## Crenellated parapet along x0..x1 at y (its foot): merlons every 6 px.
static func _cren(c: Dictionary, x0: int, x1: int, y: int, kind: String) -> void:
	_block(c, x0, y - 5, x1 - x0, 5, kind)
	var x := x0
	while x + 4 <= x1:
		_block(c, x, y - 10, 4, 5, kind)
		x += 7

## Round clock face with brass ring and hands.
static func _clock(c: Dictionary, cx: int, cy: int, r: int) -> void:
	_el(c, cx + 0.5, cy + 0.5, r + 1, r + 1, P.INK)
	_el(c, cx + 0.5, cy + 0.5, r, r, P.BRASS[2])
	_el(c, cx + 0.5, cy + 0.5, r - 1, r - 1, WASH[3])
	_r(c, cx, cy - r + 2, 1, r - 1, P.INK)
	_r(c, cx, cy, r - 2, 1, P.INK)

## Wooden lookout: four legs with braces, a cabin on top under a roof (cone or hip), ladder.
static func _lookout(c: Dictionary, cx: int, by: int, h: int, w: int, cab: String, roof: String) -> void:
	var x0 := cx - w / 2
	var x1 := cx + w / 2
	var deck := by - h
	for lx in [x0 + 2, x1 - 4]:
		_ri(c, lx, deck, 3, h, P.WOOD[2])
		_r(c, lx, deck, 1, h, P.WOOD[3])
	_pole(c, x0 + 4, by - 4, x1 - 4, deck + 6, P.WOOD)
	_pole(c, x1 - 4, by - 4, x0 + 4, deck + 6, P.WOOD)
	_ri(c, x0 + 3, by - h / 2, x1 - x0 - 6, 2, P.WOOD[1])
	for k in range(by - 3, deck + 2, -4):
		_r(c, cx + 2, k, 5, 1, P.WOOD[3])
	_ri(c, cx + 2, deck, 1, h, P.WOOD[1])
	_ri(c, cx + 6, deck, 1, h, P.WOOD[1])
	_block(c, x0 - 1, deck - 3, w + 2, 4, "planks")
	_block(c, x0 + 1, deck - 15, w - 2, 12, cab, 2)
	_r(c, x0 + 4, deck - 11, w - 8, 4, P.INK_SOFT)
	_r(c, x0 + 4, deck - 11, w - 8, 1, P.INK)
	if roof == "cone":
		_cone(c, cx, deck - 15 - h / 3, deck - 14, w / 2.0 + 3, 3, _hroof(c, 1), true)
	else:
		_spire(c, cx, deck - 13, w + 6, 14, roof, false)

# --- Humans -----------------------------------------------------------------------------------------------

## Roof material of a human style at a tech tier.
static func _hroof(c: Dictionary, t: int) -> String:
	match c["id"]:
		"timber": return ["hide", "thatch", "thatch", "shingle", "dshingle"][t]
		"stone": return ["turf", "turf", "slate", "slate", "slate"][t]
		"brick": return ["mud", "thatch", "tile", "tile", "tile"][t]
	return ["reed", "adobe", "adobe", "wash", "teal"][t]

## Wall material of a human style at a tech tier.
static func _hwall(c: Dictionary, t: int) -> String:
	match c["id"]:
		"timber": return ["hide", "plaster", "logs", "plaster", "plaster"][t]
		"stone": return ["stone", "stone", "stone", "ashlar", "ashlar"][t]
		"brick": return ["mud", "mudbrick", "brick", "brick", "brick"][t]
	return ["reed", "adobe", "adobe", "adobe", "wash"][t]

## House options of a human style at tier >= 2 (see _house).
static func _hs(c: Dictionary, t: int) -> Dictionary:
	var A: Array = c["acc"]
	match c["id"]:
		"timber":
			if t == 2:
				return {"wall": "logs", "roof": "thatch", "shape": "hip", "insk": 0.42, "ov": 4, "plinth": "cobble", "chimk": "stone", "shut": A}
			return {"wall": "stone" if t == 4 else "plaster", "wall2": "plaster", "beams": true, "jetty": true, "roof": _hroof(c, t),
				"shape": "hip", "insk": 0.34, "ov": 3, "plinth": "stone", "chimk": "brick" if t == 4 else "stone", "shut": A}
		"stone":
			return {"wall": _hwall(c, t), "roof": "slate", "shape": "gable", "rhk": 1.25, "ov": 2, "chimk": "stone",
				"quoins": t >= 3, "plinth": "stone" if t >= 3 else "", "shut": A}
		"brick":
			return {"wall": "brick", "roof": "tile", "shape": "step", "plinth": "stone", "chimk": "brick", "lintel": true, "shut": []}
	return {"wall": _hwall(c, t), "roof": "adobe", "shape": "flat", "vigas": t <= 3, "dome": _hroof(c, t) if t >= 3 else "",
		"trim": TEAL, "shut": []}

static func _human(c: Dictionary, role: String, t: int, L: int, R: int, T: int) -> void:
	if t == 0:
		_human0(c, role, L, R, T)
	elif t == 1:
		_human1(c, role, L, R, T)
	else:
		_human2(c, role, t, L, R, T)

## The style's stone-age dwelling: hide tipi / drystone beehive under turf / clay dome / straw dome.
static func _hut0(c: Dictionary, cx: int, by: int, rx: int, h: int) -> void:
	var A: Array = c["acc"]
	match c["id"]:
		"timber":
			var ay := by - h
			_pole(c, cx - 6, ay - 7, cx + 1, ay + 6)
			_pole(c, cx + 5, ay - 8, cx - 1, ay + 6)
			_pole(c, cx, ay - 9, cx, ay + 6)
			_cone(c, cx, ay, by - 3, rx, 3, "hide")
			for k in [-0.6, 0.0, 0.6]:
				_ln(c, cx, ay + 4, cx + roundi(k * rx * 0.8), by - 2, HIDE[1])
			var yb := by - roundi(h * 0.42)
			var hw := roundi(rx * float(yb - ay) / h) - 1
			for x in range(cx - hw + 1, cx + hw, 2):
				_r(c, x, yb + (x / 2) % 2, 2, 2, A[2])
				_px(c, x, yb + (x / 2) % 2, A[3])
			_mpoly(c, _pv([cx + 1, by - h * 0.5, cx - 5, by, cx + 8, by]))
			_paint(c, P.INK_SOFT)
			_ln(c, cx + 1, roundi(by - h * 0.5) + 2, cx + 6, by - 1, HIDE[4])
		"stone":
			_dome(c, cx, by, rx, h, "stone")
			_mell(c, cx - 1, by - h + 7, rx * 0.62, 7)
			_paint(c, "turf")
			for k in 5:
				_r(c, cx - roundi(rx * 0.5) + k * roundi(rx * 0.25), by - h + 1 + (k % 2), 1, 2, GREEN[4])
			_hole(c, cx + 2, by, 8, 11)
			_ri(c, cx - 4, by - 12, 12, 2, P.STONE[3])
		"brick":
			_dome(c, cx, by, rx, h, "mud")
			var yb := by - h / 3
			var hw := roundi(rx * 0.92)
			_r(c, cx - hw, yb, 2 * hw, 2, A[1])
			for x in range(cx - hw + 2, cx + hw - 1, 4):
				_px(c, x, yb - 2, WASH[3])
			_hole(c, cx + 1, by, 8, 11)
			_r(c, cx - 3, by - 11, 8, 2, HIDE[3])
		_:
			_dome(c, cx, by, rx, h, "reed")
			for k in [-0.6, -0.2, 0.2, 0.6]:
				_ln(c, cx + roundi(k * rx), by - 1, cx + roundi(k * rx * 0.4), by - h + 3, P.THATCH[1])
			_r(c, cx - rx + 3, by - h / 2, 2 * rx - 6, 1, P.ROPE[0])
			_hole(c, cx - 2, by, 9, 11)

static func _human0(c: Dictionary, role: String, L: int, R: int, T: int) -> void:
	var B := GB
	var cx := (L + R) / 2
	var w := R - L
	var A: Array = c["acc"]
	var id: String = c["id"]
	match role:
		"hut":
			_shadow(c, L + 8, R - 8, B, 20)
			_hut0(c, cx, B - 4, 24, 46 if id == "timber" else 34)
		"house":
			_shadow(c, L + 6, R - 6, B, 22)
			if id == "timber":
				# ridge tent of hides on poles (two-family lean-to)
				var x0 := L + 10
				var x1 := R - 10
				var top := B - 4
				var ay := B - 40
				_mpoly(c, _pv([x0, top, x0 + 8, top - 18, cx, ay - 14, cx, ay]))
				_paint(c, "hide", 0)
				_mpoly(c, _pv([cx, ay, cx, ay - 14, x1 - 8, top - 18, x1, top]))
				_paint(c, "hide", -1)
				_mpoly(c, _pv([x0, top, cx, ay, x1, top]))
				_paint(c, "hide", 1)
				_mpoly(c, _pv([cx, ay + 10, cx - 9, top, cx + 9, top]))
				_paint(c, P.INK_SOFT)
				_pole(c, cx - 4, ay - 18, cx + 4, ay + 4)
				_pole(c, cx + 4, ay - 18, cx - 4, ay + 4)
				_r(c, cx - 12, top - 9, 24, 2, A[2])
				_rack(c, R - 18, B, 14)
			else:
				_hut0(c, L + 32, B - 12, 21, 30)
				_hut0(c, R - 30, B - 3, 18, 26)
		"hall":
			_shadow(c, L + 8, R - 8, B, 34)
			var bigh := 66 if id == "timber" else 46
			_hut0(c, L + 26, B - 26, 16, bigh * 2 / 3)
			_hut0(c, R - 26, B - 24, 16, bigh * 2 / 3)
			_hut0(c, cx, B - 6, 34, bigh)
			_banner(c, L + 6, B - 52, 50)
			_fire(c, R - 16, B - 2)
		"store":
			_shadow(c, L + 8, R - 8, B, 16)
			match id:
				"timber":
					_cache_platform(c, cx, B - 2, 44, 22)
				"stone":
					_mpoly(c, _pv([L + 12, B - 4, L + 16, B - 26, R - 16, B - 26, R - 12, B - 4]))
					_paint(c, "stone")
					_ri(c, L + 10, B - 31, w - 20, 5, P.STONE[3])
					_r(c, L + 10, B - 31, w - 20, 1, P.STONE[4])
					_hole(c, cx, B - 4, 10, 12)
					_basket(c, R - 16, B, 10, 8)
				"brick":
					_jar(c, cx - 12, B - 10, 9)
					_jar(c, cx + 13, B - 8, 8)
					_jar(c, cx, B - 1, 10)
				_:
					_granary_basket(c, cx - 10, B - 8, 14, 26)
					_granary_basket(c, cx + 14, B - 2, 11, 20)
		"work":
			_shadow(c, L + 8, R - 8, B, 14)
			match id:
				"timber":
					_rack(c, L + 10, B - 6, 34)
					_fire(c, R - 22, B - 3)
					_log(c, cx - 6, B - 2, 16)
				"stone":
					_ri(c, cx - 12, B - 14, 18, 12, P.STONE[2])
					_r(c, cx - 12, B - 14, 18, 3, P.STONE[4])
					_r(c, cx - 12, B - 11, 18, 1, P.STONE[1])
					_fire(c, R - 20, B - 3)
					for k in 5:
						_ri(c, L + 12 + k * 5, B - 4 - (k % 2) * 2, 2, 2, P.STONE[3])
				"brick":
					_dome(c, cx - 8, B - 4, 18, 22, "mud")
					_hole(c, cx - 6, B - 4, 10, 9, P.FIRE[1])
					_r(c, cx - 9, B - 8, 6, 3, P.FIRE[3])
					c["lights"].append(Vector2i(cx - 6, B - 8))
					_jar(c, R - 16, B - 2, 7)
				_:
					_ramada(c, L + 12, R - 12, B - 2, 22)
					_ri(c, cx - 8, B - 9, 16, 5, WSTONE[2])
					_r(c, cx - 8, B - 9, 16, 1, WSTONE[4])
					_fire(c, R - 18, B - 1)
		"temple":
			_shadow(c, L + 10, R - 10, B, 30)
			match id:
				"timber":
					_totem(c, cx - 22, B - 14, 44)
					_totem(c, cx + 22, B - 14, 44)
					_fire(c, cx, B - 10, true)
				"stone":
					for k in 7:
						var a := PI + TAU * k / 7.0
						_menhir(c, cx + roundi(cos(a) * 34), B - 30 + roundi(sin(a) * 14) + 14, 7, 20 + k % 3 * 3)
					_menhir(c, cx, B - 20, 11, 32)
				"brick":
					_block(c, cx - 30, B - 18, 60, 14, "mud", 2)
					_block(c, cx - 20, B - 30, 40, 12, "mud", 2)
					_r(c, cx - 30, B - 12, 60, 2, A[1])
					_fire(c, cx, B - 30, true)
					_r(c, cx - 4, B - 18, 8, 14, P.INK_SOFT)
				_:
					_block(c, cx - 14, B - 12, 28, 8, "stone", 1)
					_pole(c, cx, B - 62, cx, B - 12, P.WOOD, 2)
					_el(c, cx + 0.5, B - 62, 9, 9, P.INK)
					_el(c, cx + 0.5, B - 62, 8, 8, A[2])
					_el(c, cx - 1.5, B - 64, 4, 4, A[3])
					_fire(c, cx - 22, B - 8)
					_fire(c, cx + 22, B - 8)
		"tower":
			_shadow(c, L + 12, R - 12, B, 12)
			if id == "stone":
				_block(c, cx - 14, B - 16, 28, 14, "stone", 2)
			_lookout(c, cx, B - 2, 36, 30, _hwall(c, 1) if id != "timber" else "hide", "cone")

## Drying rack: two posts, a crossbar, hides hanging.
static func _rack(c: Dictionary, x: int, by: int, w: int) -> void:
	_pole(c, x, by - 24, x, by)
	_pole(c, x + w, by - 24, x + w, by)
	_pole(c, x - 2, by - 22, x + w + 2, by - 22)
	for k in range(x + 3, x + w - 5, 9):
		_mpoly(c, _pv([k, by - 21, k + 7, by - 21, k + 8, by - 9, k + 4, by - 7, k - 1, by - 10]))
		_paint(c, "hide", 1 if (k / 9) % 2 == 0 else 0)

static func _log(c: Dictionary, x: int, by: int, w: int) -> void:
	_ri(c, x, by - 5, w, 5, P.BARK[2])
	_r(c, x, by - 5, w, 1, P.BARK[3])
	_el(c, x + w, by - 2.5, 3, 3, P.INK)
	_el(c, x + w, by - 2.5, 2, 2, P.PLANK[3])

## Raised cache platform: four poles, deck, hide-wrapped bundles.
static func _cache_platform(c: Dictionary, cx: int, by: int, w: int, h: int) -> void:
	var x0 := cx - w / 2
	for lx in [x0 + 3, x0 + w - 6]:
		_ri(c, lx, by - h, 3, h, P.WOOD[2])
	_block(c, x0, by - h - 3, w, 4, "planks")
	_mell(c, cx - 8, by - h - 9, 10, 7)
	_paint(c, "hide", 0)
	_mell(c, cx + 9, by - h - 8, 9, 6)
	_paint(c, "hide", 1)
	_r(c, cx - 8, by - h - 14, 1, 10, P.ROPE[0])
	_r(c, cx + 9, by - h - 13, 1, 9, P.ROPE[0])
	_ln(c, cx + 2, by, cx + 12, by - h - 2, P.WOOD[3])

static func _basket(c: Dictionary, cx: int, by: int, w: int, h: int) -> void:
	_mrect(c, cx - w / 2, by - h, w, h)
	_paint(c, "reed")
	_ri(c, cx - w / 2 - 1, by - h - 1, w + 2, 2, P.THATCH[3])
	_r(c, cx - w / 2 + 1, by - h - 3, w - 2, 2, P.WHEAT[2])

## Big woven granary basket on stones, with a straw lid.
static func _granary_basket(c: Dictionary, cx: int, by: int, rx: int, h: int) -> void:
	_ri(c, cx - rx + 2, by - 3, 4, 3, WSTONE[2])
	_ri(c, cx + rx - 6, by - 3, 4, 3, WSTONE[2])
	_mell(c, cx, by - h / 2.0 - 2, rx, h / 2.0)
	_paint(c, "reed", 0)
	_pr(c, cx + rx / 3, by - h, rx / 2, h - 3, "reed", -1)
	_cone(c, cx, by - h - 10, by - h + 1, rx + 2, 3, "thatch", true)

## Sun shade: four posts and a flat reed roof.
static func _ramada(c: Dictionary, x0: int, x1: int, by: int, h: int) -> void:
	for x in [x0 + 2, x1 - 4]:
		_ri(c, x, by - h, 2, h, P.WOOD[2])
	_block(c, x0, by - h - 6, x1 - x0, 6, "reed", 0)
	_r(c, x0, by - h - 1, x1 - x0, 1, P.THATCH[0])
	for x in range(x0 + 2, x1 - 2, 5):
		_r(c, x, by - h, 2, 2, P.THATCH[1])

## Carved totem pole: stacked faces in wood with the style colour, wings on top.
static func _totem(c: Dictionary, cx: int, by: int, h: int) -> void:
	var A: Array = c["acc"]
	_block(c, cx - 4, by - h, 9, h, "logs")
	for k in range(0, h - 10, 11):
		var y := by - h + 8 + k
		_r(c, cx - 3, y, 7, 2, P.INK_SOFT)
		_r(c, cx - 2, y, 2, 1, WASH[3])
		_r(c, cx + 2, y, 2, 1, WASH[3])
		_r(c, cx - 1, y + 4, 3, 2, A[1])
	_mpoly(c, _pv([cx - 14, by - h + 2, cx - 4, by - h + 4, cx - 4, by - h + 8, cx - 12, by - h + 6]))
	_paint(c, A[2])
	_mpoly(c, _pv([cx + 15, by - h + 2, cx + 5, by - h + 4, cx + 5, by - h + 8, cx + 13, by - h + 6]))
	_paint(c, A[1])
	_ri(c, cx - 5, by - h - 3, 11, 3, A[2])

## Standing stone.
static func _menhir(c: Dictionary, cx: int, by: int, w: int, h: int) -> void:
	_mpoly(c, _pv([cx - w / 2, by, cx - w / 2 + 1, by - h + 3, cx - 1, by - h, cx + w / 2, by - h + 4, cx + w / 2 + 1, by]))
	_paint(c, "stone", 0)
	_mpoly(c, _pv([cx + 1, by - h + 2, cx + w / 2, by - h + 5, cx + w / 2, by - 1, cx + 1, by - 1]))
	_paint(c, "stone", -1, false)
	_r(c, cx - w / 2 + 1, by - h + 4, 1, h - 6, P.STONE[4])
	_r(c, cx - 1, by - h / 2, 2, 1, GREEN[3])

static func _human1(c: Dictionary, role: String, L: int, R: int, T: int) -> void:
	var B := GB
	var cx := (L + R) / 2
	var id: String = c["id"]
	var wall := _hwall(c, 1)
	var roof := _hroof(c, 1)
	var round := id == "timber" or id == "stone"
	match role:
		"hut":
			_shadow(c, L + 6, R - 6, B, 22)
			if round:
				_roundhouse(c, cx, B - 3, 24, 18, 30, wall, roof)
			else:
				_house(c, L + 9, R - 9, B - 3, 20, 22, _o1(c))
		"house":
			_shadow(c, L + 6, R - 6, B, 24)
			if round:
				_roundhouse(c, L + 30, B - 14, 20, 16, 26, wall, roof)
				_roundhouse(c, R - 30, B - 3, 22, 17, 28, wall, roof)
			else:
				var o := _o1(c)
				o["doors"] = [0.25, 0.75]
				o["wx"] = [0.5]
				_house(c, L + 8, R - 8, B - 3, 21, 24, o)
		"hall":
			_shadow(c, L + 6, R - 6, B, 34)
			if round:
				_roundhouse(c, cx, B - 4, 44, 22, 46, wall, roof)
				_ri(c, cx - 9, B - 32, 18, 2, P.WOOD[2])
			else:
				var o := _o1(c)
				o["doors"] = [0.5]
				o["dw"] = 12
				o["wx"] = [0.18, 0.82]
				_house(c, L + 8, R - 8, B - 4, 28, 34, o)
			_banner(c, L + 4, B - 50, 48)
			_banner(c, R - 10, B - 50, 48)
		"store":
			_shadow(c, L + 8, R - 8, B, 18)
			if id == "adobe":
				_dome(c, cx - 4, B - 3, 20, 30, "adobe")
				_ri(c, cx - 10, B - 36, 12, 4, ADOBE[3])
				_hole(c, cx - 4, B - 3, 8, 8)
				_jar(c, R - 12, B - 2, 6)
			else:
				for x in [L + 12, cx - 2, R - 16]:
					_ri(c, x, B - 8, 5, 6, WSTONE[2])
					_ri(c, x - 1, B - 10, 7, 2, WSTONE[3])
				var o := _o1(c)
				o["doors"] = [0.5]
				o["door"] = "plank"
				o["wx"] = []
				_house(c, L + 10, R - 10, B - 10, 16, 24, o)
		"work":
			_shadow(c, L + 6, R - 6, B, 18)
			var k := "stone" if id == "stone" else "mud"
			_dome(c, R - 26, B - 3, 18, 26, k)
			_ri(c, R - 30, B - 33, 8, 5, _ramp(c, k)[1])
			c["smoke"].append(Vector2i(R - 26, B - 36))
			_hole(c, R - 24, B - 3, 10, 10, P.FIRE[1])
			_r(c, R - 27, B - 8, 6, 3, P.FIRE[3])
			c["lights"].append(Vector2i(R - 24, B - 7))
			_ramada(c, L + 8, cx + 2, B - 2, 18)
			_jar(c, L + 18, B - 1, 6)
			_jar(c, L + 32, B - 1, 5)
		"temple":
			_shadow(c, L + 8, R - 8, B, 30)
			match id:
				"timber":
					_roundhouse(c, cx, B - 12, 24, 16, 34, wall, roof)
					_totem(c, L + 14, B - 2, 50)
					_totem(c, R - 14, B - 2, 50)
				"stone":
					for k in 6:
						var a := PI + TAU * k / 6.0
						_menhir(c, cx + roundi(cos(a) * 36), B - 16 + roundi(sin(a) * 12), 7, 22 + (k % 2) * 4)
					_roundhouse(c, cx, B - 18, 18, 14, 24, wall, roof)
					_menhir(c, cx, B - 2, 10, 26)
				"brick":
					_block(c, cx - 34, B - 16, 68, 14, "mudbrick", 2)
					_block(c, cx - 24, B - 30, 48, 14, "mudbrick", 2)
					_block(c, cx - 12, B - 46, 24, 16, "mudbrick", 2)
					_r(c, cx - 4, B - 16, 8, 14, P.INK_SOFT)
					_r(c, cx - 3, B - 40, 6, 6, P.INK_SOFT)
					_banner(c, cx - 1, B - 70, 24)
				_:
					var o := _o1(c)
					o["doors"] = [0.5]
					o["wx"] = []
					o["dw"] = 10
					_house(c, L + 16, R - 16, B - 4, 26, 24, o)
					_steps(c, cx, B - 4, 12)
					_el(c, cx + 0.5, B - 52, 7, 7, P.INK)
					_el(c, cx + 0.5, B - 52, 6, 6, c["acc"][2])
		"tower":
			_shadow(c, L + 12, R - 12, B, 12)
			_lookout(c, cx, B - 2, 42, 30, "planks", "cone")

## Tier-1 house options (mudbrick + thatch hip / adobe flat).
static func _o1(c: Dictionary) -> Dictionary:
	if c["id"] == "adobe":
		return {"wall": "adobe", "shape": "flat", "vigas": true, "trim": TEAL, "door": "dark", "wx": [0.25], "doors": [0.7], "ww": 5, "wh": 5}
	return {"wall": _hwall(c, 1), "roof": _hroof(c, 1), "shape": "hip", "insk": 0.45, "ov": 4, "door": "dark", "wx": [0.25], "doors": [0.68], "ww": 5, "wh": 5}

## Roundhouse: round wall, thatch/turf cone with a ragged eave, dark doorway.
static func _roundhouse(c: Dictionary, cx: int, by: int, rx: int, wh: int, rh: int, wall: String, roof: String) -> void:
	_cyl(c, cx, by - wh, by, rx - 2, wall)
	_hole(c, cx + 2, by, 9, 13)
	if wall == "plaster":
		for k in [-0.7, -0.35, 0.35, 0.7]:
			_r(c, cx + roundi(k * rx), by - wh + 2, 1, wh - 5, P.WOOD[1])
	_cone(c, cx, by - wh - rh, by - wh + 2, rx + 2, 4, roof, true)

static func _steps(c: Dictionary, cx: int, by: int, w: int) -> void:
	_block(c, cx - w / 2 - 2, by - 2, w + 4, 3, "stone")
	_block(c, cx - w / 2, by - 4, w, 2, "stone")

## Rectangular house standing on by. Keys of o (all optional):
##   wall/wall2 (pattern; wall2 = upper storeys), roof, shape hip|gable|step|front|flat, insk (hip inset
##   per px of roof height), ov (overhang), st (storeys), doors [x fractions], door plank|arch|dark|double,
##   dw/dh, wx/wx2 [x fractions] ground/upper windows, ww/wh, chim [x fractions], chimk, beams, jetty,
##   plinth, quoins, vigas, lintel, shut (shutter ramp), dome (pattern on a flat roof), trim (ramp), d.
static func _house(c: Dictionary, x0: int, x1: int, by: int, wh: int, rh: int, o: Dictionary) -> void:
	var w := x1 - x0
	var cx := (x0 + x1) / 2
	var wall: String = o.get("wall", "plaster")
	var wall2: String = o.get("wall2", wall)
	var roof: String = o.get("roof", "thatch")
	var shape: String = o.get("shape", "hip")
	var ov: int = o.get("ov", 3)
	var st: int = o.get("st", 1)
	var trim: Array = o.get("trim", P.WOOD)
	var top := by - wh
	var RR := _ramp(c, roof)
	var sh := wh / st
	# roof planes behind a front gable
	if shape == "front" or shape == "step":
		var ay := top - rh
		var d: int = o.get("d", 9)
		_mpoly(c, _pv([x0 - 1, top, x0 - 1, top - d, cx, ay - d, cx, ay]))
		_paint(c, roof, 0)
		_mpoly(c, _pv([cx, ay, cx, ay - d, x1 + 1, top - d, x1 + 1, top]))
		_paint(c, roof, -1)
		_ln(c, cx, ay - d, cx, ay - 1, RR[3])
	if shape == "flat":
		var d: int = o.get("d", 8)
		_block(c, x0, top - d, w, d, wall)
		_pr(c, x0, top - d, w, 1, wall, 1)
		_pr(c, x0 + 3, top - d + 3, w - 6, d - 3, wall, -1)
	# walls, one storey at a time (the ground storey last-drawn on top of a jetty)
	for k in range(st - 1, -1, -1):
		var yb := by - k * sh
		var yt := yb - sh if k < st - 1 else top
		var kind := wall if k == 0 else wall2
		var jx := 2 if o.get("jetty", false) and k > 0 else 0
		_block(c, x0 - jx, yt, w + 2 * jx, yb - yt, kind, 3 if k == st - 1 and shape != "flat" and shape != "step" else 0)
		if k == st - 1 and shape == "flat":
			_pr(c, x0, yt, w, 1, kind, 1)
		if o.get("beams", false) and kind == "plaster":
			_beams(c, x0 - jx, yt, w + 2 * jx, yb - yt)
		if k > 0:
			_ri(c, x0 - jx - 1, yb - 2, w + 2 * jx + 2, 2, P.WOOD[1] if kind == "plaster" else _ramp(c, kind)[3])
		var wxs: Array = o.get("wx", [0.2, 0.8]) if k == 0 else o.get("wx2", [0.2, 0.5, 0.8] if w > 70 else [0.25, 0.75])
		var ww: int = o.get("ww", 6)
		var whh: int = o.get("wh", 7)
		for f in wxs:
			var wxp := x0 + roundi(w * float(f)) - ww / 2
			var wy := yb - sh + maxi((sh - whh) / 2 - 1, 3)
			if o.get("lintel", false):
				_ri(c, wxp - 1, wy - 3, ww + 2, 2, WSTONE[4])
			_win(c, wxp, wy, ww, whh, trim)
			var sr: Array = o.get("shut", [])
			if not sr.is_empty():
				_ri(c, wxp - 3, wy, 2, whh, sr[2])
				_ri(c, wxp + ww + 1, wy, 2, whh, sr[1])
	if o.get("quoins", false):
		for y in range(top + 3, by - 3, 4):
			var qw := 4 if (y / 4) % 2 == 0 else 3
			_r(c, x0, y, qw, 3, WSTONE[4] if wall == "ashlar" and c["id"] != "stone" else P.STONE[4])
			_r(c, x1 - qw, y, qw, 3, P.STONE[3])
	if o.get("vigas", false):
		for x in range(x0 + 3, x1 - 3, 8):
			_ri(c, x, top + 2, 2, 2, P.WOOD[2])
	var pl: String = o.get("plinth", "")
	if pl != "":
		_block(c, x0 - 1, by - 4, w + 2, 4, pl)
	# doors
	var dw: int = o.get("dw", 8)
	var dh: int = o.get("dh", mini(15, sh - 3))
	for f in o.get("doors", [0.5]):
		var dx := x0 + roundi(w * float(f))
		match o.get("door", "plank"):
			"dark":
				_hole(c, dx, by, dw, dh)
			"arch":
				_door(c, dx, by, dw, dh, trim, true)
			"double":
				_door(c, dx - dw / 4, by, dw / 2, dh, trim)
				_door(c, dx + dw / 4, by, dw / 2, dh, trim)
			_:
				_door(c, dx, by, dw, dh, trim)
	# gable front (plain or crow-stepped) in the wall material
	if shape == "front" or shape == "step":
		var ay := top - rh
		if shape == "step":
			var n := 4
			var si := (w / 2 - 3) / n
			var sth := rh / n
			for i in n:
				_mrect(c, x0 + i * si, top - (i + 1) * sth, w - 2 * i * si, sth + 1)
			_mrect(c, cx - 3, ay - 3, 6, 4)
			_paint(c, wall, 0)
			for i in n:
				var yy := top - (i + 1) * sth
				_ri(c, x0 + i * si - 1, yy - 1, si + 1, 2, WSTONE[3])
				_ri(c, x1 - (i + 1) * si, yy - 1, si + 1, 2, WSTONE[2])
			_ri(c, cx - 4, ay - 5, 8, 2, WSTONE[3])
			_r(c, x0, top, w, 2, _ramp(c, wall)[1])
		else:
			_mpoly(c, _pv([x0, top + 1, cx, ay, x1, top + 1]))
			_paint(c, wall, 0)
			_pole(c, x0 - 2, top + 1, cx, ay - 1, trim, 2)
			_pole(c, x1 + 1, top + 1, cx, ay - 1, trim, 2)
		var gw := 5
		_win(c, cx - gw / 2, top - rh / 2 - 2, gw, 6, trim)
	# hip / side-gable roof over the wall top
	if shape == "hip" or shape == "gable":
		var ins: int = o.get("ins", roundi(rh * float(o.get("insk", 0.4))) if shape == "hip" else 2)
		var ey := top + 2
		var rt := top - rh
		var lx := x0 - ov
		var rx := x1 + ov
		_mpoly(c, _pv([lx, ey, rx, ey, rx - ins, rt, lx + ins, rt]))
		_paint(c, roof, 0)
		if roof == "thatch" or roof == "reed" or roof == "turf":
			_fringe(c, lx + 1, rx - 1, ey, roof)
		_mpoly(c, _pv([lx + 1, ey - 1, lx + 5, ey - 1, lx + ins + 4, rt + 1, lx + ins + 1, rt + 1]))
		_paint(c, roof, 1, false)
		_mpoly(c, _pv([rx - 5, ey - 1, rx - 1, ey - 1, rx - ins - 1, rt + 1, rx - ins - 4, rt + 1]))
		_paint(c, roof, -1, false)
		_pr(c, lx + 2, ey - 2, rx - lx - 4, 2, roof, -1)
		_ri(c, lx + ins - 1, rt - 2, rx - lx - 2 * ins + 2, 3, RR[1])
		_r(c, lx + ins - 1, rt - 2, rx - lx - 2 * ins + 2, 1, RR[3])
		if o.get("dormer", false):
			for f in [0.3, 0.7]:
				var dx := x0 + roundi(w * f)
				_block(c, dx - 5, rt + rh / 2 - 4, 10, 9, wall2)
				_win(c, dx - 2, rt + rh / 2 - 2, 4, 5, trim)
				_spire(c, dx, rt + rh / 2 - 4, 14, 7, roof, false)
	if shape == "flat" and o.get("dome", "") != "":
		_dome(c, cx + o.get("domex", 0), top - 3, mini(w / 4, 16), mini(w / 4, 16) + 2, o["dome"])
		_ri(c, cx + o.get("domex", 0), top - 4 - mini(w / 4, 16) - 6, 1, 5, P.BRASS[2])
	# chimneys rise out of the roof
	for f in o.get("chim", []):
		var chx := x0 + roundi(w * float(f)) - 3
		var cht := top - rh - 6 if shape != "flat" else top - 16
		_chim(c, chx, cht, 6, (rh / 2 + 6) if shape != "flat" else 10, o.get("chimk", "stone"))

## Half-timber frame over a plaster wall: posts, rails, braces in dark wood.
static func _beams(c: Dictionary, x: int, y: int, w: int, h: int) -> void:
	var D: Array = P.WOOD
	var n := maxi(roundi(w / 13.0), 2)
	for i in n + 1:
		var px := x + roundi(float(w - 3) * i / n)
		_r(c, px, y, 3, h, D[1])
		_r(c, px, y, 1, h, D[2])
		if i < n and i % 2 == 0:
			var nx := x + roundi(float(w - 3) * (i + 1) / n)
			_ln(c, px + 2, y + h - 2, nx, y + 3, D[1], 2)
	_r(c, x, y, w, 2, D[1])
	_r(c, x, y + h - 2, w, 2, D[1])
	_r(c, x, y + h - 2, w, 1, D[2])

static func _human2(c: Dictionary, role: String, t: int, L: int, R: int, T: int) -> void:
	var B := GB
	var cx := (L + R) / 2
	var id: String = c["id"]
	var o := _hs(c, t)
	var step: bool = o["shape"] == "step"
	var flat: bool = o["shape"] == "flat"
	var rhk: float = o.get("rhk", 1.0)
	var st := 1 if t == 2 else (2 if t == 3 else (3 if id == "brick" else 2))
	var sh := 24 if st == 1 else 21
	var wh := sh * st
	var roof: String = o["roof"]
	match role:
		"hut":
			_shadow(c, L + 5, R - 5, B, 24)
			o["st"] = st
			o["chim"] = [0.78]
			o["wx"] = [0.22, 0.78] if t == 2 else [0.2, 0.8]
			if step:
				o["wx"] = [0.25, 0.75]
			_house(c, L + 7, R - 7, B - 3, wh, roundi((24 if step else 28) * rhk) - (4 if st > 1 else 0), o)
		"house":
			_shadow(c, L + 5, R - 5, B, 24)
			o["st"] = st
			if step:
				var o2 := o.duplicate()
				o2["wx"] = [0.25, 0.75]
				o2["chim"] = [0.8]
				o["wx"] = [0.25, 0.75]
				o["chim"] = []
				_house(c, L + 6, cx - 1, B - 3, wh, 24, o)
				_house(c, cx + 2, R - 6, B - 3, wh + (6 if t >= 3 else 0), 24, o2)
			else:
				o["doors"] = [0.25, 0.75]
				o["wx"] = [0.08, 0.42, 0.58, 0.92]
				o["wx2"] = [0.12, 0.37, 0.63, 0.88]
				o["chim"] = [0.3, 0.72] if not flat else []
				if flat:
					o["dome"] = o.get("dome", "")
					o["domex"] = 22
				_house(c, L + 7, R - 7, B - 3, wh, roundi(30 * rhk) - (4 if st > 1 else 0), o)
		"hall":
			_shadow(c, L + 5, R - 5, B, 40)
			o["st"] = 1 if t == 2 else 2
			o["dw"] = 14
			o["door"] = "double" if t == 2 else "arch"
			o["wx"] = [0.12, 0.3, 0.7, 0.88]
			o["wx2"] = [0.12, 0.3, 0.5, 0.7, 0.88]
			o["chim"] = [0.15, 0.85] if not flat else []
			var hwh := 28 if t == 2 else 46
			if step:
				o["wx"] = [0.2, 0.8]
				o["wx2"] = [0.2, 0.5, 0.8]
				var ow := o.duplicate()
				ow["chim"] = []
				ow["doors"] = []
				ow["wx"] = [0.5]
				ow["wx2"] = [0.5]
				_house(c, L + 6, L + 40, B - 6, hwh - 4, 22, ow)
				_house(c, R - 40, R - 6, B - 6, hwh - 4, 22, ow)
				_house(c, L + 38, R - 38, B - 3, hwh + 10, 30, o)
			else:
				if flat:
					o["dome"] = "wash" if t < 4 else "teal"
				_house(c, L + 7, R - 7, B - 3, hwh, roundi(40 * rhk) if t == 2 else roundi(34 * rhk), o)
			_steps(c, cx, B - 3, 18)
			if t >= 3:
				var tw := 24
				var tt := B - 3 - hwh - 44
				_block(c, cx - tw / 2, tt, tw, B - 3 - hwh - tt + 6, o["wall"] if id != "timber" else "stone")
				if t == 4:
					_clock(c, cx, tt + 12, 7)
				else:
					_win(c, cx - 3, tt + 8, 6, 8)
				if flat:
					_dome(c, cx, tt, 14, 16, roof if t == 4 else "wash")
				elif step:
					_spire(c, cx, tt + 1, tw + 6, 30, roof)
				else:
					_spire(c, cx, tt + 1, tw + 8, 34 if id == "stone" else 26, roof)
			_banner(c, L + 3, B - 74, 70)
			_banner(c, R - 16, B - 74, 70)
		"store":
			_shadow(c, L + 5, R - 5, B, 22)
			o["st"] = 1
			o["wx"] = []
			o["wx2"] = []
			o["doors"] = [0.5]
			o["door"] = "double"
			o["dw"] = 18
			o["dh"] = 16
			o["chim"] = []
			o["dormer"] = false
			if flat:
				o["dome"] = ""
			var swh := 24 if t == 2 else 32
			_house(c, L + 8, R - 8, B - 3, swh, roundi(26 * rhk), o)
			if t >= 3 and not flat and not step:
				_ri(c, cx - 4, B - 3 - swh - 2, 8, 7, P.INK_SOFT)
			_crate(c, R - 13, B, 9, 8)
			_sack(c, L + 10, B, 7, 8)
		"work":
			_shadow(c, L + 5, R - 5, B, 22)
			o["st"] = 1 if t < 4 else 2
			o["chim"] = []
			o["dormer"] = false
			if flat:
				o["dome"] = ""
			if t == 4:
				# factory: long hall with a sawtooth roof and a tall stack
				var x0 := L + 6
				var x1 := R - 18
				var fwh := 34
				o["wx"] = [0.15, 0.38, 0.62, 0.85]
				o["wx2"] = [0.15, 0.38, 0.62, 0.85]
				o["doors"] = [0.5]
				o["door"] = "double"
				o["dw"] = 14
				o["shape"] = "flat"
				o["dome"] = ""
				o["vigas"] = false
				o["shut"] = []
				for i in 3:
					var sx: int = x0 + 2 + i * (x1 - x0 - 4) / 3
					var sw := (x1 - x0 - 4) / 3
					_mpoly(c, _pv([sx, B - 3 - fwh - 6, sx, B - 3 - fwh - 20, sx + sw, B - 3 - fwh - 6]))
					_paint(c, roof if roof != "adobe" else "wash", 0)
					_r(c, sx + 1, B - 3 - fwh - 18, 2, 11, _glass(c)[1])
				_house(c, x0, x1, B - 3, fwh, 0, o)
				_chim(c, R - 15, B - 96, 9, 93, "brick" if id != "stone" else "stone")
				for y in [B - 90, B - 70]:
					_r(c, R - 16, y, 11, 2, P.INK_SOFT)
			else:
				var x1 := R - 28
				o["wx"] = [0.25]
				o["doors"] = [0.65]
				o["chim"] = [0.75] if not flat else []
				_house(c, L + 6, x1, B - 3, 24 if t == 2 else 30, roundi(26 * rhk), o)
				# open forge shed: posts, roof slab, glowing hearth, anvil
				_ri(c, R - 10, B - 26, 3, 24, P.WOOD[2])
				_block(c, x1 - 2, B - 32, R - x1 - 2, 6, roof if roof != "adobe" else "reed")
				_ri(c, x1 + 2, B - 14, 12, 10, _ramp(c, o["wall"])[1])
				_r(c, x1 + 4, B - 12, 8, 3, P.FIRE[3])
				_r(c, x1 + 4, B - 10, 8, 1, P.FIRE[2])
				c["lights"].append(Vector2i(x1 + 8, B - 12))
				_ri(c, R - 12, B - 8, 8, 3, P.METAL[2])
				_r(c, R - 12, B - 8, 8, 1, P.METAL[4])
				_ri(c, R - 10, B - 5, 3, 4, P.METAL[1])
				var stack := R - 26
				_chim(c, stack, B - 60, 8, 34, "brick" if id == "brick" else "stone")
		"temple":
			_shadow(c, L + 7, R - 7, B, 34)
			_temple(c, t, L, R, o)
		"tower":
			_shadow(c, L + 10, R - 10, B, 14)
			if t == 2:
				_lookout(c, cx, B - 2, 44, 30, "planks", roof if not flat else "reed")
			else:
				var tk: String = o["wall"] if id != "timber" else "stone"
				var tw := 34
				var th := 64 if t == 3 else 80
				_block(c, cx - tw / 2, B - 3 - th, tw, th, tk, 0)
				_block(c, cx - tw / 2 - 2, B - 6, tw + 4, 4, "stone")
				for y in [B - 3 - th + 16, B - 3 - th + 40]:
					_r(c, cx - 1, y, 2, 8, P.INK)
				_hole(c, cx, B - 3, 9, 14)
				if t == 3 or flat:
					_cren(c, cx - tw / 2 - 2, cx + tw / 2 + 2, B - 3 - th + 2, tk)
					_banner(c, cx - 1, B - 3 - th - 30, 24)
				else:
					_win(c, cx - 3, B - 3 - th + 26, 6, 8)
					_ri(c, cx - tw / 2 - 2, B - 3 - th, tw + 4, 4, P.WOOD[2])
					_spire(c, cx, B - 3 - th, tw + 8, 36, roof)

## Temple at tier 2-4: hall + belfry / church + spire tower / cathedral (adobe: domes and minarets).
static func _temple(c: Dictionary, t: int, L: int, R: int, o: Dictionary) -> void:
	var B := GB
	var cx := (L + R) / 2
	var id: String = c["id"]
	var wall: String = o["wall"]
	var roof: String = o["roof"]
	var flat: bool = o["shape"] == "flat"
	var tk := wall if id != "timber" else ("planks" if t == 2 else "stone")
	o["st"] = 1
	o["wx"] = []
	o["doors"] = []
	o["chim"] = []
	o["dormer"] = false
	o["shut"] = []
	if flat:
		o["dome"] = ""
		_house(c, L + 10, R - 10, B - 4, 30 + t * 2, 0, o)
		_dome(c, cx, B - 4 - 32 - t * 2, 22 + t * 2, 26 + t * 3, "wash" if t < 4 else "teal")
		_ri(c, cx, B - 4 - 32 - t * 2 - 26 - t * 3 - 8, 1, 7, P.BRASS[2])
		_ri(c, cx - 2, B - 4 - 32 - t * 2 - 26 - t * 3 - 11, 4, 3, P.BRASS[3])
		for k in [-1, 1]:
			if t >= 3:
				var mx: int = cx + k * 40
				_block(c, mx - 5, B - 74 - t * 6, 10, 70 + t * 6, wall)
				_ri(c, mx - 7, B - 56 - t * 6, 14, 3, ADOBE[3])
				_dome(c, mx, B - 74 - t * 6, 6, 9, "teal" if t == 4 else "wash")
		for f in [-22, -8, 8, 22] if t >= 3 else [-14, 14]:
			_lancet(c, cx + f, B - 26, 6, 14)
		_door(c, cx, B - 4, 12, 18, TEAL, true)
		return
	_house(c, L + 10, R - 10, B - 4, 30, 34 if id != "stone" else 40, o)
	for f in [-28, -18, 18, 28]:
		_lancet(c, cx + f, B - 26, 5, 13)
	if t == 2:
		_block(c, cx - 7, B - 4 - 30 - 46, 14, 16, tk)
		_r(c, cx - 4, B - 4 - 30 - 42, 8, 8, P.INK_SOFT)
		_el(c, cx, B - 4 - 30 - 37, 2.5, 3, P.BRASS[2])
		_spire(c, cx, B - 4 - 30 - 46, 20, 20, roof)
		_door(c, cx, B - 4, 12, 17, P.WOOD, true)
		_steps(c, cx, B - 4, 16)
		return
	var towers := [cx] if t == 3 else [cx - 24, cx + 24]
	var tw := 24 if t == 3 else 20
	var th := 74 if t == 3 else 84
	for tx: int in towers:
		_block(c, tx - tw / 2, B - 4 - th, tw, th, tk)
		_lancet(c, tx, B - 4 - th + 8, 6, 12)
		if t == 4:
			_win(c, tx - 3, B - 4 - th + 34, 6, 8)
		_spire(c, tx, B - 4 - th, tw + 6, 40 if id == "stone" else 32, roof)
	if t == 4:
		_el(c, cx + 0.5, B - 52, 8, 8, P.INK)
		_el(c, cx + 0.5, B - 52, 7, 7, _glass(c)[1])
		_el(c, cx + 0.5, B - 52, 4, 4, _glass(c)[3])
		c["win"].append(Rect2i(cx - 7, B - 59, 15, 15))
	else:
		_clock(c, cx, B - 4 - th + 30, 6)
	_door(c, cx, B - 4, 12, 18, P.WOOD, true)
	_steps(c, cx, B - 4, 16)

# --- Dispatch -----------------------------------------------------------------------------------------------

static func _buildings(c: Dictionary) -> void:
	for role: String in CD.ROLES:
		var sz: Vector2i = CD.ROLE_SIZE[role]
		var L := ML
		var R := ML + sz.x * 32
		var T := GB + 1 - sz.y * 32
		for t in CD.TECH_MAX + 1:
			c["bevel"] = true
			c["rt"] = ROOF_TONE[Px.hash3(CD.ROLES.find(role), t, c["seed"]) % ROOF_TONE.size()]
			if c["alien"]:
				_alien(c, role, t, L, R, T)
			else:
				_human(c, role, t, L, R, T)
			c["bevel"] = false
			c["rt"] = 0
			_emit(c, "%s/%d" % [role, t], Vector2i(ML + sz.x * 16, GB))

# --- Aliens -----------------------------------------------------------------------------------------------
# Hive: chitin pods -> ribbed domes -> termite spires, acid-green pores. Crystal: shard clusters ->
# faceted geode domes -> prism spires with a floating ring, cyan glow. Spore: small mushrooms -> big
# mushroom houses -> giant stalk towers, pink glow. Pods -> domes -> spires as the tier rises.

## Shaded ellipse body (pods, puffballs, bulbs): dark rim lower right, lit spot upper left.
static func _blob(c: Dictionary, cx: float, cy: float, rx: float, ry: float, kind: String, ink: bool = true) -> void:
	_mell(c, cx, cy, rx, ry)
	_paint(c, kind, -1, ink)
	_mell(c, cx - rx * 0.1, cy - ry * 0.1, rx * 0.86, ry * 0.86)
	_paint(c, kind, 0, false)
	_mell(c, cx - rx * 0.36, cy - ry * 0.4, rx * 0.36, ry * 0.3)
	_paint(c, kind, 1, false)

## Glowing pore / round window (recorded for the night glow).
static func _pore(c: Dictionary, cx: float, cy: float, rx: float, ry: float) -> void:
	var g := _glass(c)
	_el(c, cx, cy, rx + 1, ry + 1, P.INK)
	_el(c, cx, cy, rx, ry, g[1])
	_el(c, cx - rx * 0.2, cy - ry * 0.2, rx * 0.6, ry * 0.6, g[2])
	_px(c, roundi(cx - rx * 0.4), roundi(cy - ry * 0.4), g[3])
	c["win"].append(Rect2i(floori(cx - rx), floori(cy - ry), ceili(rx * 2), ceili(ry * 2)))

## A big glow point (alien braziers, eyes, cores): pore + light.
static func _eye(c: Dictionary, cx: int, cy: int, r: float) -> void:
	_pore(c, cx, cy, r, r)
	c["lights"].append(Vector2i(cx, cy))

## Hive termite spire: stacked bulging segments narrowing upward, ring seams, pores, glowing tip.
static func _hspire(c: Dictionary, cx: int, by: int, w: int, h: int, pores: bool = true) -> void:
	var n := maxi(h / 13, 3)
	var lp := PackedVector2Array()
	var rp := PackedVector2Array()
	for i in n + 1:
		var y := by - h * i / float(n)
		var f := 1.0 - 0.72 * i / float(n)
		var bul := 1.5 if i % 2 == 1 else 0.0
		lp.append(Vector2(cx - w * 0.5 * f - bul, y))
		rp.append(Vector2(cx + w * 0.5 * f + bul, y))
	var pts := lp.duplicate()
	for i in range(n, -1, -1):
		pts.append(rp[i])
	_mpoly(c, pts)
	_mell(c, cx, by - h, w * 0.16 + 2, 4)
	_paint(c, "chitin", 0)
	var lit := PackedVector2Array()
	var drk := PackedVector2Array()
	for i in n + 1:
		lit.append(lp[i] + Vector2(1, 0))
		drk.append(rp[i] - Vector2(1, 0))
	for i in range(n, -1, -1):
		lit.append(lp[i] + Vector2(maxf(2.0, w * 0.16 * (1.0 - 0.6 * i / float(n))), 0))
		drk.append(rp[i] - Vector2(maxf(2.0, w * 0.2 * (1.0 - 0.6 * i / float(n))), 0))
	_mpoly(c, lit)
	_paint(c, "chitin", 1, false)
	_mpoly(c, drk)
	_paint(c, "chitin", -1, false)
	for i in range(1, n):
		var y := roundi(lp[i].y)
		_r(c, roundi(lp[i].x) + 1, y, roundi(rp[i].x - lp[i].x) - 2, 1, P.INK_SOFT)
		_r(c, roundi(lp[i].x) + 2, y + 1, roundi(rp[i].x - lp[i].x) - 5, 1, CHITIN[3])
		if pores and i % 2 == 0 and i < n - 1:
			_pore(c, cx + (2 if i % 4 == 0 else -2), y + 5, 1.5, 2)
	if pores:
		_eye(c, cx, by - h + 1, 2)

## Hive dome: ribbed chitin dome with plate seams and pores.
static func _hdome(c: Dictionary, cx: int, by: int, rx: int, ry: int, door: bool = true) -> void:
	_dome(c, cx, by, rx, ry, "chitin")
	for k in [-0.62, -0.2, 0.25, 0.66]:
		_ln(c, cx + roundi(k * rx), by - 2, cx + roundi(k * rx * 0.45), by - roundi(ry * 0.86), P.INK_SOFT)
	if door:
		_hole(c, cx + 1, by, 9, 12, CHITIN[0])
		_pore(c, cx + 1, by - 5, 2, 3)
	if rx >= 18:
		_pore(c, cx - rx * 0.55, by - ry * 0.35, 2, 2.5)
		_pore(c, cx + rx * 0.55, by - ry * 0.4, 2, 2.5)
	_spike(c, cx - roundi(rx * 0.3), by - roundi(ry * 0.92), -1)

## Small curved chitin thorn.
static func _spike(c: Dictionary, x: int, y: int, d: int) -> void:
	_mpoly(c, _pv([x - 2, y + 2, x + 2, y + 2, x + d * 3, y - 5]))
	_paint(c, CHITIN[4])

## Hive pod: an upright chitin egg with a glowing slit door.
static func _hpod(c: Dictionary, cx: int, by: int, rx: int, ry: int, door: bool = true) -> void:
	_blob(c, cx, by - ry, rx, ry, "chitin")
	if door:
		_mell(c, cx + 1, by - ry * 0.55, 3, ry * 0.45)
		_paint(c, CHITIN[0])
		_pore(c, cx + 1, by - ry * 0.5, 1.5, ry * 0.3)

## Crystal prism shard: lit left face, dark right strip, bright tip facet, white edge glint.
static func _shard(c: Dictionary, cx: int, by: int, w: int, h: int, lean: int = 0, core: bool = false) -> void:
	var sh := minf(w * 0.8, h * 0.35)
	var xl := cx - w / 2
	var xr := cx + w / 2 + (w % 2)
	var xm := cx - w / 6
	_mpoly(c, _pv([xl, by, xr, by, xr + lean, by - h + sh, cx + lean, by - h, xl + lean, by - h + sh]))
	_paint(c, "crystal", 0)
	_mpoly(c, _pv([xl + 1, by - 1, xm, by - 1, xm + lean, by - h + sh, xl + 1 + lean, by - h + sh]))
	_paint(c, "crystal", 1, false)
	_mpoly(c, _pv([xr - maxi(w / 5, 1), by - 1, xr, by - 1, xr + lean, by - h + sh, xr - maxi(w / 5, 1) + lean, by - h + sh]))
	_paint(c, "crystal", -1, false)
	_mpoly(c, _pv([xl + 1 + lean, by - h + sh, cx + lean, by - h + 1, xm + lean, by - h + sh]))
	_paint(c, "crystal", 2, false)
	_ln(c, xl + 1 + lean, roundi(by - h + sh), xl + 1, by - roundi(h * 0.35), CRYSTAL[5])
	if core:
		var g := _glass(c)
		var cy := by - roundi(h * 0.4)
		_r(c, cx - 1, cy - 3, 3, 7, P.INK)
		_r(c, cx, cy - 2, 1, 5, g[2])
		c["win"].append(Rect2i(cx - 1, cy - 3, 3, 7))

## Faceted crystal dome (geode): lit left facet, bright top facet, mid front facet, dark right.
static func _cdome(c: Dictionary, cx: float, by: float, rx: float, ry: float, door: bool = true) -> void:
	_mpoly(c, _pv([cx - rx, by, cx - rx * 0.92, by - ry * 0.5, cx - rx * 0.5, by - ry * 0.94, cx + rx * 0.15, by - ry,
		cx + rx * 0.72, by - ry * 0.74, cx + rx, by - ry * 0.25, cx + rx, by]))
	_paint(c, "crystal", -1)
	_mpoly(c, _pv([cx - rx + 1, by - 1, cx - rx * 0.91, by - ry * 0.5, cx - rx * 0.49, by - ry * 0.92, cx - rx * 0.1, by - ry * 0.56, cx - rx * 0.35, by - 1]))
	_paint(c, "crystal", 1, false)
	_mpoly(c, _pv([cx - rx * 0.48, by - ry * 0.93, cx + rx * 0.15, by - ry + 1, cx + rx * 0.7, by - ry * 0.73, cx + rx * 0.2, by - ry * 0.5, cx - rx * 0.1, by - ry * 0.56]))
	_paint(c, "crystal", 2, false)
	_mpoly(c, _pv([cx - rx * 0.35, by - 1, cx - rx * 0.1, by - ry * 0.56, cx + rx * 0.2, by - ry * 0.5, cx + rx * 0.45, by - 1]))
	_paint(c, "crystal", 0, false)
	_ln(c, roundi(cx - rx * 0.49), roundi(by - ry * 0.9), roundi(cx - rx * 0.88), roundi(by - ry * 0.5), CRYSTAL[5])
	if door:
		_hole(c, roundi(cx + rx * 0.05), roundi(by), 9, mini(roundi(ry * 0.5), 13), ROCK[0])
		_r(c, roundi(cx + rx * 0.05) - 2, roundi(by) - 4, 5, 3, CRYSTAL_GLOW[1])
	if rx >= 16:
		_shardwin(c, roundi(cx - rx * 0.6), roundi(by - ry * 0.3))
		_shardwin(c, roundi(cx + rx * 0.62), roundi(by - ry * 0.32))

## Diamond-shaped glowing facet window.
static func _shardwin(c: Dictionary, cx: int, cy: int) -> void:
	var g := _glass(c)
	_mpoly(c, _pv([cx, cy - 4, cx + 3, cy, cx, cy + 4, cx - 3, cy]))
	_paint(c, g[1])
	_r(c, cx - 1, cy - 1, 2, 2, g[2])
	_px(c, cx - 1, cy - 2, g[3])
	c["win"].append(Rect2i(cx - 3, cy - 4, 6, 8))

## Rough rock lumps (crystal bases).
static func _rocks(c: Dictionary, cx: int, by: int, w: int) -> void:
	for k in 3:
		var rx := w * (0.22 + 0.06 * (k % 2))
		_blob(c, cx - w * 0.3 + k * w * 0.3, by - rx * 0.55, rx, rx * 0.6, "rock")

## Floating ring round a spire (one half: back or front), glow band with INK edges.
static func _ring(c: Dictionary, cx: int, cy: int, rx: int, ry: int, front: bool) -> void:
	var g := _glass(c)
	var im: Image = c["im"]
	var ya := cy if front else cy - ry - 1
	var yb := cy + ry + 2 if front else cy
	for y in range(ya, yb):
		var dy := (y + 0.5 - cy) / (ry + 1.0)
		if absf(dy) > 1.0:
			continue
		var ho := roundi((rx + 1) * sqrt(1.0 - dy * dy))
		var di := (y + 0.5 - cy) / maxf(ry - 1.5, 0.5)
		var hi := roundi((rx - 2) * sqrt(maxf(1.0 - di * di, 0.0))) if absf(di) <= 1.0 else 0
		for sgn in [-1, 1]:
			var a: int = cx + (sgn * hi if sgn > 0 else -ho)
			var b: int = cx + (ho if sgn > 0 else -hi)
			if b > a:
				im.fill_rect(Rect2i(a, y, b - a, 1), P.INK)
				if b - a > 2:
					im.fill_rect(Rect2i(a + 1, y, b - a - 2, 1), g[2] if y < cy else g[1])
	_grow(c, Rect2i(cx - rx - 2, cy - ry - 2, 2 * rx + 4, 2 * ry + 5))

## Mushroom: flared stalk (door, round windows), gill rim, spotted cap.
static func _shroom(c: Dictionary, cx: int, by: int, sw: int, sh: int, crx: int, cry: int, door: bool = true, wins: int = 0) -> void:
	_mpoly(c, _pv([cx - sw / 2 - 2, by, cx + sw / 2 + 2, by, cx + sw / 2, by - sh - 3, cx - sw / 2, by - sh - 3]))
	_paint(c, "stalk", 0)
	_mpoly(c, _pv([cx - sw / 2 - 1, by - 1, cx - sw / 2 + 2, by - 1, cx - sw / 2 + 3, by - sh - 2, cx - sw / 2 + 1, by - sh - 2]))
	_paint(c, "stalk", 1, false)
	_mpoly(c, _pv([cx + sw / 2 - 2, by - 1, cx + sw / 2 + 1, by - 1, cx + sw / 2, by - sh - 2, cx + sw / 2 - 3, by - sh - 2]))
	_paint(c, "stalk", -1, false)
	if door and sh >= 10:
		_hole(c, cx + 1, by, mini(sw - 4, 9), mini(sh - 2, 12), CAP[0])
		_px(c, cx + 3, by - 5, SPORE_GLOW[2])
	for i in wins:
		_pore(c, cx + (-3 if i % 2 == 0 else 3), by - 16 - i * 9, 2, 2.5)
	var cb := by - sh
	_mell(c, cx, cb, crx - 2, 3)
	_paint(c, "gill", -1)
	_dome(c, cx, cb, crx, cry, "cap")
	for k in 5:
		var h := _hv(c, k + crx * 13, cry)
		var u := -0.6 + 1.2 * (k / 4.0) + ((h % 7) - 3) * 0.03
		var v := 0.3 + 0.35 * ((h >> 3) % 3) / 2.0
		var sr := maxf(1.5, crx * 0.1 + (h % 3) * 0.5)
		var spx := cx + u * crx * 0.8
		var spy := cb - cry * v - 1
		_el(c, spx, spy, sr + 0.5, sr * 0.75, STALK[2])
		_el(c, spx - 0.5, spy - 0.5, sr * 0.6, sr * 0.45, STALK[4])

## Bracket fungus on a stalk side (d = -1 left, 1 right).
static func _bracket(c: Dictionary, x: int, y: int, w: int, d: int) -> void:
	_mhalf(c, x + d * w * 0.5, y, w * 0.6, w * 0.35)
	_paint(c, CAP[2])
	_r(c, x + (d * w / 2) - w / 3, y - 2, w / 2, 1, CAP[4])

## Glowing spore lantern hanging from a cap rim.
static func _lantern(c: Dictionary, x: int, y: int, l: int) -> void:
	_r(c, x, y, 1, l, STALK[1])
	_pore(c, x + 0.5, y + l + 2, 2, 2.5)
	c["lights"].append(Vector2i(x, y + l + 2))

## The style's alien dwelling unit for a tier at scale s (1.0 = hut size).
static func _aunit(c: Dictionary, cx: int, by: int, t: int, s: float) -> void:
	match c["id"]:
		"hive":
			match t:
				0: _hpod(c, cx, by, roundi(11 * s), roundi(14 * s))
				1:
					_hpod(c, cx - roundi(10 * s), by - 4, roundi(7 * s), roundi(9 * s), false)
					_hpod(c, cx + roundi(3 * s), by, roundi(13 * s), roundi(16 * s))
				2: _hdome(c, cx, by, roundi(24 * s), roundi(24 * s))
				3:
					_hspire(c, cx + roundi(9 * s), by - 10, roundi(16 * s), roundi(56 * s))
					_hdome(c, cx - roundi(3 * s), by, roundi(21 * s), roundi(19 * s))
				_:
					_hspire(c, cx, by - 6, roundi(30 * s), roundi(82 * s))
					_hdome(c, cx, by, roundi(22 * s), roundi(15 * s))
		"crystal":
			match t:
				0:
					_shard(c, cx - roundi(9 * s), by - 2, roundi(8 * s), roundi(22 * s), -3)
					_shard(c, cx + roundi(9 * s), by - 2, roundi(8 * s), roundi(19 * s), 3)
					_rocks(c, cx, by, roundi(26 * s))
					_shard(c, cx, by, roundi(10 * s), roundi(30 * s), 0)
					_hole(c, cx, by, 7, 9, ROCK[0])
					_r(c, cx - 1, by - 4, 3, 2, CRYSTAL_GLOW[1])
				1:
					_shard(c, cx + roundi(13 * s), by - 4, roundi(8 * s), roundi(26 * s), 3)
					_cdome(c, cx - roundi(2 * s), by, roundi(18 * s), roundi(18 * s))
					_shard(c, cx - roundi(17 * s), by, roundi(7 * s), roundi(16 * s), -2)
				2:
					_shard(c, cx + roundi(16 * s), by - 8, roundi(9 * s), roundi(34 * s), 2, true)
					_cdome(c, cx - roundi(2 * s), by, roundi(24 * s), roundi(24 * s))
				3:
					_shard(c, cx + roundi(8 * s), by - 12, roundi(18 * s), roundi(62 * s), 0, true)
					_cdome(c, cx - roundi(6 * s), by, roundi(20 * s), roundi(18 * s))
				_:
					var sh := roundi(86 * s)
					_ring(c, cx, by - sh + 26, roundi(17 * s), 4, false)
					_shard(c, cx, by - 6, roundi(24 * s), sh, 0, true)
					_ring(c, cx, by - sh + 26, roundi(17 * s), 4, true)
					_cdome(c, cx - roundi(12 * s), by, roundi(13 * s), roundi(12 * s), false)
					_cdome(c, cx + roundi(12 * s), by, roundi(13 * s), roundi(11 * s), true)
		_:
			match t:
				0: _shroom(c, cx, by, roundi(12 * s), roundi(12 * s), roundi(18 * s), roundi(14 * s))
				1:
					_shroom(c, cx - roundi(13 * s), by - 6, roundi(7 * s), roundi(9 * s), roundi(10 * s), roundi(8 * s), false)
					_shroom(c, cx + roundi(4 * s), by, roundi(16 * s), roundi(16 * s), roundi(21 * s), roundi(16 * s))
				2:
					_shroom(c, cx, by, roundi(24 * s), roundi(22 * s), roundi(28 * s), roundi(21 * s), true, 1)
					_bracket(c, cx + roundi(12 * s), by - 10, 7, 1)
				3:
					_shroom(c, cx + roundi(8 * s), by - 4, roundi(18 * s), roundi(44 * s), roundi(24 * s), roundi(18 * s), true, 3)
					_shroom(c, cx - roundi(14 * s), by, roundi(12 * s), roundi(14 * s), roundi(15 * s), roundi(11 * s))
					_bracket(c, cx + roundi(17 * s), by - 24, 6, 1)
				_:
					var sh := roundi(60 * s)
					_shroom(c, cx, by, roundi(24 * s), sh, roundi(31 * s), roundi(23 * s), true, 4)
					_bracket(c, cx - roundi(12 * s), by - sh / 2, 8, -1)
					_bracket(c, cx + roundi(12 * s), by - sh / 3, 7, 1)
					_lantern(c, cx - roundi(24 * s), by - sh + 1, 6)
					_lantern(c, cx + roundi(22 * s), by - sh + 1, 9)

## Alien banner: a spike / crystal rod / stalk with a membrane flag in the style colour.
static func _abanner(c: Dictionary, x: int, top: int, ph: int) -> void:
	var A: Array = c["acc"]
	var pr: Array = CHITIN if c["id"] == "hive" else (CRYSTAL if c["id"] == "crystal" else STALK)
	_ri(c, x, top, 2, ph, pr[2])
	_r(c, x, top, 1, ph, pr[3])
	_mpoly(c, _pv([x + 2, top + 1, x + 11, top + 3, x + 9, top + 8, x + 2, top + 12]))
	_paint(c, A[2])
	_r(c, x + 3, top + 2, 5, 1, A[3])
	_r(c, x + 3, top + 10, 4, 1, A[1])
	if c["id"] == "crystal":
		_shard(c, x + 1, top, 4, 8)
	else:
		_ri(c, x - 1, top - 3, 4, 3, pr[3])

static func _alien(c: Dictionary, role: String, t: int, L: int, R: int, T: int) -> void:
	var B := GB
	var cx := (L + R) / 2
	var id: String = c["id"]
	match role:
		"hut":
			var hw: int = [13, 17, 24, 24, 26][t]
			_shadow(c, cx - hw, cx + hw, B, 14 + t * 2)
			_aunit(c, cx, B - 3, t, 1.0)
		"house":
			_shadow(c, L + 5, R - 5, B, 22)
			_aunit(c, L + 30, B - 12, t, 0.85)
			_aunit(c, R - 32, B - 3, t, 0.95)
		"hall":
			_shadow(c, L + 5, R - 5, B, 36)
			_aunit(c, L + 26, B - 22, maxi(t - 1, 0), 0.8)
			_aunit(c, R - 26, B - 20, maxi(t - 1, 0), 0.8)
			_aunit(c, cx, B - 4, t, 1.35 if t < 3 else 1.2)
			_abanner(c, L + 4, B - 54 - t * 6, 50 + t * 6)
			_abanner(c, R - 14, B - 54 - t * 6, 50 + t * 6)
		"store":
			_shadow(c, L + 7, R - 7, B, 18)
			_astore(c, cx, B - 2, t)
		"work":
			_shadow(c, L + 5, R - 5, B, 18)
			_awork(c, L, R, B - 2, t)
		"temple":
			_shadow(c, L + 7, R - 7, B, 30)
			_atemple(c, L, R, B - 2, t)
		"tower":
			_shadow(c, L + 12, R - 12, B, 12)
			var th := 40 + t * 10
			match id:
				"hive":
					_hspire(c, cx, B - 3, 14 + t, th, false)
					_hpod(c, cx, B - 3 - th + 8, 9 + t, 9 + t / 2, false)
					_eye(c, cx + 1, B - 3 - th, 3)
				"crystal":
					_rocks(c, cx, B - 1, 26)
					_shard(c, cx, B - 4, 12 + t, th + 10, 0, true)
					_eye(c, cx, B - 4 - th + 2, 2.5)
					if t >= 3:
						_ring(c, cx, B - th + 6, 12, 3, true)
				_:
					_shroom(c, cx, B - 3, 9 + t, th - 10, 16 + t, 10 + t / 2, false, 1 + t / 2)
					_ri(c, cx - 14 - t, B - 3 - th + 10, 28 + 2 * t, 2, STALK[2])
					_lantern(c, cx - 12, B - 3 - th + 12, 5)

static func _astore(c: Dictionary, cx: int, by: int, t: int) -> void:
	match c["id"]:
		"hive":
			if t >= 2:
				_hdome(c, cx + 8, by - 8, 18 + t * 2, 18 + t * 3, false)
			# wax comb wall of hex cells
			var cols := 4 + mini(t, 2)
			var rows := 2 + t / 2
			var x0 := cx - cols * 4 - 2
			_block(c, x0 - 2, by - rows * 7 - 4, cols * 8 + 4, rows * 7 + 4, "chitin")
			for r in rows:
				for k in cols:
					var hx := x0 + k * 8 + (r % 2) * 4
					var hy := by - rows * 7 + r * 7 - 1
					if hx + 6 > x0 + cols * 8 + 2:
						continue
					_mpoly(c, _pv([hx + 1, hy, hx + 5, hy, hx + 7, hy + 3, hx + 5, hy + 6, hx + 1, hy + 6, hx - 1, hy + 3]))
					_paint(c, CHITIN_GLOW[1] if (r + k) % 3 != 0 else CHITIN_GLOW[2])
		"crystal":
			if t >= 2:
				_cdome(c, cx + 6, by - 6, 18 + t * 2, 16 + t * 3, false)
			_rocks(c, cx - 6, by, 30)
			for k in 3 + t:
				var h := _hv(c, k, 61)
				_shard(c, cx - 16 + k * 32 / (3 + t), by - (k % 2) * 3, 5 + h % 3, 10 + h % 9 + t * 2, (h % 5) - 2)
		_:
			if t >= 2:
				_shroom(c, cx + 12, by - 6, 12, 18 + t * 4, 18, 12, true)
			for k in 3 + t / 2:
				var h := _hv(c, k, 62)
				var r := 7 + h % 4
				_blob(c, cx - 14 + k * 12, by - r * 0.9 - (k % 2) * 3, r, r * 0.85, "stalk")
				_r(c, cx - 15 + k * 12, by - r * 2 + 1 - (k % 2) * 3, 3, 2, STALK[3])

static func _awork(c: Dictionary, L: int, R: int, by: int, t: int) -> void:
	var cx := (L + R) / 2
	match c["id"]:
		"hive":
			var h := 26 + t * 8
			_aunit(c, L + 22, by, maxi(t - 1, 0), 0.75)
			_mpoly(c, _pv([cx + 4, by, cx + 40, by, cx + 28, by - h, cx + 16, by - h]))
			_paint(c, "chitin", 0)
			_mpoly(c, _pv([cx + 30, by - 1, cx + 39, by - 1, cx + 28, by - h + 1, cx + 25, by - h + 1]))
			_paint(c, "chitin", -1, false)
			_el(c, cx + 22, by - h, 6, 2, P.INK)
			_el(c, cx + 22, by - h, 5, 1.5, CHITIN_GLOW[1])
			_hole(c, cx + 22, by, 10, 10, CHITIN_GLOW[0])
			_r(c, cx + 19, by - 4, 6, 3, CHITIN_GLOW[2])
			c["lights"].append(Vector2i(cx + 22, by - 4))
			if t >= 1:
				c["smoke"].append(Vector2i(cx + 22, by - h - 3))
			if t >= 3:
				_hspire(c, R - 8, by, 10, 40 + t * 6, false)
				c["smoke"].append(Vector2i(R - 8, by - 44 - t * 6))
		"crystal":
			_rocks(c, cx + 6, by, 40)
			var n := 4 + t
			for k in n:
				var a := PI + PI * k / float(n - 1)
				_shard(c, cx + 6 + roundi(cos(a) * 26), by - 8 - roundi(sin(a) * -6), 6, 14 + t * 3, roundi(cos(a) * -3))
			_eye(c, cx + 6, by - 14 - t * 2, 4 + t * 0.5)
			if t >= 1:
				c["smoke"].append(Vector2i(cx + 6, by - 22 - t * 2))
			_cdome(c, L + 16, by, 12 + t, 12 + t, true)
		_:
			var sh := 30 + t * 8
			_shroom(c, R - 22, by, 12, sh, 13, 7, false, 1)
			_el(c, R - 22, by - sh - 7, 4, 2, P.INK)
			_el(c, R - 22, by - sh - 7, 3, 1, SPORE_GLOW[1])
			if t >= 1:
				c["smoke"].append(Vector2i(R - 22, by - sh - 9))
			for k in 2:
				var vx := L + 18 + k * 20
				_block(c, vx - 7, by - 12, 14, 12, "stalk")
				_el(c, vx, by - 12, 6, 2, P.INK)
				_el(c, vx, by - 12, 5, 1.5, SPORE_GLOW[2])
				c["lights"].append(Vector2i(vx, by - 13))

static func _atemple(c: Dictionary, L: int, R: int, by: int, t: int) -> void:
	var cx := (L + R) / 2
	match c["id"]:
		"hive":
			if t == 0:
				for k in 5:
					var a := PI + PI * k / 4.0
					_spike(c, cx + roundi(cos(a) * 30), by - 6 - roundi(sin(a) * -8), -1 if k < 2 else 1)
				_hspire(c, cx, by - 2, 16, 34)
				_hpod(c, cx - 18, by, 6, 8, false)
				_hpod(c, cx + 18, by, 6, 8, false)
				return
			var h := 46 + t * 14
			if t >= 3:
				_hspire(c, cx - 26, by - 8, 14, h - 30)
				_hspire(c, cx + 26, by - 8, 14, h - 34)
			_hspire(c, cx, by, 24 + t * 2, h)
			_eye(c, cx, by - h + 14, 3 + t * 0.5)
			_hdome(c, cx, by, 20, 12, true)
		"crystal":
			_rocks(c, cx, by, 46)
			if t >= 2:
				for k in [-1, 1]:
					_shard(c, cx + k * 28, by - 6, 9, 30 + t * 6, k * -3, true)
			var h := 44 + t * 12
			if t >= 4:
				_ring(c, cx, by - h + 22, 20, 5, false)
			_shard(c, cx, by - 4, 14 + t * 2, h, 0, true)
			if t >= 4:
				_ring(c, cx, by - h + 22, 20, 5, true)
			_block(c, cx - 14, by - 6, 28, 5, "rock")
			_eye(c, cx, by - h - 4, 2.5)
		_:
			if t <= 1:
				for k in 6:
					var a := PI + TAU * k / 6.0
					_shroom(c, cx + roundi(cos(a) * 32), by - 12 + roundi(sin(a) * 12), 4, 8, 7, 5, false)
				_shroom(c, cx, by - 6, 10, 20 + t * 8, 16, 11, false, 1)
				_lantern(c, cx - 12, by - 26 - t * 8, 5)
				return
			for k in [-1, 1]:
				_shroom(c, cx + k * 28, by - 6, 10, 18 + t * 5, 14, 10, false, 1)
			_shroom(c, cx, by, 22, 30 + t * 12, 34 + t, 22 + t, true, 2 + t / 2)
			for k in [-1, 1]:
				_lantern(c, cx + k * 26, by - 30 - t * 12 + 1, 6 + t)
# --- Walls --------------------------------------------------------------------------------------------------
# Drawn on the canvas with the tile at x WX..WX+31, bottom row GB; the wall's centre line is the tile's
# centre row. Repeating elements have a period dividing 32, drawn past both tile edges, then the sprite is
# cropped to exactly 32 columns (h) / 32 strip rows + the end face (v): no INK at the cut, so runs tile.

const WX := 40

## Wall spec of a style and kind: type (rail|stakes|solid|spikes|shards|shrooms), H height, t thickness,
## mat (face pattern), cap (cap pattern), mer (merlons).
static func _wspec(c: Dictionary, k: int) -> Dictionary:
	var id: String = c["id"]
	var H: int = [0, 11, 20, 18, 24][k]
	var t: int = [0, 4, 6, 8, 10][k]
	var d := {"H": H, "t": t, "mer": k == 4}
	match id:
		"hive":
			d["type"] = "spikes" if k <= 2 else "solid"
			d["mat"] = "chitin"
			d["cap"] = "chitin"
		"crystal":
			d["type"] = "shards" if k <= 2 else "solid"
			d["mat"] = "rock"
			d["cap"] = "crystal"
		"spore":
			d["type"] = "shrooms" if k <= 2 else "solid"
			d["mat"] = "stalk"
			d["cap"] = "cap"
		_:
			var stonek := "stone" if id != "brick" else "brick"
			if id == "stone" and k >= 3:
				stonek = "ashlar"
			if id == "adobe":
				stonek = "adobe"
			if k == 1:
				d["type"] = "rail" if id == "timber" or id == "brick" else "solid"
				d["H"] = 11 if d["type"] == "rail" else 8
			elif k == 2:
				d["type"] = "stakes"
			else:
				d["type"] = "solid"
			d["mat"] = stonek if d["type"] == "solid" else "logs"
			d["cap"] = stonek
			if id == "stone" and k >= 3:
				d["cap"] = "slate"
			if id == "brick" and k >= 3:
				d["cap"] = "ashlar"
	return d

static func _walls(c: Dictionary) -> void:
	for k in range(1, CD.WALL_KINDS + 1):
		var d := _wspec(c, k)
		var H: int = d["H"]
		var t: int = d["t"]
		var cy := GB - 16
		var yb := cy + t / 2
		# h: face from yb - H to yb, cap above it
		_shadow_strip(c, WX - 8, yb + 1, 48, 3)
		_wall_run(c, d, WX - 8, WX + 40, yb)
		var bb: Rect2i = c["bb"]
		c["bb"] = Rect2i(WX, bb.position.y, 32, bb.size.y)
		_emit(c, "wall/%d/h" % k, Vector2i(WX + 16, GB))
		# v: the cap strip over rows GB-31-H .. GB-H, the end face below it
		_wall_v(c, d, WX + 16, GB - 31 - H, GB - H)
		_wall_face_end(c, d, WX + 16, GB - 16 + t / 2 + (0 if d["type"] != "solid" else 0), H)
		bb = c["bb"]
		var top := GB - 31 - H
		c["bb"] = Rect2i(bb.position.x, top, bb.size.x, bb.end.y - top)
		_emit(c, "wall/%d/v" % k, Vector2i(WX + 16, GB))
		_wall_post(c, d, WX + 16, yb + 2)
		_emit(c, "wall/%d/post" % k, Vector2i(WX + 16, GB))

static func _shadow_strip(c: Dictionary, x: int, y: int, w: int, h: int) -> void:
	var s := P.SHADOW
	c["im"].fill_rect(Rect2i(x, y, w, h), Color(s.r, s.g, s.b, s.a * 0.8))
	_grow(c, Rect2i(x, y, w, h))

## One horizontal run of wall elements from x0 to x1 with its face standing on yb.
static func _wall_run(c: Dictionary, d: Dictionary, x0: int, x1: int, yb: int) -> void:
	var H: int = d["H"]
	var t: int = d["t"]
	var mat: String = d["mat"]
	var cap: String = d["cap"]
	match d["type"]:
		"rail":
			for y in [yb - H + 2, yb - H / 2 + 1]:
				_ri(c, x0, y, x1 - x0, 2, P.WOOD[2])
				_r(c, x0, y, x1 - x0, 1, P.WOOD[3])
			for x in range(x0 + 4, x1, 16):
				_ri(c, x, yb - H, 3, H, P.WOOD[2])
				_r(c, x, yb - H, 1, H, P.WOOD[3])
				_r(c, x, yb - H, 3, 1, P.WOOD[4])
		"stakes":
			var A: Array = c["acc"]
			for x in range(x0, x1, 4):
				var h := H - (2 if (x / 4) % 2 == 1 else 0)
				_mpoly(c, _pv([x, yb, x + 4, yb, x + 4, yb - h + 2, x + 2, yb - h, x, yb - h + 2]))
				_paint(c, P.WOOD[2])
				_r(c, x, yb - h + 2, 1, h - 2, P.WOOD[3])
				_r(c, x + 3, yb - h + 3, 1, h - 3, P.WOOD[1])
			_r(c, x0, yb - H + 6, x1 - x0, 2, P.ROPE[1] if c["id"] != "brick" else A[1])
			_r(c, x0, yb - 3, x1 - x0, 1, P.WOOD[0])
		"spikes":
			_block(c, x0, yb - 5, x1 - x0, 5, "chitin")
			for x in range(x0, x1, 8):
				var h := H if (x / 8) % 2 == 0 else H - 5
				_mpoly(c, _pv([x + 1, yb - 4, x + 7, yb - 4, x + 5, yb - h + 3, x + 2, yb - h]))
				_paint(c, "chitin", 0)
				_r(c, x + 2, yb - h + 3, 1, h - 7, CHITIN[4])
		"shards":
			_block(c, x0, yb - 5, x1 - x0, 5, "rock")
			for x in range(x0, x1, 8):
				var h := H if (x / 8) % 2 == 0 else H - 6
				_shard(c, x + 4, yb - 3, 5, h - 2, 0)
		"shrooms":
			_block(c, x0, yb - 3, x1 - x0, 3, "stalk")
			for x in range(x0, x1, 8):
				var h := H - 4 if (x / 8) % 2 == 0 else H - 8
				_ri(c, x + 3, yb - h, 3, h, STALK[2])
				_r(c, x + 3, yb - h, 1, h, STALK[3])
				_mhalf(c, x + 4.5, yb - h + 1, 5, 4)
				_paint(c, CAP[2] if (x / 8) % 2 == 0 else CAP[3])
				_px(c, x + 3, yb - h - 2, STALK[3])
		_:
			var cd := maxi(t / 2, 3)
			var top := yb - H
			_r(c, x0, top - cd - 1, x1 - x0, H + cd + 2, P.INK)
			_pr(c, x0, top, x1 - x0, H, mat, 0)
			_pr(c, x0, yb - 3, x1 - x0, 3, mat, -1)
			_pr(c, x0, top - cd, x1 - x0, cd, cap, 1)
			_r(c, x0, top - 1, x1 - x0, 1, _ramp(c, cap)[1])
			if d["mer"]:
				for x in range(x0, x1, 8):
					_block(c, x + 1, top - cd - 6, 4, 6, cap)
				for x in range(x0 + 6, x1, 16):
					_r(c, x, top + 4, 1, 5, P.INK)
				if c["alien"]:
					for x in range(x0 + 14, x1, 16):
						_r(c, x - 1, top + 5, 3, 3, P.INK)
						_r(c, x, top + 6, 1, 1, _glass(c)[2])

## The N-S strip seen from above (rows y0..y1, centred on x).
static func _wall_v(c: Dictionary, d: Dictionary, x: int, y0: int, y1: int) -> void:
	var t: int = d["t"]
	var w := t + 2 if d["type"] == "solid" else 4
	var x0 := x - w / 2
	match d["type"]:
		"rail":
			_r(c, x0 - 1, y0 - 4, w + 2, y1 - y0 + 8, P.INK)
			_r(c, x0, y0 - 4, w, y1 - y0 + 8, P.WOOD[2])
			_r(c, x0, y0 - 4, 1, y1 - y0 + 8, P.WOOD[3])
			for y in range(y0 - 16, y1 + 16, 16):
				_ri(c, x0 - 1, y + 6, w + 2, 4, P.WOOD[3])
		"stakes":
			_r(c, x0 - 1, y0 - 4, w + 2, y1 - y0 + 8, P.INK)
			for y in range(y0 - 4, y1 + 4, 4):
				_r(c, x0, y, w, 3, P.WOOD[2])
				_r(c, x0, y, 2, 1, P.WOOD[4])
				_r(c, x0, y + 1, 1, 1, P.WOOD[3])
		"spikes", "shards", "shrooms":
			var kind: String = {"spikes": "chitin", "shards": "rock", "shrooms": "stalk"}[d["type"]]
			_r(c, x0 - 1, y0 - 4, w + 2, y1 - y0 + 8, P.INK)
			_pr(c, x0, y0 - 4, w, y1 - y0 + 8, kind, 0)
			for y in range(y0 - 8, y1 + 8, 8):
				match d["type"]:
					"spikes":
						_ri(c, x0 - 1, y + 2, w + 2, 3, CHITIN[3])
						_px(c, x0, y + 2, CHITIN[4])
					"shards":
						_ri(c, x0, y + 1, w, 5, CRYSTAL[3])
						_r(c, x0, y + 1, 1, 3, CRYSTAL[5])
					_:
						_el(c, x + 0.5, y + 4, 4, 3, P.INK)
						_el(c, x + 0.5, y + 4, 3, 2, CAP[3])
		_:
			var cap: String = d["cap"]
			_r(c, x0 - 1, y0 - 8, w + 2, y1 - y0 + 16, P.INK)
			_pr(c, x0, y0 - 8, w, y1 - y0 + 16, cap, 1)
			_pr(c, x0 + w - 2, y0 - 8, 2, y1 - y0 + 16, cap, -1)
			for y in range(y0 - 8, y1 + 8, 8):
				_r(c, x0, y, w, 1, _ramp(c, cap)[1])
			if d["mer"]:
				for y in range(y0 - 8, y1 + 8, 8):
					_ri(c, x0 - 1, y + 2, 2, 4, _ramp(c, cap)[3])
					_ri(c, x0 + w - 1, y + 2, 2, 4, _ramp(c, cap)[2])

## The wall's south end face under the v strip (covered by the next tile in a run).
static func _wall_face_end(c: Dictionary, d: Dictionary, x: int, yb: int, H: int) -> void:
	var t: int = d["t"]
	var w := t + 2 if d["type"] == "solid" else 4
	var x0 := x - w / 2
	match d["type"]:
		"rail", "stakes":
			_ri(c, x0, GB - H + 1, w, H, P.WOOD[2])
			_r(c, x0, GB - H + 1, 1, H, P.WOOD[3])
		"spikes", "shards", "shrooms":
			var kind: String = {"spikes": "chitin", "shards": "rock", "shrooms": "stalk"}[d["type"]]
			_block(c, x0, GB - H + 1, w, H, kind)
		_:
			_block(c, x0, GB - H + 1, w, H, d["mat"])
	_shadow_strip(c, x0 + w + 1, GB - 31 - H + 2, 2, 31 + H - 2)

## Joint / corner pillar centred on the tile.
static func _wall_post(c: Dictionary, d: Dictionary, x: int, yb: int) -> void:
	var H: int = d["H"]
	var t: int = d["t"]
	_shadow(c, x - t / 2 - 3, x + t / 2 + 3, yb, maxi(t, 4))
	match d["type"]:
		"rail":
			_ri(c, x - 2, yb - H - 2, 5, H + 2, P.WOOD[2])
			_r(c, x - 2, yb - H - 2, 1, H + 2, P.WOOD[3])
			_ri(c, x - 3, yb - H - 4, 7, 2, P.WOOD[4])
		"stakes":
			_mpoly(c, _pv([x - 4, yb, x + 4, yb, x + 4, yb - H - 2, x, yb - H - 6, x - 4, yb - H - 2]))
			_paint(c, "logs")
			_r(c, x - 4, yb - H + 4, 8, 2, P.ROPE[1])
		"spikes":
			_hspire(c, x, yb, 10, H + 10, false)
		"shards":
			_rocks(c, x, yb + 1, 14)
			_shard(c, x, yb - 2, 8, H + 8, 0, true)
		"shrooms":
			_shroom(c, x, yb, 6, H, 9, 6, false)
		_:
			var w := t + 6
			var cd := maxi(w / 2, 3)
			var top := yb - H - 3
			_block(c, x - w / 2, top, w, H + 3, d["mat"])
			_ri(c, x - w / 2 - 1, top - cd, w + 2, cd, _ramp(c, d["cap"])[3])
			_r(c, x - w / 2 - 1, top - cd, w + 2, 1, _ramp(c, d["cap"])[4])
			if d["mer"]:
				_block(c, x - w / 2 - 1, top - cd - 6, 4, 6, d["cap"])
				_block(c, x + w / 2 - 3, top - cd - 6, 4, 6, d["cap"])

# --- Props ----------------------------------------------------------------------------------------------------

static func _props(c: Dictionary) -> void:
	var x := WX + 16
	var by := GB - 2
	var id: String = c["id"]
	var A: Array = c["acc"]
	for p: String in CD.PROPS:
		match p:
			"well":
				_shadow(c, x - 11, x + 11, by + 1, 6)
				if c["alien"]:
					var k := "chitin" if id == "hive" else ("rock" if id == "crystal" else "stalk")
					_mell(c, x, by - 4, 12, 6)
					_paint(c, k, 0)
					_el(c, x, by - 5, 9, 3.5, P.INK)
					_el(c, x, by - 5, 8, 2.5, _glass(c)[1])
					_el(c, x - 2, by - 6, 4, 1, _glass(c)[3])
					c["lights"].append(Vector2i(x, by - 5))
					match id:
						"hive": _spike(c, x - 9, by - 8, -1)
						"crystal": _shard(c, x + 9, by - 6, 5, 12, 2)
						_: _shroom(c, x + 9, by - 4, 3, 6, 5, 4, false)
				else:
					_cyl(c, x, by - 9, by, 9, "stone" if id != "adobe" else "adobe")
					_el(c, x, by - 9, 9, 3, P.INK)
					_el(c, x, by - 9, 8, 2, P.WATER[1])
					if id == "adobe":
						_pole(c, x - 8, by - 9, x - 4, by - 24, P.WOOD, 2)
						_pole(c, x + 8, by - 9, x + 4, by - 24, P.WOOD, 2)
						_ri(c, x - 6, by - 26, 12, 2, P.WOOD[2])
					else:
						_ri(c, x - 8, by - 24, 2, 16, P.WOOD[2])
						_ri(c, x + 6, by - 24, 2, 16, P.WOOD[2])
						_spire(c, x, by - 22, 22, 9, _hroof(c, 2), false)
					_r(c, x, by - 21, 1, 9, P.ROPE[1])
					_ri(c, x - 1, by - 13, 3, 3, P.WOOD[3])
			"fire":
				if c["alien"]:
					var k := "chitin" if id == "hive" else ("rock" if id == "crystal" else "stalk")
					_mpoly(c, _pv([x - 7, by - 9, x + 7, by - 9, x + 4, by - 3, x + 2, by, x - 2, by, x - 4, by - 3]))
					_paint(c, k, 0)
					_el(c, x, by - 9, 7, 2, P.INK)
					_el(c, x, by - 9, 6, 1.5, _glass(c)[0])
					if id == "crystal":
						_shard(c, x, by - 9, 5, 12, 0, true)
					else:
						_pore(c, x, by - 14, 3, 4)
					c["lights"].append(Vector2i(x, by - 13))
					c["smoke"].append(Vector2i(x, by - 22))
				else:
					_fire(c, x, by, true)
			"totem":
				_shadow(c, x - 6, x + 6, by + 1, 5)
				match id:
					"timber": _totem(c, x, by, 30)
					"stone": _menhir(c, x, by, 9, 26)
					"brick":
						_block(c, x - 6, by - 6, 12, 6, "ashlar")
						_mpoly(c, _pv([x - 3, by - 6, x + 3, by - 6, x + 3, by - 20, x, by - 23, x - 3, by - 20]))
						_paint(c, "stone", 1)
						_el(c, x, by - 25, 3, 3, P.INK)
						_el(c, x, by - 25, 2, 2, WSTONE[3])
					"adobe":
						_mpoly(c, _pv([x - 4, by, x + 4, by, x + 2, by - 24, x, by - 27, x - 2, by - 24]))
						_paint(c, "adobe", 1)
						_el(c, x + 0.5, by - 30, 4, 4, P.INK)
						_el(c, x + 0.5, by - 30, 3, 3, A[2])
					"hive": _hspire(c, x, by, 10, 26)
					"crystal":
						_rocks(c, x, by + 1, 14)
						_shard(c, x, by - 2, 8, 28, 0, true)
					_:
						_shroom(c, x, by, 5, 16, 8, 6, false)
						_lantern(c, x - 7, by - 16, 3)
			"banner":
				_shadow(c, x - 4, x + 8, by + 1, 4)
				if c["alien"]:
					_abanner(c, x - 2, by - 28, 28)
				else:
					_banner(c, x - 4, by - 30, 30)
			"crates":
				_shadow(c, x - 11, x + 11, by + 1, 7)
				match id:
					"hive":
						for k in 3:
							_hpod(c, x - 7 + k * 7, by - (k % 2) * 2, 4, 5, false)
					"crystal":
						_rocks(c, x, by + 1, 18)
						_shard(c, x - 5, by - 2, 4, 9, -2)
						_shard(c, x + 5, by - 1, 5, 11, 2)
					"spore":
						for k in 3:
							_blob(c, x - 7 + k * 7, by - 4 - (k % 2) * 2, 4, 3.5, "stalk")
					_:
						_crate(c, x - 11, by, 10, 9)
						_crate(c, x - 6, by - 7, 9, 8)
						_crate(c, x + 1, by, 10, 9)
			"hay":
				_shadow(c, x - 10, x + 10, by + 1, 6)
				match id:
					"hive":
						_blob(c, x - 3, by - 5, 7, 5, "chitin")
						_blob(c, x + 5, by - 3, 4, 3, "chitin")
					"crystal":
						_rocks(c, x, by + 1, 20)
						_shard(c, x + 2, by - 4, 4, 8, 1)
					"spore":
						for k in 4:
							_ri(c, x - 9, by - 3 - k * 3, 18, 2, STALK[2 + k % 2])
						_ri(c, x - 1, by - 13, 2, 12, P.ROPE[1])
					"adobe":
						_sack(c, x - 5, by, 8, 9)
						_sack(c, x + 5, by, 8, 8)
						_sack(c, x, by - 6, 7, 8)
					_:
						_haystack(c, x, by, 10, 14)
		_emit(c, "prop/" + p, Vector2i(x, GB))

# --- Ground (32x32 tileable, drawn straight into an image; every feature wraps mod 32) ------------------------

static func _grounds(c: Dictionary) -> void:
	var id: String = c["id"]
	var h3 := func(a: int, b: int) -> int: return Px.hash3(a, b, c["seed"] + 991)
	for name: String in ["road", "road2", "plaza", "field/0", "field/1", "field/2"]:
		var im := Px.img(32, 32)
		var base: Array = P.DIRT
		match id:
			"hive": base = [CHITIN[0], Color("#3b2a40"), Color("#4f3a4e"), Color("#66505c")]
			"crystal": base = ROCK
			"spore": base = [Color("#2e2230"), Color("#47333e"), Color("#5f4a4c"), Color("#7a6458")]
			"adobe": base = P.SAND
		if name.begins_with("field"):
			var fr: Array = base if c["alien"] else P.FARMLAND
			im.fill(fr[2])
			for y in range(0, 32, 4):
				im.fill_rect(Rect2i(0, y, 32, 1), fr[3])
				im.fill_rect(Rect2i(0, y + 2, 32, 2), fr[1])
			var st := int(name.right(1))
			if st > 0:
				for y in range(0, 32, 4):
					for x in range((y / 4) % 2 * 2, 32, 4):
						_crop(c, im, x, y + 1, st, h3.call(x, y))
		elif name == "road":
			im.fill(base[2])
			for i in 18:
				var h: int = h3.call(i, 1)
				im.fill_rect(Rect2i(h % 32, (h >> 5) % 32, 1 + (h >> 10) % 2, 1), base[1] if i % 3 else base[3])
			for i in 5:
				var h: int = h3.call(i, 2)
				var px := h % 30
				var py := (h >> 5) % 30
				im.fill_rect(Rect2i(px, py, 2, 2), P.GRAVEL[2] if not c["alien"] else base[3])
				im.set_pixel(px, py, P.GRAVEL[3] if not c["alien"] else _glass(c)[1] if id == "crystal" else base[3])
		else:
			var plaza := name == "plaza"
			var R: Array
			match id:
				"timber": R = WSTONE
				"stone": R = P.STONE
				"brick": R = BRICK if not plaza else WSTONE
				"adobe": R = ADOBE
				"hive": R = CHITIN
				"crystal": R = ROCK
				_: R = STALK
			var cell := 16 if plaza else 8
			im.fill(R[0] if id != "spore" else base[1])
			for gy in range(0, 32, cell):
				for gx in range(0, 32, cell):
					var ox := (cell / 2) if (gy / cell) % 2 == 1 and not plaza else 0
					var h: int = h3.call(gx, gy)
					var tone: int = 2 if h % 3 else (1 if h % 2 else 3)
					var x := (gx + ox) % 32
					if id == "spore":
						_wrap_ell(im, x + cell / 2, gy + cell / 2, cell / 2 - 1, R[tone], R[tone + 1])
						continue
					for part in [0, 32]:
						im.fill_rect(Rect2i(x - part, gy, cell - 1, cell - 1), R[tone])
						im.fill_rect(Rect2i(x - part, gy, cell - 1, 1), R[tone + 1])
						im.fill_rect(Rect2i(x - part, gy, 1, cell - 1), R[tone + 1])
						if plaza and id == "crystal":
							im.fill_rect(Rect2i(x - part + cell - 1, gy, 1, cell), CRYSTAL_GLOW[0])
			if id == "hive":
				for gy in range(0, 32, cell):
					im.fill_rect(Rect2i(0, gy + cell - 1, 32, 1), base[0])
		_emit_ground(c, "ground/" + name, im)

static func _wrap_ell(im: Image, cx: int, cy: int, r: int, col: Color, hi: Color) -> void:
	for y in range(-r, r + 1):
		var hw := roundi(sqrt(maxf(r * r - y * y, 0.0)))
		for part in [0, 32]:
			im.fill_rect(Rect2i(cx - hw - part, (cy + y) % 32, 2 * hw + 1, 1), col)
	im.fill_rect(Rect2i(cx - r / 2, cy - r / 2, 2, 2), hi)

## One crop plant on a furrow (stage 1 sprout, 2 ripe): wheat for humans, glow bulbs / crystals / buttons.
static func _crop(c: Dictionary, im: Image, x: int, y: int, st: int, h: int) -> void:
	var id: String = c["id"]
	var g := _glass(c)
	if c["alien"]:
		if st == 1:
			im.fill_rect(Rect2i(x, y, 1, 2), CHITIN_GLOW[0] if id == "hive" else (CRYSTAL[3] if id == "crystal" else STALK[2]))
			im.set_pixel(x, y, g[1] if id != "spore" else CAP[3])
		else:
			var col: Color = CHITIN_GLOW[1] if id == "hive" else (CRYSTAL[3] if id == "crystal" else CAP[3])
			if id == "spore":
				im.fill_rect(Rect2i(x, y & 31, 1, 2), STALK[3])
				im.fill_rect(Rect2i(x - 1, (y - 1) & 31, 3, 1), col)
				im.set_pixel(x, (y - 2) & 31, CAP[4])
			else:
				im.fill_rect(Rect2i(x, (y - 2) & 31, 2, 3), col)
				im.set_pixel(x, (y - 2) & 31, g[3])
				im.set_pixel(x + 1, y & 31, g[0])
		return
	if st == 1:
		im.fill_rect(Rect2i(x, y, 1, 2), P.LEAF[2])
		im.set_pixel(x + 1 if h % 2 else x, y, P.LEAF[3])
	else:
		im.fill_rect(Rect2i(x, (y - 2) & 31, 1, 4), P.WHEAT[1])
		im.fill_rect(Rect2i(x + 1, (y - 3) & 31, 1, 3), P.WHEAT[2])
		im.set_pixel(x, (y - 3) & 31, P.WHEAT[3])

static func _emit_ground(c: Dictionary, name: String, im: Image) -> void:
	c["out"][name] = {"img": im, "origin": Vector2i.ZERO, "windows": [], "smoke": [], "lights": []}
	c["ground"][name] = true

# --- People ---------------------------------------------------------------------------------------------------
# ~13x20, facing right, origin = feet. Humans: the culture's clothing; aliens: insect / crystal / mushroom folk.

static func _people(c: Dictionary) -> void:
	var x := WX + 16
	for v in 3:
		for f in 2:
			match c["id"]:
				"hive": _bug(c, x, GB, v, f)
				"crystal": _gem(c, x, GB, v, f)
				"spore": _myco(c, x, GB, v, f)
				_: _person(c, x, GB, v, f)
			_emit(c, "person/%d/%d" % [v, f], Vector2i(x, GB))

static func _person(c: Dictionary, x: int, by: int, v: int, f: int) -> void:
	var id: String = c["id"]
	var A: Array = c["acc"]
	var cloth: Array = {"timber": P.LEAF, "stone": SLATE, "brick": BRICK, "adobe": WASH}[id]
	var cloth2: Array = [cloth, A, P.LEATHER][v]
	var sk := 1 if id == "adobe" or v == 1 else 2
	var skin: Array = [P.SKIN[sk - 1], P.SKIN[sk - 1], P.SKIN[sk], P.SKIN[sk + 1]]
	var st := 2 if f == 0 else 0
	# legs
	_ri(c, x - 3 - st / 2, by - 6, 2, 6, P.LEATHER[1])
	_ri(c, x + 1 + st / 2, by - 6, 2, 6, P.LEATHER[2])
	# body (robe for adobe and the v1 dress)
	var robe := id == "adobe" or v == 1
	_mpoly(c, _pv([x - 4, by - 14, x + 4, by - 14, x + 5 if robe else x + 4, by - (3 if robe else 6), x - 5 if robe else x - 4, by - (3 if robe else 6)]))
	_paint(c, cloth2[2])
	_r(c, x - 4, by - 14, 1, 8, cloth2[3])
	_r(c, x + 3, by - 13, 1, 7, cloth2[1])
	_r(c, x - 4, by - 8, 8, 1, P.LEATHER[0] if not robe else A[1])
	# arm swings with the stride
	_ri(c, x - 1 + (1 if f == 0 else -1), by - 13, 2, 5, cloth2[1])
	_px(c, x - 1 + (1 if f == 0 else -1), by - 8, skin[2])
	# head + hair/hat
	_ri(c, x - 3, by - 20, 6, 6, skin[2])
	_r(c, x - 3, by - 20, 1, 5, skin[3])
	_px(c, x + 1, by - 18, P.INK)
	match id:
		"timber": _ri(c, x - 4, by - 22, 7, 3, cloth[1] if v != 1 else P.HAIR[2])
		"stone": _ri(c, x - 3, by - 22, 6, 2, P.WOOL[1] if v != 2 else P.METAL[2])
		"brick": _ri(c, x - 4, by - 21, 8, 2, A[1] if v != 1 else P.HAIR[1])
		_:
			_ri(c, x - 4, by - 22, 7, 4, TEAL[2] if v != 1 else WASH[3])
			_r(c, x - 4, by - 22, 7, 1, TEAL[3] if v != 1 else WASH[4])
	if v == 2:
		_pole(c, x + 5, by - 1, x + 5, by - 23, P.WOOD)
		_ri(c, x + 4, by - 26, 3, 3, P.METAL[3])

static func _bug(c: Dictionary, x: int, by: int, v: int, f: int) -> void:
	var lg := 1 if f == 0 else -1
	for k in 3:
		var lx := x - 4 + k * 3
		_ln(c, lx, by - 6, lx + lg * (1 if k % 2 == 0 else -1) * 2, by, P.INK)
	_blob(c, x - 4, by - 9, 5, 4, "chitin")
	_blob(c, x + 1, by - 11, 3, 4, "chitin")
	_blob(c, x + 4, by - 16 - v, 3.5, 3.5, "chitin")
	_pore(c, x + 5, by - 16 - v, 1.5, 1.5)
	_ln(c, x + 4, by - 19 - v, x + 7, by - 23 - v, CHITIN[4])
	_ln(c, x + 3, by - 19 - v, x + 3, by - 23 - v, CHITIN[3])
	if v == 2:
		_mpoly(c, _pv([x - 7, by - 15, x - 2, by - 14, x - 6, by - 10]))
		_paint(c, c["acc"][3])

static func _gem(c: Dictionary, x: int, by: int, v: int, f: int) -> void:
	var st := 2 if f == 0 else 0
	_ri(c, x - 3 - st / 2, by - 6, 2, 6, CRYSTAL[1])
	_ri(c, x + 1 + st / 2, by - 6, 2, 6, CRYSTAL[2])
	_mpoly(c, _pv([x - 4, by - 13, x + 4, by - 13, x + 2, by - 5, x - 2, by - 5]))
	_paint(c, CRYSTAL[3 if v != 1 else 2])
	_r(c, x - 3, by - 12, 2, 5, CRYSTAL[4])
	_r(c, x, by - 11, 2, 2, CRYSTAL_GLOW[2])
	_shard(c, x, by - 14, 6, 9 + v, 1 if v == 2 else 0)
	_px(c, x + 2, by - 19, CRYSTAL_GLOW[3])
	_ri(c, x - 1 + (1 if f == 0 else -1), by - 12, 2, 5, CRYSTAL[2])

static func _myco(c: Dictionary, x: int, by: int, v: int, f: int) -> void:
	var st := 2 if f == 0 else 0
	_ri(c, x - 3 - st / 2, by - 4, 2, 4, STALK[1])
	_ri(c, x + 1 + st / 2, by - 4, 2, 4, STALK[2])
	_blob(c, x, by - 8, 4, 5, "stalk")
	_px(c, x + 2, by - 11, P.INK)
	_px(c, x, by - 11, P.INK)
	var cr := 7 + v
	_mell(c, x, by - 13, cr - 1, 2)
	_paint(c, STALK[1])
	_dome(c, x, by - 13, cr, 6 + v, "cap")
	_el(c, x - 2, by - 16 - v, 1.5, 1.2, STALK[3])
	_el(c, x + 3, by - 15, 1.2, 1, STALK[3])
	if v == 1:
		_lantern(c, x + 5, by - 9, 2)

# === DERELICT (lane civs2): abandoned houses of a shrinking town, ruins of a fallen civ ====================
# Built from the emitted sprites (c.out) after each family is drawn: abandoned = a recoloured copy (native
# Image ops; per-pixel work only inside recorded windows / doors / fires and a few roof holes); ruins = the
# building cut low along a jagged line (each column measured from its own ground, so back units keep a
# stub too), the cut edge re-inked and lit, composed on the canvas over a floor / back wall / rubble.

const SOLID_A := 230                 # alpha byte at or above which a pixel is solid (baked shadows are not)
const HOLE := Color("#281d33")       # inside of a hole / an empty room seen through a gap

## The derelict set of tech `t` (header): c["out"] already holds the live "<role>/<t>" buildings, every wall,
## prop and ground tile (img, origin, windows, smoke, lights, doors, fires), cut from the live atlas.
static func _derelict_set(c: Dictionary, t: int) -> void:
	for role: String in CD.ROLES:
		_abandoned(c, "%s/%d" % [role, t], t)
		var A := _ruin_info(c, role, t)
		for v in RUIN_SHAPES:
			_ruin_v(c, A, v, false, "%s/%d/r%d" % [role, t, v])
		for v in RUIN_BURNT:
			_ruin_v(c, A, v, true, "%s/%d/rb%d" % [role, t, v])
	_wall_ruins(c)
	_rubble_prop(c)
	_debris_props(c)
	_weed_props(c)
	_street_wear(c)

static func _cmap(pairs: Array) -> Dictionary:
	var d := {}
	for i in range(0, pairs.size(), 2):
		d[(pairs[i] as Color).to_rgba32()] = pairs[i + 1]
	return d

## Recolour the pixels of `im` inside `r` whose exact colour is a key of `m` (rgba32 -> Color).
static func _remap(im: Image, r: Rect2i, m: Dictionary) -> void:
	r = r.intersection(Rect2i(Vector2i.ZERO, im.get_size()))
	if not r.has_area():
		return
	var sub := im.get_region(r)
	var d := sub.get_data()
	var hit := false
	for i in range(0, d.size(), 4):
		var k := d[i] << 24 | d[i + 1] << 16 | d[i + 2] << 8 | d[i + 3]
		if m.has(k):
			var col: Color = m[k]
			d[i] = col.r8
			d[i + 1] = col.g8
			d[i + 2] = col.b8
			d[i + 3] = col.a8
			hit = true
	if hit:
		im.blit_rect(Image.create_from_data(r.size.x, r.size.y, false, Image.FORMAT_RGBA8, d), Rect2i(Vector2i.ZERO, r.size), r.position)

## Glass and glow colours -> dead ones (humans: a dark room; aliens: dull shell / crystal / rock).
static func _dead_map(c: Dictionary) -> Dictionary:
	var g := _glass(c)
	var d: Array
	match c["id"]:
		"hive": d = [CHITIN[0], CHITIN[0], CHITIN[1], CHITIN[2]]
		"crystal": d = [CRYSTAL[0], CRYSTAL[0], CRYSTAL[1], CRYSTAL[2]]
		"spore": d = [ROCK[0], ROCK[0], ROCK[1], ROCK[2]]
		_: d = [P.INK, P.INK, HOLE, P.INK_SOFT]
	var pairs := [g[0], d[0], g[1], d[1], g[2], d[2], g[3], d[3]]
	if not c["alien"]:
		pairs.append_array([P.FIRE[0], P.INK, P.EMBER, P.INK_SOFT, P.GLOW, P.INK_SOFT])
	return _cmap(pairs)

## Put out a fire pit: the flame above the logs goes, the embers turn to ash.
static func _douse(im: Image, f: Rect2i) -> void:
	var gone := {}
	var ash := {}
	for k in P.FIRE.size():
		gone[(P.FIRE[k] as Color).to_rgba32()] = CLEAR
		ash[(P.FIRE[k] as Color).to_rgba32()] = P.GRAVEL[1] if k < 3 else P.GRAVEL[2]
	_remap(im, Rect2i(f.position, Vector2i(f.size.x, maxi(f.size.y - 3, 0))), gone)
	_remap(im, Rect2i(f.position.x, f.end.y - 3, f.size.x, 3), ash)

static func _sol(data: PackedByteArray, w: int, x: int, y: int) -> bool:
	return data[(y * w + x) * 4 + 3] >= SOLID_A

static func _is_ink(col: Color) -> bool:
	var k := col.to_rgba32()
	return k == P.INK.to_rgba32() or k == P.INK_SOFT.to_rgba32()

## Area all solid, no outline (9 samples): room for a roof hole.
static func _solid_area(data: PackedByteArray, w: int, h: int, r: Rect2i, ink: int) -> bool:
	if r.position.x < 1 or r.position.y < 1 or r.end.x >= w - 1 or r.end.y >= h - 1:
		return false
	for sy in 3:
		for sx in 3:
			var x := r.position.x + (r.size.x - 1) * sx / 2
			var y := r.position.y + (r.size.y - 1) * sy / 2
			var i := (y * w + x) * 4
			if data[i + 3] < SOLID_A:
				return false
			if (data[i] << 24 | data[i + 1] << 16 | data[i + 2] << 8 | data[i + 3]) == ink:
				return false
	return true

# --- Abandoned ----------------------------------------------------------------------------------------------

static func _abandoned(c: Dictionary, name: String, t: int) -> void:
	var e: Dictionary = c["out"][name]
	var im: Image = (e["img"] as Image).duplicate()
	var w := im.get_width()
	var h := im.get_height()
	var alien: bool = c["alien"]
	var dead := _dead_map(c)
	for f: Rect2i in e["fires"]:
		_douse(im, f)
	for p: Vector2i in e["lights"]:
		_remap(im, Rect2i(p - Vector2i(5, 7), Vector2i(11, 10)), dead)
	for r: Rect2i in e["windows"]:
		if alien or r.size.y >= 2 * r.size.x:
			_remap(im, r, dead)
		else:
			im.fill_rect(r, HOLE)
			im.fill_rect(Rect2i(r.position.x + r.size.x / 2, r.position.y, r.size.x - r.size.x / 2, r.size.y), P.INK)
	var seal: Color = {"hive": CHITIN[2], "crystal": CRYSTAL[1], "spore": STALK[1]}.get(c["id"], HOLE)
	for d: Array in e["doors"]:
		if int(d[1]) != 0 and (alien or int(d[1]) != P.INK_SOFT.to_rgba32()):
			_remap(im, d[0], {int(d[1]): seal})
	# roof holes: chosen on the original colours (above every window and door), drawn after the grading
	var holes := _roof_spots(c, im, e, t)
	im.adjust_bcs(0.8, 1.0, 0.58)
	for r: Rect2i in e["windows"]:
		if alien:
			if r.size.x >= 4 and r.size.y >= 4:
				_crack_line(im, r.position + Vector2i(1, 0), r.end - Vector2i(2, 1))
		else:
			_stamp(c, im, r, false)
	for d: Array in e["doors"]:
		var r: Rect2i = d[0]
		if alien:
			_crack_line(im, Vector2i(r.position.x + r.size.x / 2, r.position.y + 2), Vector2i(r.position.x + r.size.x / 2 - 1, r.end.y - 1))
		elif t > 0:
			_stamp(c, im, r, true)
	var k := 0
	for r: Rect2i in holes:
		if alien:
			_puncture(im, r.get_center(), Px.hash3(k, w, c["seed"]))
		else:
			_roof_hole(im, r, Px.hash3(k, h, c["seed"]), t)
		k += 1
	c["out"][name + "/a"] = {"img": im, "origin": e["origin"], "windows": [], "smoke": [], "lights": [], "doors": [], "fires": []}

## 1-2 hole rects on the roof: above every window and door, on solid non-outline pixels.
static func _roof_spots(c: Dictionary, im: Image, e: Dictionary, t: int) -> Array:
	var w := im.get_width()
	var h := im.get_height()
	var data := im.get_data()
	var zb := h * 11 / 20
	for r: Rect2i in e["windows"]:
		zb = mini(zb, r.position.y - 3)
	for d: Array in e["doors"]:
		zb = mini(zb, (d[0] as Rect2i).position.y - 3)
	var out := []
	var want := 1 if w < 64 else 2
	var ink := P.INK.to_rgba32()
	var small: bool = c["alien"] or t == 0
	for k in 16:
		if out.size() >= want:
			break
		var hv := Px.hash3(k, w * 131 + h, c["seed"] + 77)
		var hw := (4 + hv % 3) if small else (6 + hv % 4)
		var hh := (4 + (hv >> 3) % 3) if small else (4 + (hv >> 3) % 2)
		if zb - hh - 4 <= 2:
			break
		var r := Rect2i(2 + (hv >> 5) % maxi(w - hw - 4, 1), 2 + (hv >> 12) % maxi(zb - hh - 4, 1), hw, hh)
		if not _solid_area(data, w, h, r.grow(1), ink):
			continue
		var clash := false
		for o: Rect2i in out:
			if o.grow(4).intersects(r):
				clash = true
		if not clash:
			out.append(r)
	return out

## Hole in a roof: dark gap, INK upper rim, the broken edge below it catching the light, rafters across
## (tier 0 tents: a tear with a pole behind it).
static func _roof_hole(im: Image, r: Rect2i, salt: int, t: int) -> void:
	var x := r.position.x
	var y := r.position.y
	var w := r.size.x
	var h := r.size.y
	for yy in h:
		var hv := Px.hash3(yy, salt, 5)
		var mid := yy > 0 and yy < h - 1
		var l: int = [2, 1, 0, 0, 1, 1][mini(yy, 5)] + (hv % 2 if mid else 0)
		var rr: int = [1, 0, 0, 1, 2, 2][mini(yy, 5)] + ((hv >> 2) % 2 if mid else 0)
		if yy == h - 1:
			l += 1
		var a := x + l
		var b := x + w - rr
		if b <= a:
			continue
		Px.rect(im, a, y + yy, b - a, 1, P.INK if yy == 0 else HOLE)
		Px.put(im, a - 1, y + yy, P.INK)
		if yy == h - 1:
			for xx in range(a, b):
				if Px.inside(im, xx, y + h):
					var col := im.get_pixel(xx, y + h)
					if col.a > 0.9 and not _is_ink(col):
						im.set_pixel(xx, y + h, col.lightened(0.28))
	var beam: Color = P.WOOD[1].darkened(0.15)
	if t == 0:
		Px.line(im, x + w / 2, y, x + w / 2 - 1, y + h - 1, beam)
	else:
		Px.line(im, x + w / 2, y, x + w / 2 - 1, y + h - 1, beam)
		if w >= 8:
			Px.line(im, x + 1, y + h / 2, x + w / 2 - 1, y + h / 2, beam)

## Alien shell puncture: a dark core with cracks running out of it.
static func _puncture(im: Image, p: Vector2i, salt: int) -> void:
	Px.rect(im, p.x - 1, p.y - 1, 3, 2, P.INK)
	Px.put(im, p.x, p.y + 1, HOLE)
	if Px.inside(im, p.x, p.y + 2):
		var col := im.get_pixel(p.x, p.y + 2)
		if col.a > 0.9:
			im.set_pixel(p.x, p.y + 2, col.lightened(0.3))
	var dirs := [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1)]
	for k in 3:
		var hv := Px.hash3(k, salt, 911)
		var d: Vector2i = dirs[(hv + k * 3) % 8]
		var q := p + d * 2
		for s in 3 + (hv >> 4) % 4:
			if not Px.inside(im, q.x, q.y) or im.get_pixel(q.x, q.y).a < 0.9:
				break
			im.set_pixel(q.x, q.y, P.INK)
			q += d
			if (hv >> (6 + s)) & 1 == 1:
				q += Vector2i(d.y, d.x) if s % 2 == 0 else -Vector2i(d.y, d.x)

## A 1 px crack between two points, only over solid pixels.
static func _crack_line(im: Image, a: Vector2i, b: Vector2i) -> void:
	var n := maxi(absi(b.x - a.x), absi(b.y - a.y))
	for i in n + 1:
		var x := a.x + roundi(float(b.x - a.x) * i / maxf(n, 1))
		var y := a.y + roundi(float(b.y - a.y) * i / maxf(n, 1))
		if i % 3 == 1:
			x += 1
		if Px.inside(im, x, y) and im.get_pixel(x, y).a > 0.9:
			im.set_pixel(x, y, P.INK)

## Boards over a window / door of size r.size: drawn once per (kind, size) on a clear stamp with a 2 px margin,
## then copied on (blit_rect_mask: the planks' exact pixels, the rest untouched).
static func _stamp(c: Dictionary, im: Image, r: Rect2i, door: bool) -> void:
	var key := "%s|%d|%d" % ["bdoor" if door else "bwin", r.size.x, r.size.y]
	var cache: Dictionary = c["pats"]
	var st: Image = cache.get(key)
	if st == null:
		st = Image.create_empty(r.size.x + 4, r.size.y + 4, false, Image.FORMAT_RGBA8)
		if door:
			_board_door(st, Rect2i(Vector2i(2, 2), r.size))
		else:
			_board_window(st, Rect2i(Vector2i(2, 2), r.size))
		cache[key] = st
	im.blit_rect_mask(st, st, Rect2i(Vector2i.ZERO, st.get_size()), r.position - Vector2i(2, 2))

## Window boarded up: a diagonal plank (and a cross plank on tall windows), small ones a flat plank.
static func _board_window(im: Image, r: Rect2i) -> void:
	var lo: Color = P.WOOD[1]
	var hi: Color = P.WOOD[2].darkened(0.08)
	var x := r.position.x
	var y := r.position.y
	if r.size.x >= 5 and r.size.y >= 5:
		Px.line(im, x - 1, y + 1, r.end.x, r.end.y - 2, hi)
		Px.line(im, x - 1, y + 2, r.end.x, r.end.y - 1, lo)
		if r.size.y >= 9:
			Px.rect(im, x - 1, y + r.size.y - 4, r.size.x + 2, 1, hi)
			Px.rect(im, x - 1, y + r.size.y - 3, r.size.x + 2, 1, lo)
	else:
		Px.rect(im, x - 1, y + r.size.y / 2 - 1, r.size.x + 2, 1, hi)
		Px.rect(im, x - 1, y + r.size.y / 2, r.size.x + 2, 1, lo)

## Door boarded up: planks across (the lower one aslant), nail heads.
static func _board_door(im: Image, r: Rect2i) -> void:
	var lo: Color = P.WOOD[1]
	var hi: Color = P.WOOD[2].darkened(0.08)
	var x := r.position.x - 1
	var w := r.size.x + 2
	var y1 := r.position.y + maxi(r.size.y / 4, 2)
	Px.rect(im, x - 1, y1 - 1, w + 2, 1, P.INK)
	Px.rect(im, x, y1, w, 1, hi)
	Px.rect(im, x, y1 + 1, w, 1, lo)
	Px.rect(im, x - 1, y1 + 2, w + 2, 1, P.INK)
	var y2 := r.end.y - maxi(r.size.y / 3, 3)
	Px.line(im, x, y2 + 1, x + w - 1, y2 - 2, hi)
	Px.line(im, x, y2 + 2, x + w - 1, y2 - 1, lo)
	Px.line(im, x, y2 + 3, x + w - 1, y2, P.INK)
	Px.put(im, x + 1, y1, P.METAL[2])
	Px.put(im, x + w - 2, y1, P.METAL[2])

# --- Ruins --------------------------------------------------------------------------------------------------

## Wall / roof material of a human building at a tier (what its ruin is made of).
static func _mat_of(c: Dictionary, t: int) -> Array:
	if t >= 2:
		var o := _hs(c, t)
		return [String(o["wall"]), String(o.get("roof", "adobe"))]
	if t == 1:
		var o1 := _o1(c)
		return [String(o1["wall"]), String(o1.get("roof", _hroof(c, 1)))]
	return [_hwall(c, 0), _hroof(c, 0)]

## Per column: the lowest solid row within `depth` rows above row `from` (-1: nothing stands there).
static func _bases(data: PackedByteArray, w: int, h: int, from: int, depth: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(w)
	var y0 := mini(from, h - 1)
	var ylo := maxi(from - depth, 0)
	var w4 := w * 4
	for x in w:
		out[x] = -1
		var i := (y0 * w + x) * 4 + 3
		var y := y0
		while y >= ylo:
			if data[i] >= SOLID_A:
				out[x] = y
				break
			y -= 1
			i -= w4
	return out

## max(a[x - r .. x + r]) for every x (van Herk / Gil-Werman: blocks of 2r + 1, prefix and suffix maxima).
static func _win_max(a: PackedInt32Array, r: int) -> PackedInt32Array:
	var n := a.size()
	var k := 2 * r + 1
	var m := n + 2 * r
	var pre := PackedInt32Array()
	var suf := PackedInt32Array()
	pre.resize(m)
	suf.resize(m)
	for i in m:
		var v := a[i - r] if i >= r and i - r < n else -1
		pre[i] = v if i % k == 0 else maxi(pre[i - 1], v)
	for i in range(m - 1, -1, -1):
		var v := a[i - r] if i >= r and i - r < n else -1
		suf[i] = v if i % k == k - 1 or i == m - 1 else maxi(suf[i + 1], v)
	var out := PackedInt32Array()
	out.resize(n)
	for x in n:
		out[x] = maxi(suf[x], pre[mini(x + k - 1, m - 1)])
	return out

## Jagged heights: groups of 2-4 columns at hc +- jag, a deep notch now and then; slope != 0 tilts the
## groups (shattered crystal).
static func _jag_heights(w: int, hc: int, jag: int, salt: int, slope: bool = false) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(w)
	var x := 0
	var g := 0
	while x < w:
		var hv := Px.hash3(g, salt, 3301)
		var gw := 2 + hv % 3
		var gh := hc + (hv >> 4) % (2 * jag + 1) - jag
		if (hv >> 9) % 9 == 0:
			gh = maxi(hc / 2, 2)
		var sl := ((hv >> 13) % 5) - 2 if slope else 0
		for k in gw:
			if x + k < w:
				out[x + k] = maxi(gh + sl * k, 2)
		x += gw
		g += 1
	return out

## Cut `im` (in place) to `cut[x]` = first kept row per column; re-ink the cut edge (top and steps) and
## light the broken top. `data` = im's bytes before the cut. Returns the topmost kept row.
static func _cut(im: Image, data: PackedByteArray, cut: PackedInt32Array) -> int:
	var w := im.get_width()
	var h := im.get_height()
	var top := h
	var gx := 0
	for x in w + 1:
		if x < w:
			cut[x] = clampi(cut[x], 0, h)
			top = mini(top, cut[x])
		if x == w or cut[x] != cut[gx]:
			if cut[gx] > 0:
				im.fill_rect(Rect2i(gx, 0, x - gx, cut[gx]), CLEAR)
			gx = x
	var ink := P.INK
	var w4 := w * 4
	for x in w:
		var cy := cut[x]
		if cy <= 0 or cy >= h:
			continue
		var i := (cy * w + x) * 4
		if data[i + 3] >= SOLID_A and data[i + 3 - w4] >= SOLID_A:
			im.set_pixel(x, cy - 1, ink)
			if data[i] != 0x1d or data[i + 1] != 0x17:          # not INK: the broken top catches the light
				im.set_pixel(x, cy, Color8(data[i], data[i + 1], data[i + 2]).lightened(0.22))
			var j := i + w4
			if cy + 1 < h and data[j + 3] >= SOLID_A and (data[j] != 0x1d or data[j + 1] != 0x17):
				im.set_pixel(x, cy + 1, Color8(data[j], data[j + 1], data[j + 2]).lightened(0.08))
		if x > 0 and cut[x - 1] < cy:
			for y in range(maxi(cut[x - 1], 0), cy):
				var k := (y * w + x) * 4 + 3
				if data[k - 4] >= SOLID_A and data[k] >= SOLID_A:
					im.set_pixel(x, y, ink)
		if x + 1 < w and cut[x + 1] < cy:
			for y in range(maxi(cut[x + 1], 0), cy):
				var k := (y * w + x) * 4 + 3
				if data[k + 4] >= SOLID_A and data[k] >= SOLID_A:
					im.set_pixel(x, y, ink)
	return mini(top, h - 1)

## Jagged wall face standing on row `by` (INK below it), lit broken top, grime at the foot, a gap or two.
static func _jag_wall(c: Dictionary, x0: int, x1: int, by: int, hlo: int, hhi: int, kind: String, salt: int, gaps: bool) -> void:
	var xs: Array[int] = []
	var hs: Array[int] = []
	var x := x0
	var g := 0
	while x < x1:
		var hv := Px.hash3(g, salt, 4241)
		var gw := mini(2 + hv % 4, x1 - x)
		var gh := hlo + (hv >> 3) % maxi(hhi - hlo + 1, 1)
		if gaps and g > 1 and x + gw < x1 - 4 and (hv >> 8) % 6 == 0:
			gh = 0
		elif (hv >> 11) % 6 == 0:
			gh = maxi(hlo / 2, 2)
		xs.append(x)
		hs.append(gh)
		x += gw
		g += 1
	xs.append(x1)
	# INK silhouette (each group's box grown by 1), then the face, carved down to each group's height
	var im: Image = c["im"]
	for i in hs.size():
		if hs[i] > 0:                  # (the bounds grow once, below: they cover every box)
			im.fill_rect(Rect2i(xs[i] - 1, by - hs[i] - 3, xs[i + 1] - xs[i] + 2, hs[i] + 4), P.INK)
	var hmax := 0
	for v in hs:
		hmax = maxi(hmax, v)
	var pf := _pat(c, kind, 0)
	var pl := _pat(c, kind, 1)
	var ytop := by - hmax - 2
	var face := Image.create_empty(x1 - x0, hmax + 2, false, Image.FORMAT_RGBA8)
	face.blit_rect(pf, Rect2i(x0, ytop, x1 - x0, hmax + 2), Vector2i.ZERO)
	face.blit_rect(_pat(c, kind, -1), Rect2i(x0, by - 2, x1 - x0, 2), Vector2i(0, hmax))
	for i in hs.size():
		var gx := xs[i] - x0
		var gw := xs[i + 1] - xs[i]
		var gh := hs[i]
		if gh <= 0:
			face.fill_rect(Rect2i(gx, 0, gw, hmax + 2), CLEAR)
			continue
		face.fill_rect(Rect2i(gx, 0, gw, hmax - gh), CLEAR)
		face.blit_rect(pl, Rect2i(xs[i], ytop, gw, 2), Vector2i(gx, hmax - gh))
	im.blend_rect(face, Rect2i(0, 0, x1 - x0, hmax + 2), Vector2i(x0, ytop))
	_grow(c, Rect2i(x0 - 1, ytop - 1, x1 - x0 + 2, hmax + 4))

## Mound of small blocks (rubble) centred on cx standing on by; kinds = materials mixed in. Drawn once per
## (kinds, width class, variant) on a scratch canvas and stamped after that.
static func _heap(c: Dictionary, cx: int, by: int, w: int, kinds: Array, salt: int) -> void:
	w = 8 if w < 10 else (12 if w < 14 else (16 if w < 19 else 22))
	var key := "heap|%s|%d|%d" % [",".join(PackedStringArray(kinds)), w, absi(salt) % 3]
	var cache: Dictionary = c["pats"]
	if not cache.has(key):
		var im0: Image = c["im"]
		var bb0: Rect2i = c["bb"]
		c["im"] = Px.img(w + 8, 16)
		c["bb"] = Rect2i()
		_heap_draw(c, (w + 8) / 2, 15, w, kinds, salt)
		cache[key] = c["im"]
		cache[key + "|u"] = (c["im"] as Image).get_used_rect()
		c["im"] = im0
		c["bb"] = bb0
	var img: Image = cache[key]
	var p := Vector2i(cx - (w + 8) / 2, by - 15)
	c["im"].blend_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), p)
	var ur: Rect2i = cache[key + "|u"]
	_grow(c, Rect2i(p + ur.position, ur.size))

static func _heap_draw(c: Dictionary, cx: int, by: int, w: int, kinds: Array, salt: int) -> void:
	var rows := 2 if w < 14 else 3
	for r in rows:
		var rw := w - r * w / (rows + 1)
		var y := by - 3 - r * 2
		var x := cx - rw / 2
		var i := 0
		while x < cx + rw / 2:
			var hv := Px.hash3(r * 17 + i, salt, 607)
			var bw := mini(3 + hv % 3, cx + rw / 2 - x + 1)
			var kind: String = kinds[(hv >> 4) % kinds.size()]
			_block(c, x, y - (hv >> 7) % 2, maxi(bw, 2), 3, kind)
			x += bw + (hv >> 9) % 2
			i += 1

## Fallen beam: a 2 px pole with an INK rim and a lit upper edge (burnt: charcoal, a grey ash edge).
static func _beam(c: Dictionary, x0: int, y0: int, x1: int, y1: int, burnt: bool = false) -> void:
	_mline(c, x0, y0, x1, y1, 2)
	_paint(c, CHAR[2] if burnt else P.WOOD[1])
	_ln(c, x0, y0 - 1, x1, y1 - 1, CHAR[4] if burnt else P.WOOD[2])

## What every ruin variant of "<role>/<t>" shares, measured once on the intact sprite: its main front face
## (fx0..fx1, sprite px), whether the body is rectangular (boxy: a roofless room behind it) or round, each
## column's ground row (overhangs and poles dropped), the room depth D.
static func _ruin_info(c: Dictionary, role: String, t: int) -> Dictionary:
	var e: Dictionary = c["out"]["%s/%d" % [role, t]]
	var src: Image = e["img"]
	var o: Vector2i = e["origin"]
	var sz: Vector2i = CD.ROLE_SIZE[role]
	var org := Vector2i(ML + sz.x * 16, GB)
	var w := src.get_width()
	var h := src.get_height()
	var id: String = c["id"]
	var alien: bool = c["alien"]
	var round := not alien and (t == 0 or (t == 1 and (id == "timber" or id == "stone")))
	# the main front face: longest solid run 8 px above the ground (before doors and windows open up)
	var data0 := src.get_data()
	var fx0 := w / 4
	var fx1 := w * 3 / 4
	var ry := clampi(o.y - 8, 0, h - 1)
	var run := 0
	var best := 0
	for x in w + 1:
		if x < w and _sol(data0, w, x, ry):
			run += 1
		else:
			if run > best:
				best = run
				fx0 = x - run
				fx1 = x - 1
			run = 0
	# a rectangular body (straight walls 18 px up at both ends of the face) gets a roofless room
	var ry2 := clampi(o.y - 18, 0, h - 1)
	var boxy := false
	if not alien and not round and best >= 20:
		if _sol(data0, w, fx0 + 2, ry2):           # walls straight up from the left end: as far as they go
			var e2 := fx0 + 2
			while e2 < fx1 and _sol(data0, w, e2 + 1, ry2):
				e2 += 1
			boxy = e2 - fx0 >= 20
			fx1 = e2 if boxy else fx1
		elif _sol(data0, w, fx1 - 2, ry2):
			var s2 := fx1 - 2
			while s2 > fx0 and _sol(data0, w, s2 - 1, ry2):
				s2 -= 1
			boxy = fx1 - s2 >= 20
			fx0 = s2 if boxy else fx0
	var base0 := _bases(data0, w, h, o.y + 1, 27)   # higher things (flags, totem wings, platforms) fall
	# overhangs (cap brims, eaves) stand on nothing: drop a column whose ground is well above a
	# neighbour's within 12 px, then slivers under 3 px (poles)
	var bmin := h
	var bmax := -1
	for v in base0:
		if v >= 0:
			bmin = mini(bmin, v)
			bmax = maxi(bmax, v)
	var base := base0
	if bmax - bmin > 5:                       # something stands higher than the rest: check overhangs
		var lo := _win_max(base0, 12)
		base = PackedInt32Array()
		base.resize(w)
		for x in w:
			base[x] = base0[x] if base0[x] >= 0 and lo[x] - base0[x] <= 5 else -1
	var x0r := -1
	for x in w + 1:
		if x < w and base[x] >= 0:
			if x0r < 0:
				x0r = x
		elif x0r >= 0:
			if x - x0r < 3:
				for q in range(x0r, x):
					base[q] = -1
			x0r = -1
	# the room is as deep as the building looked (half its height): a ruin never outgrows it
	var D := 0
	if boxy:
		var mid := clampi((fx0 + fx1) / 2, 0, w - 1)
		var tall := 0
		for x in [fx0 + 4, mid, fx1 - 4]:
			var xc := clampi(x, 0, w - 1)
			for y in o.y:
				if data0[(y * w + xc) * 4 + 3] >= SOLID_A:
					tall = maxi(tall, o.y - y)
					break
		D = clampi(tall / 2, 14, sz.y * 32 - 36)
	return {"e": e, "src": src, "data": data0, "o": o, "sz": sz, "org": org, "pos": org - o, "w": w, "h": h,
		"round": round, "boxy": boxy, "fx0": fx0, "fx1": fx1, "base": base, "D": D, "role": role, "t": t,
		"salt": _sh(role) * 7 + t * 131 + int(c["s"]) * 977}

## One ruin of "<role>/<t>" (header "/r<v>", "/rb<v>"). shape = v % 3: 0 the roofless shell (walls broken
## along a jagged line; a room / ring / dead patch behind; rubble), 1 one end still stands and the rest caved
## in (the roof slab down across the room, the heap spilling out of the low end; aliens: a big piece toppled),
## 2 levelled to the foundation with one corner (aliens: a spire / shard / stalk stump) standing and a young
## tree in the floor. burnt: the same breaks scorched: soot along every broken top and above the openings,
## charcoal timber, an ash floor, a burn mark round the foot, all of it darker; a burned house that was
## levelled keeps only its chimney.
static func _ruin_v(c: Dictionary, A: Dictionary, v: int, burnt: bool, name: String) -> void:
	var e: Dictionary = A["e"]
	var data: PackedByteArray = A["data"]
	var o: Vector2i = A["o"]
	var pos: Vector2i = A["pos"]
	var w: int = A["w"]
	var h: int = A["h"]
	var role: String = A["role"]
	var t: int = A["t"]
	var id: String = c["id"]
	var alien: bool = c["alien"]
	var boxy: bool = A["boxy"]
	var round: bool = A["round"]
	var fx0: int = A["fx0"]
	var fx1: int = A["fx1"]
	var base: PackedInt32Array = A["base"]
	var shape: int = ([0, 2, 1][v % 3] as int) if burnt else v % 3
	var salt: int = int(A["salt"]) + v * 7919 + (4001 if burnt else 0)
	var hv0 := Px.hash3(salt, v, 5309)
	var left_hi := hv0 % 2 == 0          # caved / levelled: which end still stands
	var hc: int
	var jag := 4
	if boxy:
		hc = {"hut": 13, "house": 13, "hall": 16, "store": 11, "work": 12, "temple": 18, "tower": 22}[role]
	elif round:
		hc = 7 if t == 0 else 9
		jag = 3
	else:
		hc = {"hut": 10, "house": 10, "hall": 13, "store": 9, "work": 10, "temple": 14, "tower": 16}[role]
		if id == "crystal":
			hc += 3
			jag = 6
		elif id == "spore":
			hc += 3
	var hcol := _jag_heights(w, hc, jag, salt, id == "crystal")
	var span := maxi(fx1 - fx0, 1)
	var chimney := false
	match shape:
		0:
			if boxy:
				for x in range(fx0, mini(fx0 + 5, w)):
					hcol[x] += 6
				for x in range(maxi(fx1 - 4, 0), fx1 + 1):
					hcol[x] += 4
		1:
			for x in w:
				var u := clampf(float(x - fx0) / span, 0.0, 1.0)
				if not left_hi:
					u = 1.0 - u
				var f := 1.3 if u < 0.2 else (0.15 if u > 0.7 else lerpf(1.3, 0.15, (u - 0.2) / 0.5))
				hcol[x] = maxi(roundi(hcol[x] * f), 2)
			if boxy:
				var ex := fx0 if left_hi else maxi(fx1 - 4, 0)
				for x in range(ex, mini(ex + 5, w)):
					hcol[x] += 5
		_:
			for x in w:
				hcol[x] = 2 + Px.hash3(x / 3, salt, 61) % 3
			chimney = burnt and boxy and id != "adobe"
			if not chimney and not (round and t == 0):
				var cw := (6 + (hv0 >> 2) % 4) if boxy else (5 + (hv0 >> 2) % 3)
				var k0: int
				if boxy or round:
					k0 = fx0 if left_hi else fx1 - cw + 1
				else:
					k0 = (fx0 + fx1) / 2 - cw / 2 + ((hv0 >> 5) % 9 - 4) * span / 10
				k0 = clampi(k0, 0, maxi(w - cw, 0))
				var sh := (hc + 4 + (hv0 >> 7) % 6) if boxy else (hc + 2 if round else hc + 6)
				for x in range(k0, mini(k0 + cw, w)):
					var inner := (x >= k0 + cw - 2) if (left_hi or not (boxy or round)) else (x < k0 + 2)
					hcol[x] = sh - Px.hash3(x, salt, 67) % 3 - (4 if inner else 0)
	var cut := PackedInt32Array()
	cut.resize(w)
	for x in w:
		cut[x] = h if base[x] < 0 else base[x] - hcol[x] + 1
	var stub: Image = (A["src"] as Image).duplicate()
	var top := _cut(stub, data, cut)
	# raised units (further back) keep nothing under their own foot: their baked shadow goes too
	var gx := 0
	for x in w + 1:
		if x == w or base[x] != base[gx]:
			if base[gx] >= 0 and base[gx] < o.y - 4:
				stub.fill_rect(Rect2i(gx, base[gx] + 3, x - gx, h - base[gx] - 3), CLEAR)
			gx = x
	# what survives of windows, doors, fires: open (rooms) or dead
	var dead := _dead_map(c)
	for f: Rect2i in e["fires"]:
		if f.end.y > top:
			_douse(stub, f)
	for p: Vector2i in e["lights"]:
		if p.y + 3 > top:
			_remap(stub, Rect2i(p - Vector2i(5, 7), Vector2i(11, 10)), dead)
	for r: Rect2i in e["windows"]:
		if r.end.y > top:
			if boxy:
				stub.fill_rect(r, CLEAR)
			else:
				_remap(stub, r, dead)
	var glow_holes := [P.FIRE[1].to_rgba32(), CHITIN_GLOW[0].to_rgba32()]
	for d: Array in e["doors"]:
		if (d[0] as Rect2i).end.y > top:
			if boxy:
				stub.fill_rect(d[0], CLEAR)
			elif glow_holes.has(int(d[1])):
				_remap(stub, d[0], {int(d[1]): HOLE})
	var kept := stub.get_region(Rect2i(0, top, w, h - top))
	if burnt:
		kept.adjust_bcs(0.86, 1.05, 0.72)
		_soot(kept, cut, top, e, salt)
	else:
		kept.adjust_bcs(0.92, 1.0, 0.55 if id == "crystal" else 0.75)   # weathered
	# what lies behind the stub
	var mid := clampi((fx0 + fx1) / 2, 0, w - 1)
	var fy := pos.y + (base[mid] if base[mid] >= 0 else o.y - 3)
	var mats := _mat_of(c, t) if not alien else []
	if burnt:
		_scorch_ground(c, maxi(pos.x + fx0 - 2, ML - 2), mini(pos.x + fx1 + 3, ML + int((A["sz"] as Vector2i).x) * 32 + 2), fy)
	if boxy:
		_ruin_room(c, pos.x + fx0, pos.x + fx1 + 1, fy, int(A["D"]), mats, hc, salt, shape, left_hi, burnt)
		if chimney:
			_burnt_chimney(c, A, t, fy, hc, left_hi, hv0)
	elif round:
		_ruin_ring(c, pos.x + fx0, pos.x + fx1 + 1, fy, mats, hc, t, salt, shape, left_hi, burnt)
	else:   # (the dead ground stays on the footprint even where the building overhung it)
		var lo := ML - 2
		var hi := ML + int((A["sz"] as Vector2i).x) * 32 + 2
		_ruin_patch(c, clampi(pos.x + fx0, lo, hi - 8), clampi(pos.x + fx1 + 1, lo + 8, hi), fy, salt, mats, shape, burnt)
	c["im"].blend_rect(kept, Rect2i(0, 0, w, h - top), pos + Vector2i(0, top))
	var ur := kept.get_used_rect()            # the sprite is only as big as what is left
	if ur.has_area():
		_grow(c, Rect2i(pos + Vector2i(0, top) + ur.position, ur.size))
	if id == "spore" and shape != 1:
		_fallen_caps(c, pos, base, salt, ML, ML + int((A["sz"] as Vector2i).x) * 32)
	_ruin_front(c, A, shape, left_hi, burnt, fy, mats, salt)
	if burnt:
		_char_all(c)
	_emit(c, name, A["org"])

## In front of a ruin's face: rubble (caved: the heap spilling out of the low end with a rafter sticking out
## of it), loose stones, grass at the foot of the walls; aliens: fragments, the big toppled piece.
static func _ruin_front(c: Dictionary, A: Dictionary, shape: int, left_hi: bool, burnt: bool, fy: int, mats: Array, salt: int) -> void:
	var pos: Vector2i = A["pos"]
	var sz: Vector2i = A["sz"]
	var x0: int = pos.x + int(A["fx0"])
	var x1: int = pos.x + int(A["fx1"]) + 1
	var lo := ML                      # the footprint's columns on the canvas
	var hi := ML + sz.x * 32
	var span := maxi(x1 - x0, 8)
	var id: String = c["id"]
	if c["alien"]:
		x0 = maxi(x0, lo + 6)                 # fragments stay on the footprint
		x1 = maxi(mini(x1, hi - 6), x0 + 8)
		match shape:
			1:
				var lx := (x1 - span / 4) if left_hi else (x0 + span / 4)
				_alien_fall(c, clampi(lx, lo + 10, hi - 10), fy + 1, 1 if left_hi else -1)
				_alien_debris(c, x0, x1, fy + 2, salt, 2)
			2:
				_alien_debris(c, x0, x1, fy + 2, salt, 4 if span > 30 else 3)
			_:
				_alien_debris(c, x0, x1, fy + 2, salt, 3 if id == "spore" else 2)
	else:
		var wk := _bk(String(mats[0]), burnt)
		var rk := _bk(String(mats[1]), burnt)
		match shape:
			1:
				var hw := 22 if span >= 44 else 16
				var lx := (x1 - span / 5) if left_hi else (x0 + span / 5)
				lx = clampi(lx, lo + (hw + 8) / 2 - 3, hi - (hw + 8) / 2 + 3)
				var d := 1 if left_hi else -1
				_beam(c, lx - 6 * d, fy - 8, lx + 9 * d, fy, burnt)      # a rafter end sticking out of the heap
				_heap(c, lx, fy + 3, hw, [rk, wk, rk], salt + 5)
				var sa := clampi(lx + 8 * d, lo + 2, hi - 6)
				var sb := clampi(lx + 20 * d, lo + 2, hi - 6)
				_stones(c, mini(sa, sb), maxi(sa, sb) + 4, fy + 4, 3, wk, salt + 6)
			2:
				_stones(c, x0 + 2, x1 - 2, fy + 4, 3 + span / 24, wk, salt + 6)
				if span > 30:
					var hx := x0 + span / 3 + Px.hash3(salt, 3, 71) % maxi(span / 3, 1)
					_heap(c, clampi(hx, lo + 10, hi - 10), fy + 3, 8, [wk, rk], salt + 5)
			_:
				var hx := x0 + 4 + Px.hash3(salt, 3, 71) % maxi(span - 8, 1)
				_heap(c, hx, fy + 3, 9 + Px.hash3(salt, 4, 71) % 5, [wk, wk, rk], salt + 5)
	if not burnt:
		for k in [2, 2, 3][shape]:
			var hv := Px.hash3(k, salt, 7121)
			_tuft(c, x0 + 1 + hv % maxi(span - 7, 1), fy + 1 + (hv >> 9) % 2, hv >> 3)

## Roofless rectangular building: dirt floor (burnt: ash), the back wall, the side walls' broken tops (x0..x1 =
## the front face, fy its foot row, all canvas px). shape 0: walls standing broken, rubble and a fallen beam;
## 1: the back wall runs from the standing end down to a stub, the roof slab leans from there onto the floor,
## the heap lies at the low end; 2: only the foundation course, small heaps, a young tree (burnt: charred
## posts). Grass tufts on the floor unless burnt.
static func _ruin_room(c: Dictionary, x0: int, x1: int, fy: int, D: int, mats: Array, hc: int, salt: int, shape: int = 0, left_hi: bool = true, burnt: bool = false) -> void:
	var yb := fy - D
	var wk: String = mats[0]
	var hk := _bk(wk, burnt)
	var hr := _bk(String(mats[1]), burnt)
	var fw := x1 - x0
	var fl := _ash_tile(c) if burnt else _floor_tile(c)
	var ox := Px.hash3(salt, 0, 13) % 40
	var oy := Px.hash3(salt, 1, 13) % 40
	c["im"].blit_rect(fl, Rect2i(ox, oy, mini(fw, 160 - ox), mini(D, 120 - oy)), Vector2i(x0, yb))
	_grow(c, Rect2i(x0, yb, fw, D))
	_r(c, x0, yb, fw, 3, P.GRAVEL[0] if burnt else P.DIRT[1])
	match shape:
		1:
			var a := x0 + fw / 3
			var b := x0 + fw * 2 / 3
			var hs := [maxi(hc - 2, 5), hc + 6]
			var ms := [maxi(hc / 2, 3), maxi(hc - 3, 4)]
			var ls := [2, 4]
			var segs := [[x0, a] + (hs if left_hi else ls), [a, b] + ms, [b, x1] + (ls if left_hi else hs)]
			for k in 3:
				var sg: Array = segs[k]
				_jag_wall(c, sg[0], sg[1], yb, sg[2], sg[3], wk, salt + 11 + k, int(sg[3]) <= 4)
			_side_walls(c, x0, x1, yb, fy, hc - 2, wk, salt, 1 if left_hi else 2)
			_roof_slab(c, x0, x1, yb, fy, hc, hr, left_hi, burnt)
			var lx := (x1 - fw / 5) if left_hi else (x0 + fw / 5)
			_heap(c, lx, yb + D * 2 / 3, 16 if fw < 60 else 22, [hr, hr, hk], salt + 1)
		2:
			_jag_wall(c, x0, x1, yb, 2, 4, wk, salt + 11, true)
			_side_walls(c, x0, x1, yb, fy, 2, wk, salt, 3)
			_heap(c, x0 + fw / 4 + Px.hash3(salt, 2, 9) % 6, yb + D / 2, 8, [hk, hr], salt + 2)
			if fw > 36:
				_heap(c, x1 - fw / 4 - Px.hash3(salt, 3, 9) % 6, yb + D * 3 / 4 + 1, 8, [hk, hk], salt + 3)
			if burnt:
				for k in 2 + Px.hash3(salt, 4, 9) % 2:
					var hv := Px.hash3(k, salt, 919)
					_char_post(c, x0 + 5 + hv % maxi(fw - 10, 1), yb + 6 + (hv >> 8) % maxi(D - 8, 1), 6 + (hv >> 4) % 7)
			else:
				var tx := x0 + fw * (35 + Px.hash3(salt, 5, 9) % 30) / 100
				_sapling(c, tx, yb + D * 3 / 5, mini(9 + D / 3, 18), salt)
				if fw > 40:
					_bush(c, (x0 + 9) if tx > x0 + fw / 2 else (x1 - 10), yb + D / 2, 4, salt)
		_:
			_jag_wall(c, x0, x1, yb, maxi(hc - 6, 5), hc + 2, wk, salt + 11, true)
			_side_walls(c, x0, x1, yb, fy, hc - 2, wk, salt, 3)
			# rubble on the floor and a fallen beam
			var hx := x0 + fw / 3 + Px.hash3(salt, 1, 9) % maxi(fw / 3, 1)
			_heap(c, hx, yb + D * 2 / 3, 10 + fw / 8, [hk, hk, hr], salt + 1)
			if fw > 40:
				_heap(c, x0 + 8 + Px.hash3(salt, 2, 9) % 6, yb + D / 2, 8, [hk, hr], salt + 2)
			var bx := x0 + 6 + Px.hash3(salt, 6, 9) % maxi(fw / 2, 1)
			_beam(c, bx, yb + 6, mini(bx + fw / 3 + 4, x1 - 4), yb + D * 3 / 4, burnt)
	if not burnt:
		for k in [2, 1, 3][shape]:
			var hv := Px.hash3(k, salt, 7127)
			_tuft(c, x0 + 3 + hv % maxi(fw - 9, 1), yb + 6 + (hv >> 8) % maxi(D - 8, 1), hv >> 4)

## The side walls' broken tops, running from the back wall (yb) to the front face (fy), hs px up; sides = bit
## 0 the west wall, bit 1 the east one.
static func _side_walls(c: Dictionary, x0: int, x1: int, yb: int, fy: int, hs: int, wk: String, salt: int, sides: int) -> void:
	for side in 2:
		if sides & (1 << side) == 0:
			continue
		var sx := x0 if side == 0 else x1 - 3
		var y := yb - hs
		var yend := fy - hs
		var k := 0
		while y < yend:
			var hv := Px.hash3(side * 31 + k, salt, 1777)
			var seg := mini(7 + hv % 12, yend - y)
			if k == 0 or hv % 4 != 0:
				_r(c, sx - 1, y - 1, 5, seg + 2, P.INK)
				_pr(c, sx, y, 3, seg, wk, 1)
				_pr(c, sx + 2, y, 1, seg, wk, 0)
			y += seg + 3 + (hv >> 5) % 4
			k += 1

## Caved roof: a slab of the roof leaning from the standing end's wall top down onto the floor, a rafter
## beside it (x0..x1 = the room, yb its back row, fy its front foot).
static func _roof_slab(c: Dictionary, x0: int, x1: int, yb: int, fy: int, hc: int, kind: String, left_hi: bool, burnt: bool) -> void:
	var fw := x1 - x0
	var sw := clampi(fw / 5, 8, 15)
	var d := 1 if left_hi else -1
	var ex := (x0 + 2) if left_hi else (x1 - 3)
	var lx := (x0 + fw * 2 / 5) if left_hi else (x1 - 1 - fw * 2 / 5)
	var ty := yb - hc - 1
	var by := fy - 7
	_mpoly(c, _pv([ex, ty, ex + sw * d, ty + 2, lx + sw * d, by - 5, lx + sw / 2 * d, by, lx, by - 1]))
	_paint(c, kind, 0 if burnt else -1)
	var R := _ramp(c, kind)
	_ln(c, ex, ty, ex + (sw - 1) * d, ty + 2, R[mini(3, R.size() - 1)])
	for k in 2:                               # torn through
		var u := 0.3 + 0.32 * k
		var hx := roundi(lerpf(ex + sw * d * 0.5, lx + sw * d * 0.5, u)) + (k * 2 - 1) * d
		var hy := roundi(lerpf(ty + 1, by - 2, u))
		_r(c, hx - 1, hy - 1, 3 + k, 1, P.INK)
		_r(c, hx - 1, hy, 3 + k, 2, HOLE)
	_beam(c, ex + (sw + 2) * d, ty + 1, lx + (sw + 3) * d, by - 1, burnt)

## A burned house's chimney, still standing at the back of the levelled room (soot-black mouth, the hearth
## opening at its foot).
static func _burnt_chimney(c: Dictionary, A: Dictionary, t: int, fy: int, hc: int, left_hi: bool, hv: int) -> void:
	var pos: Vector2i = A["pos"]
	var ck := String(_hs(c, maxi(t, 2)).get("chimk", "stone"))
	var x := (pos.x + int(A["fx0"]) + 5) if left_hi else (pos.x + int(A["fx1"]) - 11)
	var by := fy - int(A["D"]) + 8
	var ch := hc + 10 + hv % 6
	_block(c, x, by - ch, 7, ch, ck)
	var R := _ramp(c, ck)
	_ri(c, x - 1, by - ch - 2, 9, 2, R[1])
	_r(c, x - 1, by - ch - 2, 9, 1, R[3])
	_r(c, x, by - ch, 7, 4, CHAR[1])
	_r(c, x + 2, by - ch + 4, 3, 3, CHAR[1])
	_r(c, x + 1, by - 7, 5, 1, P.INK)
	_r(c, x + 1, by - 6, 5, 5, HOLE)

## A ruin's floor: trodden dirt with weeds and grit (160x120, built once per style, cut from at an offset).
static func _floor_tile(c: Dictionary) -> Image:
	if c["pats"].has("ruinfloor"):
		return c["pats"]["ruinfloor"]
	var im := Px.img(160, 120)
	im.fill(P.DIRT[2])
	for k in 420:
		var hv := Px.hash3(k, 17, c["seed"])
		var x := hv % 159
		var y := (hv >> 8) % 119
		match (hv >> 16) % 5:
			0: im.fill_rect(Rect2i(x, y, 2, 1), P.DIRT[1])
			1: im.fill_rect(Rect2i(x, y, 2, 1), P.DIRT[3])
			2, 3:
				im.fill_rect(Rect2i(x, y, 1, 2), P.GRASS[1])
				im.set_pixel(x + 1, y + 1, P.GRASS[2])
			_:
				im.fill_rect(Rect2i(x, y, 1, 2), P.GRASS[2])
				im.set_pixel(x, y, P.GRASS[3])
	c["pats"]["ruinfloor"] = im
	return im

## Round hut / tent / dome after a fall: a dark floor ring, the back of the ring broken into stones or
## leaning posts (hide tents: poles and a collapsed hide on the ground). shape 1: the ring stands only on the
## high side, the roof lies in a heap on the other with the rafters leaning across; 2: a low ring of stones /
## post stumps round a cold hearth, a young tree (burnt: a charred pole). burnt: ash floor, charcoal posts.
static func _ruin_ring(c: Dictionary, x0: int, x1: int, fy: int, mats: Array, hc: int, t: int, salt: int, shape: int = 0, left_hi: bool = true, burnt: bool = false) -> void:
	var cx := (x0 + x1) / 2.0
	var rx := maxf((x1 - x0) / 2.0 - 1.0, 6.0)
	var ry := clampf(rx * 0.42, 5.0, 14.0)
	var cy := fy - ry + 2.0
	_mell(c, cx, cy, rx, ry)
	_paint(c, P.GRAVEL[1] if burnt else P.DIRT[1], 0, false)
	_mell(c, cx + 1.0, cy + 1.0, rx * 0.7, ry * 0.6)
	_paint(c, P.GRAVEL[0] if burnt else P.DIRT[0], 0, false)
	var wk: String = mats[0]
	var hide: bool = wk == "hide"
	var posts: bool = hide or wk == "plaster" or wk == "reed"
	var pr: Array = CHAR if burnt else (P.THATCH if wk == "reed" else P.WOOD)
	var bk := _bk(wk, burnt)
	var rk := _bk(String(mats[1]), burnt)
	var d := 1 if left_hi else -1
	var nb := clampi(roundi(rx / 4.0), 5, 12)
	for k in nb:
		var hv := Px.hash3(k, salt, 2203)
		if hv % 5 == 0:
			continue
		var u := (k + 0.5) / nb
		if shape == 1 and ((u > 0.55) if left_hi else (u < 0.45)):
			continue
		var a := PI + PI * u
		var px := roundi(cx + rx * cos(a))
		var py := roundi(cy + ry * sin(a))
		if posts:
			var lean := ((hv >> 4) % 7) - 3
			var ph := (6 + (hv >> 8) % 6) if shape != 2 else (2 + (hv >> 8) % 2)
			_pole(c, px, py, px + lean, py - ph, pr, 1)
		else:
			var bh := (3 + (hv >> 4) % maxi(hc - 1, 2)) if shape != 2 else (2 + (hv >> 4) % 2)
			_block(c, px - 2, py - bh, 4 + (hv >> 9) % 2, bh, bk)
	match shape:
		1:
			var lx := roundi(cx + rx * 0.45 * d)
			if hide:
				_hide_fold(c, roundi(lx - rx * 0.55), roundi(cy), rx, burnt)
			else:
				_heap(c, lx, roundi(cy + 3), 14, [rk, rk, bk] if wk != "plaster" else [rk, "logs", rk], salt + 3)
			var hx := roundi(cx - rx * 0.6 * d)
			for k in 3:
				_pole(c, hx + k * 2 * d, roundi(cy) - hc - 3 + k * 2, lx + (k - 1) * 4, roundi(cy) + 1, pr, 1)
		2:
			var hx := roundi(cx) - 2 * d
			var hy := roundi(cy) + 1
			_el(c, hx, hy, 3.5, 2.0, P.GRAVEL[3] if burnt else P.GRAVEL[1])
			for k in 6:
				var a2 := TAU * k / 6.0
				_block(c, roundi(hx + 5 * cos(a2)) - 1, roundi(hy + 2.5 * sin(a2)) - 1, 2, 2, "stone")
			if burnt:
				_beam(c, roundi(cx - rx * 0.5), roundi(cy) - 1, roundi(cx + rx * 0.3), roundi(cy) + 2, true)
			else:
				_sapling(c, roundi(cx + rx * 0.45 * d), roundi(cy) - 1, 9 + Px.hash3(salt, 2, 9) % 5, salt)
				_tuft(c, roundi(cx - rx * 0.5 * d) - 2, roundi(cy) + 2, salt + 5)
		_:
			if hide:
				# the hide lies in folds on the floor
				_hide_fold(c, roundi(cx) - roundi(rx * 0.5), roundi(cy), rx, burnt)
				_pole(c, roundi(cx - rx * 0.6), roundi(cy + 1), roundi(cx + rx * 0.5), roundi(cy - 4), pr, 1)
			else:
				_heap(c, roundi(cx + rx * 0.3), roundi(cy + 2), 9, [bk, rk] if wk != "plaster" else ["logs", rk], salt + 3)

## A collapsed hide lying in folds (hx = its west end, hy its middle row).
static func _hide_fold(c: Dictionary, hx: int, hy: int, rx: float, burnt: bool) -> void:
	_mpoly(c, _pv([hx, hy - 3, hx + rx * 0.6, hy - 5, hx + rx * 1.1, hy - 1, hx + rx * 0.8, hy + 3, hx + 2, hy + 2]))
	_paint(c, "char" if burnt else "hide", 0)
	_ln(c, hx + 4, hy - 2, roundi(hx + rx * 0.7), hy + 1, CHAR[3] if burnt else HIDE[1])

## Alien site after a fall: dead ground (burnt: ash), then the husks (the stub is drawn over it). shape 2
## (levelled): more fragments, and life comes back (a young tree, grass, the species' own sprouts).
static func _ruin_patch(c: Dictionary, x0: int, x1: int, fy: int, salt: int, mats: Array = [], shape: int = 0, burnt: bool = false) -> void:
	var cx := (x0 + x1) / 2.0
	var rx := maxf((x1 - x0) / 2.0 + 2.0, 8.0)
	var ry := clampf(rx * 0.32, 4.0, 12.0)
	_mell(c, cx, fy - ry + 3.0, rx, ry)
	_paint(c, P.GRAVEL[1] if burnt else P.DIRT[1], 0, false)
	_mell(c, cx - 2.0, fy - ry + 3.0, rx * 0.6, ry * 0.6)
	_paint(c, P.GRAVEL[0] if burnt else P.DIRT[0], 0, false)
	if mats.is_empty():
		_alien_debris(c, x0, x1, roundi(fy - ry * 1.2), salt + 9, 3 if shape == 2 else 2)
	else:
		_heap(c, roundi(cx - rx * 0.3), roundi(fy - ry * 0.8), 10, [_bk(String(mats[0]), burnt), _bk(String(mats[1]), burnt)], salt + 9)
	if burnt:
		return
	if shape == 2:
		_sapling(c, roundi(cx + rx * 0.4), roundi(fy - ry * 0.9), 10 + Px.hash3(salt, 7, 9) % 4, salt)
		_sprouts(c, x0 + 3, x1 - 3, roundi(fy - ry * 0.6), salt)
	_tuft(c, roundi(cx - rx * 0.6), roundi(fy - ry * 0.4), salt + 7)

## Spore ruins: each stalk stump's cap lies rotting on the ground beside it.
static func _fallen_caps(c: Dictionary, pos: Vector2i, base: PackedInt32Array, salt: int, lo: int = -BIG, hi: int = BIG) -> void:
	var w := base.size()
	var x0r := -1
	var n := 0
	for x in w + 1:
		if x < w and base[x] >= 0:
			if x0r < 0:
				x0r = x
		elif x0r >= 0:
			var rw := x - x0r
			if rw >= 5 and n < 3:
				var hv := Px.hash3(x0r, salt, 4447)
				var r := clampi(rw * 8 / 10 + 3, 6, 15)
				var side := -1 if hv % 2 == 0 else 1
				var cx := clampi(pos.x + (x0r + x) / 2 + side * (rw / 2 + r / 2), lo + r - 3, hi - r + 3)   # stays on the footprint
				var by := pos.y + base[(x0r + x) / 2] + 2 - (hv >> 3) % 3
				_mhalf(c, cx, by, r, 4 + r / 5)
				_paint(c, "cap", -1)
				_r(c, cx - r + 2, by, 2 * r - 3, 1, STALK[1])
				_r(c, cx - r + 3, by + 1, 2 * r - 6, 1, P.INK)
				_px(c, cx - r / 3, by - 3, CAP[2])
				_px(c, cx + r / 4, by - 2, CAP[2])
				n += 1
			x0r = -1

## Shell shards (hive), crystal fragments (crystal), fallen caps (spore) scattered over x0..x1 at by.
static func _alien_debris(c: Dictionary, x0: int, x1: int, by: int, salt: int, n: int) -> void:
	var span := maxi(x1 - x0 - 8, 1)
	for k in n:
		var hv := Px.hash3(k, salt, 3907)
		var x := x0 + 4 + hv % span
		var y := by + (hv >> 8) % 4
		match c["id"]:
			"hive":
				var s := 4 + (hv >> 12) % 4
				_mpoly(c, _pv([x - s, y, x - s / 2, y - s + 1, x + s / 2, y - s, x + s, y - 1, x, y + 1]))
				_paint(c, "chitin", 0)
				_ln(c, x - s / 2, y - s + 2, x + s / 2 - 1, y - s + 1, CHITIN[3])
			"crystal":
				var s2 := 3 + (hv >> 12) % 3
				var lean := ((hv >> 15) % 3) - 1
				_mpoly(c, _pv([x - s2 * 2, y, x - s2 + lean, y - s2, x + s2 * 2, y - s2 + 1, x + s2, y + 1]))
				_paint(c, CRYSTAL[1].lerp(ROCK[2], 0.45))
				_ln(c, x - s2, y - s2 + 1, x + s2, y - s2 + 2, CRYSTAL[2].lerp(ROCK[3], 0.4))
			_:
				var r := 6 + (hv >> 12) % 5
				_mhalf(c, x, y, r, 3 + (hv >> 15) % 2)
				_paint(c, "cap", -1)
				_r(c, x - r + 2, y, 2 * r - 4, 1, STALK[1])
				_px(c, x - r / 3, y - 2, CAP[3])

# --- Broken walls, rubble -----------------------------------------------------------------------------------

## Cut copy of an emitted sprite, cropped to what is left: column x keeps `keep[x]` of the sprite's height
## above its ground (the lowest solid row); overhangs (caps) above the line go.
static func _cut_sprite(c: Dictionary, name: String, keep: PackedFloat32Array, out_name: String) -> void:
	var e: Dictionary = c["out"][name]
	var im: Image = (e["img"] as Image).duplicate()
	var w := im.get_width()
	var h := im.get_height()
	var data := im.get_data()
	var cut := PackedInt32Array()
	cut.resize(w)
	var gnd := -1
	var tp := h
	for x in w:
		for y in range(h - 1, -1, -1):
			if data[(y * w + x) * 4 + 3] >= SOLID_A:
				gnd = maxi(gnd, y)
				break
		for y in h:
			if data[(y * w + x) * 4 + 3] >= SOLID_A:
				tp = mini(tp, y)
				break
	for x in w:
		cut[x] = h if gnd < 0 else gnd - roundi((gnd - tp + 1) * keep[x]) + 1
	var top := _cut(im, data, cut)
	var o: Vector2i = e["origin"]
	var left := im.get_region(Rect2i(0, top, w, h - top))
	left.adjust_bcs(0.92, 1.0, 0.55 if c["id"] == "crystal" else 0.75)   # weathered like the ruins
	c["out"][out_name] = {"img": left, "origin": o - Vector2i(0, top),
		"windows": [], "smoke": [], "lights": [], "doors": [], "fires": []}

static func _wall_ruins(c: Dictionary) -> void:
	for k in range(1, CD.WALL_KINDS + 1):
		var d := _wspec(c, k)
		var salt := k * 613 + int(c["s"]) * 37
		# hr: ends at full height (an intact neighbour meets it cleanly), a jagged break between
		var wh: int = (c["out"]["wall/%d/h" % k]["img"] as Image).get_width()
		var keep := PackedFloat32Array()
		keep.resize(wh)
		var jh := _jag_heights(wh, 50, 14, salt)
		for x in wh:
			keep[x] = 1.0 if x < 3 or x >= wh - 3 else clampf(jh[x] / 100.0, 0.22, 0.72)
		_cut_sprite(c, "wall/%d/h" % k, keep, "wall/%d/hr" % k)
		# postr: a stub
		var pw: int = (c["out"]["wall/%d/post" % k]["img"] as Image).get_width()
		var kp := PackedFloat32Array()
		kp.resize(pw)
		var jp := _jag_heights(pw, 45, 10, salt + 1)
		for x in pw:
			kp[x] = clampf(jp[x] / 100.0, 0.25, 0.6)
		_cut_sprite(c, "wall/%d/post" % k, kp, "wall/%d/postr" % k)
		_wall_vr(c, d, k, salt)
		# rubble: a heap of the wall where it stood (tile centre line)
		var cx := WX + 16
		var by := GB - 16 + int(d["t"]) / 2 + 4
		_shadow_strip(c, cx - 11, by - 1, 24, 3)
		_wall_heap(c, d, cx, by, 22, salt + 2)
		_emit(c, "wall/%d/rubble" % k, Vector2i(cx, GB))

## The wall's own debris: blocks of its face and cap (solid), logs and a stake stump (rail / stakes),
## shell / crystal / stalk pieces (aliens).
static func _wall_heap(c: Dictionary, d: Dictionary, cx: int, by: int, w: int, salt: int) -> void:
	match d["type"]:
		"rail", "stakes":
			for i in 3:
				var hv := Px.hash3(i, salt, 51)
				var lw := 9 + hv % 6
				var lx := cx - w / 2 + (hv >> 4) % maxi(w - lw, 1)
				var ly := by - 2 - i * 2
				_ri(c, lx, ly, lw, 2, P.WOOD[2])
				_r(c, lx, ly, lw, 1, P.WOOD[3])
				_px(c, lx + lw - 1, ly, P.WOOD[4])
			if d["type"] == "stakes":
				_ri(c, cx + w / 2 - 5, by - 7, 3, 6, P.WOOD[2])
				_r(c, cx + w / 2 - 5, by - 7, 1, 6, P.WOOD[3])
		"spikes":
			_heap(c, cx, by, w - 6, ["chitin"], salt)
			_alien_debris(c, cx - w / 2, cx + w / 2, by, salt + 3, 1)
		"shards":
			_heap(c, cx, by, w - 6, ["rock"], salt)
			_alien_debris(c, cx - w / 2, cx + w / 2, by, salt + 3, 2)
		"shrooms":
			_heap(c, cx, by, w - 8, ["stalk"], salt)
			_alien_debris(c, cx - w / 2, cx + w / 2, by, salt + 3, 1)
		_:
			_heap(c, cx, by, w, [d["mat"], d["mat"], d["cap"]], salt)

## vr: a breach in a N-S run. Nothing of the strip is left: the tile to the north shows its own end face
## (the face a v tile normally hides under the next one), the ground shows to the next strip, rubble on it.
static func _wall_vr(c: Dictionary, d: Dictionary, k: int, salt: int) -> void:
	var e: Dictionary = c["out"]["wall/%d/v" % k]
	var org := Vector2i(WX + 16, GB)
	var pos := org - (e["origin"] as Vector2i)
	c["bb"] = Rect2i()
	_wall_heap(c, d, org.x - 1, pos.y + 31, 12, salt + 4)
	_emit(c, "wall/%d/vr" % k, org)

## A small debris heap of the style's main material where a prop stood.
static func _rubble_prop(c: Dictionary) -> void:
	var x := WX + 16
	var by := GB - 2
	var kinds: Array
	match c["id"]:
		"hive": kinds = ["chitin", "chitin", "plates"]
		"crystal": kinds = ["rock", "rock", "crystal"]
		"spore": kinds = ["stalk", "stalk", "cap"]
		_: kinds = [String(_hs(c, 2)["wall"]), "planks", String(_hs(c, 2).get("roof", "adobe"))]
	_shadow(c, x - 9, x + 9, by + 1, 4)
	_heap(c, x, by, 16, kinds, int(c["s"]) * 13 + 5)
	if not c["alien"]:
		_beam(c, x - 8, by - 3, x + 6, by - 7)
	else:
		_alien_debris(c, x - 8, x + 8, by, int(c["s"]) * 13 + 7, 1)
	_emit(c, "prop/rubble", Vector2i(x, GB))

# --- Burned ruins ---------------------------------------------------------------------------------------------

const CHAR := [Color("#0d0a10"), Color("#1c1519"), Color("#2e2328"), Color("#463a3c"), Color("#675a58")]   # charcoal
const SOOT := Color(0.06, 0.04, 0.07)
const BURNS := ["logs", "planks", "shingle", "dshingle", "thatch", "reed", "hide", "turf"]   # burn to charcoal

## Material of a burned heap / slab: timber, thatch and hide are charcoal now.
static func _bk(kind: String, burnt: bool) -> String:
	return "char" if burnt and BURNS.has(kind) else kind

## Soot on a burned stub (kept = the stub's rows from `top` down): black along every column's broken top,
## fading down the wall, plumes above every opening. Blended through the stub's own alpha (no soot in the air).
static func _soot(kept: Image, cut: PackedInt32Array, top: int, e: Dictionary, salt: int) -> void:
	var w := kept.get_width()
	var h := kept.get_height()
	var ov := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var a1 := Color(SOOT, 0.85)
	var a2 := Color(SOOT, 0.55)
	var a3 := Color(SOOT, 0.3)
	for x in w:
		var y0 := cut[x] - top
		if y0 >= h:
			continue
		var hv := Px.hash3(x / 2, salt, 1201)
		var l1 := 2 + hv % 2
		var l2 := 3 + (hv >> 3) % 6
		ov.fill_rect(Rect2i(x, y0, 1, l1), a1)
		ov.fill_rect(Rect2i(x, y0 + l1, 1, l2), a2)
		ov.fill_rect(Rect2i(x, y0 + l1 + l2, 1, 2 + (hv >> 7) % 4), a3)
	var rs: Array = (e["windows"] as Array).duplicate()
	for d: Array in e["doors"]:
		rs.append(d[0])
	for r: Rect2i in rs:
		if r.end.y <= top:
			continue
		var ry := r.position.y - top
		ov.fill_rect(Rect2i(r.position.x - 1, ry - 5, r.size.x + 2, 5), a2)
		ov.fill_rect(Rect2i(r.position.x, ry - 9, r.size.x, 4), a3)
		ov.fill_rect(Rect2i(r.position.x - 1, ry - 1, r.size.x + 2, 1), a1)
	kept.blend_rect_mask(ov, kept.duplicate(), Rect2i(0, 0, w, h), Vector2i.ZERO)

## Burn mark on the ground round a burned ruin's foot (translucent; drawn first, under everything).
static func _scorch_ground(c: Dictionary, x0: int, x1: int, fy: int) -> void:
	_mell(c, (x0 + x1) / 2.0, fy - 2.0, (x1 - x0) / 2.0, 5.0)
	_paint(c, Color(0.1, 0.06, 0.09, 0.42), 0, false)

## The whole burned ruin a step darker and greyer (one native pass over what was drawn).
static func _char_all(c: Dictionary) -> void:
	var im: Image = c["im"]
	var u: Rect2i = (c["bb"] as Rect2i).intersection(Rect2i(0, 0, im.get_width(), im.get_height()))
	if not u.has_area():
		return
	var sub := im.get_region(u)
	sub.adjust_bcs(0.88, 1.03, 0.75)
	im.blit_rect(sub, Rect2i(Vector2i.ZERO, u.size), u.position)

## A burned ruin's floor: grey ash, charcoal bits, cinders (160x120, built once per set like _floor_tile).
static func _ash_tile(c: Dictionary) -> Image:
	if c["pats"].has("ashfloor"):
		return c["pats"]["ashfloor"]
	var im := Px.img(160, 120)
	im.fill(P.GRAVEL[2])
	for k in 560:
		var hv := Px.hash3(k, 23, c["seed"])
		var x := hv % 156
		var y := (hv >> 8) % 118
		match (hv >> 16) % 8:
			0, 1: im.fill_rect(Rect2i(x, y, 3, 1), P.GRAVEL[1])
			2: im.fill_rect(Rect2i(x, y, 2, 1), P.GRAVEL[3])
			3, 4:
				im.fill_rect(Rect2i(x, y, 3 + (hv >> 20) % 3, 1), CHAR[1])
				im.fill_rect(Rect2i(x + 1, y + 1, 2, 1), CHAR[2])
			5: im.fill_rect(Rect2i(x, y, 2, 1), P.DIRT[1])
			6: im.fill_rect(Rect2i(x, y, 2, 2), P.GRAVEL[1])
			_: im.set_pixel(x, y, P.INK_SOFT)
	c["pats"]["ashfloor"] = im
	return im

## A charred post still standing in the ashes.
static func _char_post(c: Dictionary, x: int, by: int, hgt: int) -> void:
	_ri(c, x, by - hgt, 2, hgt, CHAR[2])
	_r(c, x, by - hgt + 1, 1, hgt - 2, CHAR[3])
	_px(c, x + 1, by - hgt, CHAR[1])
	_px(c, x, by - hgt - 1, P.INK)

# --- Ruin dressing: loose stones, grass, bushes, young trees ----------------------------------------------------

## n loose stones (small blocks of `kind`) scattered over x0..x1, their feet a row or three above by.
static func _stones(c: Dictionary, x0: int, x1: int, by: int, n: int, kind: String, salt: int) -> void:
	for k in n:
		var hv := Px.hash3(k, salt, 2909)
		var sw := 2 + hv % 3
		var x := x0 + (hv >> 3) % maxi(x1 - x0 - sw, 1)
		_block(c, x, by - 3 - (hv >> 9) % 3, sw, 2, kind)

## Grass tuft standing on row by: 3-5 blades side by side, ragged top, lit on the west half, INK rim.
static func _tuft(c: Dictionary, x: int, by: int, salt: int) -> void:
	var n := 3 + absi(salt) % 3
	var hs: Array[int] = []
	for i in n:
		var hh := 2 + Px.hash3(i, salt, 73) % 3
		if i == 0 or i == n - 1:
			hh = maxi(hh - 1, 2)
		hs.append(hh)
		_r(c, x + i - 1, by - hh - 1, 3, hh + 2, P.INK)
	for i in n:
		var hh := hs[i]
		var lit := i < (n + 1) / 2
		_r(c, x + i, by - hh, 1, hh, P.GRASS[3] if lit else P.GRASS[2])
		_px(c, x + i, by - 1, P.GRASS[1])
		if lit:
			_px(c, x + i, by - hh, P.GRASS[4])

## Young tree: a thin trunk (leaning a little) and a small round crown lit from the top-left, INK rim.
static func _sapling(c: Dictionary, x: int, by: int, hgt: int, salt: int) -> void:
	var hv := Px.hash3(salt, hgt, 3557)
	var r := 4 + hv % 3
	var lean := (hv >> 3) % 3 - 1
	_pole(c, x, by, x + lean, by - hgt, P.BARK, 2)
	var cx := x + lean + 1
	var cy := by - hgt - r + 3
	_mell(c, cx, cy, r, r - 1.0)
	_mell(c, cx + (2 if hv % 2 == 0 else -2), cy + 2.0, r - 1.0, r - 2.0)
	_paint(c, P.LEAF[2])
	_el(c, cx - 1.5, cy - 1.0, r - 2.5, r - 3.0, P.LEAF[3])
	_px(c, cx - 2, cy - 2, P.LEAF[4])
	_px(c, cx + 1, cy - 1, P.LEAF[4])
	_r(c, cx - r + 3, cy + r - 3, 2 * r - 5, 1, P.LEAF[1])

## Round bush of three lobes (r ~ 4..6), lit top-left, INK rim; now and then a few flowers.
static func _bush(c: Dictionary, x: int, by: int, r: int, salt: int) -> void:
	var hv := Px.hash3(salt, r, 3571)
	_mell(c, x - r * 0.5, by - r + 1.0, r * 0.8, r - 1.0)
	_mell(c, x + r * 0.5, by - r + 1.5, r * 0.8, r - 1.5)
	_mell(c, x + (hv % 3 - 1), by - r - 1.0, r * 0.75, r - 1.0)
	_paint(c, P.LEAF[2])
	_el(c, x - r * 0.5 - 0.5, by - r - 0.5, r * 0.45, r * 0.35, P.LEAF[3])
	_px(c, x - r / 2 - 1, by - r - 1, P.LEAF[4])
	_r(c, x - r + 2, by - 1, 2 * r - 3, 1, P.LEAF[1])
	if hv % 3 == 0:
		_px(c, x + 1, by - r, P.FLOWER[1])
		_px(c, x + r / 2 + 1, by - 3, P.FLOWER[1])
		_px(c, x - r / 2, by - 3, P.FLOWER[3])

## New growth on an alien site: young caps (spore), crystal buds (crystal), grass tufts (hive).
static func _sprouts(c: Dictionary, x0: int, x1: int, by: int, salt: int) -> void:
	for k in 3:
		var hv := Px.hash3(k, salt, 3643)
		var x := x0 + hv % maxi(x1 - x0, 1)
		var y := by + (hv >> 8) % 4
		match c["id"]:
			"spore":
				_ri(c, x, y - 2, 1, 2, STALK[3])
				_mhalf(c, x + 0.5, y - 2, 2.5, 2.0)
				_paint(c, CAP[3])
				_px(c, x - 1, y - 4, CAP[4])
			"crystal":
				_mpoly(c, _pv([x, y - 5, x + 2, y - 1, x, y, x - 2, y - 1]))
				_paint(c, CRYSTAL[3])
				_px(c, x - 1, y - 2, CRYSTAL[5])
			_:
				_tuft(c, x, y, hv >> 5)

## A big piece of an alien building lying where it fell (hive: a curved shell plate, crystal: a toppled
## shard, spore: a cap on its side and a length of stalk); d = +1: it fell toward the east.
static func _alien_fall(c: Dictionary, x: int, by: int, d: int) -> void:
	match c["id"]:
		"hive":
			_mpoly(c, _pv([x - 9 * d, by, x - 7 * d, by - 6, x + d, by - 9, x + 8 * d, by - 6, x + 10 * d, by - 1, x + 2 * d, by + 1]))
			_paint(c, "plates", 0)
			_ln(c, x - 6 * d, by - 6, x + d, by - 8, CHITIN[3])
			_ln(c, x - 4 * d, by - 3, x + 6 * d, by - 4, CHITIN[1])
			_ln(c, x + 3 * d, by - 7, x + 4 * d, by - 2, P.INK)
		"crystal":
			_mpoly(c, _pv([x - 12 * d, by - 1, x - 10 * d, by - 6, x + 9 * d, by - 5, x + 12 * d, by - 1, x + 8 * d, by + 1]))
			_paint(c, CRYSTAL[1].lerp(ROCK[2], 0.4))
			_ln(c, x - 9 * d, by - 5, x + 8 * d, by - 4, CRYSTAL[3].lerp(ROCK[3], 0.35))
			_ln(c, x - 10 * d, by - 2, x + 9 * d, by - 2, CRYSTAL[1].lerp(ROCK[1], 0.5))
			_px(c, x + 10 * d, by - 3, CRYSTAL[4])
		_:
			_block(c, (x - 12) if d > 0 else (x + 4), by - 4, 9, 4, "stalk")
			_mell(c, x + 3 * d, by - 5, 6, 5)
			_paint(c, "cap", 0)
			_el(c, x + 6 * d, by - 5, 2, 3.5, STALK[2])
			_ln(c, x + 6 * d, by - 8, x + 6 * d, by - 2, STALK[1])
			_px(c, x + d, by - 8, CAP[3])

# --- Derelict street props -------------------------------------------------------------------------------------

## "prop/debris/<v>" (header): what lies on an abandoned street, low. 0 loose stones, 1 timber (aliens: a big
## fallen piece), 2 broken goods (a smashed crate, a broken jar, spilled grain; aliens: a split husk), 3 a low
## heap with a piece of roof on it.
static func _debris_props(c: Dictionary) -> void:
	var x := WX + 16
	var by := GB - 2
	var id: String = c["id"]
	var alien: bool = c["alien"]
	var wk := "stone"
	var rk := "stone"
	match id:
		"hive":
			wk = "chitin"
			rk = "plates"
		"crystal":
			wk = "rock"
			rk = "rock"
		"spore":
			wk = "stalk"
			rk = "cap"
		_:
			var o := _hs(c, 2)
			wk = String(o["wall"])
			rk = String(o.get("roof", "adobe"))
	for v in DEBRIS_N:
		var s := int(c["s"]) * 131 + v * 17 + 3
		var hv := Px.hash3(v, s, 4001)
		match v % 4:
			0:
				_shadow(c, x - 9, x + 9, by + 1, 2)
				_stones(c, x - 6, x + 8, by - 1, 2, rk if not alien else wk, s + 1)
				_stones(c, x - 11, x + 11, by + 2, 5, wk, s)
			1:
				_shadow(c, x - 10, x + 10, by + 1, 2)
				if alien:
					_alien_fall(c, x, by, 1 if hv % 2 == 0 else -1)
				else:
					_beam(c, x - 11, by - 2, x + 9, by - 5)
					_beam(c, x - 6, by - 7, x + 11, by - 1)
					_stones(c, x - 4, x + 6, by + 2, 2, wk, s)
			2:
				_shadow(c, x - 9, x + 9, by + 1, 3)
				if alien:
					_husk(c, x - 1, by, s)
					_alien_debris(c, x - 10, x + 10, by - 1, s, 1)
				else:
					_smashed_crate(c, x - 3, by, s)
			_:
				_shadow(c, x - 10, x + 10, by + 1, 3)
				_heap(c, x - 1, by + 1, 12, [wk, wk, rk], s)
				_mpoly(c, _pv([x + 3, by - 6, x + 9, by - 8, x + 11, by - 5, x + 5, by - 3]))
				_paint(c, rk, 0)
				_stones(c, x - 12, x - 6, by + 2, 1, wk, s + 2)
		_emit(c, "prop/debris/%d" % v, Vector2i(x, GB))

## A smashed crate (lid gone, dark inside, plank ends sticking up), loose planks, a broken jar, spilled grain.
static func _smashed_crate(c: Dictionary, x: int, by: int, s: int) -> void:
	_block(c, x - 5, by - 6, 10, 6, "planks")
	_r(c, x - 4, by - 6, 7, 2, HOLE)
	_r(c, x + 1, by - 6, 3, 1, P.INK)
	_px(c, x - 3, by - 7, P.PLANK[3])
	_px(c, x + 2, by - 7, P.PLANK[2])
	_ri(c, x + 7, by - 2, 6, 1, P.PLANK[2])
	_ri(c, x - 13, by - 3, 5, 1, P.PLANK[1])
	_ri(c, x + 8, by - 6, 2, 2, TERRA[2])
	_ri(c, x + 11, by - 5, 2, 1, TERRA[1])
	for k in 5:
		var hv := Px.hash3(k, s, 4013)
		_px(c, x - 10 + k * 2 + hv % 2, by - 1 + (hv >> 3) % 2, P.WHEAT[2])

## Alien debris: a pod / geode / puffball split open (dark inside), lit on the west.
static func _husk(c: Dictionary, x: int, by: int, s: int) -> void:
	var id: String = c["id"]
	var k := "chitin" if id == "hive" else ("crystal" if id == "crystal" else "cap")
	_mhalf(c, x, by, 7, 7)
	_paint(c, k, 0)
	_mpoly(c, _pv([x - 2, by - 7, x + 3, by - 7, x + 1, by - 2]))
	_paint(c, HOLE)
	var R := _ramp(c, k)
	_ln(c, x - 5, by - 4, x - 3, by - 6, R[3])
	if Px.hash3(s, 1, 4017) % 2 == 0:
		_ln(c, x + 3, by - 5, x + 5, by - 2, P.INK)

## "prop/weeds/<v>" (header): 0 a clump of grass tufts, 1 a bush, 2 a young tree, 3 tall weeds in flower
## (spore / crystal: young caps / crystal buds among the grass).
static func _weed_props(c: Dictionary) -> void:
	var x := WX + 16
	var by := GB - 3
	for v in WEEDS_N:
		var s := int(c["s"]) * 211 + v * 29 + 7
		var hv := Px.hash3(v, s, 4003)
		match v % 4:
			0:
				_tuft(c, x - 2, by - 3, s + 2)
				_tuft(c, x - 7, by, s)
				_tuft(c, x + 1, by + 1, s + 1)
			1:
				_shadow(c, x - 7, x + 7, by + 2, 3)
				_bush(c, x, by + 1, 5 + hv % 2, s)
				_tuft(c, x + 5, by + 2, s + 1)
			2:
				_shadow(c, x - 5, x + 5, by + 2, 2)
				_sapling(c, x - 1, by + 1, 13 + hv % 5, s)
				_tuft(c, x - 7, by + 2, s + 1)
				_tuft(c, x + 2, by + 2, s + 2)
			_:
				_tall_weeds(c, x, by + 1, s)
		_emit(c, "prop/weeds/%d" % v, Vector2i(x, GB))

static func _tall_weeds(c: Dictionary, x: int, by: int, s: int) -> void:
	var id: String = c["id"]
	if id == "spore" or id == "crystal":
		_tuft(c, x - 7, by, s + 3)
		_sprouts(c, x - 5, x + 6, by - 1, s)
		_tuft(c, x + 3, by + 1, s + 4)
		return
	for k in 3:
		var hv := Px.hash3(k, s, 4007)
		var sx := x - 5 + k * 4 + hv % 2
		var sh := 7 + (hv >> 3) % 5
		_r(c, sx, by - sh, 1, sh, P.LEAF[1])
		_px(c, sx - 1, by - sh / 2, P.LEAF[2])
		_px(c, sx + 1, by - sh / 2 - 2, P.LEAF[2])
		_ri(c, sx - 1, by - sh - 2, 3, 2, P.FLOWER[(hv >> 6) % 3] if k != 1 else P.BERRY[2])
	_tuft(c, x - 4, by + 1, s + 3)

# --- Worn and overgrown streets ---------------------------------------------------------------------------------

## Worn ("/w<v>") and overgrown ("/o<v>") copies of the live street tiles (header): paving gone in places
## (transparent: the terrain shows through), cracks, grass in the joints, grit; overgrown = only a few stones
## of the paving (patches of the track) left among grass tufts. Every feature wraps mod 32 (tileable).
static func _street_wear(c: Dictionary) -> void:
	for g: String in ["road", "road2", "plaza"]:
		var src: Image = c["out"]["ground/" + g]["img"]
		if c["id"] == "crystal" and g == "plaza":     # the glowing joints are dead
			src = src.duplicate()
			_remap(src, Rect2i(0, 0, 32, 32), _cmap([CRYSTAL_GLOW[0], ROCK[0]]))
		for v in WEAR_N:
			for over: bool in [false, true]:
				var s: int = _sh(g) * 31 + v * 7907 + (3301 if over else 0) + int(c["seed"])
				var im := _wear_track(src, s, over) if g == "road" else _wear_paving(src, g == "plaza", s, over)
				_emit_ground(c, "ground/%s/%s%d" % [g, "o" if over else "w", v], im)

static func _wear_paving(src: Image, plaza: bool, s: int, over: bool) -> Image:
	var cell := 16 if plaza else 8
	var cells: Array[Vector2i] = []
	for gy in range(0, 32, cell):
		for gx in range(0, 32, cell):
			var ox := (cell / 2) if (gy / cell) % 2 == 1 and not plaza else 0
			cells.append(Vector2i((gx + ox) % 32, gy))
	var n := cells.size()
	var im: Image
	if over:
		# a few stones left: copied out of the live tile onto a clear one
		im = Px.img(32, 32)
		var kept := 0
		for i in n:
			if Px.hash3(i, s, 811) % 100 < (35 if plaza else 24) and kept < n / 3:
				_wrap_blit(im, src, Rect2i(cells[i], Vector2i(cell, cell)))
				kept += 1
		if kept == 0:
			_wrap_blit(im, src, Rect2i(cells[s % n], Vector2i(cell, cell)))
	else:
		# worn keeps most of its paving: ONE clustered gap (a stone or two side by side; plaza: a corner of a
		# slab broken off, below), the heavy loss is the overgrown tiles'
		im = src.duplicate()
		if not plaza:
			var hv0 := Px.hash3(s, 7, 811)
			var cl := cells[hv0 % n]
			_wrap_fill(im, cl.x, cl.y, cell * (1 + (hv0 >> 7) % 2), cell, CLEAR)
	# bites: corners broken off the slabs
	for k in (((2 if plaza else 1) + 1) if over else (1 if plaza else 0)):
		var hv := Px.hash3(k, s, 821)
		var bx := hv % 32
		var by := (hv >> 5) % 32
		var bw := 6 + (hv >> 10) % 4
		var bh := 4 + (hv >> 13) % 3
		_wrap_fill(im, bx, by, bw, bh, CLEAR)
		_wrap_fill(im, bx + 2, by + bh, maxi(bw - 3, 1), 2, CLEAR)
		_wrap_fill(im, bx - 2, by + 1, 2, maxi(bh - 2, 1), CLEAR)
	for k in (3 if plaza else 2):
		var hv := Px.hash3(k, s, 831)
		_wrap_crack(im, hv % 32, (hv >> 5) % 32, 5 + (hv >> 10) % 6, hv >> 14)
	# grass in the joints (each cell's bottom row / east column is joint)
	for k in (12 if over else 7):
		var hv := Px.hash3(k, s, 841)
		var cl := cells[hv % n]
		var along := (hv >> 6) % (cell - 1)
		if (hv >> 4) % 2 == 0:
			_gblade(im, cl.x + along, cl.y + cell - 1, hv >> 11)
		else:
			_gblade(im, cl.x + cell - 1, cl.y + along, hv >> 11)
	for k in 6:
		var hv := Px.hash3(k, s, 851)
		_wrap_px(im, hv % 32, (hv >> 5) % 32, P.GRAVEL[2] if k % 2 == 1 else P.DIRT[1], true)
	for k in (7 if over else 2):
		var hv := Px.hash3(k, s, 861)
		_gtuft(im, hv % 32, (hv >> 5) % 32, hv >> 10)
	return im

static func _wear_track(src: Image, s: int, over: bool) -> Image:
	var im: Image
	if over:
		# a few patches of the track left in the grass
		im = Px.img(32, 32)
		for k in 4:
			var hv := Px.hash3(k, s, 871)
			var r := Rect2i(hv % 32, (hv >> 5) % 32, 5 + (hv >> 10) % 6, 3 + (hv >> 13) % 3)
			_wrap_blit(im, src, r)
			_wrap_blit(im, src, Rect2i(r.position + Vector2i(1 + (hv >> 16) % 3, r.size.y), Vector2i(maxi(r.size.x - 3, 2), 2)))
			_wrap_blit(im, src, Rect2i(r.position + Vector2i(1, -1), Vector2i(maxi(r.size.x - 2, 2), 1)))
	else:
		# grass has taken bits of it back
		im = src.duplicate()
		for k in 1:                           # one clustered patch, not a scatter of holes
			var hv := Px.hash3(k, s, 881)
			var bx := hv % 32
			var by := (hv >> 5) % 32
			var bw := 6 + (hv >> 10) % 4
			var bh := 3 + (hv >> 13) % 3
			_wrap_fill(im, bx, by, bw, bh, CLEAR)
			_wrap_fill(im, bx + 1, by - 1, bw - 2, 1, CLEAR)
			_wrap_fill(im, bx + 1, by + bh, bw - 2, 1, CLEAR)
		for k in 5:
			var hv := Px.hash3(k, s, 891)
			_wrap_px(im, hv % 32, (hv >> 5) % 32, P.GRAVEL[2] if k % 2 == 1 else P.GRAVEL[1], true)
	for k in (6 if over else 3):
		var hv := Px.hash3(k, s, 861)
		_gtuft(im, hv % 32, (hv >> 5) % 32, hv >> 10)
	return im

## fill_rect on a 32x32 tile, wrapping round its edges.
static func _wrap_fill(im: Image, x: int, y: int, w: int, h: int, col: Color) -> void:
	x = posmod(x, 32)
	y = posmod(y, 32)
	for oy in [0, -32]:
		for ox in [0, -32]:
			var r := Rect2i(x + ox, y + oy, w, h).intersection(Rect2i(0, 0, 32, 32))
			if r.has_area():
				im.fill_rect(r, col)

## Copy rect r of the tileable src to the same place on dst, wrapping round the edges.
static func _wrap_blit(dst: Image, src: Image, r: Rect2i) -> void:
	var p := Vector2i(posmod(r.position.x, 32), posmod(r.position.y, 32))
	for oy in [0, -32]:
		for ox in [0, -32]:
			var q := Rect2i(p + Vector2i(ox, oy), r.size).intersection(Rect2i(0, 0, 32, 32))
			if q.has_area():
				dst.blit_rect(src, q, q.position)

## One pixel on a 32x32 tile (wrapped); solid_only: only where the tile is not transparent.
static func _wrap_px(im: Image, x: int, y: int, col: Color, solid_only: bool = false) -> void:
	x = x & 31
	y = y & 31
	if solid_only and im.get_pixel(x, y).a < 0.5:
		return
	im.set_pixel(x, y, col)

## A crack wandering east across the paving (only over solid pixels), its lower lip lit.
static func _wrap_crack(im: Image, x: int, y: int, n: int, hv: int) -> void:
	for i in n:
		var px := x & 31
		var py := y & 31
		if im.get_pixel(px, py).a > 0.5:
			im.set_pixel(px, py, P.INK_SOFT)
			var below := im.get_pixel(px, (py + 1) & 31)
			if below.a > 0.5 and not _is_ink(below):
				im.set_pixel(px, (py + 1) & 31, below.lightened(0.12))
		x += 1
		match (hv >> (i * 2)) & 3:
			0: y -= 1
			1: y += 1

## Grass blade in a joint (2-3 px, dark foot, lit tip).
static func _gblade(im: Image, x: int, y: int, hv: int) -> void:
	_wrap_px(im, x, y, P.GRASS[1])
	_wrap_px(im, x, y - 1, P.GRASS[2] if hv % 2 == 0 else P.GRASS[3])
	if hv % 3 == 0:
		_wrap_px(im, x + 1, y, P.GRASS[2])

## Small grass tuft drawn into a ground tile (no rim: ground decoration), wrapped.
static func _gtuft(im: Image, x: int, y: int, hv: int) -> void:
	var n := 3 + hv % 2
	for i in n:
		var hh := 1 + Px.hash3(i, hv, 73) % 3
		if i == 0 or i == n - 1:
			hh = mini(hh, 2)
		_wrap_px(im, x + i, y, P.GRASS[0])
		for k in range(1, hh + 1):
			_wrap_px(im, x + i, y - k, P.GRASS[3] if (k == hh and i < n / 2 + 1) else (P.GRASS[2] if i % 2 == 0 else P.GRASS[1]))
