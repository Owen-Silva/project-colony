extends RefCounted
## v0.2.4 LV-E: every level look the sim can produce (Levels.look(b)) as one sprite name and one image.
## levels_art.gd keeps the hand-drawn signature pieces (homes L3-L7, farm L4/L7, works L4/L7, storage L4/L7); this
## file draws the levels between them and the other families (ranch, mine, research, power, gather, wind) with one
## parametric recipe in the same rules: 3x3 lot canvas 104 px wide (wind 1x1: 40 px), origin = bottom-centre of the
## front row, INK outline, light from the top-left, cel bands, materials by stage (L2 stone, L3 brick + slate, L4 tan
## brick + cornice, L5 concrete ribbons, L6 blue curtain glass + steel, L7 white ceramic ribs + violet glass +
## gardens) and lit windows only in palette.KEYED colours. Each family has its own roof signature and yard props.
## Pure static functions on their own Images (Px.hash3 / seeded RNG only): safe on a WorkerThreadPool task, same
## seed -> same pixels.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const LA = preload("res://game/art/levels_art.gd")
const WA = preload("res://game/art/works_art.gd")

const SEED := 20261205
const W := 104
const TALL_PX := 48       # a sprite rising more than this above its lot's back edge is "tall" (fade / cut-away)
const LOT_PX := 96        # a 3x3 lot's depth in art px

## Sim family -> levels_art family name, for the levels levels_art draws by hand.
const LA_FAM := {"homes": "home", "farm": "farm", "works": "workshop", "storage": "storage"}
## Families whose level art differs per kind (the sprite key keeps ":kind").
const PER_KIND := {"works": true, "gather": true}
## The recipe's accent ramp (sign board, roof stripe, crates) for a works kind.
const ACCENT := {"sawmill": P.LEATHER, "mill": P.THATCH, "bakery": P.ROOF, "weaver": P.CLOTH_TEAL, "mason": P.WOOL,
	"smelter": P.CLOTH_RED, "machine_shop": P.METAL, "kiln": P.BRICK, "cement_works": P.CONCRETE, "glassworks": P.GLASS,
	"steel_mill": P.SLATE, "electronics_plant": P.STAMINA, "alloy_foundry": P.SCIFI}

## Works kinds whose L1 is not one of today's building sprites: drawn here, lazily, as "lv/works_1:<kind>".
const NEW_L1 := ["kiln", "cement_works", "glassworks", "electronics_plant", "alloy_foundry"]
## Of those, the ones whose L1 is already a modern plant (concrete and glass, flat roof).
const MODERN_L1 := ["electronics_plant", "alloy_foundry"]

## Facade height per family per level (index = level; 0 = drawn by levels_art or not a level of that family).
const FACADE := {
	"storage": [0, 0, 0, 40, 0, 78, 124, 0],
	"farm": [0, 0, 22, 30, 0, 54, 170, 0],
	"works": [0, 0, 36, 50, 0, 80, 120, 0],
	"ranch": [0, 0, 40, 48, 56, 64, 120, 196],
	"mine": [0, 0, 26, 30, 38, 46, 58, 74],
	"research": [0, 0, 30, 48, 70, 100, 140, 230],
	"power": [0, 0, 34, 44, 54, 64, 30, 50],
	"gather": [0, 0, 22, 28, 34, 0, 0, 0],
}

# --- Names --------------------------------------------------------------------------------------------------------

## The atlas sprite for a look ("homes_5", "works_4:sawmill", "mine_3:mine"): today's building sprite for the levels
## that are today's kinds (homes L0-L2, storage L1-L2, every family's L1), else "lv/<look>" (":kind" kept only where the
## art differs per kind).
static func sprite_name(look: String, kind: String) -> String:
	var p := parse(look)
	if p.is_empty():
		return "building/" + look
	var fam: String = p.fam
	var l: int = p.lv
	if fam == "homes" and l <= 2:
		return "building/" + ["shelter", "house", "stone_house"][maxi(l, 0)]
	if fam == "storage" and l <= 2:
		return "building/" + ("storage" if l <= 1 else "warehouse")
	if l <= 1:
		if fam == "works" and LA.WORKS_GOODS.has(kind):   # every works kind: lit glass at night from L1 on
			return "lv/works_1:" + kind
		return "building/" + kind
	if PER_KIND.has(fam):
		return "lv/%s_%d:%s" % [fam, l, kind]
	return "lv/%s_%d" % [fam, l]

## {"fam", "lv", "kind"} of a look key, or {} for a kind without levels.
static func parse(look: String) -> Dictionary:
	var k := look.trim_prefix("lv/")
	var kind := ""
	var c := k.find(":")
	if c >= 0:
		kind = k.substr(c + 1)
		k = k.substr(0, c)
	var u := k.rfind("_")
	if u < 0 or not k.substr(u + 1).is_valid_int():
		return {}
	return {"fam": k.substr(0, u), "lv": k.substr(u + 1).to_int(), "kind": kind}

# --- Images -------------------------------------------------------------------------------------------------------

## The image of a level sprite name ("lv/..."), outlined and cropped (origin = (w / 2, h - 2)); null if not a level.
static func image_for(name: String, seed: int = SEED) -> Image:
	var p := parse(name)
	if p.is_empty():
		return null
	var fam: String = p.fam
	var l: int = p.lv
	var kind: String = p.kind
	var acc: Array = ACCENT.get(kind, P.BRASS)
	if fam == "works" and l <= 1:
		return _l1(kind, seed) if NEW_L1.has(kind) else _finish(WA.l1(kind, seed, acc))
	if fam == "works" and (l == 2 or l == 3 or l == 5):
		return _finish(WA.block(l, kind, seed, acc))
	if LA_FAM.has(fam) and LA.drawn(LA_FAM[fam]).has(l):
		var la_im: Image = LA.image(LA_FAM[fam], l, seed, acc if fam == "works" else [], kind if fam == "works" else "")
		if la_im != null:
			return la_im
	if fam == "wind":
		return _turbine(l)
	var im: Image = _block(fam, l, kind, seed, acc)
	if im == null:
		return null
	B._outline(im, P.INK)
	return _crop_top(im)

