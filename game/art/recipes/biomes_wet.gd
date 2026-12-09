extends RefCounted
## WET BIOMES for the biome style sample (lane biomes-wet): JUNGLE and SWAMP / MARSH, both "start planet".
## Sample only: the game never loads this file. Drawn with the shared hand of plants.gd (_clump, _canopy,
## _trunk, _rock, _finish, _outline) and characters.gd (_layer_on, _ink) in the house style: 32 px tile,
## ONE 1 px INK outline per sprite, light from the top-left, 3-5 cel tones per material, hue-shifted
## ramps (cool shadows, warm highlights), SHADOW-coloured ground shadows, no soft gradients.
## Grounds (64x64 tileable): jungle_soil (leaf litter), jungle_moss (clearing), jungle_water (stream),
##   swamp_mud, swamp_marsh (tussock grass), swamp_water (murk), swamp_paddy (flooded rice field).
## Sprites (origin = foot: base centre on the ground line; rice = bottom-centre of its 32 px tile):
##   bio/jungle/tree0 (giant) tree1 (emergent umbrella) tree2 (palm) tree3 (hero giant) (+ .shadow), fern0..1,
##   banana_young, banana_ripe, rock (mossy boulder, + .shadow), macaw (anim, on a perch stump)
##   bio/swamp/willow, mangrove (+ .shadow), reeds0..1, cattail, lily0..2, rice_young, rice_ripe,
##   bog_iron (deposit, + .shadow), croc (+ .shadow), croc_swim, frog, fog0..1 (stepped alpha, "over")
## Swaying sprites (trees, ferns, bananas, reeds) keep Plants.SWAY_M clear px left and right.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Plants = preload("res://game/art/recipes/plants.gd")
const Chars = preload("res://game/art/recipes/characters.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const Hub = preload("res://game/art/recipes/biomes_sample.gd")

# --- New ramps (a later lane moves these into palette.gd) ---
const JUNGLE_SOIL := [Color("#251a27"), Color("#38282f"), Color("#4f3833"), Color("#6a4c3a"), Color("#8b6a47")]
const JUNGLE_MOSS := [Color("#173a36"), Color("#22583e"), Color("#337845"), Color("#57994a"), Color("#97c55a")]
const JUNGLE_LEAF := [Color("#0f2a2f"), Color("#15423e"), Color("#1d6147"), Color("#31864c"), Color("#69b452")]
const JUNGLE_LEAF_HI := [Color("#31864c"), Color("#57a94e"), Color("#92cf5b"), Color("#d4e97c")]
const JUNGLE_FROND := [Color("#163d36"), Color("#21603e"), Color("#388b45"), Color("#68b24e"), Color("#b4da68")]
const JUNGLE_WATER := [Color("#143446"), Color("#195158"), Color("#21706a"), Color("#3a937c"), Color("#8acda2")]
const MACAW := [Color("#4a1730"), Color("#8c2438"), Color("#cc3a37"), Color("#f06a47")]
const MUD := [Color("#2e2028"), Color("#4f3430"), Color("#714c38"), Color("#936a45"), Color("#b58d5a")]
const MARSH := [Color("#34432a"), Color("#506b2f"), Color("#718e35"), Color("#9db147"), Color("#d0d36c")]
const MURK := [Color("#15303a"), Color("#1d4a4b"), Color("#286359"), Color("#3f8068"), Color("#88b48c")]
const PADDY := [Color("#3d6a62"), Color("#578a7a"), Color("#7aab8e"), Color("#b6d6b0")]
const REED := [Color("#363826"), Color("#5a5c2e"), Color("#86843c"), Color("#b5ac58"), Color("#e0d48a")]
const WILLOW := [Color("#1b3436"), Color("#284f40"), Color("#3d7148"), Color("#669552"), Color("#a6c26a")]
const WILLOW_HI := [Color("#3d7148"), Color("#669552"), Color("#a6c26a"), Color("#dbe08c")]
const LILY := [Color("#163a34"), Color("#245f3e"), Color("#3e8945"), Color("#74b455")]
const RICE := [Color("#1d4834"), Color("#2c7240"), Color("#54a247"), Color("#9ed05c")]
const FROG := [Color("#29402a"), Color("#4c7a2f"), Color("#89b33d"), Color("#cce272")]
const CROC := [Color("#1a2826"), Color("#293f31"), Color("#3e5a38"), Color("#5f7c45"), Color("#93a35f")]
const BOG_IRON := [Color("#2a2233"), Color("#463a4a"), Color("#64535f"), Color("#857078"), Color("#ab948f")]
const RUST := [Color("#7e3424"), Color("#bd5c2c"), Color("#e99442")]
const FOG := Color("#dfe7d6")

const CLEAR := Color(0, 0, 0, 0)
const MACAW_ORIGIN := Vector2i(16, 43)

static func build(s, seed: int) -> void:
	s.add_ground("jungle_soil", _g_soil(seed + 1))
	s.add_ground("jungle_moss", _g_moss(seed + 2))
	s.add_ground("jungle_water", _g_water(seed + 3, JUNGLE_WATER))
	s.add_ground("swamp_mud", _g_mud(seed + 4))
	s.add_ground("swamp_marsh", _g_marsh(seed + 5))
	s.add_ground("swamp_water", _g_murk(seed + 6))
	s.add_ground("swamp_paddy", _g_paddy(seed + 7))
	var j := "bio/jungle/"
	for v in 4:
		_add(s, j + "tree%d" % v, _jungle_tree(v, seed + 100 + v))
	for v in 2:
		_add(s, j + "fern%d" % v, _fern(v, seed + 110 + v))
	_add(s, j + "banana_young", _banana(false, seed + 120))
	_add(s, j + "banana_ripe", _banana(true, seed + 121))
	_add(s, j + "rock", _mossy_rock(seed + 130))
	s.add_anim(j + "macaw", [_macaw(0), _macaw(1), _macaw(0), _macaw(2)], 3.0, true, MACAW_ORIGIN)
	var w := "bio/swamp/"
	_add(s, w + "willow", _willow(seed + 200))
	_add(s, w + "mangrove", _mangrove(seed + 201))
	for v in 2:
		_add(s, w + "reeds%d" % v, _reeds(v, seed + 210 + v, false))
	_add(s, w + "cattail", _reeds(2, seed + 212, true))
	for v in 3:
		_add(s, w + "lily%d" % v, _lily(v, seed + 220 + v))
	var ry := _rice(false, seed + 230)
	s.add(w + "rice_young", ry, Vector2i(16, ry.get_height() - 1))
	var rr := _rice(true, seed + 231)
	s.add(w + "rice_ripe", rr, Vector2i(16, rr.get_height() - 1))
	_add(s, w + "bog_iron", _bog_iron(seed + 240))
	_add(s, w + "croc", _croc())
	_add(s, w + "croc_swim", _croc_swim())
	_add(s, w + "frog", _frog())
	for v in 2:
		_add(s, w + "fog%d" % v, _fog(v, seed + 260 + v))
	_build_jungle_more(s, seed)
	_build_swamp_more(s, seed)
	_build_bamboo(s, seed)

## Add a {"img", "origin"} sprite; "sh": [rx, ry, dx, dy] also bakes "<name>.shadow".
static func _add(s, name: String, t: Dictionary) -> void:
	s.add(name, t["img"], t["origin"])
	if t.has("sh"):
		var a: Array = t["sh"]
		var sh := Plants._shadow_sprite(a[0], a[1], a[2], a[3])
		s.add(name + ".shadow", sh["img"], sh["origin"])

# --- Shared helpers -------------------------------------------------------------------------------

## A drooping leaf / frond from (x0, y0): direction `ang` (radians, -PI/2 = up), length `ln`, `droop` px
## of sag at the tip, half-width `hw` (widest near 40 %). `tooth` > 0 notches the edges every `tooth`
## px (palm / fern leaflets); 0 = a whole paddle leaf with a few tears (banana). Upper side lit, lower
## side shaded, a light midrib; `bias` shifts every tone (-1 = a back leaf in shade).
static func _frond(c: Image, x0: float, y0: float, ang: float, ln: float, droop: float, hw: float,
		ramp: Array, bias: int, tooth: int, sd: int) -> void:
	var d := Vector2(cos(ang), sin(ang))
	var o := Vector2(x0, y0)
	var steps := maxi(int(ln * 2.0), 2)
	var prev := o
	var top := ramp.size() - 1
	for i in range(1, steps + 1):
		var t := float(i) / steps
		var p := o + d * ln * t + Vector2(0.0, droop * t * t)
		var tg := (p - prev).normalized()
		prev = p
		var n := Vector2(-tg.y, tg.x)
		if n.y > 0.0 or (absf(n.y) < 0.01 and n.x > 0.0):
			n = -n                                    # n points to the upper (lit) side
		var w := hw * pow(sin(PI * pow(t, 0.75)), 0.8)
		var seg := int(t * ln)
		var k := -w
		while k <= w:
			var outer := absf(k) > w * 0.45
			var skip := false
			if tooth > 0 and outer and seg % tooth == 0:
				skip = true
			elif tooth == 0 and outer and (seg + Px.hash3(sd, 1, 2) % 5) % 7 == 0 and (k > 0.0) == (seg % 2 == 0):
				skip = true
			if not skip:
				var ti := 2
				if absf(k) < 0.6 and w > 1.4:
					ti = 4 if t < 0.6 else 3
				elif k > 0.0:
					ti = 4 if k > w - 1.0 and t < 0.7 else 3
				elif k < -w + 1.2:
					ti = 1
				var q := p + n * k
				Px.put(c, floori(q.x), floori(q.y), ramp[clampi(ti + bias, 0, top)])
			k += 0.5

## The STONE tones of a Plants._rock body recoloured to another 5-tone ramp.
static func _recolour(c: Image, ramp: Array) -> void:
	var map := {}
	for i in P.STONE.size():
		map[(P.STONE[i] as Color).to_rgba32()] = ramp[i]
	for y in c.get_height():
		for x in c.get_width():
			var k := c.get_pixel(x, y).to_rgba32()
			if map.has(k):
				c.set_pixel(x, y, map[k])

# --- Jungle sprites -------------------------------------------------------------------------------

## v0 giant, v1 emergent umbrella (tall bare trunk), v2 palm, v3 the hero giant (biggest). Jungle crowns
## are piles of big glossy paddle leaves (_leafy_crown), not the temperate clump recipe; buttress roots,
## moss on the lit side of the trunk, lianas hanging from the crown.
static func _jungle_tree(v: int, sd: int) -> Dictionary:
	var c := Px.img(150, 150)
	var cx := 75.0
	if v == 2:
		return _palm(c, cx, sd)
	var hw: float = [32.0, 42.0, 0.0, 38.0][v]
	var hh: float = [26.0, 13.0, 0.0, 30.0][v]
	var below: float = [26.0, 58.0, 0.0, 30.0][v]
	var cy := 22.0 + hh * 0.6
	var gy := int(cy + hh + below)
	var wt: float = [10.0, 8.0, 0.0, 12.0][v]
	var r := Px.rng(sd, v)
	Plants._trunk(c, cx, int(cy), gy, wt, wt * 1.5, r.randf_range(-2.0, 2.0), sd, int(cy + hh * 0.6) + 4)
	_moss_streaks(c, cx, int(cy + hh * 0.5), gy - 4, wt * 0.45, sd)
	_buttress(c, cx, gy, wt * 1.4, wt * 1.7)
	_leafy_crown(c, cx, cy, hw, hh, sd)
	_vines(c, cx, cy, hw, gy - 6, sd, 5)
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [hw * 1.0, hw * 0.4, hw * 0.3, 1.0]
	return t

## Jungle crown of big glossy leaves: a shaded core mass, then rings of torn paddle leaves radiating out
## and drooping (the back ring in shade, the top and front rings lit), so the silhouette is leaf tips.
static func _leafy_crown(c: Image, cx: float, cy: float, hw: float, hh: float, sd: int) -> void:
	Plants._clump(c, cx, cy, hw * 0.78, hh * 0.8, JUNGLE_LEAF, 0.0, sd, JUNGLE_LEAF[1], false, 7.0)
	var ln := clampf(hw * 0.42, 10.0, 17.0)
	var lw := clampf(hw * 0.17, 4.0, 6.5)
	# [ring scale, angle from, angle to, count, bias, length k]
	var rings := [[0.55, -PI, 0.0, 7, -1, 1.0], [0.62, -PI * 1.12, PI * 0.12, 9, 0, 1.0],
		[0.3, -PI * 0.85, -PI * 0.15, 4, 0, 0.8], [0.45, PI * 0.12, PI * 0.88, 5, 0, 0.85], [0.08, -PI * 0.95, PI * 0.75, 6, 0, 0.75]]
	for ri in rings.size():
		var rg: Array = rings[ri]
		var n: int = rg[3]
		var rs: float = rg[0]
		for i in n:
			var a: float = lerpf(rg[1], rg[2], (i + 0.5) / n) + (Px.rand01(sd, ri, i) - 0.5) * 0.3
			var ox := cx + cos(a) * hw * rs
			var oy := cy + sin(a) * hh * rs
			var lln: float = ln * float(rg[5]) * (0.85 + Px.rand01(sd, i, ri) * 0.3)
			var dr := lln * (0.2 + 0.4 * maxf(sin(a) + 0.4, 0.0))
			_frond(c, ox, oy, a, lln, dr, lw, JUNGLE_LEAF, rg[4], 0, sd + ri * 13 + i)

## Plank roots: two long side fins (lit left, shaded right) and two short ones toward the viewer.
static func _buttress(c: Image, cx: float, gy: int, reach: float, hgt: float) -> void:
	var fins := [[-1.0, reach, hgt], [1.0, reach * 0.85, hgt * 0.85], [-0.4, reach * 0.5, hgt * 0.6], [0.5, reach * 0.45, hgt * 0.5]]
	for f: Array in fins:
		var sg: float = f[0]
		var rr: float = f[1]
		var fh: float = f[2]
		var top := Vector2(cx + sg * 2.5, gy - fh)
		var tip := Vector2(cx + sg * rr, gy + 1.5)
		var base := Vector2(cx - sg * 1.5, gy + 1.5)
		var mid := top.lerp(tip, 0.5) + Vector2(-sg * rr * 0.14, fh * 0.22)
		var lit := sg < 0.0
		Px.poly(c, PackedVector2Array([top, mid, tip, base]), P.BARK[2] if lit else P.BARK[1])
		var ridge: Color = P.BARK[3] if lit else P.BARK[2]
		Px.line(c, roundi(top.x), roundi(top.y), roundi(mid.x), roundi(mid.y), ridge)
		Px.line(c, roundi(mid.x), roundi(mid.y), roundi(tip.x), roundi(tip.y), ridge)
		if absf(sg) < 0.9:
			# front fin: a dark seam down its shaded side so it reads in front of the trunk
			var e := Vector2(cx + sg * 2.5 + 1.0, gy - fh)
			Px.line(c, roundi(e.x), roundi(e.y), roundi(base.x) + 1, gy + 1, P.BARK[0])

## Green moss streaks on the lit (left) side of a trunk.
static func _moss_streaks(c: Image, cx: float, y0: int, y1: int, hw: float, sd: int) -> void:
	for y in range(y0, y1):
		for x in range(floori(cx - hw), roundi(cx - hw * 0.2)):
			if c.get_pixel(x, y).a < 0.5:
				continue
			var n := Px.noise(x, y, sd + 3, 3.0)
			if n > 0.62:
				c.set_pixel(x, y, JUNGLE_MOSS[4] if n > 0.74 and x < cx - hw * 0.6 else JUNGLE_MOSS[3])

## Lianas hanging from under the canopy: 2 px stems with leaf pairs, a leaf tuft at the end.
static func _vines(c: Image, cx: float, cy: float, hw: float, ymax: int, sd: int, n: int) -> void:
	for i in n:
		var u := -0.8 + 1.6 * (float(i) + 0.25 + Px.rand01(sd, i, 41) * 0.5) / n
		if absf(u) < 0.3:
			u = 0.34 * signf(u if u != 0.0 else 1.0)
		var x := int(cx + u * hw)
		var y := int(cy)
		while y < c.get_height() - 1 and c.get_pixel(x, y).a > 0.5:
			y += 1
		var ln := mini(8 + Px.hash3(sd, i, 42) % 14, ymax - y)
		var ph := Px.rand01(sd, i, 43) * 6.0
		for k in range(-2, ln):
			var ox := roundi(sin((k + ph) * 0.45))
			Px.put(c, x + ox, y + k, JUNGLE_LEAF[2])
			Px.put(c, x + ox + 1, y + k, JUNGLE_LEAF[1])
			if k > 1 and (k + i) % 4 == 0:
				var sgn := -1 if (k / 4) % 2 == 0 else 2
				Px.put(c, x + ox + sgn, y + k, JUNGLE_LEAF[3])
				Px.put(c, x + ox + sgn + (-1 if sgn < 0 else 1), y + k - 1, JUNGLE_LEAF[4])
		var ex := x + roundi(sin((ln + ph) * 0.45))
		Px.rect(c, ex - 1, y + ln, 4, 2, JUNGLE_LEAF[2])
		Px.put(c, ex - 1, y + ln, JUNGLE_LEAF[4])
		Px.put(c, ex, y + ln + 2, JUNGLE_LEAF[1])

## Palm: a curved ringed trunk, drooping notched fronds (back ones in shade), coconuts at the crown.
static func _palm(c: Image, cx: float, sd: int) -> Dictionary:
	var gy := 112
	var crown := Vector2(cx + 10.0, 36.0)
	var a := Vector2(cx, gy)
	var b := Vector2(cx - 4.0, (gy + crown.y) * 0.5 + 6.0)
	for i in 241:
		var t := i / 240.0
		var p := a * (1.0 - t) * (1.0 - t) + b * 2.0 * (1.0 - t) * t + crown * t * t
		var hw := lerpf(4.5, 2.6, t)
		var ring := posmod(int(p.y), 4) == 0
		for x in range(floori(p.x - hw), ceili(p.x + hw)):
			var u := (x + 0.5 - p.x) / hw
			var ti := 3 if u < -0.45 else (2 if u < 0.3 else 1)
			if ring:
				ti -= 1
			Px.put(c, x, int(p.y), P.BARK[clampi(ti, 0, 3)])
	# root flare
	Px.poly(c, PackedVector2Array([Vector2(cx - 4, gy - 5), Vector2(cx - 8, gy + 1.5), Vector2(cx + 1, gy + 1.5)]), P.BARK[2])
	Px.poly(c, PackedVector2Array([Vector2(cx + 3, gy - 4), Vector2(cx + 8, gy + 1.5), Vector2(cx, gy + 1.5)]), P.BARK[1])
	var back := [[-150.0, 24.0, 10.0], [-118.0, 21.0, 7.0], [-88.0, 17.0, 4.0], [-58.0, 21.0, 7.0], [-28.0, 24.0, 10.0]]
	for f: Array in back:
		_frond(c, crown.x, crown.y, deg_to_rad(f[0]), f[1], f[2], 4.0, JUNGLE_FROND, -1, 2, sd)
	for k in 3:
		Px.shaded_ellipse(c, crown.x - 2.5 + k * 2.5, crown.y + 3.0 + (k % 2), 2.2, 2.2, P.WOOD, 0, 3)
	var front := [[172.0, 28.0, 17.0], [138.0, 22.0, 14.0], [42.0, 22.0, 14.0], [8.0, 28.0, 17.0], [-100.0, 12.0, 2.0]]
	for f: Array in front:
		_frond(c, crown.x, crown.y - 1.0, deg_to_rad(f[0]), f[1], f[2], 4.6, JUNGLE_FROND, 0, 2, sd)
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [24.0, 9.0, 10.0, 1.0]
	return t

## Ground fern: notched fronds fanning from the root, back ones in shade.
static func _fern(v: int, sd: int) -> Dictionary:
	var c := Px.img(70, 44)
	var cx := 35.0
	var gy := 34
	var k := 1.0 if v == 0 else 1.3
	var fr := [[-150.0, 12.0, 5.0, -1], [-118.0, 11.0, 3.0, -1], [-62.0, 11.0, 3.0, -1], [-30.0, 12.0, 5.0, -1],
		[-172.0, 14.0, 8.0, 0], [-92.0, 10.0, 2.0, 0], [-8.0, 14.0, 8.0, 0]]
	if v == 1:
		fr.append([-140.0, 13.0, 9.0, 0])
		fr.append([-40.0, 13.0, 9.0, 0])
	for f: Array in fr:
		_frond(c, cx, gy - 1, deg_to_rad(f[0]), f[1] * k, f[2] * k, 2.6 * k, JUNGLE_FROND, f[3], 2, sd)
	return Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)

## Banana plant (the jungle crop): pseudo-stem, big torn paddle leaves; ripe = a yellow bunch and
## the purple flower bud hanging under it.
static func _banana(ripe: bool, sd: int) -> Dictionary:
	var c := Px.img(64, 64)
	var cx := 32
	var gy := 54
	var sh := 13 if ripe else 8
	var k := 1.0 if ripe else 0.72
	for y in range(gy - sh, gy + 1):
		for x in range(cx - 2, cx + 2):
			var ti := 3 if x == cx - 2 else (2 if x < cx + 1 else 1)
			c.set_pixel(x, y, JUNGLE_FROND[ti])
	var top := Vector2(cx, gy - sh)
	for f: Array in [[-122.0, 17.0, 5.0, -1], [-58.0, 17.0, 5.0, -1]]:
		_frond(c, top.x, top.y, deg_to_rad(f[0]), f[1] * k, f[2] * k, 4.6 * k, JUNGLE_FROND, f[3], 0, sd)
	for f: Array in [[-165.0, 19.0, 11.0, 0], [-15.0, 19.0, 11.0, 0], [-92.0, 14.0, 2.0, 0]]:
		_frond(c, top.x, top.y, deg_to_rad(f[0]), f[1] * k, f[2] * k, 5.0 * k, JUNGLE_FROND, f[3], 0, sd + 1)
	if ripe:
		var bx := cx + 4
		var by := int(top.y) + 3
		Px.line(c, cx + 1, by - 2, bx + 1, by, JUNGLE_FROND[1], 2)
		for row in 3:
			for f in 3 - row / 2:
				var fx := bx - 2 + f * 2 + (row % 2)
				var fy := by + 1 + row * 3
				Px.put(c, fx, fy, P.WHEAT[3])
				Px.put(c, fx, fy + 1, P.WHEAT[2])
				Px.put(c, fx + 1, fy + 1, P.WHEAT[1])
				Px.put(c, fx, fy + 2, P.WHEAT[1])
		var bud := Vector2(bx + 1.5, by + 12.5)
		Px.shaded_ellipse(c, bud.x, bud.y, 2.0, 2.8, P.BERRY, 0, 2)
		Px.put(c, int(bud.x), int(bud.y) - 3, JUNGLE_FROND[1])
	return Plants._finish(c, Vector2i(cx, gy), Plants.SWAY_M)

## Mossy boulder (the jungle stone deposit): two faceted rocks under a moss blanket, a fern at the foot.
static func _mossy_rock(sd: int) -> Dictionary:
	var c := Px.img(60, 46)
	var cx := 30.0
	var gy := 38
	Plants._rock(c, cx + 9.0, gy, 7.5, 6.0, sd + 50)
	Plants._rock(c, cx - 3.0, gy - 1, 13.0, 11.0, sd)
	Plants._clump(c, cx - 5.0 + 1.0, gy - 19.0 + 1.0, 8.5, 3.8, JUNGLE_MOSS, 0.0, sd, JUNGLE_MOSS[1], true, 3.0)
	Plants._clump(c, cx - 5.0, gy - 19.0, 8.5, 3.8, JUNGLE_MOSS, 1.0, sd, CLEAR, false, 3.0, 0.0)
	Plants._clump(c, cx + 8.5, gy - 11.0, 4.0, 2.2, JUNGLE_MOSS, 0.8, sd + 3, CLEAR, false, 3.0, 0.0)
	_frond(c, cx - 13.0, gy, deg_to_rad(-150.0), 9.0, 3.0, 2.2, JUNGLE_FROND, 0, 2, sd)
	_frond(c, cx - 13.0, gy, deg_to_rad(-105.0), 8.0, 2.0, 2.2, JUNGLE_FROND, 0, 2, sd)
	var t := Plants._finish(c, Vector2i(int(cx), gy), 0)
	t["sh"] = [17.0, 5.5, 3.0, 0.0]
	return t

## Scarlet macaw on a perch stump, facing right (f: 0 rest, 1 head dipped, 2 head raised).
## 32x46 cell, origin MACAW_ORIGIN = the stump's foot. Parts laid with characters.gd's _layer_on seams.
static func _macaw(f: int) -> Image:
	var im := Px.img(32, 46)
	var hy := 13.0 + (1.0 if f == 1 else (-1.0 if f == 2 else 0.0))
	# tail: hangs behind the stump, red with a blue tip, shaded right edge
	var L := Px.img(32, 46)
	Px.poly(L, PackedVector2Array([Vector2(11, 25), Vector2(16, 27), Vector2(11.5, 42), Vector2(8.5, 41.5)]), MACAW[2])
	for y in range(24, 44):
		for x in range(6, 18):
			if L.get_pixel(x, y).a < 0.5:
				continue
			var edge := L.get_pixel(x + 1, y).a < 0.5
			var col: Color = MACAW[1] if edge else MACAW[2]
			if y > 35:
				col = P.WATER[1] if edge else P.WATER[2]
			L.set_pixel(x, y, col)
	Chars._layer_on(im, L)
	# perch stump with a cut top and two root prongs
	L = Px.img(32, 46)
	for y in range(31, 44):
		for x in range(12, 21):
			var u := (x + 0.5 - 16.5) / 4.5
			L.set_pixel(x, y, P.BARK[3 if u < -0.5 else (2 if u < 0.25 else 1)])
	Px.ellipse(L, 16.5, 31.5, 4.5, 1.6, P.BARK[3])
	Px.ellipse(L, 16.5, 31.5, 3.2, 0.9, P.PLANK[3])
	Px.poly(L, PackedVector2Array([Vector2(12, 39), Vector2(9, 43.5), Vector2(14, 43.5)]), P.BARK[2])
	Px.poly(L, PackedVector2Array([Vector2(21, 39), Vector2(24, 43.5), Vector2(19, 43.5)]), P.BARK[1])
	Chars._layer_on(im, L)
	# body
	L = Px.img(32, 46)
	Px.shaded_ellipse(L, 16.0, 22.5, 5.0, 7.5, MACAW, 1, 3)
	Chars._layer_on(im, L)
	# feet gripping the cut
	for fx in [15, 18]:
		Px.rect(im, fx, 29, 2, 2, P.SHEEP_FACE[1])
		Px.put(im, fx, 29, P.SHEEP_FACE[2])
	# folded wing: red coverts, a yellow band, blue flight feathers lying over the tail
	L = Px.img(32, 46)
	Px.poly(L, PackedVector2Array([Vector2(11.5, 16.5), Vector2(18, 18), Vector2(17, 26), Vector2(12, 35), Vector2(9.5, 26)]), MACAW[2])
	for y in range(15, 36):
		for x in range(8, 20):
			if L.get_pixel(x, y).a < 0.5:
				continue
			var col: Color
			if y < 21:
				col = MACAW[3] if x < 13 else MACAW[2]
			elif y < 24:
				col = P.BRASS[3] if x < 14 else P.BRASS[2]
			else:
				col = P.WATER[2] if (x + y) % 3 != 0 else P.WATER[1]
				if x < 11 and (x + y) % 3 != 0:
					col = P.WATER[3]
			L.set_pixel(x, y, col)
	Chars._layer_on(im, L)
	# head: red skull, cream face patch, eye
	L = Px.img(32, 46)
	Px.shaded_ellipse(L, 19.0, hy, 4.6, 4.4, MACAW, 1, 3)
	Px.ellipse(L, 21.6, hy + 0.6, 2.3, 2.2, P.WOOL[2])
	Px.put(L, 20, int(hy) - 1, P.WOOL[3])
	Px.rect(L, 22, int(hy) - 1, 1, 2, P.INK)
	Chars._layer_on(im, L)
	# hooked beak: pale upper mandible curling over a dark lower one
	L = Px.img(32, 46)
	Plants._stamp(L, 23, int(hy) - 2, ["Uu..", "UUu.", "Luuv", "LL.v", ".L.."],
		{"U": P.CANVAS[3], "u": P.CANVAS[2], "v": P.CANVAS[1], "L": P.SHEEP_FACE[1]})
	Chars._layer_on(im, L)
	Chars._ink(im)
	return im

