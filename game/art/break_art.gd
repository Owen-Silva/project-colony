extends RefCounted
## Break FX art (lane breakfx, DESIGN "Breaking feels real"): the bits things break into, drawn once into
## the atlas in the house style (INK outline, top-left light, cel-shaded palette ramps). game/break_fx.gd
## animates them from pools. Kept tiny: the whole recipe must cost a few ms of the 2 s art budget.
## Names (origin):
##   break/chip_wood/0..2, break/chip_stone/0..2, break/chip_coal/0..1, break/chip_iron/0..1   (centre)
##   break/leaf/0..3, break/needle/0..3: tumble frames (centre)
##   break/berry/0..1, break/stalk/0..1, break/splinter/0..1, break/straw/0, break/twig/0         (centre)
##   break/dust/0..5: a puff that swells, rises and breaks up (20x16, bottom centre); big clouds = many puffs
##   break/chunk/0..3 (rock), break/chunk_coal/0, break/chunk_iron/0                            (bottom centre)
##   break/log (one log, lying), break/logs (pile of 3), break/rubble/wood, break/rubble/stone    (bottom centre)
##   break/crack/1..3: crack stages on a bare rock tile (32x32 overlay, origin = tile centre)
##   break/boulder/<n>/1..3: boulder/<n> with its cracks baked in (same size and origin as boulder/<n>)
##   break/notch/<n>/1..3: the axe notch in tree/<n>'s trunk, cut from the right; same origin as the tree,
##       so draw it at the tree's foot with the tree's flip.
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const DUST := [Color("#5e4a5e"), Color("#9c8a86"), Color("#cdbca2"), Color("#efe2c4")]
const COAL := [Color("#1d1728"), Color("#3a2c44"), Color("#463e55"), Color("#8e8191"), Color("#fff8ea")]
const RUST := [Color("#4a1f33"), Color("#66393a"), Color("#935a45"), Color("#c4643a"), Color("#e89a45")]
const STAGES := 3                  # crack / notch stages 1..3 (0 = untouched)
const TREES := 6                   # tree/0..5 (plants.gd)
const BOULDERS := 3                # boulder/0..2 (plants.gd)

static func build(s, seed: int) -> void:
	_bits(s)
	_dust(s)
	_chunks(s, seed)
	_logs(s)
	_rubble(s, seed)
	_cracks(s, seed)
	_notches(s)

## Px.outline without its per-pixel function calls (this recipe makes ~60 small images; budget matters).
static func _ink(im: Image, c: Color = P.INK) -> void:
	var w := im.get_width()
	var h := im.get_height()
	var d := im.get_data()             # RGBA8: alpha at 4 * i + 3
	for y in h:
		for x in w:
			var i := y * w + x
			if d[i * 4 + 3] > 127:
				continue
			if (x > 0 and d[i * 4 - 1] > 127) or (x < w - 1 and d[i * 4 + 7] > 127) 					or (y > 0 and d[(i - w) * 4 + 3] > 127) or (y < h - 1 and d[(i + w) * 4 + 3] > 127):
				im.set_pixel(x, y, c)

## Tiny sprite from a pattern: one string per row, "." = empty, "0".."4" = ramp tones; 1 px margin + outline.
static func _pat(rows: Array, ramp: Array, ink: Color = P.INK) -> Image:
	var w := 0
	for r: String in rows:
		w = maxi(w, r.length())
	var im := Px.img(w + 2, rows.size() + 2)
	for y in rows.size():
		var r: String = rows[y]
		for x in r.length():
			if r[x] != ".":
				im.set_pixel(x + 1, y + 1, ramp[mini(r.unicode_at(x) - 48, ramp.size() - 1)])
	_ink(im, ink)
	return im

static func _add_c(s, name: String, im: Image) -> void:
	s.add(name, im, Vector2i(im.get_width() / 2, im.get_height() / 2))

