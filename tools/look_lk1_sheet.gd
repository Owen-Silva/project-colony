extends SceneTree
## Look-lk1 contact sheet: the aged home and service kinds at each look stage (Art.STAGE_SUFFIX), then six seeded
## home variants per stage (the look six tiles pick). Headless, Image ops only, noon (no night grade).
##   <godot> --headless --path . -s tools/look_lk1_sheet.gd -- --strip=<dir>/<name>
##       builds this tree's art, writes <name>.png (all rows, 2x) and <name>_r<row>_<chunk>.png (each row in three
##       six-cell chunks, 2x, for looking at), prints
##       "LK1 atlas WxH used_h=<px> bytes=<n> sprites=<n> build_ms=<f> buildings=<f> civic_jobs=<f> modern_civ=<f>
##        town_civ=<f>" and "LK1 cells exact=<n> fallback=<n>"
##   <godot> --headless --path . -s tools/look_lk1_sheet.gd -- --stack=<before.png>,<after.png>,<out.png>
##       stacks BEFORE over AFTER (grey band above BEFORE, green band above AFTER)
##   <godot> --headless --path . -s tools/look_lk1_sheet.gd -- --time
##       times three full builds (+ the test_art calibration), then each home stage/variant's draw, outline, shadow
##       and window-band scan (cold roof-tone cache, then warm), and checks _window_band against a pixel scan on
##       every sprite with a window band: "LK1T ..." lines
##   <godot> --headless --path . -s tools/look_lk1_sheet.gd -- --digest
##       builds this tree's art and prints "LK1D <sprite> <w>x<h> <md5 of its pixels>" for every sprite, sorted
##       (diff two trees' lines to prove a change pixel-identical)
## Rows: 0 = KINDS x stages 0,1,2 (18 cells); 1..3 = shelter, house, stone_house: stages 0,1,2 x the six TILES.
## Cell marker (top-left square): green = the exact stage/variant sprite exists, grey = the game falls back.
## Works on a tree without look-lk1 (origin/main): no Art.aged_key there, so every stage-1 cell falls back.
## Tools only: not part of the game or the suite (cloud: tools/cloud_look_lk1_sheet.sh).

const P = preload("res://game/art/palette.gd")
const KINDS := ["shelter", "house", "stone_house", "school", "university", "clinic"]
const HOMES := ["shelter", "house", "stone_house"]
const SUF := ["", ".t", ".m"]
const TILES := [Vector2i(10, 10), Vector2i(13, 10), Vector2i(16, 11), Vector2i(10, 14), Vector2i(13, 15), Vector2i(17, 14)]
const CW := 116
const CH := 168
const ZOOM := 2

var _exact := 0
var _fallback := 0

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
	elif args.has("digest"):
		_digest()
	else:
		print("LK1 usage: --strip=<dir>/<name> | --stack=<a.png>,<b.png>,<out.png> | --time | --digest")
	quit()

func _digest() -> void:
	var A = load("res://game/art/art.gd")
	var s = A.build(A.ART_SEED, true)
	var names: Array = s.images.keys()
	names.sort()
	for n: String in names:
		var im: Image = s.images[n]
		var hc := HashingContext.new()
		hc.start(HashingContext.HASH_MD5)
		hc.update(im.get_data())
		print("LK1D %s %dx%d %s" % [n, im.get_width(), im.get_height(), hc.finish().hex_encode()])
	print("LK1D done sprites=%d" % names.size())