# --- Swamp sprites --------------------------------------------------------------------------------

## Weeping willow: a dome crown whose lower half pours into 3 px leaf strands (longest at the sides,
## split by 1 px gaps low down), the trunk showing under the middle.
## hw / hh / gy default to the approved v0 tree (pixel-identical); smaller values grow a young willow.
static func _willow(sd: int, hw: float = 27.0, hh: float = 19.0, gy: int = 94) -> Dictionary:
	var r := Px.rng(sd, 0)
	var c := Px.img(130, 130)
	var cx := 65.0
	var k := hw / 27.0
	var cy := 6.0 + hh
	Plants._trunk(c, cx, int(cy), gy, 8.0 * k, 12.0 * k, r.randf_range(-2.0, 2.0), sd, int(cy + hh) + roundi(8.0 * k))
	Plants._canopy(c, Plants.BROAD, cx, cy, hw, hh, WILLOW, r, sd, 1.1, -0.8, false, WILLOW_HI)
	var ph := Px.hash3(sd, 1, 1) % 4
	var xa := int(cx - hw * 1.2)
	var xb := int(cx + hw * 1.2)
	var tops := {}
	for x in range(xa, xb + 1):
		for y in range(0, int(cy + hh)):
			if c.get_pixel(x, y).a > 0.5:
				tops[x] = y
				break
	for x in range(xa, xb + 1):
		if not tops.has(x):
			continue
		var ys: int = tops[x]
		var u := (x + 0.5 - cx) / (hw * 1.15)
		var col := (x + ph) / 4
		var lane := (x + ph) % 4
		var y0 := maxi(ys + 3, int(cy - hh * 0.1))
		var y1 := gy - 6 - Px.hash3(col, 0, sd) % 9 - int(pow(1.0 - minf(absf(u), 1.0), 2.0) * 28.0 * k)
		y1 -= int(maxf(absf(u) - 0.85, 0.0) * 50.0 * k)
		var base := 3 if u < -0.4 else (2 if u < 0.35 else 1)
		for y in range(y0, y1):
			if lane == 3 and y > y0 + 4 + (col % 3) * 3:
				continue
			var ti := base
			if lane == 0:
				ti += 1
			if lane == 1 and (y + col * 3) % 5 == 0:
				ti += 1
			if y > y1 - 3:
				ti -= 1
			var fx := x + roundi(u * absf(u) * (y - y0) * 0.16)    # strands flare out into a bell
			c.set_pixel(fx, y, WILLOW[clampi(ti, 0, 4)])
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [hw * 1.05, hw * 0.4, hw * 0.3, 1.0]
	return t

## Mangrove: a dark glossy crown (the jungle leaf ramp) on a short trunk standing on arched prop roots.
## sc = 1.0 is the approved v0 tree (pixel-identical); sc < 1 grows a young mangrove (smaller crown on lower, shorter roots).
static func _mangrove(sd: int, sc: float = 1.0) -> Dictionary:
	var r := Px.rng(sd, 1)
	var c := Px.img(120, 120)
	var cx := 60.0
	var hw := 28.0 * sc
	var hh := 17.0 * sc
	var cy := 6.0 + hh
	var gy := int(cy) + roundi(61.0 * sc)
	var rt := gy - roundi(15.0 * sc)
	var tw := roundi(3.0 * sc)
	for y in range(int(cy), rt + 3):
		for x in range(int(cx) - tw, int(cx) + tw + 1):
			var u := (x + 0.5 - cx) / (tw + 0.5)
			var i := 3 if u < -0.5 else (2 if u < 0.2 else 1)
			if y < int(cy + hh) + 2:
				i -= 1
			c.set_pixel(x, y, P.BARK[clampi(i, 0, 3)])
	var ends := [-19.0, 14.0, -11.0, 21.0, -4.0, 7.0]
	for i in ends.size():
		var ex: float = ends[i] * sc
		var far := i < 2
		var lit := ex < 0.0 and not far
		var s := Vector2(cx + signf(ex) * 1.5, rt - (i % 3) * roundi(3.0 * sc))
		var e := Vector2(cx + ex, gy + 1)
		var k := Vector2(cx + ex * 0.75, rt - 6.0 * sc - absf(ex) * 0.2)
		for j in 61:
			var t := j / 60.0
			var p := s * (1.0 - t) * (1.0 - t) + k * 2.0 * (1.0 - t) * t + e * t * t
			var px := int(p.x)
			var py := int(p.y)
			Px.put(c, px, py, P.BARK[1] if far else (P.BARK[2] if lit else P.BARK[1]))
			Px.put(c, px + 1, py, P.BARK[0] if far else P.BARK[1])
			Px.put(c, px, py - 1, P.BARK[2] if far else (P.BARK[3] if lit else P.BARK[2]))
	Plants._canopy(c, Plants.BROAD, cx, cy, hw, hh, JUNGLE_LEAF, r, sd, 1.0, -1.2, true, JUNGLE_LEAF_HI)
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [hw * 1.0, hw * 0.38, hw * 0.3, 1.0]
	return t

## Reed clump (v0 small, v1 wide) or cattails (v2): green and straw blades, 2 px at the foot, a wet base.
static func _reeds(v: int, sd: int, cattail: bool) -> Dictionary:
	var c := Px.img(48, 48)
	var cx := 24
	var gy := 40
	var n := 7 if v == 0 else (11 if v == 1 else 8)
	var spread := 6.0 if v == 0 else 9.0
	for i in n:
		var h := Px.hash3(sd, i, 7)
		var fx := (float(i) + 0.5) / n * 2.0 - 1.0
		var bx := cx + roundi(fx * spread) + h % 3 - 1
		var hgt := 13 + h % 8 + roundi((1.0 - absf(fx)) * 8.0) + (7 if cattail else 0)
		var lean := (fx * 5.0 + float((h >> 4) % 5 - 2)) * (0.5 if cattail else 1.0)
		var straw := (h >> 8) % 3 == 0 or (cattail and i % 2 == 0)
		var lit: Color = REED[3] if straw else MARSH[3]
		var mid: Color = REED[2] if straw else MARSH[2]
		var tip: Color = REED[4] if straw else MARSH[4]
		var lx := bx
		for k in hgt:
			var t := float(k) / hgt
			var x := bx + roundi(lean * t * t)
			Px.put(c, x, gy - k, tip if t > 0.8 else lit)
			if t < 0.5:
				Px.put(c, x + 1, gy - k, mid)
			lx = x
		if cattail and i % 2 == 0:
			var ty := gy - hgt + 3
			Px.rect(c, lx, ty, 2, 6, P.LEATHER[2])
			Px.rect(c, lx + 1, ty + 1, 1, 5, P.LEATHER[1])
			Px.put(c, lx, ty, P.LEATHER[3])
			Px.put(c, lx, ty - 1, REED[3])
			Px.put(c, lx, ty - 2, REED[4])
	Px.rect(c, cx - roundi(spread) - 1, gy, roundi(spread) * 2 + 3, 1, MARSH[1])
	return Plants._finish(c, Vector2i(cx, gy), Plants.SWAY_M)

## Lily pads seen at a slant: notched discs, lit top-left rim, shaded bottom-right; v2 has a bloom.
static func _lily(v: int, sd: int) -> Dictionary:
	var c := Px.img(40, 26)
	var all := [[[20.0, 13.0, 8.5, 4.8]], [[14.0, 11.0, 5.5, 3.2], [24.0, 15.0, 6.5, 3.8]], [[20.0, 13.0, 7.5, 4.2]]]
	var pads: Array = all[v]
	for i in pads.size():
		var pd: Array = pads[i]
		var pcx: float = pd[0]
		var pcy: float = pd[1]
		var prx: float = pd[2]
		var pry: float = pd[3]
		var na := -0.6 + Px.rand01(sd, i, 3) * 2.2
		for y in range(floori(pcy - pry) - 1, ceili(pcy + pry) + 2):
			for x in range(floori(pcx - prx) - 1, ceili(pcx + prx) + 2):
				var nx := (x + 0.5 - pcx) / prx
				var ny := (y + 0.5 - pcy) / pry
				var r2 := nx * nx + ny * ny
				if r2 > 1.0:
					continue
				if absf(wrapf(atan2(ny, nx) - na, -PI, PI)) < 0.3 and r2 > 0.03:
					continue
				var ti := 2
				if r2 > 0.5:
					ti = 3 if nx + ny < -0.25 else (1 if nx + ny > 0.3 else 2)
				elif Px.rand01(x, y, sd) < 0.07:
					ti = 3
				c.set_pixel(x, y, LILY[ti])
	if v == 2:
		Plants._stamp(c, 16, 7, ["..p..", ".pPp.", "pPcPp", ".dpd."],
			{"p": P.FLOWER[1], "P": P.FLOWER[3], "c": P.FLOWER[0], "d": P.BERRY[2]})
	return Plants._finish(c, Vector2i(20, 14) if v != 1 else Vector2i(19, 14), 0)

## Rice for one flooded paddy tile: a clear 4 x 4 grid of tufts (8 px pitch, 3 px of water between
## them), light ripple ticks on the water beside each foot (painted after the outline, never inked).
static func _rice(ripe: bool, sd: int) -> Image:
	var im := Px.img(32, 40 if ripe else 34)
	var base := 15 if ripe else 9
	for row in 4:
		for k in 4:
			_rice_clump(im, k * 8 + 2, base + row * 8, ripe, Px.hash3(sd, row, k))
	Plants._outline(im)
	for row in 4:
		for k in 4:
			for dx in [-1, 5]:
				var x: int = k * 8 + 2 + dx
				var y := base + row * 8
				if x >= 0 and x < 32 and im.get_pixel(x, y).a < 0.5:
					im.set_pixel(x, y, PADDY[3])
	return im

## One tuft, 5 px wide from x: three blades fanning from a dark foot; ripe = taller stems with golden
## panicles nodding to the right.
static func _rice_clump(im: Image, x: int, by: int, ripe: bool, h: int) -> void:
	var hg := 7 if ripe else 5
	var blades := [[0, hg - 2], [2, hg + (h & 1)], [4, hg - 1 - ((h >> 1) & 1)]]
	for i in 3:
		var b: Array = blades[i]
		var bx: int = b[0]
		var tx: int = x + bx + (bx - 2) / 2
		var ty: int = by - int(b[1])
		var col: Color = RICE[3 - i] if not ripe else (RICE[2] if i == 0 else (REED[3] if i == 1 else RICE[1]))
		Px.line(im, x + 1 + bx / 2, by, tx, ty, col)
		if ripe:
			Px.put(im, tx, ty, P.WHEAT[3])
			Px.put(im, tx + 1, ty, P.WHEAT[3])
			Px.put(im, tx + 1, ty + 1, P.WHEAT[2])
			Px.put(im, tx + 2, ty + 2, P.WHEAT[1])
	Px.rect(im, x + 1, by, 3, 1, RICE[0])

## Bog iron (the swamp deposit): dark rusty boulders studded with orange ore nodules.
static func _bog_iron(sd: int) -> Dictionary:
	var c := Px.img(60, 46)
	var cx := 30.0
	var gy := 36
	Plants._rock(c, cx + 9.0, gy, 7.5, 6.0, sd + 50)
	Plants._rock(c, cx - 3.0, gy - 1, 12.5, 9.5, sd)
	_recolour(c, BOG_IRON)
	var nod := [".ab.", "abbc", "bbcc", ".cc."]
	var placed := 0
	for i in 40:
		if placed >= 7:
			break
		var nx := int(cx - 14.0 + Px.rand01(sd, i, 1) * 28.0)
		var ny := int(gy - 5.0 - Px.rand01(sd, i, 2) * 14.0)
		if c.get_pixel(nx, ny).a < 0.5 or c.get_pixel(nx + 3, ny + 3).a < 0.5 or c.get_pixel(nx + 1, ny + 6).a < 0.5:
			continue
		placed += 1
		for j in 4:
			for k in 4:
				var ch: String = (nod[j] as String)[k]
				if ch != ".":
					Px.tint(c, nx + k, ny + j, RUST[2] if ch == "a" else (RUST[1] if ch == "b" else RUST[0]))
		# a rust stain running down from the nodule
		for j in 2 + i % 3:
			Px.tint(c, nx + 1 + (i % 2), ny + 4 + j, RUST[0])
	for b in [[-15, -3, MARSH[3]], [-17, -1, MARSH[2]], [17, -2, MARSH[3]]]:
		var bx: int = int(cx) + int(b[0])
		Px.line(c, bx, gy, bx + int(b[1]), gy - 6, b[2])
	var t := Plants._finish(c, Vector2i(int(cx), gy), 0)
	t["sh"] = [16.0, 5.0, 3.0, 0.0]
	return t

# Croc side profile: [x, top, bottom] keys (tail tip -> body -> eye bump -> snout tip), ground at y 21.
const CROC_KEYS := [[1.0, 17.5, 18.5], [8.0, 15.5, 19.0], [16.0, 12.0, 19.5], [21.0, 10.5, 20.0], [32.0, 10.5, 20.0],
	[35.0, 11.5, 19.5], [36.5, 9.0, 19.0], [39.5, 9.0, 19.0], [41.0, 11.5, 18.8], [46.0, 12.5, 18.5], [52.0, 13.5, 18.5],
	[54.5, 15.0, 18.0]]

static func _prof(x: float) -> Vector2:
	for i in CROC_KEYS.size() - 1:
		var a: Array = CROC_KEYS[i]
		var b: Array = CROC_KEYS[i + 1]
		if x >= a[0] and x < b[0]:
			var t: float = (x - a[0]) / (b[0] - a[0])
			return Vector2(lerpf(a[1], b[1], t), lerpf(a[2], b[2], t))
	return Vector2(-1, -1)

## Crocodile basking on the bank, facing right: scute ridge, pale belly line, jaw line with teeth.
static func _croc() -> Dictionary:
	var c := Px.img(60, 28)
	var gy := 21
	for lx in [17, 32]:
		Px.rect(c, lx + 3, 16, 3, 4, CROC[0])
		Px.rect(c, lx + 3, 20, 5, 1, CROC[0])
	for x in range(1, 55):
		var pr := _prof(x + 0.5)
		if pr.x < 0.0:
			continue
		for y in range(floori(pr.x), ceili(pr.y)):
			var f := (y + 0.5 - pr.x) / (pr.y - pr.x)
			var ti := 3 if f < 0.28 else (2 if f < 0.62 else 1)
			if ti == 2 and (x + y * 2) % 5 == 0:
				ti = 1
			var col: Color = CROC[ti]
			if y == ceili(pr.y) - 1 and x > 12:
				col = REED[2]
			c.set_pixel(x, y, col)
	for x in range(6, 35, 3):
		var top := floori(_prof(x + 0.5).x)
		Px.put(c, x, top - 1, CROC[3])
		Px.put(c, x + 1, top - 1, CROC[4])
		Px.put(c, x + 1, top, CROC[3])
	for lx in [18, 33]:
		Px.rect(c, lx, 16, 3, 5, CROC[2])
		Px.rect(c, lx, 16, 1, 5, CROC[3])
		Px.rect(c, lx - 1, 20, 6, 1, CROC[1])
	Px.line(c, 39, 17, 53, 17, P.INK_SOFT)
	for tx in [42, 46, 50]:
		Px.put(c, tx, 16, P.WHITE)
	Px.put(c, 37, 10, P.BRASS[3])
	Px.put(c, 38, 10, P.INK)
	Px.put(c, 52, 14, CROC[0])
	var t := Plants._finish(c, Vector2i(27, gy), 0)
	t["sh"] = [24.0, 4.0, 0.0, 0.0]
	return t

## The same croc gliding, facing right: a long flat head (eye bump, nostril knob) and a ridged back of
## scute teeth break the water line; the body is a dark stepped shape under the surface, pale ripple
## ticks either side (painted after the outline, never inked).
static func _croc_swim() -> Dictionary:
	var c := Px.img(60, 22)
	var wl := 12
	var parts: Array = []
	for x in range(31, 54):
		var hg := 2
		if x >= 33 and x <= 37:
			hg = 4 if x >= 34 and x <= 36 else 3
		elif x >= 49 and x <= 51:
			hg = 3
		elif x > 51:
			hg = 1
		parts.append([x, hg])
	for x in range(9, 29):
		parts.append([x, (3 if x % 3 == 0 else 2) if x < 24 else (2 if x % 3 == 0 else 1)])
	for x in range(3, 7):
		parts.append([x, 1])
	for pt: Array in parts:
		var x: int = pt[0]
		var hg: int = pt[1]
		for y in range(wl - hg + 1, wl + 1):
			c.set_pixel(x, y, CROC[3] if y == wl - hg + 1 else (CROC[2] if y < wl else CROC[1]))
		if hg >= 3 and x < 29:
			c.set_pixel(x, wl - hg + 1, CROC[4])
	Px.put(c, 34, wl - 2, P.BRASS[3])
	Px.put(c, 35, wl - 2, P.INK)
	Px.put(c, 50, wl - 1, CROC[0])
	Px.line(c, 38, wl, 52, wl, P.INK_SOFT)
	Plants._outline(c)
	var sub := Color(MURK[0].r, MURK[0].g, MURK[0].b, 0.5)
	for y in range(wl + 2, wl + 7):
		for x in range(3, 52):
			var nx := (x + 0.5 - 27.0) / 24.0
			var ny := (y + 0.5 - (wl + 3.5)) / 3.0
			if nx * nx + ny * ny <= 1.0 and c.get_pixel(x, y).a < 0.5:
				c.set_pixel(x, y, sub)
	for rp: Array in [[0, wl + 1], [55, wl + 1], [27, wl + 1], [29, wl], [56, wl - 1], [1, wl - 1]]:
		for k in 3:
			var rx: int = rp[0] + k
			var ry: int = rp[1]
			if rx < 60 and c.get_pixel(rx, ry).a < 0.5:
				c.set_pixel(rx, ry, MURK[4])
	return {"img": c, "origin": Vector2i(30, wl + 3)}

## Frog sitting on a lily pad, facing right: big eye bump, wide mouth line, pale throat, folded haunch.
static func _frog() -> Dictionary:
	var im := Px.img(28, 22)
	var L := Px.img(28, 22)
	Px.shaded_ellipse(L, 12.0, 13.5, 7.0, 4.8, FROG, 1, 3)
	Chars._layer_on(im, L)
	L = Px.img(28, 22)
	Px.shaded_ellipse(L, 9.0, 15.5, 4.2, 3.3, FROG, 1, 3)
	Px.rect(L, 8, 18, 7, 2, FROG[1])
	Px.rect(L, 8, 18, 2, 1, FROG[2])
	Chars._layer_on(im, L)
	L = Px.img(28, 22)
	Px.shaded_ellipse(L, 18.0, 12.0, 4.8, 3.6, FROG, 1, 3)
	Px.shaded_ellipse(L, 17.0, 8.6, 2.5, 2.3, FROG, 2, 3)
	Chars._layer_on(im, L)
	Px.rect(im, 16, 8, 2, 2, P.BRASS[3])
	Px.rect(im, 17, 8, 1, 2, P.INK)
	Px.line(im, 19, 13, 22, 13, FROG[0])
	Px.rect(im, 18, 14, 4, 1, P.CANVAS[3])
	Px.rect(im, 18, 15, 2, 4, FROG[2])
	Px.rect(im, 18, 18, 4, 1, FROG[1])
	for sp in [[9, 11], [12, 10], [7, 14], [13, 13]]:
		Px.put(im, sp[0], sp[1], FROG[0])
	Chars._ink(im)
	return {"img": im, "origin": Vector2i(13, 19)}

## Low fog bank for the "over" layer: a lumpy band in three stepped alpha tiers, hard pixel edges.
static func _fog(v: int, sd: int) -> Dictionary:
	var w := 112 if v == 0 else 80
	var h := 20 if v == 0 else 15
	var c := Px.img(w, h)
	var tiers := [0.14, 0.24, 0.34]
	for x in w:
		var u := (x + 0.5) / w * 2.0 - 1.0
		var env := clampf(1.0 - pow(absf(u), 4.0), 0.0, 1.0)
		var lump := Px.noise(x, 0, sd, 9.0) * 0.6 + Px.noise(x, 3, sd + 1, 4.0) * 0.4
		var th := env * (h - 3) * (0.35 + 0.5 * lump)
		var bot := h - 1 - roundi(env * 2.0 * Px.noise(x, 7, sd + 2, 6.0))
		var top := roundi(bot - th)
		for y in range(top, bot + 1):
			var depth := (y - top) / maxf(th, 1.0)
			var k := 0 if (depth < 0.25 or th < 4.0) else (1 if (depth < 0.6 or th < 9.0) else 2)
			c.set_pixel(x, y, Color(FOG.r, FOG.g, FOG.b, tiers[k]))
	return {"img": c, "origin": Vector2i(w / 2, h - 1)}

# --- Grounds (64x64 tileable, terrain.gd's _base / _scatter / _wput) ------------------------------

## Jungle floor: dark leaf litter (brown, rust and green leaves over shade), twigs, moss tufts.
static func _g_soil(sd: int) -> Image:
	var s := JUNGLE_SOIL
	var im := Terrain._base(sd, [s[1], s[2], s[2], s[3]], [0.2, 0.5, 0.84], 9.0)
	Terrain._scatter(im, sd + 4, 5, 0.8, func(m: Image, x: int, y: int, h: int) -> void:
		var c: Color = [s[3], s[4], P.LEAF_AUTUMN[2], JUNGLE_MOSS[3], s[3], P.LEAF_AUTUMN[1]][h % 6]
		Terrain._wput(m, x, y, c); Terrain._wput(m, x + 1, y, c); Terrain._wput(m, x + 2, y + (h >> 4) % 2, c)
		Terrain._wput(m, x, y + 1, s[0]); Terrain._wput(m, x + 1, y + 1, s[1]))
	Terrain._scatter(im, sd + 9, 11, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		var dir := 1 if h % 2 == 0 else -1
		for i in 4 + h % 4:
			Terrain._wput(m, x + i, y + dir * (i >> 1), s[0])
			Terrain._wput(m, x + i, y - 1 + dir * (i >> 1), s[4] if i % 3 == 0 else s[3]))
	Terrain._scatter(im, sd + 13, 13, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		var g := JUNGLE_MOSS
		Terrain._wput(m, x, y, g[4]); Terrain._wput(m, x + 1, y, g[3]); Terrain._wput(m, x - 1, y + 1, g[2])
		Terrain._wput(m, x, y + 1, g[3]); Terrain._wput(m, x + 1, y + 1, g[2]); Terrain._wput(m, x, y + 2, g[1]))
	return im

## Mossy clearing: deep teal-green moss carpet, tiny fern rosettes, rare blossoms.
static func _g_moss(sd: int) -> Image:
	var g := JUNGLE_MOSS
	var im := Terrain._base(sd, [g[1], g[2], g[2], g[3]], [0.22, 0.5, 0.8], 9.0)
	# moss cushions: lit cap, body, a dark undercut (reads as a carpet of little mounds)
	Terrain._scatter(im, sd + 4, 5, 0.85, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x - 1, y, g[3]); Terrain._wput(m, x, y, g[4]); Terrain._wput(m, x + 1, y, g[4] if h % 2 == 0 else g[3])
		Terrain._wput(m, x - 1, y + 1, g[2]); Terrain._wput(m, x, y + 1, g[3]); Terrain._wput(m, x + 1, y + 1, g[2])
		Terrain._wput(m, x, y + 2, g[0]); Terrain._wput(m, x + 1, y + 2, g[1]))
	Terrain._scatter(im, sd, 12, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, g[4]); Terrain._wput(m, x - 2, y + 1, g[3]); Terrain._wput(m, x + 2, y + 1, g[3])
		Terrain._wput(m, x - 1, y + 1, g[2]); Terrain._wput(m, x + 1, y + 1, g[2]); Terrain._wput(m, x, y + 1, g[1])
		Terrain._wput(m, x - 1, y + 2, g[1]); Terrain._wput(m, x + 1, y + 2, g[1]))
	Terrain._scatter(im, sd + 9, 16, 0.3, func(m: Image, x: int, y: int, h: int) -> void:
		var c: Color = [P.FLOWER[0], P.FLOWER[1], P.FLOWER[3]][h % 3]
		Terrain._wput(m, x, y, c); Terrain._wput(m, x, y + 1, g[1]))
	return im

## Clear stream water (the shader adds shallows, foam and glints).
static func _g_water(sd: int, w: Array) -> Image:
	var im := Terrain._base(sd, [w[1], w[2], w[2], w[2]], [0.3, 0.55, 0.9], 16.0)
	Terrain._scatter(im, sd, 10, 0.8, func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 4 + h % 4
		for i in ln:
			Terrain._wput(m, x + i, y, w[3] if i > 0 and i < ln - 1 else w[2])
			Terrain._wput(m, x + i + 1, y + 1, w[1]))
	return im

