extends SceneTree
## v0.2.3 modern industry contact sheets + an in-game district (lane v023-art-ind: game/art/recipes/industry.gd).
## Sheet mode (headless, Image ops only):
##   <godot> --headless --path . -s tools/modern_ind_sheet.gd -- --out=shots/modern_ind
##   modern_ind_1x.png        every modern kind at 1x (a stage 2 house first for scale), four rows top to bottom:
##                            day working, day idle, night working, night idle (left marker: green, olive, blue, plum)
##   modern_ind_3x_<kind>.png one kind at 3x, a 2 x 2 grid: day working | night working / day idle | night idle
##   Working = what the game adds while the building works: the coal generator's stack smoke, fire glow and LIGHTS
##   pool (fuelled), the wind turbine's rotor mid-turn (idle: frame 0). The other kinds show nothing extra in the
##   game while they work (no emitter exists yet), so their two rows match on purpose.
##   Night = a CPU copy of game/art/grade.gdshader at full dark: night grade, light pools (Industry.LIGHTS while
##   working, Industry.LIGHTS_MODERN always, as night_overlay.LIT will register them), window glass inside
##   s.windows glowing with its halo, then the .glow sprite (coal generator, working) on top.
##   Prints "MODIND sheet: <file> WxH" per file and "MODIND sheets: N kinds: K missing: M build ms: B".
## District mode (WINDOWED, needs a renderer):
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/modern_ind_sheet.gd --no-title -- \
##       --district --out=shots/modern_ind
##   runs main.tscn (the --no-title boot world), unlocks the modern tree, places a dense block of finished modern
##   industry east of the crate (Colony.place_checked + complete, spots from DevCity._spot), puts the hero in its
##   middle (trees, bushes and rock round the block felled, HUD hidden: shot-only edits) and saves
##   district_<day|night>_<1x|2x>.png. Prints "MODIND district: placed P missed [..] ... cleared C tiles",
##   "MODIND shot: <file> ..." and "MODIND district shots: N errors: E".
## Tools only: not part of the game or the suite (cloud: tools/cloud_modern_ind.sh).

const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")
const Defs = preload("res://sim/defs.gd")
const TER = Defs.Terrain
const IND := "res://game/art/recipes/industry.gd"
const IV := "res://game/industry_view.gd"
const DEVCITY := "res://sim/dev_city.gd"
const KINDS := ["machine_shop", "coal_generator", "wind_turbine", "power_pole", "steel_mill", "oil_pump",
	"refinery", "engine_works", "arms_factory", "vehicle_factory", "vehicle_depot"]
const REFS := ["house"]
const PAD := 24
const TOP := 36                          # room for the coal generator's steam puff above its stack
const GAP := 16
const BG := Color("#6fae4c")
const SHEET_BG := Color("#2a2536")
const ROW_MARK := [Color("#6fae4c"), Color("#a3a04a"), Color("#2c3550"), Color("#5a3a66")]
const NIGHT_COL := Color(0.29, 0.35, 0.60)
const WIN_TOL := 0.07
## District block, biggest first (a 1-tile lane is kept round each, like the dev city).
const DISTRICT := ["vehicle_factory", "arms_factory", "vehicle_depot", "steel_mill", "refinery", "engine_works",
	"machine_shop", "coal_generator", "oil_pump", "engine_works", "machine_shop", "arms_factory", "wind_turbine",
	"wind_turbine", "wind_turbine", "power_pole", "power_pole", "power_pole", "power_pole"]

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("MODIND error: %s:%d: %s" % [file, line, why if why != "" else code])

var out := "shots/modern_ind"
var s
var ic: Dictionary = {}
var gen_stack := Vector2i(16, -92)
var sheet: Image
var x := GAP
var y := GAP
var row_h := 0
var files := 0
var _cells := {}                       # "kind/night/working" -> Image (each cell graded once)
# district
var main
var _errs := Errs.new()
var _t := 0.0
var _step := -1
var _centre := Vector2i.ZERO
var _gens: Array = []
var _night := false
var _shots := 0
const DSHOTS := [["district_day_1x", false, 1.0], ["district_night_1x", true, 1.0],
	["district_day_2x", false, 2.0], ["district_night_2x", true, 2.0]]

func _initialize() -> void:
	var district := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a == "--district":
			district = true
	DirAccess.make_dir_recursive_absolute(out)
	if district:
		OS.add_logger(_errs)
		main = load("res://main.tscn").instantiate()
		root.add_child(main)
		return
	_sheets()
	quit(0)

# --- Sheets ---------------------------------------------------------------------------------------------

