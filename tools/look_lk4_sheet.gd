extends SceneTree
## Look-lk4 contact sheet: the other civs' settlements (game/art/civ_art.gd, every style x role x tech tier, plus
## props and walls) and the ports (dock / harbour each water side, airport + runway rows) by day and at full night,
## next to LK1-LK2b player buildings for comparison. Night cells copy what the game does at darkness 1:
##   civ  = grade.gdshader night (as tools/look_lk2b_sheet.gd, no window bands: civ art is not in the grade's
##          window list), then civ_layer.gd's glow layer: additive light pools (SHADER_LIGHT) round each window,
##          the door and each fire, and every window rect / fire box redrawn at its daylight colour x EMIS.
##   port = grade night with the lamps' light pools (TBA.LAMP_LIGHT), then the .glow (+ .beacon) sprite on top.
##   player buildings = as tools/look_lk2b_sheet.gd (window band glass at tolerance 0.07, then .glow).
## Headless, Image ops only. Tools only: not part of the game or the suite (cloud: tools/cloud_look_lk4_sheet.sh).
##   <godot> --headless --path . -s tools/look_lk4_sheet.gd -- --strip=<dir>/<name>
##       builds the main art + every civ style, prints "LK4 ..." lines (build ms, leak report), writes
##       <name>_civ_<style>_{day,night}.png, <name>_ports_{day,night}.png, <name>_air_{day,night}.png
##   <godot> --headless --path . -s tools/look_lk4_sheet.gd -- --stack=<before prefix>,<after prefix>,<out>
##       BEFORE | AFTER side by side, each at 1x and 2x: <out>_<part>_{1x,2x}.png (rows day, night)
##   <godot> --headless --path . -s tools/look_lk4_sheet.gd -- --time
##       best of 3 build_style ms per civ style + the transport recipe ms of 3 full main art builds: "LK4T" lines
## Leak report:
##   "LK4 civleak <style> <sprite> win=<n> glass=<n> leak07=<n> leak12=<n> bright=<n> top=..": per lit sprite, the
##     window rects + fire boxes civ_layer redraws at daylight colour: glass = real glass/fire pixels, leak07/12 =
##     glass-like (grade glass() > 0.3) pixels that are not glass, bright = any other non-glass pixel with luma
##     >= 0.30 (lit at night though it is not glass); then "LK4 civleaks <style> sprites=.. leaking07=..
##     leaking12=.. bright=.. dark=.." (dark = lit sprites without any glass pixel).
##   "LK4 portleak <sprite> lit=<n> leak07=<n> leak12=<n> top=..": opaque .glow pixels (alpha >= 0.5) over a base
##     pixel that is not glass / lamp (leak07/12 by the grade's glass() test on the base pixel being glass-like
##     but not glass, plus off = over no glass / lamp at all); then "LK4 portleaks ..".