func _strip(out: String) -> void:
	var A = load("res://game/art/art.gd")
	var t0 := Time.get_ticks_usec()
	var s = A.build(A.ART_SEED, true)
	var build_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var used := 0
	for n in s.regions:
		used = maxi(used, (s.regions[n] as Rect2i).end.y)
	var ai: Image = s.atlas_image
	print("LK1 atlas %dx%d used_h=%d bytes=%d sprites=%d build_ms=%.0f buildings=%.1f civic_jobs=%.1f modern_civ=%.1f town_civ=%.1f" % [
		ai.get_width(), ai.get_height(), used, ai.get_data().size(), s.images.size(), build_ms,
		float(s.ms.get("buildings", 0.0)), float(s.ms.get("civic_jobs", 0.0)), float(s.ms.get("modern_civ", 0.0)),
		float(s.ms.get("town_civ", 0.0))])
	var has_pick := false
	for m in A.get_script_method_list():
		if m.name == "aged_key":
			has_pick = true
	var rows: Array = []
	var r0: Array = []
	for k in KINDS:
		for st in 3:
			r0.append(_pick(A, s, has_pick, k, st, Vector2i.ZERO))
	rows.append(r0)
	for k in HOMES:
		var r: Array = []
		for st in 3:
			for t in TILES:
				r.append(_pick(A, s, has_pick, k, st, t))
		rows.append(r)
	var sheet := Image.create(CW * 18, CH * rows.size(), false, Image.FORMAT_RGBA8)
	sheet.fill(P.INK)
	for ri in rows.size():
		for ci in rows[ri].size():
			var cell := _cell(s, rows[ri][ci][0], rows[ri][ci][1], ci % 3 if ri == 0 else ci / 6)
			sheet.blit_rect(cell, Rect2i(Vector2i.ZERO, cell.get_size()), Vector2i(ci * CW, ri * CH))
	var big := sheet.duplicate() as Image
	big.resize(sheet.get_width() * ZOOM, sheet.get_height() * ZOOM, Image.INTERPOLATE_NEAREST)
	big.save_png(out + ".png")
	for ri in rows.size():
		for ch in 3:
			var c := sheet.get_region(Rect2i(ch * 6 * CW, ri * CH, 6 * CW, CH))
			c.resize(c.get_width() * ZOOM, c.get_height() * ZOOM, Image.INTERPOLATE_NEAREST)
			c.save_png("%s_r%d_%d.png" % [out, ri, ch])
	print("LK1 cells exact=%d fallback=%d sheet=%s.png %dx%d" % [_exact, _fallback, out, big.get_width(), big.get_height()])

## [sprite name the game draws, exact?] for `kind` at `stage` on tile `t`.
func _time() -> void:
	var A = load("res://game/art/art.gd")
	var B = load("res://game/art/recipes/buildings.gd")
	var T = load("res://tests/test_art.gd")
	var last = null
	for r in 3:
		var c: float = T.calibrate()
		var t0 := Time.get_ticks_usec()
		last = A.build(A.ART_SEED, true)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		print("LK1T build %d: %.0f ms calib %.1f ratio %.2f buildings %.1f civic_jobs %.1f modern_civ %.1f" % [
			r, ms, c, ms / c, float(last.ms.get("buildings", 0.0)), float(last.ms.get("civic_jobs", 0.0)),
			float(last.ms.get("modern_civ", 0.0))])
	var top: Array = []
	for k in last.ms:
		top.append([float(last.ms[k]), k])
	top.sort()
	top.reverse()
	print("LK1T top recipes %s" % [top.slice(0, 8)])
	if not ("HOME_SPEC" in B):
		return
	for rnd in 2:
		if rnd == 0:
			B._tones.clear()
		var tot := [0.0, 0.0, 0.0, 0.0]
		for kind: String in HOMES:
			var sp: Array = B.HOME_SPEC[kind]
			var o: Vector2i = B._origin(sp[0], sp[1], sp[2])
			for stage in 2:
				for v in B.HOME_VARIANTS:
					var t0 := Time.get_ticks_usec()
					var im: Image = B.draw_home(kind, stage, v, A.ART_SEED)
					var t1 := Time.get_ticks_usec()
					B._outline(im, P.INK)
					var t2 := Time.get_ticks_usec()
					B._shadow(im, o, sp[3])
					var t3 := Time.get_ticks_usec()
					B._window_band(im, o)
					var t4 := Time.get_ticks_usec()
					var d := [(t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t3 - t2) / 1000.0, (t4 - t3) / 1000.0]
					for i in 4:
						tot[i] += d[i]
					if rnd == 0:
						print("LK1T %s s%d v%d draw=%.2f outline=%.2f shadow=%.2f band=%.2f" % [kind, stage, v, d[0], d[1], d[2], d[3]])
		print("LK1T homes %s: draw=%.1f outline=%.1f shadow=%.1f band=%.1f (%d sprites)" % [
			"cold" if rnd == 0 else "warm", tot[0], tot[1], tot[2], tot[3], HOMES.size() * 2 * B.HOME_VARIANTS])
	# _window_band (what the build registers) vs a reference RGB scan, on every sprite that has a band
	var same := 0
	var diff: Array = []
	var ref_ms := 0.0
	for n: String in last.windows:
		if not last.images.has(n):
			continue
		var im: Image = last.images[n]
		var o: Vector2i = last.origins[n]
		var t0 := Time.get_ticks_usec()
		var want := _ref_band(im, o)
		ref_ms += (Time.get_ticks_usec() - t0) / 1000.0
		var got: Rect2i = B._window_band(im, o)
		if got == want:
			same += 1
		else:
			diff.append("%s %s/%s" % [n, got, want])
	print("LK1T band check same=%d diff=%d ref_scan_ms=%.1f %s" % [same, diff.size(), ref_ms, diff.slice(0, 6)])

