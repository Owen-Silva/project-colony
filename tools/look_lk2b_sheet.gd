extends SceneTree
## Look-lk2b contact sheet: the four finished old-look industry kinds (research hut, mine, powder mill, arsenal) by
## day and at full night, plus every lit-window sprite (s.windows: homes, services, town hall, industry, outpost) by
## day and at full night at both glass tolerances (0.07 at 1x and over, 0.12 zoomed out). The night cells are a CPU
## copy of grade.gdshader at darkness 1 (as tools/look_lk2_sheet.gd): night grade, night_overlay LIT pools, window
## glass inside the band grown by the shader's 4 art px reach with its halo, then the .glow sprite on top.
## Headless, Image ops only.
##   <godot> --headless --path . -s tools/look_lk2b_sheet.gd -- --strip=<dir>/<name>
##       builds this tree's art, prints "LK2B atlas ..." and the leak report, writes <name>_ind_{day,night}.png and
##       <name>_town_{day,night,night12,leak}.png (1x; leak = day sprite, leaking pixels magenta, band cyan)
##   <godot> --headless --path . -s tools/look_lk2b_sheet.gd -- --stack=<before prefix>,<after prefix>,<out>
##       BEFORE | AFTER side by side: <out>_ind_1x.png / _ind_2x.png (rows day, night) and <out>_town_1x.png /
##       _town_2x.png (rows day, night, night12), <out>_town_leak_1x.png
##   <godot> --headless --path . -s tools/look_lk2b_sheet.gd -- --time
##       three full builds (+ the test_art calibration, ratio), recipe ms, per kind draw + outline ms: "LK2BT" lines
##   <godot> --headless --path . -s tools/look_lk2b_sheet.gd -- --prof
##       best-of-3 ms per drawing function of buildings.gd / civic_jobs.gd / modern_civ.gd / the four industry kinds,
##       plus outline, shadow, window band and glass-safe per home: "LK2BP" lines, slowest first
## Leak report: one "LK2B leak" line per band with glass-like non-glass pixels (glass() > 0.3) inside the band
## (leak07/leak12, as tools/look_lk2_sheet.gd) and inside the band grown by the shader reach (reach07/reach12), the
## band's own lit glass count and its top leaking colours; then "LK2B leaks bands=.. leaking07=.. leaking12=..
## reach07=.. reach12=.. dark=..".
## Tools only: not part of the game or the suite (cloud: tools/cloud_look_lk2b_sheet.sh).

const P = preload("res://game/art/palette.gd")
const KINDS := ["research_hut", "mine", "powder_mill", "arsenal"]
const CW := 168
const CH := 212
const BG := Color("#6fae4c")
const NIGHT_COL := Color(0.29, 0.35, 0.60)
const REACH := 4
const ROW_W := 1280
const GEN_STACK := Vector2i(16, -92)

var s
var _lit := {}
var _names := {}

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
	elif args.has("prof"):
		_prof()
	elif args.has("ab"):
		_ab()
	else:
		print("LK2B usage: --strip=<dir>/<name> | --stack=<before>,<after>,<out> | --time | --prof | --ab")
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
	print("LK2B atlas %dx%d used_h=%d bytes=%d sprites=%d build_ms=%.0f industry=%.1f workshops=%.1f buildings=%.1f modern_civ=%.1f civic_jobs=%.1f" % [
		ai.get_width(), ai.get_height(), used, ai.get_data().size(), s.images.size(), build_ms,
		float(s.ms.get("industry", 0.0)), float(s.ms.get("workshops", 0.0)), float(s.ms.get("buildings", 0.0)),
		float(s.ms.get("modern_civ", 0.0)), float(s.ms.get("civic_jobs", 0.0))])
	var pal: Dictionary = (load("res://game/art/palette.gd") as Script).get_script_constant_map()
	for k in pal:
		var v = pal[k]
		if v is Array:
			for i in v.size():
				if v[i] is Color:
					_names[(v[i] as Color).to_rgba32() | 0xff] = "%s[%d]" % [k, i]
		elif v is Color:
			_names[(v as Color).to_rgba32() | 0xff] = k
	_leaks()
	var no = load("res://game/night_overlay.gd")
	_lit = no.get_script_constant_map().get("LIT", {})
	var ind: Array = []
	for k: String in KINDS:
		ind.append("building/" + k)
	for mode in ["day", "night"]:
		_row(ind, mode, Vector2i(CW, CH)).save_png("%s_ind_%s.png" % [out, mode])
	var town := _town()
	print("LK2B town %d sprites: %s" % [town.size(), " ".join(town)])
	for mode in ["day", "night", "night12", "leak"]:
		_grid(town, mode).save_png("%s_town_%s.png" % [out, mode])
	print("LK2B strip done")

