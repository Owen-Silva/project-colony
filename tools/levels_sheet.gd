extends SceneTree
## Building levels art sheet (lane levels, 2026-12-05): game/art/levels_art.gd next to today's art, headless.
##   <console> --headless --path . -s tools/levels_sheet.gd -- --out=DIR
## Writes (1x = art px; 2x/3x = nearest):
##   compare_1x/2x   today's stage 1-3 buildings + colonist + hero (the bar the new art must meet)
##   homes_1x/2x     the 7-level home ladder (L1/L2 = today's house and stone house), a colonist at each door
##   works_1x/2x     farm, workshop and storage at L1, L4 and L7
##   sheet_1x        compare + homes + works stacked
##   night_1x        homes + works at night: a grade-like tint where the KEYED colours (and today's window
##                   glass, FIRE[2..4]) stay lit with a small halo
##   fade_2x         a colonist behind the L6 tower: drawn as today (hidden) | with the planned stepped-oval fade
##   crop_<kind>_3x  each new sprite alone at 3x
## Prints LEVELS lines: per-sprite build ms and size, and the new art's pixel / memory totals.

const LA = preload("res://game/art/levels_art.gd")
const ArtM = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")
const PF = preload("res://ui/theme/pixel_font.gd")

const GAP := 14          # px between buildings
const FRONT := 26        # ground in front of the baseline (a paved street for the colonists)
const LABEL_H := 22      # two lines of the pixel font
const STRIP := Color("#1d1728")
const TEXT := Color("#fbf1d8")
const STAGE := {"home": [1, 2, 3, 4, 4, 6, 8], "farm": [1, 2, 3, 4, 4, 6, 8], "workshop": [1, 2, 3, 4, 4, 6, 8], "storage": [1, 2, 3, 4, 4, 6, 8]}

var _set
var _new := {}

func _init() -> void:
	var out := ProjectSettings.globalize_path("res://_shots/levels")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	var t := Time.get_ticks_msec()
	_set = ArtM.build(ArtM.ART_SEED, false)
	print("LEVELS today's art set built: %d ms" % (Time.get_ticks_msec() - t))
	var px_total := 0
	var ms_total := 0.0
	for fam: String in ["home", "farm", "workshop", "storage"]:
		for lv: int in LA.drawn(fam):
			var t0 := Time.get_ticks_usec()
			var im: Image = LA.image(fam, lv)
			var t1 := Time.get_ticks_usec()
			var sh: Image = LA.shadow(im)
			var t2 := Time.get_ticks_usec()
			_new["%s%d" % [fam, lv]] = {"img": im, "sh": sh}
			var u := im.get_used_rect()
			px_total += im.get_width() * im.get_height()
			ms_total += (t2 - t0) / 1000.0
			print("LEVELS sprite %s L%d: %dx%d (used %dx%d), shadow %dx%d, %.1f ms + %.1f ms shadow" % [fam, lv,
				im.get_width(), im.get_height(), u.size.x, u.size.y, sh.get_width(), sh.get_height(),
				(t1 - t0) / 1000.0, (t2 - t1) / 1000.0])
	print("LEVELS total: %d new sprites, %d px = %.2f MB RGBA8 (%.2f MB with mips), built in %.0f ms" % [_new.size(),
		px_total, px_total * 4 / 1048576.0, px_total * 4 * 4 / 3.0 / 1048576.0, ms_total])
	var compare := _row([_old("building/shelter", "s1", "Shelter"), _old("building/house", "s2", "House"),
		_old("building/stone_house", "s2", "Stone house"), _old("building/storage", "s1", "Storage"),
		_old("building/warehouse", "s2", "Warehouse"), _old("building/farm", "s1", "Farm"),
		_old("building/sawmill", "s1", "Sawmill"), _old("building/smelter", "s3", "Smelter"),
		_old("building/machine_shop", "s3", "Machine shop"), _old("building/wind_turbine", "s3", "Wind turbine"),
		_old("building/research_hut", "s3", "Research hut")], true, true)
	var homes := _row([_old("building/house", "L1 s1", "Wood house"), _old("building/stone_house", "L2 s2", "Stone house"),
		_nw("home", 3), _nw("home", 4), _nw("home", 5), _nw("home", 6), _nw("home", 7)], true, true)
	var works := _row([_old("building/farm", "L1 s1", "Farm"), _nw("farm", 4), _nw("farm", 7),
		_old("building/sawmill", "L1 s1", "Sawmill"), _nw("workshop", 4), _nw("workshop", 7),
		_old("building/storage", "L1 s1", "Storage"), _nw("storage", 4), _nw("storage", 7)], true, false)
	_save(compare, out + "/compare", [1, 2])
	_save(homes, out + "/homes", [1, 2])
	_save(works, out + "/works", [1, 2])
	var sheet := _stack([compare, homes, works])
	_save(sheet, out + "/sheet", [1])
	_save(_night(_stack([homes, works])), out + "/night", [1])
	_save(_fade_demo(), out + "/fade", [2])
	for k: String in _new:
		var fam := k.rstrip("0123456789")
		var lv := int(k.substr(fam.length()))
		_save(_row([_nw(fam, lv)], true, false), out + "/crop_" + k, [3])
	quit(0)