## The pre-lk1 _window_band scan (get_pixel per pixel), the reference the fast band must equal.
static func _ref_band(im: Image, o: Vector2i) -> Rect2i:
	var keys := [P.FIRE[2], P.FIRE[3], P.FIRE[4]]
	var lo := Vector2i(1 << 20, 1 << 20)
	var hi := Vector2i(-1, -1)
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a > 0.5 and (c.is_equal_approx(keys[0]) or c.is_equal_approx(keys[1]) or c.is_equal_approx(keys[2])):
				lo = Vector2i(mini(lo.x, x), mini(lo.y, y))
				hi = Vector2i(maxi(hi.x, x), maxi(hi.y, y))
	if hi.x < 0:
		return Rect2i()
	return Rect2i(lo - o, hi - lo + Vector2i.ONE)

func _pick(A, s, has_pick: bool, kind: String, stage: int, t: Vector2i) -> Array:
	var base := "building/" + kind
	var name := base
	if has_pick:
		name = A.aged_key(s, base, kind, stage, t.x, t.y)
	elif stage == 2 and s.has(base + ".m"):
		name = base + ".m"
	var want: String = base + SUF[stage]
	var exact: bool = name.begins_with(want) and (name.length() == want.length() or name.substr(want.length(), 1) == "~")
	if stage == 0:
		exact = not name.contains(".")
	if exact:
		_exact += 1
	else:
		_fallback += 1
	return [name, exact]

func _cell(s, name: String, exact: bool, stage: int) -> Image:
	var im := Image.create(CW, CH, false, Image.FORMAT_RGBA8)
	im.fill(P.GRASS[2])
	Px_rect(im, 0, 0, CW, 1, P.GRASS[1])
	Px_rect(im, 0, 0, 1, CH, P.GRASS[1])
	var o := Vector2i(CW / 2, CH - 10)
	for n in [name + ".shadow", name]:
		if not s.images.has(n):
			continue
		var src: Image = s.images[n]
		var so: Vector2i = s.origins[n]
		im.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), o - so)
	Px_rect(im, 3, 3, 6, 6, P.INK)
	Px_rect(im, 4, 4, 4, 4, P.LEAF[3] if exact else P.STONE[2])
	# stage pips under the marker: 1..3 dots
	for i in stage + 1:
		Px_rect(im, 4 + i * 3, 11, 2, 2, Color.WHITE)
	return im

func Px_rect(im: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	im.fill_rect(Rect2i(x, y, w, h).intersection(Rect2i(Vector2i.ZERO, im.get_size())), c)

func _stack(a: String, b: String, out: String) -> void:
	var ia := Image.load_from_file(a)
	var ib := Image.load_from_file(b)
	if ia == null or ib == null:
		print("LK1 stack: missing input")
		return
	var w := maxi(ia.get_width(), ib.get_width())
	var band := 12
	var im := Image.create(w, ia.get_height() + ib.get_height() + band * 2, false, Image.FORMAT_RGBA8)
	im.fill(P.INK)
	im.fill_rect(Rect2i(0, 0, w, band), P.STONE[2])
	ia.convert(Image.FORMAT_RGBA8)
	ib.convert(Image.FORMAT_RGBA8)
	im.blit_rect(ia, Rect2i(Vector2i.ZERO, ia.get_size()), Vector2i(0, band))
	im.fill_rect(Rect2i(0, band + ia.get_height(), w, band), P.LEAF[3])
	im.blit_rect(ib, Rect2i(Vector2i.ZERO, ib.get_size()), Vector2i(0, band * 2 + ia.get_height()))
	im.save_png(out)
	print("LK1 stack %s %dx%d" % [out, im.get_width(), im.get_height()])
