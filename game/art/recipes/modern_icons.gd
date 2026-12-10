extends RefCounted
## v0.2.1 modern-industry art (lane L3 follow-up): HUD icons for the seven modern resources and the
## deposit decals of the two new deposit kinds. Naming contract:
##   icon/saltpeter, icon/steel, icon/oil, icon/fuel, icon/gunpowder, icon/explosive, icon/engine
##                                                           16x16, origin (8, 8)   (Defs.RES_NAMES 15..21)
##   deposit/saltpeter/0..3, deposit/oil/0..3               32x32, origin (16, 16) = tile centre
## Same rules as icons.gd / industry_fx.gd: palette colours only, one INK outline per silhouette, INK_SOFT
## seams between parts, light from the top-left, icon art inside the 14x14 box (pixels 1..14).
## Appended last in Art.RECIPES, so every sprite drawn before stays identical.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const I = preload("res://game/art/recipes/icons.gd")
const IFX = preload("res://game/art/recipes/industry_fx.gd")

const N := 16
const ORIGIN := Vector2i(8, 8)
const DEPOSIT := 32
const DEPOSIT_ORIGIN := Vector2i(16, 16)
const DEPOSIT_VARIANTS := 4

static func build(s, seed: int) -> void:
	s.add("icon/saltpeter", IFX._ink(_saltpeter_icon()), ORIGIN)
	s.add("icon/steel", IFX._ink(_steel_icon()), ORIGIN)
	s.add("icon/oil", IFX._ink(_oil_icon()), ORIGIN)
	s.add("icon/fuel", IFX._ink(_fuel_icon()), ORIGIN)
	s.add("icon/gunpowder", IFX._ink(_gunpowder_icon()), ORIGIN)
	s.add("icon/explosive", IFX._ink(_explosive_icon()), ORIGIN)
	s.add("icon/engine", IFX._ink(_engine_icon()), ORIGIN)
	for v in DEPOSIT_VARIANTS:
		s.add("deposit/saltpeter/%d" % v, _saltpeter_deposit(seed, v), DEPOSIT_ORIGIN)
		s.add("deposit/oil/%d" % v, _oil_deposit(seed, v), DEPOSIT_ORIGIN)

# --- Ramps (palette colours only) --------------------------------------------------------------------

## Saltpeter: chalky cream crystals going white on the lit facets (stone is blue-grey, flour is a sack).
static func _nitre() -> Array:
	return [P.CLOTH_CREAM[0], P.CANVAS[1], P.CLOTH_CREAM[2], P.CANVAS[3], P.METAL[4]]

## Crude oil / black powder: near-black purple with a cold sheen.
static func _crude() -> Array:
	return [P.STALKER[0], P.STALKER[1], P.MOUNTAIN[1], P.STALKER[2], P.STALKER[3]]

# --- Resource icons ----------------------------------------------------------------------------------

## Saltpeter: a heap of three chalky white crystal lumps.
static func _saltpeter_icon() -> Image:
	var im := Px.img(N, N)
	var rg := Px.rng(4151, 0)
	_lump(im, 7.0, 6.5, 5.2, rg)
	_lump(im, 4.5, 11.5, 3.4, rg)
	_lump(im, 10.5, 11.0, 4.0, rg)
	return im

static func _lump(im: Image, cx: float, cy: float, r: float, rg: RandomNumberGenerator) -> void:
	IFX._layer(im, IFX._chunk(N, N, cx, cy, r, _nitre(), 0, 4, rg, P.WHITE, 2, 6, 0.85))

## Steel: an I-beam lying left to right, its I-shaped end face towards the viewer on the left.
static func _steel_icon() -> Image:
	var im := Px.img(N, N)
	var beam := Px.img(N, N)
	Px.rect(beam, 4, 3, 11, 2, P.METAL[3])        # top flange, lit
	Px.rect(beam, 4, 3, 11, 1, P.METAL[4])
	Px.rect(beam, 4, 5, 11, 6, P.METAL[1])        # recessed web, in shadow
	Px.rect(beam, 4, 5, 11, 1, P.METAL[0])        # under the top flange
	Px.rect(beam, 4, 11, 11, 2, P.METAL[2])       # bottom flange
	Px.rect(beam, 14, 3, 1, 10, P.METAL[0])       # far end
	for x in [7, 10, 13]:
		Px.put(beam, x, 8, P.METAL[3])            # rivets on the web
	I._layer(im, beam)
	var face := Px.img(N, N)                      # the I profile at the near end
	Px.rect(face, 1, 3, 5, 2, P.METAL[4])
	Px.rect(face, 2, 5, 3, 6, P.METAL[3])
	Px.rect(face, 1, 11, 5, 2, P.METAL[3])
	Px.rect(face, 4, 5, 1, 6, P.METAL[2])
	I._layer(im, face)
	return im

