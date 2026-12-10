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

# --- Full mode: the atlas of game/art/army_art.gd -----------------------------------------------------
# Every unit / wall pixel below comes from AA.composite_rect (the CPU twin of AA.material()); the GPU check proves
# the two agree. Sheets: units_<ground> (every unit, all 10 frames: right-facing in team 1, left-facing in team 2),
# look_<a>_<b>_3x (two units, grass + team 1 and dirt + team 2), tints (idle frame in all 6 team colours + neutral,
# on grass and on dirt), walls / towers (every piece, team 1), fort (a walled fort with both sides, 1x + 3x).

const Defs = preload("res://sim/army/army_defs.gd")
const GPU_BG := Color("#6fae4c")        # P.GRASS[2]: opaque backdrop shared by the GPU and CPU renders
const GPU_TOL := 2                      # max channel diff (of 255) allowed between the shader and composite_rect

## The fort: S stone wall, P palisade, T tower, G open gate, g closed gate (axis from neighbours); lower case
## s / p / t = damaged (stage 1). Dirt under ',' tiles and every gate; grass elsewhere.
const FORT := [
	"................",
	"................",
	"..TSSSSTSSST....",
	"..S,,,,,,,,S....",
	"..S,,,,,,,,g,,,,",
	"..s,,,,,,,,S....",
	"..S,,,,,,,,S....",
	"..TSSSGSSSst....",
	"......,.........",
	".PPPp.,...PPPP..",
	"......,.........",
	"......,.........",
]
## Units in the fort: [id, tile x, tile y, facing, pid (-1 = neutral), anim, frame].
const FORT_UNITS := [
	["arc_turret", 8.0, 3.0, 1, 1, 0, 0], ["archer", 10.0, 3.0, 1, 1, 2, 1], ["guard", 10.0, 4.0, 1, 1, 0, 0],
	["swordsman", 5.0, 4.0, 1, 1, 1, 1], ["militia", 4.0, 5.0, 1, 1, 1, 3], ["medic", 7.0, 5.0, -1, 1, 0, 1],
	["rifleman", 10.0, 5.0, 1, 1, 2, 2], ["gun_turret", 9.0, 6.0, 1, 1, 2, 0], ["rider", 6.0, 8.2, 1, 1, 1, 2],
	["bandit_archer", 14.0, 2.4, -1, -1, 2, 1], ["bandit_thug", 12.6, 4.0, -1, -1, 2, 2],
	["bandit_boss", 14.2, 5.0, -1, -1, 0, 0], ["bandit_sapper", 12.4, 6.0, -1, -1, 2, 0],
	["bandit_thug", 13.0, 7.3, 0, -1, 3, 0], ["bandit_rider", 14.0, 8.3, -1, -1, 1, 1],
	["brute", 12.5, 10.4, -1, -1, 1, 0], ["swarmer", 9.6, 10.8, -1, -1, 1, 1], ["swarmer", 10.5, 11.3, -1, -1, 1, 3],
	["swarmer", 11.2, 10.6, -1, -1, 2, 0],
]

var AA                                  # game/art/army_art.gd, loaded at run time so a failed compile is reported
var _comp := {}                         # tint -> composite of the whole detail half (Image)

func _full() -> void:
	AA = load("res://game/art/army_art.gd")
	if AA == null or not (AA as GDScript).can_instantiate():
		_err("army_art.gd did not compile")
		_done()
		return
	var t0 := Time.get_ticks_msec()
	var atlas: Image = AA.image()
	print("ARMY ART atlas %dx%d built in %.0f ms, digest %s, walls baked: %s" % [atlas.get_width(),
		atlas.get_height(), float(AA.build_ms), Px.digest(atlas), str(AA.walls_baked())])
	var n: int = AA.SPRITES
	for s in n:
		print("ARMY ART sprite %d %s <- %s" % [s, _uid(s), str(AA.baked_from(s))])
	_unit_sheets()
	_look_sheets()
	_tint_sheets()
	if AA.walls_baked():
		_wall_sheets()
		_fort()
	else:
		_err("walls not baked (game/art/recipes/army_walls.gd missing or broken)")
	print("ARMY ART sheets ms: %d" % (Time.get_ticks_msec() - t0))
	await _gpu_check()
	_done()

static func _uid(s: int) -> String:
	return String(Defs.UNITS[s].id)

## Composite of the whole detail half for one tint (cached; atlas coordinates == image coordinates).
func _comp_of(tint: Color) -> Image:
	if not _comp.has(tint):
		var hw: int = AA.HW
		var sz: Vector2i = AA.SIZE
		_comp[tint] = AA.composite_rect(Rect2(0, 0, hw, sz.y), tint)
	var im: Image = _comp[tint]
	return im

## All 10 frames of sprite `kind` (anim order) left to right from (x0, y0) at a 50 px pitch.
func _frames_row(dst: Image, comp: Image, kind: int, facing: int, x0: int, y0: int) -> void:
	var c := 0
	for a in 4:
		var cnt: int = AA.frame_count(a)
		for i in cnt:
			var r: Rect2 = AA.frame_rect(kind, a, i, facing)
			dst.blend_rect(comp, Rect2i(r), Vector2i(x0 + c * 50, y0))
			c += 1

