extends RefCounted
## Film-only (Shot B): one ground decal under the wreck, drawn on the terrain and under the trees, the decor and
## everything y-sorted (shot_b.gd puts it right after the chunks). Three things the wreck leaves on the ground:
##  - the skid furrow it cut coming in, long ago: from off frame left straight into the stern, the far bank a dark
##    earth wall under a grass lip, the floor grown over (shaded, a few bare patches), a spoil ridge on the near side,
##    clods and the odd shard of hull along both lips (the village grew up beside it);
##  - the worn footpath from the village along the lamp posts to the hatch's dug-out step;
##  - the wreck's moon shadow: the moon is up at the top left, so it falls down and to the right.
## Local coords are the wreck's (x right, y down, 0 = the hull's foot line). `ok(x, y)` says whether a local pixel is
## open grass ground (the decal never paints water, rock or forest floor).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const L0 := -600          # the decal's local left / top (the furrow runs on off frame to the left)
const T0 := -60
const W := 1000
const H := 180
const SEED := 6151
const F_END := 64         # the furrow runs on under the stern (the engines and the earth bank hide its end)
const P_END := 214        # the path runs under the bank at the hatch's step

static func decal(ok: Callable) -> Image:
	var im := Image.create(W, H, false, Image.FORMAT_RGBA8)
	_furrow(im, ok)
	_path(im, ok)
	_shadow(im, ok)
	return im

static func _put(im: Image, ok: Callable, x: int, y: int, c: Color) -> void:
	var ix := x - L0
	var iy := y - T0
	if ix < 0 or iy < 0 or ix >= W or iy >= H or c.a <= 0.0:
		return
	if not bool(ok.call(x, y)):
		return
	if c.a >= 0.999:
		im.set_pixel(ix, iy, c)
	else:
		im.set_pixel(ix, iy, im.get_pixel(ix, iy).blend(c))

static func _shade(a: float) -> Color:
	return Color(P.SHADOW.r, P.SHADOW.g, P.SHADOW.b, a)

## The skid furrow, column by column: grass lip, far earth wall, grown-over floor, near spoil ridge.
static func _furrow(im: Image, ok: Callable) -> void:
	var g: Array = P.GRASS
	var d: Array = P.DIRT
	for x in range(L0, F_END + 1):
		var k := clampf(float(F_END - x) / 560.0, 0.0, 1.0)        # 0 at the stern, 1 far off to the left
		var c := -15.0 + 5.0 * (Px.noise(x, 0.0, SEED, 80.0) - 0.5)
		var hw := lerpf(17.0, 12.0, k) + 2.0 * (Px.noise(x, 3.0, SEED + 1, 26.0) - 0.5)
		var top := roundi(c - hw + 5.0 * (Px.noise(x, 5.0, SEED + 2, 4.0) - 0.5))      # churned, slumped edges
		var bot := roundi(c + hw + 4.0 * (Px.noise(x, 9.0, SEED + 3, 5.0) - 0.5))
		var wall := maxi(roundi(lerpf(7.0, 4.0, k) + 2.0 * (Px.noise(x, 7.0, SEED + 4, 9.0) - 0.5)), 3)
		var f0 := top + wall
		var f1 := bot - 2
		# the far bank's grass lip catches the moon
		_put(im, ok, x, top - 1, g[3] if Px.bayer(x, top - 1) < 0.7 else g[2])
		# the far bank: an earth wall facing us, in its own shade (roots and grass hang over its top)
		for y in range(top, f0):
			var v := float(y - top) / float(wall)
			var col: Color = d[1] if Px.bayer(x, y) > v * 1.1 else d[0]
			if y - top < 2 and Px.noise(x, y, SEED + 5, 2.0) > 0.62:
				col = g[1]
			var r := Px.rand01(x, y, SEED + 6)
			if r > 0.988:
				col = P.METAL[1]                 # a shard of hull, long rusted into the bank
			elif r > 0.95:
				col = d[2]                       # stones
			_put(im, ok, x, y, col)
		# the floor: grown over, shaded by the far bank (dithered, fading towards the near side), a few bare patches
		var span := maxi(f1 - f0, 1)
		for y in range(f0, f1):
			var v := float(y - f0) / float(span)
			if Px.noise(x, y, SEED + 7, 6.0) > 0.74:
				_put(im, ok, x, y, d[1] if Px.bayer(x, y) < 0.6 else d[0])
				continue
			if Px.bayer(x, y) < 0.85 - v:
				_put(im, ok, x, y, _shade(0.30))
		# the near side: a low spoil ridge, lit along its top, its face to us in shade, melting into the grass
		for y in range(f1, bot + 3):
			var j := y - f1
			var col := Color(0, 0, 0, 0)
			match j:
				0:
					col = g[3] if Px.bayer(x, y) < 0.7 else g[2]
				1:
					col = g[2] if Px.noise(x, y, SEED + 8, 3.0) < 0.7 else g[3]
				2:
					col = g[2] if Px.bayer(x, y) < 0.5 else g[1]
				3:
					col = g[1]
				_:
					col = _shade(0.26) if Px.bayer(x, y) < 0.5 else Color(0, 0, 0, 0)
			if j >= 1 and j <= 3 and Px.rand01(x, y, SEED + 9) > 0.94:
				col = d[1]
			_put(im, ok, x, y, col)
		# clods turned up along both lips
		if Px.rand01(x, 1, SEED + 10) > 0.88:
			for lip in [top - 3, bot + 1]:
				_put(im, ok, x, lip, d[2])
				_put(im, ok, x + 1, lip, d[2] if Px.rand01(x, lip, SEED + 11) > 0.4 else d[1])
				_put(im, ok, x, lip + 1, d[0])
				_put(im, ok, x + 1, lip + 1, d[0])

