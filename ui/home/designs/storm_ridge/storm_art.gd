extends RefCounted
## Storm Over the Ridge: every image the scene needs, drawn once at startup with the game's art
## toolkit (game/art/px.gd + palette.gd) and two of its recipes (the shelter cottage, the pine).
## Coordinates are ART px. Landscape strips are WB px wide and anchored to the canvas's
## bottom-right corner, so any canvas up to WB art px wide is covered.
## Colours are the palette's daylight ramps: the storm grade is applied by scenery.gdshader at draw
## time (warm emissive pixels are copied to a separate, ungraded layer).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")
const Buildings = preload("res://game/art/recipes/buildings.gd")
const Plants = preload("res://game/art/recipes/plants.gd")

const WB := 1100            # strip width (art px)
const SEED := 4071
const CLEAR := Color(0, 0, 0, 0)

# Town layout in strip coordinates (x from the strip's left, y from its top). The town strip is
# TOWN_H tall and its bottom sits PLATEAU_UP px above the canvas bottom... see build_town().
const RIDGE_H := 150        # ridge strip height (bottom-anchored)
const PLATEAU_Y := 46       # plateau top inside the ridge strip  -> canvas y = H - RIDGE_H + 46 = H - 104
const CLIFF_X := WB - 318   # plateau's left lip (strip x)
const TOWN_H := 190         # town strip height; its bottom row = plateau line
const FAR_H := 210
const MID_H := 210

# --- Small helpers --------------------------------------------------------------------------------

static func _col_span(im: Image, x: int, y0: int, y1: int, c: Color) -> void:
	if y1 > y0:
		Px.rect(im, x, y0, 1, y1 - y0, c)

## Deterministic 1-D value noise in [0,1], periodic over `period` cells.
static func _n1(x: float, cell: float, sd: int) -> float:
	var fx := x / cell
	var i := int(floor(fx))
	var f := fx - i
	f = f * f * (3.0 - 2.0 * f)
	return lerpf(Px.rand01(i, sd, 7), Px.rand01(i + 1, sd, 7), f)

static func _fbm1(x: float, sd: int) -> float:
	return _n1(x, 90.0, sd) * 0.55 + _n1(x, 37.0, sd + 1) * 0.3 + _n1(x, 13.0, sd + 2) * 0.15

## Paint `c` into `dst` wherever `mask` is opaque, shifted by `off` (native blit, no per-pixel loop).
static func _mask_fill(dst: Image, mask: Image, c: Color, off: Vector2i) -> void:
	var solid := Px.img(mask.get_width(), mask.get_height())
	solid.fill(c)
	var lay := Px.img(dst.get_width(), dst.get_height())
	lay.blit_rect_mask(solid, mask, Rect2i(Vector2i.ZERO, mask.get_size()), off)
	dst.blend_rect(lay, Rect2i(Vector2i.ZERO, lay.get_size()), Vector2i.ZERO)

## 1 px outline (4- or 8-neighbour) with native blits; same look as Px.outline, ~50x faster.
static func _outline(im: Image, ink: Color, corners: bool = false) -> void:
	var offs: Array = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	if corners:
		offs += [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]
	var solid := Px.img(im.get_width(), im.get_height())
	solid.fill(ink)
	var out := Px.img(im.get_width(), im.get_height())
	var r := Rect2i(Vector2i.ZERO, im.get_size())
	for o: Vector2i in offs:
		out.blit_rect_mask(solid, im, r, o)
	out.blend_rect(im, r, Vector2i.ZERO)
	im.copy_from(out)

static func _is_warm(c: Color) -> bool:
	for k in [2, 3, 4]:
		var f: Color = P.FIRE[k]
		if absf(c.r - f.r) < 0.02 and absf(c.g - f.g) < 0.02 and absf(c.b - f.b) < 0.02:
			return true
	return false

# --- Far mountains --------------------------------------------------------------------------------