## Swamp mud: olive-brown with wet puddles (shaded far rim, lit near rim, a sky glint), clods, grass bits.
static func _g_mud(sd: int) -> Image:
	var d := MUD
	var im := Terrain._base(sd, [d[1], d[2], d[2], d[3]], [0.17, 0.55, 0.82], 10.0)
	Terrain._scatter(im, sd, 6, 0.65, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, d[4] if h % 3 == 0 else d[3]); Terrain._wput(m, x + 1, y, d[3])
		Terrain._wput(m, x, y + 1, d[0]); Terrain._wput(m, x + 1, y + 1, d[1]))
	Terrain._scatter(im, sd + 3, 16, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		var pw := 4 + h % 3
		for i in pw:
			Terrain._wput(m, x + i, y, MURK[1])
			Terrain._wput(m, x + i, y + 1, MURK[2] if i > 0 and i < pw - 1 else d[1])
		Terrain._wput(m, x + 1, y, MURK[4]); Terrain._wput(m, x + 2, y, MURK[3])
		for i in range(1, pw - 1):
			Terrain._wput(m, x + i, y - 1, d[0])
			Terrain._wput(m, x + i, y + 2, d[4]))
	Terrain._scatter(im, sd + 8, 12, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, MARSH[3]); Terrain._wput(m, x + 1, y - 1, MARSH[4]); Terrain._wput(m, x + 1, y, MARSH[2]))
	return im

## Marsh: olive tussock grass with green and straw blades, small wet spots.
static func _g_marsh(sd: int) -> Image:
	var g := MARSH
	var im := Terrain._base(sd, [g[1], g[2], g[2], g[3]], [0.16, 0.5, 0.86], 9.0)
	Terrain._scatter(im, sd + 4, 5, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, g[3]); Terrain._wput(m, x + 1, y, g[3])
		Terrain._wput(m, x - 1, y + 1, g[1]); Terrain._wput(m, x, y + 1, g[2]); Terrain._wput(m, x + 1, y + 1, g[1]))
	Terrain._scatter(im, sd, 9, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		var hi: Color = REED[4] if h % 3 == 0 else g[4]
		var lo: Color = REED[2] if h % 3 == 0 else g[3]
		Terrain._wput(m, x, y, hi); Terrain._wput(m, x + 2, y + 1, lo); Terrain._wput(m, x, y + 1, lo)
		Terrain._wput(m, x + 1, y + 2, g[0]); Terrain._wput(m, x, y + 2, g[1]); Terrain._wput(m, x + 2, y + 2, g[1]))
	Terrain._scatter(im, sd + 7, 16, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, MURK[2]); Terrain._wput(m, x + 1, y, MURK[3]); Terrain._wput(m, x + 2, y, MURK[2])
		Terrain._wput(m, x + 1, y + 1, MURK[1]))
	return im

## Murky swamp water: dark slow ripples and duckweed specks.
static func _g_murk(sd: int) -> Image:
	var w := MURK
	var im := Terrain._base(sd, [w[1], w[2], w[2], w[2]], [0.16, 0.5, 0.85], 14.0)
	Terrain._scatter(im, sd, 11, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		var ln := 4 + h % 3
		for i in ln:
			Terrain._wput(m, x + i, y, w[3] if i > 0 and i < ln - 1 else w[2])
			Terrain._wput(m, x + i + 1, y + 1, w[0]))
	Terrain._scatter(im, sd + 5, 4, 0.35, func(m: Image, x: int, y: int, h: int) -> void:
		Terrain._wput(m, x, y, MARSH[4] if h % 4 == 0 else MARSH[3])
		Terrain._wput(m, x + 1, y, MARSH[3] if h % 3 == 0 else w[2]))
	return im

## Flooded paddy: pale sky-lit standing water (lighter than the pond murk), long sky reflections, a
## dark mud seam under each rice row (tile-local y 7/15/23/31: the rice feet stand on it).
static func _g_paddy(sd: int) -> Image:
	var w := PADDY
	var im := Terrain._base(sd, [w[1], w[2], w[2], w[1]], [0.25, 0.6, 0.88], 14.0)
	Terrain._scatter(im, sd, 8, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		for i in 3 + h % 4:
			Terrain._wput(m, x + i, y, w[3] if i > 0 else w[2]))
	for y in range(7, Terrain.N, 8):
		for x in Terrain.N:
			Terrain._wput(im, x, y, MUD[2] if Px.rand01(x, y, sd) > 0.3 else w[0])
	return im

# --- Panels ---------------------------------------------------------------------------------------

static func panels() -> Array:
	return [_jungle(), _swamp(), _bamboo()]

## One crop sprite per tile of `ch` (rows y % 3 == 2 young, the rest ripe), skipping nothing.
static func _crops(m: Array, ch: String, ripe: String, young: String, foot_dy: int, out: Array) -> void:
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if m[y][x] == ch:
				out.append([young if y % 3 == 2 else ripe, x * Hub.TILE + 16, y * Hub.TILE + foot_dy, false, ch == "F"])

static func _jungle() -> Dictionary:
	var g := {
		"j": ["jungle_soil", 7.0, 5.0, 5.0, JUNGLE_SOIL[0]],
		".": ["jungle_moss", 6.0, 6.0, 5.0, JUNGLE_MOSS[0]],
		"F": ["farmland", 5.0, 2.0, 1.0, P.FARMLAND[0]],
		"m": ["jungle_mud", 4.0, 3.0, 3.0, JUNGLE_MUD[0]],
		"r": ["jungle_stone", 3.0, 4.0, 3.0, JUNGLE_STONE[0]],
		"~": ["jungle_water", 0.0, 0.0, 0.0, JUNGLE_WATER[0]],
		"l": ["jungle_litter", 7.5, 5.0, 5.0, JUNGLE_LITTER[0]],
		"b": ["jungle_beach", 2.0, 3.0, 2.0, JUNGLE_BEACH[0]],
		"R": ["jungle_reef", 1.0, 2.0, 2.0, JUNGLE_LAGOON[0]],
	}
	var m := Hub.grid("j")
	for b: Array in [[6.0, 25.0, 4.0, 3.0], [26.0, 5.0, 3.5, 3.0], [8.0, 7.0, 3.0, 2.5], [27.0, 31.0, 3.0, 2.5], [10.0, 32.0, 3.0, 2.0]]:
		Hub.blob(m, b[0], b[1], b[2], b[3], ".", 40 + int(b[0]), 0.35)
	for b: Array in [[14.0, 3.0, 3.5, 2.5], [29.0, 13.0, 3.0, 2.2], [4.0, 20.0, 2.8, 1.6]]:
		Hub.blob(m, b[0], b[1], b[2], b[3], "l", 60 + int(b[0]), 0.35)
	Hub.blob(m, 4.0, 15.0, 2.2, 1.6, "r", 7, 0.3)
	Hub.blob(m, 28.5, 22.0, 2.0, 1.5, "r", 8, 0.3)
	Hub.fill_rect(m, 6, 24, 8, 26, "F")
	# a winding stream from the top edge to the bottom edge, muddy banks
	for y in Hub.MAP_H:
		var sc := 22.0 + 2.0 * sin(y * 0.3) if y < 22 else 19.0 + 2.2 * sin((y - 22) * 0.3)
		var hw := 1.3 + 0.7 * Px.noise(0, y, 12, 3.0)
		for x in Hub.MAP_W:
			var dd := absf(x + 0.5 - sc)
			if dd < hw:
				Hub.put(m, x, y, "~")
			elif dd < hw + 1.2 and Hub.at(m, x, y) != "~":
				Hub.put(m, x, y, "m")
	# the coast: white beach, reef shallows, then the sea (the stream keeps its mouth open)
	for x in Hub.MAP_W:
		var shore := 32.6 + 1.2 * sin(x * 0.45)
		for y in Hub.MAP_H:
			if y >= shore:
				Hub.put(m, x, y, "R" if y < shore + 1.5 and Px.noise(x, y, 31, 3.0) > 0.45 else "~")
			elif y >= shore - 2.0 and Hub.at(m, x, y) != "~":
				Hub.put(m, x, y, "b")
	# the hand-laid clearing (cols 12..19, rows 14..21 = the 2x view)
	Hub.stamp(m, 11, 12, [
		"jjjjjjjjjj",
		"jjjjjjjjjj",
		"jjjjjjjjjm",
		"jjjjjjjjjm",
		"jjjj....jm",
		"jjjjj...mm",
		"jj.....m~~",
		"j.FFF..m~~",
		"j.FFF.m~~~",
		"j.FFFmm~~~",
		"jj..m~~~~~",
	])
	var o: Array = []
	var jt := "bio/jungle/"
	Hub.scatter(m, "j", [jt + "tree0", jt + "tree0", jt + "tree1", jt + "tree2", jt + "tree3"], 0.6, 21, o, true, Rect2i(360, 420, 300, 492))
	Hub.scatter(m, "m", [jt + "tree2"], 0.22, 22, o, true, Rect2i(360, 420, 300, 492))
	Hub.scatter(m, "j.", [jt + "fern0", jt + "fern1"], 0.3, 23, o, true, Hub.VIEW_2X, 24, 8)
	Hub.scatter(m, "r", [jt + "rock", jt + "rock_basalt"], 0.4, 24, o, false, Rect2i(0, 416, 224, 128))
	Hub.scatter(m, "b", [jt + "tree2"], 0.25, 25, o, true)
	Hub.scatter(m, "l", [jt + "fern0", jt + "fern1"], 0.2, 26, o, true)
	for t in [["tree0", 12.3, 16.2, true], ["tree3", 14.6, 17.7, false], ["tree1", 16.9, 16.0, false],
			["tree0", 18.7, 16.4, true], ["tree2", 19.35, 17.7, false], ["tree0", 11.6, 21.5, true]]:
		o.append(Hub.obj(jt + t[0], t[1], t[2], t[3], true))
	for f in [["fern1", 15.4, 17.0], ["fern0", 12.9, 17.5], ["fern0", 18.3, 17.3], ["fern1", 12.7, 21.0],
			["fern0", 16.4, 21.3], ["fern0", 14.2, 22.0]]:
		o.append(Hub.obj(jt + f[0], f[1], f[2], int(f[1] * 10.0) % 2 == 0, true))
	o.append(Hub.obj(jt + "rock", 17.5, 17.15))
	o.append(Hub.obj(jt + "macaw", 16.45, 18.85))
	o.append(Hub.obj("shadow/m", 16.45, 18.85))
	_crops(m, "F", jt + "banana_ripe", jt + "banana_young", 28, o)
	# production set, outside the 2x view: the full iron deposit stages on the west outcrop, basalt by the
	# east rocks, a second tapir on the beach and the panther resting; the band under the clearing (inside
	# the 1x view, kept clear of scattered trees down to row 27) gets an iron outcrop and the panther
	# stalking the tapir at the water, then a cocoa row with basalt on the stream bank
	for i in 4:
		o.append(Hub.obj(jt + "iron/%d" % i, 2.5 + 2.0 * (i % 2), 14.5 + 2.0 * (i >> 1)))
		o.append(Hub.obj(jt + "cocoa/%d" % i, [12.0, 13.3, 14.6, 15.9][i], 24.7, false, true))
	o.append(Hub.obj(jt + "iron/0", 12.6, 22.9))
	o.append(Hub.obj(jt + "rock_basalt", 17.3, 24.8))
	o.append(Hub.obj(jt + "rock_basalt", 27.3, 22.5))
	o.append(Hub.obj(jt + "tapir/idle", 17.5, 23.3))
	o.append(Hub.obj(jt + "tapir/walk", 25.0, 30.6, true))
	o.append(Hub.obj(jt + "panther/walk", 14.5, 23.2))
	o.append(Hub.obj(jt + "panther/idle", 29.4, 21.8, true))
	# rain sheets over the 1x view (8 x 10 tiles of 64 px around FOCUS)
	var over: Array = []
	for i in 80:
		over.append([jt + "rain", 256 + (i % 8) * 64, 256 + (i >> 3) * 64, 0.55])
	return {"id": "jungle", "title": "Jungle", "tag": "start planet", "grounds": g, "water": "~",
		"shallow": JUNGLE_WATER[3], "foam": Color("#e2f5df"), "rain": 0.3, "map": Hub.rows(m), "objects": o,
		"over": over}

static func _swamp() -> Dictionary:
	# the paddy sits LOW (priority under the mud): the mud bunds spill over its edge and shade it
	var g := {
		"g": ["swamp_marsh", 6.0, 6.0, 5.0, MARSH[0]],
		"m": ["swamp_mud", 4.0, 3.0, 3.0, MUD[0]],
		"P": ["swamp_paddy", 2.5, 2.0, 1.0, MUD[0]],
		"~": ["swamp_water", 0.0, 0.0, 0.0, MURK[0]],
		"c": ["swamp_coast", 3.0, 4.0, 4.0, MUD[0]],
		"b": ["swamp_peat", 5.0, 3.0, 3.0, PEAT[0]],
		"l": ["swamp_lily", 1.0, 1.0, 2.0, MURK[0]],
	}
	var m := Hub.grid("g")
	# a mangrove coast along the top edge: open water, then a band of tidal mud
	for x in Hub.MAP_W:
		var dep := 1 + int(Px.noise(x, 0, 71, 4.0) * 2.0)
		for y in dep:
			Hub.put(m, x, y, "~")
		for y in range(dep, dep + 2):
			if Hub.at(m, x, y) == "g":
				Hub.put(m, x, y, "c")
	var ponds :=[[7.0, 8.0, 5.0, 3.5], [25.0, 8.0, 4.5, 4.0], [7.0, 28.0, 4.5, 3.2], [24.0, 28.0, 5.5, 4.0], [18.0, 16.0, 5.0, 4.5]]
	for b: Array in ponds:
		Hub.blob(m, b[0], b[1], b[2] + 1.8, b[3] + 1.6, "m", 50 + int(b[0]), 0.4)
	for b: Array in ponds:
		Hub.blob(m, b[0], b[1], b[2], b[3], "~", 60 + int(b[1]), 0.45)
	for pd: Array in [[26, 17, 29, 20], [2, 17, 5, 19]]:
		Hub.fill_rect(m, pd[0] - 1, pd[1] - 1, pd[2] + 1, pd[3] + 1, "m")
		Hub.fill_rect(m, pd[0], pd[1], pd[2], pd[3], "P")
	# a nursery paddy showing the four rice stages left to right ("Q" until _crops has run, then "P")
	Hub.fill_rect(m, 13, 4, 18, 8, "m")
	Hub.fill_rect(m, 14, 5, 17, 7, "Q")
	Hub.blob(m, 5.5, 27.5, 2.6, 1.8, "l", 73, 0.35, "~")
	Hub.blob(m, 3.5, 14.5, 3.0, 1.6, "b", 76, 0.35, "g")
	Hub.blob(m, 26.5, 34.2, 4.0, 1.6, "b", 77, 0.35, "g")
	# the hand-laid pond: a wobbly shore with a bay, a point and a little island; the paddy ringed by bunds
	Hub.stamp(m, 11, 12, [
		"ggggggmmmg",
		"gggggmm~~m",
		"ggggmm~~~~",
		"gggmm~~m~~",
		"ggmm~~~~~~",
		"mmmmm~~~m~",
		"mPPPmm~~~~",
		"mPPPm~~~~m",
		"mPPPmmm~~m",
		"mmmmmgmm~m",
		"gggggggmmm",
	])
	var o: Array = []
	var sw := "bio/swamp/"
	var trees := Rect2i(360, 420, 300, 390)
	Hub.scatter(m, "g", [sw + "willow"], 0.08, 31, o, true, trees)
	Hub.scatter(m, "~", [sw + "mangrove"], 0.05, 32, o, true, trees)
	Hub.scatter(m, "m", [sw + "reeds0", sw + "reeds1", sw + "cattail"], 0.45, 33, o, true)
	Hub.scatter(m, "g", [sw + "reeds0"], 0.12, 34, o, true)
	Hub.scatter(m, "~", [sw + "lily0", sw + "lily1", sw + "lily2"], 0.3, 35, o, false, Hub.VIEW_2X, 18, 6)
	Hub.scatter(m, "m", [sw + "bog_iron"], 0.03, 36, o)
	Hub.scatter(m, "c", [sw + "mangrove", sw + "mangrove_young"], 0.22, 37, o, true, trees)
	Hub.scatter(m, "g", [sw + "willow_young"], 0.04, 38, o, true, trees)
	Hub.scatter(m, "l", [sw + "lily0", sw + "lily1", sw + "lily2"], 0.2, 39, o, false, Hub.VIEW_2X, 18, 6)
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if Hub.at(m, x, y) == "b" and Px.rand01(x, y, 74) < 0.35:
				o.append([sw + "peat/%d" % (Px.hash3(x, y, 75) % 4), x * Hub.TILE + 16, y * Hub.TILE + 16, false, false])
	o.append(Hub.obj(sw + "willow", 13.2, 16.4))
	o.append(Hub.obj(sw + "mangrove", 19.35, 16.8, true, true))
	o.append(Hub.obj(sw + "bog_iron", 16.6, 21.4))
	o.append(Hub.obj(sw + "croc", 17.25, 20.75))
	o.append(Hub.obj(sw + "croc_swim", 17.4, 17.75))
	for e in [["lily0", 16.4, 15.6], ["lily1", 16.6, 17.4], ["lily2", 18.3, 18.45], ["lily0", 16.9, 16.3],
			["lily1", 18.45, 19.45], ["lily2", 17.8, 14.5]]:
		o.append(Hub.obj(sw + e[0], e[1], e[2]))
	o.append(Hub.obj(sw + "frog", 16.9, 16.32))
	for e in [["reeds1", 14.5, 15.8], ["cattail", 15.5, 18.9], ["reeds0", 16.3, 19.8], ["cattail", 19.6, 20.2],
			["reeds1", 18.5, 15.75], ["reeds1", 18.9, 21.4], ["reeds0", 15.6, 21.6], ["cattail", 19.1, 17.6]]:
		o.append(Hub.obj(sw + e[0], e[1], e[2], int(e[1] * 10.0) % 2 == 0, true))
	_crops(m, "P", sw + "rice_ripe", sw + "rice_young", 31, o)
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if Hub.at(m, x, y) == "Q":
				Hub.put(m, x, y, "P")
				o.append([sw + "rice/%d" % clampi(x - 14, 0, 3), x * Hub.TILE + 16, y * Hub.TILE + 31, false, false])
	var over: Array = [[sw + "fog0", 600, 530, 1.0], [sw + "fog1", 610, 690, 1.0],
		[sw + "fog0", 230, 270, 1.0], [sw + "fog1", 790, 260, 1.0], [sw + "fog0", 760, 905, 1.0], [sw + "fog1", 220, 905, 1.0]]
	over.append([sw + "fog/drift", 470, 1010, 1.0])
	over.append([sw + "fog/drift", 860, 600, 1.0])
	o.append(Hub.obj(sw + "croc_swim", 24.0, 28.4, true))
	# wildlife: capybaras grazing and walking the marsh, a croc hauling out of the south-east pond
	o.append(Hub.obj(sw + "capybara/walk", 13.0, 21.85))
	o.append(Hub.obj(sw + "capybara/walk", 8.5, 21.0, true))
	o.append(Hub.obj(sw + "capybara/idle", 4.0, 22.0))
	o.append(Hub.obj(sw + "capybara/idle", 28.0, 15.6, true))
	o.append(Hub.obj(sw + "croc/walk", 20.5, 24.4, true))
	o.append(Hub.obj(sw + "croc/idle", 9.5, 31.8))
	return {"id": "swamp", "title": "Swamp", "tag": "start planet", "grounds": g, "water": "~",
		"shallow": Color("#5f9c7e"), "foam": Color("#cfdca6"), "nomirror": ["cliff", "farmland", "swamp_paddy"],
		"map": Hub.rows(m), "objects": o, "over": over}

# ==================================================================================================
# CURATED RAMP VARIANTS (shared by the three biomes). The BIO-VIEW bake applies a planet's palette slot
# by ramp remap (zero runtime cost); variant 0 of every channel is always the sample's look, and a
# ramp never leaves its biome's curated set (no free hue jitter, ever).
#   ramps(biome) -> {"fixed": [ramp or Color, ...],               colours that never vary
#                    "foliage": [v0, v1, ...], "ground": [...], "water": [...]}
#       vN = {"name": String, "<RAMP>": [Color, ...], ...}; every vN has v0's keys with ramps of the same
#       length (tone i of the base ramp -> tone i of the variant ramp). 3-4 variants per channel.
#   variant_count(biome, channel), variant_map(biome, {"foliage": i, "ground": i, "water": i}) -> rgb24 ->
#   Color, recolour(im, map) -> Image, palette(biome) -> rgb24 set of every colour the biome may draw,
#   owns(biome, name): sprite "bio/<biome>/...", swatch "ground/<biome>_..." or ground layer "<biome>_...".
# ==================================================================================================
const BIOMES := ["jungle", "swamp", "bamboo"]
const CHANNELS := ["foliage", "ground", "water"]
## Temperate ramps the sample's wet sprites borrow (bark, stone, bunches, the macaw's perch...).
const SAMPLE_FIXED := [P.BARK, P.BERRY, P.BRASS, P.CANVAS, P.FARMLAND, P.FLOWER, P.LEAF_AUTUMN, P.LEATHER,
	P.PLANK, P.SHEEP_FACE, P.STONE, P.WATER, P.WHEAT, P.WOOD, P.WOOL]

static func ramps(biome: String) -> Dictionary:
	match biome:
		"jungle":
			return _jungle_ramps()
		"swamp":
			return _swamp_ramps()
		"bamboo":
			return _bamboo_ramps()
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
# BIOMES_CONTRACT.md section 8 art-recipe interface (origin/lane/bio-core b0a60fb): grounds(b), variants(b),
# build_variant(s, seed, b, pal). Biome ids and kinds are Biomes'; sim/biomes/biomes.gd is not on this
# branch yet, so they are literals here (Biomes.JUNGLE 3, SWAMP 4, BAMBOO 12; Biomes.Kind 0-7).
# ==================================================================================================
const ArtSet = preload("res://game/art/art_set.gd")
const IDS := {3: "jungle", 4: "swamp", 12: "bamboo"}
enum { K_OPEN, K_FOREST, K_ROCK, K_SHORE, K_WATER, K_HIGH, K_ICE, K_SPARE }

## Biomes.key(b) for the wet ids ("" for any other id).
static func key(b: int) -> String:
	return IDS.get(b, "")

## Biomes.Kind -> [ground layer, priority, spread, wobble, edge Color] (terrain_material look() row) for
## the kinds this biome restyles; a missing kind uses slot 0's look.
static func grounds(b: int) -> Dictionary:
	match key(b):
		"jungle":
			return _jungle_grounds()
		"swamp":
			return _swamp_grounds()
		"bamboo":
			return _bamboo_grounds()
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

# ==================================================================================================
# JUNGLE production (sub-lane jungle: edit only between this banner and the SWAMP banner, plus the
# existing jungle functions above and _jungle())
# ==================================================================================================

## v0 jungle ramps added for production (dark -> light). Ground channel: litter, beach, mud, stone.
## Water channel: lagoon. Fixed (never recoloured): coral, cocoa, rain, tapir, panther, iron.
const JUNGLE_LITTER := [Color("#3b2226"), Color("#6a3a2c"), Color("#97602f"), Color("#c08a3e"), Color("#e0b65e")]
const JUNGLE_BEACH := [Color("#8a8790"), Color("#b3ab9e"), Color("#d6cbb2"), Color("#ece2c8"), Color("#fbf5e4")]
const JUNGLE_MUD := [Color("#2b1a22"), Color("#47272a"), Color("#683a31"), Color("#8c553f"), Color("#b17a52")]
const JUNGLE_STONE := [Color("#1b2027"), Color("#2b3338"), Color("#414b4b"), Color("#5d6a62"), Color("#8a9883")]
const JUNGLE_LAGOON := [Color("#1a5566"), Color("#227a84"), Color("#33a09c"), Color("#5ec3b2"), Color("#a6e8d4")]
const JUNGLE_CORAL := [Color("#5a2338"), Color("#a3404c"), Color("#e0705f"), Color("#ffb08a")]
const JUNGLE_COCOA := [Color("#3e1c24"), Color("#6e2c2a"), Color("#a2482e"), Color("#d27a3a"), Color("#f0b25a")]
const JUNGLE_RAIN := [Color("#7fa9b8"), Color("#b9dbe0"), Color("#eaf6f4")]
const JUNGLE_TAPIR := [Color("#1f1a2b"), Color("#33304a"), Color("#4d4b66"), Color("#6f6f88")]
const JUNGLE_PANTHER := [Color("#2a2240"), Color("#3b3358"), Color("#544c75"), Color("#7a76a0")]
const JUNGLE_IRON := [Color("#5a2420"), Color("#94402a"), Color("#c8683a"), Color("#eea05a")]

## Walk gait tables (6 frames, from the sheep): leg pairs a/b step dx and lift, body bob, head bob.
const JW_ADX := [2, 1, -1, -2, -1, 1]
const JW_ALIFT := [0, 0, 0, 0, 1, 1]
const JW_BDX := [-2, -1, 1, 2, 1, -1]
const JW_BLIFT := [0, 1, 1, 0, 0, 0]
const JW_BOB := [0, -1, 0, 0, -1, 0]
const JW_HBOB := [0, 0, -1, 0, 0, -1]

## Iron deposit chunks per depletion stage: [cx, ground y, rx, ry] (drawn sorted back to front).
const JI_STAGES := [
	[[16.0, 24.0, 8.0, 7.5], [7.5, 26.0, 4.0, 3.5], [24.5, 26.0, 4.5, 4.0], [20.0, 28.0, 3.0, 2.5]],
	[[16.0, 24.0, 7.5, 6.5], [7.5, 26.0, 4.0, 3.5], [24.5, 26.0, 4.0, 3.5]],
	[[15.0, 25.0, 6.0, 5.0], [22.5, 27.0, 3.5, 3.0]],
	[[11.0, 27.0, 2.5, 2.0], [16.0, 26.0, 3.0, 2.5], [21.0, 27.5, 2.5, 2.0], [18.0, 29.0, 1.8, 1.5]],
]