## Every lit-window sprite (sorted), the sheet's industry kinds first.
func _town() -> Array:
	var out: Array = []
	for n: String in s.windows:
		if s.images.has(n):
			out.append(n)
	out.sort()
	return out

func _row(names: Array, mode: String, cell: Vector2i) -> Image:
	var row := Image.create(cell.x * names.size(), cell.y, false, Image.FORMAT_RGBA8)
	row.fill(P.INK)
	for i in names.size():
		var c := _cell(names[i], mode, cell)
		row.blit_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i(i * cell.x, 0))
	return row

## Sprites packed in rows of at most ROW_W px; each cell = sprite canvas + 12 px (sizes are frozen, so the BEFORE and
## AFTER grids line up cell for cell).
func _grid(names: Array, mode: String) -> Image:
	var rows: Array = []
	var cur: Array = []
	var w := 0
	for n: String in names:
		var sz: Vector2i = (s.images[n] as Image).get_size() + Vector2i(12, 12)
		if w + sz.x > ROW_W and not cur.is_empty():
			rows.append(cur)
			cur = []
			w = 0
		cur.append(n)
		w += sz.x
	if not cur.is_empty():
		rows.append(cur)
	var imgs: Array = []
	var tw := 0
	var th := 0
	for r: Array in rows:
		var rw := 0
		var rh := 0
		for n: String in r:
			var sz: Vector2i = (s.images[n] as Image).get_size() + Vector2i(12, 12)
			rw += sz.x
			rh = maxi(rh, sz.y)
		var im := Image.create(rw, rh, false, Image.FORMAT_RGBA8)
		im.fill(P.INK)
		var x := 0
		for n: String in r:
			var sz: Vector2i = (s.images[n] as Image).get_size() + Vector2i(12, 12)
			var c := _cell(n, mode, Vector2i(sz.x, rh))
			im.blit_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i(x, 0))
			x += sz.x
		imgs.append(im)
		tw = maxi(tw, rw)
		th += rh
	var g := Image.create(tw, th, false, Image.FORMAT_RGBA8)
	g.fill(P.INK)
	var y := 0
	for im: Image in imgs:
		g.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(0, y))
		y += im.get_height()
	return g

