extends SceneTree
## v0.2.3 lane v023-outart proof sheets + in-game shots: the outpost sprite (game/art/recipes/outpost.gd: the log
## trading post and its modern ".m" depot) and the traps (game/art/recipes/army_walls.gd spike_trap + landmine, drawn
## by game/army_view.gd _trap_pass).
## Sheet mode (headless, Image ops only):
##   <godot> --headless --path . -s tools/outart_sheet.gd -- --out=shots/outart
##   outpost_1x.png        house, outpost, stone_house, storage, sawmill at 1x, four rows: day base, day modern,
##                         night base, night modern (left marker green, teal, blue, plum; a kind with no ".m" look
##                         repeats its base look)
##   outpost_3x.png        the outpost alone at 3x, 2 x 2: day base | day modern / night base | night modern
##   traps_<day|night>_<1x|3x>.png   spike trap s0, spike trap s1 (sprung), landmine s0, landmine s1; rows blue, red
##   turret_<day|night>_<1x|3x>.png the gun turret's 10 frames: base tree (when tools/_beasts_base.gd exists), this tree
##   Night = the CPU copy of game/art/grade.gdshader from tools/modern_civ_sheet.gd (LIT pool + window glass).
##   Prints "OUTART sprite: ..." (size, window rect, glowing glass px in it), "OUTART sheet: <file> WxH" per file and
##   "OUTART sheets: N files, missing [..]".
## Game mode (WINDOWED, needs a renderer):
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/outart_sheet.gd --no-title -- \
##       --game --mp-players=2 --out=shots/outart
##   main.tscn boot world with 2 players; places an outpost (finished) with a house and a stone house beside it and six
##   traps on a row south of it: player 0 spike (armed), player 0 spike (sprung), player 0 mine (armed), player 0 mine
##   (sprung), player 1 spike, player 1 mine. Shots (camera on the outpost):
##     game_<day|night>_<1x|2x>.png        early era (the log trading post)
##     game_ring_day_05x.png               0.5x: the outpost with its claim ring
##     traps_me0_<day|night>_2x.png        viewed as player 0: own spikes + mines, player 1's spike, NOT player 1's mine
##     traps_me1_day_2x.png                viewed as player 1: own spike + mine, player 0's spikes, NOT player 0's mines
##     game_m_<day|night>_<1x|2x>.png      after unlock_all (modern era: the depot)
##   Prints "OUTART place: ...", "OUTART shot: <file> ... traps drawn N (expect E)" and "OUTART game shots: N errors: E
##   trap view mismatches: M".
## Tools only: not part of the game or the suite (cloud: tools/cloud_outart.sh).

const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")
const Defs = preload("res://sim/defs.gd")
const TER = Defs.Terrain
const NIGHT := "res://game/night_overlay.gd"
const WALLS_ART := "res://game/art/recipes/army_walls.gd"
const KINDS := ["house", "outpost", "stone_house", "storage", "sawmill"]
const PAD := 16
const TOP := 8
const GAP := 16
const BG := Color("#6fae4c")
const SHEET_BG := Color("#2a2536")
const ROW_MARK := [Color("#6fae4c"), Color("#4fb0a6"), Color("#2c3550"), Color("#5a3a66")]
const NIGHT_COL := Color(0.29, 0.35, 0.60)
const WIN_TOL := 0.07
const TINTS := [Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25)]

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("OUTART error: %s:%d: %s" % [file, line, why if why != "" else code])

