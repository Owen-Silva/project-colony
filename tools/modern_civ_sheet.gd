extends SceneTree
## v0.2.3 lane v023-art-civ contact sheets + in-game shots: the town's modern looks (game/art/recipes/modern_civ.gd
## ".m" sprites of shelter / house / stone_house / school / university / clinic) and the modern defences
## (game/art/recipes/army_walls.gd concrete_wall, bunker, mg_nest, at_gun, landmine).
## Sheet mode (headless, Image ops only):
##   <godot> --headless --path . -s tools/modern_civ_sheet.gd -- --out=shots/modern_civ
##   civ_1x.png            the six kinds at 1x, four rows: day base, day modern, night base, night modern
##                         (left marker: green, teal, blue, plum)
##   civ_3x_<kind>.png     one kind at 3x, 2 x 2: day base | day modern / night base | night modern
##   defences_<day|night>_<1x|3x>.png   bunker, mg_nest, at_gun, landmine, concrete_wall E-W / N-S / post / cross;
##                         rows stage 0 blue, stage 1 blue, stage 0 red, stage 1 red (KEY ramp tinted on the CPU)
##   field_<day|night>_<1x|3x>.png      a 10 x 6 defence line: concrete run with a breach, bunkers, MG nests, AT guns,
##                         a minefield in front
##   Night = a CPU copy of game/art/grade.gdshader at full dark (night grade, night_overlay.LIT light pools, the
##   art.windows glass glowing with its halo), same as tools/modern_ind_sheet.gd.
##   Prints "MODCIV sheet: <file> WxH" per file and "MODCIV sheets: N files, kinds K, missing [..], build ms B".
## Town mode (WINDOWED, needs a renderer):
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/modern_civ_sheet.gd --no-title -- \
##       --town --out=shots/modern_civ
##   runs main.tscn (the --no-title boot world), switches the jobs system on, unlocks the modern tree, places a town of
##   finished homes, a school, a university and a clinic (DevCity._spot), then a defence line (Walls.place + mines) next
##   to it, then a dense district of DENSE more homes west of the town (the MAX_WINDOWS check); saves
##   town_<day|night>_<1x|2x>.png, defence_<day|night>_<1x|2x>.png and dense_<night|day>_1x.png. Prints
##   "MODCIV town: ...", "MODCIV defence: ...", "MODCIV dense: ...", "MODCIV shot: <file> ... age A windows W/24
##   on screen S glowing G in B boxes (U us)" (S = lit buildings on screen, G = those inside a box the night overlay
##   sends, B = boxes sent, <= MAX_WINDOWS; U = night_overlay._windows time)
##   and "MODCIV town shots: N errors: E".
## Tools only: not part of the game or the suite (cloud: tools/cloud_modern_civ.sh).

const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")
const Defs = preload("res://sim/defs.gd")
const TER = Defs.Terrain
const NIGHT := "res://game/night_overlay.gd"
const WALLS_ART := "res://game/art/recipes/army_walls.gd"
const DEVCITY := "res://sim/dev_city.gd"
const KINDS := ["shelter", "house", "stone_house", "school", "university", "clinic"]
const PAD := 16
const TOP := 8
const GAP := 16
const BG := Color("#6fae4c")
const SHEET_BG := Color("#2a2536")
const ROW_MARK := [Color("#6fae4c"), Color("#4fb0a6"), Color("#2c3550"), Color("#5a3a66")]
const NIGHT_COL := Color(0.29, 0.35, 0.60)
const WIN_TOL := 0.07
const TINTS := [Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25)]
## The town, biggest first (DevCity._spot keeps a 1-tile lane round each).
const TOWN := ["university", "stone_house", "stone_house", "school", "clinic", "stone_house", "house", "house", "house",
	"house", "house", "house", "shelter", "shelter", "house", "stone_house"]

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("MODCIV error: %s:%d: %s" % [file, line, why if why != "" else code])