const P = preload("res://game/art/palette.gd")
const CA = preload("res://game/art/civ_art.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const TBA = preload("res://game/art/transport_building_art.gd")
const TR = preload("res://game/art/recipes/transport.gd")
const BG := Color("#6fae4c")
const NIGHT_COL := Color(0.29, 0.35, 0.60)
const EMIS := Color(1.18, 1.10, 0.96, 1.0)
const REACH := 4
const TPX := 32.0
const PLAYER := ["building/shelter", "building/house", "building/stone_house", "building/bakery", "building/town_hall",
	"building/school", "building/mine", "building/arsenal"]
const PARTS := ["ports", "air"]

var s
var _lit := {}
## civ_layer.gd FIRE_SUM of the tree this runs in (0 = none: every fire pool at full strength, as before LK4).
var _fire_sum := float((load("res://game/civ_layer.gd") as Script).get_script_constant_map().get("FIRE_SUM", 0.0))

func _init() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	if args.has("stack"):
		var p: PackedStringArray = String(args["stack"]).split(",")
		_stack(p[0], p[1], p[2])
	elif args.has("strip"):
		_strip(String(args["strip"]))
	elif args.has("time"):
		_time()
	else:
		print("LK4 usage: --strip=<dir>/<name> | --stack=<before>,<after>,<out> | --time")
	quit()

# --- Strip ----------------------------------------------------------------------------------------------

func _strip(out: String) -> void:
	var A = load("res://game/art/art.gd")
	var t0 := Time.get_ticks_usec()
	s = A.build(A.ART_SEED, true)
	var build_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var used := 0
	for n in s.regions:
		used = maxi(used, (s.regions[n] as Rect2i).end.y)
	var ai: Image = s.atlas_image
	print("LK4 atlas %dx%d used_h=%d sprites=%d build_ms=%.0f transport=%.1f" % [ai.get_width(), ai.get_height(), used,
		s.images.size(), build_ms, float(s.ms.get("transport", 0.0))])
	var no = load("res://game/night_overlay.gd")
	_lit = no.get_script_constant_map().get("LIT", {})
	var tot := {"sprites": 0, "l7": 0, "l12": 0, "bright": 0, "dark": 0}
	for st in CD.STYLES.size():
		var id: String = CD.STYLES[st]["id"]
		var t1 := Time.get_ticks_usec()
		var d: Dictionary = CA.build_style(st)
		var ms := (Time.get_ticks_usec() - t1) / 1000.0
		var im: Image = d["image"]
		var su := 0
		for n in d["sprites"]:
			su = maxi(su, (d["sprites"][n]["rect"] as Rect2i).end.y)
		print("LK4 civ %s ms=%.0f sprites=%d atlas=%dx%d used_h=%d" % [id, ms, d["sprites"].size(), im.get_width(),
			im.get_height(), su])
		var lk := _civ_leaks(st, d)
		for k in tot:
			tot[k] += int(lk[k])
		for mode in ["day", "night"]:
			_civ_grid(st, d, mode).save_png("%s_civ_%s_%s.png" % [out, id, mode])
	print("LK4 civleaks all sprites=%d leaking07=%d leaking12=%d bright=%d dark=%d" % [tot.sprites, tot.l7, tot.l12,
		tot.bright, tot.dark])
	_port_leaks()
	print("LK4 port windows: %s" % ", ".join(PackedStringArray(TBA.keys().map(func(k): return "%s=%s" % [k, s.windows.has(k)]))))
	for mode in ["day", "night"]:
		_ports_row(mode).save_png("%s_ports_%s.png" % [out, mode])
		_air_row(mode).save_png("%s_air_%s.png" % [out, mode])
	print("LK4 strip done")

# --- Civ grid -------------------------------------------------------------------------------------------

## Rows = tech 0..TECH_MAX (roles across), then props + walls. Cells sized to the biggest sprite of the column /
## row so the BEFORE and AFTER grids line up (canvas sizes are frozen).
func _civ_grid(st: int, d: Dictionary, mode: String) -> Image:
	var sp: Dictionary = d["sprites"]
	var rows: Array = []
	for t in CD.TECH_MAX + 1:
		var r: Array = []
		for role: String in CD.ROLES:
			r.append("%s/%d" % [role, t])
		rows.append(r)
	var pr: Array = []
	for p: String in CD.PROPS:
		pr.append("prop/" + p)
	for k in range(1, CD.WALL_KINDS + 1):
		pr.append("wall/%d/h" % k)
		pr.append("wall/%d/post" % k)
	rows.append(pr)
	var imgs: Array = []
	var tw := 0
	var th := 0
	for r: Array in rows:
		var rh := 0
		for n: String in r:
			if sp.has(n):
				rh = maxi(rh, (sp[n]["rect"] as Rect2i).size.y + 10)
		var cells: Array = []
		var rw := 0
		for n: String in r:
			var cw := 40
			if sp.has(n):
				cw = (sp[n]["rect"] as Rect2i).size.x + 10
			if n.begins_with("prop/") or n.begins_with("wall/"):
				cw = maxi(cw, 44)
			else:
				cw = maxi(cw, _col_w(sp, n.get_slice("/", 0)))
			cells.append(_civ_cell(st, d, n, mode, Vector2i(cw, rh)))
			rw += cw
		var im := Image.create(rw, rh, false, Image.FORMAT_RGBA8)
		im.fill(P.INK)
		var x := 0
		for c: Image in cells:
			im.blit_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i(x, 0))
			x += c.get_width()
		imgs.append(im)
		tw = maxi(tw, rw)
		th += rh
	var g := Image.create(tw, th, false, Image.FORMAT_RGBA8)
	g.fill(P.INK)
	var y := 0
	for im: Image in imgs:
		g.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(0, y))
		y += im.get_height()
	return g