static func _finish(im: Image) -> Image:
	if im == null:
		return null
	B._outline(im, P.INK)
	return _crop_top(im)

static func origin(im: Image) -> Vector2i:
	return Vector2i(im.get_width() / 2, im.get_height() - 2)

## Art px the sprite rises above its lot's back edge (0 for low ones). The fade / cut-away acts when > TALL_PX.
static func tall_px(im: Image, lot_tiles: int = 3) -> int:
	return maxi(0, im.get_height() - 2 - lot_tiles * 32)

static func _crop_top(im: Image) -> Image:
	var u := im.get_used_rect()
	var top := maxi(0, u.position.y - 2)
	if top == 0:
		return im
	return im.get_region(Rect2i(0, top, im.get_width(), im.get_height() - top))

## L1 of a works kind that has no building sprite yet (NEW_L1): its own 2x2 lot, like today's L1 works: a small
## hall (brick under a tile roof, or concrete ribbons under a flat deck for the modern ones), the kind's plant
## beside it and its goods in front. Origin (36, 96) like a building/ 2x2 sprite.
static func _l1(kind: String, seed: int) -> Image:
	var acc: Array = ACCENT.get(kind, P.BRASS)
	var modern := MODERN_L1.has(kind)
	var r := Px.rng(seed, 700 + hash(kind) % 997)
	var im := B._canvas(2, 2, B.R2)                # 72 x 98, footprint rows 33..96
	var by := im.get_height() - 2
	var fb := by - 4                               # the hall's foot
	var hx := 4
	var hw := 40
	var wt := fb - 30
	for k in 10:                                   # trodden yard chips
		var cx := 2 + Px.hash3(k, seed, 701) % 66
		Px.rect(im, cx, by - 1 - Px.hash3(k, seed, 702) % 3, 2, 1, P.GRAVEL[2] if k % 2 else P.GRAVEL[1])
	var wl := B._lay(im)
	if modern:
		LA._ribbons(wl, hx, wt, hw, 30, 10, seed, 703)
	else:
		B._masonry(wl, hx, wt, hw, 30, r, 3, LA.BRICK)
		Px.rect(wl, hx, wt, 1, 30, LA.BRICK[4])
		LA._win(wl, hx + 5, wt + 9, 6, 8, true, P.WOOD[1])
	Px.rect(wl, hx + 22, wt + 12, 11, 18, P.INK)                       # the open hall door
	Px.rect(wl, hx + 22, wt + 12, 11, 2, P.INK_SOFT)
	B._box(wl, hx + 20, wt + 6, 15, 5, acc[3], acc[2], acc[1])         # the trade's sign board
	B._stamp(im, wl)
	var rf := B._lay(im)
	if modern:
		LA._deck(rf, hx - 1, wt - 7, hw + 2, 8, LA.CONCRETE, P.CONCRETE, seed + 11)
		Px.rect(rf, hx - 1, wt - 1, hw + 2, 1, acc[2])
	else:
		B._shingles(rf, B._pv([hx + 6, wt - 18, hx + hw - 6, wt - 18, hx + hw + 4, wt + 2, hx - 4, wt + 2]), P.ROOF, 2, 4, 6, seed + 17)
		Px.line(rf, hx + 5, wt - 17, hx - 5, wt + 1, P.ROOF[4])
		Px.line(rf, hx + hw - 5, wt - 17, hx + hw + 3, wt + 1, P.ROOF[0])
		Px.rect(rf, hx - 4, wt + 1, hw + 8, 2, P.WOOD[1])
		Px.rect(rf, hx + 5, wt - 21, hw - 10, 4, P.ROOF[1])
		Px.rect(rf, hx + 5, wt - 21, hw - 10, 1, P.ROOF[3])
	B._stamp(im, rf)
	LA.works_sig(im, kind, 58, fb + 2, 58 if modern else 60, 5 if modern else 3, acc)
	var g := B._lay(im)
	LA.works_goods(g, kind, 2, by, acc)
	B._stamp(im, g)
	B._outline(im, P.INK)
	return _crop_top(im)

# --- The parametric building ---------------------------------------------------------------------------------------

static func _block(fam: String, l: int, kind: String, seed: int, acc: Array) -> Image:
	var rows: Array = FACADE.get(fam, [])
	if l < 2 or l >= rows.size() or int(rows[l]) <= 0:
		return null
	var f := int(rows[l])
	var by := 12 + f + 230
	var im := Px.img(W, by + 2)
	var r := Px.rng(seed, 900 + l * 17 + hash(fam + kind) % 997)
	var salt := 900 + l * 31 + (hash(fam) % 89)
	var yard := 12 if l <= 3 else 10
	if fam == "ranch" and l <= 5:
		yard = 50                         # like the L1 ranch: the barn at the back, a paddock in front
	var fb := by - yard                   # facade foot (the yard lies in front of it)
	var x0 := 12
	var x1 := 92
	match fam:
		"farm":
			if l <= 3:
				x0 = 54
		"gather":
			x0 = 54
		"works":
			x1 = 72                       # the kind's own plant stands to the right of the hall
		"ranch":
			if l <= 4:
				x0 = 16
			x1 = 76 if l <= 5 else 62
		"mine":
			x1 = 62
		"power":
			if l == 6:
				x0 = 60
			elif l == 4 or l == 5:
				x0 = 42
	_yard(im, fam, l, kind, by, fb, x0, x1, r, seed, acc)
	# a tall facade gets a setback: a full-width podium, a ledge, then a narrower tower
	var top := _facade(im, fam, l, x0, x1, fb - f, f, seed, salt, r, acc)
	_roof(im, fam, l, kind, x0, x1, top, fb, seed, r, acc)
	if fam == "works":
		LA.works_sig(im, kind, 85, fb + 1, clampi(f + 18, 44, 84), l, acc)
	_front(im, fam, l, kind, x0, x1, fb, by, r, acc)
	return im

