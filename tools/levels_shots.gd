extends SceneTree
## v0.2.4 LV-E screenshots through the real GPU path: the level sprites from the lazy level atlas, the real night grade
## (game/art/grade.gd + grade.gdshader, KEYED lights on), the real tall fade shader and cut, the real scaffold. Needs a
## display (cloud: xvfb + opengl3, tools/cloud_levels_shots.sh):
##   <godot> --path . --rendering-driver opengl3 -s tools/levels_shots.gd -- --out=DIR
## Writes into DIR:
##   sheet_day_1x.png / sheet_night_1x.png      every (family, level) look as the game draws it, one row per family
##   fam_<family>_<day|night>_2x.png             the same, one family per image at 2x (for reading)
##   fade_2x.png                                 a colonist behind an L6 tower: no fade (hidden) | faded | cut away
##   upgrade_<day|night>_2x.png                  scaffolds mid-upgrade (L2->L3, L3->L4 crane, L4->L5, L6->L7, then two
##                                               econ expansions "eup": glassworks L2->L3, steel mill L5->L6) + the
##                                               finish puff
## Prints "SHOTS wrote N" at the end (and "SHOTS FAIL ..." for anything that could not be drawn).

const Art = preload("res://game/art/art.gd")
const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
const LevelsView = preload("res://game/levels_view.gd")
const TallFade = preload("res://game/tall_fade.gd")
const Grade = preload("res://game/art/grade.gd")
const Levels = preload("res://sim/levels.gd")
const P = preload("res://game/art/palette.gd")
const TPX := 32
const GAP := 14            # px between sprites
const FRONT := 22          # ground in front of the foot (label space)
const SHEET_W := 2400

var out_dir := "user://lv_shots"
var only_fam := ""         # --fam=works: only that family, one sheet per kind (its levels side by side)
var art
var wrote := 0
var fails: Array = []