## Oil: one big glossy black drop with a cold highlight.
static func _oil_icon() -> Image:
	var im := Px.img(N, N)
	var ramp := _crude()
	Px.poly(im, I._pts([8, 1, 9, 1, 13, 8, 3, 8]), ramp[1])
	Px.shaded_ellipse(im, 8.0, 9.5, 5.5, 5.0, ramp, 0, 3)
	Px.rect(im, 8, 2, 1, 4, ramp[2])              # lit edge of the tip
	Px.rect(im, 5, 8, 1, 3, ramp[4])              # sheen
	Px.put(im, 6, 7, P.ICE[2])
	Px.put(im, 5, 11, ramp[3])
	return im

## Fuel: a red steel drum with two raised bands and a brass bung on the lid.
static func _fuel_icon() -> Image:
	var im := Px.img(N, N)
	var drum := Px.img(N, N)
	Px.rect(drum, 3, 3, 10, 12, P.CLOTH_RED[1])
	Px.rect(drum, 4, 3, 2, 12, P.CLOTH_RED[2])     # lit side
	Px.rect(drum, 4, 4, 1, 10, P.CLOTH_RED[3])
	Px.rect(drum, 11, 3, 2, 12, P.CLOTH_RED[0])    # shadow side
	for y in [6, 11]:
		Px.rect(drum, 3, y, 10, 1, P.METAL[2])
		Px.rect(drum, 11, y, 2, 1, P.METAL[1])
	Px.rect(drum, 3, 2, 10, 1, P.METAL[3])         # rim
	Px.rect(drum, 4, 1, 8, 1, P.METAL[2])          # lid
	I._layer(im, drum)
	var bung := Px.img(N, N)
	Px.rect(bung, 9, 1, 2, 1, P.BRASS[3])
	Px.put(bung, 9, 1, P.BRASS[4])
	I._layer(im, bung)
	return im

## Gunpowder: a small wooden keg with iron hoops and a heap of black powder spilled in front.
static func _gunpowder_icon() -> Image:
	var im := Px.img(N, N)
	var keg := Px.img(N, N)
	Px.rect(keg, 2, 3, 9, 10, P.PLANK[2])
	Px.rect(keg, 1, 5, 11, 6, P.PLANK[2])          # the keg's belly
	Px.rect(keg, 2, 4, 2, 8, P.PLANK[3])           # lit staves
	Px.rect(keg, 9, 3, 2, 10, P.PLANK[1])          # shadow staves
	Px.rect(keg, 11, 5, 1, 6, P.PLANK[0])
	for x in [4, 6, 8]:
		Px.rect(keg, x, 4, 1, 8, P.PLANK[1])       # stave joints
	for y in [4, 11]:
		Px.rect(keg, 2, y, 9, 1, P.METAL[1])       # hoops
	Px.rect(keg, 3, 2, 7, 1, P.WOOD[1])            # lid
	I._layer(im, keg)
	var heap := Px.img(N, N)
	Px.shaded_ellipse(heap, 11.0, 12.0, 4.0, 2.8, _crude(), 0, 3)
	Px.put(heap, 10, 10, P.METAL[3])               # glint
	I._layer(im, heap)
	return im

## Explosive: three red dynamite sticks tied with a cream band, a fuse with a spark.
static func _explosive_icon() -> Image:
	var im := Px.img(N, N)
	for st in [[2, 6], [9, 6], [5, 5]]:            # back two, then the front stick
		var stick := Px.img(N, N)
		Px.rect(stick, st[0], st[1], 4, 9, P.CLOTH_RED[1])
		Px.rect(stick, st[0], st[1], 1, 9, P.CLOTH_RED[2])
		Px.rect(stick, st[0] + 3, st[1], 1, 9, P.CLOTH_RED[0])
		Px.rect(stick, st[0], st[1], 4, 1, P.CLOTH_RED[3])
		Px.rect(stick, st[0], 10, 4, 2, P.CLOTH_CREAM[2])     # the band
		Px.rect(stick, st[0] + 3, 10, 1, 2, P.CLOTH_CREAM[1])
		I._layer(im, stick)
	var fuse := Px.img(N, N)
	Px.line(fuse, 7, 4, 10, 2, P.ROPE[1])
	Px.put(fuse, 11, 1, P.FIRE[3])
	Px.put(fuse, 12, 1, P.FIRE[4])
	Px.put(fuse, 11, 2, P.FIRE[2])
	I._layer(im, fuse)
	return im