## Jagged far range: peaks with a lit left flank and a shaded right flank, snow on the tallest.
static func far_mountains() -> Image:
	var im := Px.img(WB, FAR_H)
	var r := Px.rng(SEED, 1)
	var peaks: Array = []        # [x, top y]
	var x := -40.0
	while x < WB + 60:
		peaks.append([x, r.randf_range(18.0, 92.0)])
		x += r.randf_range(70.0, 130.0)
	var top := PackedFloat32Array()
	top.resize(WB)
	var lit := PackedByteArray()
	lit.resize(WB)
	for px in WB:
		var best := 1e9
		var side := 0
		for pk in peaks:
			var dx: float = px - float(pk[0])
			var slope := 0.62 if dx < 0.0 else 0.78
			var y: float = float(pk[1]) + absf(dx) * slope
			if y < best:
				best = y
				side = 1 if dx < 0.0 else 0
		best += (_fbm1(px, 11) - 0.5) * 10.0
		top[px] = best
		lit[px] = side
	for px in WB:
		var t := int(top[px])
		var c_body: Color = P.MOUNTAIN[1]
		var c_face: Color = P.MOUNTAIN[2] if lit[px] == 1 else P.MOUNTAIN[1].lerp(P.MOUNTAIN[0], 0.5)
		var depth := 14 + int(_n1(px, 9.0, 21) * 18.0)
		_col_span(im, px, t, t + depth, c_face)
		_col_span(im, px, t + depth, FAR_H, c_body)
		if t < 46:   # snow caps on the tall peaks
			var sd := int((46 - t) * 0.45) + 2
			_col_span(im, px, t, t + sd, P.ICE[2] if lit[px] == 1 else P.ICE[0])
		Px.put(im, px, t - 1, P.INK)
	return im

## Nearer forested hills: a dark bumpy treeline of little pine teeth.
static func mid_hills() -> Image:
	var im := Px.img(WB, MID_H)
	var r := Px.rng(SEED, 2)
	var base := PackedFloat32Array()
	base.resize(WB)
	for px in WB:
		base[px] = 52.0 + (_fbm1(px * 1.3, 31) - 0.5) * 50.0
	# pine teeth
	var teeth := PackedFloat32Array()
	teeth.resize(WB)
	for px in WB:
		teeth[px] = base[px]
	var x := 0
	while x < WB:
		var w := r.randi_range(5, 9)
		var h := r.randf_range(6.0, 14.0)
		for k in range(-w, w + 1):
			var xx := x + k
			if xx >= 0 and xx < WB:
				var y := base[xx] - h * (1.0 - absf(k) / float(w + 1))
				teeth[xx] = minf(teeth[xx], y)
		x += r.randi_range(4, 9)
	for px in WB:
		var t := int(teeth[px])
		_col_span(im, px, t, t + 3, P.PINE[1])
		_col_span(im, px, t + 3, MID_H, P.PINE[0])
		Px.put(im, px, t - 1, P.INK)
	return im

# --- The ridge ---------------------------------------------------------------------------------------

## Plateau top for strip x (strip-local y), or a falling slope left of the cliff.
static func ridge_top(x: float) -> float:
	if x >= CLIFF_X:
		return PLATEAU_Y + (_n1(x, 23.0, 41) - 0.5) * 3.0
	var d := CLIFF_X - x
	# steep cliff for 34 px, then a long slope down to the valley floor
	if d < 34.0:
		return PLATEAU_Y + d * 2.1 + (_n1(x, 5.0, 42) - 0.5) * 4.0
	return minf(PLATEAU_Y + 71.0 + (d - 34.0) * 0.16 + (_n1(x, 31.0, 43) - 0.5) * 12.0, RIDGE_H - 8.0)

