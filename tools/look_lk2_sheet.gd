extends SceneTree
## Look-lk2 contact sheet: every industry, power and outpost kind (recipes/industry.gd + recipes/outpost.gd) by day
## (working fx on: turbine rotor mid-turn, generator stack smoke, mine ore pile, smelter sparks) and at full night
## (a CPU copy of grade.gdshader at darkness 1, as tools/modern_ind_sheet.gd: night grade, night_overlay LIT pools,
## window glass inside s.windows with its halo, then the .glow sprite on top). Headless, Image ops only.
##   <godot> --headless --path . -s tools/look_lk2_sheet.gd -- --strip=<dir>/<name>
##       builds this tree's art, writes <name>_g<i>_day.png / <name>_g<i>_night.png (1x, one row per group) and
##       prints "LK2 atlas WxH used_h=<px> bytes=<n> sprites=<n> build_ms=<f> industry=<f> workshops=<f>
##       outpost=<f>" and "LK2 cells ok=<n> missing=<n>"
##   <godot> --headless --path . -s tools/look_lk2_sheet.gd -- --stack=<before prefix>,<after prefix>,<out>
##       per group: BEFORE day / AFTER day / BEFORE night / AFTER night at 2x -> <out>_g<i>.png, all groups ->
##       <out>.png (band colours: grey = before, green = after, plum = before night, blue = after night)
##   <godot> --headless --path . -s tools/look_lk2_sheet.gd -- --time
##       three full builds (+ the test_art calibration, ratio), recipe ms, then per kind: draw + outline + shadow ms
##       (two rounds: cold, warm): "LK2T ..." lines
## Tools only: not part of the game or the suite (cloud: tools/cloud_look_lk2_sheet.sh).

const P = preload("res://game/art/palette.gd")
const GROUPS := [
	["research_hut", "mine", "smelter", "well", "smithy"],
	["powder_mill", "coal_generator", "power_pole", "wind_turbine", "machine_shop"],
	["arsenal", "steel_mill", "refinery", "oil_pump", "engine_works"],
	["arms_factory", "vehicle_factory", "vehicle_depot", "outpost", "outpost.m"],
]
const CW := 168
const CH := 212
const ZOOM := 2
const BG := Color("#6fae4c")
const NIGHT_COL := Color(0.29, 0.35, 0.60)
const WIN_TOL := 0.07
const GEN_STACK := Vector2i(16, -92)       # industry_view.GEN_STACK
const SMELTER_STACK := Vector2i(0, -93)    # industry_view.SMELTER_STACK

var s
var _ok := 0
var _missing := 0
var _lit := {}

func _init() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	if args.has("stack"):
		var p: PackedStringArray = String(args["stack"]).split(",")
		_stack(p[0], p[1], p[2])
	elif args.has("strip"):
		_strip(String(args["strip"]))
	elif args.has("time"):
		_time()
	else:
		print("LK2 usage: --strip=<dir>/<name> | --stack=<before>,<after>,<out> | --time")
	quit()

func _strip(out: String) -> void:
	var A = load("res://game/art/art.gd")
	var t0 := Time.get_ticks_usec()
	s = A.build(A.ART_SEED, true)
	var build_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var used := 0
	for n in s.regions:
		used = maxi(used, (s.regions[n] as Rect2i).end.y)
	var ai: Image = s.atlas_image
	print("LK2 atlas %dx%d used_h=%d bytes=%d sprites=%d build_ms=%.0f industry=%.1f workshops=%.1f outpost=%.1f" % [
		ai.get_width(), ai.get_height(), used, ai.get_data().size(), s.images.size(), build_ms,
		float(s.ms.get("industry", 0.0)), float(s.ms.get("workshops", 0.0)), float(s.ms.get("outpost", 0.0))])
	_leaks()
	var no = load("res://game/night_overlay.gd")
	_lit = no.get_script_constant_map().get("LIT", {})
	for gi in GROUPS.size():
		for night in [false, true]:
			var row := Image.create(CW * GROUPS[gi].size(), CH, false, Image.FORMAT_RGBA8)
			row.fill(P.INK)
			for ci in GROUPS[gi].size():
				var c := _cell(GROUPS[gi][ci], night)
				row.blit_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i(ci * CW, 0))
			row.save_png("%s_g%d_%s.png" % [out, gi, "night" if night else "day"])
	print("LK2 cells ok=%d missing=%d" % [_ok / 2, _missing / 2])