# --- Items -----------------------------------------------------------------------------------------------

func _old(name: String, l1: String, l2: String) -> Dictionary:
	var sh = _set.images.get(name + ".shadow", null)
	return {"img": _set.images[name], "o": _set.origins[name], "sh": sh, "l1": l1, "l2": l2}

func _nw(fam: String, lv: int) -> Dictionary:
	var d: Dictionary = _new["%s%d" % [fam, lv]]
	var im: Image = d.img
	var names: Array = LA.NAMES[fam]
	return {"img": im, "o": LA.origin(im), "sh": d.sh, "l1": "L%d s%d" % [lv, STAGE[fam][lv - 1]], "l2": names[lv - 1]}

# --- Composition -----------------------------------------------------------------------------------------

## Buildings on one baseline, shadows first, then sprites, then people standing on the street in front.
func _row(items: Array, people: bool, hero: bool) -> Image:
	var up := 0
	var xs: Array[int] = []
	var x := GAP
	for it: Dictionary in items:
		var o: Vector2i = it.o
		var sp: Image = it.img
		up = maxi(up, o.y + 8)
		xs.append(x)
		x += maxi(sp.get_width(), 60) + GAP
	if hero:
		x += 24
	var im := _ground(x, up + FRONT, up)
	for i in items.size():
		var it: Dictionary = items[i]
		var o: Vector2i = it.o
		if it.sh != null:
			_blend(im, it.sh, xs[i], up - o.y)
	for i in items.size():
		var it: Dictionary = items[i]
		var o: Vector2i = it.o
		_blend(im, it.img, xs[i], up - o.y)
	if people:
		for i in items.size():
			var it: Dictionary = items[i]
			var o: Vector2i = it.o
			_person(im, "colonist/idle#0", xs[i] + o.x - 16, up + 10)
	if hero:
		_person(im, "hero/idle#0", x - 22, up + 12)
		_person(im, "colonist/walk#2", x - 38, up + 16)
	var lab := Image.create_empty(im.get_width(), im.get_height() + LABEL_H, false, Image.FORMAT_RGBA8)
	lab.fill(STRIP)
	lab.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
	for i in items.size():
		var it: Dictionary = items[i]
		_text(lab, xs[i], im.get_height() + 2, it.l1)
		_text(lab, xs[i], im.get_height() + 12, it.l2)
	return lab

func _person(im: Image, name: String, fx: int, fy: int) -> void:
	if not _set.images.has(name):
		return
	var o: Vector2i = _set.origins[name]
	_blend(im, _set.images[name], fx - o.x, fy - o.y)

func _blend(dst: Image, src: Image, x: int, y: int) -> void:
	dst.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), Vector2i(x, y))

## Grass with a paved street in front of the baseline.
func _ground(w: int, h: int, base: int) -> Image:
	var im := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	im.fill(P.GRASS[2])
	for y in h:
		for x in w:
			var hv := Px.hash3(x >> 1, y >> 1, 77) % 100
			if y >= base + 4 and y < base + 18:
				var c: Color = P.GRAVEL[2] if hv >= 12 else P.GRAVEL[1]
				if y == base + 4:
					c = P.GRAVEL[3]
				elif y == base + 17:
					c = P.GRAVEL[0]
				im.set_pixel(x, y, c)
			elif hv < 4:
				im.set_pixel(x, y, P.GRASS[1])
			elif hv < 7:
				im.set_pixel(x, y, P.GRASS[3])
	return im

func _stack(rows: Array) -> Image:
	var w := 0
	var h := 0
	for r: Image in rows:
		w = maxi(w, r.get_width())
		h += r.get_height() + 4
	var im := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	im.fill(STRIP)
	var y := 0
	for r: Image in rows:
		im.blit_rect(r, Rect2i(Vector2i.ZERO, r.get_size()), Vector2i(0, y))
		y += r.get_height() + 4
	return im

