extends SceneTree
## Stage 3 art contact sheet (headless, Image ops only, ~2 s): every sprite and icon the stage 3
## recipes (game/art/recipes/industry.gd, industry_fx.gd) add, at 2x, next to 3 stage 2 buildings
## for a style check. Rows (top to bottom):
##   1 day:    house, bakery, mason (stage 2 refs) | the 8 stage 3 buildings (turbine with its rotor,
##             mine with its ore pile) on grass, shadows on
##   2 night:  the same 8 darkened like the night grade, with their .glow sprites on top
##   3 fx:     every frame of every new animation, plus the other new fx sprites
##   4 icons:  stage 2 refs (stone, cut stone, logs, house, bakery) | the new icons, at 4x
##   5 ground: ore deposit decals on rock / gravel / grass / dirt / mountain, fresh and used up
##   6 power:  two poles 6 tiles apart with a wire (industry_draw.wire_points) between POLE_TOP anchors
##   <console exe> --headless --path . -s tools/s3view_sheet.gd -- [--out=DIR]  (default user://)
## Writes s3view_contact.png into DIR and prints its path.

const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")
const Defs = preload("res://sim/defs.gd")
const IND := "res://game/art/recipes/industry.gd"
const FXR := "res://game/art/recipes/industry_fx.gd"
const DRAW := "res://game/art/industry_draw.gd"
const W := 2600
const K := 2
const GAP := 16
const BG := Color("#6fae4c")

var sheet: Image
var x := GAP
var y := GAP
var row_h := 0
var s                                    # full art set (refs + new)
var new_names := {}                      # names the stage 3 recipes add

func _initialize() -> void:
	var out := "user://"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	s = Art.build(Art.ART_SEED, false)
	var only = ArtSet.new()
	for path in [IND, FXR]:
		if ResourceLoader.exists(path):
			load(path).build(only, Art.ART_SEED)
	for n in only.images:
		new_names[n] = true
	sheet = Image.create_empty(W, 3000, false, Image.FORMAT_RGBA8)
	sheet.fill(Color("#2a2536"))
	var ind_c: Dictionary = load(IND).get_script_constant_map() if ResourceLoader.exists(IND) else {}
	# 1 day
	_band(Color("#6fae4c"))
	for kind in ["house", "bakery", "mason"]:
		_put(_building(kind, ind_c, false))
	_space(40)
	for kind in Defs.BUILD_ORDER_S3:
		_put(_building(kind, ind_c, false))
	_newline()
	# 2 night
	_band(Color("#2c3550"))
	for kind in Defs.BUILD_ORDER_S3:
		_put(_building(kind, ind_c, true))
	_newline()
	# 3 fx: every new anim (all frames), then single new fx sprites
	_band(Color("#4a8a46"))
	for an in only.anims:
		for f in only.anims[an].frames:
			_put(_scaled(s.images[f], K))
		_space(24)
	for n in only.images:
		if n.begins_with("fx/") and not n.contains("#"):
			_put(_scaled(s.images[n], 3))
	_newline()
	# 4 icons at 4x
	_band(Color("#d3b885"))
	for n in ["icon/stone", "icon/cut stone", "icon/logs", "icon/house", "icon/bakery"]:
		if s.has(n):
			_put(_scaled(s.images[n], 4))
	_space(40)
	for n in only.images:
		if n.begins_with("icon/"):
			_put(_scaled(s.images[n], 4))
	_newline()
	# 5 deposits on ground
	_band(Color("#2a2536"))
	for g in ["rock", "gravel", "grass", "dirt", "mountain"]:
		for spent in [false, true]:
			_put(_scaled(_ground_patch(g, spent), K))
	_newline()
	# 6 power wire between two poles
	_band(Color("#6fae4c"))
	_put(_scaled(_wire_scene(ind_c), K))
	_newline()
	var used := sheet.get_region(Rect2i(0, 0, W, mini(y + GAP, sheet.get_height())))
	DirAccess.make_dir_recursive_absolute(out if not out.begins_with("user://") else ProjectSettings.globalize_path(out))
	var path := out.path_join("s3view_contact.png")
	used.save_png(path)
	print("S3VIEW SHEET ", path, " ", used.get_size(), " new sprites: ", new_names.size(), " build ms: ", s.ms)
	quit(0)

# --- Pieces -----------------------------------------------------------------------------------------