## The worn footpath: from the village street along the lamp posts, curving up to the hatch's step.
static func _path(im: Image, ok: Callable) -> void:
	var d: Array = P.DIRT
	for x in range(L0, P_END + 1):
		var s := smoothstep(116.0, 208.0, float(x))
		var pc := lerpf(21.0 + 4.0 * (Px.noise(x, 11.0, SEED + 12, 70.0) - 0.5), 6.0, s)
		var hw := lerpf(6.0, 3.5, s) + 2.4 * (Px.noise(x, 13.0, SEED + 13, 8.0) - 0.5)
		for y in range(floori(pc - hw - 2.0), ceili(pc + hw + 3.0)):
			var e := absf(float(y) - pc) / hw + 0.5 * (Px.noise(x, y, SEED + 14, 3.0) - 0.5)
			if e > 1.15:
				continue
			if e > 0.82 and Px.bayer(x, y) < (e - 0.82) / 0.33:
				continue                         # the grass creeps in at the edges
			var col: Color = d[2]
			if Px.noise(x, y, SEED + 15, 5.0) > 0.64:
				col = d[1]                       # worn, damp patches
			var r := Px.rand01(x, y, SEED + 16)
			if r > 0.955:
				col = d[3]                       # pebbles catch the light
			elif r < 0.035:
				col = d[0]
			elif e > 0.7 and float(y) > pc and Px.bayer(x, y) < 0.5:
				col = d[1]                       # the lower edge sits a little in shade
			_put(im, ok, x, y, col)

## The wreck's shadow on the ground, down and to the right of it: a dithered edge all round, a ragged far side.
static func _shadow(im: Image, ok: Callable) -> void:
	for x in range(18, 300):
		var depth := 25.0 + 5.0 * (Px.noise(x, 21.0, SEED + 17, 24.0) - 0.5)
		for y in range(-2, 34):
			var fy := float(y)
			var left := 26.0 + 1.25 * fy
			var right := 250.0 + 0.8 * fy - (0.0 if fy < depth - 9.0 else (fy - depth + 9.0) * 2.2)
			if fy > depth or float(x) < left or float(x) > right:
				continue
			var edge := minf(minf(float(x) - left, right - float(x)), depth - fy)
			if edge < 4.0 and Px.bayer(x, y) > 0.25 + 0.18 * edge:
				continue
			_put(im, ok, x, y, _shade(0.40))