## The wall of the main block (and the tower above a setback). Returns the roof line [x0, x1, y] of the topmost part.
static func _facade(im: Image, fam: String, l: int, x0: int, x1: int, ft: int, f: int, seed: int, salt: int, r: RandomNumberGenerator, acc: Array) -> Array:
	if f > 96:
		var pod := maxi(30, f * 3 / 10)
		var ledge := 6
		var tx0 := x0 + 10
		var tx1 := x1 - 10
		var tt := ft + ledge
		_wall(im, l, tx0, tt, tx1 - tx0, f - pod - ledge, seed, salt + 1, r)
		LA._deck(im, x0 - 1, ft + f - pod - ledge, x1 - x0 + 2, ledge + 2, _rim(l), P.CONCRETE, seed + 3)
		if l >= 7:
			LA._garden(im, (x0 + x1) / 2, ft + f - pod - ledge + 2, (x1 - x0) / 2 - 2, seed + 5, 4)
		elif l >= 5:
			for k in 3:
				LA._bush(im, x0 + 8 + k * ((x1 - x0 - 16) / 2), ft + f - pod, 4)
		_wall(im, l, x0, ft + f - pod, x1 - x0, pod, seed, salt, r)
		return [tx0, tx1, tt]
	_wall(im, l, x0, ft, x1 - x0, f, seed, salt, r)
	return [x0, x1, ft]

## One wall in the level's material, with its windows.
static func _wall(im: Image, l: int, x: int, y: int, w: int, h: int, seed: int, salt: int, r: RandomNumberGenerator) -> void:
	match l:
		2, 3:
			var wl := B._lay(im)
			B._masonry(wl, x, y, w, h, r, 5 if l == 2 else 3, P.STONE if l == 2 else LA.BRICK)
			B._stamp(im, wl)
			Px.rect(im, x, y, 1, h, (P.STONE if l == 2 else LA.BRICK)[4])
			_grid(im, x, y, w, h, 22 if l == 2 else 20, 5 if l == 2 else 6, seed, salt, 40, P.WOOD[1] if l == 2 else P.STONE[4])
		4:
			LA._face(im, x, y, w, h, LA.TAN, 2)
			for yy in range(y + 3, y + h, 3):
				Px.rect(im, x + 1, yy, w - 3, 1, LA.TAN[1] if (yy / 3) % 2 == 0 else LA.TAN[3])
			_grid(im, x, y + 4, w, h - 4, 18, 6, seed, salt, 38, LA.TAN[4])
			Px.rect(im, x - 1, y, w + 2, 2, LA.TAN[4])
			Px.rect(im, x - 1, y + 2, w + 2, 1, LA.TAN[1])
		5:
			LA._ribbons(im, x, y, w, h, 12, seed, salt)
		6:
			LA._curtain(im, x, y, w, h, LA.GLASS, 8, 10, 32, seed + salt, 6)
			Px.rect(im, x, y, 2, h, P.METAL[3])
			Px.rect(im, x + w - 2, y, 2, h, P.METAL[1])
		_:
			LA._curtain(im, x, y, w, h, LA.SCIFI, 6, 8, 36, seed + salt, 5)
			for rx in range(x + 2, x + w - 3, 14):
				Px.rect(im, rx, y, 2, h, LA.CERAMIC[4])
				Px.rect(im, rx + 2, y, 1, h, LA.CERAMIC[1])
			Px.rect(im, x, y, 2, h, LA.CERAMIC[3])

## A grid of windows (storey `sh` px, window `ww` wide), ~pct % lit (KEYED glass).
static func _grid(im: Image, x: int, y: int, w: int, h: int, sh: int, ww: int, seed: int, salt: int, pct: int, frame: Color) -> void:
	var cols := maxi(1, (w - 6) / 13)
	var gap := (w - cols * ww) / (cols + 1)
	var dark: Array = []                               # [x, y, h] of each unlit window
	var any_lit := false
	for j in maxi(1, h / sh):
		var wy := y + j * sh + 5
		var wh := mini(sh / 2, h - (wy - y) - 4)
		if wh < 3:
			continue
		for i in cols:
			var wx := x + gap + i * (ww + gap)
			var lit := LA._lit(seed, salt, i, j, pct)
			LA._win(im, wx, wy, ww, wh, lit, frame)
			any_lit = any_lit or lit
			if not lit:
				dark.append([wx, wy, wh])
	if not any_lit and not dark.is_empty():           # a small wall still shows one warm window at night
		var d: Array = dark[Px.hash3(seed, salt, 211) % dark.size()]
		LA._win(im, d[0], d[1], ww, d[2], true, frame)

static func _rim(l: int) -> Array:
	return LA.CERAMIC if l >= 7 else (P.METAL if l == 6 else LA.CONCRETE)

