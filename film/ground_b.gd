extends RefCounted
## Film-only (Shot B): one ground decal under the wreck, drawn on the terrain and under the trees, the decor and
## everything y-sorted (shot_b.gd puts it right after the chunks). Three things the wreck leaves on the ground:
##  - the skid furrow it cut coming in, long ago: from off frame left straight into the stern, a dark trench (its floor
##    deep in shade, bare patches) between churned-earth lips whose crests catch the moon (pale sandy earth, the grass
##    growing back over them in patches), the far bank a dark earth wall, clods and the odd shard of hull along both
##    lips (the village grew up beside it);
##  - the worn footpath from the village along the lamp posts to the hatch's dug-out step, packed pale earth;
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

## The skid furrow, column by column: churned-earth lip, far earth wall, deep shaded floor, near spoil ridge. Night
## flattens hue and the night tint pulls the warm dirt down to the grass's value, so it reads by value: pale sandy
## crests (lit by the moon, grass growing back over them) either side of a dark trench.
static func _furrow(im: Image, ok: Callable) -> void:
	var g: Array = P.GRASS
	var d: Array = P.DIRT
	var sa: Array = P.SAND
	for x in range(L0, F_END + 1):
		var k := clampf(float(F_END - x) / 560.0, 0.0, 1.0)        # 0 at the stern, 1 far off to the left
		var c := -15.0 + 5.0 * (Px.noise(x, 0.0, SEED, 80.0) - 0.5)
		var hw := lerpf(17.0, 12.0, k) + 2.0 * (Px.noise(x, 3.0, SEED + 1, 26.0) - 0.5)
		var top := roundi(c - hw + 5.0 * (Px.noise(x, 5.0, SEED + 2, 4.0) - 0.5))      # churned, slumped edges
		var bot := roundi(c + hw + 4.0 * (Px.noise(x, 9.0, SEED + 3, 5.0) - 0.5))
		var wall := maxi(roundi(lerpf(7.0, 4.0, k) + 2.0 * (Px.noise(x, 7.0, SEED + 4, 9.0) - 0.5)), 3)
		var f0 := top + wall
		var f1 := bot - 2
		# the far lip: earth thrown up and out, its top catching the moon, grass grown back over it in patches
		for y in range(top - 4, top):
			var j := top - 1 - y                 # 0 at the wall's edge .. 3 outermost
			var grown := Px.noise(x, y, SEED + 20, 7.0) > 0.70 - 0.05 * float(j)
			var col := Color(0, 0, 0, 0)
			match j:
				0:
					col = g[2] if grown else (sa[2] if Px.bayer(x, y) < 0.75 else sa[1])
					if not grown and Px.rand01(x, y, SEED + 22) > 0.95:
						col = sa[3]                  # a pebble on the crest catches the moon
				1:
					col = g[2] if grown else (sa[1] if Px.bayer(x, y) < 0.5 else d[3])
				2:
					if not grown:
						col = d[3] if Px.bayer(x, y) < 0.6 else d[2]
				_:
					if not grown and Px.bayer(x, y) < 0.3:
						col = d[2]
			_put(im, ok, x, y, col)
		# the far bank: an earth wall facing us, in its own shade (roots and grass hang over its top)
		for y in range(top, f0):
			var v := float(y - top) / float(wall)
			var col: Color = d[1] if Px.bayer(x, y) > v * 1.3 else d[0]
			if y - top < 2 and Px.noise(x, y, SEED + 5, 2.0) > 0.66:
				col = g[1]
			var r := Px.rand01(x, y, SEED + 6)
			if r > 0.988:
				col = P.METAL[1]                 # a shard of hull, long rusted into the bank
			elif r > 0.95:
				col = d[2]                       # stones
			_put(im, ok, x, y, col)
			_put(im, ok, x, y, _shade(0.30))
		# the floor: deep in the far bank's shade, grown over (the grass shaded), bare dark patches, a few tufts back
		var span := maxi(f1 - f0, 1)
		for y in range(f0, f1):
			var v := float(y - f0) / float(span)
			if Px.noise(x, y, SEED + 7, 6.0) > 0.72:
				_put(im, ok, x, y, d[0] if Px.bayer(x, y) < 0.7 else d[1])
				_put(im, ok, x, y, _shade(0.35))
				continue
			if Px.rand01(x, y, SEED + 21) > 0.965:
				_put(im, ok, x, y, _shade(0.30))  # a tuft of new grass, a little less in the dark
				continue
			var a := 0.58
			if v > 0.72:
				a = 0.58 if Px.bayer(x, y) < (1.0 - v) / 0.28 else 0.40     # easing up towards the near side
			_put(im, ok, x, y, _shade(a))
		# the near side: a spoil ridge of turned earth, its crest lit, its face to us in shade, grown over in patches
		for y in range(f1, bot + 4):
			var j := y - f1
			var grown := Px.noise(x, y, SEED + 8, 6.0) > 0.68
			var col := Color(0, 0, 0, 0)
			match j:
				0:
					col = g[2] if grown else (sa[2] if Px.bayer(x, y) < 0.7 else sa[1])
					if not grown and Px.rand01(x, y, SEED + 23) > 0.95:
						col = sa[3]
				1:
					col = g[2] if grown else (sa[1] if Px.bayer(x, y) < 0.5 else d[3])
				2:
					col = g[1] if grown else (d[3] if Px.bayer(x, y) < 0.6 else d[2])
				3:
					col = g[1] if grown else (d[2] if Px.bayer(x, y) < 0.5 else d[1])
				_:
					col = _shade(0.28) if Px.bayer(x, y) < 0.5 else Color(0, 0, 0, 0)
			_put(im, ok, x, y, col)
		# clods turned up along both lips
		if Px.rand01(x, 1, SEED + 10) > 0.88:
			for lip in [top - 5, bot + 2]:
				_put(im, ok, x, lip, sa[1])
				_put(im, ok, x + 1, lip, d[3] if Px.rand01(x, lip, SEED + 11) > 0.4 else d[2])
				_put(im, ok, x, lip + 1, d[1])
				_put(im, ok, x + 1, lip + 1, d[1])