var out := "shots/modern_civ"
var s
var lit: Dictionary = {}
var W
var files := 0
var _cells := {}
# town
var main
var _errs := Errs.new()
var _t := 0.0
var _step := -1
var _town_c := Vector2i.ZERO
var _def_c := Vector2i.ZERO
var _dense_c := Vector2i.ZERO
var _night := false
var _shots := 0
const DSHOTS := [["town_day_1x", false, 1.0, 0], ["town_night_1x", true, 1.0, 0], ["town_day_2x", false, 2.0, 0],
	["town_night_2x", true, 2.0, 0], ["defence_day_2x", false, 2.0, 1], ["defence_night_2x", true, 2.0, 1],
	["defence_day_1x", false, 1.0, 1], ["dense_night_1x", true, 1.0, 2], ["dense_day_1x", false, 1.0, 2]]
## Extra homes for the dense district (house / stone house, both lit), placed round a dry spot west of the town.
const DENSE := 30

func _initialize() -> void:
	var town := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a == "--town":
			town = true
	DirAccess.make_dir_recursive_absolute(out)
	if town:
		OS.add_logger(_errs)
		main = load("res://main.tscn").instantiate()
		root.add_child(main)
		return
	_sheets()
	quit(0)

# --- Sheets ---------------------------------------------------------------------------------------------

func _sheets() -> void:
	s = Art.build(Art.ART_SEED, false)
	lit = load(NIGHT).get_script_constant_map().get("LIT", {})
	W = load(WALLS_ART)
	var missing: Array = []
	for k: String in KINDS:
		for n: String in ["building/" + k, "building/" + k + Art.MODERN_SUFFIX]:
			if not s.has(n):
				missing.append(n)
			else:
				print("MODCIV sprite: %s %s windows %s digest %s" % [n, s.images[n].get_size(), s.windows.get(n, Rect2i()),
					Px.digest(s.images[n])])
	# civ 1x: [night, modern] per row, every kind on one line
	var states := [[false, false], [false, true], [true, false], [true, true]]
	var sw := GAP
	var sh := GAP
	for r in states.size():
		var rw := GAP + 8
		var rh := 0
		for k: String in KINDS:
			var c: Image = _cell(k, states[r][1], states[r][0])
			rw += c.get_width() + GAP
			rh = maxi(rh, c.get_height())
		sw = maxi(sw, rw)
		sh += rh + GAP
	var sheet := Image.create_empty(sw, sh, false, Image.FORMAT_RGBA8)
	sheet.fill(SHEET_BG)
	var y := GAP
	for r in states.size():
		sheet.fill_rect(Rect2i(0, y, 8, 8), ROW_MARK[r])
		var x := GAP + 8
		var rh := 0
		for k: String in KINDS:
			var c: Image = _cell(k, states[r][1], states[r][0])
			sheet.blend_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i(x, y + 0))
			x += c.get_width() + GAP
			rh = maxi(rh, c.get_height())
		y += rh + GAP
	_save(sheet, "civ_1x.png")
	for k: String in KINDS:
		var c := [_cell(k, false, false), _cell(k, true, false), _cell(k, false, true), _cell(k, true, true)]
		var cw: int = c[0].get_width() * 3
		var ch: int = c[0].get_height() * 3
		var im := Image.create_empty(cw * 2 + GAP * 3, ch * 2 + GAP * 3, false, Image.FORMAT_RGBA8)
		im.fill(SHEET_BG)
		for i in 4:
			var sc := Px.scaled(c[i], 3)
			im.blit_rect(sc, Rect2i(Vector2i.ZERO, sc.get_size()), Vector2i(GAP + (i % 2) * (cw + GAP), GAP + (i / 2) * (ch + GAP)))
		_save(im, "civ_3x_%s.png" % k)
	_defences()
	_field()
	print("MODCIV sheets: %d files, kinds %d, missing %s, build ms %s" % [files, KINDS.size(), str(missing), str(s.ms)])

func _save(im: Image, name: String) -> void:
	var p := out.path_join(name)
	im.save_png(p)
	files += 1
	print("MODCIV sheet: %s %dx%d" % [p, im.get_width(), im.get_height()])

func _cell(kind: String, modern: bool, night: bool) -> Image:
	var key := "%s/%s/%s" % [kind, modern, night]
	if not _cells.has(key):
		_cells[key] = _make_cell(kind, modern, night)
	return _cells[key]