var out := "shots/outart"
var s
var lit: Dictionary = {}
var W
var files := 0
var _cells := {}
# game
var main
var _errs := Errs.new()
var _t := 0.0
var _step := -1
var _post := Vector2i.ZERO        # outpost top-left tile
var _cam := Vector2i.ZERO         # camera tile (south of the outpost, between it and the trap row)
var _night := false
var _shots := 0
var _bad := 0
## [file, night, zoom, me, phase] phase 0 = early era, 1 = modern (unlock_all before it)
const GSHOTS := [["game_day_1x", false, 1.0, 0, 0], ["game_night_1x", true, 1.0, 0, 0], ["game_day_2x", false, 2.0, 0, 0],
	["game_night_2x", true, 2.0, 0, 0], ["game_ring_day_05x", false, 0.5, 0, 0], ["traps_me0_day_2x", false, 2.0, 0, 0],
	["traps_me0_night_2x", true, 2.0, 0, 0], ["traps_me1_day_2x", false, 2.0, 1, 0], ["game_m_day_1x", false, 1.0, 0, 1],
	["game_m_night_1x", true, 1.0, 0, 1], ["game_m_day_2x", false, 2.0, 0, 1], ["game_m_night_2x", true, 2.0, 0, 1]]
## The trap row: [dx from the outpost's left, pid, kind (0 spike / 1 mine), armed]
const TRAPS := [[-4, 0, 0, 1], [-3, 0, 0, 0], [-1, 0, 1, 1], [0, 0, 1, 0], [3, 1, 0, 1], [5, 1, 1, 1]]

func _initialize() -> void:
	var game := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a == "--game":
			game = true
	DirAccess.make_dir_recursive_absolute(out)
	if game:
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
	for n: String in ["building/outpost", "building/outpost" + Art.MODERN_SUFFIX]:
		if not s.has(n):
			missing.append(n)
			continue
		var im: Image = s.images[n]
		var o: Vector2i = s.origins[n]
		var wr: Rect2i = s.windows.get(n, Rect2i())
		var glow := 0
		var hot := 0
		for y in im.get_height():
			for x in im.get_width():
				var g := _glass(im.get_pixel(x, y))
				if g > 0.5:
					if wr.has_point(Vector2i(x, y) - o): glow += 1
					else: hot += 1
		print("OUTART sprite: %s %s origin %s windows %s glass px in band %d outside band %d digest %s aged %s" % [n,
			im.get_size(), o, wr, glow, hot, Px.digest(im), Art.is_aged("outpost")])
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
	_save(sheet, "outpost_1x.png")
	var c4 := [_cell("outpost", false, false), _cell("outpost", true, false), _cell("outpost", false, true), _cell("outpost", true, true)]
	var cw: int = c4[0].get_width() * 3
	var ch: int = c4[0].get_height() * 3
	var im3 := Image.create_empty(cw * 2 + GAP * 3, ch * 2 + GAP * 3, false, Image.FORMAT_RGBA8)
	im3.fill(SHEET_BG)
	for i in 4:
		var sc := Px.scaled(c4[i], 3)
		im3.blit_rect(sc, Rect2i(Vector2i.ZERO, sc.get_size()), Vector2i(GAP + (i % 2) * (cw + GAP), GAP + (i / 2) * (ch + GAP)))
	_save(im3, "outpost_3x.png")
	_traps()
	_turret()
	print("OUTART sheets: %d files, missing %s, build ms %s" % [files, str(missing), str(s.ms)])

func _save(im: Image, name: String) -> void:
	var p := out.path_join(name)
	im.save_png(p)
	files += 1
	print("OUTART sheet: %s %dx%d" % [p, im.get_width(), im.get_height()])

func _cell(kind: String, modern: bool, night: bool) -> Image:
	var key := "%s/%s/%s" % [kind, modern, night]
	if not _cells.has(key):
		_cells[key] = _make_cell(kind, modern, night)
	return _cells[key]

## One kind on a grass pad with its shadow; night = the grade copy with the kind's LIT pool and its window glass.
func _make_cell(kind: String, modern: bool, night: bool) -> Image:
	var name := "building/" + kind
	if modern and s.has(name + Art.MODERN_SUFFIX):
		name += Art.MODERN_SUFFIX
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