func _text(im: Image, x: int, y: int, s: String) -> void:
	for i in s.length():
		var g: Image = PF.glyph(s[i])
		for gy in g.get_height():
			for gx in g.get_width():
				if g.get_pixel(gx, gy).a > 0.5 and x + gx < im.get_width() and y + gy < im.get_height():
					im.set_pixel(x + gx, y + gy, TEXT)
		x += g.get_width() + 1

func _save(im: Image, base: String, scales: Array) -> void:
	for k: int in scales:
		var path := "%s_%dx.png" % [base, k]
		var o := Px.scaled(im, k) if k > 1 else im
		o.save_png(path)
		print("wrote %s (%dx%d)" % [path, o.get_width(), o.get_height()])

# --- Night preview ---------------------------------------------------------------------------------------

## Grade-like night: everything tinted towards TINT_NIGHT and darkened, except pixels of a lit colour (the
## KEYED set + today's window glass), which stay at full strength and throw a 2 px halo.
func _night(src: Image) -> Image:
	var keys := {}
	for c: Color in LA.KEYED + [P.FIRE[2], P.FIRE[3], P.FIRE[4]]:
		keys[_key(c)] = true
	var w := src.get_width()
	var h := src.get_height()
	var data := src.get_data()
	var out := data.duplicate()
	var lit := PackedByteArray()
	lit.resize(w * h)
	var tn := P.TINT_NIGHT
	for i in w * h:
		var j := i * 4
		var k := (data[j] << 16) | (data[j + 1] << 8) | data[j + 2]
		if keys.has(k):
			lit[i] = 1
			continue
		out[j] = int(data[j] * tn.r * 0.62)
		out[j + 1] = int(data[j + 1] * tn.g * 0.62)
		out[j + 2] = int(data[j + 2] * tn.b * 0.7)
	for y in h:
		for x in w:
			if lit[y * w + x] == 0:
				continue
			var j := (y * w + x) * 4
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var xx := x + dx
					var yy := y + dy
					if xx < 0 or yy < 0 or xx >= w or yy >= h or lit[yy * w + xx] == 1:
						continue
					var q := (yy * w + xx) * 4
					var f := 0.16 if absi(dx) + absi(dy) <= 2 else 0.07
					out[q] = mini(255, out[q] + int(data[j] * f))
					out[q + 1] = mini(255, out[q + 1] + int(data[j + 1] * f))
					out[q + 2] = mini(255, out[q + 2] + int(data[j + 2] * f))
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)

func _key(c: Color) -> int:
	return (c.r8 << 16) | (c.g8 << 8) | c.b8

# --- Fade demo -------------------------------------------------------------------------------------------

## Two copies of the L6 tower with a colonist standing 40 px behind its front edge: left as drawn today
## (hidden), right with the planned fade (tower pixels inside a 2-px-stepped oval round the colonist drop to
## 30 % alpha, ink to 55 %, so the silhouette stays).
func _fade_demo() -> Image:
	var d: Dictionary = _new["home6"]
	var tw: Image = d.img
	var o := LA.origin(tw)
	var cell := tw.get_width() + 70
	var up := o.y + 8
	var im := _ground(cell * 2, up + FRONT, up)
	for side in 2:
		var x0 := side * cell + 10
		_blend(im, d.sh, x0, up - o.y)
		var fx := x0 + o.x + 6
		var fy := up - 40
		_person(im, "colonist/walk#1", fx, fy)
		var t := tw
		if side == 1:
			t = tw.duplicate() as Image
			var cy := fy - 12
			for y in t.get_height():
				for x in t.get_width():
					var px := x0 + x
					var py := up - o.y + y
					var nx := float(((px - fx) >> 1) << 1) / 16.0
					var ny := float(((py - cy) >> 1) << 1) / 22.0
					if nx * nx + ny * ny <= 1.0:
						var c := t.get_pixel(x, y)
						if c.a > 0.0:
							var ink := c.r8 == P.INK.r8 and c.g8 == P.INK.g8 and c.b8 == P.INK.b8
							c.a *= 0.55 if ink else 0.3
							t.set_pixel(x, y, c)
		_blend(im, t, x0, up - o.y)
		_person(im, "hero/idle#0", x0 + o.x + 40, up + 12)
	return im
