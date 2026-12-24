extends RefCounted
## planet-shore: a planet rolls the colours of its water and of its ground apart from each other, so some lakes came
## out in the colour of their own shore (a red clay lake in red clay). A biome row in another palette than home's
## (biome_bake.gd SlotJob.run, pal != 0) has its water moved just far enough off the shore and the open ground, for the
## eye by day and for the eye by night: darker where there is room (a lake is a hollow), else lighter (a dark lake in a
## dark land is a black pit at night), toward teal when the hue is the ground's too or an earth's own, and its foam stays
## the lightest line. Decided once at bake time, in the colours themselves: nothing per frame, no draw call. A pair that already
## stands apart keeps the recipe's own pixels. Lava stays lava (molten()): it only gets brighter or darker, never blue; and
## what became water loses its glowing rim (shallows(), foam()).
## Pure functions of their arguments (the row bakes call them on worker threads).

const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Kind = Biomes.Kind

const GAP_L := 0.14            # OKLab lightness the water keeps from the land beside it: also what a colour-blind eye gets
const GAP := 0.15              # OKLab distance (lightness and hue together)
const DAY_L := 0.095           # the same two on the screen of the hardest day (day()): a red sun takes a third of the step
const DAY_GAP := 0.125
const NIGHT_L := 0.027         # and of the hardest nights (night(), haze()), where every step is about a quarter of the day's
const NIGHT_GAP := 0.041
const FOAM_GAP := 0.10         # the foam line's lightness over the shore and over the shallows, on a moved water
const DARKEST := 0.30          # the water's mean lightness stays in here: no black pit, no white sheet
const LIGHTEST := 0.88
const TEAL := Vector2(-0.045, -0.050)   # OKLab a, b the hue is pulled toward
const COOL := [0.0, 0.85]      # how far: not at all, or nearly all the way
# What a move costs, per step of lightness (1 = sinking). The cheapest one that stands off the land wins.
const LIGHT_COST := 1.3        # a lake sinks before it glows
const WARM_LIGHT_COST := 2.8   # a light lake in a warm hue (b over WARM) is sand
const WARM := 0.02
const COOL_COST := 0.12        # the recipe's own hue is kept where it can be ...
const HUE_COST := 0.3          # ... and is not where it is the land's (less than HUE from it)
const HUE := 0.09
const EARTH_COST := 0.45       # nor where it is no water's: a dark brown or olive lake is a wood from afar, a grey one is stone
const EARTH := 0.03            # OKLab b (yellow) from 0 to here: from not at all to all the way
const GREY := Vector2(0.035, 0.025)   # OKLab colourfulness, the same
const NO_NIGHT := 10.0         # a move that only stands off by day: taken when there is no other
const GLOW := 0.105            # OKLab b of shallows that are fire (volcanic 0.132; the next warmest, a clay lake's, 0.08)
const DIM_COST := 1.6          # lava glows before it sinks
const RIM := 0.03              # OKLab a or b over this is a warm colour: no edge for a water that is not warm itself
const SHALLOW_STEP := 0.12     # new shallows over their water, in lightness (what the recipes' own ramps step)
const FOAM_HUE := 0.4          # new foam: this much of its water's colourfulness

## OKLab (x = lightness 0..1, y = green..red, z = blue..yellow) of a screen colour.
static func lab(c: Color) -> Vector3:
	var s := c.srgb_to_linear()
	var l := pow(maxf(0.4122214708 * s.r + 0.5363325363 * s.g + 0.0514459929 * s.b, 0.0), 1.0 / 3.0)
	var m := pow(maxf(0.2119034982 * s.r + 0.6806995451 * s.g + 0.1073969566 * s.b, 0.0), 1.0 / 3.0)
	var n := pow(maxf(0.0883024619 * s.r + 0.2817188376 * s.g + 0.6299787005 * s.b, 0.0), 1.0 / 3.0)
	return Vector3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * n,
		1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * n,
		0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * n)