static func ridge() -> Image:
	var im := Px.img(WB, RIDGE_H)
	for px in WB:
		var t := int(ridge_top(px))
		var grass := 3 if px >= CLIFF_X or px < CLIFF_X - 36 else 1
		_col_span(im, px, t, t + grass, P.GRASS[2] if Px.rand01(px, 3, 5) > 0.35 else P.GRASS[1])
		if Px.rand01(px, 4, 5) > 0.75:
			Px.put(im, px, t + grass, P.GRASS[1])      # grass hanging over the lip
		# columnar rock: 15 px facets, lit on their left (light from the top-left), cracks between
		var wob := int(_n1(px, 17.0, 61) * 9.0)
		var fw := 9 + int(_n1(px, 60.0, 63) * 12.0)       # facet width drifts along the ridge
		var facet := (px + wob) / fw
		var fpos := (px + wob) % fw
		var tone_i := 3 if fpos < 2 else (2 if fpos < fw * 2 / 3 else 1)
		var y := t + grass
		var k := 0
		while y < RIDGE_H:
			var seam := y + 6 + int(Px.rand01(facet, k, 62) * 6.0)
			var deep := (1 if y > t + 26 else 0) + (1 if y > t + 64 else 0)
			var c: Color = P.STONE[maxi(tone_i - deep, 0)]
			if px < CLIFF_X and px >= CLIFF_X - 36 and tone_i < 3:
				c = P.STONE[tone_i + 1 - deep]        # the cliff faces the light
			_col_span(im, px, y, mini(seam, RIDGE_H), c)
			Px.put(im, px, seam, P.INK_SOFT if fpos > 1 else P.STONE[2])
			y = seam + 1
			k += 1
		if fpos == fw - 1 and Px.rand01(facet, 1, 64) > 0.35:
			_col_span(im, px, t + grass + 2, RIDGE_H, P.INK_SOFT)
		Px.put(im, px, t - 1, P.INK)
	# grass tufts on the slope and the plateau lip
	var r := Px.rng(SEED, 3)
	for i in 160:
		var gx := r.randi_range(2, WB - 3)
		var gy := int(ridge_top(gx))
		var hh := r.randi_range(2, 4)
		Px.rect(im, gx, gy - hh, 1, hh, P.GRASS[2])
		Px.put(im, gx - 1, gy - 1, P.GRASS[1])
		Px.put(im, gx, gy - hh - 1, P.INK)
	# boulders at the cliff foot
	for i in 7:
		var bx := CLIFF_X - 40 - r.randi_range(0, 130)
		var by := ridge_top(bx) + 2.0
		var rx := r.randf_range(4.0, 8.0)
		Px.shaded_ellipse(im, bx, by - rx * 0.4, rx, rx * 0.7, P.STONE, 1, 3)
	return im

# --- Town ----------------------------------------------------------------------------------------------

