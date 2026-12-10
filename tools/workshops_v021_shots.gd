extends SceneTree
## v0.2.1 workshop proof shots (lane v021-art-L15 workshops): game/art/recipes/industry.gd build_workshops + flags.
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/workshops_v021_shots.gd -- \
##       --out=shots/workshops [--base=res://game/art/recipes/_industry_base.gd]
## Files: row_1x (every workshop on grass at 1x with its flag + a rifleman for scale), zoom_<kind> (x4), pubpriv_1x /
## pubpriv_x3 (public standard vs private family pennants, crests 1/3/5 numbers 1/3/12) + their greyscale copies,
## flags_x6 (the flags alone, citizens_art banners beside them).
## With --base: builds the base copy's stage 3 build() and this build() and compares every sprite digest.
## Prints "WORKSHOPS shot: name WxH digest" per file, "WORKSHOPS bake ms: ..." and "WORKSHOPS shots: N, errors: E".

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const SEED := 20261205   # game/art/art.gd ART_SEED
const PRIV := [[1, 1], [3, 3], [5, 12]]

var _out := "shots/workshops"
var _base := ""
var _shots := 0
var _errors := 0
var IA
var B
var ArtSet
var _set

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): _out = a.substr(6)
		if a.begins_with("--base="): _base = a.substr(7)
	DirAccess.make_dir_recursive_absolute(_out)
	IA = load("res://game/art/recipes/industry.gd")
	B = load("res://game/art/recipes/buildings.gd")
	ArtSet = load("res://game/art/art_set.gd")
	if IA == null or not (IA as GDScript).can_instantiate():
		_err("industry.gd failed to compile")
	else:
		_bake()
		if _set != null:
			_row()
			_zooms()
			_pubpriv()
			_flags()
			_overlap()
		if _base != "":
			_stage3_identity()
	print("WORKSHOPS shots: %d, errors: %d" % [_shots, _errors])
	quit(0 if _errors == 0 else 1)

func _err(msg: String) -> void:
	_errors += 1
	print("WORKSHOPS ERROR: " + msg)

func _save(im: Image, name: String) -> void:
	var p := _out.path_join(name + ".png")
	if im.save_png(p) != OK:
		_err("save failed: " + p); return
	_shots += 1
	print("WORKSHOPS shot: %s %dx%d %s" % [name, im.get_width(), im.get_height(), Px.digest(im)])

func _bake() -> void:
	var t0 := Time.get_ticks_msec()
	_set = ArtSet.new()
	IA.build_workshops(_set, SEED)
	var total := Time.get_ticks_msec() - t0
	var parts := []
	for kind: String in IA.WORKSHOP_SPEC:
		var sp: Array = IA.WORKSHOP_SPEC[kind]
		var t1 := Time.get_ticks_usec()
		var s = ArtSet.new()
		var res: Array = IA._workshop(kind, SEED)
		B._add(s, "x", res[0], sp[0], sp[1], sp[2], 14 + 12 * sp[1])
		if res.size() > 1:
			s.add("x.glow", IA._glow(res[0], res[1]), B._origin(sp[0], sp[1], sp[2]))
		parts.append("%s %.1f" % [kind, (Time.get_ticks_usec() - t1) / 1000.0])
	# citizens_art is loaded lazily by family_banner (preload cycle); time its first load apart from the drawing.
	var tl := Time.get_ticks_usec()
	IA._cit_art()
	parts.append("citizens_art first load %.1f" % ((Time.get_ticks_usec() - tl) / 1000.0))
	var t2 := Time.get_ticks_usec()
	IA.standard()
	for c in PRIV:
		IA.family_banner(c[0], c[1])
	parts.append("flags %.1f" % ((Time.get_ticks_usec() - t2) / 1000.0))
	print("WORKSHOPS bake ms: %d (build_workshops, all 9) | %s" % [total, ", ".join(parts)])
	for kind: String in IA.WORKSHOP_SPEC:
		if not _set.images.has("building/" + kind):
			_err("building/%s missing" % kind)

func _grass(w: int, h: int) -> Image:
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	im.fill(P.GRASS[2])
	for y in h:
		for x in w:
			var v := Px.hash3(x, y, 77) % 97
			if v == 0:
				im.set_pixel(x, y, P.GRASS[3])
			elif v == 1:
				im.set_pixel(x, y, P.GRASS[1])
	return im

func _blend(dst: Image, src: Image, pos: Vector2i) -> void:
	dst.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), pos)