## One kind on a grass pad with its shadow; night = the grade copy with the kind's LIT pool and its window glass.
func _make_cell(kind: String, modern: bool, night: bool) -> Image:
	var name := "building/" + kind + (Art.MODERN_SUFFIX if modern else "")
	if not s.has(name):
		var miss := Px.img(40, 40)
		miss.fill(Color(1, 0, 1))
		return miss
	var im: Image = s.images[name]
	var o: Vector2i = s.origins[name]
	var can := Px.img(im.get_width() + PAD * 2, im.get_height() + TOP + 6)
	can.fill(BG)
	var at := Vector2i(PAD, TOP)
	var foot := at + o
	if s.has(name + ".shadow"):
		_blend(can, name + ".shadow", foot)
	can.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), at)
	if not night:
		return can
	var sz: Vector2i = Defs.bdef(kind).size
	var tl := Vector2(foot.x - sz.x * 16, foot.y - sz.y * 32 + 1)
	var lp: Array = []
	if lit.has(kind):
		var sp: Array = lit[kind]
		lp.append(Vector4(tl.x + sp[3].x * 32.0, tl.y + sp[3].y * 32.0, sp[0] * 32.0, sp[1]))
	var win := Rect2i()
	if s.windows.has(name):
		var r: Rect2i = s.windows[name]
		win = Rect2i(foot + r.position, r.size)
	return _grade(can, lp, win)

func _blend(can: Image, n: String, foot: Vector2i) -> void:
	var im: Image = s.images[n]
	can.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), foot - s.origins[n])

## grade.gdshader fragment() at darkness 1 (warm grade and vignette left out), copied from tools/modern_ind_sheet.gd.
func _grade(src: Image, lights: Array, win: Rect2i) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var dst := Px.img(w, h)
	var gmask := PackedFloat32Array()
	gmask.resize(w * h)
	var reach := 4
	var wr := win.grow(reach) if win.size.x > 0 else Rect2i()
	if wr.size.x > 0:
		for yy in range(maxi(0, wr.position.y), mini(h, wr.end.y)):
			for xx in range(maxi(0, wr.position.x), mini(w, wr.end.x)):
				gmask[yy * w + xx] = _glass(src.get_pixel(xx, yy))
	var lc := P.GLOW
	for yy in h:
		for xx in w:
			var c := src.get_pixel(xx, yy)
			var lt := 0.0
			for L: Vector4 in lights:
				var d := Vector2(xx - L.x, yy - L.y).length() / L.z
				var a := clampf(1.0 - d, 0.0, 1.0)
				lt += a * a * L.w
			lt = clampf(lt, 0.0, 1.0)
			var emis := 0.0
			var halo := 0.0
			if wr.size.x > 0 and wr.has_point(Vector2i(xx, yy)):
				emis = gmask[yy * w + xx]
				if emis < 0.5:
					var n := 0.0
					for k in 8:
						var ang := k * 0.785398
						var rr := 2.0 if k % 2 == 0 else 4.0
						var tx := xx + roundi(cos(ang) * rr)
						var ty := yy + roundi(sin(ang) * rr)
						if tx >= 0 and ty >= 0 and tx < w and ty < h:
							n += gmask[ty * w + tx] * (1.0 if k % 2 == 0 else 0.6)
					halo = clampf(n / 4.0, 0.0, 1.0)
			var dk := (1.0 - 0.92 * lt) * (1.0 - emis) * (1.0 - 0.45 * halo)
			var gl := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			var nr := lerpf(gl, c.r, 0.5) * NIGHT_COL.r * 1.25
			var ng := lerpf(gl, c.g, 0.5) * NIGHT_COL.g * 1.25
			var nb := lerpf(gl, c.b, 0.5) * NIGHT_COL.b * 1.25
			var r := lerpf(c.r, nr, dk) + lc.r * lt * lt * 0.48
			var g := lerpf(c.g, ng, dk) + lc.g * lt * lt * 0.48
			var b := lerpf(c.b, nb, dk) + lc.b * lt * lt * 0.48
			r = lerpf(r, c.r * 1.18 + lc.r * 0.2, emis) + lc.r * halo * 0.4
			g = lerpf(g, c.g * 1.10 + lc.g * 0.2, emis) + lc.g * halo * 0.4
			b = lerpf(b, c.b * 0.96 + lc.b * 0.2, emis) + lc.b * halo * 0.4
			dst.set_pixel(xx, yy, Color(minf(r, 1.0), minf(g, 1.0), minf(b, 1.0), c.a))
	return dst