## Returns {back, front, emit, windows (Array[Vector2] strip px), chimneys (Array[Vector2]),
## lantern_pivot (Vector2), flag_pole (Vector2), gate_light (Vector2)} in town-strip coords
## (strip is WB x TOWN_H, bottom row = the plateau line).
static func town() -> Dictionary:
	var back := Px.img(WB, TOWN_H)
	var front := Px.img(WB, TOWN_H)
	var ground := TOWN_H - 1
	var chimneys: Array = []
	# Houses behind the wall (the wall hides their lower ~22 px).
	var houses := [[CLIFF_X + 60, 0, 0], [CLIFF_X + 128, 1, 7], [CLIFF_X + 205, 0, -4], [CLIFF_X + 268, 2, 3]]
	for h in houses:
		var im: Image
		if h[1] == 2:
			im = Buildings._storage(SEED + 9)
		else:
			im = Buildings._shelter(SEED + int(h[1]) * 13 + int(h[0]))
		Buildings._outline(im, P.INK)
		var ox := int(h[0]) - im.get_width() / 2
		var oy := ground - im.get_height() + int(h[2])
		Px.paste(back, im, ox, oy)
		if h[1] != 2:
			chimneys.append(_find_chimney(im) + Vector2(ox, oy))
	# Curtain wall with merlons along the plateau, drawn on a cropped layer (local coords) so the
	# per-pixel passes only touch the wall's own area; pasted at (ox, oy).
	var wall_top := ground - 26
	var ox := CLIFF_X + 24
	var oy := wall_top - 22
	var LW := WB - ox
	var gnd := ground - oy                 # local ground row
	var wt := wall_top - oy                # local wall top
	var x0 := 2                            # local wall start
	var wall := Px.img(LW, gnd + 2)
	Px.rect(wall, x0, wt, LW - x0, gnd - wt + 1, P.STONE[2])
	var mx := x0
	while mx < LW:
		Px.rect(wall, mx, wt - 6, 7, 6, P.STONE[2])
		mx += 12
	# stone courses
	var r := Px.rng(SEED, 4)
	var cy := wt + 1
	var row := 0
	while cy < gnd:
		var sx := x0 + (row % 2) * 4
		while sx < LW:
			var sw := r.randi_range(6, 10)
			var tone: Color = [P.STONE[1], P.STONE[2], P.STONE[2], P.STONE[3]][r.randi_range(0, 3)]
			Px.rect(wall, sx, cy, mini(sw - 1, LW - sx), mini(5, gnd - cy), tone)
			Px.rect(wall, sx, cy, mini(sw - 1, LW - sx), 1, tone.lightened(0.12))
			sx += sw
		cy += 6
		row += 1
	# mortar lines
	cy = wt + 6
	while cy < gnd:
		Px.rect(wall, x0, cy, LW - x0, 1, P.STONE[0])
		cy += 6
	Px.edge_light(wall, P.STONE[4], P.STONE[0])
	# Gatehouse: taller block with an arched timber gate, two lit windows and a lamp.
	var gx := CLIFF_X + 168
	var lgx := gx - ox
	var gate := Px.img(LW, gnd + 2)
	Px.rect(gate, lgx - 18, wt - 14, 36, gnd - wt + 15, P.STONE[2])
	for k in 4:
		Px.rect(gate, lgx - 18 + k * 10, wt - 20, 6, 6, P.STONE[2])
	Px.edge_light(gate, P.STONE[4], P.STONE[1])
	var arch := Px.img(LW, gnd + 2)
	Px.rect(arch, lgx - 8, gnd - 18, 16, 18, P.WOOD[2])
	Px.ellipse(arch, lgx, gnd - 18, 8, 6, P.WOOD[2])
	for k in 4:
		Px.rect(arch, lgx - 7 + k * 4, gnd - 22, 1, 22, P.WOOD[1])
	Px.rect(arch, lgx - 8, gnd - 12, 16, 1, P.METAL[1])
	Px.rect(arch, lgx - 8, gnd - 5, 16, 1, P.METAL[1])
	Px.edge_light(arch, P.WOOD[3], P.WOOD[0])
	Px.paste(gate, arch, 0, 0)
	for wx in [lgx - 13, lgx + 9]:
		Px.rect(gate, wx - 1, wt - 10, 6, 8, P.INK_SOFT)
		Px.rect(gate, wx, wt - 9, 4, 6, P.FIRE[2])
		Px.rect(gate, wx, wt - 9, 2, 3, P.FIRE[3])
		Px.put(gate, wx, wt - 9, P.FIRE[4])
		Px.rect(gate, wx - 1, wt - 2, 6, 1, P.STONE[3])
	_lamp(gate, lgx, gnd - 30)
	Px.paste(wall, gate, 0, 0)
	Buildings._outline(wall, P.INK)
	Px.paste(front, wall, ox, oy)
	# Watchtower at the cliff end of the wall.
	var tw := _tower()
	var tx := CLIFF_X - 4
	var ty: int = ground - tw["img"].get_height() + 2
	Px.paste(front, tw["img"], tx, ty)
	# Emissive layer: every warm window pixel of both layers.
	var emit := Px.img(WB, TOWN_H)
	var windows: Array = []
	# Scan raw RGBA bytes (much faster than get_pixel) for the visible warm window colours.
	var fd := front.get_data()
	var bd := back.get_data()
	var warm := {}
	for k in [2, 3, 4]:
		var f: Color = P.FIRE[k]
		warm[(f.r8 << 16) | (f.g8 << 8) | f.b8] = f
	var seen := {}
	for yy in TOWN_H:
		var rowi := yy * WB * 4
		for xx in range(CLIFF_X - 10, WB):
			var i := rowi + xx * 4
			var d := fd if fd[i + 3] > 127 else bd
			if d[i + 3] < 230:
				continue
			var key3 := (d[i] << 16) | (d[i + 1] << 8) | d[i + 2]
			if warm.has(key3):
				emit.set_pixel(xx, yy, warm[key3])
				var key := Vector2(xx / 7 * 7 + 3, yy / 7 * 7 + 3)
				if not seen.has(key):
					seen[key] = true
					windows.append(key)
	var vis := windows
	return {"back": back, "front": front, "emit": emit, "windows": vis, "chimneys": chimneys,
		"lantern_pivot": Vector2(tx, ty) + tw["arm"], "flag_pole": Vector2(tx, ty) + tw["pole"],
		"gate_light": Vector2(gx, ground - 27)}