static func from_lab(v: Vector3, alpha := 1.0) -> Color:
	var l := pow(v.x + 0.3963377774 * v.y + 0.2158037573 * v.z, 3.0)
	var m := pow(v.x - 0.1055613458 * v.y - 0.0638541728 * v.z, 3.0)
	var n := pow(v.x - 0.0894841775 * v.y - 1.2914855480 * v.z, 3.0)
	var c := Color(clampf(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * n, 0.0, 1.0),
		clampf(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * n, 0.0, 1.0),
		clampf(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * n, 0.0, 1.0)).linear_to_srgb()
	return Color(c.r, c.g, c.b, alpha)

## A ground colour on the screen (grade.gdshader), in OKLab. day: under the reddest sky and sun a planet has, night: full
## darkness under the bluest sky, haze: under the warmest. There land and water are hardest to tell apart; every other sky
## shows them further. (Lava darker than its land is nearest to it in the haze, lava lighter than its land in the blue.)
static func day(c: Color) -> Vector3:
	return _screen(c, DAY_TINT, NIGHT_CAST, 0.0)

static func night(c: Color) -> Vector3:
	return _screen(c, NIGHT_TINT, NIGHT_CAST, 0.65)

static func haze(c: Color) -> Vector3:
	return _screen(c, HAZE_TINT, HAZE_CAST, 0.65)

const LUM := Vector3(0.299, 0.587, 0.114)
const DAY_TINT := Vector3(1.0, 0.8547, 0.7486)         # night_overlay.gd's tint at noon * SKY_TINT[1] * SUN_TINT[2]
const NIGHT_TINT := Vector3(0.3070, 0.3937, 0.6945)    # and at midnight * SKY_TINT[2]
const NIGHT_CAST := Vector3(0.27, 0.36, 0.66)          # SKY_NIGHT[2]
const HAZE_TINT := Vector3(0.3337, 0.3998, 0.6250)     # the same two for sky 3
const HAZE_CAST := Vector3(0.33, 0.35, 0.54)

static func _screen(c: Color, tint: Vector3, cast: Vector3, dark: float) -> Vector3:
	var g := Vector3(c.r, c.g, c.b)
	var l := g.dot(LUM)
	g = g * Vector3(1.03, 1.0, 0.96) + Vector3(0.008, 0.004, 0.0) + (1.0 - smoothstep(0.0, 0.42, l)) * Vector3(0.028, 0.0, 0.04)
	g = Vector3(l, l, l).lerp(g, 1.08)
	g = (g + 0.12 * g * (Vector3.ONE - g) * (1.0 - dark)) * tint
	l = g.dot(LUM)
	g = g.lerp(Vector3(l, l, l).lerp(g, 0.5) * cast * 1.25, dark)
	return lab(Color(clampf(g.x, 0.0, 1.0), clampf(g.y, 0.0, 1.0), clampf(g.z, 0.0, 1.0)))

static func stands_off(w: Vector3, land: Vector3, light := GAP_L, gap := GAP) -> bool:
	return absf(w.x - land.x) >= light and w.distance_to(land) >= gap