func _col_w(sp: Dictionary, role: String) -> int:
	var w := 0
	for t in CD.TECH_MAX + 1:
		var n := "%s/%d" % [role, t]
		if sp.has(n):
			w = maxi(w, (sp[n]["rect"] as Rect2i).size.x + 10)
	return w

func _civ_cell(st: int, d: Dictionary, name: String, mode: String, cell: Vector2i) -> Image:
	var im := Image.create(cell.x, cell.y, false, Image.FORMAT_RGBA8)
	im.fill(BG)
	im.fill_rect(Rect2i(0, 0, cell.x, 1), P.GRASS[1])
	im.fill_rect(Rect2i(0, 0, 1, cell.y), P.GRASS[1])
	var sp: Dictionary = d["sprites"]
	if not sp.has(name):
		im.fill_rect(Rect2i(cell.x / 2 - 8, cell.y / 2 - 8, 16, 16), Color(1, 0, 1))
		return im
	var e: Dictionary = sp[name]
	var r: Rect2i = e["rect"]
	var o: Vector2i = e["origin"]
	var atlas: Image = d["image"]
	var at := Vector2i(cell.x / 2, cell.y - 5) - o
	var src := atlas.get_region(r)
	im.blend_rect(src, Rect2i(Vector2i.ZERO, r.size), at)
	var has_glow := d.has("glow")
	var gsrc: Image = (d["glow"] as Image).get_region(r) if has_glow else src
	if mode == "day":
		return im
	var g := _grade(im, [], Rect2i(), 0.07)
	var scr := g.duplicate() as Image  # hint_screen_texture: every pool reads the screen before the lights
	var day := im
	var col := _light_col(st)
	var wins: Array = e.get("windows", [])
	var boxes: Array = []
	for w: Rect2i in wins:
		var wd := Rect2(Vector2(at + w.position), Vector2(w.size))
		var hr := maxf(w.size.x, w.size.y) * 0.5 + 7.0
		_pool(g, scr, wd.get_center(), hr, Color(col.r, col.g, col.b, 0.5))
		boxes.append(Rect2i(at + w.position, w.size))
	if not wins.is_empty() and not name.begins_with("prop/"):
		_pool(g, scr, Vector2(cell.x / 2, cell.y - 5) + Vector2(0, 4), 2.6 * TPX, Color(col.r, col.g, col.b, 0.55))
	var lts: Array = e.get("lights", [])
	var fa := 1.0 if _fire_sum <= 0.0 else minf(1.0, _fire_sum / float(maxi(lts.size(), 1)))
	for lp: Vector2i in lts:
		_pool(g, scr, Vector2(at + lp), 4.0 * TPX, Color(col.r, col.g, col.b, fa))
		var fe := Rect2i(lp - Vector2i(5, 7), Vector2i(10, 9)).intersection(Rect2i(Vector2i.ZERO, r.size))
		if fe.has_area():
			boxes.append(Rect2i(at + fe.position, fe.size))
	for b: Rect2i in boxes:
		for yy in range(maxi(b.position.y, 0), mini(b.end.y, cell.y)):
			for xx in range(maxi(b.position.x, 0), mini(b.end.x, cell.x)):
				var sc := gsrc.get_pixel(xx - at.x, yy - at.y)
				if sc.a <= 0.0:
					continue
				var c := sc if has_glow else day.get_pixel(xx, yy)
				var lc := Color(minf(c.r * EMIS.r, 1.0), minf(c.g * EMIS.g, 1.0), minf(c.b * EMIS.b, 1.0))
				g.set_pixel(xx, yy, g.get_pixel(xx, yy).lerp(lc, sc.a))
	return g

func _light_col(st: int) -> Color:
	var sd: Dictionary = CD.STYLES[st]
	if sd["species"] == "alien":
		return Color.hex((int(sd["map"]) << 8) | 0xff).lerp(Color(1, 1, 1, 1), 0.25)
	return P.GLOW