static func _bits(s) -> void:
	var chips := {
		"chip_wood": [[["43"], P.WOOD], [["44", "32"], P.WOOD], [["432", "21."], P.BARK]],
		"chip_stone": [[["43", "21"], P.STONE], [["432", "21."], P.STONE], [["3", "1"], P.STONE]],
		"chip_coal": [[["42", "21"], COAL], [["431"], COAL]],
		"chip_iron": [[["43", "21"], RUST], [["4", "2"], RUST]],
		"berry": [[["32", "21"], P.BERRY], [["3"], P.BERRY]],
		"stalk": [[["43..", "32..", "..2.", "...1"], P.WHEAT], [["3", "2", "2", "1"], P.WHEAT]],
		"splinter": [[["3332", "211."], P.PLANK], [["32.", ".21"], P.PLANK]],
		"straw": [[["4..", ".3.", "..2"], P.THATCH]],
		"twig": [[["32..", "..21"], P.BARK]],
	}
	for k: String in chips:
		var list: Array = chips[k]
		for i in list.size():
			_add_c(s, "break/%s/%d" % [k, i], _pat(list[i][0], list[i][1]))
	# tumbling leaf / pine needle tuft: 4 frames (flat, edge-on, flipped, edge-on)
	var leaf := [[".43", "32."], ["4", "3", "2"], ["43.", ".32"], ["432"]]
	var needle := [["43"], ["4", "2"], ["34"], ["3", "3"]]
	var soft := Color(P.INK, 0.85)
	for f in 4:
		_add_c(s, "break/leaf/%d" % f, _pat(leaf[f], P.LEAF, soft))
		_add_c(s, "break/needle/%d" % f, _pat(needle[f], P.PINE, soft))

## Dust puff: three cel-shaded blobs that swell fast, drift up and break up (Bayer dither) in 6 frames.
static func _dust(s) -> void:
	const W := 20
	const H := 16
	const R0 := 6.0
	var blobs := [[-0.55, -0.2, 0.72], [0.5, -0.3, 0.68], [0.0, -0.62, 0.8]]
	var l := Px.LIGHT.normalized()
	var top := PackedFloat32Array()      # surface height per pixel: the highest blob wins (-1 = empty)
	top.resize(W * H)
	for f in 6:
		var t := f / 5.0
		var g := 0.5 + 0.5 * sqrt(t)
		var im := Px.img(W, H)
		var cx := W * 0.5
		var cy := H - 1.5 - R0 * 0.5 - t * 2.0
		var cut := (t - 0.45) * 1.9
		top.fill(-1.0)
		for bl in blobs:
			var r: float = R0 * g * bl[2]
			var bx: float = cx + bl[0] * R0 * g
			var by: float = cy + bl[1] * R0 * g
			for y in range(maxi(1, int(by - r)), mini(H - 1, int(by + r) + 1)):
				var dy := (y + 0.5 - by) / r
				for x in range(maxi(1, int(bx - r)), mini(W - 1, int(bx + r) + 1)):
					var dx := (x + 0.5 - bx) / r
					var d2 := dx * dx + dy * dy
					if d2 >= 1.0:
						continue
					var z := sqrt(1.0 - d2)
					if z * r <= top[y * W + x]:
						continue
					top[y * W + x] = z * r
					if cut > 0.0 and Px.bayer(x, y) < cut:
						im.set_pixel(x, y, Color(0, 0, 0, 0))
						continue
					var lit := dx * l.x + dy * l.y + z * l.z
					im.set_pixel(x, y, DUST[3] if lit > 0.62 else (DUST[2] if lit > 0.2 else DUST[1]))
		# soft rim (the house INK outline, in the dust's own dark tone, fading as it thins out)
		var rim := Color(DUST[0], 0.8 - 0.45 * t)
		for y in range(1, H - 1):
			for x in range(1, W - 1):
				var i := y * W + x
				if top[i] >= 0.0 or (cut > 0.0 and Px.bayer(x, y) < cut):
					continue
				if top[i - 1] >= 0.0 or top[i + 1] >= 0.0 or top[i - W] >= 0.0 or top[i + W] >= 0.0:
					im.set_pixel(x, y, rim)
		s.add("break/dust/%d" % f, im, Vector2i(W / 2, H - 1))