static func _build_jungle_more(s, seed: int) -> void:
	s.add_ground("jungle_litter", _jg_litter(seed + 41))
	s.add_ground("jungle_beach", _jg_beach(seed + 42))
	s.add_ground("jungle_mud", _jg_mud(seed + 43))
	s.add_ground("jungle_reef", _jg_reef(seed + 44))
	s.add_ground("jungle_stone", _jg_stone(seed + 45))
	var j := "bio/jungle/"
	_add(s, j + "rock_basalt", _j_basalt(seed + 46))
	for i in 4:
		s.add(j + "iron/%d" % i, _j_iron(i, seed + 47), Vector2i(16, 16))
		_add(s, j + "cocoa/%d" % i, _j_cocoa(i, seed + 48))
	var tw: Array = []
	var ti: Array = []
	var pw: Array = []
	var pd: Array = []
	for f in 6:
		tw.append(_j_tapir(f, true))
		ti.append(_j_tapir(f, false))
		pw.append(_j_panther(f, true))
		pd.append(_j_panther(f, false))
	s.add_anim(j + "tapir/walk", tw, 10.0, true, Vector2i(24, 30))
	s.add_anim(j + "tapir/idle", ti, 5.0, true, Vector2i(24, 30))
	s.add_anim(j + "panther/walk", pw, 10.0, true, Vector2i(26, 26))
	s.add_anim(j + "panther/idle", pd, 5.0, true, Vector2i(26, 26))
	# shadows sit under the anim names (the panel tools place "<name>.shadow" automatically)
	var ts := Plants._shadow_sprite(14.0, 3.5, 0.0, 0.0)
	var ps := Plants._shadow_sprite(14.0, 3.0, 1.0, 0.0)
	for a in ["walk", "idle"]:
		s.add(j + "tapir/%s.shadow" % a, ts["img"], ts["origin"])
		s.add(j + "panther/%s.shadow" % a, ps["img"], ps["origin"])
	var rain: Array = []
	for f in 6:
		rain.append(_j_rain(f, seed + 49))
	s.add_anim(j + "rain", rain, 10.0, true, Vector2i(0, 0))

## Variant ramp from a space-separated hex list (variant tables only; v0 ramps stay literal consts).
static func _jhex(s: String) -> Array:
	var out: Array = []
	for h in s.split(" "):
		out.append(Color("#" + h))
	return out

# --- jungle grounds (64x64, tileable: every write wraps) ------------------------------------------

## One fallen leaf (wrapped): a pointed paddle split by its midrib, the half facing the top-left light lit,
## a 1 px drop shadow under it. `dk` drops every tone by that many steps (older, browner leaves).
static func _jg_leaf(m: Image, x: int, y: int, h: int, ramp: Array, dk: int) -> void:
	var ang := float(h % 628) / 100.0
	var ln := 7.0 + float((h >> 4) % 5)
	var hw := 2.5 + float((h >> 8) % 3) * 0.5
	var ax := cos(ang)
	var ay := sin(ang)
	var r := int(ln * 0.5) + 2
	for k in 2:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var u := (dx * ax + dy * ay) / (ln * 0.5)
				var v := -dx * ay + dy * ax
				if absf(u) > 1.0:
					continue
				var wd := hw * sqrt(1.0 - u * u) * (1.0 - 0.35 * maxf(u, 0.0))
				if absf(v) > wd:
					continue
				if k == 0:
					Terrain._wput(m, x + dx + 1, y + dy + 1, JUNGLE_SOIL[0])
					continue
				var i := 2
				if absf(v) < 0.5:
					i = 1
				elif v * (ay - ax) > 0.0:
					i = 4 if absf(v) > wd - 1.0 else 3
				elif absf(v) > wd - 1.0:
					i = 1
				var c: Color = ramp[clampi(i - dk, 0, ramp.size() - 1)]
				Terrain._wput(m, x + dx, y + dy, c)

## Scatter fallen leaves on a jittered grid (litter tones; every `fresh`-th one a green moss-toned leaf).
static func _jg_leaves(im: Image, sd: int, step: int, chance: float, fresh: int) -> void:
	for gy in range(0, Terrain.N, step):
		for gx in range(0, Terrain.N, step):
			if Px.rand01(gx, gy, sd) > chance:
				continue
			var h := Px.hash3(gx, gy, sd + 3)
			var x := gx + Px.hash3(gx, gy, sd + 1) % step
			var y := gy + Px.hash3(gx, gy, sd + 2) % step
			if fresh > 0 and h % fresh == 0:
				_jg_leaf(im, x, y, h, JUNGLE_MOSS, 0)
			else:
				_jg_leaf(im, x, y, h, JUNGLE_LITTER, 1 if h % 3 == 0 else 0)

## Leaf litter: the rainforest floor, a deep drift of rust and amber leaves, a few fresh green ones, twigs.
static func _jg_litter(sd: int) -> Image:
	var s := JUNGLE_LITTER
	var im := Terrain._base(sd, [s[0], s[1], s[1], s[2]], [0.25, 0.5, 0.8], 8.0)
	_jg_leaves(im, sd + 5, 8, 0.85, 7)
	_jg_leaves(im, sd + 6, 11, 0.6, 0)
	Terrain._scatter(im, sd + 9, 13, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		var dir := 1 if h % 2 == 0 else -1
		for i in 4 + h % 4:
			Terrain._wput(m, x + i, y + dir * (i >> 1), JUNGLE_SOIL[0])
			Terrain._wput(m, x + i, y - 1 + dir * (i >> 1), JUNGLE_SOIL[4] if i % 3 == 0 else JUNGLE_SOIL[3]))
	return im

## White coral beach: bright sand, wind ripples (shadowed trough, lit crest), shells, coral crumbs, pebbles,
## crab holes and a few sparkles.
static func _jg_beach(sd: int) -> Image:
	var b := JUNGLE_BEACH
	var im := Terrain._base(sd, [b[2], b[2], b[3], b[4]], [0.18, 0.42, 0.8], 12.0)
	Terrain._scatter(im, sd + 4, 9, 0.7, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 5 + h % 6
		for i in n:
			var yy := y - roundi(sin(float(i) / float(n) * PI))
			Terrain._wput(m, x + i, yy, b[2])
			Terrain._wput(m, x + i, yy - 1, b[4]))
	Terrain._scatter(im, sd + 7, 10, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		var k := h % 10
		if k == 0 or k == 5:
			Terrain._wput(m, x, y, P.WHITE); Terrain._wput(m, x + 1, y, b[2])
			Terrain._wput(m, x - 1, y + 1, P.WHITE); Terrain._wput(m, x, y + 1, b[2]); Terrain._wput(m, x + 1, y + 1, P.WHITE)
			Terrain._wput(m, x - 1, y + 2, b[1]); Terrain._wput(m, x, y + 2, b[1]); Terrain._wput(m, x + 1, y + 2, b[1])
		elif k == 1:
			Terrain._wput(m, x, y, JUNGLE_CORAL[3]); Terrain._wput(m, x - 1, y + 1, JUNGLE_CORAL[2])
			Terrain._wput(m, x + 1, y + 1, JUNGLE_CORAL[2]); Terrain._wput(m, x, y + 1, JUNGLE_CORAL[1])
			Terrain._wput(m, x, y + 2, b[1]); Terrain._wput(m, x + 1, y + 2, b[1])
		elif k == 2 or k == 6:
			Terrain._wput(m, x, y, b[4]); Terrain._wput(m, x + 1, y, b[1])
			Terrain._wput(m, x, y + 1, b[1]); Terrain._wput(m, x + 1, y + 1, b[0])
		elif k == 3 or k == 7:
			Terrain._wput(m, x, y, b[0]); Terrain._wput(m, x + 1, y, b[1]); Terrain._wput(m, x, y + 1, b[4])
			Terrain._wput(m, x + 3, y + 1, b[2]); Terrain._wput(m, x - 2, y, b[2])
		else:
			Terrain._wput(m, x, y, P.WHITE))
	return im

## Root mat: wet red-brown mud laced with surface roots, little rain puddles, a few fallen leaves.
static func _jg_mud(sd: int) -> Image:
	var d := JUNGLE_MUD
	var im := Terrain._base(sd, [d[1], d[2], d[2], d[3]], [0.25, 0.5, 0.82], 10.0)
	# puddles: dark bank on top, lit lip below, water with a glint
	Terrain._scatter(im, sd + 6, 21, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		var rx := 3 + h % 3
		var ry := 1 + (h >> 3) % 2
		for dy in range(-ry, ry + 1):
			var w := roundi(rx * sqrt(maxf(1.0 - pow(float(dy) / (ry + 0.5), 2.0), 0.0)))
			for dx in range(-w, w + 1):
				Terrain._wput(m, x + dx, y + dy, JUNGLE_WATER[1] if dy == -ry else JUNGLE_WATER[2])
			if dy == -ry:
				for dx in range(-w, w + 1):
					Terrain._wput(m, x + dx, y + dy - 1, d[0])
			if dy == ry:
				for dx in range(-w, w + 1):
					Terrain._wput(m, x + dx, y + dy + 1, d[4])
		Terrain._wput(m, x - rx + 2, y, JUNGLE_WATER[4]); Terrain._wput(m, x - rx + 3, y, JUNGLE_WATER[3]))
	# surface roots: wandering mostly-sideways walks, drawn as underside, top light, then body
	var roots: Array = []
	for r in 6:
		var x := float(Px.hash3(r, 1, sd) % Terrain.N)
		var y := float(Px.hash3(r, 2, sd) % Terrain.N)
		var base := 0.0 if r % 2 == 0 else PI
		var a := base + (Px.rand01(r, 3, sd) - 0.5) * 0.8
		var pts: Array = []
		for i in 20 + Px.hash3(r, 4, sd) % 20:
			pts.append(Vector2i(roundi(x), roundi(y)))
			a = clampf(a + (Px.rand01(r, i, sd + 9) - 0.5) * 0.6, base - 0.8, base + 0.8)
			x += cos(a)
			y += sin(a)
		roots.append(pts)
	for k in 3:
		for pts: Array in roots:
			for p: Vector2i in pts:
				if k == 0:
					Terrain._wput(im, p.x, p.y + 1, d[0])
				elif k == 1:
					Terrain._wput(im, p.x, p.y - 1, d[4])
				else:
					Terrain._wput(im, p.x, p.y, d[3])
	_jg_leaves(im, sd + 11, 16, 0.45, 0)
	return im

## Reef shallows: a bright lagoon floor (water channel) with pale sand patches, caustic light and coral heads.
static func _jg_reef(sd: int) -> Image:
	var l := JUNGLE_LAGOON
	var im := Terrain._base(sd, [l[1], l[2], l[2], l[3]], [0.25, 0.5, 0.8], 14.0)
	for y in Terrain.N:
		for x in Terrain.N:
			var n := Px.noise(x, y, sd + 3, 16.0, Terrain.N)
			if n > 0.76:
				im.set_pixel(x, y, l[4])
			elif n > 0.68:
				im.set_pixel(x, y, l[3])
	# caustics: thin wavy light lines
	Terrain._scatter(im, sd + 4, 10, 0.6, func(m: Image, x: int, y: int, h: int) -> void:
		var n := 4 + h % 5
		for i in n:
			Terrain._wput(m, x + i, y + roundi(sin(float(i + h % 7) * 0.9)), l[4]))
	# coral heads: shadow, shaded dome, polyp dots
	Terrain._scatter(im, sd + 8, 16, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		var rx := 2 + h % 2
		for dy in range(-2, 3):
			for dx in range(-rx, rx + 1):
				if dx * dx * 4 + dy * dy * rx * rx > rx * rx * 4:
					continue
				Terrain._wput(m, x + dx + 1, y + dy + 1, l[0])
		for dy in range(-2, 3):
			for dx in range(-rx, rx + 1):
				if dx * dx * 4 + dy * dy * rx * rx > rx * rx * 4:
					continue
				var t := 3 if dx + dy < -1 else (2 if dx + dy < 2 else 1)
				Terrain._wput(m, x + dx, y + dy, JUNGLE_CORAL[t])
		Terrain._wput(m, x + 1, y, JUNGLE_CORAL[1]); Terrain._wput(m, x - 1, y + 1, JUNGLE_CORAL[1]))
	return im

## Flagstone outcrop: dark wet stone broken into wrapped Voronoi plates, bevelled toward the light, moss
## creeping along some cracks.
static func _jg_stone(sd: int) -> Image:
	var st := JUNGLE_STONE
	var nn := Terrain.N
	var n := 5
	var cs := float(nn) / n
	var pts: Array = []
	for gy in n:
		for gx in n:
			pts.append(Vector2((gx + 0.2 + 0.6 * Px.rand01(gx, gy, sd)) * cs, (gy + 0.2 + 0.6 * Px.rand01(gx, gy, sd + 1)) * cs))
	var idx := PackedInt32Array()
	idx.resize(nn * nn)
	var gap := PackedFloat32Array()
	gap.resize(nn * nn)
	for y in nn:
		for x in nn:
			var cx := int(x / cs)
			var cy := int(y / cs)
			var d1 := 1e9
			var d2 := 1e9
			var best := 0
			for oy in range(-1, 2):
				for ox in range(-1, 2):
					var gx := cx + ox
					var gy := cy + oy
					var k := posmod(gy, n) * n + posmod(gx, n)
					var pk: Vector2 = pts[k]
					var q := Vector2(pk.x + (gx - posmod(gx, n)) * cs, pk.y + (gy - posmod(gy, n)) * cs)
					var dd := Vector2(x + 0.5, y + 0.5).distance_to(q)
					if dd < d1:
						d2 = d1
						d1 = dd
						best = k
					elif dd < d2:
						d2 = dd
			idx[y * nn + x] = best
			gap[y * nn + x] = d2 - d1
	var im := Px.img(nn, nn)
	for y in nn:
		for x in nn:
			var i := y * nn + x
			if gap[i] < 1.1:
				var mn := Px.noise(x, y, sd + 5, 8.0, nn)
				im.set_pixel(x, y, JUNGLE_MOSS[3] if mn > 0.7 else (JUNGLE_MOSS[2] if mn > 0.6 else st[0]))
				continue
			var bi := 2 + Px.hash3(idx[i], 0, sd + 7) % 2
			var t := bi
			if gap[posmod(y - 1, nn) * nn + x] < 1.1 or gap[y * nn + posmod(x - 1, nn)] < 1.1:
				t = mini(bi + 1, 4)
			elif gap[posmod(y + 1, nn) * nn + x] < 1.1 or gap[y * nn + posmod(x + 1, nn)] < 1.1:
				t = 1
			else:
				var mt := Px.noise(x, y, sd + 13, 6.0, nn)
				if mt > 0.74:
					t = mini(bi + 1, 4)
				elif mt < 0.22 or Px.hash3(x, y, sd + 11) % 23 == 0:
					t = bi - 1
			im.set_pixel(x, y, st[t])
	return im

# --- jungle sprites ------------------------------------------------------------------------------

## Basalt columns: hexagonal prisms (cap, lit left face, front face, shaded right face) stepping down to
## the viewer, moss on two caps, ferns at the foot.
static func _j_basalt(sd: int) -> Dictionary:
	var c := Px.img(48, 50)
	var st := JUNGLE_STONE
	# [cx, half width, cap y, ground y], back to front
	for col: Array in [[20.0, 6.0, 12, 36], [31.0, 6.5, 18, 37], [14.0, 5.5, 28, 41], [26.0, 6.0, 32, 43]]:
		var L := Px.img(48, 50)
		var cx: float = col[0]
		var hw: float = col[1]
		var ty: int = col[2]
		var gy: int = col[3]
		var jy := ty + 7 + Px.hash3(ty, gy, sd) % 6
		for y in range(ty, gy + 1):
			for x in range(roundi(cx - hw), roundi(cx + hw)):
				var u := (x + 0.5 - cx) / hw
				var f := 3 if u < -0.33 else (2 if u < 0.4 else 1)
				if y == jy or y == jy + 9:
					f -= 1
				L.set_pixel(x, y, st[f])
		var cap := 2.0
		var cy := float(ty)
		Px.poly(L, PackedVector2Array([Vector2(cx - hw, cy), Vector2(cx - hw * 0.5, cy - cap),
				Vector2(cx + hw * 0.5, cy - cap), Vector2(cx + hw, cy), Vector2(cx + hw * 0.5, cy + cap),
				Vector2(cx - hw * 0.5, cy + cap)]), st[4])
		Chars._seg(L, Vector2(cx - hw * 0.5, cy + cap), Vector2(cx + hw * 0.5 - 1.0, cy + cap), st[3])
		Chars._layer_on(c, L, st[0])
	# moss on the back and left caps (dark underside first, then the lit cushion)
	for mc: Array in [[19.0, 11.0, 4.5, 2.2], [13.5, 27.0, 3.5, 1.8]]:
		Plants._clump(c, mc[0] + 1.0, mc[1] + 1.0, mc[2], mc[3], JUNGLE_MOSS, 0.0, sd, JUNGLE_MOSS[1], true, 3.0)
		Plants._clump(c, mc[0], mc[1], mc[2], mc[3], JUNGLE_MOSS, 1.0, sd + 1, CLEAR, false, 3.0, 0.0)
	_frond(c, 10.0, 42.0, deg_to_rad(-150.0), 8.5, 3.0, 2.2, JUNGLE_FROND, 0, 2, sd)
	_frond(c, 10.0, 42.0, deg_to_rad(-110.0), 7.5, 2.0, 2.2, JUNGLE_FROND, 0, 2, sd + 1)
	_frond(c, 35.0, 43.0, deg_to_rad(-35.0), 8.0, 2.5, 2.0, JUNGLE_FROND, 0, 2, sd + 2)
	var t := Plants._finish(c, Vector2i(24, 43), 0)
	t["sh"] = [16.0, 5.0, 2.0, 0.0]
	return t

## Iron deposit (32x32, origin at the centre; 4 depletion stages): dark jungle stone shot with rust
## nodules, mossed over and fern-fringed while untouched, rubble when worked out.
static func _j_iron(st: int, sd: int) -> Image:
	var c := Px.img(32, 32)
	var chunks: Array = (JI_STAGES[st] as Array).duplicate()
	chunks.sort_custom(func(a: Array, b: Array) -> bool: return a[1] < b[1])
	for k in chunks.size():
		var ch: Array = chunks[k]
		var cx: float = ch[0]
		var gy: float = ch[1]
		var rx: float = ch[2]
		var ry: float = ch[3]
		var L := Px.img(32, 32)
		Plants._rock(L, cx, gy, rx, ry, sd + k * 7)
		_recolour(L, JUNGLE_STONE)
		var cy := gy - ry * 0.8
		for i in int(rx * ry * 0.3) + 1:
			var nx := roundi(cx + (Px.rand01(k, i, sd + 3) - 0.6) * rx * 1.4)
			var ny := roundi(cy + (Px.rand01(k, i, sd + 4) - 0.55) * ry * 1.4)
			var tone := 1 + Px.hash3(k, i, sd + 5) % 3
			Px.tint(L, nx, ny, JUNGLE_IRON[tone])
			Px.tint(L, nx + 1, ny, JUNGLE_IRON[tone - 1])
			Px.tint(L, nx, ny + 1, JUNGLE_IRON[0])
		Chars._layer_on(c, L, JUNGLE_STONE[0])
	if st < 2:
		var mc: Array = JI_STAGES[st][0]
		var mx: float = mc[0] - 2.0
		var my: float = mc[1] - mc[3] * 1.6
		Plants._clump(c, mx + 1.0, my + 1.0, 4.5, 1.8, JUNGLE_MOSS, 0.0, sd, JUNGLE_MOSS[1], true, 3.0)
		Plants._clump(c, mx, my, 4.5, 1.8, JUNGLE_MOSS, 1.0, sd + 1, CLEAR, false, 3.0, 0.0)
		_frond(c, 6.0, 29.0, deg_to_rad(-125.0), 5.5, 1.5, 1.6, JUNGLE_FROND, 0, 2, sd)
	Chars._ink(c)
	return c

## Cocoa tree crop (72x72, 4 stages): seedling, sapling, flowering tree with green pods, ripe tree hung
## with orange-red pods on the trunk (cauliflory) and under the crown.
static func _j_cocoa(st: int, sd: int) -> Dictionary:
	var c := Px.img(72, 72)
	var cx := 36.0
	var gy := 64
	if st == 0:
		Px.line(c, 36, gy, 36, gy - 7, JUNGLE_FROND[1])
		_frond(c, 36.0, gy - 6.0, deg_to_rad(-150.0), 6.0, 1.5, 2.2, JUNGLE_LEAF, 0, 0, sd)
		_frond(c, 36.0, gy - 6.0, deg_to_rad(-30.0), 6.0, 1.5, 2.2, JUNGLE_LEAF, 0, 0, sd + 1)
		_frond(c, 36.0, gy - 7.0, deg_to_rad(-95.0), 5.0, 0.5, 2.0, JUNGLE_LEAF, 1, 0, sd + 2)
		return Plants._finish(c, Vector2i(36, gy), Plants.SWAY_M)
	if st == 1:
		Plants._trunk(c, cx, gy - 16, gy, 1.5, 2.5, 0.0, sd, gy - 12)
		for i in 6:
			var a: float = [-160.0, -20.0, -130.0, -50.0, -100.0, -75.0][i]
			var y0 := gy - 10.0 - i * 1.2
			_frond(c, cx, y0, deg_to_rad(a), 8.0 + (i % 2), 2.5, 2.6, JUNGLE_LEAF, 1 if i > 3 else 0, 0, sd + i)
		var t1 := Plants._finish(c, Vector2i(36, gy), Plants.SWAY_M)
		t1["sh"] = [7.0, 2.5, 1.0, 0.0]
		return t1
	var ripe := st == 3
	var hw := 16.0 if ripe else 13.0
	var hh := 10.0 if ripe else 8.0
	var cy := float(gy) - (34.0 if ripe else 28.0)
	var wt := 4.0 if ripe else 3.0
	Plants._trunk(c, cx, int(cy), gy, wt, wt * 1.5, 0.0, sd, int(cy + hh * 0.6) + 4)
	_leafy_crown(c, cx, cy, hw, hh, sd)
	var L := Px.img(72, 72)
	if ripe:
		for pd: Array in [[-3.5, gy - 12.0], [3.5, gy - 17.0], [-3.0, gy - 22.0], [7.0, cy + 9.0], [-9.0, cy + 8.0]]:
			var px: float = cx + pd[0]
			var py: float = pd[1]
			Px.shaded_ellipse(L, px, py, 1.6, 2.8, JUNGLE_COCOA, 1, 4)
	else:
		for pd: Array in [[-2.5, gy - 11.0], [2.5, gy - 16.0], [6.0, cy + 7.0]]:
			Px.shaded_ellipse(L, cx + pd[0], pd[1], 1.2, 2.0, JUNGLE_LEAF_HI, 0, 3)
		for fl: Array in [[-1, gy - 8], [1, gy - 14], [-1, gy - 19], [2, gy - 21]]:
			c.set_pixel(int(cx) + fl[0], fl[1], P.FLOWER[1])
	Chars._layer_on(c, L, JUNGLE_COCOA[0] if ripe else JUNGLE_LEAF[0])
	var t := Plants._finish(c, Vector2i(36, gy), Plants.SWAY_M)
	t["sh"] = [hw * 0.8, hw * 0.3, hw * 0.25, 1.0]
	return t

## One leg column (top..bot, w px) with a lit left column and a forward foot; far legs one tone darker.
static func _j_leg(L: Image, x: int, top: int, bot: int, w: int, ramp: Array, far: bool) -> void:
	var d := 0 if far else 1
	Px.rect(L, x, top, w, bot - top + 1, ramp[d])
	Px.rect(L, x, top, 1, bot - top + 1, ramp[d + 1])
	Px.rect(L, x, bot, w + 1, 1, ramp[d])

## The 4 legs of a walker on two layers (far pair darker), gait pairs [a, b, b, a] from the sheep tables.
static func _j_legs(far: Image, near: Image, lx: Array, top: int, bot: int, w: int, ramp: Array,
		f: int, walk: bool) -> void:
	for i in 4:
		var pa := i == 0 or i == 3
		var dx := 0
		var lift := 0
		if walk:
			dx = JW_ADX[f] if pa else JW_BDX[f]
			lift = JW_ALIFT[f] if pa else JW_BLIFT[f]
		var x: int = lx[i]
		_j_leg(far if i < 2 else near, x + dx, top, bot - lift, w, ramp, i < 2)

## Malayan tapir facing right (48x34 cell, origin (24, 30)): black fore- and hindquarters, a pale saddle,
## a high round rump and a drooping trunk-snout. walk: 6 frames; idle: the snout sways, an ear flicks.
static func _j_tapir(f: int, walk: bool) -> Image:
	var t := JUNGLE_TAPIR
	var by: int = JW_BOB[f] if walk else 0
	var hb: int = JW_HBOB[f] if walk else 0
	var c := Px.img(48, 34)
	var far := Px.img(48, 34)
	var near := Px.img(48, 34)
	_j_legs(far, near, [15, 32, 12, 29], 22 + by, 30, 3, t, f, walk)
	var b := Px.img(48, 34)
	Px.ellipse(b, 21.0, 17.5 + by, 13.0, 7.0, t[2])
	Px.ellipse(b, 14.0, 16.0 + by, 8.0, 7.5, t[2])
	Px.ellipse(b, 31.0, 16.5 + by, 6.0, 6.0, t[2])
	var wb := b.duplicate() as Image
	Chars._shade_blob(b, 21.0, 14.5 + by, 15.0, 9.5, t, 0, 3, 0.4)
	Chars._shade_blob(wb, 21.0, 14.5 + by, 15.0, 9.5, P.WOOL, 0, 3, 0.4)
	for y in range(6, 26):
		for x in range(6, 32):
			if wb.get_pixel(x, y).a > 0.5 and x < 25.0 + (y - 17 - by) * 0.45 and y < 23 + by:
				b.set_pixel(x, y, wb.get_pixel(x, y))
	var hy := 15.0 + by + hb
	var tip: int = 0 if walk else [0, 1, 1, 0, -1, 0][f]
	var h := Px.img(48, 34)
	Px.ellipse(h, 37.0, hy, 6.0, 4.5, t[2])
	Chars._seg(h, Vector2(41.0, hy + 0.5), Vector2(44.0, hy + 2.5 + tip), t[2], 2)
	Chars._shade_blob(h, 37.0, hy - 1.5, 8.0, 6.0, t, 0, 3, 0.45)
	var ey := roundi(hy) - 7 + (1 if (not walk and f == 4) else 0)
	Px.rect(h, 33, ey, 2, 4, t[1])
	Px.rect(h, 33, ey, 2, 1, P.WOOL[2])
	h.set_pixel(39, roundi(hy) - 1, P.INK)
	Chars._layer_on(c, far, t[0])
	Chars._layer_on(c, b, t[0])
	Chars._layer_on(c, near, t[0])
	Chars._layer_on(c, h, t[0])
	Chars._ink(c)
	return c