class Board extends Node2D:
	var size := Vector2(100, 100)
	var pads: Array = []       # [foot Vector2, width px]
	var labels: Array = []     # [pos Vector2, text, colour]

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), P.GRASS[1])
		for y in range(0, int(size.y), 9):          # cel-banded grass rows, no gradient
			draw_rect(Rect2(0, y, size.x, 1), P.GRASS[2] if (y / 9) % 2 == 0 else P.GRASS[0])
		for p in pads:
			var f: Vector2 = p[0]
			var w: float = p[1]
			draw_rect(Rect2(f.x - w * 0.5 - 4, f.y - 6, w + 8, 14), P.DIRT[2])
			draw_rect(Rect2(f.x - w * 0.5 - 4, f.y + 7, w + 8, 1), P.DIRT[1])
		var font := ThemeDB.fallback_font
		for l in labels:
			draw_string(font, l[0], String(l[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, l[2])

class FakeView extends Node2D:
	var art

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_dir = a.substr(6)
		elif a.begins_with("--fam="):
			only_fam = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run()

func _run() -> void:
	await process_frame
	var t0 := Time.get_ticks_msec()
	art = Art.build(Art.ART_SEED, true)
	var la := LevelsAtlas.new(art)
	art.levels = la
	var fams := _families()
	for fam: String in fams:
		for it: Array in fams[fam]:
			if String(it[2]).begins_with("lv/"):
				la.request(String(it[2]))
	la.flush()
	print("SHOTS art + %d level sprites in %d ms, atlas %s" % [la.adopted, Time.get_ticks_msec() - t0,
		art.atlas.get_size() if art.atlas != null else Vector2.ZERO])
	if only_fam != "":
		var by_kind := {}
		for it: Array in fams.get(only_fam, []):
			if not by_kind.has(it[1]):
				by_kind[it[1]] = []
			by_kind[it[1]].append(it)
		for night in [false, true]:
			for kind: String in by_kind:
				await _sheet(by_kind, [kind], 2.0, night, "kind_%s_%s_2x" % [kind, "night" if night else "day"])
		_done()
		return
	for night in [false, true]:
		var tag := "night" if night else "day"
		await _sheet(fams, fams.keys(), 1.0, night, "sheet_%s_1x" % tag)
		for fam: String in fams:
			await _sheet(fams, [fam], 2.0, night, "fam_%s_%s_2x" % [fam, tag])
		await _upgrade(night, "upgrade_%s_2x" % tag)
	await _fade("fade_2x")
	_done()

func _done() -> void:
	for f in fails:
		print("SHOTS FAIL %s" % f)
	print("SHOTS wrote %d (%d fails)" % [wrote, fails.size()])
	quit(0 if fails.is_empty() else 1)

## family -> [[level, kind, sprite name]], one entry per distinct sprite, level order.
func _families() -> Dictionary:
	var out := {}
	var seen := {}
	var kinds: Array = Levels.FAMILY.keys()
	kinds.sort()
	for kind: String in kinds:
		var fam := Levels.family(kind)
		for l in range(Levels.min_level(kind), Levels.max_level(kind) + 1):
			var n := LevelsAtlas.wanted(fam, l, kind)
			if seen.has(n):
				continue
			seen[n] = true
			if not out.has(fam):
				out[fam] = []
			out[fam].append([l, kind, n])
	for fam: String in out:
		out[fam].sort_custom(_by_level)
	return out

func _by_level(a: Array, b: Array) -> bool:
	return int(a[0]) < int(b[0]) or (int(a[0]) == int(b[0]) and String(a[1]) < String(b[1]))

func _viewport(px: Vector2i, zoom: float) -> SubViewport:
	var sv := SubViewport.new()
	sv.size = px
	sv.transparent_bg = false
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	sv.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	sv.snap_2d_transforms_to_pixel = true
	sv.canvas_transform = Transform2D(0.0, Vector2(zoom, zoom), 0.0, Vector2.ZERO)
	root.add_child(sv)
	return sv

func _night(sv: SubViewport) -> void:
	var g := Grade.new()
	g.day_time = 0.0
	g.keyed_on = true
	sv.add_child(g)

func _grab(sv: SubViewport, name: String) -> void:
	for i in 4:
		await RenderingServer.frame_post_draw
	var im := sv.get_texture().get_image()
	if im == null or im.is_empty():
		fails.append("%s: empty capture" % name)
	else:
		var path := out_dir.path_join(name + ".png")
		var err := im.save_png(path)
		if err != OK:
			fails.append("%s: save error %d" % [name, err])
		else:
			wrote += 1
			print("SHOTS %s %dx%d" % [path, im.get_width(), im.get_height()])
	sv.queue_free()
	await process_frame

func _sprite(name: String) -> Sprite2D:
	if not art.has(name):
		fails.append("no sprite %s" % name)
		return null
	return art.make_sprite(name)

## One sheet: the families in `which`, each starting a new row, flowing left to right, wrapping at the sheet width.
func _sheet(fams: Dictionary, which: Array, zoom: float, night: bool, name: String) -> void:
	var w_log := float(SHEET_W) / zoom if which.size() > 1 else 1100.0
	var board := Board.new()
	var places: Array = []     # [foot, name, label]
	var y := 8.0
	for fam: String in which:
		var items: Array = fams[fam]
		var up := 0
		for it: Array in items:
			if art.has(String(it[2])):
				up = maxi(up, art.origin(String(it[2])).y)
		board.labels.append([Vector2(6, y + 11), fam, P.INK])
		var x := 6.0
		var foot_y := y + 14.0 + float(up)
		for it: Array in items:
			var n := String(it[2])
			if not art.has(n):
				fails.append("no sprite %s" % n)
				continue
			var im: Image = art.images.get(n)
			var iw := float(im.get_width()) if im != null else 96.0
			var lab := "L%d %s" % [int(it[0]), String(it[1]).substr(0, 12)]
			var sw := maxf(iw, float(lab.length()) * 5.5 + 4.0)     # a narrow sprite (wind) never overlaps its neighbour's label
			if x + sw > w_log - 6.0 and x > 6.0:
				x = 6.0
				y = foot_y + FRONT
				foot_y = y + 14.0 + float(up)
			var o: Vector2i = art.origin(n)
			var foot := Vector2(x + float(o.x), foot_y)
			places.append([foot, n])
			board.pads.append([foot, minf(iw, 3.0 * TPX)])
			board.labels.append([Vector2(x, foot_y + 19), lab, P.INK])
			x += sw + GAP
		y = foot_y + FRONT + 6.0
	board.size = Vector2(w_log, y + 4.0)
	var sv := _viewport(Vector2i(int(ceil(w_log * zoom)), int(ceil(board.size.y * zoom))), zoom)
	sv.add_child(board)
	for p: Array in places:
		var s: Sprite2D = art.make_sprite(String(p[1]))
		s.position = p[0]
		sv.add_child(s)
	if night:
		_night(sv)
	await _grab(sv, name)

## A colonist behind an L6 tower, three ways: no fade (the colonist is hidden), faded (the real tall_fade shader at
## full amount with the colonist's fade point), cut away (TallFade._cut: the tower cut to TALL px with its lid).
func _fade(name: String) -> void:
	var tower := "lv/homes_6"
	if not art.has(tower):
		fails.append("fade: no %s" % tower)
		return
	var zoom := 2.0
	var o: Vector2i = art.origin(tower)
	var pw := 200.0
	var top := float(o.y) + 30.0
	var board := Board.new()
	board.size = Vector2(pw * 3.0, top + 40.0)
	var sv := _viewport(Vector2i(int(board.size.x * zoom), int(board.size.y * zoom)), zoom)
	sv.add_child(board)
	var titles := ["no fade (hidden)", "faded", "cut away"]
	var fv := FakeView.new()
	fv.art = art
	var tf = TallFade.new()
	for i in 3:
		var foot := Vector2(pw * i + pw * 0.5, top)
		board.pads.append([foot, 3.0 * TPX])
		board.labels.append([Vector2(pw * i + 8, 14), titles[i], P.INK])
		var who := Vector2(foot.x + 6.0, foot.y - 40.0)       # behind the tower: its foot higher on screen
		var c := _sprite("colonist/idle#0")
		if c != null:
			c.position = who
			sv.add_child(c)
		var h: Sprite2D = null
		if art.has("hero/idle#0"):
			h = _sprite("hero/idle#0")
		if h != null:
			h.position = Vector2(foot.x - 22.0, foot.y - 58.0)
			sv.add_child(h)
		var s: Sprite2D = art.make_sprite(tower)
		s.position = foot
		sv.add_child(s)
		if i == 1:
			var m := ShaderMaterial.new()
			m.shader = TallFade.SHADER
			m.set_shader_parameter("amount", 1.0)
			var pts := PackedVector4Array()
			pts.append(Vector4(who.x, who.y, 10.0, 13.0))
			if h != null:
				pts.append(Vector4(h.position.x, h.position.y, 11.0, 15.0))
			pts.resize(TallFade.MAX_PTS)
			m.set_shader_parameter("pts", pts)
			m.set_shader_parameter("n", 2 if h != null else 1)
			s.material = m
		elif i == 2:
			var e := {"key": tower, "cut": null, "dp": 3 * TPX}
			tf._cut(fv, e, s, true)
			if e.cut == null:
				fails.append("fade: the cut did not cut %s" % tower)
	await _grab(sv, name)
	tf.free()
	fv.free()

## Scaffolds mid-upgrade as levels_view draws them (child of the old level's sprite, sized to the target's height).
## A home's colonist upgrade to level `to`, `f` of the way (the "up" / "up_prog" keys the sim sets).
func _up(to: int, f: float) -> Dictionary:
	return {"kind": "house", "up": to, "up_prog": int(f * float(maxi(1, Levels.step_work("house", to)) * 100))}

func _upgrade(night: bool, name: String) -> void:
	# [current sprite, target sprite, target level, the building's upgrade keys (LevelsView.up_to / up_done read them)]
	var cases := [["building/house", "building/stone_house", 2, _up(2, 0.40)],
		["lv/homes_3", "lv/homes_4", 4, _up(4, 0.30)],
		["lv/homes_4", "lv/homes_5", 5, _up(5, 0.70)],
		["lv/homes_6", "lv/homes_7", 7, _up(7, 0.20)],
		["lv/works_2:glassworks", "lv/works_3:glassworks", 3, {"kind": "glassworks", "eup": 3}],
		["lv/works_5:steel_mill", "lv/works_6:steel_mill", 6, {"kind": "steel_mill", "eup": 6}],
		["lv/homes_5", "", 5, {}]]
	var zoom := 2.0
	var pw := 170.0
	var up := 0
	for c: Array in cases:
		for n in [String(c[0]), String(c[1])]:
			if n != "" and art.has(n):
				up = maxi(up, art.origin(n).y)
	var top := float(up) + 72.0                     # the crane mast stands 30 px over the scaffold, its jib a few more
	var board := Board.new()
	board.size = Vector2(pw * cases.size(), top + 40.0)
	var sv := _viewport(Vector2i(int(board.size.x * zoom), int(board.size.y * zoom)), zoom)
	sv.add_child(board)
	var fx := LevelsView.FxLayer.new()
	for i in cases.size():
		var c: Array = cases[i]
		var foot := Vector2(pw * i + pw * 0.5, top)
		board.pads.append([foot, 3.0 * TPX])
		var s := _sprite(String(c[0]))
		if s == null:
			continue
		s.position = foot
		sv.add_child(s)
		if String(c[1]) == "":
			board.labels.append([Vector2(pw * i + 6, 14), "done: dust puff", P.INK])
			fx.puffs.append([foot, 3 * TPX, 0.18])
			continue
		var b: Dictionary = c[3]
		var done := LevelsView.up_done(b)
		board.labels.append([Vector2(pw * i + 6, 14), "%s L%d  %d%%" % ["econ to" if b.has("eup") else "to",
			LevelsView.up_to(b), int(done * 100.0)], P.INK])
		var sc := LevelsView.Scaffold.new()
		sc.w = 3 * TPX
		sc.d = 3 * TPX
		sc.crane = LevelsView.up_to(b) >= 4
		sc.want = String(c[1])
		sc.th = art.origin(String(c[1])).y - 2 if art.has(String(c[1])) else 64
		sc.sized = true
		sc.lifts = int(done * float(sc.th) / float(LevelsView.Scaffold.LIFT))
		s.add_child(sc)
	sv.add_child(fx)
	if night:
		_night(sv)
	await _grab(sv, name)