## Spike trap s0 / s1 and landmine s0 / s1 on grass, blue row and red row (KEY ramp tinted on the CPU).
func _traps() -> void:
	var cols := [["spike_trap", 0], ["spike_trap", 1], ["landmine", 0], ["landmine", 1]]
	var cw := 44
	var rh := 64
	var im := Px.img(cols.size() * cw + 8, 2 * rh + 8)
	im.fill(BG)
	for row in 2:
		for i in cols.size():
			var piece: Image = W.defence(cols[i][0], cols[i][1])
			Px.paste(im, _tint(piece, TINTS[row]), 8 + i * cw + 4, 4 + row * rh + 4)
	_save_dn(im, "traps_%s", 3)

## The gun turret's 10 frames (idle 0-1, walk 0-3, attack 0-2, down), blue team: row 1 the base tree's recipe
## (tools/_beasts_base.gd, written by tools/cloud_outart.sh from git; row skipped when absent), row 2 this tree's.
func _turret() -> void:
	var srcs: Array = []
	if FileAccess.file_exists("res://tools/_beasts_base.gd"):
		srcs.append(load("res://tools/_beasts_base.gd"))
	srcs.append(load("res://game/art/recipes/army_beasts.gd"))
	var im := Px.img(10 * 50 + 8, srcs.size() * 50 + 8)
	im.fill(BG)
	for r in srcs.size():
		var fr: Dictionary = srcs[r].frames("gun_turret")
		var seq: Array = []
		for a: String in ["idle", "walk", "attack", "down"]:
			seq.append_array(fr.get(a, []))
		for i in seq.size():
			Px.paste(im, _tint(seq[i], TINTS[0]), 4 + i * 50, 4 + r * 50)
		print("OUTART turret: row %d %s frames %d idle0 digest %s" % [r, "base" if r < srcs.size() - 1 else "lane",
			seq.size(), Px.digest(seq[0]) if seq.size() > 0 else "-"])
	_save_dn(im, "turret_%s", 3)

# --- Game -----------------------------------------------------------------------------------------------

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
		var sh: Array = GSHOTS[_step]
		var img: Image = root.get_texture().get_image()
		var p := out.path_join(String(sh[0]) + ".png")
		img.save_png(p)
		_shots += 1
		var av = main.army_view
		var drawn: int = int(av._trn) if av != null else -1
		var want := _want(int(sh[3]))
		if String(sh[0]).begins_with("traps") and drawn != want:
			_bad += 1
		var cv = main.colony_view
		print("OUTART shot: %s %s me %d darkness %.2f zoom %.1f age(p0) %d era %d lit windows %d traps drawn %d (expect %d)" % [
			p, img.get_size(), int(main.me), main.night.darkness, float(main.zoom), int(cv._ages.get(0, cv._age)) if cv != null else -1,
			int(main.sim.colony.tech.era()), cv.lit_windows().size() if cv != null else -1, drawn, want])
		if _step + 1 >= GSHOTS.size():
			print("OUTART game shots: %d errors: %d trap view mismatches: %d" % [_shots, _errs.count, _bad])
			return true
		_go(_step + 1)
	return false

## Traps the army view should draw as player `me`: every spike, and only my own mines.
func _want(me: int) -> int:
	var n := 0
	var defs = main.sim.defences
	for i in defs.r_key.size():
		if int(defs.r_kind[i]) == 0 or int(defs.r_pid[i]) == me:
			n += 1
	return n