## grade.gdshader glass(): how much a colour looks like lit window glass (FIRE[2..4] chromaticity).
static func _glass(c: Color) -> float:
	if c.a < 0.5:
		return 0.0
	var keys := [Color(0.949, 0.525, 0.180), Color(1.0, 0.788, 0.290), Color(1.0, 0.953, 0.722)]
	var n := Vector3(c.r, c.g, c.b) / maxf(c.r, 0.05)
	var d := 9.0
	for k: Color in keys:
		d = minf(d, n.distance_to(Vector3(k.r, k.g, k.b) / k.r))
	return (1.0 - smoothstep(WIN_TOL * 0.6, WIN_TOL, d)) * smoothstep(0.30, 0.55, c.r)

# --- Defences -------------------------------------------------------------------------------------------

## KEY -> team colour (the army shader's job in the game).
func _tint(im: Image, tint: Color) -> Image:
	var o := im.duplicate() as Image
	var ramp := [tint * 0.45, tint * 0.72, tint, tint.lerp(P.WHITE, 0.38)]
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a < 0.5 or c.r8 != 255 or c.g8 != 0:
				continue
			var k := [200, 210, 220, 230].find(c.b8)
			if k < 0:
				continue
			var t: Color = ramp[k]
			t.a = 1.0
			o.set_pixel(x, y, t)
	return o

func _save_dn(im: Image, stem: String, big: int) -> void:
	var n := _grade(im, [], Rect2i())
	_save(im, stem % "day" + "_1x.png")
	_save(n, stem % "night" + "_1x.png")
	_save(Px.scaled(im, big), stem % "day" + "_%dx.png" % big)
	_save(Px.scaled(n, big), stem % "night" + "_%dx.png" % big)

func _defences() -> void:
	var cols: Array = []
	for k: String in W.DEFENCE_KINDS:
		cols.append(["def", k, 0])
	for m: int in [10, 5, 0, 15]:
		cols.append(["wall", "concrete_wall", m])
	var cw := 44
	var rh := 64
	var im := Px.img(cols.size() * cw + 8, 4 * rh + 8)
	im.fill(BG)
	for row in 4:
		var st := row % 2
		var tint: Color = TINTS[row / 2]
		for i in cols.size():
			var c: Array = cols[i]
			var piece: Image = W.defence(c[1], st) if c[0] == "def" else W.wall(c[1], c[2], st)
			Px.paste(im, _tint(piece, tint), 8 + i * cw + 4, 4 + row * rh + 4)
	_save_dn(im, "defences_%s", 3)

## A 10 x 6 field like tools/army_walls_v021_shots.gd _field (concrete run with a breach, bunkers, MG nests, AT guns,
## a minefield in front), blue team.
func _field() -> void:
	var grid := {}
	for x in range(0, 10):
		if x != 6:
			grid[Vector2i(x, 2)] = ["wall", "concrete_wall", 1 if x == 3 else 0]
	grid[Vector2i(2, 1)] = ["def", "bunker", 0]
	grid[Vector2i(5, 1)] = ["def", "mg_nest", 0]
	grid[Vector2i(8, 1)] = ["def", "at_gun", 0]
	grid[Vector2i(1, 0)] = ["def", "bunker", 1]
	grid[Vector2i(7, 0)] = ["def", "mg_nest", 1]
	grid[Vector2i(4, 0)] = ["def", "at_gun", 1]
	for p: Vector2i in [Vector2i(1, 4), Vector2i(3, 4), Vector2i(5, 5), Vector2i(7, 4), Vector2i(8, 5)]:
		grid[p] = ["def", "landmine", 0]
	grid[Vector2i(4, 5)] = ["def", "landmine", 1]
	var top := 32
	var im := Px.img(10 * 32, 6 * 32 + top)
	im.fill(BG)
	for ty in 6:
		for tx in 10:
			var c := Vector2i(tx, ty)
			if not grid.has(c):
				continue
			var g: Array = grid[c]
			var piece: Image
			if g[0] == "wall":
				var mask := 0
				for i in 4:
					var dv: Vector2i = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)][i]
					if grid.has(c + dv) and grid[c + dv][0] == "wall":
						mask |= 1 << i
				piece = W.wall(g[1], mask, g[2])
			else:
				piece = W.defence(g[1], g[2])
			Px.paste(im, _tint(piece, TINTS[0]), tx * 32 + 16 - W.WALL_ORIGIN.x, top + ty * 32 + 16 - W.WALL_ORIGIN.y)
	_save_dn(im, "field_%s", 3)