static func _find_chimney(im: Image) -> Vector2:
	# topmost opaque pixel in the right half that is not roof red: the chimney cap.
	for y in im.get_height():
		for x in range(im.get_width() / 2, im.get_width()):
			var c := im.get_pixel(x, y)
			if c.a > 0.5 and c != P.INK and c.b > c.r * 0.8:
				return Vector2(x + 2, y)
	return Vector2(im.get_width() * 0.7, 6)

static func _lamp(im: Image, x: int, y: int) -> void:
	Px.rect(im, x - 1, y - 3, 3, 1, P.METAL[1])
	Px.rect(im, x - 2, y - 2, 5, 6, P.METAL[0])
	Px.rect(im, x - 1, y - 1, 3, 4, P.FIRE[3])
	Px.put(im, x - 1, y - 1, P.FIRE[4])

## The watchtower: stone base, timber lookout with a railing, shingled spire, a flag pole, and an
## arm on the cliff side that the lantern hangs from (the lantern itself swings, see lantern()).
static func _tower() -> Dictionary:
	var w := 56
	var h := 150
	var im := Px.img(w, h)
	var cx := 33
	# stone shaft, slightly tapered
	var shaft := Px.img(w, h)
	for y in range(70, h):
		var half := 11 + int((y - 70) * 0.05)
		Px.rect(shaft, cx - half, y, half * 2, 1, P.STONE[2])
	var r := Px.rng(SEED, 5)
	var y0 := 71
	var row := 0
	while y0 < h - 1:
		var x0 := cx - 14 + (row % 2) * 3
		while x0 < cx + 14:
			var sw := r.randi_range(5, 8)
			var tone: Color = [P.STONE[1], P.STONE[2], P.STONE[3]][r.randi_range(0, 2)]
			for yy in range(y0, mini(y0 + 4, h)):
				for xx in range(x0, x0 + sw - 1):
					if Px.get_a(shaft, xx, yy) > 0.5:
						shaft.set_pixel(xx, yy, tone)
			x0 += sw
		y0 += 5
		row += 1
	Px.edge_light(shaft, P.STONE[4], P.STONE[0])
	# arrow-slit window with a warm light, and a door
	Px.rect(shaft, cx - 2, 92, 4, 9, P.INK_SOFT)
	Px.rect(shaft, cx - 1, 93, 2, 7, P.FIRE[3])
	Px.put(shaft, cx - 1, 93, P.FIRE[4])
	Px.rect(shaft, cx - 2, 116, 4, 9, P.INK_SOFT)
	Px.rect(shaft, cx - 1, 117, 2, 7, P.FIRE[2])
	Buildings._outline(shaft, P.INK)
	Px.paste(im, shaft, 0, 0)
	# timber lookout: floor beam, posts, railing, warm interior
	var look := Px.img(w, h)
	Px.rect(look, cx - 17, 66, 34, 5, P.WOOD[2])
	Px.rect(look, cx - 17, 66, 34, 1, P.WOOD[3])
	Px.rect(look, cx - 14, 44, 28, 22, P.WOOD[0])
	Px.rect(look, cx - 12, 47, 24, 12, P.FIRE[2])
	Px.rect(look, cx - 12, 47, 12, 6, P.FIRE[3])
	Px.put(look, cx - 11, 48, P.FIRE[4]); Px.put(look, cx - 10, 48, P.FIRE[4])
	for k in [-15, -5, 4, 13]:
		Px.rect(look, cx + k, 42, 3, 25, P.WOOD[2])
		Px.rect(look, cx + k, 42, 1, 25, P.WOOD[3])
	Px.rect(look, cx - 16, 58, 32, 3, P.PLANK[2])
	Px.rect(look, cx - 16, 58, 32, 1, P.PLANK[3])
	# the lantern arm sticks out to the left
	Px.rect(look, 0, 50, cx - 14, 3, P.WOOD[2])
	Px.rect(look, 0, 50, cx - 14, 1, P.WOOD[3])
	Px.line(look, 4, 53, cx - 15, 60, P.WOOD[1], 2)
	Buildings._outline(look, P.INK)
	Px.paste(im, look, 0, 0)
	# shingled spire
	var roof := Px.img(w, h)
	var pts := PackedVector2Array([Vector2(cx, 10), Vector2(cx + 21, 43), Vector2(cx - 21, 43)])
	Buildings._shingles(roof, pts, P.ROOF, 2, 4, 5, SEED)
	Px.rect(roof, cx - 21, 41, 42, 2, P.ROOF[1])
	Buildings._outline(roof, P.INK)
	Px.paste(im, roof, 0, 0)
	# flag pole
	Px.rect(im, cx, 1, 1, 10, P.WOOD[1])
	Px.put(im, cx, 0, P.BRASS[3])
	return {"img": im, "arm": Vector2(3, 53), "pole": Vector2(cx + 1, 1)}