## One kind on a grass pad (its shadow, working fx); night = the grade copy.
func _cell(kind: String, night: bool) -> Image:
	var im := Image.create(CW, CH, false, Image.FORMAT_RGBA8)
	im.fill(BG)
	im.fill_rect(Rect2i(0, 0, CW, 1), P.GRASS[1])
	im.fill_rect(Rect2i(0, 0, 1, CH), P.GRASS[1])
	var name := "building/" + kind
	var foot := Vector2i(CW / 2, CH - 12)
	if not s.images.has(name):
		_missing += 1
		im.fill_rect(Rect2i(CW / 2 - 20, CH / 2 - 20, 40, 40), Color(1, 0, 1))
		return im
	_ok += 1
	for n in [name + ".shadow", name]:
		_blend(im, n, foot)
	match kind:
		"wind_turbine":
			_blend(im, "fx/turbine_rotor#3", foot + Vector2i(-3, -88))
		"mine":
			_blend(im, "fx/ore_pile/iron", foot + Vector2i(22, 1))
		"coal_generator":
			_blend_anim(im, "fx/gen_smoke", 3, foot + GEN_STACK)
		"smelter":
			_blend_anim(im, "fx/gen_smoke", 3, foot + SMELTER_STACK + Vector2i(0, 1))
			_blend_anim(im, "fx/smelter_sparks", 2, foot + SMELTER_STACK)
	if not night:
		return im
	var base_kind := kind.trim_suffix(".m")
	var size := _foot_size(name)
	var tl := Vector2(foot.x - size.x * 16, foot.y - size.y * 32 + 1)
	var lp: Array = []
	if _lit.has(base_kind):
		var sp: Array = _lit[base_kind]
		lp.append(Vector4(tl.x + sp[3].x * 32.0, tl.y + sp[3].y * 32.0, sp[0] * 32.0, sp[1]))
	var win := Rect2i()
	if s.windows.has(name):
		var r: Rect2i = s.windows[name]
		win = Rect2i(foot + r.position, r.size)
	var g := _grade(im, lp, win)
	_blend(g, name + ".glow", foot)
	return g

## Footprint in tiles from the shadow-free canvas: (width - 8) / 32 columns; rows from the origin rise is not
## recoverable, so rows = columns except for the known non-square kinds.
func _foot_size(name: String) -> Vector2i:
	var w: int = (s.images[name] as Image).get_width()
	var c := maxi(1, (w - 8) / 32)
	match name:
		"building/arms_factory": return Vector2i(4, 3)
		"building/vehicle_depot": return Vector2i(3, 4)
	return Vector2i(c, c)

func _blend(can: Image, n: String, foot: Vector2i) -> void:
	if not s.images.has(n):
		return
	var im: Image = s.images[n]
	can.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), foot - s.origins[n])

func _blend_anim(can: Image, n: String, f: int, foot: Vector2i) -> void:
	if not s.anims.has(n):
		return
	var fr: Array = s.anims[n].frames
	if fr.is_empty():
		return
	_blend(can, fr[mini(f, fr.size() - 1)], foot)