# --- Town + defence line (windowed) ---------------------------------------------------------------------

func _process(d: float) -> bool:
	if main == null:
		return false
	_t += d
	if _step >= 0:
		_hold()
	if _step == -1 and _t > 3.0:
		_place()
		_go(0)
	elif _step >= 0 and _t > 2.5:
		var sh: Array = DSHOTS[_step]
		var img: Image = root.get_texture().get_image()
		var p := out.path_join(String(sh[0]) + ".png")
		img.save_png(p)
		_shots += 1
		var cv = main.colony_view
		var nw: int = cv.lit_windows().size() if cv != null else -1
		var vs: Vector2 = main.get_viewport().get_visible_rect().size
		var us := Time.get_ticks_usec()
		var sent: Array = main.night._windows(main, vs)
		us = Time.get_ticks_usec() - us
		var on: Vector2i = _onscreen(cv, vs, sent)
		print("MODCIV shot: %s %s darkness %.2f zoom %.1f age %d windows %d/%d on screen %d glowing %d in %d boxes (%d us)" % [
			p, img.get_size(), main.night.darkness, float(main.zoom), int(cv._age) if cv != null else -1, nw,
			int(load(NIGHT).get_script_constant_map().get("MAX_WINDOWS", -1)), on.x, on.y, sent.size(), us])
		if _step + 1 >= DSHOTS.size():
			print("MODCIV town shots: %d errors: %d" % [_shots, _errs.count])
			return true
		_go(_step + 1)
	return false

func _place() -> void:
	var sim = main.sim
	var c = sim.colony
	c.tech.jobs_switch_on()   # school / university / clinic need the jobs system (shot-only: no citizens seeding)
	c.tech.unlock_all(true)
	var DC = load(DEVCITY)
	var near := _dry_spot(sim, c.home)
	var cleared := _clear(sim, Rect2i(near.x - 16, near.y - 14, 34, 30))
	var placed := 0
	var missed: Array = []
	var mass := Vector3.ZERO
	for kind: String in TOWN:
		var p: Vector3i = DC._spot(sim, kind, near, 1, false)
		if p.x < 0:
			missed.append(kind)
			continue
		var id: int = c.place_checked(kind, p.x, p.y)
		if id == 0:
			missed.append(kind + "@" + str(sim.placement_error(kind, p.x, p.y)))
			continue
		for b in c.buildings:
			if int(b.id) == id:
				c.complete(b)
				var sz: Vector2i = Defs.bdef(kind).size
				var dx := Defs.wrap_dx(int(b.x), near.x)
				var a := float(sz.x * sz.y)
				mass += Vector3((near.x + dx + sz.x * 0.5) * a, (int(b.y) + sz.y * 0.5) * a, a)
				break
		placed += 1
	_town_c = Vector2i(int(round(mass.x / mass.z)), int(round(mass.y / mass.z))) if mass.z > 0.0 else near
	print("MODCIV town: placed %d missed %s home (%d, %d) anchor (%d, %d) centre (%d, %d) cleared %d tiles era %d" % [
		placed, str(missed), c.home.x, c.home.y, near.x, near.y, _town_c.x, _town_c.y, cleared, int(c.tech.era())])
	_defence_line(sim, c)
	_dense(sim, c, DC, near)
	var g = sim.players[int(main.me)].goals if "players" in sim and "me" in main else null
	if g != null and "dismissed" in g:
		g.dismissed = true
	main.hud_hidden = true