## Hanging lantern (pivot at the top centre, 9 x 13): brass cage, glowing glass, a ring on top.
static func lantern() -> Image:
	var im := Px.img(11, 15)
	Px.rect(im, 4, 1, 3, 2, P.BRASS[2])           # ring
	Px.rect(im, 3, 3, 5, 2, P.BRASS[1])           # cap
	Px.rect(im, 2, 5, 7, 7, P.BRASS[1])           # cage
	Px.rect(im, 3, 5, 5, 6, P.FIRE[3])
	Px.rect(im, 3, 5, 2, 3, P.FIRE[4])
	Px.rect(im, 5, 5, 1, 6, P.BRASS[2])           # bar
	Px.rect(im, 3, 12, 5, 1, P.BRASS[1])
	Px.outline(im, P.INK)
	return im

# --- Trees ----------------------------------------------------------------------------------------------

## A pine from the game's own recipe (img + origin = foot point).
static func pine(variant: int) -> Dictionary:
	var r := Px.rng(SEED + 7001, variant)
	return Plants._pine(r, variant % 2, SEED * 31 + variant)

static func broadleaf(variant: int) -> Dictionary:
	var r := Px.rng(SEED + 7101, variant)
	return Plants._broadleaf(r, variant % 2, SEED * 37 + variant)

# --- Lightning ------------------------------------------------------------------------------------------

## A forked bolt from (cx, 0) down `len` px: white core, ice-blue glow, two side branches.
## Returned image is 120 wide; the strike point is at (60 + end_dx, len).
static func bolt(sd: int, length: int) -> Image:
	var w := 120
	var im := Px.img(w, length + 4)
	var r := Px.rng(SEED + 900, sd)
	var core := Px.img(w, length + 4)
	var pts := _bolt_path(r, Vector2(60, 0), length, 9.0)
	for i in pts.size() - 1:
		Px.line(core, int(pts[i].x), int(pts[i].y), int(pts[i + 1].x), int(pts[i + 1].y), P.WHITE, 3 if i < pts.size() / 3 else (2 if i < pts.size() * 2 / 3 else 1))
	for b in 3:
		var k := r.randi_range(2, pts.size() - 4)
		var sub := _bolt_path(r, pts[k], int(length * r.randf_range(0.18, 0.35)), 6.0, r.randf_range(-1.0, 1.0) * 0.9)
		for i in sub.size() - 1:
			Px.line(core, int(sub[i].x), int(sub[i].y), int(sub[i + 1].x), int(sub[i + 1].y), P.ICE[3])
	# Dark rim (keeps the bolt readable when the flash bleaches the sky), then a soft ice glow.
	var glow := core.duplicate() as Image
	_outline(glow, P.INK, false)
	_outline(glow, Color(P.ICE[1], 0.55), true)
	_outline(glow, Color(P.ICE[0], 0.25), false)
	Px.paste(im, glow, 0, 0)
	return im

static func _bolt_path(r: RandomNumberGenerator, start: Vector2, length: int, jag: float, drift: float = 0.0) -> Array:
	var pts: Array = [start]
	var p := start
	var steps := maxi(4, length / 9)
	for i in steps:
		p = p + Vector2(r.randf_range(-jag, jag) + drift * 6.0, float(length) / steps)
		pts.append(Vector2(clampf(p.x, 2, 117), p.y))
	return pts