## Roof and the family's roof signature (chimneys, masts, domes, headframes, towers).
static func _roof(im: Image, fam: String, l: int, kind: String, x0: int, x1: int, top: Array, fb: int, seed: int, r: RandomNumberGenerator, acc: Array) -> void:
	var rx0: int = top[0]
	var rx1: int = top[1]
	var ry: int = top[2]
	var cx := (rx0 + rx1) / 2
	if l <= 3 or (fam == "ranch" and l == 4):
		var ramp: Array = P.ROOF if l == 2 else LA.SLATE
		if fam == "ranch":
			ramp = P.ROOF
		var rh := 20 if l == 2 else 24
		var pts := B._pv([rx0 - 3, ry, rx1 + 3, ry, rx1 - 8, ry - rh, rx0 + 8, ry - rh])
		var q := 0
		if fam == "ranch":                 # a barn's gambrel: steep lower slopes, a flatter top
			q = (rx1 - rx0) / 4
			pts = B._pv([rx0 - 3, ry, rx1 + 3, ry, rx1 - 1, ry - rh * 3 / 5, cx + q, ry - rh, cx - q, ry - rh, rx0 + 1, ry - rh * 3 / 5])
		var rl := B._lay(im)
		B._shingles(rl, pts, ramp, 2, 4, 6, seed + l)
		if fam != "ranch":
			Px.rect(rl, rx0 + 8, ry - rh, rx1 - rx0 - 16, 2, ramp[4])
		else:                              # the ridge, then the hay-loft door under it
			Px.rect(rl, cx - q, ry - rh, 2 * q, 2, ramp[4])
			Px.rect(rl, cx - 4, ry - rh + 4, 8, 8, P.WOOD[1])
			Px.rect(rl, cx - 3, ry - rh + 5, 6, 6, P.WHEAT[2])
			Px.rect(rl, cx - 3, ry - rh + 5, 6, 1, P.WHEAT[3])
		B._stamp(im, rl)
		ry -= rh
	else:
		var d := 12 if l <= 5 else 16
		LA._deck(im, rx0 - 1, ry - d, rx1 - rx0 + 2, d + 1, _rim(l), LA.CONCRETE if l < 7 else LA.CERAMIC, seed + 7)
		if fam == "works" or fam == "storage":
			Px.rect(im, rx0 + 1, ry - d + 1, rx1 - rx0 - 2, 1, acc[2])
		ry -= d / 2
	match fam:
		"works":
			if l <= 3:                       # a short brick stack; the kind's plant beside the hall says the rest
				_stack(im, rx1 - 16, ry + 2, 22 + l * 4, LA.BRICK, false)
			if l == 5:
				for sx in range(rx0 + 4, rx1 - 12, 14):
					var t := B._lay(im)
					Px.poly(t, B._pv([sx, ry + 4, sx + 12, ry + 4, sx + 12, ry - 6]), LA.CONCRETE[3])
					Px.line(t, sx + 2, ry + 3, sx + 11, ry - 4, LA.GLASS[3])
					B._stamp(im, t)
			if l == 6:
				var pipe := B._lay(im)
				var pw := mini(30, rx1 - rx0 - 12)
				B._box(pipe, rx0 + 6, ry - 14, pw, 14, P.METAL[3], P.METAL[2], P.METAL[1])
				Px.rect(pipe, rx0 + 6, ry - 9, pw, 2, acc[2])
				Px.rect(im, rx0 + 8 + pw, ry - 2, 2, 2, LA.BEACON)
				B._stamp(im, pipe)
		"storage":
			if l == 5:
				_lattice(im, cx - 26, ry - 26, 52, 26, P.METAL)
				var hook := B._lay(im)
				B._box(hook, cx - 4, ry - 22, 9, 6, acc[3], acc[2], acc[1])
				B._stamp(im, hook)
			elif l == 6:
				var pad := B._lay(im)
				Px.ellipse(pad, float(cx), float(ry - 2), 18.0, 6.0, LA.CONCRETE[2])
				Px.ellipse(pad, float(cx), float(ry - 2), 14.0, 4.0, LA.CONCRETE[3])
				B._stamp(im, pad)
				LA._neon(im, cx - 10, ry - 2, 21)
				LA._drone(im, cx + 6, ry - 22, acc)
			else:
				_stack(im, rx1 - 16, ry + 2, 22, LA.BRICK, false)
		"farm":
			if l == 3:
				_water_tower(im, rx1 + 2, fb - 4, 44)
			elif l == 5:
				for gx in range(rx0 + 4, rx1 - 10, 16):
					var gh := B._lay(im)
					Px.poly(gh, B._pv([gx, ry + 2, gx + 14, ry + 2, gx + 7, ry - 8]), LA.GLASS[4])
					Px.line(gh, gx + 7, ry - 8, gx + 7, ry + 1, P.METAL[3])
					B._stamp(im, gh)
			elif l == 6:
				for k in 3:
					LA._tree(im, rx0 + 12 + k * ((rx1 - rx0 - 24) / 2), ry + 2, 7)
			else:
				_stack(im, rx1 - 10, ry + 4, 12, P.STONE, false)
		"ranch":
			_silos(im, 91, fb, l)
			if l == 7:
				LA._garden(im, cx, ry + 2, (rx1 - rx0) / 2 - 3, seed + 9, 3)
		"mine":
			_headframe(im, 80, fb + 4, l)
		"research":
			if l == 2:
				_stack(im, rx1 - 12, ry + 3, 14, P.STONE, false)
			elif l <= 4:
				_dome(im, cx, ry + 2, 10 + l * 2, P.METAL if l == 3 else P.BRASS)
			elif l == 5:
				_clock_tower(im, cx, ry + 2, 40)
			elif l == 6:
				_dish(im, rx1 - 14, ry + 2)
				LA._neon(im, rx0 + 2, ry + 1, rx1 - rx0 - 4)
			else:
				_spire_ring(im, cx, ry + 2, 54)
		"power":
			if l <= 3:
				for k in l - 1:
					_stack(im, rx1 - 12 - k * 20, ry + 2, 46 + l * 8, LA.BRICK, false)
			elif l <= 5:
				_stack(im, rx1 - 10, ry + 2, 50, LA.CONCRETE, true)
				_cooling(im, 12, fb + 2, 30 + (l - 4) * 18)
			elif l == 6:
				_solar_tower(im, 30, fb + 2, 150)
			else:
				_torus(im, cx, ry + 2)
		"gather":
			if l >= 3:
				_stack(im, rx1 - 8, ry + 3, 12 + l * 3, P.METAL, false)

