extends SceneTree
## v0.2.1 jobs + housing art proof shots (lane v021-art-jobs): game/art/recipes/civic_jobs.gd (school,
## university, clinic) beside existing buildings for scale, and game/art/recipes/housing_marks.gd (for-sale /
## for-rent signs, tenant door crest) on houses.
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/art_jobs_shots.gd -- --out=artjobs
## Files: row_<grass|snow|desert>_1x / _2x (house, smithy, town hall, school, university, clinic; the new
## buildings fly the brass standard on their pole), zoom_<kind>_x3 (alone, bare pole and with a family pennant),
## marks_1x / marks_2x (houses with signs and crests), marks_door_house_x4 / marks_door_stone_x3 (close-ups),
## marks_x5 (signs and crests alone), icons_x6.
## Prints "ART JOBS shot: name WxH digest" per file, "ART JOBS bake ms: ...", "summary: ..." and
## "ART JOBS shots: N, errors: E".

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const SEED := 20261205   # game/art/art.gd ART_SEED
const BASE_Y := 182

var _out := "artjobs"
var _shots := 0
var _errors := 0
var CJ
var HM
var IA
var CitArt
var _set

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): _out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	CJ = load("res://game/art/recipes/civic_jobs.gd")
	HM = load("res://game/art/recipes/housing_marks.gd")
	IA = load("res://game/art/recipes/industry.gd")
	CitArt = load("res://game/art/citizens_art.gd")
	if CJ == null or not (CJ as GDScript).can_instantiate():
		_err("civic_jobs.gd failed to compile")
	elif HM == null or not (HM as GDScript).can_instantiate():
		_err("housing_marks.gd failed to compile")
	else:
		_bake()
		if _set != null:
			for g: String in ["grass", "snow", "desert"]:
				_row(g)
			_zooms()
			_marks()
			_icons()
	print("summary: art jobs shots=%d errors=%d" % [_shots, _errors])
	print("ART JOBS shots: %d, errors: %d" % [_shots, _errors])
	quit(0 if _errors == 0 else 1)

func _err(msg: String) -> void:
	_errors += 1
	print("ART JOBS ERROR: " + msg)

func _save(im: Image, name: String) -> void:
	var p := _out.path_join(name + ".png")
	if im.save_png(p) != OK:
		_err("save failed: " + p); return
	_shots += 1
	print("ART JOBS shot: %s %dx%d %s" % [name, im.get_width(), im.get_height(), Px.digest(im)])

func _bake() -> void:
	var ArtSet = load("res://game/art/art_set.gd")
	_set = ArtSet.new()
	var parts := []
	var t0 := Time.get_ticks_usec()
	CJ.build(_set, SEED)
	parts.append("civic_jobs %.1f" % ((Time.get_ticks_usec() - t0) / 1000.0))
	for k: String in CJ.KINDS:
		var t1 := Time.get_ticks_usec()
		CJ.draw(k, SEED)
		parts.append("%s %.1f" % [k, (Time.get_ticks_usec() - t1) / 1000.0])
	var t2 := Time.get_ticks_usec()
	for i in 20:
		HM.sale_sign(CitArt.ramp(i + 1), i + 1)
		HM.rent_sign(CitArt.ramp(i + 1), i + 1)
		HM.door_crest(CitArt.ramp(i + 1))
	parts.append("marks x20 %.1f" % ((Time.get_ticks_usec() - t2) / 1000.0))
	print("ART JOBS bake ms: %s" % ", ".join(parts))
	# neighbours for scale
	load("res://game/art/recipes/buildings.gd").build(_set, SEED)
	load("res://game/art/recipes/civic.gd").build(_set, SEED)
	IA.build_workshops(_set, SEED)
	for n: String in ["building/house", "building/stone_house", "building/town_hall", "building/smithy",
			"building/school", "building/university", "building/clinic"]:
		if not _set.images.has(n):
			_err(n + " missing")

func _ground(kind: String, w: int, h: int) -> Image:
	var base: Color = P.GRASS[2]
	var hi: Color = P.GRASS[3]
	var lo: Color = P.GRASS[1]
	if kind == "snow":
		base = P.ICE[3]; hi = P.WHITE; lo = P.ICE[2]
	elif kind == "desert":
		base = P.SAND[2]; hi = P.SAND[3]; lo = P.SAND[1]
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	im.fill(base)
	for y in h:
		for x in w:
			var v := Px.hash3(x, y, 77) % 97
			if v == 0:
				im.set_pixel(x, y, hi)
			elif v == 1:
				im.set_pixel(x, y, lo)
	return im

func _blend(dst: Image, src: Image, pos: Vector2i) -> void:
	dst.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), pos)

## Draws building/<kind> (shadow, sprite) with its origin at `at`; then the flag on its pole (null = bare).
func _place(dst: Image, kind: String, at: Vector2i, flag: Image) -> void:
	var name := "building/" + kind
	if not _set.images.has(name):
		return
	if _set.images.has(name + ".shadow"):
		_blend(dst, _set.images[name + ".shadow"], at - _set.origins[name + ".shadow"])
	_blend(dst, _set.images[name], at - _set.origins[name])
	if flag == null:
		return
	if CJ.FLAG_POLE.has(kind):
		_blend(dst, flag, at + CJ.FLAG_POLE[kind] - CJ.FLAG_HOIST)
	elif IA.FLAG_POLE.has(kind):
		_blend(dst, flag, at + IA.FLAG_POLE[kind] - IA.FLAG_HOIST)