## A jagged cel-shaded lump: polygon around (cx, cy), lit facet top-left, ink outline.
static func _lump(r: RandomNumberGenerator, w: int, h: int, ramp: Array, glint: Color) -> Image:
	var im := Px.img(w, h)
	var c := Vector2(w * 0.5, h * 0.55)
	var pts := PackedVector2Array()
	var n := 5 + r.randi() % 2
	for i in n:
		var a := TAU * i / n + r.randf_range(-0.3, 0.3)
		pts.append(c + Vector2(cos(a) * (w * 0.5 - 1.2), sin(a) * (h * 0.5 - 1.2)) * r.randf_range(0.75, 1.0))
	Px.poly(im, pts, ramp[2])
	for y in h:
		for x in w:
			if im.get_pixel(x, y).a > 0.5 and (x - c.x) + (y - c.y) * 1.3 < -1.0:
				im.set_pixel(x, y, ramp[3])
	Px.edge_light(im, ramp[4] if ramp.size() > 4 else ramp[3], ramp[1])
	if glint.a > 0.0:
		Px.tint(im, int(c.x) - 1, int(c.y) - 1, glint)
	_ink(im, P.INK)
	return im

static func _chunks(s, seed: int) -> void:
	var r := Px.rng(seed + 8101)
	var sz := [Vector2i(10, 8), Vector2i(8, 7), Vector2i(11, 9), Vector2i(7, 6)]
	for i in 4:
		var im := _lump(r, sz[i].x, sz[i].y, P.STONE, Color(0, 0, 0, 0))
		s.add("break/chunk/%d" % i, im, Vector2i(im.get_width() / 2, im.get_height() - 1))
	var co := _lump(r, 9, 7, COAL, COAL[4])
	s.add("break/chunk_coal/0", co, Vector2i(4, 6))
	var ir := _lump(r, 9, 7, RUST, P.METAL[3])
	s.add("break/chunk_iron/0", ir, Vector2i(4, 6))

## One log lying left-right: bark body lit on top, pale end grain with a ring on the right.
static func _log_img(n: int) -> Image:
	var im := Px.img(n + 4, 8)
	Px.rect(im, 1, 1, n, 6, P.BARK[2])
	Px.rect(im, 1, 1, n, 1, P.BARK[3])
	Px.rect(im, 1, 5, n, 2, P.BARK[1])
	for x in range(3, n, 5):
		Px.put(im, x, 3, P.INK_SOFT)
		Px.put(im, x + 2, 4, P.BARK[1])
	Px.ellipse(im, n + 1.0, 4.0, 2.0, 3.0, P.WOOD[3])
	Px.put(im, n + 1, 3, P.WOOD[4])
	Px.put(im, n + 1, 4, P.WOOD[2])
	Px.put(im, n, 2, P.WOOD[4])
	_ink(im, P.INK)
	return im

static func _logs(s) -> void:
	var one := _log_img(14)
	s.add("break/log", one, Vector2i(one.get_width() / 2, one.get_height() - 1))
	var pile := Px.img(24, 16)
	var a := _log_img(16)
	var b := _log_img(15)
	Px.paste(pile, a, 4, 0)
	Px.paste(pile, b, 0, 4)
	Px.paste(pile, _log_img(16), 3, 8)
	s.add("break/logs", pile, Vector2i(12, 15))

## Low rubble mound with planks (wood) or stones on top.
static func _rubble(s, seed: int) -> void:
	for kind in ["wood", "stone"]:
		var r := Px.rng(seed + 8201, 0 if kind == "wood" else 1)
		var im := Px.img(32, 15)
		Px.ellipse(im, 16.0, 10.5, 14.0, 4.0, P.DIRT[1])
		Px.ellipse(im, 15.0, 9.5, 12.0, 3.0, P.DIRT[2])
		Px.ellipse(im, 13.0, 8.5, 7.0, 2.0, P.DIRT[3])
		for i in 6:
			var x := 5 + r.randi() % 21
			var y := 5 + r.randi() % 6
			if kind == "wood":
				var dx := (r.randi() % 9) - 4
				Px.line(im, x, y, x + 6, y + dx / 2, P.PLANK[1], 2)
				Px.line(im, x, y, x + 6, y + dx / 2, P.PLANK[2 + i % 2], 1)
			else:
				Px.rect(im, x, y, 3, 2, P.STONE[2])
				Px.put(im, x, y, P.STONE[4])
				Px.put(im, x + 2, y + 1, P.STONE[1])
		_ink(im, P.INK)
		s.add("break/rubble/" + kind, im, Vector2i(16, 14))