## A building on a grass pad with its shadow (and the turbine rotor / mine ore pile where the recipe
## exports their offsets); night = darkened like the grade, then the .glow sprite on top.
func _building(kind: String, c: Dictionary, night: bool) -> Image:
	var name := "building/" + kind
	if not s.has(name):
		var miss := Px.img(40, 40)
		miss.fill(Color(1, 0, 1))
		return _scaled(miss, K)
	var im: Image = s.images[name]
	var o: Vector2i = s.origins[name]
	var pad := 24
	var can := Px.img(im.get_width() + pad * 2, im.get_height() + pad)
	can.fill(BG)
	var at := Vector2i(pad, 0)
	if s.has(name + ".shadow"):
		var sh: Image = s.images[name + ".shadow"]
		can.blend_rect(sh, Rect2i(Vector2i.ZERO, sh.get_size()), at + o - s.origins[name + ".shadow"])
	can.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), at)
	if kind == "wind_turbine" and c.has("TURBINE_HUB") and s.has("fx/turbine_rotor#0"):
		_blend_at(can, "fx/turbine_rotor#0", at + o + c.TURBINE_HUB)
	if kind == "mine" and c.has("MINE_PILE") and s.has("fx/ore_pile/iron"):
		_blend_at(can, "fx/ore_pile/iron", at + o + c.MINE_PILE)
	if night:
		var nt := P.TINT_NIGHT
		for yy in can.get_height():
			for xx in can.get_width():
				var p := can.get_pixel(xx, yy)
				can.set_pixel(xx, yy, Color(p.r * nt.r * 0.55, p.g * nt.g * 0.55, p.b * nt.b * 0.55, p.a))
		if s.has(name + ".glow"):
			var gl: Image = s.images[name + ".glow"]
			can.blend_rect(gl, Rect2i(Vector2i.ZERO, gl.get_size()), at + o - s.origins[name + ".glow"])
	return _scaled(can, K)

func _blend_at(can: Image, n: String, foot: Vector2i) -> void:
	var im: Image = s.images[n]
	can.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), foot - s.origins[n])

## 4x3 tiles of a ground swatch with deposit decals on 7 of them (iron left, coal right).
func _ground_patch(g: String, spent: bool) -> Image:
	var gi: Image = s.images.get("ground/" + g)
	var im := Px.img(32 * 4, 32 * 3)
	for ty in 3:
		for tx in 4:
			if gi != null:
				im.blit_rect(gi, Rect2i(0, 0, 32, 32), Vector2i(tx * 32, ty * 32))
	var spots := [[0, 0, "iron", 0], [1, 0, "iron", 1], [0, 1, "iron", 2], [1, 1, "iron", 3],
		[2, 1, "coal", 0], [3, 1, "coal", 1], [2, 2, "coal", 2], [3, 2, "coal", 3]]
	for sp in spots:
		var n := "deposit/%s/%d" % [sp[2], sp[3]]
		if not s.has(n):
			continue
		var d: Image = (s.images[n] as Image).duplicate()
		if spent:
			for yy in d.get_height():
				for xx in d.get_width():
					var p := d.get_pixel(xx, yy)
					var l := p.get_luminance()
					d.set_pixel(xx, yy, Color(lerpf(p.r, l, 0.6) * 0.75, lerpf(p.g, l, 0.6) * 0.75, lerpf(p.b, l, 0.6) * 0.8, p.a * 0.65))
		im.blend_rect(d, Rect2i(Vector2i.ZERO, d.get_size()), Vector2i(sp[0] * 32, sp[1] * 32))
	return im

## Two poles 6 tiles apart on grass, a wire between their POLE_TOP anchors rasterised from
## IndustryDraw.wire_points (INK casing + dark core, like draw_wire).
func _wire_scene(c: Dictionary) -> Image:
	var name := "building/power_pole"
	var im := Px.img(32 * 8, 32 * 3 + 8)
	im.fill(BG)
	if not s.has(name):
		return im
	var pole: Image = s.images[name]
	var o: Vector2i = s.origins[name]
	var feet := [Vector2i(32 + 16, im.get_height() - 6), Vector2i(32 * 7 - 16, im.get_height() - 22)]
	for f in feet:
		if s.has(name + ".shadow"):
			var sh: Image = s.images[name + ".shadow"]
			im.blend_rect(sh, Rect2i(Vector2i.ZERO, sh.get_size()), f - s.origins[name + ".shadow"])
		im.blend_rect(pole, Rect2i(Vector2i.ZERO, pole.get_size()), f - o)
	if ResourceLoader.exists(DRAW) and c.has("POLE_TOP"):
		var pts: PackedVector2Array = load(DRAW).wire_points(Vector2(feet[0] + c.POLE_TOP), Vector2(feet[1] + c.POLE_TOP))
		for i in pts.size() - 1:
			Px.line(im, roundi(pts[i].x), roundi(pts[i].y) - 1, roundi(pts[i + 1].x), roundi(pts[i + 1].y) - 1, P.INK)
			Px.line(im, roundi(pts[i].x), roundi(pts[i].y) + 1, roundi(pts[i + 1].x), roundi(pts[i + 1].y) + 1, P.INK)
		for i in pts.size() - 1:
			Px.line(im, roundi(pts[i].x), roundi(pts[i].y), roundi(pts[i + 1].x), roundi(pts[i + 1].y), P.METAL[1])
	return im

# --- Layout -----------------------------------------------------------------------------------------

func _scaled(im: Image, k: int) -> Image:
	return Px.scaled(im, k)

func _put(im: Image) -> void:
	if x + im.get_width() > W - GAP:
		_newline()
	sheet.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(x, y))
	x += im.get_width() + GAP
	row_h = maxi(row_h, im.get_height())

func _space(px: int) -> void:
	x += px

func _newline() -> void:
	if row_h == 0:
		return
	y += row_h + GAP
	x = GAP
	row_h = 0

## A thin coloured bar marking the start of a row group.
func _band(c: Color) -> void:
	sheet.fill_rect(Rect2i(0, y, 8, 8), c)