## One sprite on a grass pad (its shadow, working fx). night/night12 = the grade copy at tolerance 0.07/0.12;
## leak = the day sprite with leaking pixels (band + reach, tolerance 0.12) magenta and the band outlined cyan.
func _cell(name: String, mode: String, cell: Vector2i) -> Image:
	var im := Image.create(cell.x, cell.y, false, Image.FORMAT_RGBA8)
	im.fill(BG)
	im.fill_rect(Rect2i(0, 0, cell.x, 1), P.GRASS[1])
	im.fill_rect(Rect2i(0, 0, 1, cell.y), P.GRASS[1])
	if not s.images.has(name):
		im.fill_rect(Rect2i(cell.x / 2 - 20, cell.y / 2 - 20, 40, 40), Color(1, 0, 1))
		return im
	var src: Image = s.images[name]
	var o: Vector2i = s.origins[name]
	var foot := Vector2i(cell.x / 2 - src.get_width() / 2 + o.x, cell.y - 6 - src.get_height() + o.y)
	for n in [name + ".shadow", name]:
		_blend(im, n, foot)
	if name == "building/mine":
		_blend(im, "fx/ore_pile/iron", foot + Vector2i(22, 1))
	if mode == "day":
		return im
	var win := Rect2i()
	if s.windows.has(name):
		var r: Rect2i = s.windows[name]
		win = Rect2i(foot + r.position, r.size)
	if mode == "leak":
		if win.size.x > 0:
			var wr := win.grow(REACH)
			for yy in range(maxi(0, wr.position.y), mini(cell.y, wr.end.y)):
				for xx in range(maxi(0, wr.position.x), mini(cell.x, wr.end.x)):
					var sp := Vector2i(xx, yy) - foot + o
					if sp.x < 0 or sp.y < 0 or sp.x >= src.get_width() or sp.y >= src.get_height():
						continue
					var c := src.get_pixelv(sp)
					if c.a < 0.5 or _fire(c):
						continue
					if _glass(c, 0.12) > 0.3:
						im.set_pixel(xx, yy, Color(1, 0, 1) if win.has_point(Vector2i(xx, yy)) else Color(1, 0.5, 1))
			_frame(im, win, Color(0, 1, 1))
		return im
	var base_kind := name.trim_prefix("building/").get_slice(".", 0).get_slice("#", 0)
	var tl := Vector2(foot.x - (src.get_width() - 8) / 2, foot.y - (src.get_width() - 8) + 1)
	var lp: Array = []
	if _lit.has(base_kind):
		var sp: Array = _lit[base_kind]
		lp.append(Vector4(tl.x + sp[3].x * 32.0, tl.y + sp[3].y * 32.0, sp[0] * 32.0, sp[1]))
	var g := _grade(im, lp, win, 0.12 if mode == "night12" else 0.07)
	_blend(g, name + ".glow", foot)
	return g

func _frame(im: Image, r: Rect2i, c: Color) -> void:
	for x in range(r.position.x - 1, r.end.x + 1):
		for y in [r.position.y - 1, r.end.y]:
			if x >= 0 and y >= 0 and x < im.get_width() and y < im.get_height():
				im.set_pixel(x, y, c)
	for y in range(r.position.y - 1, r.end.y + 1):
		for x in [r.position.x - 1, r.end.x]:
			if x >= 0 and y >= 0 and x < im.get_width() and y < im.get_height():
				im.set_pixel(x, y, c)

func _blend(can: Image, n: String, foot: Vector2i) -> void:
	if not s.images.has(n):
		return
	var im: Image = s.images[n]
	var o: Vector2i = s.origins[n]
	can.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), foot - o)

## grade.gdshader fragment() at darkness 1 (warm grade and vignette left out), as tools/look_lk2_sheet.gd.
func _grade(src: Image, lights: Array, win: Rect2i, tol: float) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var dst := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var gmask := PackedFloat32Array()
	gmask.resize(w * h)
	var wr := win.grow(REACH) if win.size.x > 0 else Rect2i()
	if wr.size.x > 0:
		for yy in range(maxi(0, wr.position.y - 4), mini(h, wr.end.y + 4)):
			for xx in range(maxi(0, wr.position.x - 4), mini(w, wr.end.x + 4)):
				gmask[yy * w + xx] = _glass(src.get_pixel(xx, yy), tol)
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
static func _glass(c: Color, tol: float) -> float:
	if c.a < 0.5:
		return 0.0
	var keys := [Color(0.949, 0.525, 0.180), Color(1.0, 0.788, 0.290), Color(1.0, 0.953, 0.722)]
	var n := Vector3(c.r, c.g, c.b) / maxf(c.r, 0.05)
	var d := 9.0
	for k: Color in keys:
		d = minf(d, n.distance_to(Vector3(k.r, k.g, k.b) / k.r))
	return (1.0 - smoothstep(tol * 0.6, tol, d)) * smoothstep(0.30, 0.55, c.r)

static func _fire(c: Color) -> bool:
	var v := c.to_rgba32() | 0xff
	return c.a > 0.5 and (v == (P.FIRE[2].to_rgba32() | 0xff) or v == (P.FIRE[3].to_rgba32() | 0xff) or v == (P.FIRE[4].to_rgba32() | 0xff))