## civ_layer SHADER_LIGHT: additive pool reading the graded screen (scr, before any light), strength 1.
func _pool(g: Image, scr: Image, c: Vector2, rad: float, col: Color) -> void:
	var w := g.get_width()
	var h := g.get_height()
	for yy in range(maxi(0, floori(c.y - rad)), mini(h, ceili(c.y + rad))):
		for xx in range(maxi(0, floori(c.x - rad)), mini(w, ceili(c.x + rad))):
			var dd := Vector2(xx + 0.5 - c.x, yy + 0.5 - c.y).length() / rad
			if dd >= 1.0:
				continue
			var a := 1.0 - smoothstep(0.0, 1.0, dd)
			var sc := g.get_pixel(xx, yy)
			var s0 := scr.get_pixel(xx, yy)
			var k := col.a
			var r := sc.r + (s0.r * col.r * 1.5 * a + col.r * a * a * a * 0.25) * k
			var gg := sc.g + (s0.g * col.g * 1.5 * a + col.g * a * a * a * 0.25) * k
			var b := sc.b + (s0.b * col.b * 1.5 * a + col.b * a * a * a * 0.25) * k
			g.set_pixel(xx, yy, Color(minf(r, 1.0), minf(gg, 1.0), minf(b, 1.0), sc.a))

## Leak report of one civ style (header). Returns {"sprites", "l7", "l12", "bright", "dark"}.
func _civ_leaks(st: int, d: Dictionary) -> Dictionary:
	var id: String = CD.STYLES[st]["id"]
	var glass_set := {}
	for gc: Color in CA._glass({"id": id}):
		glass_set[gc.to_rgba32() | 0xff] = true
	for fc: Color in P.FIRE:
		glass_set[fc.to_rgba32() | 0xff] = true
	for gc2 in [P.GLOW, P.WHITE]:
		glass_set[(gc2 as Color).to_rgba32() | 0xff] = true
	var names: Array = d["sprites"].keys()
	names.sort()
	var tot := {"sprites": 0, "l7": 0, "l12": 0, "bright": 0, "dark": 0}
	var atlas: Image = d.get("glow", d["image"])
	for name: String in names:
		var e: Dictionary = d["sprites"][name]
		var wins: Array = e.get("windows", [])
		var lights: Array = e.get("lights", [])
		if wins.is_empty() and lights.is_empty():
			continue
		var r: Rect2i = e["rect"]
		var boxes: Array = wins.duplicate()
		for lp: Vector2i in lights:
			var fe := Rect2i(lp - Vector2i(5, 7), Vector2i(10, 9)).intersection(Rect2i(Vector2i.ZERO, r.size))
			if fe.has_area():
				boxes.append(fe)
		var glass := 0
		var l7 := 0
		var l12 := 0
		var bright := 0
		var cols := {}
		var seen := {}
		for b: Rect2i in boxes:
			for y in range(b.position.y, b.end.y):
				for x in range(b.position.x, b.end.x):
					var k := Vector2i(x, y)
					if seen.has(k):
						continue
					seen[k] = true
					var c := atlas.get_pixel(r.position.x + x, r.position.y + y)
					if c.a < 0.5:
						continue
					var key := c.to_rgba32() | 0xff
					if glass_set.has(key):
						glass += 1
						continue
					var g7 := _glass(c, 0.07) > 0.3
					var g12 := _glass(c, 0.12) > 0.3
					var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
					l7 += 1 if g7 else 0
					l12 += 1 if g12 else 0
					if g12 or lum >= 0.30:
						bright += 1 if not g12 else 0
						cols[key] = int(cols.get(key, 0)) + 1
		tot.sprites += 1
		tot.l7 += 1 if l7 > 0 else 0
		tot.l12 += 1 if l12 > 0 else 0
		tot.bright += 1 if bright > 0 else 0
		tot.dark += 1 if glass == 0 else 0
		if l12 > 0 or bright > 0 or glass == 0:
			var top: Array = []
			for k in cols:
				top.append([cols[k], k])
			top.sort()
			top.reverse()
			var ts := PackedStringArray()
			for i in mini(top.size(), 4):
				ts.append("#%08x x%d" % [top[i][1], top[i][0]])
			print("LK4 civleak %s %s win=%d fire=%d glass=%d leak07=%d leak12=%d bright=%d top=%s" % [id, name, wins.size(),
				lights.size(), glass, l7, l12, bright, " ".join(ts)])
	print("LK4 civleaks %s sprites=%d leaking07=%d leaking12=%d bright=%d dark=%d" % [id, tot.sprites, tot.l7, tot.l12,
		tot.bright, tot.dark])
	return tot

