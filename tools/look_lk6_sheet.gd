extends SceneTree
## Lane look-lk6 contact sheet: the title screen's living layers (ui/home/designs/valley_dawn: birds + shadows, mist,
## smoke) next to the game view's (game/art/ambient.gd: birds + ground shadows, campfire smoke, dawn mist) by day, at
## dawn and at night, at 1x and 2x. Tools only, not part of the game or the suite. Needs a real renderer for the two
## shoot parts (cloud: tools/cloud_look_lk6_sheet.sh: xvfb + opengl3, --fixed-fps 30, a fresh user data dir per run):
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 30 -s tools/look_lk6_sheet.gd --
##       --part=title --out=<dir> --seed=77
##     the real title screen of a fresh install after 4 s of its loop -> <dir>/title.png (1280x720)
##   ... -s tools/look_lk6_sheet.gd -- --part=game --out=<dir> --no-title --seed=77
##     game/bench.gd's colony + tools/look_bench.gd's amb spot (a finished coastal outpost, three finished campfires
##     by the water, camera between land and water), the sim paused; shots at noon, dawn (day 3%: the dark gone, the
##     mist full) and midnight, each at game zoom 1 and 2 -> <dir>/game_<day|dawn|night>_<1|2>x.png (1280x720). By day
##     one flock is put mid-view so the birds are in frame. Lines "LK6S setup ..", "LK6S saved ..", "LK6S stats ..".
##   <godot> --headless --path . -s tools/look_lk6_sheet.gd -- --stack=<dir>
##     <dir>/sheet.png: columns title | day | dawn | night, rows 1x | 2x; each game cell the 640x360 centre of its
##     frame (2x = the zoom 2 frame). Title 1x = the whole title at half size; title 2x = its misty forest and river
##     edge (px 40..360 x 300..480) scaled x2 nearest, since the menu fills the centre. Line "LK6S sheet ..".

const Defs = preload("res://sim/defs.gd")
const Bench = preload("res://game/bench.gd")
const CELL := Vector2i(640, 360)
const GAP := 8
const BG := Color("#2a2433")
const SIZE := Vector2i(1280, 720)
const SETTLE := 45               # frames after a time / zoom change (1.5 s at the fixed 30 fps)
const TIMES := ["day", "dawn", "night"]

var main
var out := "artifacts/look_lk6"

func _initialize() -> void:
	seed(77)
	var part := ""
	var stack := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--part="):
			part = a.trim_prefix("--part=")
		elif a.begins_with("--out="):
			out = a.trim_prefix("--out=")
		elif a.begins_with("--stack="):
			stack = a.trim_prefix("--stack=")
	if stack != "":
		quit(_stack(stack))
		return
	if not part in ["title", "game"]:
		print("LK6S usage: --part=title|game --out=<dir> | --stack=<dir>")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	if part == "title":
		_title.call_deferred()
	else:
		_game.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var p := "%s/%s.png" % [out, name]
	print("LK6S saved %s %dx%d err=%d" % [p, img.get_width(), img.get_height(), img.save_png(p)])

func _size() -> void:
	root.size = SIZE
	DisplayServer.window_set_size(SIZE)

func _title() -> void:
	_size()
	await _frames(20 + 120)
	await _shot("title")
	quit(0)

func _ambient():
	var cv = main.colony_view if main != null else null
	return cv.ambient if cv != null else null

func _game() -> void:
	await _frames(2)
	if main.chunks != null:
		main.chunks.async_gen = false          # chunks on the main thread: the same frame shows the same ground every run
	_size()
	await _frames(20)
	var s = main.sim
	Bench.build_colony(s, 12, 0)
	s.step()
	var c = s.colony
	var h: Vector2i = c.home
	for i in c.stock.size():
		c.stock[i] += 500
	c.tech.unlock("logistics")
	var cw := _coast_outpost(s, h)
	var land: Vector2i = cw[0] if not cw.is_empty() else h
	var water: Vector2i = cw[1] if not cw.is_empty() else h
	var fires := 0
	for off: Vector2i in c._rings(12):
		if fires >= 3:
			break
		if maxi(absi(off.x), absi(off.y)) < 2 or posmod(off.x, 2) != 0 or posmod(off.y, 2) != 0:
			continue
		var x: int = posmod(water.x + off.x, Defs.WORLD_W)
		var y: int = water.y + off.y
		if c.placement_error("campfire", x, y) == "":
			var id: int = c.place("campfire", x, y)
			if id > 0:
				c.debug_complete(id)
				fires += 1
	s.step()
	s.events.clear()
	var cam := Vector2i(land.x + Defs.wrap_dx(water.x, land.x) / 2, (land.y + water.y) / 2)
	_hero_to(s, cam)
	main.set_hand("")
	s.paused = true
	print("LK6S setup coast=%s water=%s fires=%d camera=%s" % [land, water, fires, cam])
	var at := {"day": Defs.NIGHT_START / 2, "dawn": int(Defs.DAY_TICKS * 0.03),
		"night": Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2}
	for t: String in TIMES:
		s.day_time = int(at[t])
		for z in [1, 2]:
			main._set_zoom(float(z))
			await _frames(SETTLE)
			var a = _ambient()
			if t == "day" and a != null:
				a.bench_flock()
				if not a._flocks.is_empty():
					a._flocks[0][0] = a.view_rect().get_center() - Vector2(60, 40)   # the flock's head mid-view
				await _frames(4)
			if a != null:
				print("LK6S stats %s %dx day_time=%d %s" % [t, z, s.day_time, a.stats()])
			await _shot("game_%s_%dx" % [t, z])
	quit(0)

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