## Leak report (see the header).
func _leaks() -> void:
	var tot := [0, 0, 0, 0, 0]
	var names: Array = s.windows.keys()
	names.sort()
	for name: String in names:
		var r: Rect2i = s.windows[name]
		if not s.images.has(name):
			continue
		var im: Image = s.images[name]
		var o: Vector2i = s.origins[name]
		var n := [0, 0, 0, 0]
		var glass := 0
		var cols := {}
		var wr := r.grow(REACH)
		for y in range(wr.position.y, wr.end.y):
			for x in range(wr.position.x, wr.end.x):
				var px := o + Vector2i(x, y)
				if px.x < 0 or px.y < 0 or px.x >= im.get_width() or px.y >= im.get_height():
					continue
				var c := im.get_pixel(px.x, px.y)
				var inb := r.has_point(Vector2i(x, y))
				if _fire(c):
					glass += 1 if inb else 0
					continue
				if c.a < 0.5:
					continue
				var l7 := _glass(c, 0.07) > 0.3
				var l12 := _glass(c, 0.12) > 0.3
				if inb:
					n[0] += 1 if l7 else 0
					n[1] += 1 if l12 else 0
				n[2] += 1 if l7 else 0
				n[3] += 1 if l12 else 0
				if l12:
					var key := c.to_rgba32() | 0xff
					cols[key] = int(cols.get(key, 0)) + 1
		if glass == 0:
			tot[4] += 1
		var top: Array = []
		for k in cols:
			top.append([cols[k], k])
		top.sort()
		top.reverse()
		var ts: PackedStringArray = []
		for t: Array in top.slice(0, 6):
			var cc := Color.hex(t[1])
			ts.append("%s:%d%s" % [cc.to_html(false), t[0], (":" + _names[t[1]]) if _names.has(t[1]) else ""])
		if n[2] + n[3] > 0:
			print("LK2B leak %s band=%s glass=%d leak07=%d leak12=%d reach07=%d reach12=%d top=%s" % [
				name, r, glass, n[0], n[1], n[2], n[3], ",".join(ts)])
		else:
			print("LK2B band %s band=%s glass=%d clean" % [name, r, glass])
		for i in 4:
			tot[i] += 1 if n[i] > 0 else 0
	print("LK2B leaks bands=%d leaking07=%d leaking12=%d reach07=%d reach12=%d dark=%d" % [
		names.size(), tot[0], tot[1], tot[2], tot[3], tot[4]])

## BEFORE | AFTER side by side, rows = modes; 1x and 2x.
func _stack(a: String, b: String, out: String) -> void:
	for grp in [["ind", ["day", "night"]], ["town", ["day", "night", "night12"]], ["town", ["leak"]]]:
		var rows: Array = []
		for mode: String in grp[1]:
			var pa := Image.load_from_file("%s_%s_%s.png" % [a, grp[0], mode])
			var pb := Image.load_from_file("%s_%s_%s.png" % [b, grp[0], mode])
			if pa == null or pb == null:
				print("LK2B stack: missing %s/%s %s" % [grp[0], mode, "before" if pa == null else "after"])
				return
			pa.convert(Image.FORMAT_RGBA8)
			pb.convert(Image.FORMAT_RGBA8)
			rows.append([pa, pb])
		var gap := 8
		var w := 0
		var h := 0
		for r: Array in rows:
			w = maxi(w, (r[0] as Image).get_width() + (r[1] as Image).get_width() + gap)
			h += maxi((r[0] as Image).get_height(), (r[1] as Image).get_height()) + gap
		var c := Image.create(w, h, false, Image.FORMAT_RGBA8)
		c.fill(P.INK)
		var y := 0
		for r: Array in rows:
			var ia: Image = r[0]
			var ib: Image = r[1]
			c.blit_rect(ia, Rect2i(Vector2i.ZERO, ia.get_size()), Vector2i(0, y))
			c.fill_rect(Rect2i(ia.get_width(), y, gap, maxi(ia.get_height(), ib.get_height())), P.BRASS[3])
			c.blit_rect(ib, Rect2i(Vector2i.ZERO, ib.get_size()), Vector2i(ia.get_width() + gap, y))
			y += maxi(ia.get_height(), ib.get_height()) + gap
		var tag: String = grp[0] if grp[1][0] != "leak" else "town_leak"
		c.save_png("%s_%s_1x.png" % [out, tag])
		if tag != "town_leak":
			c.resize(w * 2, h * 2, Image.INTERPOLATE_NEAREST)
			c.save_png("%s_%s_2x.png" % [out, tag])
		print("LK2B stack %s_%s %dx%d" % [out, tag, w, h])