# --- Logo -------------------------------------------------------------------------------------------------

## The weathered title: heavy cast-bronze letters on a deep extruded slab, chipped edges, cracks,
## verdigris weeping down the faces, a wet highlight on the top edges, 2 px ink outline and a plum
## drop shadow. Returns {base, lit} (lit = the white-blue lightning highlight layer, same size).
static func logo() -> Dictionary:
	var big := _logo_word("COLONY", 6, 77)
	var small := _logo_word("PROJECT", 3, 78)
	var gap := 2
	var w := maxi(big["base"].get_width(), small["base"].get_width() + 40)
	var h: int = small["base"].get_height() + big["base"].get_height() + gap - 6
	var base := Px.img(w, h)
	var lit := Px.img(w, h)
	var sx: int = (w - small["base"].get_width()) / 2
	# iron bars either side of the kicker
	var bar_y: int = small["base"].get_height() / 2 - 2
	for side in [0, 1]:
		var bw: int = mini(sx - 8, 30)
		var bx: int = sx - bw - 2 if side == 0 else sx + small["base"].get_width() + 2
		if bw > 4:
			var bar := Px.img(w, h)
			Px.rect(bar, bx, bar_y, bw, 4, P.BRASS[1])
			Px.rect(bar, bx, bar_y, bw, 1, P.BRASS[3])
			Px.rect(bar, bx + (bw - 5 if side == 0 else 1), bar_y - 1, 4, 6, P.BRASS[2])
			_outline(bar, P.INK, true)
			Px.paste(base, bar, 0, 0)
	Px.paste(base, small["base"], sx, 0)
	Px.paste(lit, small["lit"], sx, 0)
	var by: int = small["base"].get_height() + gap - 6
	var bx2: int = (w - big["base"].get_width()) / 2
	Px.paste(base, big["base"], bx2, by)
	Px.paste(lit, big["lit"], bx2, by)
	return {"base": base, "lit": lit}