func _sheets() -> void:
	s = Art.build(Art.ART_SEED, false)
	ic = load(IND).get_script_constant_map()
	var ivc: Dictionary = load(IV).get_script_constant_map() if ResourceLoader.exists(IV) else {}
	if ivc.has("GEN_STACK"):
		gen_stack = Vector2i(ivc.GEN_STACK)
	var missing: Array = []
	for k in KINDS:
		if not s.has("building/" + k):
			missing.append(k)
	# 1x: four rows, one state per row; the sheet is sized to fit them (every kind on one line, no wrap)
	var states := [[false, true], [false, false], [true, true], [true, false]]   # [night, working]
	var sw := GAP
	var sh := GAP
	for r in states.size():
		var rw := GAP
		var rh := 0
		for k in REFS + KINDS:
			var c: Image = _cell(k, states[r][0], states[r][1])
			rw += c.get_width() + GAP
			rh = maxi(rh, c.get_height())
		sw = maxi(sw, rw)
		sh += rh + GAP
	sheet = Image.create_empty(sw, sh, false, Image.FORMAT_RGBA8)
	sheet.fill(SHEET_BG)
	for r in states.size():
		sheet.fill_rect(Rect2i(0, y, 8, 8), ROW_MARK[r])
		for k in REFS + KINDS:
			_put(_cell(k, states[r][0], states[r][1]))
		_newline()
	_save(sheet, "modern_ind_1x.png")
	# 3x: one file per kind, 2 x 2
	for k in KINDS:
		if missing.has(k):
			continue
		var c := [_cell(k, false, true), _cell(k, true, true), _cell(k, false, false), _cell(k, true, false)]
		var cw: int = c[0].get_width() * 3
		var ch: int = c[0].get_height() * 3
		var im := Image.create_empty(cw * 2 + GAP * 3, ch * 2 + GAP * 3, false, Image.FORMAT_RGBA8)
		im.fill(SHEET_BG)
		for i in 4:
			var sc := Px.scaled(c[i], 3)
			im.blit_rect(sc, Rect2i(Vector2i.ZERO, sc.get_size()), Vector2i(GAP + (i % 2) * (cw + GAP), GAP + (i / 2) * (ch + GAP)))
		_save(im, "modern_ind_3x_%s.png" % k)
	print("MODIND sheets: %d kinds: %d missing: %s build ms: %s" % [files, KINDS.size() - missing.size(), str(missing), str(s.ms)])

func _save(im: Image, name: String) -> void:
	var p := out.path_join(name)
	im.save_png(p)
	files += 1
	print("MODIND sheet: %s %dx%d" % [p, im.get_width(), im.get_height()])

## One kind on a grass pad with its shadow and working fx; night = the grade copy (see the header).
func _cell(kind: String, night: bool, working: bool) -> Image:
	var key := "%s/%s/%s" % [kind, night, working]
	if not _cells.has(key):
		_cells[key] = _make_cell(kind, night, working)
	return _cells[key]

func _make_cell(kind: String, night: bool, working: bool) -> Image:
	var name := "building/" + kind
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
	if kind == "wind_turbine" and ic.has("TURBINE_HUB"):
		var f := "fx/turbine_rotor#%d" % (3 if working else 0)
		if s.has(f):
			_blend(can, f, foot + ic.TURBINE_HUB)
	if kind == "coal_generator" and working and s.anims.has("fx/gen_smoke"):
		var fr: Array = s.anims["fx/gen_smoke"].frames
		_blend(can, fr[mini(3, fr.size() - 1)], foot + gen_stack)
	if not night:
		return can
	var sz: Vector2i = Defs.bdef(kind).size
	var tl := Vector2(foot.x - sz.x * 16, foot.y - sz.y * 32 + 1)
	var lights: Array = []
	if ic.LIGHTS.has(kind) and working:
		lights.append(ic.LIGHTS[kind])
	if ic.has("LIGHTS_MODERN") and ic.LIGHTS_MODERN.has(kind):
		lights.append(ic.LIGHTS_MODERN[kind])
	var lp: Array = []
	for sp in lights:
		lp.append(Vector4(tl.x + sp[3].x * 32.0, tl.y + sp[3].y * 32.0, sp[0] * 32.0, sp[1]))
	var win := Rect2i()
	if s.windows.has(name):
		var r: Rect2i = s.windows[name]
		win = Rect2i(foot + r.position, r.size)
	var out_im := _grade(can, lp, win)
	if kind == "coal_generator" and working and s.has(name + ".glow"):
		_blend(out_im, name + ".glow", foot)
	return out_im

func _blend(can: Image, n: String, foot: Vector2i) -> void:
	var im: Image = s.images[n]
	can.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), foot - s.origins[n])

## grade.gdshader fragment() at darkness 1 (warm grade and vignette left out: they are the same for every kind).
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
			var lit := 0.0
			for L: Vector4 in lights:
				var d := Vector2(xx - L.x, yy - L.y).length() / L.z
				var a := clampf(1.0 - d, 0.0, 1.0)
				lit += a * a * L.w
			lit = clampf(lit, 0.0, 1.0)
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
			var dk := (1.0 - 0.92 * lit) * (1.0 - emis) * (1.0 - 0.45 * halo)
			var gl := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			var nr := lerpf(gl, c.r, 0.5) * NIGHT_COL.r * 1.25
			var ng := lerpf(gl, c.g, 0.5) * NIGHT_COL.g * 1.25
			var nb := lerpf(gl, c.b, 0.5) * NIGHT_COL.b * 1.25
			var r := lerpf(c.r, nr, dk) + lc.r * lit * lit * 0.48
			var g := lerpf(c.g, ng, dk) + lc.g * lit * lit * 0.48
			var b := lerpf(c.b, nb, dk) + lc.b * lit * lit * 0.48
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