## The yard in front of and beside the block: paving by stage and the family's props.
static func _yard(im: Image, fam: String, l: int, kind: String, by: int, fb: int, x0: int, x1: int, r: RandomNumberGenerator, seed: int, acc: Array) -> void:
	var pave: Array = P.GRAVEL if l <= 3 else LA.CONCRETE
	var g := B._lay(im)
	Px.rect(g, 6, fb - 2, 92, by - fb + 1, pave[2])
	Px.rect(g, 6, fb - 2, 92, 1, pave[3])
	for i in 24:
		Px.put(g, 7 + Px.hash3(i, seed, l) % 90, fb + Px.hash3(i, seed, 7) % maxi(1, by - fb - 1), pave[1])
	B._stamp(im, g)
	var lx := 8
	var rx := x0 - 4                       # the free strip left of the block
	match fam:
		"farm":
			if l <= 3:
				_field(im, lx, fb - 40, rx - lx, 40, l, seed)
				if l == 3:
					Px.rect(im, lx, fb - 21, rx - lx, 2, P.WATER[3])
					Px.rect(im, lx, fb - 19, rx - lx, 1, P.WATER[1])
			else:
				for k in 4:
					LA._veg_crate(im, 14 + k * 20, by - 9, 12, 8, r, [P.BERRY[2], P.LEAF[3], P.WHEAT[3]])
		"ranch":
			if l <= 4:
				_pen(im, 8, fb + 3, 88, by - fb - 7, seed)
			elif l == 5:                       # the feedlot: two pens
				_pen(im, 8, fb + 3, 42, by - fb - 7, seed)
				_pen(im, 54, fb + 3, 42, by - fb - 7, seed + 5)
		"gather":
			_gather_yard(im, kind, lx, fb - 38, rx - lx, 38, l, r, seed)
		"mine":
			var heap := B._lay(im)
			Px.shaded_ellipse(heap, 78.0, float(fb - 10), 20.0, 12.0, P.GRAVEL, 1, 3)
			B._stamp(im, heap)
			Px.rect(im, 64, by - 6, 34, 1, P.METAL[1])
			Px.rect(im, 64, by - 3, 34, 1, P.METAL[1])
			var cart := B._lay(im)
			B._box(cart, 70, by - 11, 12, 7, P.METAL[3], P.METAL[2], P.METAL[1])
			Px.rect(cart, 71, by - 13, 10, 2, P.GRAVEL[1])
			B._stamp(im, cart)
		"power":
			if l == 6:
				for py in range(fb - 46, fb, 9):
					for px in range(8, 54, 12):
						var pn := B._lay(im)
						B._box(pn, px, py, 10, 5, LA.GLASS[4], LA.SOLAR[2], LA.SOLAR[0])
						B._stamp(im, pn)
			else:
				var coal := B._lay(im)
				Px.shaded_ellipse(coal, 86.0, float(by - 6), 10.0, 5.0, [P.INK_SOFT, P.STONE[0], P.STONE[1], P.STONE[2]], 1, 3)
				B._stamp(im, coal)
		"works", "storage":
			for k in 3:
				if fam == "works" and k != 1:
					continue                               # _front draws the recipe's own goods here
				var c := B._lay(im)
				if l <= 3:
					B._crate_box(c, 14 + k * 26 + (16 if fam == "works" else 0), by - 10, 10, 8, 3, r)
				else:
					B._box(c, 14 + k * 26 + (16 if fam == "works" else 0), by - 10, 12, 8, acc[3], acc[2], acc[1])
				B._stamp(im, c)
		"research":
			if l >= 4:
				for k in 2:
					LA._tree(im, 10 + k * 84, by - 4, 6)
			else:
				LA._bush(im, 10, by - 3, 4)
				LA._bush(im, 94, by - 3, 4)

## The front of the block: doors, signs, loading bays.
static func _front(im: Image, fam: String, l: int, kind: String, x0: int, x1: int, fb: int, by: int, r: RandomNumberGenerator, acc: Array) -> void:
	var cx := (x0 + x1) / 2
	var dw := 10 if fam == "works" or fam == "storage" or fam == "ranch" else 7
	var dh := 13 if l <= 3 else 12
	if fam == "storage" or (fam == "works" and l >= 5):
		for dx: int in [x0 + 6, x1 - 6 - 14]:
			Px.rect(im, dx - 1, fb - 15, 16, 15, P.INK_SOFT)
			for k in range(fb - 14, fb, 2):
				Px.rect(im, dx, k, 14, 1, P.METAL[2] if k % 4 == 0 else P.METAL[3])
	else:
		Px.rect(im, cx - dw / 2 - 1, fb - dh - 1, dw + 2, dh + 1, P.INK_SOFT)
		Px.rect(im, cx - dw / 2, fb - dh, dw, dh, P.WOOD[1] if l <= 4 else LA.GLASS[1])
		Px.rect(im, cx - dw / 2, fb - dh, 1, dh, P.WOOD[3] if l <= 4 else LA.GLASS[3])
		if fam == "ranch" and l <= 4:
			Px.line(im, cx - dw / 2, fb - dh, cx + dw / 2 - 1, fb - 1, P.WOOL[2])
			Px.line(im, cx + dw / 2 - 1, fb - dh, cx - dw / 2, fb - 1, P.WOOL[2])
	if fam == "works":
		var s := B._lay(im)
		B._box(s, cx - 14, fb - dh - 9, 28, 7, acc[3], acc[2], acc[1])
		B._stamp(im, s)
	Px.rect(im, x0, fb, x1 - x0, 1, P.INK_SOFT)
	if fam == "works":                              # in the yard, in front of the wall and the plant (so drawn after them)
		for gx: int in [14, 78]:
			var g := B._lay(im)
			LA.works_goods(g, kind, gx, by - 2, acc)
			B._stamp(im, g)

