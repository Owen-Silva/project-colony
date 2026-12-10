extends SceneTree
## Army vehicles proof shots (v0.2.1 art lane L14): every kind x every frame at 1x on grass (one sheet per
## team tint), nearest-neighbour x4 zooms, a motion strip (tread scroll, recoil), a scale shot beside an
## army_units rifleman, and the arms cart with stand-in family pennants and the public brass standard.
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_vehicles_shots.gd -- --out=shots/vehicles
## Prints "ARMY VEHICLES shot: name WxH digest" per file, the bake time, the smallest idle-0 silhouette
## difference between two kinds, and "ARMY VEHICLES shots: N, errors: E".

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const CV = preload("res://game/art/caravan_art.gd")
const TINTS := [Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25)]
const TINT_NAMES := ["blue", "red"]
const KEY_B := [200, 210, 220, 230]
const PAD := 2

var _out := "shots/vehicles"
var _shots := 0
var _errors := 0
var V
var AU
var CZ
var _all := {}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): _out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	V = load("res://game/art/recipes/army_vehicles.gd")
	AU = load("res://game/art/recipes/army_units.gd")
	CZ = load("res://game/art/citizens_art.gd")
	if V == null or not (V as GDScript).can_instantiate():
		_err("army_vehicles.gd failed to compile")
	else:
		var t0 := Time.get_ticks_usec()
		for k: String in V.KINDS:
			_all[k] = V.frames(k)
		var cold := (Time.get_ticks_usec() - t0) / 1000.0
		t0 = Time.get_ticks_usec()
		for k: String in V.KINDS:
			V.frames(k)
		var warm := (Time.get_ticks_usec() - t0) / 1000.0
		print("ARMY VEHICLES bake ms (all %d kinds, %d frames each): cold %.1f, warm %.1f" % [V.KINDS.size(), 10, cold, warm])
		_validate()
		_silhouettes()
		for ti in TINTS.size():
			_sheet(ti)
			_zoom(ti, 0)
			_zoom(ti, 1)
		_motion()
		_scale()
		_cart()
	print("ARMY VEHICLES shots: %d, errors: %d" % [_shots, _errors])
	quit(0 if _errors == 0 else 1)

func _err(msg: String) -> void:
	_errors += 1
	print("ARMY VEHICLES ERROR: " + msg)

func _save(im: Image, name: String) -> void:
	var p := _out.path_join(name + ".png")
	if im.save_png(p) != OK:
		_err("save failed: " + p); return
	_shots += 1
	print("ARMY VEHICLES shot: %s %dx%d %s" % [name, im.get_width(), im.get_height(), Px.digest(im)])

## Sizes, frame counts, KEY bytes on-ramp and opaque, nothing below FLOOR_Y.
func _validate() -> void:
	for k: String in V.KINDS:
		var fr: Dictionary = _all[k]
		for a: String in V.ANIMS:
			if not fr.has(a) or fr[a].size() != int(V.COUNTS[a]):
				_err("%s %s: wrong frame count" % [k, a]); continue
			for i in fr[a].size():
				var im: Image = fr[a][i]
				if im.get_size() != Vector2i(V.W, V.H):
					_err("%s %s %d: size %s" % [k, a, i, im.get_size()]); continue
				var d := im.get_data()
				var bad := 0
				var low := 0
				for j in range(0, d.size(), 4):
					if d[j] == 255 and d[j + 1] == 0 and (d[j + 3] != 255 or not d[j + 2] in KEY_B):
						bad += 1
					if j / 4 >= V.FLOOR_Y * V.W and d[j + 3] > 0:
						low += 1
				if bad > 0:
					_err("%s %s %d: %d off-ramp KEY pixels" % [k, a, i, bad])
				if low > 0:
					_err("%s %s %d: %d pixels below FLOOR_Y" % [k, a, i, low])

func _mask(im: Image) -> PackedByteArray:
	var d := im.get_data()
	var m := PackedByteArray()
	m.resize(d.size() / 4)
	for j in m.size():
		m[j] = 1 if d[j * 4 + 3] > 127 else 0
	return m

func _silhouettes() -> void:
	var masks := {}
	for k: String in V.KINDS:
		masks[k] = _mask(_all[k]["idle"][0])
	var best := 1 << 30
	var pair := ""
	for i in V.KINDS.size():
		for j in range(i + 1, V.KINDS.size()):
			var a: PackedByteArray = masks[V.KINDS[i]]
			var b: PackedByteArray = masks[V.KINDS[j]]
			var n := 0
			for q in a.size():
				if a[q] != b[q]:
					n += 1
			if n < best:
				best = n
				pair = "%s/%s" % [V.KINDS[i], V.KINDS[j]]
	print("ARMY VEHICLES min idle0 silhouette diff: %d px (%s)" % [best, pair])

func _tinted(im: Image, ti: int) -> Image:
	var t: Color = TINTS[ti]
	var ramp := [t * 0.45, t * 0.72, t, t.lerp(P.WHITE, 0.38)]
	var o := im.duplicate() as Image
	var d := o.get_data()
	for j in range(0, d.size(), 4):
		if d[j] == 255 and d[j + 1] == 0 and d[j + 3] > 0:
			var k := KEY_B.find(d[j + 2])
			if k >= 0:
				var c: Color = ramp[k]
				d[j] = c.r8; d[j + 1] = c.g8; d[j + 2] = c.b8
	o.set_data(o.get_width(), o.get_height(), false, Image.FORMAT_RGBA8, d)
	return o