## Black panther (melanistic jaguar) facing right (52x30 cell, origin (26, 26)): long low body with faint
## rosettes in the sheen, S-curved tail, amber eyes. walk: 6 frames; idle: tail sway, ear flick, blink.
static func _j_panther(f: int, walk: bool) -> Image:
	var p := JUNGLE_PANTHER
	var by: int = JW_BOB[f] if walk else 0
	var hb: int = JW_HBOB[f] if walk else 0
	var c := Px.img(52, 30)
	var tl := Px.img(52, 30)
	var sw: float = [0.0, 1.0, 2.0, 1.0, 0.0, -1.0][f]
	var prev := Vector2(13.0, 13.0 + by)
	for i in range(1, 9):
		var u := i / 8.0
		var q := Vector2(13.0 - 11.0 * u, 13.0 + by + 7.0 * sin(u * PI * 0.9) - (3.0 + sw) * u * u)
		Chars._seg(tl, prev, q, p[1], 2 if i < 7 else 1)
		prev = q
	var far := Px.img(52, 30)
	var near := Px.img(52, 30)
	_j_legs(far, near, [14, 32, 17, 35], 17 + by, 26, 2, p, f, walk)
	var b := Px.img(52, 30)
	Px.ellipse(b, 24.0, 15.0 + by, 12.0, 4.8, p[2])
	Px.ellipse(b, 15.5, 14.5 + by, 5.5, 5.0, p[2])
	Px.ellipse(b, 32.5, 14.0 + by, 5.0, 4.6, p[2])
	Px.ellipse(b, 36.5, 11.5 + by, 3.0, 3.0, p[2])
	Chars._shade_blob(b, 24.0, 12.5 + by, 15.0, 7.0, p, 0, 3, 0.45)
	for i in 16:
		var rx := 12 + Px.hash3(i, 0, 77) % 24
		var ry := 12 + by + Px.hash3(i, 1, 77) % 6
		var ok := true
		for o: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1)]:
			if not b.get_pixel(rx + o.x, ry + o.y).is_equal_approx(p[2]):
				ok = false
		if ok:
			b.set_pixel(rx, ry, p[1]); b.set_pixel(rx + 1, ry, p[1]); b.set_pixel(rx, ry + 1, p[1])
	var hy := 11.0 + by + hb
	var iy := roundi(hy)
	var h := Px.img(52, 30)
	Px.ellipse(h, 40.0, hy, 4.5, 3.8, p[2])
	Px.ellipse(h, 44.0, hy + 1.5, 2.6, 2.0, p[2])
	Chars._shade_blob(h, 40.5, hy - 1.0, 6.5, 5.0, p, 0, 3, 0.5)
	var ef := 1 if (not walk and f == 4) else 0
	h.set_pixel(37, iy - 3 + ef, p[1]); h.set_pixel(38, iy - 3 + ef, p[1]); h.set_pixel(37, iy - 4 + ef, p[1])
	h.set_pixel(40, iy - 4, p[2]); h.set_pixel(41, iy - 4, p[2]); h.set_pixel(40, iy - 5, p[3])
	h.set_pixel(42, iy - 1, p[1] if (not walk and f == 3) else P.BRASS[3])
	h.set_pixel(46, iy + 1, P.INK)
	Chars._layer_on(c, tl, p[0])
	Chars._layer_on(c, far, p[0])
	Chars._layer_on(c, b, p[0])
	Chars._layer_on(c, near, p[0])
	Chars._layer_on(c, h, p[0])
	Chars._ink(c)
	return c

## Rain sheet (64x64 tile, 6 frames, 10 fps; tiles and loops seamlessly): soft slanted streaks with a
## bright head and a fading tail, plus 2-frame splashes. Semi-transparent, drawn over everything.
static func _j_rain(f: int, sd: int) -> Image:
	var im := Px.img(64, 64)
	for i in 26:
		var x0 := Px.hash3(i, 0, sd) % 64
		var y0 := Px.hash3(i, 1, sd) % 64 + roundi(f * 128.0 / 6.0)
		var ln := 6 + Px.hash3(i, 2, sd) % 4
		for k in ln:
			var c: Color = Color(JUNGLE_RAIN[2], 0.75) if k >= ln - 2 else (Color(JUNGLE_RAIN[1], 0.45) if k >= (ln >> 1) else Color(JUNGLE_RAIN[0], 0.3))
			im.set_pixel(posmod(x0 + (k >> 2), 64), posmod(y0 + k, 64), c)
	for i in 8:
		var x := Px.hash3(i, 5, sd) % 64
		var y := Px.hash3(i, 6, sd) % 64
		var fs := Px.hash3(i, 7, sd) % 6
		if f == fs:
			im.set_pixel(posmod(x - 1, 64), posmod(y - 1, 64), Color(JUNGLE_RAIN[2], 0.6))
			im.set_pixel(posmod(x + 1, 64), posmod(y - 1, 64), Color(JUNGLE_RAIN[2], 0.6))
		elif f == (fs + 1) % 6:
			im.set_pixel(posmod(x - 2, 64), posmod(y - 1, 64), Color(JUNGLE_RAIN[1], 0.45))
			im.set_pixel(posmod(x + 2, 64), posmod(y - 1, 64), Color(JUNGLE_RAIN[1], 0.45))
			im.set_pixel(x, y, Color(JUNGLE_RAIN[1], 0.45))
	return im

## Contract grounds(JUNGLE): kind -> look row (see grounds()).
static func _jungle_grounds() -> Dictionary:
	return {
		K_OPEN: ["jungle_moss", 6.0, 6.0, 5.0, JUNGLE_MOSS[0]],
		K_FOREST: ["jungle_soil", 7.0, 5.0, 5.0, JUNGLE_SOIL[0]],
		K_WATER: ["jungle_water", 0.0, 0.0, 0.0, JUNGLE_WATER[0]],
		K_ROCK: ["jungle_stone", 3.0, 4.0, 3.0, JUNGLE_STONE[0]],
		K_SHORE: ["jungle_beach", 2.0, 3.0, 2.0, JUNGLE_BEACH[0]],
		K_HIGH: ["jungle_stone", 8.0, 3.0, 3.0, JUNGLE_STONE[0]],
	}

static func _jungle_ramps() -> Dictionary:
	return {
		"fixed": [MACAW, JUNGLE_CORAL, JUNGLE_COCOA, JUNGLE_RAIN, JUNGLE_TAPIR, JUNGLE_PANTHER, JUNGLE_IRON] + SAMPLE_FIXED,
		"foliage": [
			{"name": "emerald", "JUNGLE_LEAF": JUNGLE_LEAF, "JUNGLE_LEAF_HI": JUNGLE_LEAF_HI, "JUNGLE_FROND": JUNGLE_FROND},
			{"name": "teal cloud forest", "JUNGLE_LEAF": _jhex("0e2633 123f47 195a5a 26806f 5bae8a"),
				"JUNGLE_LEAF_HI": _jhex("26806f 4aa58a 86cca0 c8ead0"),
				"JUNGLE_FROND": _jhex("13373d 1a5a52 2c8566 58ad7c a6d8a0")},
			{"name": "olive monsoon", "JUNGLE_LEAF": _jhex("1f2a1c 33421f 4f5f22 748330 a9b04a"),
				"JUNGLE_LEAF_HI": _jhex("748330 98a83a c4cc55 ecea8e"),
				"JUNGLE_FROND": _jhex("2a361d 425222 647828 90a438 cdd66a")},
			{"name": "bronze flush", "JUNGLE_LEAF": _jhex("2a1a26 4a2630 6e3a34 9a5a3a c98a4a"),
				"JUNGLE_LEAF_HI": _jhex("9a5a3a c07c44 e2a85a f6d68a"),
				"JUNGLE_FROND": _jhex("311f28 55302f 7e4a36 aa7040 d8a65c")},
		],
		"ground": [
			{"name": "leaf litter", "JUNGLE_SOIL": JUNGLE_SOIL, "JUNGLE_MOSS": JUNGLE_MOSS, "JUNGLE_LITTER": JUNGLE_LITTER,
				"JUNGLE_BEACH": JUNGLE_BEACH, "JUNGLE_MUD": JUNGLE_MUD, "JUNGLE_STONE": JUNGLE_STONE},
			{"name": "golden coast", "JUNGLE_SOIL": _jhex("2c1d1c 43302a 5f4632 7f6240 a68652"),
				"JUNGLE_MOSS": _jhex("26402a 3a5e30 58803a 82a446 bccb66"),
				"JUNGLE_LITTER": _jhex("40281e 73462a a2702e cc9c40 ecc868"),
				"JUNGLE_BEACH": _jhex("8c6e52 b8925e dab878 efd498 fbecc0"),
				"JUNGLE_MUD": _jhex("30201c 523326 784c30 9c6c40 c49556"),
				"JUNGLE_STONE": _jhex("2a2228 463a3a 665648 8a7a5e b8a87e")},
			{"name": "red laterite", "JUNGLE_SOIL": _jhex("2a1520 45202a 662d2e 8a4034 b05e3e"),
				"JUNGLE_MOSS": _jhex("163830 1f5238 2e6e40 4e8e44 86b652"),
				"JUNGLE_LITTER": _jhex("3a1c22 64282a 92402e bc6236 e08c4a"),
				"JUNGLE_BEACH": _jhex("946c70 c0948e e0b8a8 f2d6c6 fdeee2"),
				"JUNGLE_MUD": _jhex("33161c 552226 7c332e a24c38 c87048"),
				"JUNGLE_STONE": _jhex("24171f 3d2a30 5a3e3e 7c5a50 a8806a")},
			{"name": "black volcanic", "JUNGLE_SOIL": _jhex("18171e 26242c 37343a 4c4848 6a6460"),
				"JUNGLE_MOSS": _jhex("14382e 1c5636 2a7a3c 4ea040 8ccc4e"),
				"JUNGLE_LITTER": _jhex("2a2024 48332e 6a4c36 8e6c44 b49258"),
				"JUNGLE_BEACH": _jhex("1e1e26 2e2e38 45454e 62626a 8e8c90"),
				"JUNGLE_MUD": _jhex("1c1a20 2e2a2e 443e3e 5e5652 7e766c"),
				"JUNGLE_STONE": _jhex("111318 1d2228 2e3538 465050 6e7a72")},
		],
		"water": [
			{"name": "jade", "JUNGLE_WATER": JUNGLE_WATER, "JUNGLE_LAGOON": JUNGLE_LAGOON},
			{"name": "turquoise", "JUNGLE_WATER": _jhex("0f3a52 135a70 1a7f8c 34a6a6 86dccc"),
				"JUNGLE_LAGOON": _jhex("137080 1a94a2 2cbcbc 62dcd0 b4f4ea")},
			{"name": "deep blue", "JUNGLE_WATER": _jhex("141c46 1a2e6a 22468e 3866b0 7ea4dc"),
				"JUNGLE_LAGOON": _jhex("1c3a82 2456a6 3478c4 5aa0dc a6d2f2")},
			{"name": "blackwater", "JUNGLE_WATER": _jhex("100c10 1c1416 2c1e1a 44302a 8a6e4a"),
				"JUNGLE_LAGOON": _jhex("2a1e18 42301e 5e4426 84663a c0a060")},
		],
	}

# ==================================================================================================
# SWAMP production (sub-lane swamp: edit only between this banner and the BAMBOO banner, plus the
# existing swamp functions above and _swamp())
# ==================================================================================================

## Capybara coat (warm brown, darkest -> lit back) and cut peat (black-brown bog turf).
const CAPY := [Color("#2c1a16"), Color("#4e2c1e"), Color("#7a4426"), Color("#a8653a"), Color("#cf9259")]
const PEAT := [Color("#1f1716"), Color("#2e211c"), Color("#412e23"), Color("#58402c"), Color("#735838")]
# Capybara side profile, facing right: [x, top, bottom] keys (rump -> barrel -> neck -> square snout).
const CAPY_KEYS := [[3.5, 15.0, 18.0], [5.0, 12.5, 20.0], [7.0, 11.0, 21.0], [10.0, 10.0, 21.5], [14.0, 10.0, 22.0],
	[18.0, 10.5, 22.0], [21.0, 11.0, 21.0], [23.0, 9.5, 19.5], [25.0, 8.5, 18.5], [28.0, 8.5, 18.0], [31.0, 9.5, 17.5],
	[33.0, 11.0, 17.0], [34.0, 12.0, 16.5]]
const CAPY_ORIGIN := Vector2i(18, 26)
const CROC_ORIGIN := Vector2i(27, 21)

static func _build_swamp_more(s, sd: int) -> void:
	var w := "bio/swamp/"
	s.add_ground("swamp_coast", _g_coast(sd + 280))
	s.add_ground("swamp_lily", _g_lily(sd + 281))
	s.add_ground("swamp_peat", _g_peat(sd + 282))
	_add(s, w + "willow_young", _willow(sd + 202, 18.0, 13.0, 68))
	_add(s, w + "mangrove_young", _mangrove(sd + 203, 0.62))
	# peat/0..3: a full drying stack -> cut down to one brick (32x32, origin = tile centre)
	var prx := [13.0, 13.0, 11.0, 8.0]
	for st in 4:
		s.add(w + "peat/%d" % st, _peat(st, sd + 290), Vector2i(16, 16))
		var psh := _sw_shadow(prx[st], 4.0, 1.0, 8.0)
		s.add(w + "peat/%d.shadow" % st, psh["img"], psh["origin"])
	# rice/0..3: seedlings, young (= rice_young), heading, ripe (= rice_ripe)
	for st in 4:
		var ri := _rice_stage(st, sd)
		s.add(w + "rice/%d" % st, ri, Vector2i(16, ri.get_height() - 1))
	# capybara (grazer): idle = graze-chew, ear flick, blink; walk = 6 frames at 10 fps
	var idle: Array = []
	var nod := [0, 0, 0, 1, 1, 0, 0, 0]
	for f in 8:
		idle.append(_capy_frame(0, nod[f], [[7, 0, 0, false], [10, 0, 0, true], [20, 0, 0, false], [23, 0, 0, true]],
			f == 7, f == 3 or f == 4, f == 5))
	s.add_anim(w + "capybara/idle", idle, 5.0, true, CAPY_ORIGIN)
	var walk: Array = []
	var adx := [1, 0, -1, -1, 0, 1]
	var alift := [0, 0, 0, 0, 1, 0]
	var bdx := [-1, 0, 1, 1, 0, -1]
	var blift := [0, 1, 0, 0, 0, 0]
	var bob := [0, -1, 0, 0, -1, 0]
	var hbob := [0, 0, -1, 0, 0, -1]
	for f in 6:
		walk.append(_capy_frame(bob[f], hbob[f], [[7, bdx[f], blift[f], false], [10, adx[f], alift[f], true],
			[20, adx[f], alift[f], false], [23, bdx[f], blift[f], true]], false, false, false))
	s.add_anim(w + "capybara/walk", walk, Chars.FPS, true, CAPY_ORIGIN)
	var csh := Plants._shadow_sprite(11.0, 3.5, 1.0, 0.0)
	for a in ["capybara/idle", "capybara/walk"]:
		s.add(w + a + ".shadow", (csh["img"] as Image).duplicate(), csh["origin"])
	# croc (predator): idle = tail twitch + blink on the bank; walk = belly-low high walk, diagonal leg pairs
	var cidle: Array = []
	var ctw := [0, 0, 0, -1, -1, 0, 0, 0]
	for f in 8:
		cidle.append(_croc_frame(0, ctw[f], f == 6, [[20, 0, 0, true], [35, 0, 0, true], [18, 0, 0, false], [33, 0, 0, false]]))
	s.add_anim(w + "croc/idle", cidle, 4.0, true, CROC_ORIGIN)
	var cwalk: Array = []
	var cbob := [0, -1, 0, 0, -1, 0]
	var wtw := [0, -1, -1, 0, 1, 1]
	var pdx := [2, 1, 0, -1, 0, 1]        # pair A: far hind (20) + near fore (33)
	var plift := [0, 0, 0, 0, 1, 1]
	var qdx := [-1, 0, 1, 2, 1, 0]        # pair B: near hind (18) + far fore (35)
	var qlift := [0, 1, 1, 0, 0, 0]
	for f in 6:
		cwalk.append(_croc_frame(-1 + cbob[f], wtw[f], false, [[20, pdx[f], plift[f], true], [35, qdx[f], qlift[f], true],
			[18, qdx[f], qlift[f], false], [33, pdx[f], plift[f], false]]))
	s.add_anim(w + "croc/walk", cwalk, Chars.FPS, true, CROC_ORIGIN)
	var ksh := Plants._shadow_sprite(24.0, 4.0, 0.0, 0.0)
	for a in ["croc/idle", "croc/walk"]:
		s.add(w + a + ".shadow", (ksh["img"] as Image).duplicate(), ksh["origin"])
	# fog/drift: a low bank rolling through itself (the noise scrolls one full period per loop)
	var fog: Array = []
	for f in 8:
		fog.append(_fog_drift(f, sd + 270))
	s.add_anim(w + "fog/drift", fog, 4.0, true, Vector2i(48, 39))

## Plants._shadow_sprite, but the canvas is padded (not the origin clamped) when the shadow sits dy px
## below the foot point.
static func _sw_shadow(rx: float, ry: float, dx: float, dy: float) -> Dictionary:
	var w := ceili(rx * 2.0) + 4
	var h0 := ceili(ry * 2.0) + 4
	var pad := maxi(ceili(dy), 0)
	var im := Px.img(w, h0 + pad)
	Px.ground_shadow(im, w / 2.0, h0 / 2.0 + pad, rx, ry)
	return {"img": im, "origin": Vector2i(roundi(w / 2.0 - dx), roundi(h0 / 2.0 + pad - dy))}

## Linear [x, top, bottom] profile lookup (as _prof, any key table).
static func _sw_prof(keys: Array, x: float) -> Vector2:
	for i in keys.size() - 1:
		var a: Array = keys[i]
		var b: Array = keys[i + 1]
		if x >= a[0] and x < b[0]:
			var t: float = (x - a[0]) / (b[0] - a[0])
			return Vector2(lerpf(a[1], b[1], t), lerpf(a[2], b[2], t))
	return Vector2(-1, -1)

static func _sw_ramp(hexes: String) -> Array:
	var r: Array = []
	for hx in hexes.split(" "):
		r.append(Color("#" + hx))
	return r

# --- peat --------------------------------------------------------------------------------------------

## Cut peat drying in a stack on the bog (the swamp's fuel deposit): stage 0 = full stack of six bricks,
## then 5, 3, and one brick with crumbs. Bricks are drawn back-to-front, one outline for the stack.
static func _peat(st: int, sd: int) -> Image:
	var c := Px.img(32, 32)
	var bricks := [[4, 25], [12, 25], [20, 25], [9, 20], [17, 20], [13, 15]]
	var keep := [[0, 1, 2, 3, 4, 5], [0, 1, 2, 3, 4], [0, 1, 3], [1]]
	for i: int in keep[st]:
		var b: Array = bricks[i]
		_peat_block(c, b[0], b[1], sd + i)
	if st == 3:
		for cr: Array in [[5, 24], [24, 25], [8, 25]]:
			Px.rect(c, cr[0], cr[1], 3, 1, PEAT[3])
			Px.rect(c, cr[0], cr[1] + 1, 3, 1, PEAT[1])
			Px.put(c, cr[0], cr[1], PEAT[4])
	Plants._outline(c)
	return c

## One brick, front face 8x5 with its foot row at by, seen from the front-left: a mossy top and a dark
## right side receding 3 px up-right, fibrous front face lit on its left edge.
static func _peat_block(c: Image, x: int, by: int, h: int) -> void:
	for k in range(1, 4):
		for y in range(by - 3 - k, by - k + 1):
			c.set_pixel(x + 7 + k, y, PEAT[0] if y == by - k else PEAT[1])
		for xx in range(x + k, x + 8 + k):
			var col: Color = PEAT[4]
			var r := Px.hash3(xx, k, h) % 7
			if r == 0 and xx != x + k:
				col = MARSH[3]
			elif r == 1:
				col = PEAT[3]
			c.set_pixel(xx, by - 4 - k, col)
	for y in range(by - 4, by + 1):
		for xx in range(x, x + 8):
			var col: Color = PEAT[2]
			if y == by - 4:
				col = PEAT[3]
			elif y == by or xx == x + 7:
				col = PEAT[1]
			elif xx == x:
				col = PEAT[3]
			else:
				var r := Px.hash3(xx, y, h) % 9
				if r == 0:
					col = PEAT[1]
				elif r == 1:
					col = PEAT[3]
				elif r == 2 and y < by - 1:
					col = PEAT[4]
			c.set_pixel(xx, y, col)

# --- rice stages -------------------------------------------------------------------------------------

## rice/0..3: 0 = seedlings just planted out, 1 = young (rice_young), 2 = heading (pale panicles just
## out of the boot), 3 = ripe (rice_ripe). Same 4x4 tuft grid and paddy glints as _rice.
static func _rice_stage(st: int, sd: int) -> Image:
	if st == 1:
		return _rice(false, sd + 230)
	if st == 3:
		return _rice(true, sd + 231)
	var im := Px.img(32, 30 if st == 0 else 38)
	var base := 5 if st == 0 else 13
	for row in 4:
		for k in 4:
			_rice_tuft(im, k * 8 + 2, base + row * 8, st, Px.hash3(sd + 232 + st, row, k))
	Plants._outline(im)
	for row in 4:
		for k in 4:
			for dx in [-1, 5]:
				var x: int = k * 8 + 2 + dx
				var y := base + row * 8
				if x >= 0 and x < 32 and im.get_pixel(x, y).a < 0.5:
					im.set_pixel(x, y, PADDY[3])
	return im

static func _rice_tuft(im: Image, x: int, by: int, st: int, h: int) -> void:
	if st == 0:
		Px.line(im, x + 1, by - 1, x, by - 2 - (h & 1), RICE[2])
		Px.line(im, x + 3, by - 1, x + 4, by - 3 + ((h >> 1) & 1), RICE[3])
		if h % 3 != 0:
			Px.line(im, x + 2, by - 1, x + 2, by - 3, RICE[3])
	else:
		var blades := [[0, 5], [2, 7 + (h & 1)], [4, 6 - ((h >> 1) & 1)]]
		for i in 3:
			var b: Array = blades[i]
			var bx: int = b[0]
			var tx: int = x + bx + (bx - 2) / 2
			var ty: int = by - int(b[1])
			Px.line(im, x + 1 + bx / 2, by, tx, ty, RICE[3 - i])
			if i == 1:
				Px.put(im, tx, ty, REED[4])
				Px.put(im, tx + 1, ty, REED[3])
				Px.put(im, tx + 1, ty + 1, REED[2])
	Px.rect(im, x + 1, by, 3, 1, RICE[0])

# --- croc idle / walk ----------------------------------------------------------------------------------

## One croc frame on the v0 croc's 60x28 canvas (ground y 21; idle frame 0 = the v0 croc uncropped):
## body raised -dy px, tail tip swung tw px, legs = [[lx, foot dx, lift, far], ...], blink shuts the eye.
static func _croc_frame(dy: int, tw: int, blink: bool, legs: Array) -> Image:
	var c := Px.img(60, 28)
	for l: Array in legs:
		if l[3]:
			_croc_leg(c, l[0], 16 + dy, l[1], l[2], true)
	for x in range(1, 55):
		var pr := _prof(x + 0.5)
		if pr.x < 0.0:
			continue
		var o := dy + roundi(tw * clampf((10.0 - x) / 6.0, 0.0, 1.0))
		for y in range(floori(pr.x), ceili(pr.y)):
			var f := (y + 0.5 - pr.x) / (pr.y - pr.x)
			var ti := 3 if f < 0.28 else (2 if f < 0.62 else 1)
			if ti == 2 and (x + y * 2) % 5 == 0:
				ti = 1
			var col: Color = CROC[ti]
			if y == ceili(pr.y) - 1 and x > 12:
				col = REED[2]
			c.set_pixel(x, y + o, col)
	for x in range(6, 35, 3):
		var top := floori(_prof(x + 0.5).x) + dy + roundi(tw * clampf((10.0 - x) / 6.0, 0.0, 1.0))
		Px.put(c, x, top - 1, CROC[3])
		Px.put(c, x + 1, top - 1, CROC[4])
		Px.put(c, x + 1, top, CROC[3])
	for l: Array in legs:
		if not l[3]:
			_croc_leg(c, l[0], 16 + dy, l[1], l[2], false)
	Px.line(c, 39, 17 + dy, 53, 17 + dy, P.INK_SOFT)
	for tx in [42, 46, 50]:
		Px.put(c, tx, 16 + dy, P.WHITE)
	Px.put(c, 37, 10 + dy, CROC[2] if blink else P.BRASS[3])
	Px.put(c, 38, 10 + dy, CROC[1] if blink else P.INK)
	Px.put(c, 52, 14 + dy, CROC[0])
	Plants._outline(c)
	return c

## A splayed croc leg from the body (top) to the foot row (20 - lift), the foot dx px fore/aft; the near
## legs are lit on their left edge, the far legs sit in shadow.
static func _croc_leg(c: Image, lx: int, top: int, dx: int, lift: int, far: bool) -> void:
	var bot := 20 - lift
	for y in range(top, bot):
		var ox := roundi(float(dx * (y - top)) / float(maxi(bot - top, 1)))
		if far:
			Px.rect(c, lx + ox, y, 3, 1, CROC[0])
		else:
			Px.rect(c, lx + ox, y, 3, 1, CROC[2])
			Px.put(c, lx + ox, y, CROC[3])
	if far:
		Px.rect(c, lx + dx, bot, 5, 1, CROC[0])
	else:
		Px.rect(c, lx + dx - 1, bot, 6, 1, CROC[1])

# --- capybara ------------------------------------------------------------------------------------------

## One capybara frame, 36x28, facing right, feet on row 25 (origin row 26 = the outline under the feet):
## body lifted by bob, head (x >= 23) nodded hy more; legs = [[x, foot dx, lift, far], ...].
static func _capy_frame(bob: int, hy: int, legs: Array, blink: bool, chew: bool, flick: bool) -> Image:
	var c := Px.img(36, 28)
	for l: Array in legs:
		if l[3]:
			_capy_leg(c, l[0], 19 + bob, l[1], l[2], true)
	for x in range(2, 35):
		var pr := _sw_prof(CAPY_KEYS, x + 0.5)
		if pr.x < 0.0:
			continue
		var o := bob + (hy if x >= 23 else 0)
		for y in range(floori(pr.x), ceili(pr.y)):
			var f := (y + 0.5 - pr.x) / (pr.y - pr.x)
			var ti := 3 if f < 0.22 else (2 if f < 0.62 else 1)
			if ti == 2 and (x * 3 + y * 5) % 7 == 0:
				ti = 1
			if f < 0.1 and x >= 8 and x <= 20:
				ti = 4
			if x >= 32:
				ti = maxi(ti - 1, 0)
			c.set_pixel(x, y + o, CAPY[ti])
	for l: Array in legs:
		if not l[3]:
			_capy_leg(c, l[0], 19 + bob, l[1], l[2], false)
	var ho := bob + hy
	for y in range(10, 16):
		_sw_tint(c, 23, y + ho, CAPY[1])
	for jx in range(24, 31):
		_sw_tint(c, jx, 15 + ho, CAPY[1])
	_sw_tint(c, 32, 13 + ho, CAPY[0])
	Px.put(c, 24, 7 + ho, CAPY[2])
	Px.put(c, 25, 7 + ho, CAPY[1])
	Px.put(c, 25 if flick else 24, 6 + ho, CAPY[2])
	Px.put(c, 27, 11 + ho, CAPY[1] if blink else P.INK)
	Px.put(c, 33, 13 + ho, CAPY[0])
	for mx in range(31 if chew else 30, 34):
		Px.put(c, mx, 16 + ho, P.INK_SOFT)
	Plants._outline(c)
	return c