## The worn footpath: from the village street along the lamp posts, curving up to the hatch's step. Packed pale earth
## (sandy, so the night tint leaves it well above the grass by value; warm in the lamp pools), darker worn patches,
## pale pebbles, grassy edges.
static func _path(im: Image, ok: Callable) -> void:
	var d: Array = P.DIRT
	var sa: Array = P.SAND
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
			var col: Color = sa[2] if e < 0.6 or Px.bayer(x, y) < (0.82 - e) / 0.22 else sa[1]
			if Px.noise(x, y, SEED + 15, 5.0) > 0.68:
				col = sa[1] if Px.bayer(x, y) < 0.5 else d[3]     # worn, damp patches
			elif e < 0.35 and Px.bayer(x, y) < 0.2:
				col = sa[3]                      # the worn crown, packed pale
			var r := Px.rand01(x, y, SEED + 16)
			if r > 0.97:
				col = sa[3]                      # pebbles catch the light
			elif r < 0.03:
				col = d[2]
			elif e > 0.7 and float(y) > pc and Px.bayer(x, y) < 0.5:
				col = d[3]                       # the lower edge sits a little in shade
			_put(im, ok, x, y, col)

## The wreck's moon shadow on the ground, down and to the right of it: a soft core with a wide two-step dithered
## penumbra all round, a ragged far side.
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
			var a := 0.62
			if edge < 3.0:
				if Px.bayer(x, y) > edge / 3.0:
					continue
				a = 0.30
			elif edge < 9.0:
				a = 0.62 if Px.bayer(x, y) < (edge - 3.0) / 6.0 else 0.30
			_put(im, ok, x, y, _shade(a))