## A 10-tile concrete line with a one-tile breach, a bunker / MG nest / AT gun / MG nest row behind it and five mines
## two rows in front, on the first clear run found ring by ring round a spot south of the town.
func _defence_line(sim, c) -> void:
	var Colony = load("res://sim/colony.gd")
	var AD = load("res://sim/army/army_defs.gd")
	var Defences = load("res://sim/army/defences.gd")
	var pid := int(main.me)
	var fac: int = AD.player_faction(pid)
	var seed_at := Vector2i(_town_c.x, _town_c.y + 12)
	_clear(sim, Rect2i(seed_at.x - 16, seed_at.y - 10, 34, 22))
	var at := Vector2i(-1, -1)
	for off: Vector2i in Colony._rings(12):
		var x0 := seed_at.x + off.x - 5
		var y0 := seed_at.y + off.y
		var ok := true
		for i in 10:
			for dy: int in [-1, 0, 2]:
				if sim._wall_tile_why(c, posmod(x0 + i, Defs.WORLD_W), y0 + dy) != "":
					ok = false
					break
			if not ok:
				break
		if ok:
			at = Vector2i(x0, y0)
			break
	if at.x < 0:
		print("MODCIV defence: no clear 10 x 4 run near (%d, %d)" % [seed_at.x, seed_at.y])
		_def_c = seed_at
		return
	var got := {}
	for i in 10:
		if i == 6:
			continue
		var why: String = c.walls.place(posmod(at.x + i, Defs.WORLD_W), at.y, "concrete_wall", fac, pid)
		got[why] = int(got.get(why, 0)) + 1
	for e: Array in [[1, "bunker"], [3, "mg_nest"], [5, "at_gun"], [8, "mg_nest"]]:
		var why: String = c.walls.place(posmod(at.x + int(e[0]), Defs.WORLD_W), at.y - 1, String(e[1]), fac, pid)
		got[why] = int(got.get(why, 0)) + 1
	var mines := 0
	for i: int in [1, 3, 5, 7, 9]:
		if sim.defences != null and sim.defences.add_trap(posmod(at.x + i, Defs.WORLD_W), at.y + 2, pid, sim.tick, Defences.TRAP_MINE) == "":
			mines += 1
	_def_c = Vector2i(at.x + 5, at.y - 2)
	print("MODCIV defence: run at (%d, %d) results %s mines %d" % [at.x, at.y, str(got), mines])

## DENSE more homes packed round a dry spot west of the town; the dense shots centre between it and the town so
## more lit buildings sit on screen than MAX_WINDOWS (the overlay lights the ones nearest the centre).
func _dense(sim, c, DC, near: Vector2i) -> void:
	var at := _dry_spot(sim, Vector2i(near.x - 24, near.y))
	var cleared := _clear(sim, Rect2i(at.x - 14, at.y - 12, 30, 26))
	var placed := 0
	var missed := 0
	var mass := Vector3.ZERO
	for i in DENSE:
		var kind: String = ["house", "stone_house"][i % 2]
		var p: Vector3i = DC._spot(sim, kind, at, 1, false)
		var id: int = c.place_checked(kind, p.x, p.y) if p.x >= 0 else 0
		if id == 0:
			missed += 1
			continue
		for b in c.buildings:
			if int(b.id) == id:
				c.complete(b)
				var sz: Vector2i = Defs.bdef(kind).size
				var dx := Defs.wrap_dx(int(b.x), at.x)
				mass += Vector3(at.x + dx + sz.x * 0.5, int(b.y) + sz.y * 0.5, 1.0)
				break
		placed += 1
	var dc := Vector2i(int(round(mass.x / mass.z)), int(round(mass.y / mass.z))) if mass.z > 0.0 else at
	# halfway between the block and the town (x offsets taken from the town anchor, so the wrap seam can't split them)
	_dense_c = Vector2i(near.x + (Defs.wrap_dx(dc.x, near.x) + Defs.wrap_dx(_town_c.x, near.x)) / 2, (dc.y + _town_c.y) / 2)
	print("MODCIV dense: placed %d missed %d at (%d, %d) block centre (%d, %d) shot centre (%d, %d) cleared %d buildings %d" % [
		placed, missed, at.x, at.y, dc.x, dc.y, _dense_c.x, _dense_c.y, cleared, c.buildings.size()])