static func _capy_leg(c: Image, x: int, top: int, dx: int, lift: int, far: bool) -> void:
	var bot := 25 - lift
	for y in range(top, bot):
		var ox := roundi(float(dx * (y - top)) / float(maxi(bot - top, 1)))
		Px.rect(c, x + ox, y, 3, 1, CAPY[0] if far else CAPY[1])
		Px.put(c, x + ox, y, CAPY[1] if far else CAPY[2])
	Px.rect(c, x + dx, bot, 3, 1, CAPY[0])

## Recolour a pixel only where the body is already drawn (keeps the silhouette and its outline unchanged).
static func _sw_tint(c: Image, x: int, y: int, col: Color) -> void:
	if x >= 0 and y >= 0 and x < c.get_width() and y < c.get_height() and c.get_pixel(x, y).a > 0.0:
		c.set_pixel(x, y, col)

# --- fog drift -----------------------------------------------------------------------------------------

## A low fog bank (96x40, origin bottom-centre): a fixed soft envelope with noise scrolling through it, in
## the v0 fog's three alpha tiers.
static func _fog_drift(f: int, sd: int) -> Image:
	var c := Px.img(96, 40)
	var tiers := [0.14, 0.24, 0.34]
	for y in 40:
		for x in 96:
			var u := (x + 0.5 - 48.0) / 46.0
			var v := (y + 0.5 - 26.0) / (22.0 if y < 26 else 12.0)
			var w := Px.noise(x + f * 12, y * 3.0, sd + 5, 8.0, 96)
			var e := 1.0 - (u * u + v * v) + 0.45 * (w - 0.5)
			if e <= 0.0:
				continue
			var a := e * (0.15 + 1.25 * Px.noise(x + f * 12, y * 1.6, sd, 12.0, 96))
			var k := 2 if a > 0.55 else (1 if a > 0.35 else (0 if a > 0.18 else -1))
			if k >= 0:
				c.set_pixel(x, y, Color(FOG.r, FOG.g, FOG.b, tiers[k]))
	return c

# --- grounds -------------------------------------------------------------------------------------------

## Mangrove coast (K_SHORE): tide-flat mud with shallow pools (dark bank above, lit lip below), prop-root
## arches, crab holes, shell specks.
static func _g_coast(sd: int) -> Image:
	var n := 64
	var d := MUD
	var im := Terrain._base(sd, [MURK[2], d[1], d[2], d[3]], [0.3, 0.45, 0.75], 11.0)
	var wet := PackedByteArray()
	wet.resize(n * n)
	var pk := rgb24(MURK[2])
	for y in n:
		for x in n:
			wet[y * n + x] = 1 if rgb24(im.get_pixel(x, y)) == pk else 0
	for y in n:
		for x in n:
			if wet[y * n + x] == 0:
				continue
			var up := posmod(y - 1, n)
			var dn := posmod(y + 1, n)
			if wet[up * n + x] == 0:
				im.set_pixel(x, y, MURK[1])
				im.set_pixel(x, up, d[0])
			elif Px.hash3(x, y, sd + 9) % 17 == 0 and wet[y * n + posmod(x + 1, n)] == 1:
				im.set_pixel(x, y, MURK[4])
				im.set_pixel(posmod(x + 1, n), y, MURK[3])
			if wet[dn * n + x] == 0:
				im.set_pixel(x, dn, d[4])
	for gy in range(0, n, 7):
		for gx in range(0, n, 7):
			var x := gx + Px.hash3(gx, gy, sd + 5) % 7
			var y := gy + Px.hash3(gx, gy, sd + 6) % 7
			if wet[posmod(y, n) * n + posmod(x, n)] == 1 or wet[posmod(y + 1, n) * n + posmod(x + 1, n)] == 1:
				continue
			var r := Px.rand01(gx, gy, sd + 4)
			if r < 0.3:
				# crab hole: dark burrow, a lit spoil lip under it
				Terrain._wput(im, x, y, d[0])
				Terrain._wput(im, x + 1, y, d[0])
				Terrain._wput(im, x, y + 1, d[3])
				Terrain._wput(im, x + 1, y + 1, d[4])
			elif r < 0.5:
				Terrain._wput(im, x, y, P.CANVAS[3] if Px.hash3(gx, gy, sd + 7) % 2 == 0 else P.CANVAS[2])
				Terrain._wput(im, x + 1, y, P.CANVAS[1])
			elif r < 0.65:
				# wet sheen streak
				for i in 4:
					Terrain._wput(im, x + i, y, d[4] if i == 1 else d[3])
	for gy in range(0, n, 21):
		for gx in range(0, n, 21):
			if Px.rand01(gx, gy, sd + 10) > 0.75:
				continue
			var x := gx + 2 + Px.hash3(gx, gy, sd + 11) % 12
			var y := gy + 2 + Px.hash3(gx, gy, sd + 12) % 14
			var aw := 5 + Px.hash3(gx, gy, sd + 13) % 3
			# a prop-root arch poking out of the mud: lit left, dark feet, shade under the span
			for i in range(1, aw - 1):
				Terrain._wput(im, x + i, y, P.BARK[2] if i * 2 < aw else P.BARK[1])
				Terrain._wput(im, x + i, y + 2, d[0])
			Terrain._wput(im, x + 1, y - 1, P.BARK[3])
			Terrain._wput(im, x, y + 1, P.BARK[2])
			Terrain._wput(im, x, y + 2, P.BARK[0])
			Terrain._wput(im, x + aw - 1, y + 1, P.BARK[1])
			Terrain._wput(im, x + aw - 1, y + 2, P.BARK[0])
	return im

## Lily murk (K_SPARE): the pond water carpeted with notched pads (lit top-left rim, dark under-shadow),
## a few pink blossoms.
static func _g_lily(sd: int) -> Image:
	var im := _g_murk(sd)
	for gy in range(0, 64, 16):
		for gx in range(0, 64, 16):
			if Px.rand01(gx, gy, sd + 1) > 0.9:
				continue
			var cx := gx + 4 + Px.hash3(gx, gy, sd + 2) % 9
			var cy := gy + 4 + Px.hash3(gx, gy, sd + 3) % 9
			_lily_pad(im, cx, cy, 3.0 + Px.rand01(gx, gy, sd + 4) * 1.4, Px.hash3(gx, gy, sd + 5), true)
	for gy in range(4, 64, 8):
		for gx in range(4, 64, 8):
			if Px.rand01(gx, gy, sd + 6) > 0.3:
				continue
			_lily_pad(im, gx + Px.hash3(gx, gy, sd + 7) % 5, gy + Px.hash3(gx, gy, sd + 8) % 5,
				1.6 + Px.rand01(gx, gy, sd + 9) * 0.6, Px.hash3(gx, gy, sd + 10), false)
	return im

static func _lily_pad(im: Image, cx: int, cy: int, r: float, h: int, notch: bool) -> void:
	var ang := (h % 8) * PI / 4.0
	var ux := cos(ang) if notch else 0.0
	var uy := sin(ang) if notch else 0.0
	var ri := ceili(r) + 1
	for dy in range(-ri, ri + 2):
		for dx in range(-ri, ri + 2):
			if _lily_in(dx - 1, dy - 1, r, ux, uy) and not _lily_in(dx, dy, r, ux, uy):
				Terrain._wput(im, cx + dx, cy + dy, MURK[0])
	for dy in range(-ri, ri + 1):
		for dx in range(-ri, ri + 1):
			if not _lily_in(dx, dy, r, ux, uy):
				continue
			var col: Color = LILY[2]
			if not _lily_in(dx - 1, dy, r, ux, uy) or not _lily_in(dx, dy - 1, r, ux, uy):
				col = LILY[3]
			elif not _lily_in(dx + 1, dy, r, ux, uy) or not _lily_in(dx, dy + 1, r, ux, uy):
				col = LILY[1]
			Terrain._wput(im, cx + dx, cy + dy, col)
	if notch and h % 4 == 0:
		Terrain._wput(im, cx - 1, cy - 1, P.FLOWER[1])
		Terrain._wput(im, cx, cy - 1, P.FLOWER[1])
		Terrain._wput(im, cx - 1, cy - 2, P.FLOWER[1])
		Terrain._wput(im, cx, cy - 2, P.FLOWER[3])

## Inside a pad of radius r (slightly flattened), minus a narrow notch wedge pointing along (ux, uy).
static func _lily_in(dx: int, dy: int, r: float, ux: float, uy: float) -> bool:
	if dx * dx + 1.25 * dy * dy > r * r:
		return false
	var l := sqrt(float(dx * dx + dy * dy))
	return l < 0.9 or (dx * ux + dy * uy) / l < 0.92

## Peat bog (K_ROCK, the deposit's ground): black-brown turf with fibre dashes, sphagnum cushions and a
## few water-filled cutting trenches (dark back wall, lit far lip).
static func _g_peat(sd: int) -> Image:
	var n := 64
	var im := Terrain._base(sd, [PEAT[1], PEAT[2], PEAT[2], PEAT[3]], [0.2, 0.5, 0.82], 9.0)
	for gy in range(0, n, 5):
		for gx in range(0, n, 5):
			if Px.rand01(gx, gy, sd + 1) > 0.55:
				continue
			var x := gx + Px.hash3(gx, gy, sd + 2) % 5
			var y := gy + Px.hash3(gx, gy, sd + 3) % 5
			var h := Px.hash3(gx, gy, sd + 4)
			for i in 2 + h % 2:
				Terrain._wput(im, x + i, y, PEAT[0] if h % 3 != 0 else PEAT[4])
	for gy in range(0, n, 13):
		for gx in range(0, n, 13):
			if Px.rand01(gx, gy, sd + 5) > 0.6:
				continue
			var cx := gx + 2 + Px.hash3(gx, gy, sd + 6) % 9
			var cy := gy + 2 + Px.hash3(gx, gy, sd + 7) % 9
			var r := 2.0 + Px.rand01(gx, gy, sd + 8) * 1.2
			for dy in range(-3, 5):
				for dx in range(-4, 5):
					var inn := dx * dx + 1.4 * dy * dy <= r * r
					if not inn:
						if dx * dx + 1.4 * (dy - 1) * (dy - 1) <= r * r:
							Terrain._wput(im, cx + dx, cy + dy, PEAT[0])
						continue
					var col: Color = MARSH[2]
					if dx * dx + 1.4 * (dy + 1) * (dy + 1) > r * r or dx + dy < -2:
						col = MARSH[3]
					if Px.hash3(cx + dx, cy + dy, sd + 9) % 7 == 0:
						col = MARSH[4]
					Terrain._wput(im, cx + dx, cy + dy, col)
	for gy in range(0, n, 32):
		for gx in range(0, n, 32):
			if Px.rand01(gx, gy, sd + 10) > 0.8:
				continue
			var x := gx + 3 + Px.hash3(gx, gy, sd + 11) % 12
			var y := gy + 4 + Px.hash3(gx, gy, sd + 12) % 18
			var tw := 8 + Px.hash3(gx, gy, sd + 13) % 5
			for i in tw:
				Terrain._wput(im, x + i, y, PEAT[0])
				Terrain._wput(im, x + i, y + 1, MURK[1] if i == 0 else MURK[2])
				Terrain._wput(im, x + i, y + 2, MURK[2])
				Terrain._wput(im, x + i, y + 3, PEAT[4] if i > 0 and i < tw - 1 else PEAT[3])
			Terrain._wput(im, x + 2, y + 2, MURK[3])
			Terrain._wput(im, x + 3, y + 2, MURK[4])
			Terrain._wput(im, x + tw - 3, y + 1, MURK[3])
	return im

## Contract grounds(SWAMP): kind -> look row (see grounds()).
static func _swamp_grounds() -> Dictionary:
	return {
		K_OPEN: ["swamp_marsh", 6.0, 6.0, 5.0, MARSH[0]],
		K_FOREST: ["swamp_mud", 4.0, 3.0, 3.0, MUD[0]],
		K_ROCK: ["swamp_peat", 5.0, 3.0, 3.0, PEAT[0]],
		K_SHORE: ["swamp_coast", 3.0, 4.0, 4.0, MUD[0]],
		K_WATER: ["swamp_water", 0.0, 0.0, 0.0, MURK[0]],
		K_SPARE: ["swamp_lily", 1.0, 1.0, 2.0, MURK[0]],
	}

## v0 of each channel is the approved sample look; the mangrove's leaf ramps (borrowed from the jungle)
## are swamp foliage here, so a variant re-leafs willow, mangrove, reeds and lilies together.
static func _swamp_ramps() -> Dictionary:
	return {
		"fixed": [RICE, FROG, CROC, BOG_IRON, RUST, FOG, CAPY, PEAT] + SAMPLE_FIXED,
		"foliage": [
			{"name": "willow", "WILLOW": WILLOW, "WILLOW_HI": WILLOW_HI, "LILY": LILY, "REED": REED, "MANGROVE": JUNGLE_LEAF, "MANGROVE_HI": JUNGLE_LEAF_HI},
			{"name": "grey-blue cypress", "WILLOW": _sw_ramp("1b2a33 2a4048 415b5e 627c78 94a99a"), "WILLOW_HI": _sw_ramp("415b5e 627c78 94a99a c9d3bd"), "LILY": _sw_ramp("17302f 26493f 3b6750 5f8a66"), "REED": _sw_ramp("33343a 4f5248 757560 a09d80 cfc8a8"), "MANGROVE": _sw_ramp("10232b 183839 24504a 3a6c5a 6c9a7c"), "MANGROVE_HI": _sw_ramp("3a6c5a 5a8c70 8bb592 c6dcb6")},
			{"name": "rusty autumn bog", "WILLOW": _sw_ramp("34202a 622e2c 9a4a2e c97636 eab055"), "WILLOW_HI": _sw_ramp("9a4a2e c97636 eab055 f8de8e"), "LILY": _sw_ramp("3a2a1c 62461f 8e6a26 bd9a38"), "REED": _sw_ramp("3e2c20 68482a 9a7034 c99c44 ecc872"), "MANGROVE": _sw_ramp("2c1a20 4e2628 7a3a2a a8582e d08a40"), "MANGROVE_HI": _sw_ramp("a8582e cc7c3a e8a852 f6d48c")},
			{"name": "teal mangrove lagoon", "WILLOW": _sw_ramp("0f2c34 134846 1a6a5c 2f8f72 6ec19a"), "WILLOW_HI": _sw_ramp("1a6a5c 2f8f72 6ec19a b4e6c4"), "LILY": _sw_ramp("0e3036 145048 1f765c 3ea07a"), "REED": _sw_ramp("23383a 36564e 4f7a64 78a280 b2cfa6"), "MANGROVE": _sw_ramp("0a2230 0e3a42 135a56 22806a 58b292"), "MANGROVE_HI": _sw_ramp("22806a 3fa680 7ccfa0 c2ecc8")},
		],
		"ground": [
			{"name": "peat mud", "MUD": MUD, "MARSH": MARSH},
			{"name": "grey cypress silt", "MUD": _sw_ramp("23242c 383c44 50565a 6c7470 929a8e"), "MARSH": _sw_ramp("2c3a34 44574a 5e745a 80936c adb88e")},
			{"name": "rusty autumn bog", "MUD": _sw_ramp("2e1c1e 4e2a26 72402e 985a38 bd7f4e"), "MARSH": _sw_ramp("4a3a1e 6e5a26 96802e bba23c dcc860")},
			{"name": "black peat sphagnum", "MUD": _sw_ramp("1e1a1c 322a28 4a3c34 66523f 87704f"), "MARSH": _sw_ramp("233c26 2f5c2c 487e30 74a83a b4d462")},
		],
		"water": [
			{"name": "murk", "MURK": MURK, "PADDY": PADDY},
			{"name": "black tannin bayou", "MURK": _sw_ramp("121614 1c2420 283428 3e4a34 8c8a5c"), "PADDY": _sw_ramp("4a4434 6a6248 8e8664 c4bc98")},
			{"name": "grey-blue cypress", "MURK": _sw_ramp("1a2433 24384a 33505e 4c6c78 8ea4aa"), "PADDY": _sw_ramp("4a6070 66808c 8aa2aa c2d2d2")},
			{"name": "teal mangrove lagoon", "MURK": _sw_ramp("0c3440 0e4f56 127068 2a9480 7ccab0"), "PADDY": _sw_ramp("2f7a78 46998e 6cbaa6 b0e2cc")},
		],
	}

# ==================================================================================================
# BAMBOO GROVE (sub-lane bamboo: edit only below this banner)
# ==================================================================================================


const BB_CULM := [Color("#1d3a2c"), Color("#2c5a36"), Color("#46803e"), Color("#74a84c"), Color("#b8d672")]
const BB_LEAF := [Color("#142e2c"), Color("#1e4a38"), Color("#2e6c40"), Color("#4f944a"), Color("#8fc25c")]
const BB_TEA := [Color("#162a2e"), Color("#1f4240"), Color("#2d5f48"), Color("#468052"), Color("#7eab68")]
const BB_MOSS := [Color("#1e3830"), Color("#2c5638"), Color("#43763e"), Color("#67984a"), Color("#a2c268")]
const BB_LITTER := [Color("#3a3024"), Color("#5a4c2e"), Color("#80703c"), Color("#a89452"), Color("#d2c080")]
const BB_SOIL := [Color("#2e1f26"), Color("#4c3230"), Color("#6c4838"), Color("#8e6446"), Color("#b2865a")]
const BB_SAND := [Color("#3e3a3a"), Color("#5e5850"), Color("#847a68"), Color("#aca084"), Color("#d4caa8")]
const BB_WATER := [Color("#163848"), Color("#1e5464"), Color("#2a7478"), Color("#48988a"), Color("#9cd0bc")]
const BB_PANDA := [Color("#2a2430"), Color("#3e3646"), Color("#5a5060")]
const BB_TIGER := [Color("#5c2422"), Color("#a2402a"), Color("#d86a2e"), Color("#f29a44"), Color("#fbc874")]
const BB_RPANDA := [Color("#3c1a22"), Color("#782c28"), Color("#b24a2c"), Color("#dc7838")]
const BB_MAPLE := [Color("#3a1630"), Color("#6a1e36"), Color("#a42e3a"), Color("#d24e3e"), Color("#f28452")]
const BB_JADE := [Color("#14322e"), Color("#1c5446"), Color("#2a7a5e"), Color("#4ca482"), Color("#9ed8b4")]
const BB_MIST := Color("#e6efe8")
const BB_FOLIAGE_VARIANTS := [
	{"name": "jade", "BB_CULM": BB_CULM,
		"BB_LEAF": BB_LEAF,
		"BB_TEA": BB_TEA},
	{"name": "golden", "BB_CULM": [Color("#3d3420"), Color("#6a5a28"), Color("#a08a34"), Color("#d0b84a"), Color("#f2e488")],
		"BB_LEAF": [Color("#2a3020"), Color("#3f4f26"), Color("#627a30"), Color("#8ea23c"), Color("#cbd468")],
		"BB_TEA": [Color("#24301f"), Color("#364a28"), Color("#50692f"), Color("#74893a"), Color("#aab55a")]},
	{"name": "frost", "BB_CULM": [Color("#263240"), Color("#3a4e5e"), Color("#567282"), Color("#7f9ca8"), Color("#c2d6dc")],
		"BB_LEAF": [Color("#1c2838"), Color("#2a4050"), Color("#3e5e6a"), Color("#628486"), Color("#a4c0b8")],
		"BB_TEA": [Color("#1e2a34"), Color("#2c3e48"), Color("#40585e"), Color("#5e7a7a"), Color("#96b0a8")]},
	{"name": "black", "BB_CULM": [Color("#211a2a"), Color("#312538"), Color("#45354a"), Color("#604c62"), Color("#8a7488")],
		"BB_LEAF": [Color("#10261e"), Color("#18392a"), Color("#245236"), Color("#3a6e40"), Color("#6a9450")],
		"BB_TEA": [Color("#14221c"), Color("#1e3428"), Color("#2c4a32"), Color("#42663c"), Color("#6c8c50")]},
]
const BB_GROUND_VARIANTS := [
	{"name": "moss", "BB_MOSS": BB_MOSS,
		"BB_LITTER": BB_LITTER,
		"BB_SOIL": BB_SOIL,
		"BB_SAND": BB_SAND},
	{"name": "autumn", "BB_MOSS": [Color("#3a3424"), Color("#5c5230"), Color("#847a3a"), Color("#ac9e48"), Color("#d8c870")],
		"BB_LITTER": [Color("#44281e"), Color("#6e3e26"), Color("#9a5a30"), Color("#c47e3c"), Color("#eab05a")],
		"BB_SOIL": [Color("#36202a"), Color("#583030"), Color("#7c443a"), Color("#a05e44"), Color("#c4805a")],
		"BB_SAND": [Color("#463a34"), Color("#6a584a"), Color("#907a62"), Color("#b8a07e"), Color("#dccaa2")]},
	{"name": "frost", "BB_MOSS": [Color("#2a3442"), Color("#3e5060"), Color("#5a7280"), Color("#8298a4"), Color("#c4d6de")],
		"BB_LITTER": [Color("#34323e"), Color("#4e4c5a"), Color("#6e6e7a"), Color("#94949c"), Color("#c8c8cc")],
		"BB_SOIL": [Color("#2a2432"), Color("#403646"), Color("#5a4c5c"), Color("#786a78"), Color("#a0929c")],
		"BB_SAND": [Color("#3a3e4a"), Color("#585e6a"), Color("#7c8490"), Color("#a4acb4"), Color("#d2dadc")]},
	{"name": "peat", "BB_MOSS": [Color("#142a24"), Color("#1e4030"), Color("#2c5a38"), Color("#447842"), Color("#6e9c52")],
		"BB_LITTER": [Color("#281e1e"), Color("#403028"), Color("#5c4632"), Color("#7c603e"), Color("#a68252")],
		"BB_SOIL": [Color("#1e1618"), Color("#322224"), Color("#4a322c"), Color("#644636"), Color("#866044")],
		"BB_SAND": [Color("#2a2a2e"), Color("#403e40"), Color("#5c5852"), Color("#7c7666"), Color("#a49c86")]},
]
const BB_WATER_VARIANTS := [
	{"name": "stream", "BB_WATER": BB_WATER},
	{"name": "glacier", "BB_WATER": [Color("#1e3a5a"), Color("#2a5a80"), Color("#3e80a4"), Color("#68aac4"), Color("#b8e2ea")]},
	{"name": "tea", "BB_WATER": [Color("#2a2a26"), Color("#3e4232"), Color("#5a603e"), Color("#7e8452"), Color("#b8b884")]},
	{"name": "ink", "BB_WATER": [Color("#141e34"), Color("#1c2c4a"), Color("#283e62"), Color("#3e5a80"), Color("#7890b0")]},
]

## Culm column tones by width (BB_CULM index, left -> right): lit edge, a highlight stripe, shaded right.
const BB_CT := {1: [2], 2: [3, 1], 3: [3, 2, 1], 4: [3, 4, 2, 1], 5: [3, 4, 3, 2, 1]}
## Grove sizes: [height, culms, base span] for tall / mid / short.
const BB_GROVE := [[108, 5, 66], [74, 4, 56], [44, 3, 44]]
## The panel's stream centre line: [tile y, tile x].
const BB_STREAM := [[0.0, 17.0], [12.0, 16.0], [15.0, 15.5], [16.0, 14.5], [17.0, 13.5], [18.0, 13.0],
	[19.0, 12.0], [20.0, 11.5], [22.0, 11.0], [35.0, 7.0]]
## Walk cycle (6 frames): leg pair A (near hind + far front) and B (near front + far hind) swing and
## lift, the body bobs on the passing frames, the head nods a beat later.
const BB_ADX := [1, 0, -1, -1, 0, 1]
const BB_ALIFT := [0, 0, 0, 0, 1, 0]
const BB_BDX := [-1, 0, 1, 1, 0, -1]
const BB_BLIFT := [0, 1, 0, 0, 0, 0]
const BB_BOB := [0, -1, 0, 0, -1, 0]
const BB_HBOB := [0, 0, -1, 0, 0, -1]

static func _build_bamboo(s, seed: int) -> void:
	var b := "bio/bamboo/"
	s.add_ground("bamboo_moss", _bb_g_moss(seed + 301))
	s.add_ground("bamboo_litter", _bb_g_litter(seed + 302))
	s.add_ground("bamboo_path", _bb_g_path(seed + 303))
	s.add_ground("bamboo_shore", _bb_g_shore(seed + 304))
	s.add_ground("bamboo_stream", _bb_g_stream(seed + 305))
	s.add_ground("bamboo_tea", _bb_g_tea(seed + 306))
	var zn := ["tall", "mid", "short"]
	for z in 3:
		for v in 2:
			_add(s, b + "bamboo_%s%d" % [zn[z], v], _bb_grove(z, v, seed + 310 + z * 2 + v))
	for v in 2:
		_add(s, b + "stump/%d" % v, _bb_stump(v, seed + 320 + v))
	for st in 3:
		_add(s, b + "regrow/%d" % st, _bb_regrow(st, seed + 324 + st))
	for v in 2:
		_add(s, b + "fern%d" % v, _bb_fern(v, seed + 330 + v))
		_add(s, b + "maple%d" % v, _bb_maple(v, seed + 333 + v))
		_add(s, b + "lantern%d" % v, _bb_lantern(v, seed + 336 + v))
		var mi := _bb_mist(v, seed + 340 + v)
		s.add(b + "mist%d" % v, mi["img"], mi["origin"])
	_add(s, b + "rock", _bb_rock(seed + 344))
	for st in 4:
		s.add(b + "jade/%d" % st, _bb_jade(st, seed + 346), Vector2i(16, 16))
		_add(s, b + "tea/%d" % st, _bb_tea(st, seed + 350 + st))
	var pw := []
	var pi := []
	var tw := []
	var ti := []
	var ri := []
	for f in 6:
		pw.append(_bb_panda(BB_ADX[f], BB_ALIFT[f], BB_BDX[f], BB_BLIFT[f], BB_BOB[f], BB_HBOB[f]))
		pi.append(_bb_panda(0, 0, 0, 0, [0, 0, -1, -1, 0, 0][f], [0, 1, 0, 1, 0, 0][f]))
		tw.append(_bb_tiger(BB_ADX[f], BB_ALIFT[f], BB_BDX[f], BB_BLIFT[f], BB_BOB[f], BB_HBOB[f], [0, 1, 1, 0, -1, -1][f]))
		ti.append(_bb_tiger(0, 0, 0, 0, [0, 0, -1, -1, 0, 0][f], 0, [0, 1, 2, 1, 0, -1][f]))
		ri.append(_bb_red_panda([0, 1, 2, 1, 0, -1][f], f == 3))
	var anims := [["panda/walk", pw, 10.0, Vector2i(22, 31), [13.0, 3.5, 1.0, 0.0]],
		["panda/idle", pi, 4.0, Vector2i(22, 31), [13.0, 3.5, 1.0, 0.0]],
		["tiger/walk", tw, 10.0, Vector2i(26, 27), [16.0, 3.5, 1.0, 0.0]],
		["tiger/idle", ti, 4.0, Vector2i(26, 27), [16.0, 3.5, 1.0, 0.0]],
		["red_panda/idle", ri, 5.0, Vector2i(18, 21), [9.0, 2.5, 0.0, 0.0]]]
	for a: Array in anims:
		var org: Vector2i = a[3]
		s.add_anim(b + a[0], a[1], a[2], true, org)
		var sz: Array = a[4]
		var sh := Plants._shadow_sprite(sz[0], sz[1], sz[2], sz[3])
		s.add(b + a[0] + ".shadow", sh["img"], sh["origin"])