func _width(kind: String) -> int:
	return (_set.images["building/" + kind] as Image).get_width()

func _row(ground: String) -> void:
	var kinds := ["house", "smithy", "town_hall", "school", "university", "clinic"]
	var w := 10
	for k: String in kinds:
		w += _width(k) + 6
	var im := _ground(ground, w, BASE_Y + 12)
	var std: Image = IA.standard()
	var x := 10
	for k: String in kinds:
		var name := "building/" + k
		var o: Vector2i = _set.origins[name]
		var flag: Image = std if k in ["smithy", "school", "university", "clinic"] else null
		_place(im, k, Vector2i(x + o.x, BASE_Y), flag)
		x += _width(k) + 6
	_save(im, "row_%s_1x" % ground)
	_save(Px.scaled(im, 2), "row_%s_2x" % ground)

func _zooms() -> void:
	var pennant: Image = IA.family_banner(3, 7)
	for k: String in CJ.KINDS:
		var name := "building/" + k
		var sz: Vector2i = (_set.images[name] as Image).get_size()
		var o: Vector2i = _set.origins[name]
		var im := _ground("grass", sz.x * 2 + 40, sz.y + 14)
		_place(im, k, Vector2i(10 + o.x, o.y + 6), null)
		_place(im, k, Vector2i(30 + sz.x + o.x, o.y + 6), pennant)
		_save(Px.scaled(im, 3), "zoom_%s_x3" % k)

func _marks() -> void:
	# [house kind, sign ("sale" | "rent" | ""), owner crest (0 = public), number, tenant crest (0 = none)]
	var lots := [
		["house", "sale", 2, 7, 0],
		["house", "rent", 5, 12, 0],
		["house", "", 4, 3, 8],
		["house", "rent", 0, 0, 0],
		["stone_house", "sale", 9, 21, 0],
		["stone_house", "rent", 6, 4, 11],
	]
	var w := 10
	for l: Array in lots:
		w += _width(l[0]) + 30
	var im := _ground("grass", w, 160)
	var x := 10
	for l: Array in lots:
		var kind: String = l[0]
		var o: Vector2i = _set.origins["building/" + kind]
		var at := Vector2i(x + o.x, 150)
		_place(im, kind, at, null)
		if int(l[4]) > 0:
			_blend(im, HM.door_crest(CitArt.ramp(l[4])), at + HM.CREST_AT[kind] - HM.CREST_ORIGIN)
		var ramp: Array = HM.PUBLIC_RAMP if int(l[2]) == 0 else CitArt.ramp(l[2])
		if l[1] == "sale":
			_blend(im, HM.sale_sign(ramp, l[3]), at + HM.SIGN_AT[kind] - HM.SALE_ORIGIN)
		elif l[1] == "rent":
			_blend(im, HM.rent_sign(ramp, l[3]), at + HM.SIGN_AT[kind] - HM.RENT_ORIGIN)
		x += _width(kind) + 30
	_save(im, "marks_1x")
	_save(Px.scaled(im, 2), "marks_2x")
	# close-ups: the tenant crest over a timber house door, and a stone house with crest + rent sign
	var hx := 10 + 2 * (_width("house") + 30)
	_save(Px.scaled(im.get_region(Rect2i(hx - 4, 50, 104, 106)), 4), "marks_door_house_x4")
	var sx0 := 10 + 4 * (_width("house") + 30) + _width("stone_house") + 30
	_save(Px.scaled(im.get_region(Rect2i(sx0 - 4, 8, mini(134, im.get_width() - sx0 + 4), 148)), 3), "marks_door_stone_x3")
	# the marks alone, big
	var solo := _ground("grass", 4 * (HM.SALE_SIZE.x + 3) + 2 + 3 * (HM.RENT_SIZE.x + 3) + 1 + 3 * (HM.CREST_SIZE.x + 2) + 8, 34)
	var sx := 4
	for n: int in [1, 5, 9]:
		_blend(solo, HM.sale_sign(CitArt.ramp(n), n * 3), Vector2i(sx, 4))
		sx += HM.SALE_SIZE.x + 3
	_blend(solo, HM.sale_sign(HM.PUBLIC_RAMP, 0), Vector2i(sx, 4))
	sx += HM.SALE_SIZE.x + 5
	for n: int in [2, 7]:
		_blend(solo, HM.rent_sign(CitArt.ramp(n), n * 5), Vector2i(sx, 2))
		sx += HM.RENT_SIZE.x + 3
	_blend(solo, HM.rent_sign(HM.PUBLIC_RAMP, 0), Vector2i(sx, 2))
	sx += HM.RENT_SIZE.x + 4
	for n: int in [1, 4, 8]:
		_blend(solo, HM.door_crest(CitArt.ramp(n)), Vector2i(sx, 10))
		sx += HM.CREST_SIZE.x + 2
	_save(Px.scaled(solo, 5), "marks_x5")

func _icons() -> void:
	var names := ["icon/school", "icon/university", "icon/clinic", "icon/town_hall"]
	var im := _ground("grass", names.size() * 20 + 4, 22)
	for i in names.size():
		if _set.images.has(names[i]):
			_blend(im, _set.images[names[i]], Vector2i(4 + i * 20, 3))
		else:
			_err(names[i] + " missing")
	_save(Px.scaled(im, 6), "icons_x6")