## Crack pixels for stages 1..3: a jagged line both ways from p0 plus side branches; stage k = lists 0..k-1.
static func _crack(r: RandomNumberGenerator, p0: Vector2, reach: int) -> Array:
	var st := [[], [], []]
	for side in 2:
		var p := p0
		var ang := (-2.3 if side == 0 else 0.6) + r.randf_range(-0.35, 0.35)
		for i in reach:
			ang += r.randf_range(-0.6, 0.6)
			p += Vector2(cos(ang), sin(ang))
			var k := 0 if i < reach * 0.4 else (1 if i < reach * 0.75 else 2)
			st[k].append(Vector2i(p.round()))
			if i == int(reach * 0.45):
				var q := p
				var b := ang + (1.2 if side == 0 else -1.2)
				for j in reach / 2:
					b += r.randf_range(-0.5, 0.5)
					q += Vector2(cos(b), sin(b))
					st[mini(2, 1 + j / 3)].append(Vector2i(q.round()))
	return st

static func _draw_crack(im: Image, pix: Array, upto: int, masked: bool, ink: Color, hi: Color) -> void:
	var seen := {}
	for k in upto:
		for q: Vector2i in pix[k]:
			seen[q] = true
	for q: Vector2i in seen:
		var lip := q + Vector2i(1, 1)
		if not seen.has(lip):
			if masked:
				Px.tint(im, lip.x, lip.y, hi)
			else:
				Px.put(im, lip.x, lip.y, hi)
	for q: Vector2i in seen:
		if masked:
			Px.tint(im, q.x, q.y, ink)
		else:
			Px.put(im, q.x, q.y, ink)

static func _cracks(s, seed: int) -> void:
	var r := Px.rng(seed + 8301)
	var pix := _crack(r, Vector2(15.5, 15.5), 11)
	for k in range(1, STAGES + 1):
		var im := Px.img(32, 32)
		_draw_crack(im, pix, k, false, Color(P.INK, 0.9), Color(P.WHITE, 0.4))
		s.add("break/crack/%d" % k, im, Vector2i(16, 16))
	for n in BOULDERS:
		var nm := "boulder/%d" % n
		if not s.images.has(nm):
			continue
		var base: Image = s.images[nm]
		var o: Vector2i = s.origins[nm]
		var bp := _crack(r, Vector2(o.x - 1, base.get_height() * 0.45), int(base.get_width() * 0.4))
		for k in range(1, STAGES + 1):
			var im := base.duplicate() as Image
			_draw_crack(im, bp, k, true, P.INK, P.STONE[4])
			s.add("break/boulder/%d/%d" % [n, k], im, o)

## Axe notch: a wedge into the trunk from the right edge, pale cut faces (lit top, shaded bottom), drawn only
## inside the trunk's silhouette so it lines up with tree/<n> at its own foot.
static func _notches(s) -> void:
	for n in TREES:
		var nm := "tree/%d" % n
		if not s.images.has(nm):
			continue
		var tree: Image = s.images[nm]
		var o: Vector2i = s.origins[nm]
		var yb := o.y - 4
		var x0 := o.x
		var x1 := o.x
		while x0 > 0 and tree.get_pixel(x0 - 1, yb).a > 0.5:
			x0 -= 1
		while x1 < tree.get_width() - 1 and tree.get_pixel(x1 + 1, yb).a > 0.5:
			x1 += 1
		var w := x1 - x0 + 1
		for k in range(1, STAGES + 1):
			var im := Px.img(w, 7)
			var depth := clampi(int(round(w * (0.2 + 0.17 * k))), 2, w - 2)
			var half := 0.9 + 0.6 * k
			for i in depth:
				var hh := half * (1.0 - float(i) / depth)
				var cx := w - 1 - i
				for y in 7:
					var dy := y - 3.0
					var tx := x0 + cx
					var ty := yb - 3 + y
					if ty < 0 or ty >= tree.get_height() or tree.get_pixel(tx, ty).a < 0.5:
						continue
					if absf(dy) <= hh:
						im.set_pixel(cx, y, P.WOOD[4] if dy < 0.0 else (P.WOOD[3] if dy < 0.5 else P.WOOD[2]))
					elif absf(dy) <= hh + 1.0:
						im.set_pixel(cx, y, P.INK)
			s.add("break/notch/%d/%d" % [n, k], im, Vector2i(o.x - x0, o.y - (yb - 3)))