func _grass(w: int, h: int) -> Image:
	var g := Image.create(w, h, false, Image.FORMAT_RGBA8)
	g.fill(P.GRASS[2])
	for y in h:
		for x in w:
			var r := Px.hash3(x, y, 9) % 23
			if r == 0: g.set_pixel(x, y, P.GRASS[3])
			elif r == 1: g.set_pixel(x, y, P.GRASS[1])
	return g

func _frames_of(k: String) -> Array:
	var out: Array = []
	for a: String in V.ANIMS:
		out.append_array(_all[k][a])
	return out

## All kinds (rows) x all frames (idle 2, walk 4, attack 3, down 1) at 1x on grass.
func _sheet(ti: int) -> void:
	var cw: int = V.W + PAD
	var ch: int = V.H + PAD
	var g := _grass(10 * cw + PAD, V.KINDS.size() * ch + PAD)
	for r in V.KINDS.size():
		var fr := _frames_of(V.KINDS[r])
		for c in fr.size():
			var im := _tinted(fr[c], ti)
			g.blend_rect(im, Rect2i(0, 0, V.W, V.H), Vector2i(PAD + c * cw, PAD + r * ch))
	_save(g, "sheet_1x_" + TINT_NAMES[ti])

## x4 nearest zoom of idle 0, walk 1, attack 0, down for five kinds (half 0 = kinds 0-4, half 1 = 5-9).
func _zoom(ti: int, half: int) -> void:
	var cw: int = V.W + PAD
	var ch: int = V.H + PAD
	var g := _grass(4 * cw + PAD, 5 * ch + PAD)
	for r in 5:
		var k: String = V.KINDS[half * 5 + r]
		var pick := [_all[k]["idle"][0], _all[k]["walk"][1], _all[k]["attack"][0], _all[k]["down"][0]]
		for c in 4:
			g.blend_rect(_tinted(pick[c], ti), Rect2i(0, 0, V.W, V.H), Vector2i(PAD + c * cw, PAD + r * ch))
	_save(Px.scaled(g, 4), "zoom_x4_%s_%d" % [TINT_NAMES[ti], half])

## Motion strip at x4: tread scroll (tank walks), recoil (cannon / sp gun attacks), wheel turn.
func _motion() -> void:
	var rows := [["light_tank", "walk"], ["heavy_tank", "walk"], ["armored_car", "walk"], ["cannon", "attack"],
		["sp_artillery", "attack"], ["mortar", "attack"]]
	var cw: int = V.W + PAD
	var ch: int = V.H + PAD
	var g := _grass(4 * cw + PAD, rows.size() * ch + PAD)
	for r in rows.size():
		var fr: Array = _all[rows[r][0]][rows[r][1]]
		for c in fr.size():
			g.blend_rect(_tinted(fr[c], 0), Rect2i(0, 0, V.W, V.H), Vector2i(PAD + c * cw, PAD + r * ch))
	_save(Px.scaled(g, 4), "motion_x4")

## Scale: an army_units rifleman (48x48, feet row 41) standing on the same ground line as the vehicles.
func _scale() -> void:
	var g := _grass(4 * 124 + 8, 84)
	var ground := 75
	var dx := 4
	var rif: Image = AU.frames("rifleman")["idle"][0]
	for k: String in ["light_tank", "cannon", "heavy_tank", "apc"]:
		g.blend_rect(_tinted(_all[k]["idle"][0], 0), Rect2i(0, 0, V.W, V.H), Vector2i(dx, ground - V.GROUND))
		g.blend_rect(_tinted(rif, 1), Rect2i(0, 0, 48, 48), Vector2i(dx + 80, ground - 41))
		dx += 124
	_save(g, "scale_1x")
	_save(Px.scaled(g, 3), "scale_x3")

## Arms cart with the pennant slot filled by stand-ins: two family crests (citizens_art.banner) and the
## public brass government standard, each placed with its pole top on PENNANT_ANCHOR.
func _cart() -> void:
	var g := _grass(3 * (V.W + 8) + 8, V.H + 8)
	var cart: Image = _all["arms_cart"]["walk"][1]
	var a: Vector2i = V.PENNANT_ANCHOR
	for i in 3:
		var im := cart.duplicate() as Image
		var flag: Image
		var at: Vector2i
		if i < 2:
			flag = (CZ.banner(1 if i == 0 else 4) as ImageTexture).get_image()
			flag.convert(Image.FORMAT_RGBA8)
			at = a - Vector2i(1, 1)
		else:
			flag = _standard()
			at = a - Vector2i(1, 2)
		im.blend_rect(flag, Rect2i(Vector2i.ZERO, flag.get_size()), at)
		g.blend_rect(im, Rect2i(0, 0, V.W, V.H), Vector2i(8 + i * (V.W + 8), 4))
	_save(g, "cart_pennants_1x")
	_save(Px.scaled(g, 4), "cart_pennants_x4")

## Public variant: square brass standard on a crossbar, finial on top (pole top pixel at (1, 2)).
func _standard() -> Image:
	var im := Px.img(14, 16)
	Px.rect(im, 1, 0, 2, 2, P.BRASS[4])
	Px.rect(im, 1, 2, 2, 14, P.WOOD[2])
	Px.rect(im, 1, 3, 12, 1, P.BRASS[1])
	Px.rect(im, 3, 4, 9, 9, P.BRASS[2])
	Px.rect(im, 3, 4, 9, 1, P.BRASS[3])
	Px.rect(im, 3, 4, 1, 9, P.BRASS[3])
	Px.rect(im, 3, 12, 9, 1, P.BRASS[1])
	Px.rect(im, 11, 5, 1, 8, P.BRASS[1])
	Px.rect(im, 6, 7, 3, 3, P.BRASS[4])
	Px.put(im, 7, 8, P.BRASS[1])
	CV._outline(im)
	return im