## (lit buildings whose window box is on screen, how many of those sit inside a box the overlay sends).
func _onscreen(cv, vs: Vector2, sent: Array) -> Vector2i:
	if cv == null:
		return Vector2i(-1, -1)
	var xf: Transform2D = main.get_viewport().get_canvas_transform()
	var screen := Rect2(Vector2.ZERO, vs)
	var n := 0
	var lit := 0
	for w in cv.lit_windows():
		var r: Rect2 = w[1]
		var a: Vector2 = xf * r.position
		var b: Vector2 = xf * r.end
		var sr := Rect2(a, b - a).abs()
		if screen.intersects(sr):
			n += 1
			for k: Vector4 in sent:
				if sr.position.x >= k.x - 0.5 and sr.position.y >= k.y - 0.5 and sr.end.x <= k.z + 0.5 and sr.end.y <= k.w + 0.5:
					lit += 1
					break
	return Vector2i(n, lit)

## The town's anchor: of the spots on a 6-tile grid within 24 tiles of home, the one whose 30 x 22 tile box holds
## the least water, sand, mountain and ice (tools/modern_ind_sheet.gd _dry_spot).
func _dry_spot(sim, home: Vector2i) -> Vector2i:
	var w = sim.world
	var best := Vector2i(home.x + 9, home.y + 1)
	var best_n := 1 << 30
	var best_d := 1 << 30
	for oy in range(-24, 25, 6):
		for ox in range(-24, 25, 6):
			var cx: int = home.x + ox
			var cy: int = home.y + oy
			var n := 0
			for ty in range(cy - 11, cy + 11, 2):
				for tx in range(cx - 15, cx + 15, 2):
					var t: int = w.tile(posmod(tx, Defs.WORLD_W), ty)
					if t == TER.WATER or t == TER.SAND or t == TER.MOUNTAIN or t == TER.ICE:
						n += 1
			var d := ox * ox + oy * oy
			if n < best_n or (n == best_n and d < best_d):
				best_n = n
				best_d = d
				best = Vector2i(cx, cy)
	return best

## Fell trees, bushes, stumps, boulders and rock in a tile rect (to grass); never water, sand or a footprint.
func _clear(sim, r: Rect2i) -> int:
	var w = sim.world
	var n := 0
	for ty in range(r.position.y, r.end.y):
		for tx in range(r.position.x, r.end.x):
			var x := posmod(tx, Defs.WORLD_W)
			if w.blocked.has(Defs.tkey(x, ty)):
				continue
			var t: int = w.tile(x, ty)
			if t in [TER.FOREST, TER.BUSH, TER.BUSH_PICKED, TER.STUMP, TER.BOULDER, TER.ROCK]:
				w.set_tile(x, ty, TER.GRASS)
				n += 1
	return n

func _go(i: int) -> void:
	_step = i
	_t = 0.0
	var sh: Array = DSHOTS[i]
	_night = bool(sh[1])
	var at: Vector2i = [_town_c, _def_c, _dense_c][int(sh[3])]
	var sim = main.sim
	sim.hero_x = posmod(at.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	sim.hero_y = at.y * Defs.SUB + Defs.SUB / 2
	sim.prev_x = sim.hero_x
	sim.prev_y = sim.hero_y
	_hold()
	main._set_zoom(float(sh[2]))
	main._reset_view()
	main.mouse_override = Vector2(-4000, -4000)

## Every frame while shooting: hold the hour, clear weather, keep the HUD and toasts hidden.
func _hold() -> void:
	var sim = main.sim
	sim.day_time = Defs.NIGHT_START + 30 * 45 if _night else Defs.DAY_TICKS * 35 / 100
	sim.storm_t = 0
	sim.storm_next = sim.tick + 30 * 3600
	main.hud_hidden = true
	if "hud" in main and main.hud != null and "toast_box" in main.hud and main.hud.toast_box != null:
		main.hud.toast_box.visible = false