## The move that takes a water of mean colour `water` off its shore and its open ground (moved() applies it):
## x = lightness, a part of the way to black (< 0) or to white (> 0); y, z = OKLab a, b added. ZERO = it already
## stands apart. glow = the recipe's shallows: lava (molten()) moves along its own fire.
static func shift(water: Color, shore: Color, open: Color, glow := Color.BLACK) -> Vector3:
	var w := lab(water)
	var s := lab(shore)
	var o := lab(open)
	var lands: Array[Vector3] = [day(shore), day(open), night(shore), night(open), haze(shore), haze(open)]
	var lava := molten(water, glow)
	var fire := lab(glow)
	if stands_off(w, s) and stands_off(w, o) and _day_off(water, lands) and _night_off(water, lands):
		return Vector3.ZERO
	var best := Vector3.ZERO
	var cost := INF
	for cool: float in ([0.0] if lava else COOL):
		var ab := Vector2(w.y, w.z).lerp(TEAL, cool)
		var near := minf(ab.distance_to(Vector2(s.y, s.z)), ab.distance_to(Vector2(o.y, o.z)))
		var base := 0.0 if lava else cool * COOL_COST + HUE_COST * maxf(0.0, 1.0 - near / HUE) + EARTH_COST * earthy(ab)
		for up in 2:
			var step := (WARM_LIGHT_COST if ab.y > WARM else LIGHT_COST) if up == 1 else 1.0
			if lava:
				step = 1.0 if up == 1 else DIM_COST
			for i in 60:
				var d := i * 0.01
				var to := Vector3(w.x + d if up == 1 else w.x - d, ab.x, ab.y)
				if (to.x > LIGHTEST if up == 1 else to.x < DARKEST) or base + d * step >= cost:
					break
				if lava:
					to = _ember(w, fire, to.x)
				if not (stands_off(to, s) and stands_off(to, o)):
					continue
				var hue := Vector2(to.y - w.y, to.z - w.z)
				var c := from_lab(to)              # as the screen can show it
				to = lab(c)
				if not (stands_off(to, s) and stands_off(to, o) and _day_off(c, lands)):
					continue
				var dark := _night_off(c, lands)
				var k := base + d * step + (0.0 if dark else NO_NIGHT)
				if k < cost:
					cost = k
					best = Vector3(d / (1.0 - w.x) if up == 1 else -d / w.x, hue.x, hue.y)
				if dark:
					break
	return best

## Is this lake lava? Its shallows glow like fire and it is red itself (volcanic's teal, blue and green springs have the
## same glowing shallows).
static func molten(water: Color, glow: Color) -> bool:
	var w := lab(water)
	return lab(glow).z > GLOW and w.y > 0.01 and w.z > 0.0

## Lava w at lightness x: brighter = on the way to its own fire, darker = on the way to black.
static func _ember(w: Vector3, fire: Vector3, x: float) -> Vector3:
	var ab := Vector2(w.y, w.z)
	ab = ab.lerp(Vector2(fire.y, fire.z), clampf((x - w.x) / maxf(fire.x - w.x, 0.01), 0.0, 1.0)) if x > w.x else ab * (x / w.x)
	return Vector3(x, ab.x, ab.y)

## 0 = a hue water can have, 1 = brown, olive or grey (`ab` = OKLab a, b).
static func earthy(ab: Vector2) -> float:
	return clampf(maxf(ab.y / EARTH, (GREY.x - ab.length()) / (GREY.x - GREY.y)), 0.0, 1.0)

## lands = the shore and the open ground on the day screen, then on the two night screens.
static func _day_off(c: Color, lands: Array[Vector3]) -> bool:
	var n := day(c)
	return stands_off(n, lands[0], DAY_L, DAY_GAP) and stands_off(n, lands[1], DAY_L, DAY_GAP)

static func _night_off(c: Color, lands: Array[Vector3]) -> bool:
	var n := night(c)
	if not (stands_off(n, lands[2], NIGHT_L, NIGHT_GAP) and stands_off(n, lands[3], NIGHT_L, NIGHT_GAP)):
		return false
	n = haze(c)
	return stands_off(n, lands[4], NIGHT_L, NIGHT_GAP) and stands_off(n, lands[5], NIGHT_L, NIGHT_GAP)

## Colour c of a moved water (`by` = shift()): the ramp keeps its steps in proportion.
static func moved(c: Color, by: Vector3) -> Color:
	if by == Vector3.ZERO:
		return c
	var v := lab(c)
	v.x = v.x * (1.0 + by.x) if by.x < 0.0 else v.x + (1.0 - v.x) * by.x
	return from_lab(Vector3(v.x, v.y + by.y, v.z + by.z), c.a)

## A warm colour (sand, clay, fire) in OKLab.
static func warm(v: Vector3) -> bool:
	return v.y > RIM or v.z > RIM

## The shallows of a moved water of mean colour `water`: moved with it; were they another stuff's (a fire's glow round a
## lake that is blue), one step up from the water itself.
static func shallows(c: Color, by: Vector3, water: Color) -> Color:
	var s := moved(c, by)
	var w := lab(water)
	if by == Vector3.ZERO or not warm(lab(s)) or warm(w):
		return s
	return from_lab(Vector3(minf(w.x + SHALLOW_STEP, 0.95), w.y, w.z), c.a)