func _save2(im: Image, name: String) -> void:
	_save(im, name + "_1x")
	_save(Px.scaled(im, 3), name + "_3x")

func _unit_sheets() -> void:
	var ca := _comp_of(AA.team_tint(1))
	var cb := _comp_of(AA.team_tint(2))
	var n: int = AA.SPRITES
	for dirt: bool in [false, true]:
		var sheet := _ground(1020, n * 52 + 4, dirt)
		for s in n:
			_frames_row(sheet, ca, s, 1, 2, 2 + s * 52)
			_frames_row(sheet, cb, s, -1, 522, 2 + s * 52)
		_save2(sheet, "units_%s" % ("dirt" if dirt else "grass"))

func _look_sheets() -> void:
	var ca := _comp_of(AA.team_tint(1))
	var cb := _comp_of(AA.team_tint(2))
	var n: int = AA.SPRITES
	for s in range(0, n, 2):
		var sheet := Image.create(504, 212, false, Image.FORMAT_RGBA8)
		for row in 4:
			var kind: int = mini(s + (row >> 1), n - 1)
			var dirt := (row & 1) == 1
			sheet.blit_rect(_ground(504, 52, dirt), Rect2i(0, 0, 504, 52), Vector2i(0, row * 52 + 2))
			_frames_row(sheet, cb if dirt else ca, kind, -1 if dirt else 1, 2, 4 + row * 52)
		_save(Px.scaled(sheet, 3), "look_%s_%s_3x" % [_uid(s), _uid(mini(s + 1, n - 1))])

func _tint_sheets() -> void:
	var n: int = AA.SPRITES
	var sheet := Image.create(724, n * 52 + 4, false, Image.FORMAT_RGBA8)
	sheet.blit_rect(_ground(362, n * 52 + 4, false), Rect2i(0, 0, 362, n * 52 + 4), Vector2i.ZERO)
	sheet.blit_rect(_ground(362, n * 52 + 4, true), Rect2i(0, 0, 362, n * 52 + 4), Vector2i(362, 0))
	for s in n:
		var r: Rect2 = AA.frame_rect(s, 0, 0, 1)
		for p in 7:
			var c: Image = AA.composite_rect(r, AA.team_tint(p if p < 6 else -1))
			for half in 2:
				sheet.blend_rect(c, Rect2i(0, 0, 48, 48), Vector2i(half * 362 + 6 + p * 50, 2 + s * 52))
	_save(sheet, "tints_1x")
	var h := (n / 2) * 52 + 4
	_save(Px.scaled(sheet.get_region(Rect2i(0, 0, 724, h)), 3), "tints_a_3x")
	_save(Px.scaled(sheet.get_region(Rect2i(0, (n / 2) * 52, 724, h)), 3), "tints_b_3x")

func _wall_sheets() -> void:
	var ca := _comp_of(AA.team_tint(1))
	var hw: int = AA.HW
	var sz: Vector2i = AA.SIZE
	var top: int = AA.UNITS_H
	var gate_y: int = AA.GATE_Y
	var sheet := _ground(hw + 4, sz.y - top + 4, false)
	sheet.blend_rect(ca, Rect2i(0, top, hw, sz.y - top), Vector2i(2, 2))
	_save(sheet, "walls_all_1x")
	_save(Px.scaled(sheet.get_region(Rect2i(0, 0, hw + 4, gate_y - top + 2)), 3), "walls_3x")
	_save(Px.scaled(sheet.get_region(Rect2i(0, gate_y - top, hw + 4, sz.y - gate_y + 4)), 3), "towers_gates_3x")

static func _fort_cell(x: int, y: int) -> String:
	if y < 0 or y >= FORT.size():
		return "."
	var row: String = FORT[y]
	return row[x] if x >= 0 and x < row.length() else "."

static func _is_piece(ch: String) -> bool:
	return "SsPpTtGg".contains(ch)