static func _logo_word(text: String, k: int, sd: int) -> Dictionary:
	var src := UiArt.text_image(text, k)
	var w := src.get_width()
	var h := src.get_height()
	var cap_h := PixelFont.ASCENT * k
	var depth := maxi(2, k - 1)          # extrusion depth
	var pad := 4
	var W := w + pad * 2
	var H := h + depth + pad * 2 + 3
	var face := Px.img(W, H)
	var bands: Array = [P.BRASS[4], P.BRASS[3], P.BRASS[3], P.BRASS[2], P.BRASS[2], P.FIRE[1].lerp(P.BRASS[1], 0.5)]
	for y in h:
		for x in w:
			if src.get_pixel(x, y).a < 0.5:
				continue
			# chip the outer corners of strokes (weathering) without breaking legibility
			var edge := src.get_pixel(maxi(x - 1, 0), y).a < 0.5 or Px.get_a(src, x + 1, y) < 0.5 \
				or src.get_pixel(x, maxi(y - 1, 0)).a < 0.5 or Px.get_a(src, x, y + 1) < 0.5
			if edge and Px.rand01(x / 2, y / 2, sd) > 0.86:
				continue
			var t := clampi(y * bands.size() / maxi(cap_h, 1), 0, bands.size() - 1)
			var c: Color = bands[t]
			# verdigris weeping from below the middle, streaked downwards
			var weep := Px.noise(x * 1.0, y * 0.25, sd, 5.0)
			if y > cap_h * 0.45 and weep > 0.62:
				c = P.CLOTH_TEAL[2] if weep > 0.72 else P.CLOTH_TEAL[3].lerp(c, 0.45)
			# pitting
			if Px.rand01(x, y, sd + 3) > 0.965:
				c = P.BRASS[1]
			face.set_pixel(x + pad, y + pad, c)
	# cracks: short random walks inside the strokes
	var r := Px.rng(SEED + sd, 1)
	for i in maxi(3, w / 22):
		var cx := r.randi_range(0, w - 1)
		var cy := r.randi_range(0, h - 1)
		for s in r.randi_range(k + 2, k * 3):
			if Px.get_a(face, cx + pad, cy + pad) > 0.5:
				face.set_pixel(cx + pad, cy + pad, P.INK_SOFT)
			cx += r.randi_range(-1, 1)
			cy += 1
	# lit top edges (warm), dark carved underside
	Px.edge_light(face, P.BRASS[4], CLEAR)
	var under := face.duplicate() as Image
	for y in H:
		for x in W:
			if under.get_pixel(x, y).a > 0.5 and Px.get_a(under, x, y + 1) < 0.5:
				face.set_pixel(x, y, P.FIRE[0])
	# wet glint: a few WHITE pixels on lit top edges
	for y in H:
		for x in W:
			if face.get_pixel(x, y).a > 0.5 and Px.get_a(face, x, y - 1) < 0.5 and Px.rand01(x, y, sd + 9) > 0.9:
				face.set_pixel(x, y, P.WHITE)
	# extrusion slab (dark bronze), then the face on top
	var body := Px.img(W, H)
	for d in range(depth, 0, -1):
		_mask_fill(body, face, P.BRASS[0] if d > depth / 2 else P.WOOD[1], Vector2i(0, d))
	Px.paste(body, face, 0, 0)
	# verdigris drips running down the slab under some strokes
	for x in W:
		if Px.rand01(x, 0, sd + 5) > 0.93:
			for y in range(H - 2, 0, -1):
				if body.get_pixel(x, y).a > 0.5:
					var dl := r.randi_range(1, 3)
					for dy in dl:
						Px.put(body, x, y + 1 + dy, P.CLOTH_TEAL[2])
					break
	_outline(body, P.INK, true)
	_outline(body, P.INK, true)
	var out := Px.img(W, H + 3)
	_mask_fill(out, body, Color(P.INK, 0.6), Vector2i(0, 3))
	Px.paste(out, body, 0, 0)
	# lightning highlight layer: top-lit face pixels go white-blue
	var lit := Px.img(W, H + 3)
	for y in H:
		for x in W:
			var c := face.get_pixel(x, y)
			if c.a > 0.5:
				var top := Px.get_a(face, x, y - 1) < 0.5 or Px.get_a(face, x, y - 2) < 0.5
				lit.set_pixel(x, y, Color(P.ICE[3], 0.95) if top else Color(P.ICE[2], 0.45))
	return {"base": out, "lit": lit}

# --- UI pieces --------------------------------------------------------------------------------------------

## The dark slate panel behind the buttons: ink rim, a bevelled slate frame, a darker slate well,
## brass rivets in the corners. 9-slice margins 8.
static func slate_panel() -> Dictionary:
	var w := 32
	var h := 32
	var slate_hi := P.STONE[1]
	var slate := P.STONE[0]
	var deep := P.STONE[0].lerp(P.INK, 0.45)
	var im := UiArt.plate(w, h, UiArt.CUT3, [
		{"t": 1, "c": P.INK},
		{"t": 1, "c": slate, "hi": slate_hi.lightened(0.1), "lo": deep},
		{"t": 3, "c": slate, "hi": slate_hi, "lo": slate.darkened(0.1)},
		{"t": 1, "c": P.INK_SOFT, "hi": deep, "lo": slate_hi},
		UiArt.fill(deep)])
	UiArt.four_corners(im, UiArt.rivet(), 3, 3)
	return {"im": im, "m": [8, 8, 8, 8], "c": [10, 9, 10, 9]}

## Radial glow (white, alpha falls off in 4 hard steps: a pixel-art halo); tint it with modulate.
static func glow(radius: int) -> Image:
	var s := radius * 2
	var im := Px.img(s, s)
	for y in s:
		for x in s:
			var d := Vector2(x + 0.5 - radius, y + 0.5 - radius).length() / radius
			if d < 1.0:
				var a := 1.0 - d
				a = floor(a * 5.0) / 5.0
				a = a * a + (Px.bayer(x, y) * 0.12 if fmod((1.0 - d) * 5.0, 1.0) > 0.7 else 0.0)
				im.set_pixel(x, y, Color(1, 1, 1, clampf(a, 0.0, 1.0)))
	return im