# --- Props ---------------------------------------------------------------------------------------------------------

static func _stack(im: Image, x: int, foot: int, h: int, ramp: Array, beacon: bool) -> void:
	var s := B._lay(im)
	B._box(s, x, foot - h, 8, h, ramp[3], ramp[2], ramp[1])
	Px.rect(s, x - 1, foot - h, 10, 3, ramp[4])
	Px.rect(s, x, foot - h + 8, 8, 2, P.CLOTH_RED[2] if ramp == LA.CONCRETE else ramp[1])
	B._stamp(im, s)
	if beacon:
		Px.rect(im, x + 3, foot - h - 2, 2, 2, LA.BEACON)

static func _lattice(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	var l := B._lay(im)
	Px.rect(l, x, y, 3, h, ramp[2])
	Px.rect(l, x + w - 3, y, 3, h, ramp[1])
	Px.rect(l, x, y, w, 3, ramp[3])
	for k in range(x + 3, x + w - 3, 6):
		Px.line(l, k, y + 3, k + 6, y + h - 1, ramp[2])
	B._stamp(im, l)

static func _water_tower(im: Image, x: int, foot: int, h: int) -> void:
	var t := B._lay(im)
	for lx: int in [x - 8, x + 6]:
		Px.rect(t, lx, foot - h + 14, 2, h - 14, P.WOOD[2])
	Px.line(t, x - 8, foot - 6, x + 7, foot - h + 16, P.WOOD[1])
	B._box(t, x - 10, foot - h, 20, 16, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	Px.rect(t, x - 11, foot - h - 3, 22, 3, P.ROOF[2])
	Px.rect(t, x - 10, foot - h + 5, 20, 1, P.METAL[1])
	B._stamp(im, t)

static func _silos(im: Image, x: int, foot: int, l: int) -> void:
	var n := 1 if l <= 5 else 2
	var ramp: Array = P.METAL if l <= 5 else LA.CERAMIC
	for k in n:
		var sx := x - 6 - k * 13
		var h := 34 + l * 6 - k * 6
		var s := B._lay(im)
		B._box(s, sx - 5, foot - h, 11, h, ramp[3], ramp[2], ramp[1])
		Px.ellipse(s, float(sx), float(foot - h), 5.5, 3.0, ramp[4])
		for yy in range(foot - h + 6, foot, 7):
			Px.rect(s, sx - 5, yy, 11, 1, ramp[1])
		B._stamp(im, s)

static func _headframe(im: Image, cx: int, foot: int, l: int) -> void:
	var h := 40 + l * 14
	var ramp: Array = P.WOOD if l == 2 else (P.METAL if l <= 5 else LA.CERAMIC)
	var t := B._lay(im)
	Px.line(t, cx - 12, foot, cx - 3, foot - h, ramp[3], 2)
	Px.line(t, cx + 12, foot, cx + 3, foot - h, ramp[1], 2)
	for k in range(foot - 8, foot - h, -10):
		var f := float(foot - k) / float(h)
		var hw := roundi(12.0 - 9.0 * f)
		Px.rect(t, cx - hw, k, hw * 2, 1, ramp[2])
	Px.ellipse(t, float(cx), float(foot - h), 7.0, 7.0, ramp[2])
	Px.ellipse(t, float(cx), float(foot - h), 4.0, 4.0, P.INK_SOFT)
	B._stamp(im, t)
	if l >= 5:
		Px.rect(im, cx - 1, foot - h - 9, 2, 2, LA.BEACON)

static func _dome(im: Image, cx: int, foot: int, rad: int, ramp: Array) -> void:
	var d := B._lay(im)
	B._box(d, cx - rad, foot - 6, rad * 2, 6, LA.CONCRETE[3], LA.CONCRETE[2], LA.CONCRETE[1])
	Px.shaded_ellipse(d, float(cx), float(foot - 6), float(rad), float(rad) * 0.9, ramp, 1, 4)
	d.fill_rect(Rect2i(cx - rad - 1, foot - 6, rad * 2 + 2, rad + 2), Color(0, 0, 0, 0))
	B._box(d, cx - rad, foot - 6, rad * 2, 6, LA.CONCRETE[3], LA.CONCRETE[2], LA.CONCRETE[1])
	Px.rect(d, cx - 1, foot - 6 - rad, 3, rad - 2, P.INK_SOFT)
	B._stamp(im, d)

static func _clock_tower(im: Image, cx: int, foot: int, h: int) -> void:
	var t := B._lay(im)
	B._masonry(t, cx - 8, foot - h, 16, h, Px.rng(h, 3), 3, LA.TAN)
	Px.poly(t, B._pv([cx - 10, foot - h, cx + 10, foot - h, cx, foot - h - 14]), LA.SLATE[2])
	Px.ellipse(t, float(cx), float(foot - h + 9), 5.0, 5.0, P.WOOL[3])
	Px.line(t, cx, foot - h + 9, cx, foot - h + 6, P.INK_SOFT)
	Px.line(t, cx, foot - h + 9, cx + 3, foot - h + 9, P.INK_SOFT)
	B._stamp(im, t)

static func _dish(im: Image, cx: int, foot: int) -> void:
	var d := B._lay(im)
	Px.rect(d, cx - 1, foot - 12, 3, 12, P.METAL[2])
	Px.shaded_ellipse(d, float(cx - 2), float(foot - 18), 10.0, 7.0, LA.CERAMIC, 1, 4)
	Px.line(d, cx - 2, foot - 18, cx + 6, foot - 26, P.METAL[1])
	B._stamp(im, d)

static func _spire_ring(im: Image, cx: int, foot: int, h: int) -> void:
	var s := B._lay(im)
	Px.poly(s, B._pv([cx - 4, foot, cx + 4, foot, cx, foot - h]), LA.CERAMIC[3])
	Px.line(s, cx + 1, foot - 2, cx, foot - h + 2, LA.CERAMIC[1])
	B._stamp(im, s)
	var ry := foot - h * 6 / 10
	for a in range(0, 360, 6):
		var t := deg_to_rad(float(a))
		Px.rect(im, cx + roundi(cos(t) * 16.0), ry + roundi(sin(t) * 4.0), 2, 1, LA.NEON_MID if sin(t) >= 0.0 else LA.NEON_LO)
	Px.rect(im, cx - 1, foot - h - 2, 2, 2, LA.BEACON)

static func _cooling(im: Image, x: int, foot: int, h: int) -> void:
	var c := B._lay(im)
	var pts := B._pv([x, foot, x + 24, foot, x + 19, foot - h * 6 / 10, x + 21, foot - h, x + 3, foot - h, x + 5, foot - h * 6 / 10])
	Px.poly(c, pts, LA.CONCRETE[3])
	for yy in range(foot - h, foot):
		Px.put(c, x + 18 + (1 if yy % 3 == 0 else 0), yy, LA.CONCRETE[1])
	Px.ellipse(c, float(x + 12), float(foot - h), 9.0, 2.5, LA.CONCRETE[0])
	Px.rect(c, x + 3, foot - h + 4, 18, 2, P.CLOTH_RED[2])
	B._stamp(im, c)

static func _solar_tower(im: Image, cx: int, foot: int, h: int) -> void:
	var t := B._lay(im)
	B._box(t, cx - 5, foot - h, 10, h, LA.CONCRETE[4], LA.CONCRETE[3], LA.CONCRETE[1])
	B._box(t, cx - 8, foot - h - 12, 16, 12, P.METAL[3], P.METAL[2], P.METAL[1])
	B._stamp(im, t)
	for yy in range(foot - h - 10, foot - h - 2, 2):
		LA._neon(im, cx - 6, yy, 12)
	Px.rect(im, cx - 1, foot - h - 16, 2, 2, LA.BEACON)

static func _torus(im: Image, cx: int, foot: int) -> void:
	var d := B._lay(im)
	Px.shaded_ellipse(d, float(cx), float(foot - 10), 28.0, 18.0, LA.CERAMIC, 1, 4)
	d.fill_rect(Rect2i(cx - 30, foot - 10, 60, 20), Color(0, 0, 0, 0))
	B._stamp(im, d)
	var ring := B._lay(im)
	Px.ellipse(ring, float(cx), float(foot - 12), 34.0, 8.0, LA.CERAMIC[2])
	Px.ellipse(ring, float(cx), float(foot - 12), 27.0, 5.0, Color(0, 0, 0, 0))
	B._stamp(im, ring)
	for a in range(0, 360, 5):
		var t := deg_to_rad(float(a))
		if sin(t) > 0.0:
			Px.put(im, cx + roundi(cos(t) * 30.0), foot - 12 + roundi(sin(t) * 6.0), LA.NEON_MID)
	LA._neon(im, cx - 6, foot - 26, 12)

static func _field(im: Image, x: int, y: int, w: int, h: int, l: int, seed: int) -> void:
	var f := B._lay(im)
	Px.rect(f, x, y, w, h, P.DIRT[2])
	for row in range(y + 2, y + h - 1, 5):
		for k in range(x + 1, x + w - 1, 3):
			var ripe := Px.hash3(k, row, seed) % 3 != 0
			Px.rect(f, k, row, 2, 3, P.WHEAT[2] if ripe else P.LEAF[3])
			Px.put(f, k, row, P.WHEAT[3] if ripe else P.LEAF[4])
	B._stamp(im, f)

static func _pen(im: Image, x: int, y: int, w: int, h: int, seed: int) -> void:
	var g := B._lay(im)
	Px.rect(g, x, y, w, h, P.GRASS[2])
	for i in 10:
		Px.put(g, x + 1 + Px.hash3(i, seed, 41) % maxi(1, w - 2), y + 1 + Px.hash3(i, seed, 42) % maxi(1, h - 2), P.GRASS[3])
	B._stamp(im, g)
	for px in range(x, x + w, 6):
		Px.rect(im, px, y + h - 7, 2, 7, P.WOOD[3])
	Px.rect(im, x, y + h - 6, w, 1, P.WOOD[2])
	Px.rect(im, x, y + h - 3, w, 1, P.WOOD[2])
	var sh := B._lay(im)
	Px.shaded_ellipse(sh, float(x + w / 3), float(y + h / 2), 5.0, 3.5, P.WOOL, 1, 3)
	Px.shaded_ellipse(sh, float(x + w * 2 / 3), float(y + h / 3), 5.0, 3.5, P.WOOL, 1, 3)
	B._stamp(im, sh)

static func _gather_yard(im: Image, kind: String, x: int, y: int, w: int, h: int, l: int, r: RandomNumberGenerator, seed: int) -> void:
	match kind:
		"woodcutter":
			for k in (3 if l >= 3 else 0):
				for j in 2:
					LA._tree(im, x + 6 + k * 14 + j * 7, y + 12 + j * 14, 5, P.PINE)
			var lg := B._lay(im)
			for k in 3:
				var ly := y + h - 6 - k * 4
				Px.rect(lg, x + 2 + k * 2, ly, w - 8 - k * 4, 4, P.BARK[2])
				Px.ellipse(lg, float(x + w - 6 - k * 2), float(ly + 2), 2.0, 2.0, P.PLANK[3])
			B._stamp(im, lg)
		"quarry":
			var pit := B._lay(im)
			for k in l - 1:                    # stepped benches: a lit lip, a shadowed left wall, chips of rubble
				var tx := x + k * 3
				var ty := y + 8 + k * 5
				var tw := w - k * 6
				var th := h - 10 - k * 5
				Px.rect(pit, tx, ty, tw, th, P.GRAVEL[2 - mini(k, 2)])
				Px.rect(pit, tx, ty, tw, 1, P.STONE[4])
				Px.rect(pit, tx, ty + 1, 1, th - 1, P.GRAVEL[0])
				for i in 4:
					Px.put(pit, tx + 2 + Px.hash3(i, k, seed) % maxi(1, tw - 4), ty + 2 + Px.hash3(i, k, seed + 3) % maxi(1, th - 3), P.STONE[3])
			B._stamp(im, pit)
			var dx := x + w - 9                # a timber derrick lifting a block out of the pit
			Px.line(im, dx - 6, y + h - 6, dx, y - 4, P.WOOD[2])
			Px.line(im, dx + 5, y + h - 6, dx, y - 4, P.WOOD[1])
			Px.line(im, dx, y - 4, dx - 16, y + 3, P.WOOD[3])
			Px.rect(im, dx - 16, y + 3, 1, 12, P.ROPE[1])
			var lift := B._lay(im)
			B._box(lift, dx - 20, y + 15, 9, 6, P.STONE[4], P.STONE[3], P.STONE[1])
			B._stamp(im, lift)
			for k in 3:
				var s := B._lay(im)
				B._box(s, x + 4 + k * 12, y + h - 8, 9, 6, P.STONE[4], P.STONE[3], P.STONE[1])
				B._stamp(im, s)
		_:
			for k in 4:
				for j in 2:
					var bx := x + 6 + k * 11
					var byy := y + 14 + j * 16
					if l >= 3:
						LA._tree(im, bx, byy, 5)
					else:
						LA._bush(im, bx, byy, 5)
					Px.put(im, bx - 2, byy - 6, P.BERRY[2])
					Px.put(im, bx + 2, byy - 4, P.BERRY[3])

## Wind L2 / L3 on the L1 turbine's canvas (40 x 105, origin (20, 103)) with the nacelle on the same hub (17, 15),
## because game/industry_view.gd hangs the animated rotor at Industry.TURBINE_HUB for every wind_turbine whatever its
## level. L2: a steel lattice mast on a wider pad; L3: a white ceramic tube with a violet band, a lit service door,
## a beacon on the nacelle and a small solar skirt on the pad.
static func _turbine(l: int) -> Image:
	if l < 2 or l > 3:
		return null
	var im := Px.img(40, 105)
	var pad := B._lay(im)
	Px.ellipse(pad, 20.0, 98.5, 15.0, 5.0, LA.CONCRETE[2])
	Px.ellipse(pad, 19.5, 97.5, 14.0, 4.0, LA.CONCRETE[3])
	B._stamp(im, pad)
	var tw := B._lay(im)
	if l == 2:
		for y in range(17, 98):
			var t := float(y - 17) / 80.0
			var half := roundi(2.0 + 5.0 * t)
			Px.put(tw, 20 - half, y, P.METAL[3])
			Px.put(tw, 20 + half, y, P.METAL[1])
			if (y - 17) % 9 == 0:
				Px.rect(tw, 20 - half, y, half * 2 + 1, 1, P.METAL[2])
		for k in range(17, 89, 9):
			var t0 := float(k - 17) / 80.0
			var t1 := float(k + 9 - 17) / 80.0
			Px.line(tw, 20 - roundi(2.0 + 5.0 * t0), k, 20 + roundi(2.0 + 5.0 * t1), k + 9, P.METAL[2])
	else:
		for y in range(17, 98):
			var t := float(y - 17) / 80.0
			var half := 2.0 + 3.0 * t
			var x0 := roundi(20.0 - half)
			var x1 := roundi(20.0 + half)
			var w := x1 - x0
			Px.rect(tw, x0, y, w, 1, LA.CERAMIC[3])
			Px.rect(tw, x0, y, maxi(1, w / 4), 1, LA.CERAMIC[4])
			Px.rect(tw, x1 - maxi(1, w / 4), y, maxi(1, w / 4), 1, LA.CERAMIC[1])
		for y in range(80, 86):
			Px.rect(tw, 16, y, 9, 1, LA.SCIFI[2] if y < 83 else LA.SCIFI[1])
		Px.rect(tw, 18, 90, 4, 7, LA.LIT)
		Px.rect(tw, 18, 90, 4, 1, LA.LIT_HI)
	B._stamp(im, tw)
	var nc := B._lay(im)
	var ramp: Array = P.METAL if l == 2 else LA.CERAMIC
	B._rrect(nc, 13, 9, 19, 11, 3.0, ramp[2])
	Px.rect(nc, 15, 9, 15, 1, ramp[3])
	Px.rect(nc, 13, 11, 1, 7, ramp[3])
	Px.rect(nc, 15, 19, 15, 1, ramp[1])
	Px.rect(nc, 31, 11, 1, 7, ramp[1])
	Px.rect(nc, 24, 13, 6, 1, P.INK_SOFT)
	B._stamp(im, nc)
	var tb := B._lay(im)
	if l == 2:
		B._box(tb, 28, 88, 9, 9, P.METAL[4], P.METAL[3], P.METAL[2])
		Px.rect(tb, 30, 90, 3, 2, P.BRASS[3])
	else:
		B._box(tb, 3, 90, 11, 6, LA.GLASS[4], LA.SOLAR[2], LA.SOLAR[0])
		B._box(tb, 27, 90, 11, 6, LA.GLASS[4], LA.SOLAR[2], LA.SOLAR[0])
	B._stamp(im, tb)
	B._outline(im, P.INK)
	if l == 3:
		Px.rect(im, 22, 7, 2, 2, LA.BEACON)
	return im