func _place() -> void:
	var sim = main.sim
	var c = sim.colony
	var Defences = load("res://sim/army/defences.gd")
	var near := _dry_spot(sim, c.home)
	var cleared := _clear(sim, Rect2i(near.x - 14, near.y - 10, 30, 22))
	var placed: Array = []
	for kind: String in ["outpost", "house", "stone_house", "house"]:
		var p: Vector3i = _free(sim, kind, near if kind == "outpost" else _post, 1 if kind == "outpost" else 2)
		var id: int = c.place_checked(kind, p.x, p.y) if p.x >= 0 else 0
		if id == 0:
			placed.append(kind + "@miss")
			continue
		for b in c.buildings:
			if int(b.id) == id:
				c.complete(b)
				if kind == "outpost":
					_post = Vector2i(int(b.x), int(b.y))
				placed.append("%s@(%d,%d)" % [kind, int(b.x), int(b.y)])
				break
	# the trap row: the first clear row 3..8 tiles south of the outpost
	var got: Array = []
	for dy in range(3, 9):
		got.clear()
		var ok := true
		for e: Array in TRAPS:
			var tx := posmod(_post.x + int(e[0]), Defs.WORLD_W)
			var ty := _post.y + dy
			var t: int = sim.world.tile(tx, ty)
			if t == TER.WATER or sim.world.blocked.has(Defs.tkey(tx, ty)) or sim.defences.can_add_trap(tx, ty) != "":
				ok = false
				break
		if not ok:
			continue
		for e: Array in TRAPS:
			var tx := posmod(_post.x + int(e[0]), Defs.WORLD_W)
			var ty := _post.y + dy
			var kd: int = Defences.TRAP_MINE if int(e[2]) == 1 else Defences.TRAP_SPIKE
			var why: String = sim.defences.add_trap(tx, ty, int(e[1]), sim.tick, kd)
			if why == "" and int(e[3]) == 0:
				var i: int = sim.defences.r_key.bsearch(Defs.tkey(tx, ty))
				sim.defences.r_armed[i] = 0
			got.append(why if why != "" else "ok")
		_cam = Vector2i(_post.x + 1, _post.y + dy - 1)
		break
	if got.is_empty():
		_cam = Vector2i(_post.x + 1, _post.y + 3)
	print("OUTART place: players %d home (%d, %d) anchor (%d, %d) cleared %d placed %s traps %s camera (%d, %d) era %d" % [
		sim.players.size(), c.home.x, c.home.y, near.x, near.y, cleared, str(placed), str(got), _cam.x, _cam.y, int(c.tech.era())])
	var g = sim.players[int(main.me)].goals if "players" in sim and "me" in main else null
	if g != null and "dismissed" in g:
		g.dismissed = true
	main.hud_hidden = true

## sim/dev_city.gd _spot without placement_error (an outpost is locked, must be explored and outside home: a shot
## tool only wants a free footprint with a 1-tile ring; place_checked does not ask placement_error either).
func _free(sim, kind: String, near: Vector2i, r0: int) -> Vector3i:
	var sz: Vector2i = Defs.bdef(kind).size
	var w = sim.world
	for r in range(maxi(1, r0), 24):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				var y := near.y + oy
				var ok := true
				for ry in range(-1, sz.y + 1):
					for rx in range(-1, sz.x + 1):
						if w.blocked.has(Defs.tkey(x + rx, y + ry)) or not w.passable(x + rx, y + ry):
							ok = false
							break
					if not ok:
						break
				if ok:
					return Vector3i(x, y, r)
	return Vector3i(-1, -1, 0)

## The town's anchor: of the spots on a 6-tile grid within 24 tiles of home, the one whose 30 x 22 tile box holds
## the least water, sand, mountain and ice (tools/modern_civ_sheet.gd _dry_spot).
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
	var sh: Array = GSHOTS[i]
	_night = bool(sh[1])
	var sim = main.sim
	if int(sh[4]) == 1 and int(sim.colony.tech.era()) < 2:
		sim.colony.tech.unlock_all(true)
	var me := int(sh[3])
	if me < sim.players.size() and int(main.me) != me:
		main.me = me
	var hx := posmod(_cam.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	var hy := _cam.y * Defs.SUB + Defs.SUB / 2
	sim.hero_x = hx
	sim.hero_y = hy
	sim.prev_x = hx
	sim.prev_y = hy
	if me > 0 and me < sim.players.size():
		var h = sim.players[me].hero
		h.x = hx; h.y = hy; h.prev_x = hx; h.prev_y = hy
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