## grade.gdshader fragment() at darkness 1 (warm grade and vignette left out), as tools/modern_ind_sheet.gd.
func _grade(src: Image, lights: Array, win: Rect2i) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var dst := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var gmask := PackedFloat32Array()
	gmask.resize(w * h)
	var wr := win.grow(4) if win.size.x > 0 else Rect2i()
	if wr.size.x > 0:
		for yy in range(maxi(0, wr.position.y), mini(h, wr.end.y)):
			for xx in range(maxi(0, wr.position.x), mini(w, wr.end.x)):
				gmask[yy * w + xx] = _glass(src.get_pixel(xx, yy))
	var lc := P.GLOW
	for yy in h:
		for xx in w:
			var c := src.get_pixel(xx, yy)
			var lit := 0.0
			for L: Vector4 in lights:
				var d := Vector2(xx - L.x, yy - L.y).length() / L.z
				var a := clampf(1.0 - d, 0.0, 1.0)
				lit += a * a * L.w
			lit = clampf(lit, 0.0, 1.0)
			var emis := 0.0
			var halo := 0.0
			if wr.size.x > 0 and wr.has_point(Vector2i(xx, yy)):
				emis = gmask[yy * w + xx]
				if emis < 0.5:
					var n := 0.0
					for k in 8:
						var ang := k * 0.785398
						var rr := 2.0 if k % 2 == 0 else 4.0
						var tx := xx + roundi(cos(ang) * rr)
						var ty := yy + roundi(sin(ang) * rr)
						if tx >= 0 and ty >= 0 and tx < w and ty < h:
							n += gmask[ty * w + tx] * (1.0 if k % 2 == 0 else 0.6)
					halo = clampf(n / 4.0, 0.0, 1.0)
			var dk := (1.0 - 0.92 * lit) * (1.0 - emis) * (1.0 - 0.45 * halo)
			var gl := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			var nr := lerpf(gl, c.r, 0.5) * NIGHT_COL.r * 1.25
			var ng := lerpf(gl, c.g, 0.5) * NIGHT_COL.g * 1.25
			var nb := lerpf(gl, c.b, 0.5) * NIGHT_COL.b * 1.25
			var r := lerpf(c.r, nr, dk) + lc.r * lit * lit * 0.48
			var g := lerpf(c.g, ng, dk) + lc.g * lit * lit * 0.48
			var b := lerpf(c.b, nb, dk) + lc.b * lit * lit * 0.48
			r = lerpf(r, c.r * 1.18 + lc.r * 0.2, emis) + lc.r * halo * 0.4
			g = lerpf(g, c.g * 1.10 + lc.g * 0.2, emis) + lc.g * halo * 0.4
			b = lerpf(b, c.b * 0.96 + lc.b * 0.2, emis) + lc.b * halo * 0.4
			dst.set_pixel(xx, yy, Color(minf(r, 1.0), minf(g, 1.0), minf(b, 1.0), c.a))
	return dst

## grade.gdshader glass(): how much a colour looks like lit window glass (FIRE[2..4] chromaticity).
static func _glass(c: Color, tol: float = WIN_TOL) -> float:
	if c.a < 0.5:
		return 0.0
	var keys := [Color(0.949, 0.525, 0.180), Color(1.0, 0.788, 0.290), Color(1.0, 0.953, 0.722)]
	var n := Vector3(c.r, c.g, c.b) / maxf(c.r, 0.05)
	var d := 9.0
	for k: Color in keys:
		d = minf(d, n.distance_to(Vector3(k.r, k.g, k.b) / k.r))
	return (1.0 - smoothstep(tol * 0.6, tol, d)) * smoothstep(0.30, 0.55, c.r)

## Window-band leaks: opaque pixels inside a band that are not FIRE[2..4] glass but that grade.gdshader glass()
## still takes for glass (> 0.3) at the 1x tolerance (0.07) and the zoomed-out one (0.12). Prints one
## "LK2 leak" line per band that leaks plus an "LK2 leaks" summary (all bands, and this sheet's kinds).
func _leaks() -> void:
	var mine := {}
	for g: Array in GROUPS:
		for k: String in g:
			mine["building/" + k] = true
	var tot := [0, 0, 0]
	for name: String in s.windows:
		var r: Rect2i = s.windows[name]
		if not s.images.has(name):
			continue
		var im: Image = s.images[name]
		var o: Vector2i = s.origins[name]
		var n7 := 0
		var n12 := 0
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				var px := o + Vector2i(x, y)
				if px.x < 0 or px.y < 0 or px.x >= im.get_width() or px.y >= im.get_height():
					continue
				var c := im.get_pixel(px.x, px.y)
				if c.a < 0.5 or _same(c, P.FIRE[2]) or _same(c, P.FIRE[3]) or _same(c, P.FIRE[4]):
					continue
				n7 += 1 if _glass(c, 0.07) > 0.3 else 0
				n12 += 1 if _glass(c, 0.12) > 0.3 else 0
		if n7 + n12 > 0:
			print("LK2 leak %s band=%s leak07=%d leak12=%d%s" % [name, r, n7, n12, " (sheet kind)" if mine.has(name) else ""])
			tot[0] += 1
			if mine.has(name):
				tot[1] += 1
	print("LK2 leaks bands=%d leaking=%d sheet_kinds_leaking=%d" % [s.windows.size(), tot[0], tot[1]])

static func _same(a: Color, b: Color) -> bool:
	return a.a > 0.5 and (a.to_rgba32() | 0xff) == (b.to_rgba32() | 0xff)