func _fort() -> void:
	var w: int = String(FORT[0]).length() * 32
	var h: int = FORT.size() * 32
	var im := _ground(w, h, false)
	var dirt := _ground(w, h, true)
	var draws: Array = []    # [ground y, x, comp, rect, dest]
	var own := _comp_of(AA.team_tint(1))
	var wo: Vector2 = AA.WALL_ORIGIN
	var to: Vector2 = AA.TOWER_ORIGIN
	for y in FORT.size():
		for x in String(FORT[y]).length():
			var ch := _fort_cell(x, y)
			if ch == "," or "Gg".contains(ch):
				im.blit_rect(dirt, Rect2i(x * 32, y * 32, 32, 32), Vector2i(x * 32, y * 32))
			if not _is_piece(ch):
				continue
			var mask := 0
			if _is_piece(_fort_cell(x, y - 1)): mask |= 1
			if _is_piece(_fort_cell(x + 1, y)): mask |= 2
			if _is_piece(_fort_cell(x, y + 1)): mask |= 4
			if _is_piece(_fort_cell(x - 1, y)): mask |= 8
			var stage := 1 if ch == ch.to_lower() and not "Gg".contains(ch) else 0
			var r: Rect2
			var o := wo
			if "Tt".contains(ch):
				r = AA.tower_rect(mask, stage)
				o = to
			elif "Gg".contains(ch):
				r = AA.gate_rect(0 if (mask & 10) != 0 else 1, ch == "G")
			else:
				r = AA.wall_rect(AA.wall_kind("palisade" if "Pp".contains(ch) else "stone_wall"), mask, stage)
			var c := Vector2(x * 32 + 16, y * 32 + 16)
			draws.append([c.y, c.x, own, r, Vector2i(c - o)])
	var uo: Vector2 = AA.UNIT_ORIGIN
	for u: Array in FORT_UNITS:
		var kind: int = AA.sprite_index(String(u[0]))
		var c := Vector2(float(u[1]) * 32.0 + 16.0, float(u[2]) * 32.0 + 16.0).round()
		var r: Rect2 = AA.frame_rect(kind, int(u[5]), int(u[6]), int(u[3]))
		draws.append([c.y + 0.5, c.x, _comp_of(AA.team_tint(int(u[4]))), r, Vector2i(c - uo)])
	draws.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	for d: Array in draws:
		var src: Image = d[2]
		im.blend_rect(src, Rect2i(d[3]), d[4])
	_save2(im, "fort")

## The team shader on screen (SubViewport, Sprite2D + AA.texture() + AA.material(), modulate = tint) against the
## CPU composite over the same backdrop. Every sprite's idle frame (team 1, right) and attack frame (neutral, left),
## plus a run of wall / gate / tower pieces in team 2.
func _gpu_check() -> void:
	var items: Array = []    # [rect, tint, dest]
	var n: int = AA.SPRITES
	for s in n:
		items.append([AA.frame_rect(s, 0, 0, 1), AA.team_tint(1), Vector2i(2 + s * 50, 2)])
		items.append([AA.frame_rect(s, 2, 1, -1), AA.team_tint(-1), Vector2i(2 + s * 50, 52)])
	if AA.walls_baked():
		for m in 16:
			items.append([AA.wall_rect(m & 1, m, m >> 3), AA.team_tint(2), Vector2i(2 + m * 34, 104)])
			items.append([AA.tower_rect(m, m & 1), AA.team_tint(2), Vector2i(2 + m * 34, 164)])
		for g in 4:
			items.append([AA.gate_rect(g >> 1, (g & 1) == 1), AA.team_tint(2), Vector2i(548 + g * 34, 104)])
	var size := Vector2i(n * 50 + 4, 248)
	var sv := SubViewport.new()
	sv.size = size
	sv.transparent_bg = false
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	sv.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	var bg := ColorRect.new()
	bg.color = GPU_BG
	bg.size = Vector2(size)
	sv.add_child(bg)
	var tex: Texture2D = AA.texture()
	var mat: ShaderMaterial = AA.material()
	for it: Array in items:
		var sp := Sprite2D.new()
		sp.texture = tex
		sp.material = mat
		sp.centered = false
		sp.region_enabled = true
		sp.region_rect = it[0]
		sp.modulate = it[1]
		sp.position = Vector2(it[2])
		sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		sv.add_child(sp)
	root.add_child(sv)
	for f in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var gpu := sv.get_texture().get_image()
	gpu.convert(Image.FORMAT_RGBA8)
	var cpu := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	cpu.fill(GPU_BG)
	for it: Array in items:
		var c: Image = AA.composite_rect(it[0], it[1])
		cpu.blend_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), it[2])
	var gd := gpu.get_data()
	var cd := cpu.get_data()
	var worst := 0
	var bad := 0
	var first := ""
	for k in range(0, mini(gd.size(), cd.size()), 4):
		var dm := maxi(maxi(absi(gd[k] - cd[k]), absi(gd[k + 1] - cd[k + 1])), absi(gd[k + 2] - cd[k + 2]))
		worst = maxi(worst, dm)
		if dm > GPU_TOL:
			bad += 1
			if first == "":
				var px := (k / 4) % size.x
				var py := (k / 4) / size.x
				first = " first at (%d,%d) gpu %s cpu %s" % [px, py, gpu.get_pixel(px, py).to_html(), cpu.get_pixel(px, py).to_html()]
	print("ARMY ART gpu check: %d sprites, %dx%d px, max diff %d/255, over %d: %d px%s" % [items.size(), size.x,
		size.y, worst, GPU_TOL, bad, first])
	if gpu.get_size() != size:
		_err("gpu capture is %s, want %s" % [gpu.get_size(), size])
	elif bad > 0:
		_err("gpu shader and composite_rect differ in %d px (max %d/255)" % [bad, worst])
	_save(Px.scaled(gpu, 2), "gpu_check_gpu_2x")
	_save(Px.scaled(cpu, 2), "gpu_check_cpu_2x")
	sv.queue_free()