## Engine: a grey cylinder block with three heads on top and a brass flywheel on the right.
static func _engine_icon() -> Image:
	var im := Px.img(N, N)
	var block := Px.img(N, N)
	Px.rect(block, 1, 6, 10, 8, P.METAL[2])
	Px.rect(block, 1, 6, 10, 1, P.METAL[3])
	Px.rect(block, 9, 6, 2, 8, P.METAL[1])
	Px.rect(block, 1, 13, 10, 1, P.METAL[0])
	for x in [3, 6]:
		Px.rect(block, x, 8, 1, 4, P.METAL[1])     # ribs
	I._layer(im, block)
	for x in [1, 4, 7]:
		var head := Px.img(N, N)
		Px.rect(head, x, 2, 3, 4, P.METAL[3])
		Px.rect(head, x, 2, 3, 1, P.METAL[4])
		Px.rect(head, x + 2, 3, 1, 3, P.METAL[1])
		I._layer(im, head)
	var wheel := Px.img(N, N)
	Px.shaded_ellipse(wheel, 12.5, 10.0, 2.6, 3.4, P.BRASS, 1, 4)
	Px.put(wheel, 12, 10, P.BRASS[0])              # hub
	I._layer(im, wheel)
	return im

# --- Deposit decals ----------------------------------------------------------------------------------

## Saltpeter: a white crust of small crystal lumps on a pale salt-stained patch.
static func _saltpeter_deposit(seed: int, v: int) -> Image:
	var rg := Px.rng(seed + 7303, v)
	var ramp := _nitre()
	var mx := 16.0 + rg.randf_range(-2.5, 2.5)
	var my := 15.5 + rg.randf_range(-1.5, 2.0)
	var mr := rg.randf_range(4.6, 5.8)
	var chunks: Array = [[mx, my, mr]]
	var n := 3 + (v + rg.randi_range(0, 2)) % 3
	var a0 := rg.randf() * TAU
	for i in n:
		var a := a0 + i * TAU / n + rg.randf_range(-0.35, 0.35)
		var r := rg.randf_range(2.0, 3.4)
		var dist := mr * 0.8 + r * 0.6
		chunks.append([clampf(mx + cos(a) * dist, 4.0 + r, 28.0 - r), clampf(my + 1.0 + sin(a) * dist * 0.75, 4.0 + r, 27.0 - r), r])
	chunks.sort_custom(func(p, q): return p[1] < q[1])
	var im := Px.img(DEPOSIT, DEPOSIT)
	for c in chunks:
		var r: float = c[2]
		IFX._layer(im, IFX._chunk(DEPOSIT, DEPOSIT, c[0], c[1], r, ramp, 0, 4, rg, P.WHITE, 2 if r > 4.0 else 1, 6 if r > 4.0 else 5))
	IFX._outline(im, P.INK)
	var out := Px.img(DEPOSIT, DEPOSIT)
	Px.ellipse(out, mx, my + 1.5, mr + 6.0, (mr + 6.0) * 0.6, Color(ramp[3], 0.3))
	Px.paste(out, im, 0, 0)
	return out

## Oil: a black seep pooling on the ground, a cold sheen across it and a few bubbles at the edge.
static func _oil_deposit(seed: int, v: int) -> Image:
	var rg := Px.rng(seed + 7304, v)
	var ramp := _crude()
	var mx := 16.0 + rg.randf_range(-2.5, 2.5)
	var my := 16.0 + rg.randf_range(-1.5, 1.5)
	var rx := rg.randf_range(6.5, 8.5)
	var im := Px.img(DEPOSIT, DEPOSIT)
	Px.ellipse(im, mx, my, rx, rx * 0.55, ramp[1])
	for k in 2 + v % 2:                            # ragged lobes
		var a := rg.randf() * TAU
		var lr := rg.randf_range(2.5, 3.8)
		Px.ellipse(im, clampf(mx + cos(a) * rx * 0.8, 4.0 + lr, 28.0 - lr), clampf(my + sin(a) * rx * 0.45, 4.0 + lr, 27.0 - lr), lr, lr * 0.6, ramp[1])
	Px.ellipse(im, mx + 0.5, my + 0.5, rx * 0.6, rx * 0.3, ramp[0])   # deeper middle
	var sx := roundi(mx - rx * 0.45)
	var sy := roundi(my - rx * 0.25)
	Px.rect(im, sx, sy, roundi(rx * 0.5), 1, ramp[3])  # sheen
	Px.put(im, sx + 1, sy - 1, ramp[4])
	Px.put(im, sx, sy + 1, P.ICE[1])
	for k in 1 + v % 3:                            # bubbles
		var bx := roundi(mx + rg.randf_range(-rx * 0.5, rx * 0.5))
		var by := roundi(my + rg.randf_range(0.0, rx * 0.3))
		Px.put(im, bx, by, ramp[2])
	IFX._outline(im, P.INK_SOFT)
	var out := Px.img(DEPOSIT, DEPOSIT)
	Px.ellipse(out, mx, my + 1.0, rx + 3.0, (rx + 3.0) * 0.6, Color(ramp[0], 0.22))
	Px.paste(out, im, 0, 0)
	return out
