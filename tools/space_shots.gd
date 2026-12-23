extends SceneTree
## Contact sheets of the space-stage art (game/art/space_art.gd) through the real GPU path and the real night grade.
## Needs a display (cloud: tools/cloud_space_shots.sh):
##   <godot> --path . --rendering-driver opengl3 -s tools/space_shots.gd -- --out=DIR [--only=set,pad,close,people,town,frames]
## set_<day|night>_<zoom>.png   every piece on the four grounds (home grass, cold, red dry, barren grey)
## pad_<day|night>.png          the pad while it is built, empty, loaded, fuelling, starting, lifting off
## close_*.png / people_*.png   the pieces at 3x, the walks at 4x
## town_*.png / beside_*.png    beside the approved level 3 to 7 buildings of the home town
## frames.png                   the raw frames of everything that moves
## Prints the drawing cost per piece and "SHOTS wrote N (k fails)".

const Space = preload("res://game/art/space_art.gd")
const Art = preload("res://game/art/art.gd")
const LevelArt = preload("res://game/art/levels_art.gd")
const Grade = preload("res://game/art/grade.gd")
const KeyMask = preload("res://game/key_mask.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const TPX := 32
const GROUNDS := ["grass", "cold", "red", "grey"]
const WALK_DIRS := ["e", "w", "s", "n"]

var out_dir := "user://space_shots"
var only: PackedStringArray = []
var wrote := 0
var fails := 0
var grounds := {}
var mips := false

class Floor extends Node2D:
	var tex: Texture2D
	var size := Vector2(100, 100)
	func _draw() -> void:
		draw_texture_rect(tex, Rect2(Vector2.ZERO, size), true)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_dir = a.substr(6)
		elif a.begins_with("--only="):
			only = a.substr(7).split(",")
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run()

func _want(k: String) -> bool:
	return only.is_empty() or only.has(k)

func _run() -> void:
	await process_frame
	_costs()
	for g: String in GROUNDS:
		grounds[g] = ImageTexture.create_from_image(_ground(g))
	if _want("set"):
		for night in [false, true]:
			for z in [1.0, 0.5, 2.0]:
				var strips: Array = []
				for g: String in GROUNDS:
					strips.append(await _shot(_set_items(), Vector2i(1200, 380), g, night, z))
				_save(_stack(strips), "set_%s_%s" % ["night" if night else "day", {0.5: "half", 1.0: "1x", 2.0: "2x"}[z]])
	if _want("pad"):
		for night in [false, true]:
			_save(await _shot(_pad_items(), Vector2i(1240, 740), "grass", night, 1.0), "pad_" + ("night" if night else "day"))
	if _want("close"):
		_save(await _shot([["rocket", Vector2(70, 220)], ["rocket.down", Vector2(210, 220)], ["pad.arms", Vector2(330, 275)]], Vector2i(400, 240), "grass", false, 3.0), "close_rocket")
		_save(await _shot([["lander", Vector2(60, 110)], ["lander.open", Vector2(170, 110)], ["lander.unload2", Vector2(280, 110)], ["kit", Vector2(370, 100)],
			["home.a", Vector2(50, 225)], ["home.b", Vector2(150, 225)], ["greenhouse", Vector2(260, 225)], ["store", Vector2(375, 225)]], Vector2i(440, 240), "cold", false, 3.0), "close_away")
		_save(await _shot([["drill.ice0", Vector2(65, 150)], ["drill.ore2", Vector2(190, 150)], ["landpad", Vector2(310, 130)]], Vector2i(400, 170), "red", false, 3.0), "close_drill")
	if _want("people"):
		for night in [false, true]:
			_save(await _shot(_people(), Vector2i(400, 200), "cold", night, 3.0), "people_" + ("night" if night else "day"))
	if _want("town"):
		await _town()
	if _want("frames"):
		var list: Array = []
		for b in ["flame.up", "flame.down", "lander.flame", "trail", "pad.start", "pad.launch"]:
			for n in Space.frames(b):
				list.append(Space.image(n))
		_save(Px.sheet(list, 4, 4, P.GRASS[1]), "frames")
	print("SHOTS wrote %d (%d fails)" % [wrote, fails])
	quit(0 if fails == 0 else 1)

func _costs() -> void:
	var total := 0
	var area := 0
	var rows: Array = []
	for b: String in Space.PIECES:
		var us := 0
		var sz := Vector2i.ZERO
		for n: String in Space.frames(b):
			var t := Time.get_ticks_usec()
			var im := Space.image(n)
			us += Time.get_ticks_usec() - t
			sz = im.get_size()
			area += sz.x * sz.y
		var t2 := Time.get_ticks_usec()
		Space.shadow(b)
		var su := Time.get_ticks_usec() - t2
		total += us + su
		rows.append("%s %dx%d x%d %.1fms+%.1f" % [b, sz.x, sz.y, Space.frames(b).size(), us / 1000.0, su / 1000.0])
	for i in range(0, rows.size(), 5):
		print("SHOTS art ", " | ".join(rows.slice(i, i + 5)))
	print("SHOTS art total %.0f ms, %d kpx" % [total / 1000.0, area / 1000])

func _ground(kind: String) -> Image:
	var ramps := {"grass": [P.GRASS[1], P.GRASS[2], P.GRASS[3]], "cold": [P.ICE[2], P.WOOL[2], P.WOOL[3]],
		"red": [P.BRICK[2].lerp(P.DIRT[2], 0.4), P.BRICK[3].lerp(P.DIRT[3], 0.5), P.BRICK[3].lerp(P.SAND[2], 0.5)],
		"grey": [P.STONE[1], P.STONE[2], P.STONE[2].lerp(P.STONE[3], 0.5)]}
	var r: Array = ramps[kind]
	var im := Px.img(128, 128)
	for y in 128:
		for x in 128:
			var n := Px.noise(x, y, 9, 32.0, 128) * 0.7 + Px.noise(x, y, 10, 8.0, 128) * 0.3
			im.set_pixel(x, y, r[0] if n < 0.36 else (r[1] if n < 0.66 else r[2]))
	return im

func _set_items() -> Array:
	var out: Array = [["pad", Vector2(110, 345)], ["pad.arms", Vector2(110, 345)], ["rocket", Vector2(110, 290)],
		["home.a", Vector2(290, 160)], ["home.b", Vector2(390, 160)], ["greenhouse", Vector2(505, 160)], ["store", Vector2(640, 160)],
		["landpad", Vector2(780, 175)], ["lander", Vector2(780, 145)], ["drill.ice1", Vector2(915, 165)],
		["lander.open", Vector2(280, 330)], ["lander.unload2", Vector2(390, 330)], ["kit", Vector2(500, 330)],
		["drill.ore3", Vector2(960, 345)], ["flame.down1", Vector2(1110, 262)], ["rocket.down", Vector2(1110, 270)]]
	var x := 575.0
	for who in ["settler", "hero"]:
		for d in WALK_DIRS:
			out.append(["suit.%s.%s%d" % [who, d, 1], Vector2(x, 330 if who == "settler" else 300)])
			x += 36.0
	return out

func _pad_items() -> Array:
	var out: Array = []
	var at := func(c: int, r: int) -> Vector2: return Vector2(150 + c * 310, 350 + r * 370)
	var k := 0
	for n in ["pad.b1", "pad.b2", "pad.b3", "pad"]:
		out.append([n, at.call(k, 0)])
		k += 1
	for c in 4:
		var f: Vector2 = at.call(c, 1)
		var r := f + Vector2(Space.ROCKET_ON_PAD)
		out.append(["pad", f])
		if c < 2:
			out.append(["pad.arms", f])
		if c == 3:
			out.append(["shadow", r + Vector2(Space.shadow_slide(56))])
			r.y -= 56
			out.append(["pad.launch1", f])
			out.append(["flame.up0", r + Vector2(0, -8), 56])
		out.append(["rocket", r, 56] if c == 3 else ["rocket", r])
		if c == 1:
			out.append(["pad.fuel1", f])
		if c == 2:
			out.append(["pad.start2", f])
	return out

## Every frame of the walk: one row per direction, settler left, hero right, standing still last.
func _people() -> Array:
	var out: Array = []
	for r in 4:
		var x := 20.0
		for who in ["settler", "hero"]:
			for i in 6:
				out.append(["suit.%s.%s%d" % [who, WALK_DIRS[r], i], Vector2(x, 46 + r * 48)])
				x += 27.0
			out.append(["suit.%s.%s.stand" % [who, WALK_DIRS[r]], Vector2(x + 2, 46 + r * 48)])
			x += 34.0
	return out

## Beside the approved buildings of the home town (levels_art.gd, levels 3 to 7) and its people.
func _town() -> void:
	var row: Array = []
	var x := 60.0
	var top := 330                                    # room for the tallest tower
	for l in [5, 6]:
		top = maxi(top, LevelArt.origin(LevelArt.image("home", l)).y + 12)
	var f := float(top + 360)
	for q in [["home", 3], ["home", 4], ["workshop", 4], ["storage", 4], ["farm", 4], ["home", 5], ["home", 6]]:
		var im := LevelArt.image(q[0], q[1])
		row.append([im, LevelArt.origin(im), LevelArt.shadow(im), LevelArt.origin(im), Vector2(x, top)])
		x += 118.0
	var art = Art.build(Art.ART_SEED, true)
	var items: Array = [["pad", Vector2(110, f)], ["pad.arms", Vector2(110, f)], ["rocket", Vector2(110, f - 55)],
		["home.a", Vector2(270, f)], ["home.b", Vector2(370, f)], ["store", Vector2(480, f)], ["greenhouse", Vector2(600, f)],
		["drill.ice1", Vector2(722, f)], ["lander", Vector2(830, f)],
		["suit.settler.s.stand", Vector2(425, f + 22)], ["suit.hero.e2", Vector2(320, f + 22)], ["suit.settler.e0", Vector2(545, f + 22)]]
	for night in [false, true]:
		var extra: Array = []
		x = 225.0
		for who in ["colonist/idle", "hero/idle"]:
			if art.has(who):
				var sp = art.make_sprite(who)
				sp.position = Vector2(x, f + 22)
				extra.append(sp)
				x += 450.0
		_save(await _shot(items, Vector2i(900, top + 400), "grass", night, 1.0, extra, row), "town_" + ("night" if night else "day"))
	var three: Array = [row[1], row[2], row[5]]
	for i in 3:
		three[i] = three[i].duplicate()
		three[i][4] = Vector2(265 + i * 112, 330)
	_save(await _shot([["pad", Vector2(105, 345)], ["pad.arms", Vector2(105, 345)], ["rocket", Vector2(105, 290)]], Vector2i(560, 360), "grass", false, 2.0, [], three), "beside_day")
	_save(await _shot([["pad", Vector2(105, 345)], ["pad.arms", Vector2(105, 345)], ["rocket", Vector2(105, 290)]], Vector2i(560, 360), "grass", true, 2.0, [], three), "beside_night")

## One picture: [[piece, foot], ...] on a ground; shadows first, then the pieces in list order.
func _shot(items: Array, size: Vector2i, ground: String, night: bool, zoom: float, extra: Array = [], given: Array = []) -> Image:
	var sv := SubViewport.new()
	sv.size = Vector2i(Vector2(size) * zoom)
	sv.transparent_bg = false
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	mips = zoom < 1.0                                 # as in the game (main.gd): nearest from 1x up, mipmaps below
	sv.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if mips \
		else Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	sv.snap_2d_transforms_to_pixel = true
	sv.canvas_transform = Transform2D(0.0, Vector2(zoom, zoom), 0.0, Vector2.ZERO)
	root.add_child(sv)
	var fl := Floor.new()
	fl.tex = grounds[ground]
	fl.size = Vector2(size)
	fl.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	sv.add_child(fl)
	for q: Array in given:
		_sprite(sv, _tex(q[2]), q[3], q[4])
	for q: Array in given:
		_sprite(sv, _tex(q[0]), q[1], q[4])
	var on_pad := {}
	for it: Array in items:
		on_pad[it[0]] = true
	for it: Array in items:
		if String(it[0]) == "shadow":
			continue
		var sh := Space.shadow(it[0])
		if String(it[0]).begins_with("suit."):
			var e := Px.img(24, 10)
			Px.ground_shadow(e, 12.0, 5.0, 9.0, 3.5)
			_sprite(sv, _tex(e), Vector2i(12, 5), it[1])
		elif not sh.is_empty() and not (String(it[0]) == "rocket" and on_pad.has("pad")) and not (String(it[0]) == "rocket.down" and on_pad.has("flame.down1")):
			_sprite(sv, _tex(sh["im"]), sh["o"], it[1])
	var g: Node = null
	if night:
		g = Grade.new()
		g.day_time = 0.0
		g.keyed_on = true
	for s in extra:
		sv.add_child(s)
	var n_lights := 0
	for it: Array in items:
		if String(it[0]) == "shadow":                 # of a rocket in the air: on the ground, under smoke and flame
			_sprite(sv, _tex(Space.shadow("rocket")["im"]), Space.shadow("rocket")["o"], it[1])
			continue
		if not Space.PIECES.has(Space.base_of(it[0])):
			fails += 1
			print("SHOTS FAIL no piece ", it[0])
			continue
		if String(it[0]) == "rocket" and on_pad.has("pad") and it.size() == 2:   # its shadow falls on the pad too
			var rs := Space.shadow("rocket")
			_sprite(sv, _tex(rs["im"]), rs["o"], it[1])
		var s := _sprite(sv, _tex(Space.image(it[0])), Space.origin(it[0]), it[1])
		if String(it[0]).begins_with("flame.up") and it.size() > 2:   # a flame over the pad ends on the launch table
			s.region_enabled = true
			s.region_rect = Rect2(0, 0, s.texture.get_width(), Space.flame_rows(it[2]))
		if g != null:
			for l: Array in Space.lights(it[0]):
				var m := Node2D.new()
				m.position = s.position + Vector2(l[0])
				sv.add_child(m)
				g.add_light(m, float(l[1]) * TPX, l[2], 0.0)
				n_lights += 1
	if g != null:
		sv.add_child(g)
		_mask(g, items, given, size, zoom)
		if n_lights > 32:
			print("SHOTS art note: %d lights in one picture (the grade draws 32)" % n_lights)
	for i in 4:
		await RenderingServer.frame_post_draw
	var im := sv.get_texture().get_image()
	im.convert(Image.FORMAT_RGBA8)
	sv.queue_free()
	await process_frame
	return im

## Where the lamps are, as the game tells the grade (game/key_mask.gd): without it pale walls and snow glow below 1x.
func _mask(g: Node, items: Array, given: Array, size: Vector2i, zoom: float) -> void:
	var c := KeyMask.CELL
	var cells := size / c + Vector2i.ONE
	var im := Image.create_empty(cells.x, cells.y, false, Image.FORMAT_L8)
	var all: Array = []                               # [picture, its origin, foot]
	for q: Array in given:
		all.append([q[0], q[1], q[4]])
	for it: Array in items:
		if String(it[0]) != "shadow":
			all.append([Space.image(it[0]), Space.origin(it[0]), it[1]])
	for step: Array in [[KeyMask.HALO, KeyMask.L_HALO], [KeyMask.CORE, 1.0]]:
		for q: Array in all:
			var at := Vector2i(q[2]) - Vector2i(q[1])
			for p: Vector2i in KeyMask.key_pixels(q[0]):
				var a := (p + at - Vector2i.ONE * int(step[0])).clamp(Vector2i.ZERO, size) / c
				var b := (p + at + Vector2i.ONE * int(step[0])).clamp(Vector2i.ZERO, size) / c
				im.fill_rect(Rect2i(a, b - a + Vector2i.ONE), Color(step[1], step[1], step[1]))
	g.mat.set_shader_parameter("key_mask", ImageTexture.create_from_image(im))
	g.mat.set_shader_parameter("key_org", Vector2.ZERO)
	g.mat.set_shader_parameter("key_inv", Vector2.ONE / (Vector2(cells * c) * zoom))

func _tex(im: Image) -> ImageTexture:
	if mips:
		im = im.duplicate()
		im.generate_mipmaps()
	return ImageTexture.create_from_image(im)

func _sprite(to: Node, tex: Texture2D, o: Vector2i, at: Vector2) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = tex
	s.centered = false
	s.offset = -Vector2(o)
	s.position = at
	to.add_child(s)
	return s

func _stack(list: Array) -> Image:
	var w := 0
	var h := 0
	for im: Image in list:
		w = maxi(w, im.get_width())
		h += im.get_height()
	var out := Px.img(w, h)
	var y := 0
	for im: Image in list:
		out.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(0, y))
		y += im.get_height()
	return out

func _save(im: Image, name: String) -> void:
	if im == null or im.save_png("%s/%s.png" % [out_dir, name]) != OK:
		fails += 1
		print("SHOTS FAIL ", name)
		return
	wrote += 1