# --- Ports ----------------------------------------------------------------------------------------------

func _port_names() -> Array:
	var out: Array = []
	for k in ["dock", "harbour"]:
		for sd in [1, 0, 2, 3]:
			out.append(TBA.key_for(k, sd))
	return out

func _ports_row(mode: String) -> Image:
	var names := _port_names()
	var cells: Array = []
	var h := 0
	for n: String in names:
		h = maxi(h, (s.images[n + ".shadow"] as Image).get_height() + (s.images[n] as Image).get_height())
	h = mini(h, 300)
	var w := 0
	for n: String in names:
		var c := _port_cell(n, mode, h)
		cells.append(c)
		w += c.get_width()
	var row := Image.create(w, h, false, Image.FORMAT_RGBA8)
	row.fill(P.INK)
	var x := 0
	for c: Image in cells:
		row.blit_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i(x, 0))
		x += c.get_width()
	return row

## One port on a water / grass pad (water beyond its water side), its ground (.shadow), props, then at night the
## grade with its lamp pools and the .glow (+ .beacon) on top.
func _port_cell(n: String, mode: String, h: int) -> Image:
	var kind: String = TBA.parse(n)[0]
	var sd: int = TBA.parse(n)[1]
	var lay := TBA.layout(kind, sd)
	var cv: Vector2i = lay.canvas
	var w := cv.x + 12
	var ch := maxi(h, cv.y + 12)
	var im := Image.create(w, ch, false, Image.FORMAT_RGBA8)
	im.fill(BG)
	var o: Vector2i = lay.origin
	var foot := Vector2i(6 + o.x, ch - 6 - (cv.y - o.y))
	var f: Rect2i = lay.frame
	var fr := Rect2i(foot - o + f.position, f.size)
	var wc := Color("#3f7fae")
	match sd:
		0:
			im.fill_rect(Rect2i(0, 0, w, fr.position.y), wc)
		1:
			im.fill_rect(Rect2i(0, fr.end.y, w, ch - fr.end.y), wc)
		2:
			im.fill_rect(Rect2i(0, 0, fr.position.x, ch), wc)
		3:
			im.fill_rect(Rect2i(fr.end.x, 0, w - fr.end.x, ch), wc)
	if kind == "airport":
		for rp: Array in TBA.runway_parts():
			var pos := Vector2(foot) + TBA.runway_pos(int(rp[1]))
			_blend_at(im, String(rp[0]), Vector2i(pos))
	_blend_at(im, n + ".shadow", foot)
	_blend_at(im, n, foot)
	if mode == "day":
		return im
	var lights: Array = []
	for pr: Array in lay.props:
		var pn: String = pr[0]
		if TBA.LAMP_LIGHT.has(pn):
			var head: Vector2i = foot - o + (pr[1] as Vector2i) + (TBA.LAMP_HEAD[pn] as Vector2i)
			var ll: Array = TBA.LAMP_LIGHT[pn]
			lights.append(Vector4(head.x, head.y, float(ll[0]) * TPX, float(ll[1])))
	var g := _grade(im, lights, Rect2i(), 0.07)
	if kind == "airport":
		for rp: Array in TBA.runway_parts():
			var pos := Vector2(foot) + TBA.runway_pos(int(rp[1]))
			_blend_at(g, String(rp[0]) + ".glow", Vector2i(pos))
		_blend_at(g, n + ".beacon", foot)
	_blend_at(g, n + ".glow", foot)
	return g

## Airport (with its runway) + the player buildings for comparison.
func _air_row(mode: String) -> Image:
	var a := _port_cell("building/airport", mode, 0)
	var h := a.get_height()
	var cells: Array = [a]
	var w := a.get_width()
	for n: String in PLAYER:
		if not s.images.has(n):
			continue
		var c := _player_cell(n, mode, Vector2i((s.images[n] as Image).get_width() + 14, 200))
		cells.append(c)
		w += c.get_width()
	var row := Image.create(w, h, false, Image.FORMAT_RGBA8)
	row.fill(P.INK)
	var x := 0
	for c: Image in cells:
		row.blit_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i(x, h - c.get_height()))
		x += c.get_width()
	return row