## As tools/look_bench.gd: a finished outpost on the first legal site by the nearest water outside home land.
## Returns [outpost centre tile, the water tile], or [] when there is none.
func _coast_outpost(s, h: Vector2i) -> Array:
	var c = s.colony
	var me = s.player(int(c.pid))
	var ex = me.explore if me != null else null
	var tried := 0
	for r in range(Defs.COLONY_RADIUS + 1, Defs.COLONY_RADIUS + 160):
		for i in 8 * r:
			var q := i % (2 * r)
			var o: Vector2i
			match i / (2 * r):
				0: o = Vector2i(-r + q, -r)
				1: o = Vector2i(r, -r + q)
				2: o = Vector2i(r - q, r)
				_: o = Vector2i(-r, r - q)
			var w: Vector2i = h + o
			if w.y < 2 or w.y > Defs.WORLD_H - 3 or s.world.tile(w.x, w.y) != Defs.Terrain.WATER:
				continue
			if ex != null:
				ex.reveal_disc(s.world, w.x, w.y, 16)
			for d in [Vector2i(-2, -2), Vector2i(0, -2), Vector2i(-2, 0), Vector2i(1, -2), Vector2i(-2, 1), Vector2i(1, 0),
					Vector2i(0, 1), Vector2i(1, 1), Vector2i(-3, -1), Vector2i(2, -1), Vector2i(-1, -3), Vector2i(-1, 2)]:
				var p: Vector2i = w + d
				if c.placement_error("outpost", p.x, p.y) != "":
					continue
				var id: int = c.place("outpost", p.x, p.y)
				if id == 0:
					continue
				c.debug_complete(id)
				s.step()
				return [p + Vector2i(1, 1), w]
			tried += 1
			if tried >= 400:
				return []
	return []

# --- stack ---------------------------------------------------------------------------------------------------------

func _stack(dir: String) -> int:
	var cols: Array = ["title"] + TIMES
	var sheet := Image.create(cols.size() * CELL.x + (cols.size() + 1) * GAP, 2 * CELL.y + 3 * GAP, false,
		Image.FORMAT_RGBA8)
	sheet.fill(BG)
	var miss := 0
	for ci in cols.size():
		for zi in 2:
			var cell := _cell(dir, String(cols[ci]), zi + 1)
			if cell == null:
				miss += 1
				continue
			sheet.blit_rect(cell, Rect2i(Vector2i.ZERO, CELL), Vector2i(GAP + ci * (CELL.x + GAP), GAP + zi * (CELL.y + GAP)))
	var p := dir + "/sheet.png"
	var err := sheet.save_png(p)
	print("LK6S sheet %s %dx%d cells=%d missing=%d err=%d (columns title day dawn night, rows 1x 2x)" % [p,
		sheet.get_width(), sheet.get_height(), cols.size() * 2 - miss, miss, err])
	return 0 if miss == 0 and err == OK else 1

func _cell(dir: String, col: String, z: int) -> Image:
	var p := (dir + "/title.png") if col == "title" else ("%s/game_%s_%dx.png" % [dir, col, z])
	if not FileAccess.file_exists(p):
		print("LK6S missing %s" % p)
		return null
	var img := Image.load_from_file(p)
	if img == null:
		return null
	img.convert(Image.FORMAT_RGBA8)
	var mid := Vector2i(img.get_width(), img.get_height()) / 2
	if col == "title":
		# The menu sits in the middle of the title, so a centre crop shows only buttons.
		# 1x row: the whole title at half size. 2x row: the misty forest and river edge on
		# the left (title px 40..360 x 300..480), doubled with nearest so the pixels stay sharp.
		if z == 1:
			var full := img.duplicate() as Image
			full.resize(CELL.x, CELL.y, Image.INTERPOLATE_BILINEAR)
			return full
		var r := img.get_region(Rect2i(Vector2i(40, 300), CELL / 2))
		r.resize(CELL.x, CELL.y, Image.INTERPOLATE_NEAREST)
		return r
	return img.get_region(Rect2i(mid - CELL / 2, CELL))