func _put(im: Image) -> void:
	sheet.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(x, y))
	x += im.get_width() + GAP
	row_h = maxi(row_h, im.get_height())

func _newline() -> void:
	if row_h == 0:
		return
	y += row_h + GAP
	x = GAP
	row_h = 0

# --- District (windowed) -------------------------------------------------------------------------------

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
		print("MODIND shot: %s %s darkness %.2f zoom %.1f" % [p, img.get_size(), main.night.darkness, float(main.zoom)])
		if _step + 1 >= DSHOTS.size():
			print("MODIND district shots: %d errors: %d" % [_shots, _errs.count])
			return true
		_go(_step + 1)
	return false

func _place() -> void:
	var sim = main.sim
	var c = sim.colony
	c.tech.unlock_all(true)
	var DC = load(DEVCITY)
	var near := _dry_spot(sim, c.home)
	var placed := 0
	var mass := Vector3.ZERO   # area-weighted sum of footprint centres (x, y, area)
	var missed: Array = []
	var lo := Vector2i(1 << 20, 1 << 20)
	var hi := Vector2i(-(1 << 20), -(1 << 20))
	var r0 := 1
	# Shot-only edit: fell the wood, bushes and boulders round the block first, so the buildings pack tight and no
	# tree stands in front of them (the first run put them in a forest that hid half the art).
	var cleared := _clear(sim, Rect2i(near.x - 14, near.y - 14, 30, 30))
	for kind: String in DISTRICT:
		var p: Vector3i = DC._spot(sim, kind, near, r0, false)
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
				if kind == "coal_generator":
					_gens.append(b)
				var sz: Vector2i = Defs.bdef(kind).size
				var dx := Defs.wrap_dx(int(b.x), near.x)
				lo = Vector2i(mini(lo.x, near.x + dx), mini(lo.y, int(b.y)))
				hi = Vector2i(maxi(hi.x, near.x + dx + sz.x), maxi(hi.y, int(b.y) + sz.y))
				var a := float(sz.x * sz.y)
				mass += Vector3((near.x + dx + sz.x * 0.5) * a, (int(b.y) + sz.y * 0.5) * a, a)
				break
		placed += 1
	# Camera on the area-weighted centre of the footprints, not the bbox middle: one far-flung pole or turbine
	# dragged the run-2 bbox centre into the river and left half the 1x frame empty.
	_centre = Vector2i(int(round(mass.x / mass.z)), int(round(mass.y / mass.z))) if mass.z > 0.0 else near
	if placed > 0:
		cleared += _clear(sim, Rect2i(lo.x - 4, lo.y - 4, hi.x - lo.x + 8, hi.y - lo.y + 8))
	# Shot-only: the clean F1 screen (HUD, goal cards and toasts hidden) so the art is not under the panels.
	var g = sim.players[int(main.me)].goals if "players" in sim and "me" in main else null
	if g != null and "dismissed" in g:
		g.dismissed = true
	main.hud_hidden = true
	print("MODIND district: placed %d missed %s home (%d, %d) anchor (%d, %d) block (%d, %d)..(%d, %d) centre (%d, %d) cleared %d tiles" % [
		placed, str(missed), c.home.x, c.home.y, near.x, near.y, lo.x, lo.y, hi.x, hi.y, _centre.x, _centre.y, cleared])

## The block's anchor: of the spots on a 6-tile grid within 24 tiles of home, the one whose 30 x 22 tile box holds
## the least water, sand, mountain and ice (sampled every 2 tiles), so the district packs onto dry land instead of
## straddling a river (run 2's did). Ties keep the spot nearest home.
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
	var sim = main.sim
	sim.hero_x = posmod(_centre.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	sim.hero_y = _centre.y * Defs.SUB + Defs.SUB / 2
	sim.prev_x = sim.hero_x
	sim.prev_y = sim.hero_y
	_hold()
	main._set_zoom(float(sh[2]))
	main._reset_view()
	main.mouse_override = Vector2(-4000, -4000)

## Every frame while shooting: hold the hour, clear weather, keep the generators fuelled (smoke, glow, light).
func _hold() -> void:
	var sim = main.sim
	sim.day_time = Defs.NIGHT_START + 30 * 45 if _night else Defs.DAY_TICKS * 35 / 100
	sim.storm_t = 0
	main.hud_hidden = true
	if "hud" in main and main.hud != null and "toast_box" in main.hud and main.hud.toast_box != null:
		main.hud.toast_box.visible = false
	sim.storm_next = sim.tick + 30 * 3600
	for b in _gens:
		b["fuel"] = maxi(int(b.get("fuel", 0)), 20)
		b["pw"] = maxi(int(b.get("pw", 0)), 1)