## Contract grounds(BAMBOO): kind -> look row (see grounds()).
static func _bamboo_grounds() -> Dictionary:
	return {
		K_OPEN: ["bamboo_moss", 6.0, 6.0, 5.0, BB_MOSS[0]],
		K_FOREST: ["bamboo_litter", 5.0, 4.0, 4.0, BB_LITTER[0]],
		K_ROCK: ["bamboo_path", 3.0, 2.0, 1.0, P.STONE[0]],
		K_SHORE: ["bamboo_shore", 3.5, 3.0, 2.5, BB_SAND[0]],
		K_WATER: ["bamboo_stream", 0.0, 0.0, 0.0, BB_WATER[0]],
	}

static func _bamboo_ramps() -> Dictionary:
	return {
		"fixed": [BB_PANDA, BB_TIGER, BB_RPANDA, BB_MAPLE, BB_JADE, BB_MIST, P.GRAVEL, P.FIRE] + SAMPLE_FIXED,
		"foliage": BB_FOLIAGE_VARIANTS, "ground": BB_GROUND_VARIANTS, "water": BB_WATER_VARIANTS,
	}

# --- Bamboo sprites -------------------------------------------------------------------------------

## One culm on its own layer, from the foot (x0, gy) up `hh` px: node rings every ~10 px (a lit lip that
## juts a px each side, a dark undercut below it), tapering to a 1 px tip, leaning `lean` px at the top.
## `sheath` wraps the foot in pale husk. Returns the nodes as Vector3(x, y, t = height fraction).
static func _bb_culm(lay: Image, x0: float, gy: int, hh: int, w: int, lean: float, bias: int, sd: int,
		sheath: bool) -> Array:
	var nodes := {}
	var out := []
	var top := gy - hh
	var y := gy - 5 - Px.hash3(int(x0), gy, sd) % 4
	while y > top + 4:
		nodes[y] = true
		y -= 9 + Px.hash3(y, int(x0), sd + 1) % 3
	for yy in range(top, gy + 1):
		var t := float(gy - yy) / float(maxi(hh, 1))
		var cw := w
		if t > 0.66:
			cw -= 1
		if t > 0.9:
			cw -= 1
		cw = clampi(cw, 1, 5)
		if yy - top < 2:
			cw = 1
		var xc := x0 + lean * t * t
		var xl := roundi(xc - cw * 0.5)
		var tones: Array = BB_CT[cw]
		var lip: bool = nodes.has(yy)
		var under: bool = nodes.has(yy - 1)
		for i in cw:
			var k: int = tones[i] + bias
			if lip:
				k += 1
			elif under:
				k -= 2
			var col: Color = BB_CULM[clampi(k, 0, 4)]
			if sheath and gy - yy < 4:
				col = P.CANVAS[clampi(k - 1, 0, 3)]
			Px.put(lay, xl + i, yy, col)
		if lip:
			if cw >= 2:
				Px.put(lay, xl - 1, yy, BB_CULM[clampi(3 + bias, 0, 4)])
				Px.put(lay, xl + cw, yy, BB_CULM[clampi(1 + bias, 0, 4)])
			out.append(Vector3(xc, yy, t))
	return out

## A spray off a node: a short twig out to `side`, then three thin drooping blades.
static func _bb_fan(c: Image, p: Vector3, side: int, bias: int, ln0: float, sd: int) -> void:
	var h := Px.hash3(int(p.x * 4.0), int(p.y), sd)
	var tw := 3 + h % 3
	var ex := p.x + side * tw
	var ey := p.y - 2.0
	Chars._seg(c, Vector2(p.x + side, p.y), Vector2(ex, ey), BB_CULM[clampi(1 + bias, 0, 4)])
	var angs := [-25.0, 5.0, 35.0, 62.0]
	var skip := (h >> 3) % 4
	for i in 4:
		if i == skip:
			continue
		var a: float = angs[i]
		if side < 0:
			a = 180.0 - a
		var ln := ln0 + float((h >> (5 + i * 2)) % 4)
		_frond(c, ex, ey, deg_to_rad(a), ln, 2.0 + 0.25 * ln, 1.5, BB_LEAF, bias, 0, sd + i)

## Fill the 1-2 px holes of a canopy (above `y_max`) with the deepest leaf shade, so the outline pass
## does not riddle the foliage with ink specks.
static func _bb_fill_gaps(c: Image, y_max: int) -> void:
	var w := c.get_width()
	var h := c.get_height()
	for y in range(1, mini(y_max, h - 1)):
		var last := -1
		for x in w:
			if c.get_pixel(x, y).a < 0.5:
				continue
			var gap := x - last - 1
			if last >= 0 and gap > 0 and gap <= 2 and (c.get_pixel(last + 1, y - 1).a > 0.5 or c.get_pixel(last + 1, y + 1).a > 0.5):
				for k in range(last + 1, x):
					c.set_pixel(k, y, BB_LEAF[0])
			last = x

## A bamboo clump (z: 0 tall, 1 mid, 2 short; v: look): 3-6 node-ringed culms fanning out from one
## root, the back ones a tone deeper behind a soft seam, leaf sprays off the upper nodes and the tips.
static func _bb_grove(z: int, v: int, sd: int) -> Dictionary:
	var g: Array = BB_GROVE[z]
	var h: int = g[0]
	var n: int = g[1] + v
	var span: int = g[2]
	var cwid := span + 40
	var c := Px.img(cwid, h + 24)
	var cx := cwid / 2.0
	var gy := h + 20
	var lays := []
	var nodes := []
	var tips := []
	var backs := []
	for i in n:
		var u := (i + 0.5) / n * 2.0 - 1.0
		var hs := Px.hash3(i, z, sd)
		var back := i % 2 == 1
		var x0 := cx + u * span * 0.22 + float(hs % 3 - 1)
		var hh := roundi(h * (1.0 - 0.38 * absf(u) - 0.1 * Px.rand01(i, z, sd + 7)))
		if i == n / 2:
			hh = h
		var lean := u * h * (0.10 + 0.06 * v) + float((hs >> 4) % 3 - 1)
		var w := 3
		if z == 0:
			w = 4 if back else 5
		elif z == 1:
			w = 4
		var lay := Px.img(cwid, h + 24)
		nodes.append(_bb_culm(lay, x0, gy, hh, w, lean, -1 if back else 0, sd + i * 7, not back))
		lays.append(lay)
		tips.append(Vector3(x0 + lean, gy - hh, 1.0))
		backs.append(back)
	var ln0: float = [8.0, 7.0, 6.0][z]
	for pass_back in [true, false]:
		if not pass_back:
			for i in n:
				if backs[i] == false:
					Chars._layer_on(c, lays[i], P.INK_SOFT)
		for i in n:
			if backs[i] != pass_back:
				continue
			var bias := -1 if pass_back else 0
			var j := 0
			for nd: Vector3 in nodes[i]:
				j += 1
				if nd.z < 0.45 or Px.hash3(int(nd.y), i, sd + 3) % 4 == 0:
					continue
				_bb_fan(c, nd, 1 if (j + i) % 2 == 0 else -1, bias, ln0, sd + j * 13 + i)
			var tp: Vector3 = tips[i]
			for a in [-160.0, -120.0, -60.0, -20.0]:
				_frond(c, tp.x, tp.y + 1.0, deg_to_rad(a), ln0 - 1.0, 2.0, 1.4, BB_LEAF, bias, 0, sd + int(a))
		if pass_back:
			for i in n:
				if backs[i]:
					Chars._layer_on(c, lays[i], P.INK_SOFT)
	# a few low sprigs at the root
	for a in [-158.0, -24.0]:
		_frond(c, cx, gy - 2.0, deg_to_rad(a), 6.0, 2.0, 1.4, BB_LEAF, 0, 0, sd + 5)
	_bb_fill_gaps(c, gy - 10)
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [h * 0.13 + 4.0, 4.0, 2.0, 0.0]
	return t

## Cut culms (stump/0..1): slanted stubs with a pale cut face ringed dark inside; look 1 has a sprout.
static func _bb_stump(v: int, sd: int) -> Dictionary:
	var c := Px.img(34, 26)
	var cx := 17
	var gy := 22
	var stubs := [[-4, 11, 5], [3, 7, 4]] if v == 0 else [[-5, 9, 4], [1, 13, 5], [6, 7, 4]]
	for st: Array in stubs:
		var lay := Px.img(34, 26)
		var w: int = st[2]
		var hh: int = st[1]
		var dx: int = st[0]
		var xl := cx + dx - w / 2
		var tones: Array = BB_CT[w]
		for i in w:
			var top := gy - hh + (i >> 1)
			for y in range(top, gy + 1):
				var k: int = tones[i] - 1
				if y == gy - 4:
					k += 1
				elif y == gy - 3:
					k -= 2
				var col: Color = BB_CULM[clampi(k, 0, 4)]
				if y == top:
					col = P.CANVAS[3] if i == 0 else (P.CANVAS[1] if i == w - 1 else P.CANVAS[2])
				elif y == top + 1 and i > 0 and i < w - 1:
					col = P.INK_SOFT
				Px.put(lay, xl + i, y, col)
		Chars._layer_on(c, lay, P.INK_SOFT)
	if v == 1:
		_frond(c, cx + 4.0, gy - 5.0, deg_to_rad(-35.0), 6.0, 2.0, 1.4, BB_LEAF, 0, 0, sd)
	var t := Plants._finish(c, Vector2i(cx, gy), 0)
	t["sh"] = [9.0, 3.0, 1.0, 0.0]
	return t

## A new shoot: a husk-wrapped cone, banded every 4th row, greening above `green_from` (height fraction).
static func _bb_shoot(c: Image, cx: int, gy: int, hh: int, bw: int, green_from: float, sd: int) -> void:
	for y in range(gy - hh, gy + 1):
		var t := float(gy - y) / float(hh)
		var w := maxi(roundi(bw * (1.0 - 0.85 * t)), 1)
		var xl := cx - w / 2
		for i in w:
			var k := 3 if i == 0 else (1 if i == w - 1 else 2)
			if (gy - y) % 4 == 3:
				k -= 1
			var col: Color = P.PLANK[clampi(k, 0, 3)]
			if t > green_from:
				col = BB_CULM[clampi(k, 0, 4)]
			elif Px.rand01(xl + i, y, sd) < 0.08:
				col = P.PLANK[0]
			Px.put(c, xl + i, y, col)

## Regrowth (regrow/0..2): a shoot breaking the moss, a taller shoot greening at the tip, a young culm.
static func _bb_regrow(stage: int, sd: int) -> Dictionary:
	var c := Px.img(40, 50)
	var cx := 20
	var gy := 46
	var sh := [[4.0, 2.0, 0.0, 0.0], [5.0, 2.0, 0.0, 0.0], [7.0, 2.5, 1.0, 0.0]]
	if stage == 0:
		_bb_shoot(c, cx, gy, 9, 5, 2.0, sd)
	elif stage == 1:
		_bb_shoot(c, cx, gy, 17, 4, 0.72, sd)
		_frond(c, cx + 0.5, gy - 15.0, deg_to_rad(-55.0), 5.0, 1.5, 1.2, BB_LEAF, 0, 0, sd)
	else:
		var nodes := _bb_culm(c, cx - 0.5, gy, 34, 3, 2.0, 0, sd, false)
		var j := 0
		for nd: Vector3 in nodes:
			j += 1
			if nd.z >= 0.4:
				_bb_fan(c, nd, 1 if j % 2 == 0 else -1, 0, 5.0, sd + j)
		for a in [-130.0, -50.0]:
			_frond(c, cx + 1.5, gy - 33.0, deg_to_rad(a), 6.0, 2.0, 1.3, BB_LEAF, 0, 0, sd + int(a))
		_bb_shoot(c, cx, gy, 6, 5, 2.0, sd + 3)
	var t := Plants._finish(c, Vector2i(cx, gy), Plants.SWAY_M)
	t["sh"] = sh[stage]
	return t

## Ground fern (fern0..1): the jungle fern's frond fan in the grove's leaf ramp.
static func _bb_fern(v: int, sd: int) -> Dictionary:
	var c := Px.img(70, 44)
	var cx := 35.0
	var gy := 34
	var k := 1.0 if v == 0 else 1.3
	var fr := [[-150.0, 12.0, 5.0, -1], [-118.0, 11.0, 3.0, -1], [-62.0, 11.0, 3.0, -1], [-30.0, 12.0, 5.0, -1],
		[-172.0, 14.0, 8.0, 0], [-92.0, 10.0, 2.0, 0], [-8.0, 14.0, 8.0, 0]]
	if v == 1:
		fr.append([-140.0, 13.0, 9.0, 0])
		fr.append([-40.0, 13.0, 9.0, 0])
	for f: Array in fr:
		_frond(c, cx, gy - 1, deg_to_rad(f[0]), f[1] * k, f[2] * k, 2.6 * k, BB_LEAF, f[3], 2, sd)
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [10.0 * k, 3.0, 0.0, 0.0]
	return t

## Red maple (maple0..1): a short trunk under four lobed tiers, each lower tier casting a seam on the one
## behind it.
static func _bb_maple(v: int, sd: int) -> Dictionary:
	var c := Px.img(70, 64)
	var cx := 35.0
	var gy := 58
	var lean := 4.0 if v == 0 else -5.0
	Plants._trunk(c, cx, gy - 26, gy, 2.5, 5.0, lean, sd, gy - 22)
	var top := Vector2(cx + lean, gy - 26)
	var s := 1.0 if v == 0 else -1.0
	Chars._seg(c, top + Vector2(0, 3), Vector2(cx + s * 12.0, gy - 33), P.BARK[1], 2)
	Chars._seg(c, top + Vector2(0, 5), Vector2(cx - s * 10.0, gy - 30), P.BARK[1], 2)
	var tiers := [[cx - 3.0, gy - 49.0, 8.0, 4.0], [cx + 1.0, gy - 42.0, 13.0, 5.5], [cx + 12.0, gy - 34.0, 11.0, 4.5],
		[cx - 11.0, gy - 31.0, 12.0, 5.0]]
	if v == 1:
		tiers = [[cx + 3.0, gy - 48.0, 9.0, 4.0], [cx - 2.0, gy - 41.0, 13.0, 5.5], [cx - 12.0, gy - 33.0, 11.0, 4.5],
			[cx + 11.0, gy - 30.0, 12.0, 5.0]]
	var i := 0
	for tr: Array in tiers:
		var tx: float = tr[0]
		var ty: float = tr[1]
		var rx: float = tr[2]
		var ry: float = tr[3]
		Plants._clump(c, tx + 1.0, ty + 1.0, rx, ry, BB_MAPLE, 0.0, sd + i, BB_MAPLE[0], true, 4.0)
		Plants._clump(c, tx, ty, rx, ry, BB_MAPLE, 0.3 if i % 2 == 0 else 0.0, sd + i, CLEAR, false, 4.0, 0.03)
		i += 1
	var t := Plants._finish(c, Vector2i(int(cx), gy), Plants.SWAY_M)
	t["sh"] = [16.0, 4.5, 2.0, 0.0]
	return t

## A cut-stone box: lit left column, mid face, two shaded right columns; a lit top row (or a dark one
## under an overhang) and a dark foot row.
static func _bb_box(c: Image, x0: int, y0: int, w: int, h: int, shadow_top: bool) -> void:
	for y in range(y0, y0 + h):
		for x in range(x0, x0 + w):
			var k := 2
			if x == x0:
				k = 3
			elif x >= x0 + w - 2:
				k = 1
			if y == y0:
				k = 0 if shadow_top else k + 1
			elif y == y0 + h - 1:
				k -= 1
			Px.put(c, x, y, P.STONE[clampi(k, 0, 4)])

## Stone lantern (lantern0 lit, lantern1 cold and mossy): plinth, post, platform, firebox with a window,
## a flared roof with upturned eaves and a knob finial.
static func _bb_lantern(v: int, sd: int) -> Dictionary:
	var c := Px.img(30, 44)
	var cx := 15
	var gy := 40
	_bb_box(c, cx - 7, gy - 2, 14, 3, false)
	_bb_box(c, cx - 3, gy - 13, 6, 11, true)
	_bb_box(c, cx - 7, gy - 16, 14, 3, false)
	_bb_box(c, cx - 5, gy - 25, 10, 9, true)
	for y in range(gy - 23, gy - 18):
		for x in range(cx - 2, cx + 2):
			var edge := x == cx - 2 or x == cx + 1 or y == gy - 23 or y == gy - 19
			var col: Color
			if v == 0:
				col = P.FIRE[2] if edge else (P.FIRE[4] if y < gy - 20 else P.FIRE[3])
			else:
				col = P.STONE[0] if (x == cx - 2 or y == gy - 23) else P.INK_SOFT
			Px.put(c, x, y, col)
	if v == 0:
		Px.put(c, cx - 1, gy - 16, P.FIRE[2])
		Px.put(c, cx, gy - 16, P.FIRE[2])
	for r in 5:
		var y := gy - 30 + r
		var hw := 3 + 2 * r
		for x in range(cx - hw, cx + hw):
			var k := 2
			if r == 0:
				k = 4
			elif r == 4:
				k = 2 if x < cx - hw + (2 * hw) / 3 else 1
			elif x >= cx + hw - 2:
				k = 1
			elif x < cx:
				k = 3
			Px.put(c, x, y, P.STONE[k])
	Px.put(c, cx - 11, gy - 27, P.STONE[3])
	Px.put(c, cx + 10, gy - 27, P.STONE[1])
	Px.shaded_ellipse(c, cx - 0.5, gy - 32.5, 1.8, 1.8, P.STONE, 1, 4)
	Px.put(c, cx - 1, gy - 31, P.STONE[2])
	Px.put(c, cx, gy - 31, P.STONE[1])
	if v == 1:
		Plants._clump(c, cx - 3.0, gy - 29.0, 5.0, 1.8, BB_MOSS, 0.8, sd, CLEAR, true, 3.0, 0.0)
		Plants._clump(c, cx - 4.0, gy - 15.0, 4.0, 1.2, BB_MOSS, 0.6, sd + 1, CLEAR, true, 3.0, 0.0)
		Plants._clump(c, cx + 3.0, gy - 1.0, 4.0, 1.4, BB_MOSS, 0.6, sd + 2, CLEAR, true, 3.0, 0.0)
	var t := Plants._finish(c, Vector2i(cx, gy), 0)
	t["sh"] = [9.0, 3.0, 1.0, 0.0]
	return t

## Mossy boulder: two faceted rocks under a moss blanket, a fern at the foot.
static func _bb_rock(sd: int) -> Dictionary:
	var c := Px.img(60, 46)
	var cx := 30.0
	var gy := 38
	Plants._rock(c, cx + 9.0, gy, 7.5, 6.0, sd + 50)
	Plants._rock(c, cx - 3.0, gy - 1, 13.0, 11.0, sd)
	Plants._clump(c, cx - 5.0 + 1.0, gy - 19.0 + 1.0, 8.5, 3.8, BB_MOSS, 0.0, sd, BB_MOSS[1], true, 3.0)
	Plants._clump(c, cx - 5.0, gy - 19.0, 8.5, 3.8, BB_MOSS, 1.0, sd, CLEAR, false, 3.0, 0.0)
	Plants._clump(c, cx + 8.5, gy - 11.0, 4.0, 2.2, BB_MOSS, 0.8, sd + 3, CLEAR, false, 3.0, 0.0)
	_frond(c, cx - 13.0, gy, deg_to_rad(-150.0), 9.0, 3.0, 2.2, BB_LEAF, 0, 2, sd)
	_frond(c, cx - 13.0, gy, deg_to_rad(-105.0), 8.0, 2.0, 2.2, BB_LEAF, 0, 2, sd)
	var t := Plants._finish(c, Vector2i(int(cx), gy), 0)
	t["sh"] = [17.0, 5.5, 3.0, 0.0]
	return t

## Jade deposit (jade/0..3, full -> nearly mined): faceted green crystals in a grey stone, one fewer and
## the stone a size smaller each stage. 32x32, origin (16, 16) like the temperate deposits.
static func _bb_jade(stage: int, sd: int) -> Image:
	var c := Px.img(32, 32)
	Plants._rock(c, 15.0, 27.0, 11.0 - stage, 9.0 - 1.2 * stage, sd)
	var lay := Px.img(32, 32)
	var cr := [[12, 22, 5, 12, -1.0], [18, 21, 5, 9, 1.5], [15, 23, 3, 7, 0.0], [21, 24, 3, 6, 2.0]]
	for q in 4 - stage:
		var e: Array = cr[q]
		var bx: int = e[0]
		var by: int = e[1]
		var bw: int = e[2]
		var hg: int = e[3]
		var ln: float = e[4]
		var mid := (bw - 1) / 2.0
		for k in bw:
			var top := by - hg + roundi(absf(k - mid) * 1.5)
			for y in range(top, by + 1):
				var x := bx - bw / 2 + k + roundi(ln * float(by - y) / float(hg))
				var ti := 2
				if y == by:
					ti = 0
				elif y < top + 2:
					ti = 4 if k <= mid else 2
				elif k < mid:
					ti = 3
				elif k > mid:
					ti = 1
				Px.put(lay, x, y, BB_JADE[ti])
		if q == 0:
			Px.put(lay, bx - bw / 2 + 1 + roundi(ln * (hg - 3.0) / hg), by - hg + 3, P.WHITE)
	Chars._layer_on(c, lay, P.INK_SOFT)
	Chars._ink(c)
	return c

## Tea bush (tea/0..3): a seedling, a young round bush, a pruned flat-topped bush, the flush (bright new
## leaf tips and a few white blossoms) ready to pick.
static func _bb_tea(stage: int, sd: int) -> Dictionary:
	var c := Px.img(30, 22)
	var cx := 15.0
	var gy := 19
	if stage == 0:
		Px.line(c, 15, gy, 15, gy - 3, P.BARK[1])
		_frond(c, cx, gy - 3.0, deg_to_rad(-150.0), 4.0, 1.0, 1.3, BB_TEA, 0, 0, sd)
		_frond(c, cx, gy - 3.0, deg_to_rad(-30.0), 4.0, 1.0, 1.3, BB_TEA, 0, 0, sd + 1)
		_frond(c, cx, gy - 3.0, deg_to_rad(-95.0), 3.0, 0.5, 1.2, BB_TEA, 0, 0, sd + 2)
		var t0 := Plants._finish(c, Vector2i(15, gy), 0)
		t0["sh"] = [4.0, 1.5, 0.0, 0.0]
		return t0
	var rx: float = [0.0, 7.0, 11.5, 12.0][stage]
	var ry: float = [0.0, 4.0, 6.0, 6.5][stage]
	var cy := gy - ry - 2.0
	for dx in [-3, 0, 3]:
		Px.line(c, 15 + dx, gy, 15 + dx / 2, int(cy), P.BARK[1])
	Plants._clump(c, cx, cy, rx, ry, BB_TEA, 0.2, sd, CLEAR, false, 3.0, 0.04)
	if stage >= 2:
		var cut := ceili(cy - ry * 0.55)
		for y in range(0, cut):
			for x in 30:
				c.set_pixel(x, y, CLEAR)
		for x in 30:
			if c.get_pixel(x, cut).a > 0.5:
				c.set_pixel(x, cut, BB_TEA[4] if Px.hash3(x, cut, sd) % 5 == 0 else BB_TEA[3])
		if stage == 3:
			for x in range(4, 26):
				if c.get_pixel(x, cut).a > 0.5 and Px.hash3(x, 3, sd) % 3 == 0:
					c.set_pixel(x, cut - 1, BB_TEA[4])
			for fx in [9, 15, 21]:
				var bx: int = fx + Px.hash3(fx, 1, sd) % 3 - 1
				var by := cut + 1 + Px.hash3(fx, 2, sd) % 2
				Px.put(c, bx, by, P.WHEAT[2])
				Px.put(c, bx - 1, by, P.WHITE)
				Px.put(c, bx + 1, by, P.WHITE)
				Px.put(c, bx, by - 1, P.WHITE)
	var t := Plants._finish(c, Vector2i(15, gy), 0)
	t["sh"] = [rx + 2.0, 2.5, 0.0, 0.0]
	return t