## Draws building/<kind> (shadow, sprite, glow) with its origin at `at`, then the flag (null = bare pole).
func _place(dst: Image, kind: String, at: Vector2i, flag: Image) -> void:
	var name := "building/" + kind
	var o: Vector2i = _set.origins[name]
	if _set.images.has(name + ".shadow"):
		_blend(dst, _set.images[name + ".shadow"], at - _set.origins[name + ".shadow"])
	_blend(dst, _set.images[name], at - o)
	if flag != null:
		_blend(dst, flag, at + IA.FLAG_POLE[kind] - IA.FLAG_HOIST)

func _soldier() -> Array:
	var AU = load("res://game/art/recipes/army_units.gd")
	if AU == null:
		_err("army_units.gd failed to load"); return []
	var fr: Dictionary = AU.frames("rifleman")
	if not fr.has("idle"):
		_err("rifleman has no idle frames"); return []
	return [_team_tint(fr["idle"][0], Color(0.30, 0.55, 0.95)), Vector2i(24, 42)]

## Team-tint the KEY ramp (r255 g0 b200..230) the way the game does, so the scale soldier is not raw magenta.
func _team_tint(im: Image, tint: Color) -> Image:
	var out := im.duplicate() as Image
	var ramp := [tint * 0.45, tint * 0.72, tint, tint.lerp(P.WHITE, 0.38)]
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a < 0.5 or c.r8 != 255 or c.g8 != 0:
				continue
			var k := [200, 210, 220, 230].find(c.b8)
			if k >= 0:
				var t: Color = ramp[k]
				t.a = c.a
				out.set_pixel(x, y, t)
	return out

func _row() -> void:
	var kinds: Array = IA.WORKSHOP_SPEC.keys()
	var w := 12
	for k: String in kinds:
		w += _set.images["building/" + k].get_width() + 26
	var h := 210
	var im := _grass(w, h)
	var sol := _soldier()
	var x := 12
	var i := 0
	for k: String in kinds:
		var bw: int = _set.images["building/" + k].get_width()
		var o: Vector2i = _set.origins["building/" + k]
		var at := Vector2i(x + o.x, h - 12)
		var flag: Image = IA.standard() if (i % 2 == 0 or k == "vehicle_depot") else IA.family_banner(3, 12)
		_place(im, k, at, flag)
		if not sol.is_empty():
			_blend(im, sol[0], Vector2i(x + bw + 4, h - 10) - sol[1])
		x += bw + 26
		i += 1
	_save(im, "row_1x")

func _zooms() -> void:
	var sol := _soldier()
	for k: String in IA.WORKSHOP_SPEC:
		var bim: Image = _set.images["building/" + k]
		var o: Vector2i = _set.origins["building/" + k]
		var im := _grass(bim.get_width() + 40, bim.get_height() + 24)
		var at := Vector2i(6 + o.x, im.get_height() - 6)
		_place(im, k, at, IA.standard())
		if not sol.is_empty():
			_blend(im, sol[0], Vector2i(bim.get_width() + 20, im.get_height() - 4) - sol[1])
		_save(Px.scaled(im, 4), "zoom_" + k)

func _pubpriv() -> void:
	var kinds: Array = IA.WORKSHOP_SPEC.keys()
	var cw := 0
	for k: String in kinds:
		cw = maxi(cw, _set.images["building/" + k].get_width())
	cw += 8
	# two panels of rows: each row = one kind, columns public | (1,1) | (3,3) | (5,12)
	var rows := []
	for k: String in kinds:
		rows.append(k)
	var tops := []
	var hh := 6
	for k: String in rows:
		tops.append(hh)
		hh += _set.images["building/" + k].get_height() + 8
	var im := _grass(6 + cw * 4, hh)
	for r in rows.size():
		var k: String = rows[r]
		var bim: Image = _set.images["building/" + k]
		var o: Vector2i = _set.origins["building/" + k]
		for c in 4:
			if c > 0 and k == "vehicle_depot":
				break
			var flag: Image = IA.standard() if c == 0 else IA.family_banner(PRIV[c - 1][0], PRIV[c - 1][1])
			_place(im, k, Vector2i(6 + c * cw + o.x, tops[r] + bim.get_height() - 1), flag)
	_save(im, "pubpriv_1x")
	_save(_grey(im), "pubpriv_1x_grey")
	# the three smallest kinds at x3 for a closer read of the flags over the roofline
	var kinds3: Array[String] = ["smithy", "powder_mill", "arsenal"]
	var tot := 6
	for k: String in kinds3:
		tot += (_set.images["building/" + k] as Image).get_height() + 10
	var sm := _grass(6 + 4 * 112, tot)
	var y0 := 6
	for k: String in kinds3:
		var bim: Image = _set.images["building/" + k]
		var o: Vector2i = _set.origins["building/" + k]
		for c in 4:
			var flag: Image = IA.standard() if c == 0 else IA.family_banner(PRIV[c - 1][0], PRIV[c - 1][1])
			var cell := _grass(bim.get_width() + 6, bim.get_height() + 4)
			_place(cell, k, Vector2i(3 + o.x, cell.get_height() - 2), flag)
			_blend(sm, cell, Vector2i(6 + c * 112, y0))
		y0 += bim.get_height() + 10
	var z := Px.scaled(sm, 3)
	_save(z, "pubpriv_x3")
	_save(_grey(z), "pubpriv_x3_grey")

