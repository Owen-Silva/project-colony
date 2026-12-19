extends SceneTree
## navy-n4 proof shots of the three navy defence pieces (game/art/recipes/army_walls.gd: aa_gun, coastal_gun,
## radar_post): a coastal scene composed at 320x180 (sea, beach, grass; the new pieces beside an MG nest, an AT gun
## and riflemen for scale), saved day and night at 1280x720 (x4) and 1920x1080 (x6), plus a contact sheet of every
## piece, stage 0 / 1, both team tints, day and night. Night is the CPU grade of tools/modern_civ_sheet.gd without
## lights (dk = 1). Headless, no renderer needed:
##   <godot> --headless --path . -s tools/navy_defence_shots.gd -- --out=shots/navy_n4

const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")
const S = preload("res://game/art/recipes/army_walls.gd")
const TINTS := [Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25)]
const NIGHT_COL := Color(0.29, 0.35, 0.60)

var _out := "shots/navy_n4"
var AU
var files := 0

func _initialize() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--out="): _out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	AU = load("res://game/art/recipes/army_units.gd")
	_scene()
	_sheet()
	print("NAVY SHOTS: %d files" % files)
	quit(0)

func _save(im: Image, name: String) -> void:
	var p := _out.path_join(name)
	im.save_png(p)
	files += 1
	print("NAVY SHOTS: %s %dx%d" % [p, im.get_width(), im.get_height()])

func _tint(im: Image, tint: Color) -> Image:
	var o := im.duplicate() as Image
	var ramp := [tint * 0.45, tint * 0.72, tint, tint.lerp(P.WHITE, 0.38)]
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a < 0.5 or c.r8 != 255 or c.g8 != 0:
				continue
			var k := [200, 210, 220, 230].find(c.b8)
			if k < 0:
				continue
			var t: Color = ramp[k]
			t.a = 1.0
			o.set_pixel(x, y, t)
	return o

func _night(src: Image) -> Image:
	var dst := src.duplicate() as Image
	for y in src.get_height():
		for x in src.get_width():
			var c := src.get_pixel(x, y)
			var gl := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			dst.set_pixel(x, y, Color(minf(lerpf(gl, c.r, 0.5) * NIGHT_COL.r * 1.25, 1.0),
				minf(lerpf(gl, c.g, 0.5) * NIGHT_COL.g * 1.25, 1.0), minf(lerpf(gl, c.b, 0.5) * NIGHT_COL.b * 1.25, 1.0), c.a))
	return dst

func _ground(w: int, h: int, shore_y: Callable) -> Image:
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var s: int = shore_y.call(x)
			var r := Px.hash3(x, y, 77) % 97
			var c: Color
			if y >= s + 10:
				c = P.WATER[2] if (y + (x / 7)) % 9 != 0 else P.WATER[3]
				if y < s + 12: c = P.WATER[4]
			elif y >= s:
				c = P.SAND[2] if r > 3 else P.SAND[1]
			else:
				c = P.GRASS[2]
				if r == 0: c = P.GRASS[3]
				elif r == 1: c = P.GRASS[1]
			im.set_pixel(x, y, c)
	return im

func _def(kind: String, st: int, tint: int) -> Image:
	return _tint(S.defence(kind, st), TINTS[tint])

func _soldier(tint: int) -> Image:
	var f: Dictionary = AU.frames("rifleman")
	return _tint(f["idle"][0], TINTS[tint])

## 320x180: sea along the bottom, a beach, grass above; one tile = 32 px; sprites pasted north to south.
func _scene() -> void:
	var shore := func(x: int) -> int: return 132 + int(6.0 * sin(x * 0.03))
	var im := _ground(320, 180, shore)
	var pieces := [   # [tile x, ground y, kind, stage, tint]
		[1, 52, "radar_post", 0, 0], [4, 54, "aa_gun", 0, 0], [7, 52, "radar_post", 1, 1], [9, 54, "aa_gun", 1, 1],
		[0, 98, "mg_nest", 0, 0], [2, 108, "coastal_gun", 0, 0], [5, 102, "at_gun", 0, 0], [8, 108, "coastal_gun", 1, 1],
	]
	pieces.sort_custom(func(a: Array, b: Array) -> bool: return a[1] < b[1])
	for p: Array in pieces:
		Px.paste(im, _def(p[2], p[3], p[4]), p[0] * 32 + 16 - S.WALL_ORIGIN.x, p[1] - S.WALL_ORIGIN.y)
	for sx: Vector2i in [Vector2i(108, 80), Vector2i(124, 82), Vector2i(212, 124)]:
		var sol := _soldier(0 if sx.x < 200 else 1)
		Px.paste(im, sol, sx.x - sol.get_width() / 2, sx.y - sol.get_height() + 4)
	var n := _night(im)
	_save(im, "coast_day_1x.png")
	_save(n, "coast_night_1x.png")
	_save(Px.scaled(im, 4), "coast_day_1280x720.png")
	_save(Px.scaled(n, 4), "coast_night_1280x720.png")
	_save(Px.scaled(im, 6), "coast_day_1920x1080.png")
	_save(Px.scaled(n, 6), "coast_night_1920x1080.png")

## Contact sheet: rows = aa_gun, coastal_gun, radar_post, then the old defences for comparison; columns = stage 0/1
## x tint 0/1 on grass; day on the left half, night on the right. Saved x1 and x4.
func _sheet() -> void:
	var kinds: Array = S.NAVY_DEFENCE_KINDS + ["bunker", "mg_nest", "at_gun"]
	var cw := 40
	var ch := 60
	var day := Image.create(4 * cw, kinds.size() * ch, false, Image.FORMAT_RGBA8)
	day.fill(P.GRASS[2])
	for r in kinds.size():
		for c in 4:
			Px.paste(day, _def(kinds[r], c % 2, c / 2), c * cw + 4, r * ch + 2)
	var both := Image.create(8 * cw + 8, kinds.size() * ch, false, Image.FORMAT_RGBA8)
	both.fill(Color("#2a2536"))
	both.blit_rect(day, Rect2i(Vector2i.ZERO, day.get_size()), Vector2i.ZERO)
	var n := _night(day)
	both.blit_rect(n, Rect2i(Vector2i.ZERO, n.get_size()), Vector2i(4 * cw + 8, 0))
	_save(both, "sheet_1x.png")
	_save(Px.scaled(both, 4), "sheet_4x.png")