func _time() -> void:
	var A = load("res://game/art/art.gd")
	var B = load("res://game/art/recipes/buildings.gd")
	var IA = load("res://game/art/recipes/industry.gd")
	var T = load("res://tests/test_art.gd")
	var last = null
	for r in 3:
		var c: float = T.calibrate()
		var t0 := Time.get_ticks_usec()
		last = A.build(A.ART_SEED, true)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		print("LK2BT build %d: %.0f ms calib %.1f ratio %.2f industry %.1f workshops %.1f buildings %.1f modern_civ %.1f civic_jobs %.1f" % [
			r, ms, c, ms / c, float(last.ms.get("industry", 0.0)), float(last.ms.get("workshops", 0.0)),
			float(last.ms.get("buildings", 0.0)), float(last.ms.get("modern_civ", 0.0)), float(last.ms.get("civic_jobs", 0.0))])
	var seed: int = A.ART_SEED
	for rnd in 2:
		var tot := [0.0, 0.0]
		for kind: String in KINDS:
			var t0 := Time.get_ticks_usec()
			var res
			match kind:
				"research_hut": res = IA._research_hut(seed)
				"mine": res = IA._mine(seed)
				_: res = IA._workshop(kind, seed)
			var t1 := Time.get_ticks_usec()
			var im: Image = res[0] if res is Array else res
			B._outline(im, P.INK)
			var t2 := Time.get_ticks_usec()
			tot[0] += (t1 - t0) / 1000.0
			tot[1] += (t2 - t1) / 1000.0
			if rnd == 1:
				print("LK2BT %s draw=%.2f outline=%.2f" % [kind, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0])
		print("LK2BT kinds %s: draw=%.1f outline=%.1f" % ["cold" if rnd == 0 else "warm", tot[0], tot[1]])