func _stack(a: String, b: String, out: String) -> void:
	var chunks: Array = []
	var band := 8
	var marks := [P.STONE[2], P.LEAF[3], Color("#5a3a66"), Color("#2c5a9a")]
	for gi in GROUPS.size():
		var imgs: Array = []
		for pre_night in [[a, "day"], [b, "day"], [a, "night"], [b, "night"]]:
			var im := Image.load_from_file("%s_g%d_%s.png" % [pre_night[0], gi, pre_night[1]])
			if im == null:
				print("LK2 stack: missing %s_g%d_%s.png" % [pre_night[0], gi, pre_night[1]])
				return
			im.convert(Image.FORMAT_RGBA8)
			imgs.append(im)
		var w: int = 0
		var h: int = 0
		for im: Image in imgs:
			w = maxi(w, im.get_width())
			h += im.get_height() + band
		var c := Image.create(w, h, false, Image.FORMAT_RGBA8)
		c.fill(P.INK)
		var y := 0
		for i in 4:
			var im: Image = imgs[i]
			c.fill_rect(Rect2i(0, y, w, band), marks[i])
			c.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(0, y + band))
			y += im.get_height() + band
		c.resize(w * ZOOM, h * ZOOM, Image.INTERPOLATE_NEAREST)
		c.save_png("%s_g%d.png" % [out, gi])
		chunks.append(c)
	var tw := 0
	var th := 0
	for c: Image in chunks:
		tw = maxi(tw, c.get_width())
		th += c.get_height() + 16
	var all := Image.create(tw, th, false, Image.FORMAT_RGBA8)
	all.fill(P.INK)
	var yy := 0
	for c: Image in chunks:
		all.blit_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i(0, yy))
		yy += c.get_height() + 16
	all.save_png(out + ".png")
	print("LK2 stack %s.png %dx%d chunks=%d" % [out, all.get_width(), all.get_height(), chunks.size()])

func _time() -> void:
	var A = load("res://game/art/art.gd")
	var B = load("res://game/art/recipes/buildings.gd")
	var IA = load("res://game/art/recipes/industry.gd")
	var OP = load("res://game/art/recipes/outpost.gd")
	var T = load("res://tests/test_art.gd")
	var last = null
	for r in 3:
		var c: float = T.calibrate()
		var t0 := Time.get_ticks_usec()
		last = A.build(A.ART_SEED, true)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		print("LK2T build %d: %.0f ms calib %.1f ratio %.2f industry %.1f workshops %.1f outpost %.1f buildings %.1f" % [
			r, ms, c, ms / c, float(last.ms.get("industry", 0.0)), float(last.ms.get("workshops", 0.0)),
			float(last.ms.get("outpost", 0.0)), float(last.ms.get("buildings", 0.0))])
	var top: Array = []
	for k in last.ms:
		top.append([float(last.ms[k]), k])
	top.sort()
	top.reverse()
	print("LK2T top recipes %s" % [top.slice(0, 10)])
	var seed: int = A.ART_SEED
	for rnd in 2:
		var tot := [0.0, 0.0]
		for g in GROUPS:
			for kind: String in g:
				var name := "building/" + kind
				var t0 := Time.get_ticks_usec()
				var res = _draw(IA, OP, kind, seed)
				var t1 := Time.get_ticks_usec()
				var im: Image = res[0] if res is Array else res
				B._outline(im, P.INK)
				var t2 := Time.get_ticks_usec()
				var d := [(t1 - t0) / 1000.0, (t2 - t1) / 1000.0]
				tot[0] += d[0]
				tot[1] += d[1]
				if rnd == 1:
					print("LK2T %s draw=%.2f outline=%.2f %dx%d" % [kind, d[0], d[1], im.get_width(), im.get_height()])
		print("LK2T kinds %s: draw=%.1f outline=%.1f" % ["cold" if rnd == 0 else "warm", tot[0], tot[1]])

func _draw(IA, OP, kind: String, seed: int):
	match kind:
		"research_hut": return IA._research_hut(seed)
		"mine": return IA._mine(seed)
		"smelter": return IA._smelter(seed)
		"machine_shop": return IA._machine_shop(seed)
		"coal_generator": return IA._coal_generator(seed)
		"wind_turbine": return IA._wind_turbine(seed)
		"power_pole": return IA._power_pole(seed)
		"well": return IA._well(seed)
		"oil_pump": return IA._oil_pump(seed)
		"outpost": return OP._trading_post(seed)
		"outpost.m": return OP._depot(seed)
	return IA._workshop(kind, seed)
