extends SceneTree
## Army art proof sheets (lane army-art). Run windowed (the GPU check draws through the real team shader):
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_art_variants.gd -- --out=shots/army [--raw]
## --raw: only game/art/recipes/army_units.gd (no atlas): every humanoid kind, all 10 frames, 2 team colours, 1x + 3x.
## Default: the atlas of game/art/army_art.gd: units x anims x 2 team colours on grass and on dirt (1x + 3x),
## close-up look sheets (3x, two sprites each), every wall / gate / tower piece, a small fort at 1x and 3x, and a
## GPU check (the team shader on screen vs the CPU composite). Prints "ARMY ART shots: N, errors: E".

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const TEAM_A := Color(0.30, 0.55, 0.95)
const TEAM_B := Color(0.90, 0.30, 0.25)

var _out := "shots/army"
var _shots := 0
var _errors := 0

func _initialize() -> void:
	var raw := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): _out = a.substr(6)
		elif a == "--raw": raw = true
	DirAccess.make_dir_recursive_absolute(_out)
	if raw:
		_raw()
		_done()
	else:
		_full()

func _done() -> void:
	print("ARMY ART shots: %d, errors: %d" % [_shots, _errors])
	quit(0 if _errors == 0 else 1)

func _err(msg: String) -> void:
	_errors += 1
	print("ARMY ART ERROR: " + msg)

func _save(im: Image, name: String) -> void:
	var p := _out.path_join(name + ".png")
	if im.save_png(p) != OK:
		_err("save failed: " + p)
		return
	_shots += 1
	print("ARMY ART shot: %s %dx%d %s" % [name, im.get_width(), im.get_height(), Px.digest(im)])

## Ground swatch: flat tone with a sparse deterministic speckle (grass or dirt).
static func _ground(w: int, h: int, dirt: bool) -> Image:
	var ramp: Array = P.DIRT if dirt else P.GRASS
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	im.fill(ramp[2])
	for y in h:
		for x in w:
			var r := Px.hash3(x, y, 77) % 97
			if r == 0:
				im.set_pixel(x, y, ramp[3])
			elif r == 1:
				im.set_pixel(x, y, ramp[1])
	return im

# --- Raw mode: army_units.gd only, KEY tones replaced on the CPU ------------------------------------

func _raw() -> void:
	var AU = load("res://game/art/recipes/army_units.gd")
	if AU == null or not (AU as GDScript).can_instantiate():
		_err("army_units.gd did not compile")
		return
	var t0 := Time.get_ticks_msec()
	var rows: Array = []
	for kind: String in AU.KINDS:
		var fr: Dictionary = AU.frames(kind)
		var n := 0
		for an: String in ["idle", "walk", "attack", "down"]:
			var arr: Array = fr.get(an, [])
			n += arr.size()
			for im: Image in arr:
				if im.get_size() != Vector2i(48, 48):
					_err("%s/%s frame size %s" % [kind, an, im.get_size()])
		if n != 10:
			_err("%s has %d frames, want 10" % [kind, n])
		rows.append(fr)
	print("ARMY ART raw bake ms: %d" % (Time.get_ticks_msec() - t0))
	for dirt in [false, true]:
		var sheet := _ground(2 * (10 * 50) + 20, AU.KINDS.size() * 52 + 4, dirt)
		for r in rows.size():
			var fr: Dictionary = rows[r]
			var i := 0
			for an: String in ["idle", "walk", "attack", "down"]:
				for im: Image in fr[an]:
					sheet.blend_rect(_key_tint(im, TEAM_A), Rect2i(0, 0, 48, 48), Vector2i(2 + i * 50, 2 + r * 52))
					sheet.blend_rect(_key_tint(Px.flipped(im), TEAM_B), Rect2i(0, 0, 48, 48),
						Vector2i(522 + i * 50, 2 + r * 52))
					i += 1
		var g := "dirt" if dirt else "grass"
		_save(sheet, "raw_units_%s_1x" % g)
		_save(Px.scaled(sheet, 3), "raw_units_%s_3x" % g)

## KEY ramp (r 255, g 0, b 200/210/220/230) -> the team colour, shaded like the atlas split does.
static func _key_tint(src: Image, tint: Color) -> Image:
	var im := src.duplicate() as Image
	var mul := [0.45, 0.72, 1.0, 1.0]
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a < 0.5 or c.r8 != 255 or c.g8 != 0:
				continue
			var t := (c.b8 - 200) / 10
			if t < 0 or t > 3 or (c.b8 - 200) % 10 != 0:
				continue
			var k: Color = tint * float(mul[t])
			if t == 3:
				k = tint.lerp(Color.WHITE, 0.38)
			k.a = 1.0
			im.set_pixel(x, y, k)
	return im

# --- Full mode (filled in once the atlas exists) ------------------------------------------------------

func _full() -> void:
	_err("full mode not built yet")
	_done()