## Best-of-3 ms per drawing function (the lane's build budget: where the art build time goes).
func _prof() -> void:
	var B = load("res://game/art/recipes/buildings.gd")
	var CJ = load("res://game/art/recipes/civic_jobs.gd")
	var MC = load("res://game/art/recipes/modern_civ.gd")
	var IA = load("res://game/art/recipes/industry.gd")
	var A = load("res://game/art/art.gd")
	var seed: int = A.ART_SEED
	A.build(seed, true)
	var jobs := []
	for f in ["_crate", "_storage", "_campfire", "_woodcutter", "_quarry", "_forager", "_farm", "_sawmill", "_warehouse",
			"_ranch", "_mill", "_bakery", "_weaver", "_mason", "_site1", "_site2", "_site3", "_flame_frames"]:
		jobs.append(["B." + f, B, f, [seed]])
	jobs.append(["B._mill_sail_frames", B, "_mill_sail_frames", []])
	for kind: String in B.HOME_KINDS:
		for stage in 2:
			for v in B.HOME_VARIANTS:
				jobs.append(["B.home %s.%d~%d" % [kind, stage, v], B, "draw_home", [kind, stage, v, seed]])
	for f in ["_school", "_university", "_clinic", "_school0", "_clinic0", "_university0"]:
		jobs.append(["CJ." + f, CJ, f, [seed]])
	for f in ["_shelter", "_house", "_stone_house", "_school", "_university", "_clinic"]:
		jobs.append(["MC." + f, MC, f, [seed]])
	jobs.append(["IA._research_hut", IA, "_research_hut", [seed]])
	jobs.append(["IA._mine", IA, "_mine", [seed]])
	for k in ["powder_mill", "arsenal"]:
		jobs.append(["IA." + k, IA, "_workshop", [k, seed]])
	var best := {}
	var post := {}
	for rnd in 3:
		B._tones.clear()
		for j: Array in jobs:
			var t0 := Time.get_ticks_usec()
			var res = (j[1] as Script).callv(j[2], j[3])
			var ms := (Time.get_ticks_usec() - t0) / 1000.0
			best[j[0]] = minf(best.get(j[0], 1e9), ms)
			var im: Image = null
			if res is Image:
				im = res
			elif res is Array and res.size() > 0 and res[0] is Image:
				im = res[0]
			if im == null or im.get_width() < 8:
				continue
			var o := Vector2i(im.get_width() / 2, im.get_height() - 2)
			var t1 := Time.get_ticks_usec()
			B._outline(im, P.INK)
			var t2 := Time.get_ticks_usec()
			B._shadow(im, o, 30)
			var t3 := Time.get_ticks_usec()
			var band: Rect2i = B._window_band(im, o)
			var t4 := Time.get_ticks_usec()
			B._glass_safe(im, o, band)
			var t5 := Time.get_ticks_usec()
			var pr: Array = post.get(j[0], [1e9, 1e9, 1e9, 1e9])
			pr = [minf(pr[0], (t2 - t1) / 1000.0), minf(pr[1], (t3 - t2) / 1000.0), minf(pr[2], (t4 - t3) / 1000.0),
				minf(pr[3], (t5 - t4) / 1000.0)]
			post[j[0]] = pr
	var keys: Array = best.keys()
	keys.sort_custom(func(a, b): return best[a] > best[b])
	var tot := 0.0
	var tp := [0.0, 0.0, 0.0, 0.0]
	for k: String in keys:
		tot += best[k]
		var pr: Array = post.get(k, [0.0, 0.0, 0.0, 0.0])
		for i in 4:
			tp[i] += pr[i]
		print("LK2BP %-26s draw=%.2f outline=%.2f shadow=%.2f band=%.2f gsafe=%.2f" % [k, best[k], pr[0], pr[1], pr[2], pr[3]])
	print("LK2BP total draw=%.1f outline=%.1f shadow=%.1f band=%.1f gsafe=%.1f" % [tot, tp[0], tp[1], tp[2], tp[3]])

## The lane's speedups A/B in one process: full art builds with B.legacy_draw on (the old paths) and off,
## interleaved, best of 3 each; then every sprite, origin and window band of the two builds compared byte for byte.
func _ab() -> void:
	var A = load("res://game/art/art.gd")
	var B = load("res://game/art/recipes/buildings.gd")
	var T = load("res://tests/test_art.gd")
	A.build(A.ART_SEED, true)
	var best := {true: INF, false: INF}
	var keep := {}
	for r in 3:
		for leg: bool in [true, false]:
			B.legacy_draw = leg
			var c: float = T.calibrate()
			var t0 := Time.get_ticks_usec()
			var st = A.build(A.ART_SEED, true)
			var ms := (Time.get_ticks_usec() - t0) / 1000.0
			print("LK2BAB round %d %s: %.0f ms calib %.1f ratio %.2f buildings %.1f civic_jobs %.1f industry %.1f transport %.1f outpost %.1f" % [
				r, "legacy" if leg else "fast", ms, c, ms / c, float(st.ms.get("buildings", 0.0)), float(st.ms.get("civic_jobs", 0.0)),
				float(st.ms.get("industry", 0.0)), float(st.ms.get("transport", 0.0)), float(st.ms.get("outpost", 0.0))])
			best[leg] = minf(best[leg], ms)
			keep[leg] = st
	B.legacy_draw = false
	var a = keep[true]
	var b = keep[false]
	var same := 0
	var diff: Array = []
	for n: String in a.images:
		var ia: Image = a.images[n]
		var ib: Image = b.images.get(n)
		if ib != null and ia.get_size() == ib.get_size() and ia.get_data() == ib.get_data() \
				and a.origins.get(n) == b.origins.get(n) and a.windows.get(n) == b.windows.get(n):
			same += 1
		else:
			diff.append(n)
	print("LK2BAB best legacy %.1f ms fast %.1f ms (%.1f ms saved); sprites same %d differ %d (names %d vs %d) %s" % [
		best[true], best[false], best[true] - best[false], same, diff.size(), a.images.size(), b.images.size(), str(diff.slice(0, 12))])
