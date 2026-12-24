extends SceneTree
## Lane orbit-6: pictures, box check and cost of ui/orbit_art.gd, drawn by the real renderer (needs a screen).
##   <godot> --path . --rendering-driver opengl3 -s tools/qa/orbit_art_shots.gd -- --out=shots/orbit
## Files:
##   sheet_day / sheet_night / sheet_map   every function at 6x, 3x and 1x on each ground
##   sky_2x / sky_phone                    a small fight over a planet, as the game would show it (1280x720, 393x620)
##   ground                                the sky launcher on the ground beside the other emplacements
##   navy                                  the platform beside our warships, now and before (if the old file is there)
##   marks                                 the closing ring on four grounds beside a selection ring
##   owner                                 the labelled sheet for the owner
## tools/qa/cloud_orbit_art.sh puts the art file as it was at the start of the lane at ui/orbit_art_base.gd.
## Prints "ORBITART box ..." (each picture drawn alone: pixels and box), "ORBITART bench ..." and
## "summary: orbit art shots=N errors=E".

const OA = preload("res://ui/orbit_art.gd")
const Walls = preload("res://game/art/recipes/army_walls.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Navy = preload("res://game/art/ship_art.gd")
const BASE := "res://ui/orbit_art_base.gd"

const DAY := [Color("#6fb4d6"), Color("#86c3de"), Color("#a3d3e5"), Color("#c2e3ea")]
const NIGHT := [Color("#19203f"), Color("#1f2a4d"), Color("#27365d"), Color("#31436c")]
const MAP := [Color("#1b2038")]
const TINTS := [["#1d3f7a", "#2f66b8", "#4f8fdc", "#93c2f4"], ["#6b1f2e", "#a83240", "#d9534f", "#f49a84"]]
const KIND_NAMES := ["Transport", "Fighter", "Platform"]
const TASK_NAMES := ["Stand by", "Attack", "Block"]

class Board extends Node2D:
	var todo: Callable
	func _draw() -> void:
		todo.call(self)

var _out := "shots/orbit"
var _shots := 0
var _errors := 0
var _font: Font
var _piece: ImageTexture
var _seas := []

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	_font = ThemeDB.fallback_font
	_run()

func _run() -> void:
	await process_frame
	var t0 := Time.get_ticks_usec()
	OA.warm()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var size := Vector2i(OA._tex.get_size())
	print("ORBITART bake ms=%.1f texture %dx%d = %.0f KB, %d pictures" % [ms, size.x, size.y, size.x * size.y * 4 / 1024.0, OA.names().size()])
	OA._tex.get_image().save_png(_out.path_join("atlas.png"))
	await _boxes()
	await _page("sheet_day", Vector2i(1700, 1500), func(b): _sheet(b, DAY, P.INK))
	await _page("sheet_night", Vector2i(1700, 1500), func(b): _sheet(b, NIGHT, P.WHITE))
	await _page("sheet_map", Vector2i(1700, 1500), func(b): _sheet(b, MAP, P.WHITE))
	await _page("sky_2x", Vector2i(1280, 720), func(b): _sky(b, Vector2(640, 360), 2.0))
	await _page("sky_phone", Vector2i(393, 620), func(b): _sky(b, Vector2(393, 620), 1.0))
	_ground()
	await _page("navy", Vector2i(1240, 460), _navy)
	await _page("marks", Vector2i(1460, 640), _marks)
	_piece = ImageTexture.create_from_image(_tint(Walls.defence("sky_launcher", 0), TINTS[0]))
	await _page("owner", Vector2i(1600, 1730), _owner)
	await _bench()
	print("summary: orbit art shots=%d errors=%d" % [_shots, _errors])
	quit(0 if _errors == 0 else 1)

func _err(msg: String) -> void:
	_errors += 1
	print("ORBITART ERROR: " + msg)

func _render(size: Vector2i, todo: Callable, clear: bool) -> Image:
	var vp := SubViewport.new()
	vp.size = size
	vp.transparent_bg = clear
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var b := Board.new()
	b.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	b.todo = todo
	vp.add_child(b)
	root.add_child(vp)
	for i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	var im := vp.get_texture().get_image()
	vp.queue_free()
	return im

func _page(name: String, size: Vector2i, todo: Callable) -> void:
	var im: Image = await _render(size, todo, false)
	_save(im, name)

func _save(im: Image, name: String) -> void:
	if im == null or im.save_png(_out.path_join(name + ".png")) != OK:
		_err("save failed: " + name)
		return
	_shots += 1
	print("ORBITART shot: %s %dx%d" % [name, im.get_width(), im.get_height()])

# ---------------------------------------------------------------- each call drawn alone: it paints, inside its box

func _boxes() -> void:
	var calls := []      # [words, box, call(ci, at)]
	for k in 3:
		for d: int in [1, -1]:
			for task in 3:
				for i in 3:   # with its fire
					calls.append(["ship %d %d %d %d" % [k, d, task, i], Vector2i(40, 40), func(ci, at): OA.ship(ci, k, at, d, i / 7.0 + 0.01, task)])
		for i in 6:
			calls.append(["wreck %d %.1f" % [k, i * 0.18], Vector2i(72, 72), func(ci, at): OA.wreck(ci, k, at, i * 0.18)])
		for i in 8:
			var way := Vector2.from_angle(i * TAU / 8.0) * 10.0
			calls.append(["shot %d %d" % [k, i], Vector2i(40, 40), func(ci, at): OA.shot(ci, at - way, at + way, k, 0.5)])
	for i in 5:
		calls.append(["hit %d" % i, Vector2i(25, 25), func(ci, at): OA.hit(ci, at, i / 5.0 + 0.01)])
		calls.append(["pod %d" % i, Vector2i(18, 32), func(ci, at): OA.pod(ci, at, i / 4.0)])
	for i in 7:
		calls.append(["mark %d" % i, Vector2i(27, 19), func(ci, at): OA.mark(ci, at, i / 7.0 + 0.01)])
	calls.append(["launcher", Vector2i(12, 26), func(ci, at): OA.launcher(ci, at, 0.0)])
	var cols := 12
	var cell := 96
	var rows := ceili(calls.size() / float(cols))
	var im: Image = await _render(Vector2i(cols, rows) * cell, func(b):
		for i in calls.size():
			calls[i][2].call(b, Vector2(i % cols, i / cols) * cell + Vector2(48, 48)), true)
	if im == null:
		_err("no picture of the boxes")
		return
	im.convert(Image.FORMAT_RGBA8)
	var low := 1 << 30
	for i in calls.size():
		var reg := im.get_region(Rect2i(Vector2i(i % cols, i / cols) * cell, Vector2i(cell, cell)))
		var u := reg.get_used_rect()
		var n := 0
		for y in range(u.position.y, u.end.y):
			for x in range(u.position.x, u.end.x):
				if reg.get_pixel(x, y).a > 0.1:
					n += 1
		low = mini(low, n)
		var box: Vector2i = calls[i][1]
		var room := Rect2i(Vector2i(48, 48) - box / 2 - Vector2i.ONE, box + Vector2i(2, 2))
		if n < 6:
			_err("box %s paints %d px" % [calls[i][0], n])
		elif not room.encloses(u):
			_err("box %s paints %s outside %s" % [calls[i][0], u, room])
	print("ORBITART box calls=%d least=%d px" % [calls.size(), low])

# ---------------------------------------------------------------- the sheets

func _bands(b: CanvasItem, r: Rect2, cols: Array) -> void:
	var h := r.size.y / cols.size()
	for i in cols.size():
		b.draw_rect(Rect2(r.position + Vector2(0, h * i), Vector2(r.size.x, h + 1)), cols[i])

func _say(b: CanvasItem, at: Vector2, text: String, ink: Color, px := 18) -> void:
	b.draw_set_transform(Vector2.ZERO)
	b.draw_string(_font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, ink)

func _big(b: CanvasItem, at: Vector2, k: float) -> void:
	b.draw_set_transform(at, 0.0, Vector2(k, k))

func _sheet(b: CanvasItem, ground: Array, ink: Color) -> void:
	_bands(b, Rect2(0, 0, 1700, 1500), ground)
	var x := 40.0
	for d: int in [1, -1]:
		for k in 3:
			var w: float = OA.BOX[k].x * 6.0 + 60.0
			_big(b, Vector2(x + w / 2, 110), 6.0)
			OA.ship(b, k, Vector2.ZERO, d, 0.1, 0)
			x += w
	for z: Array in [[3.0, 290.0, 28.0], [1.0, 380.0, 22.0]]:
		x = 18.0
		for d: int in [1, -1]:
			for k in 3:
				for task in 3:
					var w: float = (OA.BOX[k].x + (6 if k == 1 else 0)) * z[0] + z[2] * (0.4 if z[0] > 2.0 else 1.0)
					_big(b, Vector2(x + w / 2, z[1]), z[0])
					OA.ship(b, k, Vector2.ZERO, d, task / 7.0 + 0.01, task)
					x += w
	_say(b, Vector2(20, 440), "shots", ink)
	for k in 3:
		_big(b, Vector2(120 + k * 300, 520), 6.0)
		OA.shot(b, Vector2(-10, 0), Vector2(20, 0), k, 0.5)
		_big(b, Vector2(270 + k * 300, 520), 3.0)
		OA.shot(b, Vector2(0, 20), Vector2(20, -20), k, 0.5)
	for k in 3:
		for a in 16:
			_big(b, Vector2(1080 + k * 210, 520), 2.0)
			var v := Vector2.from_angle(a * TAU / 16.0)
			OA.shot(b, v * 28.0, v * 48.0, k, 0.5)
	_say(b, Vector2(20, 640), "hit", ink)
	for i in 5:
		_big(b, Vector2(110 + i * 165, 720), 6.0)
		OA.hit(b, Vector2.ZERO, i / 5.0 + 0.01)
		_big(b, Vector2(930 + i * 90, 720), 3.0)
		OA.hit(b, Vector2.ZERO, i / 5.0 + 0.01)
		_big(b, Vector2(1400 + i * 40, 720), 1.0)
		OA.hit(b, Vector2.ZERO, i / 5.0 + 0.01)
	_say(b, Vector2(20, 830), "wreck", ink)
	for k in 3:
		for i in 6:
			_big(b, Vector2((960 if k == 1 else 100) + i * (160 if k == 2 else 130), 910 + (170 if k == 2 else 0)), 3.0)
			OA.wreck(b, k, Vector2.ZERO, i * 0.17 + 0.04)
	_say(b, Vector2(1020, 1010), "launcher, pod", ink)
	for z: Array in [[1070.0, 6.0], [1140.0, 3.0], [1180.0, 1.0]]:
		_big(b, Vector2(z[0], 1120), z[1])
		OA.launcher(b, Vector2.ZERO, 0.0)
	var ps := [0.05, 0.4, 0.63, 0.8]
	for i in 4:
		_big(b, Vector2(1240 + i * 100, 1120), 6.0)
		OA.pod(b, Vector2.ZERO, ps[i])
		_big(b, Vector2(1200 + i * 60, 1220), 3.0)
		OA.pod(b, Vector2.ZERO, ps[i])
		_big(b, Vector2(1480 + i * 30, 1220), 1.0)
		OA.pod(b, Vector2.ZERO, ps[i])
	_say(b, Vector2(20, 1230), "mark", ink)
	for i in 7:
		_big(b, Vector2(110 + i * 180, 1330), 6.0)
		OA.mark(b, Vector2.ZERO, i / 7.0 + 0.01)
		_big(b, Vector2(80 + i * 100, 1440), 3.0)
		OA.mark(b, Vector2.ZERO, i / 7.0 + 0.01)
		_big(b, Vector2(850 + i * 40, 1440), 1.0)
		OA.mark(b, Vector2.ZERO, i / 7.0 + 0.01)

## A small fight, `size` art px wide and high (the screen's size / z).
func _sky(b: CanvasItem, size: Vector2, z: float, corner := Vector2.ZERO) -> void:
	_big(b, corner, z)
	b.draw_rect(Rect2(Vector2.ZERO, size), MAP[0])
	var c := Vector2(size.x * 0.5, size.y + 150.0)
	var r := 150.0 + size.y * 0.24
	for i in 3:
		b.draw_circle(c, r - i * 9.0, [Color("#222946"), Color("#2b3455"), Color("#374268")][i])
	for x: float in [-0.28, 0.0, 0.28]:
		OA.launcher(b, c + Vector2.from_angle(-PI / 2 + x) * r, 0.0)
	var w := size.x
	var h := size.y * 0.7
	var ships := [[0, 0.14, 0.24, 1, 0], [1, 0.30, 0.16, 1, 1], [1, 0.32, 0.40, 1, 1], [2, 0.18, 0.56, 1, 2], [1, 0.36, 0.66, 1, 0],
		[2, 0.80, 0.24, -1, 1], [1, 0.64, 0.14, -1, 1], [1, 0.62, 0.46, -1, 2], [0, 0.86, 0.54, -1, 0], [0, 0.82, 0.80, -1, 1]]
	for s: Array in ships:
		var at := Vector2(w * s[1], h * s[2] + 20.0)
		OA.ship(b, s[0], at, s[3], s[1] * 3.0, s[4])
	OA.shot(b, Vector2(w * 0.38, h * 0.20), Vector2(w * 0.62, h * 0.22), 0, 0.45)
	OA.shot(b, Vector2(w * 0.72, h * 0.30), Vector2(w * 0.38, h * 0.42), 0, 0.6)
	OA.shot(b, c + Vector2.from_angle(-PI / 2 + 0.28) * r, Vector2(w * 0.80, h * 0.34), 2, 0.4)
	OA.shot(b, Vector2(w * 0.22, h * 0.68), Vector2(w * 0.30, h * 1.2), 1, 0.4)
	OA.hit(b, Vector2(w * 0.84, h * 0.28), 0.45)
	OA.wreck(b, 1, Vector2(w * 0.50, h * 0.55), 0.3)
	OA.pod(b, Vector2(w * 0.55, h * 0.92), 0.8)
	OA.mark(b, Vector2(w * 0.40, size.y - 16.0), 0.35)

func _tint(im: Image, ramp: Array) -> Image:
	var o: Image = im.duplicate()
	for y in o.get_height():
		for x in o.get_width():
			var c := o.get_pixel(x, y)
			if c.a > 0.5 and c.r > 0.99 and c.g < 0.01 and c.b > 0.7:
				o.set_pixel(x, y, Color(ramp[clampi(roundi((c.b * 255.0 - 200.0) / 10.0), 0, 3)]))
	return o

func _ground_strip() -> Image:
	var kinds := ["sky_launcher", "aa_gun", "coastal_gun", "radar_post", "at_gun", "mg_nest"]
	var im := Image.create(kinds.size() * 72 + 8, 66, false, Image.FORMAT_RGBA8)
	for y in im.get_height():
		for x in im.get_width():
			var n := Px.hash3(x, y, 77) % 97
			im.set_pixel(x, y, P.GRASS[3] if n == 0 else (P.GRASS[1] if n == 1 else P.GRASS[2]))
	for i in kinds.size():
		for st in 2:
			Px.paste(im, _tint(Walls.defence(kinds[i], st), TINTS[st]), 4 + i * 72 + st * 35, 5)
	return im

func _ground() -> void:
	var im := _ground_strip()
	var both := Image.create(im.get_width() * 4, im.get_height() * 8, false, Image.FORMAT_RGBA8)
	var day := Px.scaled(im, 4)
	both.blit_rect(day, Rect2i(Vector2i.ZERO, day.get_size()), Vector2i.ZERO)
	for y in day.get_height():
		for x in day.get_width():
			var c := day.get_pixel(x, y)
			both.set_pixel(x, y + day.get_height(), Color(c.r * 0.29, c.g * 0.35, c.b * 0.60).lightened(0.06))
	_save(both, "ground")

# ---------------------------------------------------------------- the sheet for the owner

func _card(b: CanvasItem, r: Rect2, title: String, lines: Array) -> void:
	b.draw_set_transform(Vector2.ZERO)
	b.draw_rect(r, Color("#303a5e"))
	_say(b, r.position + Vector2(20, 36), title, P.BRASS[3], 26)
	for i in lines.size():
		_say(b, Vector2(r.position.x + 20, r.end.y - 18 - (lines.size() - 1 - i) * 25), lines[i], P.WHITE, 18)

## A word with its middle on `at`.
func _under(b: CanvasItem, at: Vector2, text: String, ink: Color = Color("#c3cbe4"), px := 16) -> void:
	_say(b, at - Vector2(_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x / 2, 0), text, ink, px)

func _owner(b: CanvasItem) -> void:
	var soft := Color("#c3cbe4")
	_bands(b, Rect2(0, 0, 1600, 1730), MAP)
	_say(b, Vector2(40, 60), "Ships in the sky over a planet", P.WHITE, 36)
	_say(b, Vector2(40, 96), "Blue-green with a square flag is yours. Red with a flag cut into two tails is the enemy.", soft, 20)
	var does := [["Carries people, goods and soldiers.", "It cannot shoot."],
		["Shoots at enemy ships. Can also shoot at", "one place on the ground near your soldiers."],
		["A big gun station with solar wings.", "It stays in the sky and never lands."]]
	for k in 3:
		var x := 40.0 + k * 515.0
		_card(b, Rect2(x, 120, 490, 310), KIND_NAMES[k], does[k])
		for foe in 2:
			var at := Vector2(x + 130 + foe * 230, 250)
			_big(b, at, 6.0)
			OA.ship(b, k, Vector2.ZERO, 1 - foe * 2, 0.1, 0)
			_under(b, at + Vector2(0, 108), ["yours", "enemy"][foe])
	_card(b, Rect2(40, 450, 490, 310), "The sign on the flag", ["It shows what a ship was told to do."])
	for i in 3:
		_big(b, Vector2(135 + i * 150, 590), 5.0)
		OA.ship(b, 1, Vector2.ZERO, 1, 0.1, i)
		_under(b, Vector2(135 + i * 150, 672), TASK_NAMES[i])
	_card(b, Rect2(555, 450, 490, 310), "Sky launcher", ["Stands on the ground and shoots rockets", "at enemy ships in the sky."])
	b.draw_set_transform(Vector2(640, 498), 0.0, Vector2(3, 3))
	b.draw_texture(_piece, Vector2.ZERO)
	_under(b, Vector2(688, 684), "in your town")
	_big(b, Vector2(900, 640), 6.0)
	OA.launcher(b, Vector2.ZERO, 0.0)
	_under(b, Vector2(900, 684), "seen from the sky")
	_card(b, Rect2(1070, 450, 490, 310), "Shots", ["Each kind of shot has its own shape."])
	for i in 3:
		_big(b, Vector2(1160 + i * 155, 590), 6.0)
		OA.shot(b, Vector2(-8, 0), Vector2(8, 0), i, 0.5)
		_under(b, Vector2(1160 + i * 155, 672), ["ship at ship", "ship at ground", "launcher rocket"][i])
	_card(b, Rect2(40, 780, 490, 310), "Landing capsule", ["Your soldiers come down in it. It gets hot first,", "then a parachute opens."])
	_big(b, Vector2.ZERO, 1.0)
	b.draw_rect(Rect2(60, 835, 450, 180), P.GRASS[2])
	for i in 3:
		_big(b, Vector2(135 + i * 150, 945), 5.0)
		OA.pod(b, Vector2.ZERO, [0.4, 0.63, 0.8][i])
	_card(b, Rect2(555, 780, 490, 310), "Red ring on the ground", ["A shot from the sky will land here. The ring", "gets smaller for 3 seconds. Then the shot hits."])
	_big(b, Vector2.ZERO, 1.0)
	b.draw_rect(Rect2(575, 835, 450, 180), P.GRASS[2])
	for i in 3:
		_big(b, Vector2(660 + i * 145, 925), 5.0)
		OA.mark(b, Vector2.ZERO, [0.01, 0.45, 0.9][i])
	_card(b, Rect2(1070, 780, 490, 310), "Hit, and a ship that breaks up", ["When a ship has no health left it falls apart.", "What it carried is lost with it."])
	for i in 3:
		_big(b, Vector2(1140 + i * 90, 920), 4.0)
		OA.hit(b, Vector2.ZERO, [0.01, 0.25, 0.45][i])
	_big(b, Vector2(1440, 920), 4.0)
	OA.wreck(b, 2, Vector2.ZERO, 0.35)
	_say(b, Vector2(40, 1134), "A fight, as big as in the game", P.BRASS[3], 26)
	_sky(b, Vector2(760, 270), 2.0, Vector2(40, 1150))
	_say(b, Vector2(64, 1186), "your ships", P.CLOTH_TEAL[3], 20)
	_say(b, Vector2(1430, 1186), "enemy ships", P.CLOTH_RED[3], 20)
	_under(b, Vector2(800, 1650), "sky launchers on your planet", P.WHITE, 18)

## The platform beside the warships of our navy, on the water both could be seen on.
func _navy(b: CanvasItem) -> void:
	var arts := [OA]
	if ResourceLoader.exists(BASE):
		arts.append(load(BASE))
	if _seas.is_empty():
		for kind: String in Navy.KINDS:
			var lk: Dictionary = Navy.look(kind, 0)
			var im: Image = lk.img.duplicate()
			var flag := _tint(lk.flag, TINTS[0])
			im.blend_rect(flag, Rect2i(Vector2i.ZERO, flag.get_size()), Vector2i.ZERO)
			_seas.append(ImageTexture.create_from_image(im))
	b.draw_rect(Rect2(0, 0, 1240, 460), P.WATER[2])
	for z: Array in [[3.0, 20.0, 130.0], [2.0, 20.0, 330.0], [1.0, 840.0, 330.0]]:
		var x: float = z[1]
		for tex: ImageTexture in _seas:
			_big(b, Vector2(x, z[2]), z[0])
			b.draw_texture(tex, Vector2(0, -tex.get_height() / 2))
			x += (tex.get_width() + 4) * z[0]
		for art in arts:
			for d: int in [1, -1]:
				_big(b, Vector2(x + 20 * z[0], z[2]), z[0])
				art.glow(b, 2, Vector2.ZERO, d, 0.1)
				art.ship(b, 2, Vector2.ZERO, d, 0.1, 0)
				x += 40 * z[0]
	_say(b, Vector2(20, 440), "our three warships  |  platform now, mine and a foe's  |  platform before, mine and a foe's", P.WHITE)

func _marks(b: CanvasItem) -> void:
	var grounds := [P.GRASS[2], P.SAND[2], P.ICE[3], Color("#3a2b30")]
	for g in 4:
		b.draw_set_transform(Vector2.ZERO)
		b.draw_rect(Rect2(0, g * 160, 1460, 160), grounds[g])
		if g == 3:   # lava between black rock
			for i in 60:
				b.draw_rect(Rect2((i * 173) % 1460, 480 + (i * 61) % 150, 34, 8), P.FIRE[2 + i % 2])
		var x := 20.0
		for z: float in [4.0, 2.0, 1.0]:
			_big(b, Vector2(x + 14 * z, g * 160 + 80), z)
			b.draw_arc(Vector2.ZERO, 12.0, 0.0, TAU, 32, P.BRASS[3], 1.0)   # the selection ring, for comparison
			x += 30 * z
			for i in 7:
				_big(b, Vector2(x + 14 * z, g * 160 + 80), z)
				OA.mark(b, Vector2.ZERO, i / 7.0 + 0.01)
				x += (28 - i * 1.6) * z
			x += 24.0

# ---------------------------------------------------------------- the cost

## Blocks of frames with the empty sky, the full sky and the full sky as it was before the change, by turns, so a slow
## minute of the machine hits all three. The screen calls glow before every ship, so the load does too.
func _bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var arts := [null, OA]
	if ResourceLoader.exists(BASE):
		arts.append(load(BASE))
		arts[2].warm()
	else:
		_err("BASE MISSING: no cost before")
	var b := Board.new()
	b.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	root.add_child(b)
	var now := [null, 1.0, 0.0]      # art, scale, clock
	b.todo = func(ci: CanvasItem):
		ci.draw_rect(Rect2(0, 0, 4000, 4000), MAP[0])
		if now[0] != null:
			_big(ci, Vector2.ZERO, now[1])
			_load(ci, now[2], now[0])
	for z: float in [1.0, 2.0]:
		now[1] = z
		var ms := []
		for art in arts:
			ms.append([])
		for block in arts.size() * 14:
			now[0] = arts[block % arts.size()]
			for i in 60:
				now[2] += 0.016
				b.queue_redraw()
				var t0 := Time.get_ticks_usec()
				await process_frame
				if i >= 10:
					ms[block % arts.size()].append((Time.get_ticks_usec() - t0) / 1000.0)
		var mid := []
		for some: Array in ms:
			some.sort()
			mid.append(some[some.size() / 2])
		for i in range(1, arts.size()):
			print("ORBITART bench %dx %s: empty %.3f ms, 24 ships + 12 shots %.3f ms, more %.3f ms (middle of %d frames each)" % [int(z), ["", "NOW", "BEFORE"][i], mid[0], mid[i], mid[i] - mid[0], ms[0].size()])
		if mid[1] - mid[0] > 0.5:
			_err("cost %.3f ms > 0.5" % (mid[1] - mid[0]))
	b.todo = func(ci: CanvasItem):
		for turn in 4:
			for i in range(1, arts.size()):
				var t1 := Time.get_ticks_usec()
				for n in 50:
					_load(ci, n * 0.016, arts[i])
				if turn > 0:
					print("ORBITART bench script alone %s %.4f ms for 24 ships + 12 shots" % [["", "NOW", "BEFORE"][i], (Time.get_ticks_usec() - t1) / 50000.0])
	b.queue_redraw()
	await process_frame
	await process_frame
	b.queue_free()

func _load(ci: CanvasItem, t: float, art) -> void:   # art: the script, now or before
	for i in 24:
		var at := Vector2(40 + (i % 6) * 95, 40 + (i / 6) * 70 + 1.5 * sin(t + i))
		art.glow(ci, i % 3, at, 1 if i < 12 else -1, t)
		art.ship(ci, i % 3, at, 1 if i < 12 else -1, t, i % 3)
	for i in 12:
		art.shot(ci, Vector2(60 + i * 40, 60), Vector2(500 - i * 30, 260), i % 3, fposmod(t * 0.8 + i * 0.08, 1.0))