func _grey(src: Image) -> Image:
	var im := src.duplicate() as Image
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			var l := 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
			im.set_pixel(x, y, Color(l, l, l, c.a))
	return im

func _flags() -> void:
	var CA = load("res://game/art/citizens_art.gd")
	var cols := 1 + 8
	var im := Image.create(4 + cols * 18, 4 + 4 * 26, false, Image.FORMAT_RGBA8)
	im.fill(P.GRASS[2])
	# row 0: standard on a bare pole; rows 1-3: family_banner(crest, n) for n = 1, 3, 12; last cell of each
	# family row: citizens_art.banner(n) for reference.
	for row in 4:
		for c in cols:
			var px := 4 + c * 18
			var py := 4 + row * 26
			var top := Vector2i(px + 2, py + 3)       # pole top (right wood column)
			if row > 0 and c == 8:
				_blend(im, CA.banner([1, 3, 12][row - 1]).get_image(), Vector2i(px, py))
				continue
			if row == 0 and c > 0:
				continue
			Px.rect(im, top.x - 1, top.y, 1, 19, P.WOOD[3])
			Px.rect(im, top.x, top.y, 1, 19, P.WOOD[1])
			Px.rect(im, top.x - 1, top.y - 2, 2, 2, P.BRASS[3])
			Px.put(im, top.x, top.y - 1, P.BRASS[1])
			var flag: Image = IA.standard() if row == 0 else IA.family_banner(c + 1, [1, 3, 12][row - 1])
			_blend(im, flag, top - IA.FLAG_HOIST)
	var z := Px.scaled(im, 6)
	_save(z, "flags_x6")
	_save(_grey(z), "flags_x6_grey")

## Building pixels under each kind's flag rectangle (column 0 excluded): how far the flag overlaps the roof.
func _overlap() -> void:
	var parts := []
	for k: String in IA.WORKSHOP_SPEC:
		var bim: Image = _set.images["building/" + k]
		var p: Vector2i = _set.origins["building/" + k] + IA.FLAG_POLE[k] - IA.FLAG_HOIST
		var std: Image = IA.standard()
		var n := 0
		for y in std.get_height():
			for x in range(1, std.get_width()):
				var q := p + Vector2i(x, y)
				if q.x < 0 or q.y < 0 or q.x >= bim.get_width() or q.y >= bim.get_height():
					continue
				if std.get_pixel(x, y).a > 0.5 and bim.get_pixelv(q).a > 0.5:
					n += 1
		parts.append("%s %d" % [k, n])
	print("WORKSHOPS flag-over-building px (standard): " + ", ".join(parts))

func _stage3_identity() -> void:
	var OLD = load(_base)
	if OLD == null or not (OLD as GDScript).can_instantiate():
		_err("base copy %s failed to load" % _base); return
	var a = ArtSet.new()
	OLD.build(a, SEED)
	var b = ArtSet.new()
	IA.build(b, SEED)
	var same := 0
	var keys: Array = a.images.keys()
	for k in keys:
		if not b.images.has(k):
			_err("stage 3 %s missing after the change" % k); continue
		if Px.digest(a.images[k]) != Px.digest(b.images[k]) or a.origins.get(k) != b.origins.get(k):
			_err("stage 3 %s changed" % k); continue
		same += 1
	for k in b.images.keys():
		if not a.images.has(k):
			_err("build() now registers a new name %s" % k)
	print("WORKSHOPS stage3 identical: %d/%d sprites (base %s)" % [same, keys.size(), _base])