func _player_cell(name: String, mode: String, cell: Vector2i) -> Image:
	var im := Image.create(cell.x, cell.y, false, Image.FORMAT_RGBA8)
	im.fill(BG)
	var src: Image = s.images[name]
	var o: Vector2i = s.origins[name]
	var foot := Vector2i(cell.x / 2 - src.get_width() / 2 + o.x, cell.y - 6 - src.get_height() + o.y)
	_blend_at(im, name + ".shadow", foot)
	_blend_at(im, name, foot)
	if mode == "day":
		return im
	var win := Rect2i()
	if s.windows.has(name):
		var r: Rect2i = s.windows[name]
		win = Rect2i(foot + r.position, r.size)
	var base_kind := name.trim_prefix("building/").get_slice(".", 0)
	var tl := Vector2(foot.x - (src.get_width() - 8) / 2, foot.y - (src.get_width() - 8) + 1)
	var lp: Array = []
	if _lit.has(base_kind):
		var sp: Array = _lit[base_kind]
		lp.append(Vector4(tl.x + sp[3].x * 32.0, tl.y + sp[3].y * 32.0, sp[0] * 32.0, sp[1]))
	var g := _grade(im, lp, win, 0.07)
	_blend_at(g, name + ".glow", foot)
	return g

func _blend_at(can: Image, n: String, foot: Vector2i) -> void:
	if not s.images.has(n):
		return
	var im: Image = s.images[n]
	var o: Vector2i = s.origins[n]
	can.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), foot - o)

## Port glow leaks (header): each .glow pixel with alpha >= 0.5 must sit over glass or a lamp of the base sprite
## (or its ground: runway / apron lights sit on the ground).
func _port_leaks() -> void:
	var lamp := {}
	for c: Color in [TR.GLASS, TR.GLASS_HI, P.FIRE[1], P.FIRE[2], P.FIRE[3], P.FIRE[4], P.WHITE, P.GLOW, TR.TAXI_BLUE,
			TR.BEACON_RED, TR.GREEN_LIGHT]:
		lamp[c.to_rgba32() | 0xff] = true
	var names := _port_names()
	names.append("building/airport")
	for rn in ["building/airport.rw_n", "building/airport.rw", "building/airport.rw_s"]:
		names.append(rn)
	var tl := [0, 0, 0, 0]
	var pairs: Array = []
	for n: String in names:
		for suf: String in [".glow", ".beacon"]:
			if s.images.has(n + suf):
				pairs.append([n, n + suf])
	for pr: Array in pairs:
		var n: String = pr[0]
		var gn: String = pr[1]
		var gi: Image = s.images[gn]
		var go: Vector2i = s.origins[gn]
		var bases: Array = [n]
		if s.images.has(n + ".shadow"):
			bases.append(n + ".shadow")
		var lit := 0
		var l7 := 0
		var l12 := 0
		var off := 0
		var cols := {}
		for y in gi.get_height():
			for x in gi.get_width():
				var gc := gi.get_pixel(x, y)
				if gc.a < 0.5:
					continue
				lit += 1
				var rel := Vector2i(x, y) - go
				var under := Color(0, 0, 0, 0)
				for bn: String in bases:
					var bi: Image = s.images[bn]
					var bp: Vector2i = rel + s.origins[bn]
					if bp.x >= 0 and bp.y >= 0 and bp.x < bi.get_width() and bp.y < bi.get_height():
						var bc := bi.get_pixel(bp.x, bp.y)
						if bc.a >= 0.5:
							under = bc
							break
				if under.a < 0.5:
					continue
				var key := under.to_rgba32() | 0xff
				if lamp.has(key):
					continue
				var g7 := _glass(under, 0.07) > 0.3
				var g12 := _glass(under, 0.12) > 0.3
				l7 += 1 if g7 else 0
				l12 += 1 if g12 else 0
				off += 1
				cols[key] = int(cols.get(key, 0)) + 1
		var top: Array = []
		for k in cols:
			top.append([cols[k], k])
		top.sort()
		top.reverse()
		var ts := PackedStringArray()
		for i in mini(top.size(), 5):
			ts.append("#%08x x%d" % [top[i][1], top[i][0]])
		print("LK4 portleak %s lit=%d leak07=%d leak12=%d off=%d top=%s" % [gn, lit, l7, l12, off, " ".join(ts)])
		tl[0] += 1
		tl[1] += l7
		tl[2] += l12
		tl[3] += off
	print("LK4 portleaks sprites=%d leak07=%d leak12=%d off=%d" % tl)