## Low mist bank for the "over" layer: a lumpy band in three stepped alpha tiers, hard pixel edges.
static func _bb_mist(v: int, sd: int) -> Dictionary:
	var w := 120 if v == 0 else 84
	var h := 22 if v == 0 else 16
	var c := Px.img(w, h)
	var tiers := [0.14, 0.24, 0.34]
	# Separate puffs [centre u, half width u, centre y 0..1] with thin waists between them, so the bank
	# reads as drifting wisps rather than one straight band (a flat band looked like a tiling seam).
	var lobes: Array = [[0.18, 0.16, 0.6], [0.5, 0.2, 0.4], [0.84, 0.14, 0.68]] if v == 0 \
		else [[0.3, 0.26, 0.5], [0.74, 0.2, 0.62]]
	for x in w:
		var u := (x + 0.5) / w
		var best := 0.0
		var cy := 0.0
		for lb: Array in lobes:
			var lx: float = lb[0]
			var lr: float = lb[1]
			var ly: float = lb[2]
			var d := (u - lx) / lr
			if 1.0 - d * d > best:
				best = 1.0 - d * d
				cy = ly * (h - 1)
		if best <= 0.0:
			continue
		var lump := Px.noise(x, 0, sd, 7.0) * 0.6 + Px.noise(x, 3, sd + 1, 3.0) * 0.4
		var half := sqrt(best) * h * 0.46 * (0.65 + 0.35 * lump)
		var top := maxi(roundi(cy - half * 0.85), 0)
		var bot := mini(roundi(cy + half * 0.55), h - 1)
		for y in range(top, bot + 1):
			var k := 2 if (y - top >= 3 and bot - y >= 2 and best > 0.45) else (1 if (y - top >= 1 and bot - y >= 1) else 0)
			c.set_pixel(x, y, Color(BB_MIST.r, BB_MIST.g, BB_MIST.b, tiers[k]))
	return {"img": c, "origin": Vector2i(w / 2, h - 1)}

# --- Bamboo animals -------------------------------------------------------------------------------

## A leg column from y0 to the paw row y1: a lit left column, the body tone, a paw row.
static func _bb_leg(c: Image, x: int, y0: int, y1: int, w: int, body: Color, lit: Color, paw: Color) -> void:
	for y in range(y0, y1 + 1):
		for i in w:
			Px.put(c, x + i, y, paw if y == y1 else (lit if i == 0 and w > 2 else body))

## Swap colours (from[i] -> to[i]) over the opaque pixels of a rect.
static func _bb_remap(im: Image, from: Array, to: Array, x0: int, x1: int, y0: int, y1: int) -> void:
	for y in range(maxi(y0, 0), mini(y1, im.get_height())):
		for x in range(maxi(x0, 0), mini(x1, im.get_width())):
			var col := im.get_pixel(x, y)
			if col.a < 0.5:
				continue
			for j in from.size():
				var f: Color = from[j]
				if col.to_rgba32() == f.to_rgba32():
					im.set_pixel(x, y, to[j])
					break

## Giant panda frame (44x34, feet on y 31, facing right): a white barrel with a black shoulder band and
## haunch, black legs, a round white head with black ears, a slanted eye patch and a pale muzzle.
static func _bb_panda(ad: int, al: int, bd: int, bl: int, bob: int, hb: int) -> Image:
	var c := Px.img(44, 34)
	var d0: Color = BB_PANDA[0]
	var d1: Color = BB_PANDA[1]
	var d2: Color = BB_PANDA[2]
	_bb_leg(c, 14 + bd * 2, 22 + bob, 31 - bl, 4, d0, d0, d0)
	_bb_leg(c, 29 + ad * 2, 22 + bob, 31 - al, 4, d0, d0, d0)
	var body := Px.img(44, 34)
	Px.shaded_ellipse(body, 20.0, 19.0 + bob, 12.5, 8.0, P.WOOL, 1, 3)
	_bb_remap(body, [P.WOOL[1], P.WOOL[2], P.WOOL[3]], [d0, d1, d2], 24, 30, 0, 34)
	Px.shaded_ellipse(body, 12.0, 24.0 + bob, 4.5, 4.0, BB_PANDA, 0, 2)
	Chars._layer_on(c, body, P.INK_SOFT)
	_bb_leg(c, 10 + ad * 2, 23 + bob, 31 - al, 4, d1, d2, d0)
	_bb_leg(c, 25 + bd * 2, 23 + bob, 31 - bl, 4, d1, d2, d0)
	var ears := Px.img(44, 34)
	Px.shaded_ellipse(ears, 27.5, 7.0 + hb, 2.5, 2.5, BB_PANDA, 0, 2)
	Px.shaded_ellipse(ears, 35.5, 6.0 + hb, 2.5, 2.5, BB_PANDA, 0, 2)
	Chars._layer_on(c, ears, P.INK_SOFT)
	var head := Px.img(44, 34)
	Px.shaded_ellipse(head, 32.0, 13.0 + hb, 7.0, 6.5, P.WOOL, 1, 3)
	Px.shaded_ellipse(head, 38.0, 15.0 + hb, 3.0, 2.5, P.WOOL, 2, 3)
	for p in [Vector2i(35, 11), Vector2i(36, 11), Vector2i(34, 12), Vector2i(35, 12), Vector2i(36, 12),
			Vector2i(33, 13), Vector2i(34, 13), Vector2i(35, 13), Vector2i(33, 14)]:
		Px.put(head, p.x, p.y + hb, d0)
	Px.put(head, 35, 11 + hb, P.WHITE)
	Px.put(head, 40, 14 + hb, d0)
	Px.put(head, 41, 14 + hb, d0)
	Px.put(head, 41, 15 + hb, d1)
	Px.put(head, 39, 17 + hb, P.INK_SOFT)
	Chars._layer_on(c, head, P.INK_SOFT)
	Chars._ink(c)
	return c

## Tiger frame (52x30, feet on y 27, facing right): a long orange body with broken slanted stripes and a
## white belly, a ringed tail, a round head with white cheeks and an amber eye.
static func _bb_tiger(ad: int, al: int, bd: int, bl: int, bob: int, hb: int, tail: int) -> Image:
	var c := Px.img(52, 30)
	var dk: Color = BB_PANDA[0]
	for i in 9:
		var x := 10 - i
		var y := 12 + bob + mini(i, 6) + (tail * i) / 8
		var ring := i >= 7 or (i / 2) % 2 == 1
		Px.put(c, x, y, dk if ring else BB_TIGER[3])
		Px.put(c, x, y + 1, dk if ring else BB_TIGER[1])
	_bb_leg(c, 15 + bd * 2, 17 + bob, 27 - bl, 3, BB_TIGER[1], BB_TIGER[1], P.WOOL[1])
	_bb_leg(c, 36 + ad * 2, 17 + bob, 27 - al, 3, BB_TIGER[1], BB_TIGER[1], P.WOOL[1])
	var body := Px.img(52, 30)
	Px.shaded_ellipse(body, 24.0, 15.0 + bob, 15.0, 6.5, BB_TIGER, 1, 4)
	for y in 30:
		for x in 52:
			if body.get_pixel(x, y).a < 0.5:
				continue
			if y >= 21 + bob:
				body.set_pixel(x, y, P.WOOL[1])
			elif y >= 19 + bob:
				body.set_pixel(x, y, P.WOOL[2])
			elif x >= 12 and x <= 36:
				var u := roundi(x + (y - 15 - bob) * 0.5)
				if posmod(u, 5) == 0 and Px.hash3(u / 5, y / 3, 7) % 4 != 0:
					body.set_pixel(x, y, dk)
	Chars._layer_on(c, body, P.INK_SOFT)
	_bb_leg(c, 13 + ad * 2, 18 + bob, 27 - al, 3, BB_TIGER[2], BB_TIGER[3], P.WOOL[2])
	_bb_leg(c, 34 + bd * 2, 18 + bob, 27 - bl, 3, BB_TIGER[2], BB_TIGER[3], P.WOOL[2])
	var ears := Px.img(52, 30)
	Px.shaded_ellipse(ears, 37.5, 6.0 + hb, 2.0, 2.0, BB_TIGER, 1, 3)
	Px.shaded_ellipse(ears, 43.5, 5.0 + hb, 2.0, 2.0, BB_TIGER, 1, 3)
	Chars._layer_on(c, ears, P.INK_SOFT)
	var head := Px.img(52, 30)
	Px.shaded_ellipse(head, 41.0, 11.0 + hb, 6.0, 5.5, BB_TIGER, 1, 4)
	Px.shaded_ellipse(head, 45.5, 13.5 + hb, 2.5, 2.0, P.WOOL, 2, 3)
	for p in [Vector2i(39, 7), Vector2i(40, 6), Vector2i(41, 7), Vector2i(37, 10), Vector2i(36, 11),
			Vector2i(38, 13), Vector2i(39, 14)]:
		Px.put(head, p.x, p.y + hb, dk)
	Px.put(head, 43, 10 + hb, BB_TIGER[4])
	Px.put(head, 44, 10 + hb, P.INK_SOFT)
	Px.put(head, 47, 12 + hb, dk)
	Px.put(head, 48, 12 + hb, dk)
	Chars._layer_on(c, head, P.INK_SOFT)
	Chars._ink(c)
	return c

## Red panda frame (36x24, feet on y 21, facing right): a rust body with a dark belly and legs, a long
## ringed tail (swinging by `tail`), a round head with pointed pale-rimmed ears and a white muzzle.
static func _bb_red_panda(tail: int, blink: bool) -> Image:
	var c := Px.img(36, 24)
	var r: Array = BB_RPANDA
	for i in 9:
		var x := 9 - i
		var y := 12 + roundi(i * 0.45) + (tail * i) / 8
		var ring := (i / 2) % 2 == 1
		var tip := i >= 7
		Px.put(c, x, y, r[0] if tip else (r[1] if ring else r[3]))
		Px.put(c, x, y + 1, r[0] if tip else (r[1] if ring else r[2]))
		Px.put(c, x, y + 2, r[0] if (tip or ring) else r[1])
	_bb_leg(c, 12, 16, 21, 2, BB_PANDA[0], BB_PANDA[0], BB_PANDA[0])
	_bb_leg(c, 21, 16, 21, 2, BB_PANDA[0], BB_PANDA[0], BB_PANDA[0])
	var body := Px.img(36, 24)
	Px.shaded_ellipse(body, 16.0, 14.0, 8.0, 4.5, r, 1, 3)
	for y in range(17, 20):
		for x in 36:
			if body.get_pixel(x, y).a > 0.5:
				body.set_pixel(x, y, BB_PANDA[1] if y == 17 else BB_PANDA[0])
	Chars._layer_on(c, body, P.INK_SOFT)
	_bb_leg(c, 10, 17, 21, 2, BB_PANDA[1], BB_PANDA[1], BB_PANDA[0])
	_bb_leg(c, 19, 17, 21, 2, BB_PANDA[1], BB_PANDA[1], BB_PANDA[0])
	var ears := Px.img(36, 24)
	for ex in [22, 28]:
		Px.poly(ears, PackedVector2Array([Vector2(ex - 2, 8), Vector2(ex + 0.5, 3), Vector2(ex + 3, 8)]), r[1])
		Px.put(ears, ex, 4, P.WOOL[3])
		Px.put(ears, ex - 1, 6, P.WOOL[3])
	Chars._layer_on(c, ears, P.INK_SOFT)
	var head := Px.img(36, 24)
	Px.shaded_ellipse(head, 26.0, 10.0, 4.5, 4.5, r, 1, 3)
	Px.shaded_ellipse(head, 29.5, 12.0, 2.0, 1.5, P.WOOL, 2, 3)
	for p in [Vector2i(26, 7), Vector2i(27, 7), Vector2i(24, 12), Vector2i(25, 13)]:
		Px.put(head, p.x, p.y, P.WOOL[3])
	Px.put(head, 27, 10, r[0] if blink else P.INK_SOFT)
	Px.put(head, 28, 10, r[0] if blink else r[2])
	Px.put(head, 31, 11, BB_PANDA[0])
	Chars._layer_on(c, head, P.INK_SOFT)
	Chars._ink(c)
	return c

# --- Bamboo grounds -------------------------------------------------------------------------------

## Moss carpet: rounded cushions lit top-left over a dark undercut, a few pebbles, stray dry leaves.
static func _bb_g_moss(sd: int) -> Image:
	var gm: Array = BB_MOSS
	var im := Terrain._base(sd, [gm[1], gm[2], gm[2], gm[3]], [0.22, 0.5, 0.8], 9.0)
	# Sparse, low cushions (self-review: dense lit clumps read as a field of shrubs and were noisy at 1x).
	Terrain._scatter(im, sd + 1, 12, 0.5, func(m: Image, x: int, y: int, h: int) -> void:
		var rx := 2.8 if h % 2 == 0 else 2.2
		for dx in range(-2, 3):
			Terrain._wput(m, x + dx, y + 2, gm[1])
		for dy in range(-1, 2):
			for dx in range(-3, 4):
				var nx := dx / rx
				var ny := dy / 1.7
				if nx * nx + ny * ny > 1.0:
					continue
				var s := -(nx * 0.55 + ny * 0.7)
				var k := 4 if s > 0.7 else (3 if s > -0.15 else 2)
				Terrain._wput(m, x + dx, y + dy, gm[k]))
	Terrain._scatter(im, sd + 2, 16, 0.45, func(m: Image, x: int, y: int, _h: int) -> void:
		Terrain._wput(m, x, y, P.STONE[3]); Terrain._wput(m, x + 1, y, P.STONE[2])
		Terrain._wput(m, x, y + 1, P.STONE[2]); Terrain._wput(m, x + 1, y + 1, P.STONE[1])
		Terrain._wput(m, x, y + 2, gm[0]); Terrain._wput(m, x + 1, y + 2, gm[0]))
	Terrain._scatter(im, sd + 3, 13, 0.4, func(m: Image, x: int, y: int, h: int) -> void:
		var dir := 1 if h % 2 == 0 else -1
		for i in 4:
			Terrain._wput(m, x + i, y + dir * (i >> 1), BB_LITTER[3] if i < 2 else BB_LITTER[2]))
	return im

## Leaf litter: drifts of fallen bamboo blades (lit near the base, a dark undercut) with moss specks.
static func _bb_g_litter(sd: int) -> Image:
	var l: Array = BB_LITTER
	var im := Terrain._base(sd, [l[1], l[2], l[2], l[3]], [0.25, 0.5, 0.8], 8.0)
	Terrain._scatter(im, sd + 1, 8, 0.55, func(m: Image, x: int, y: int, h: int) -> void:
		var o := h % 3
		var ln := 5 + (h >> 3) % 3
		var deep := (h >> 6) % 3 == 0
		for i in ln:
			var dy := 0 if o == 0 else ((i >> 1) if o == 1 else -(i >> 1))
			Terrain._wput(m, x + i, y + dy + 1, l[0])
		for i in ln:
			var dy := 0 if o == 0 else ((i >> 1) if o == 1 else -(i >> 1))
			var col: Color = l[2] if deep else (l[4] if i < 2 else l[3])
			Terrain._wput(m, x + i, y + dy, col))
	Terrain._scatter(im, sd + 2, 9, 0.5, func(m: Image, x: int, y: int, _h: int) -> void:
		Terrain._wput(m, x, y, BB_MOSS[2]); Terrain._wput(m, x + 1, y, BB_MOSS[1]))
	return im

## Stone path: irregular flagstones (cool stone and warm gravel) set in moss joints, each lit on its
## top-left edge and shaded on its bottom-right, with a little pitting. Seamless (torus Voronoi).
static func _bb_g_path(sd: int) -> Image:
	var im := Px.img(64, 64)
	var pts := []
	for gy in 4:
		for gx in 4:
			var h := Px.hash3(gx, gy, sd)
			pts.append(Vector2(gx * 16 + 3 + h % 10, gy * 16 + 3 + (h >> 4) % 10))
	var idx := PackedInt32Array()
	idx.resize(64 * 64)
	var joint := PackedByteArray()
	joint.resize(64 * 64)
	for y in 64:
		for x in 64:
			var d1 := 1e9
			var d2 := 1e9
			var best := 0
			for i in pts.size():
				var p: Vector2 = pts[i]
				var ax := absf(x + 0.5 - p.x)
				var ay := absf(y + 0.5 - p.y)
				ax = minf(ax, 64.0 - ax)
				ay = minf(ay, 64.0 - ay)
				var d := sqrt(ax * ax + ay * ay)
				if d < d1:
					d2 = d1
					d1 = d
					best = i
				elif d < d2:
					d2 = d
			idx[y * 64 + x] = best
			joint[y * 64 + x] = 1 if d2 - d1 < 1.6 else 0
	for y in 64:
		for x in 64:
			var i := y * 64 + x
			if joint[i] == 1:
				im.set_pixel(x, y, BB_MOSS[2] if Px.hash3(x, y, sd + 5) % 5 == 0 else BB_MOSS[1])
				continue
			var kind := Px.hash3(idx[i], 0, sd + 1) % 2
			var r: Array = [P.STONE[1], P.STONE[2], P.STONE[3]] if kind == 0 else [P.GRAVEL[0], P.GRAVEL[1], P.GRAVEL[2]]
			var lit: bool = joint[posmod(y, 64) * 64 + posmod(x - 1, 64)] == 1 or joint[posmod(y - 1, 64) * 64 + x] == 1
			var dark: bool = joint[y * 64 + posmod(x + 1, 64)] == 1 or joint[posmod(y + 1, 64) * 64 + x] == 1
			var k := 1
			if dark:
				k = 0
			elif lit:
				k = 2
			elif Px.noise(x, y, sd + 7 + idx[i], 4.0, 64) > 0.74:
				k = 0
			im.set_pixel(x, y, r[k])
	return im

## Pebble shore: grey sand strewn with small two-row pebbles (stone, gravel, sand), lit top-left.
static func _bb_g_shore(sd: int) -> Image:
	var sa: Array = BB_SAND
	var im := Terrain._base(sd, [sa[1], sa[2], sa[2], sa[3]], [0.25, 0.5, 0.82], 8.0)
	Terrain._scatter(im, sd + 1, 6, 0.75, func(m: Image, x: int, y: int, h: int) -> void:
		var w := 2 + h % 2
		var kind := (h >> 2) % 3
		var r: Array = P.GRAVEL if kind == 0 else (P.STONE if kind == 1 else sa)
		var lo := 0 if kind == 0 else (1 if kind == 1 else 2)
		for i in w:
			Terrain._wput(m, x + i + 1, y + 2, sa[0])
		for i in w:
			Terrain._wput(m, x + i, y, r[lo + 2] if i == 0 else r[lo + 1])
			Terrain._wput(m, x + i, y + 1, r[lo + 1] if i == 0 else r[lo]))
	Terrain._scatter(im, sd + 2, 4, 0.35, func(m: Image, x: int, y: int, _h: int) -> void:
		Terrain._wput(m, x, y, sa[4]))
	return im

## Misty stream: the shared wet water with a few pale glints.
static func _bb_g_stream(sd: int) -> Image:
	var wa: Array = BB_WATER
	var im := _g_water(sd, wa)
	Terrain._scatter(im, sd + 9, 12, 0.35, func(m: Image, x: int, y: int, _h: int) -> void:
		Terrain._wput(m, x, y, wa[4]); Terrain._wput(m, x + 1, y, wa[4]))
	return im

## Tea-terrace soil: tilled earth stepped by two wavy terrace lips per tile (lit lip, dark riser, a
## shadow at its foot), clods and a few weeds.
static func _bb_g_tea(sd: int) -> Image:
	var so: Array = BB_SOIL
	var im := Terrain._base(sd, [so[1], so[2], so[2], so[3]], [0.25, 0.5, 0.8], 8.0)
	Terrain._scatter(im, sd + 1, 6, 0.6, func(m: Image, x: int, y: int, _h: int) -> void:
		Terrain._wput(m, x, y, so[4]); Terrain._wput(m, x + 1, y, so[3]); Terrain._wput(m, x, y + 1, so[1]))
	Terrain._scatter(im, sd + 2, 16, 0.5, func(m: Image, x: int, y: int, _h: int) -> void:
		Terrain._wput(m, x, y, BB_MOSS[3]); Terrain._wput(m, x - 1, y + 1, BB_MOSS[2])
		Terrain._wput(m, x + 1, y + 1, BB_MOSS[2]); Terrain._wput(m, x, y + 1, BB_MOSS[1]))
	for x in 64:
		var ly := 28 + roundi(Px.noise(x, 0, sd, 8.0, 64) * 2.0)
		for rep in 2:
			var y0 := ly + rep * 32
			Terrain._wput(im, x, y0, so[3])
			Terrain._wput(im, x, y0 + 1, so[1])
			Terrain._wput(im, x, y0 + 2, so[1])
			Terrain._wput(im, x, y0 + 3, so[0])
	return im

# --- Bamboo panel ---------------------------------------------------------------------------------

static func _bb_stream_x(y: float) -> float:
	for i in BB_STREAM.size() - 1:
		var a: Array = BB_STREAM[i]
		var b: Array = BB_STREAM[i + 1]
		var ay: float = a[0]
		var by: float = b[0]
		if y <= by:
			var ax: float = a[1]
			var bx: float = b[1]
			return lerpf(ax, bx, clampf((y - ay) / (by - ay), 0.0, 1.0))
	return 7.0

## A one-tile path from a to b (tiles), never over the stream.
static func _bb_path(m: Array, a: Vector2i, b: Vector2i) -> void:
	# 4-connected steps (self-review: diagonal steps touched only at corners, so the path broke apart).
	var dx := absi(b.x - a.x)
	var dy := absi(b.y - a.y)
	var x := a.x
	var y := a.y
	for i in dx + dy + 1:
		if Hub.at(m, x, y) != "~":
			Hub.put(m, x, y, "p")
		if x != b.x and (y == b.y or float(absi(x - a.x)) / dx <= float(absi(y - a.y)) / dy):
			x += signi(b.x - a.x)
		elif y != b.y:
			y += signi(b.y - a.y)

static func _bamboo() -> Dictionary:
	var b := "bio/bamboo/"
	var g := {
		"g": ["bamboo_moss", 6.0, 6.0, 5.0, BB_MOSS[0]],
		"f": ["bamboo_litter", 5.0, 4.0, 4.0, BB_LITTER[0]],
		"p": ["bamboo_path", 3.0, 2.0, 1.0, P.STONE[0]],
		"s": ["bamboo_shore", 3.5, 3.0, 2.5, BB_SAND[0]],
		"T": ["bamboo_tea", 2.5, 2.0, 1.0, BB_SOIL[0]],
		"~": ["bamboo_stream", 0.0, 0.0, 0.0, BB_WATER[0]],
	}
	var m := Hub.grid("g")
	for bl: Array in [[5.0, 8.0, 4.0, 3.0], [26.0, 29.0, 4.0, 3.0], [4.0, 18.0, 3.0, 3.0], [9.0, 3.0, 3.0, 2.0],
			[26.0, 8.0, 3.0, 3.0], [14.0, 30.0, 3.0, 2.5], [29.0, 15.0, 2.5, 2.5]]:
		Hub.blob(m, bl[0], bl[1], bl[2], bl[3], "f", 70 + int(bl[0]), 0.4)
	Hub.fill_rect(m, 21, 18, 28, 24, "T")
	Hub.fill_rect(m, 1, 24, 5, 29, "T")
	for y in Hub.MAP_H:
		var sx := _bb_stream_x(y + 0.5)
		for x in Hub.MAP_W:
			var d := absf(x + 0.5 - sx)
			var wv := 1.05 + 0.25 * Px.noise(x, y, 91, 3.0)
			if d < wv:
				Hub.put(m, x, y, "~")
			elif d < wv + 1.2:
				Hub.put(m, x, y, "s")
	_bb_path(m, Vector2i(20, 15), Vector2i(31, 4))
	_bb_path(m, Vector2i(16, 23), Vector2i(18, 35))
	# the view: the stream and its pebble bank on the left, a mid + short clump at the top right with the
	# red panda in front, stumps and new shoots, the lit lantern by the path, tea rows bottom right
	Hub.stamp(m, 11, 12, ["gggs~~sgff", "gggs~~sgff", "ggss~~sggf", "gss~~~sggp", "ss~~~sggpg", "s~~~sggpgg",
		"s~~sgggpTT", "~~sgggpTTT", "~sggggpTTT", "~sggggpTTT", "~sgggpgTTT"])
	var o: Array = []
	var skip := Rect2i(352, 400, 320, 420)
	Hub.scatter(m, "f", [b + "bamboo_tall0", b + "bamboo_tall1", b + "bamboo_mid0", b + "bamboo_mid1", b + "bamboo_short0"],
		0.45, 31, o, true, skip)
	Hub.scatter(m, "g", [b + "bamboo_short0", b + "bamboo_short1", b + "fern0", b + "fern1", b + "bamboo_mid1"],
		0.1, 32, o, true, skip)
	Hub.scatter(m, "g", [b + "maple0", b + "maple1"], 0.025, 33, o, true, skip)
	Hub.scatter(m, "g", [b + "rock", b + "jade/0"], 0.02, 34, o, false, skip)
	Hub.scatter(m, "s", [b + "regrow/0", b + "stump/0"], 0.04, 35, o, false, skip)
	for y in Hub.MAP_H:
		for x in Hub.MAP_W:
			if m[y][x] == "T":
				var st: int = [3, 2, 1, 0][y % 4]
				o.append(Hub.obj(b + "tea/%d" % st, x + 0.5, y + 27 / 32.0))
	o.append(Hub.obj(b + "bamboo_tall1", 20.3, 14.9, false, true))
	o.append(Hub.obj(b + "bamboo_mid0", 18.6, 16.4, false, true))
	o.append(Hub.obj(b + "bamboo_short1", 17.3, 16.3, true, true))
	o.append(Hub.obj(b + "red_panda/idle", 17.0, 17.4))
	o.append(Hub.obj(b + "tiger/walk", 13.4, 14.9))
	o.append(Hub.obj(b + "panda/walk", 15.6, 21.8))
	o.append(Hub.obj(b + "stump/0", 15.3, 18.9))
	o.append(Hub.obj(b + "stump/1", 16.4, 20.2))
	o.append(Hub.obj(b + "regrow/2", 14.5, 19.6, false, true))
	o.append(Hub.obj(b + "regrow/1", 15.5, 19.9, false, true))
	o.append(Hub.obj(b + "regrow/0", 14.2, 20.8, false, true))
	o.append(Hub.obj(b + "lantern0", 16.6, 18.5))
	o.append(Hub.obj(b + "rock", 14.4, 18.4))
	o.append(Hub.obj(b + "fern1", 13.5, 21.6, false, true))
	o.append(Hub.obj(b + "lantern1", 24.5, 12.8))
	o.append(Hub.obj(b + "jade/1", 7.4, 13.6))
	o.append(Hub.obj(b + "panda/idle", 6.6, 21.5))
	o.append(Hub.obj(b + "tiger/idle", 25.5, 26.6))
	var over: Array = [[b + "mist0", 440, 560, 1.0], [b + "mist1", 410, 650, 1.0], [b + "mist0", 540, 270, 1.0],
		[b + "mist1", 300, 905, 1.0], [b + "mist1", 790, 560, 1.0], [b + "mist0", 170, 300, 1.0]]
	return {"id": "bamboo", "title": "Bamboo grove", "tag": "start planet", "grounds": g, "water": "~",
		"shallow": Color("#5fa89a"), "foam": Color("#d6ecdc"), "nomirror": ["cliff", "farmland", "bamboo_tea", "bamboo_path"],
		"map": Hub.rows(m), "objects": o, "over": over}