## The foam of a moved water of mean colour `water`: never darker than it was, and FOAM_GAP lighter than the shore it breaks
## on and than the shallows it floats on; a warm foam on a water that is not warm takes the water's own hue, pale.
static func foam(c: Color, by: Vector3, shore: Color, shallow: Color, water: Color) -> Color:
	if by == Vector3.ZERO:
		return c
	var v := lab(c)
	var w := lab(water)
	if warm(v) and not warm(w):
		v = Vector3(v.x, w.y * FOAM_HUE, w.z * FOAM_HUE)
	return from_lab(Vector3(clampf(maxf(v.x, maxf(lab(shore).x, lab(shallow).x) + FOAM_GAP), 0.0, 0.97), v.y, v.z), c.a)

## One biome row's bake: `part` = its ArtSet, `grounds` / `extras` = its own ground rows and water looks (changed in
## place). Returns the move (ZERO = nothing changed).
static func apply(part, grounds: Dictionary, extras: Dictionary) -> Vector3:
	var li := _layer(part, grounds, Kind.WATER)
	var si := _layer(part, grounds, Kind.SHORE)
	var oi := _layer(part, grounds, Kind.OPEN)
	if li < 0 or si < 0 or oi < 0:
		return Vector3.ZERO
	var shore := mean(part.ground_images[si])
	var water := mean(part.ground_images[li])
	var glow: Color = extras.get("shallow", Color.BLACK)
	var by := shift(water, shore, mean(part.ground_images[oi]), glow)
	if by == Vector3.ZERO:
		return by
	var im := move_image(part.ground_images[li], by)
	part.ground_images[li] = im
	part.images["ground/" + part.ground_names[li]] = im.get_region(Rect2i(0, 0, 32, 32))   # as ArtSet.add_ground
	var e: Array = grounds[Kind.WATER]
	if e.size() >= 5 and e[4] is Color:
		e[4] = moved(e[4], by)
	var now := moved(water, by)
	if extras.has("shallow") and not molten(water, glow):      # lava keeps its fire
		extras["shallow"] = shallows(glow, by, now)
	if extras.has("foam"):
		extras["foam"] = foam(extras["foam"], by, shore, extras.get("shallow", shore), now)
	return by

static func _layer(part, grounds: Dictionary, kind: int) -> int:
	var e = grounds.get(kind)
	return part.ground_layer(e[0]) if e is Array and not e.is_empty() else -1

## Mean colour of a ground layer (its 1x1 mip, as map_view.gd _layer_avg measures it for the map).
static func mean(im: Image) -> Color:
	var d := im.duplicate() as Image
	if d.get_format() != Image.FORMAT_RGBA8:
		d.convert(Image.FORMAT_RGBA8)
	if not d.has_mipmaps():
		d.generate_mipmaps()
	var bytes := d.get_data()
	var off := d.get_mipmap_offset(d.get_mipmap_count())
	return Color8(bytes[off], bytes[off + 1], bytes[off + 2])

## A copy with every colour moved (alpha kept). Each colour is worked out once: a ground has a handful.
static func move_image(im: Image, by: Vector3) -> Image:
	var src := im.duplicate() as Image
	if src.has_mipmaps():
		src.clear_mipmaps()
	if src.get_format() != Image.FORMAT_RGBA8:
		src.convert(Image.FORMAT_RGBA8)
	var d := src.get_data().to_int32_array()      # one pixel each: 0xAABBGGRR
	var to := {}
	for i in d.size():
		var k := d[i]
		if not to.has(k):
			var c := moved(Color8(k & 0xff, (k >> 8) & 0xff, (k >> 16) & 0xff), by)
			to[k] = (k & 0xff000000) | c.b8 << 16 | c.g8 << 8 | c.r8
		d[i] = to[k]
	var out := Image.create_from_data(src.get_width(), src.get_height(), false, Image.FORMAT_RGBA8, d.to_byte_array())
	if im.has_mipmaps():
		out.generate_mipmaps()
	return out