# --- Night grade (as tools/look_lk2b_sheet.gd) -----------------------------------------------------------

## grade.gdshader fragment() at darkness 1 (warm grade and vignette left out).
func _grade(src: Image, lights: Array, win: Rect2i, tol: float) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var dst := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var gmask := PackedFloat32Array()
	gmask.resize(w * h)
	var wr := win.grow(REACH) if win.size.x > 0 else Rect2i()
	if wr.size.x > 0:
		for yy in range(maxi(0, wr.position.y - 4), mini(h, wr.end.y + 4)):
			for xx in range(maxi(0, wr.position.x - 4), mini(w, wr.end.x + 4)):
				gmask[yy * w + xx] = _glass(src.get_pixel(xx, yy), tol)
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
static func _glass(c: Color, tol: float) -> float:
	if c.a < 0.5:
		return 0.0
	var keys := [Color(0.949, 0.525, 0.180), Color(1.0, 0.788, 0.290), Color(1.0, 0.953, 0.722)]
	var n := Vector3(c.r, c.g, c.b) / maxf(c.r, 0.05)
	var d := 9.0
	for k: Color in keys:
		d = minf(d, n.distance_to(Vector3(k.r, k.g, k.b) / k.r))
	return (1.0 - smoothstep(tol * 0.6, tol, d)) * smoothstep(0.30, 0.55, c.r)

# --- Stack + time ---------------------------------------------------------------------------------------

func _stack(before: String, after: String, out: String) -> void:
	var parts: Array = []
	for st in CD.STYLES.size():
		parts.append("civ_" + String(CD.STYLES[st]["id"]))
	parts.append_array(PARTS)
	for part: String in parts:
		var rows: Array = []
		for mode in ["day", "night"]:
			var a := Image.load_from_file("%s_%s_%s.png" % [before, part, mode])
			var b := Image.load_from_file("%s_%s_%s.png" % [after, part, mode])
			if a == null or b == null or a.is_empty() or b.is_empty():
				print("LK4 stack missing %s %s" % [part, mode])
				continue
			var w := a.get_width() + 6 + b.get_width()
			var h := maxi(a.get_height(), b.get_height())
			var r := Image.create(w, h, false, Image.FORMAT_RGBA8)
			r.fill(Color(1, 1, 1))
			r.blit_rect(a, Rect2i(Vector2i.ZERO, a.get_size()), Vector2i.ZERO)
			r.blit_rect(b, Rect2i(Vector2i.ZERO, b.get_size()), Vector2i(a.get_width() + 6, 0))
			rows.append(r)
		if rows.is_empty():
			continue
		var tw := 0
		var th := 0
		for r: Image in rows:
			tw = maxi(tw, r.get_width())
			th += r.get_height() + 6
		var g := Image.create(tw, th, false, Image.FORMAT_RGBA8)
		g.fill(Color(1, 1, 1))
		var y := 0
		for r: Image in rows:
			g.blit_rect(r, Rect2i(Vector2i.ZERO, r.get_size()), Vector2i(0, y))
			y += r.get_height() + 6
		g.save_png("%s_%s_1x.png" % [out, part])
		var g2 := g.duplicate()
		g2.resize(g.get_width() * 2, g.get_height() * 2, Image.INTERPOLATE_NEAREST)
		g2.save_png("%s_%s_2x.png" % [out, part])
		print("LK4 stack %s %dx%d" % [part, g.get_width(), g.get_height()])

func _time() -> void:
	for st in CD.STYLES.size():
		var best := 1e9
		for i in 3:
			var t0 := Time.get_ticks_usec()
			CA.build_style(st)
			best = minf(best, (Time.get_ticks_usec() - t0) / 1000.0)
		print("LK4T civ %s best_ms=%.1f" % [CD.STYLES[st]["id"], best])
	var A = load("res://game/art/art.gd")
	var tb := 1e9
	var tt := 1e9
	for i in 3:
		var t0 := Time.get_ticks_usec()
		var ss = A.build(A.ART_SEED, true)
		tb = minf(tb, (Time.get_ticks_usec() - t0) / 1000.0)
		tt = minf(tt, float(ss.ms.get("transport", 0.0)))
	print("LK4T art best_ms=%.1f transport_ms=%.1f" % [tb, tt])
