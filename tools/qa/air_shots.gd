extends SceneTree
## navy-n7b proof shots and numbers for the four warplanes (game/art/air_art.gd, drawn by game/army_view.gd through
## air_skins / army_art.air_look), in one run:
##   1. bake report (cold, before the game boots): ms total and per plane (model+bake, upload), texture memory
##   2. facing sheets: every plane at its 8 facings, flying (shadow offset on the ground), over grass and over water,
##      day and night (the grade shader's night as tools/qa/ship_shots.gd paints it), scaled to the window size
##   3. the running game (main.tscn) on tests/test_air.gd air_arena (home airport + docks), with a sea painted away
##      from home and a dock + a destroyer moored beside the home airport (shot-only edits before the view attaches):
##        park   8 planes (2 of each) parked on the airport, the destroyer at the dock (scale), day + night
##        land   the 8 holding over grass (bodies lifted, shadows on the ground), day + night
##        sea    the 8 holding over the sea, day + night
##        crash  a bomber and a fighter shot down over the sea (flash where they flew, burnt wreck below)
##   4. FPS A/B in the running game: a still camera over the land point, zoom 1, day; REPS times: a window with no
##      plane at all, then 30 planes recruited (10 squads x 3) and sent to hold over 10 points in view, a window with
##      them flying, then removed (Army.kill: no wreck)
##   godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/air_shots.gd --no-title -- \
##     --out=shots/air --tag=1280x720 [--reps=3] [--win=4]
## Writes <out>/air_<name>_<tag>.png. Prints "AIRSHOTS .." lines, "AIRFPS rep=.." lines, ONE verdict line
##   AIRFPS none=<fps> fly=<fps> drop=<%> view_none_us=<us> view_fly_us=<us> aloft=<n> cap=3% VERDICT ok|OVER|BAD
## and ONE closing line "AIRSHOTS errors: N" (script errors + setup failures; 0 = good). Cloud: tools/cloud_air_shots.sh.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Air = preload("res://sim/army/air.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const Explore = preload("res://sim/explore.gd")
const TA = preload("res://tests/test_air.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const AirA = preload("res://game/art/air_art.gd")
const AirS = preload("res://game/art/air_skins.gd")
const ArmyA = preload("res://game/art/army_art.gd")
const SA = preload("res://game/art/ship_art.gd")

const TS := 32
const DARK := 0.9                # night darkness (night_overlay at midnight is ~0.9), as tools/qa/ship_shots.gd
const NIGHT_COL := Color(0.29, 0.35, 0.60)
const LIGHT_COL := Color(1.0, 0.71, 0.35)
const SUN := Vector2(0.6, 0.3)    # army_view PLANE_SUN
const SHEET_ALT := 22            # the sheet's flying height (px; army_view PLANE_ALT)
const KINDS := ["scout_plane", "fighter", "bomber", "air_transport"]
## points, tiles from home (air_arena: grass x+5..100, y-40..40; river x+12..15; home airport at x+20, y-30)
const LAND := Vector2i(36, -8)
const SEA0 := Vector2i(42, -52)  # the painted sea, corners inclusive
const SEA1 := Vector2i(68, -22)
const SEA := Vector2i(55, -38)
const SPREAD := [Vector2i(-3, -2), Vector2i(3, -2), Vector2i(-3, 2), Vector2i(3, 2)]
const FPS_PTS := [Vector2i(-8, -4), Vector2i(0, -5), Vector2i(8, -4), Vector2i(-10, 1), Vector2i(-3, 0),
	Vector2i(4, 1), Vector2i(10, 0), Vector2i(-6, 5), Vector2i(1, 6), Vector2i(8, 5)]
const FPS_SQUADS := 10
const FPS_PER := 3
const CAP_PCT := 3.0
const FAST := 4                  # sim speed while planes travel (1 for every shot and measured window)
const GIVE_UP_S := 60.0

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("AIRSHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var c
var out := "shots/air"
var tag := "x"
var reps := 3
var win := 4.0
var _errs := Errs.new()
var _fails := 0
var _t := 0.0
var _t_all := 0.0
var _slow_last := -1
var _boot := true
var _h := Vector2i.ZERO
var _bid := 0
var _group: Array = []           # [row, squad] of the 8 shot planes
var _ship := -1
var _q: Array = []
var _step := {}
var _fps_rows: Array = []
var _fps_sqs: Array = []
var _m_t0 := -1
var _m_frames := 0
var _m_view := 0
var _m_aloft := 0
var _res := {"none": [], "fly": [], "vnone": [], "vfly": [], "aloft": []}

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--reps="):
			reps = maxi(1, int(a.substr(7)))
		elif a.begins_with("--win="):
			win = maxf(1.0, float(a.substr(6)))
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DirAccess.make_dir_recursive_absolute(out)
	_bake_report()
	_sheets()
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _fail(msg: String) -> void:
	_fails += 1
	print("AIRSHOTS FAIL: " + msg)

# --- 1. bake report --------------------------------------------------------------------------------------------

func _bake_report() -> void:
	var rep: Dictionary = AirS.prebake()
	var parts: Array = []
	for k: String in AirA.kinds():
		parts.append("%s %.1f (model+bake %.1f, upload %.1f)" % [k, float(rep.per[k]), float(AirA.build_ms.get(k, 0.0)),
			float(AirA.tex_ms.get(k, 0.0))])
	print("AIRSHOTS bake ms total=%.1f | %s" % [float(rep.ms), " | ".join(parts)])
	var kb: Array = []
	for k: String in AirA.kinds():
		kb.append("%s %.1f KB" % [k, AirA.tex_bytes(k) / 1024.0])
	print("AIRSHOTS texture memory %d bytes (%.2f MB, RGBA8 body+flag+glow+shadow x 8 facings) | %s" % [int(rep.bytes),
		int(rep.bytes) / 1048576.0, " | ".join(kb)])
	var d0: Rect2 = SA.hit_of("destroyer", 0)
	for k: String in AirA.kinds():
		var h0: Rect2 = AirA.hit_of(k, 0)
		var h2: Rect2 = AirA.hit_of(k, 2)
		var im: Image = AirA.look(k, 0).img
		print("AIRSHOTS size %s: hit E %dx%d, S %dx%d, image E %dx%d, lights %d | destroyer hit E %dx%d" % [k, h0.size.x,
			h0.size.y, h2.size.x, h2.size.y, im.get_width(), im.get_height(), AirA.lights(k, 0).size(), d0.size.x, d0.size.y])

# --- 2. facing sheets ------------------------------------------------------------------------------------------

## 640x360 at 1x (scaled 2x for 1280x720, 3x for 1920x1080): one row per plane (scout, fighter, bomber, transport),
## its 8 facings E, SE, S, SW, W, NW, N, NE left to right; grass on the left half, water on the right.
func _sheets() -> void:
	var sc := 3 if tag.begins_with("1920") else 2
	var day: Image = _ground(20, 12, func(col: int, _r: int) -> bool: return col >= 10).get_region(Rect2i(0, 0, 640, 360))
	var glow := Image.create(640, 360, false, Image.FORMAT_RGBA8)
	var lights: Array = []
	var off := Vector2i((SUN * SHEET_ALT + Vector2(2, 2)).round())
	var up := 0
	var dn := 0
	for k: String in KINDS:
		for fi in 8:
			var lk: Dictionary = AirA.look(k, fi)
			up = maxi(up, SHEET_ALT + Vector2i(lk.org).y)
			dn = maxi(dn, off.y + (lk.shadow as Image).get_height() - Vector2i(lk.sh_org).y)
	var rh := 90
	if up + dn > rh:
		print("AIRSHOTS sheet: tallest plane + shadow %d px > row %d px (overlaps the next row)" % [up + dn, rh])
	for r in KINDS.size():
		var k: String = KINDS[r]
		for fi in 8:
			var g := Vector2i(fi * 80 + 34, r * rh + maxi(0, (rh - (up + dn)) / 2) + up)
			var lk: Dictionary = AirA.look(k, fi)
			var tx: Dictionary = AirS.texture_for(k, fi)
			if Vector2i(tx.org) != Vector2i(lk.org) or (tx.body as Texture2D).get_width() != (lk.img as Image).get_width():
				_fail("%s %d: texture_for disagrees with the baked look" % [k, fi])
			var b := g - Vector2i(0, SHEET_ALT) - Vector2i(lk.org)
			_blit(day, lk.shadow, g + off - Vector2i(lk.sh_org))
			_blit(day, lk.img, b)
			_blit(day, _tinted(lk.flag, ArmyA.team_tint(r)), b)
			_blit(glow, lk.glow, b)
			for l: Array in AirA.lights(k, fi):
				lights.append([Vector2(g - Vector2i(0, SHEET_ALT)) + (l[0] as Vector2), float(l[1]) * TS, float(l[2])])
	_save(Px.scaled(day, sc), "sheet_day")
	_save(Px.scaled(_night(day, lights, glow), sc), "sheet_night")
	print("AIRSHOTS sheet: rows scout, fighter, bomber, transport; facings E..NE; scale %dx; flying %d px (game 22), shadow at +%d,%d" % [sc, SHEET_ALT, off.x, off.y])

func _save(im: Image, name: String) -> void:
	var p := out.path_join("air_%s_%s.png" % [name, tag])
	if im.save_png(p) != OK:
		_fail("save failed: " + p)
		return
	print("AIRSHOTS shot %s %dx%d -> %s" % [name, im.get_width(), im.get_height(), p])

## A cols x rows tile ground: water where wet(c, r), grass elsewhere, sand on land tiles touching water.
func _ground(cols: int, rows: int, wet: Callable) -> Image:
	var im := Image.create(cols * TS, rows * TS, false, Image.FORMAT_RGBA8)
	for r in rows:
		for col in cols:
			var w: bool = wet.call(col, r)
			var shore := false
			if not w:
				for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var q := Vector2i(col, r) + d
					if q.x >= 0 and q.y >= 0 and q.x < cols and q.y < rows and wet.call(q.x, q.y):
						shore = true
			var ramp: Array = P.WATER if w else (P.SAND if shore else P.GRASS)
			var base: Color = ramp[2]
			im.fill_rect(Rect2i(col * TS, r * TS, TS, TS), base)
			for i in 14:
				var h := Px.hash3(col * 31 + i, r * 17 + i * 3, 77)
				var x := col * TS + h % TS
				var y := r * TS + (h / TS) % TS
				if w:
					im.fill_rect(Rect2i(x, y, 3, 1), (ramp[3] as Color).lerp(base, 0.3))
				else:
					im.set_pixel(x, y, ramp[3] if i % 2 == 0 else ramp[1])
	return im

func _blit(dst: Image, src: Image, at: Vector2i) -> void:
	var sr := src
	if sr.get_format() != dst.get_format() or sr.has_mipmaps():
		sr = src.duplicate() as Image
		sr.clear_mipmaps()
		sr.convert(dst.get_format())
	dst.blend_rect(sr, Rect2i(Vector2i.ZERO, sr.get_size()), at)

func _tinted(im: Image, t: Color) -> Image:
	var o: Image = im.duplicate()
	for y in o.get_height():
		for x in o.get_width():
			var col := o.get_pixel(x, y)
			if col.a > 0.0:
				o.set_pixel(x, y, Color(col.r * t.r, col.g * t.g, col.b * t.b, col.a))
	return o

## The grade shader's night (darkness DARK) over `day`, lights [[Vector2 px, radius px, strength]], then `glow`.
func _night(day: Image, lights: Array, glow: Image) -> Image:
	var w := day.get_width()
	var h := day.get_height()
	var lit := PackedFloat32Array()
	lit.resize(w * h)
	for l: Array in lights:
		var p: Vector2 = l[0]
		var rad: float = l[1]
		for y in range(maxi(0, int(p.y - rad)), mini(h, int(p.y + rad) + 1)):
			for x in range(maxi(0, int(p.x - rad)), mini(w, int(p.x + rad) + 1)):
				var a := clampf(1.0 - Vector2(x, y).distance_to(p) / rad, 0.0, 1.0)
				lit[y * w + x] += a * a * float(l[2])
	var o := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var col := day.get_pixel(x, y)
			var li := minf(lit[y * w + x], 1.0)
			var gl := col.r * 0.299 + col.g * 0.587 + col.b * 0.114
			var nc := Color(gl, gl, gl).lerp(col, 0.5) * NIGHT_COL * 1.25
			var g := col.lerp(nc, DARK * (1.0 - 0.92 * li))
			g += LIGHT_COL * (li * li * (0.06 + 0.42 * DARK))
			o.set_pixel(x, y, Color(minf(g.r, 1.0), minf(g.g, 1.0), minf(g.b, 1.0), 1.0))
	_blit(o, glow, Vector2i.ZERO)
	return o

# --- 3 + 4. the running game ----------------------------------------------------------------------------------

func _process(d: float) -> bool:
	_t += d
	_t_all += d
	if _boot:
		if _t < 3.0:
			return false
		_boot = false
		_build()
		_plan()
		_next()
		return false
	if _t_all > 900.0:
		_fail("gave up after 900 s in step %s" % str(_step.get("k", "?")))
		_step = {"k": "end"}
	if s != null:
		_light(bool(_step.get("night", false)))
	var av = main.army_view if main != null else null
	if av != null and int(av.last_usec) > 4000 and int(av.last_usec) != _slow_last:
		_slow_last = int(av.last_usec)
		print("AIRSHOTS slow view frame %d us in step %s t %.2f s" % [_slow_last, str(_step.get("name", _step.get("k", "?"))), _t])
	match String(_step.get("k", "end")):
		"shot":
			if _step.get("follow", "") != "" and _t < float(_step.settle) - 0.5:
				_follow(String(_step.follow))
			if _t > float(_step.settle):
				_shot(String(_step.name))
				_next()
		"fly":
			_follow("group")
			var n := _near(_live_group(), Vector2i(_step.to), 6)
			if n >= _live_group().size() or _t > GIVE_UP_S:
				if n < _live_group().size():
					_fail("fly %s: only %d of %d planes holding there after %.0f s" % [_step.name, n, _live_group().size(), _t])
				s.speed = 1
				_next()
		"crash":
			_crash()
			_next()
		"fps_up":
			var n := _near(_fps_rows, _h + LAND, 13)
			if n >= _fps_rows.size() - 3 or _t > GIVE_UP_S:
				s.speed = 1
				_next()
		"fps_meas":
			_measure()
		"fps_down":
			for u: int in _fps_rows:
				if s.army.is_live(u):
					s.army.kill(u)
			_fps_rows = []
			_next()
		_:
			_finish()
			return true
	return false

func _plan() -> void:
	_q = [
		{"k": "shot", "name": "park_day", "night": false, "zoom": 1.5, "follow": "park", "settle": 2.0},
		{"k": "shot", "name": "park_night", "night": true, "zoom": 1.5, "follow": "park", "settle": 1.5},
		{"k": "shot", "name": "park_zoom_day", "night": false, "zoom": 3.0, "follow": "berth", "settle": 1.5},
		{"k": "fly", "name": "land", "to": _h + LAND},
		{"k": "shot", "name": "land_day", "night": false, "zoom": 1.5, "follow": "group", "settle": 2.0},
		{"k": "shot", "name": "land_night", "night": true, "zoom": 1.5, "follow": "group", "settle": 1.5},
		{"k": "shot", "name": "land_zoom_day", "night": false, "zoom": 3.0, "follow": "group", "settle": 1.5},
		{"k": "fly", "name": "sea", "to": _h + SEA},
		{"k": "shot", "name": "sea_day", "night": false, "zoom": 1.5, "follow": "group", "settle": 2.0},
		{"k": "shot", "name": "sea_night", "night": true, "zoom": 1.5, "follow": "group", "settle": 1.5},
		{"k": "shot", "name": "sea_zoom_night", "night": true, "zoom": 3.0, "follow": "group", "settle": 1.5},
		{"k": "shot", "name": "precrash", "night": false, "zoom": 2.0, "follow": "group", "settle": 1.0, "save": false},
		{"k": "crash"},
		{"k": "shot", "name": "crash_day", "night": false, "zoom": 2.0, "follow": "", "settle": 0.35},
		{"k": "shot", "name": "crash_later_day", "night": false, "zoom": 2.0, "follow": "", "settle": 1.5},
		{"k": "fps_down", "group": true},
	]
	for r in reps:
		_q.append({"k": "fps_meas", "mode": "none", "rep": r})
		_q.append({"k": "fps_up", "rep": r})
		_q.append({"k": "fps_meas", "mode": "fly", "rep": r})
		_q.append({"k": "fps_down", "rep": r})
	_q.append({"k": "end"})

func _next() -> void:
	_t = 0.0
	_step = _q.pop_front() if not _q.is_empty() else {"k": "end"}
	var k := String(_step.get("k", "end"))
	if s == null:
		return
	_light(bool(_step.get("night", false)))
	match k:
		"shot":
			_follow(String(_step.follow) if _step.follow != "" else "")
			_zoom(float(_step.zoom))
		"fly":
			var to: Vector2i = _step.to
			var i := 0
			var sqs: Array = []
			for g: Array in _group:
				if s.army.is_live(int(g[0])) and not sqs.has(int(g[1])):
					sqs.append(int(g[1]))
			for sq: int in sqs:
				var p: Vector2i = to + SPREAD[i % SPREAD.size()]
				var e := _order(sq, p)
				if e != "":
					_fail("order squad %d to %s: %s" % [sq, p, e])
				i += 1
			s.speed = FAST
			_follow("group")
			_zoom(1.0)
		"fps_down":
			if bool(_step.get("group", false)):
				for g: Array in _group:
					if s.army.is_live(int(g[0])):
						s.army.kill(int(g[0]))
				if _ship >= 0 and s.army.is_live(_ship):
					s.army.kill(_ship)
		"fps_up":
			_fps_recruit()
			s.speed = FAST
			_centre(_px(_h + LAND))
			_zoom(1.0)
		"fps_meas":
			s.speed = 1
			_centre(_px(_h + LAND))
			_zoom(1.0)
			_m_t0 = -1
			_m_frames = 0
			_m_view = 0
			_m_aloft = 0

func _zoom(z: float) -> void:
	main.command._z_t = 1.0
	main._set_zoom(z)

func _light(night: bool) -> void:
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = (Defs.NIGHT_START + 30 * 40) if night else (Defs.DAY_TICKS * 3 / 10)

# --- world ---------------------------------------------------------------------------------------------------

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	var d: Array = TA.air_arena()
	s = d[0]
	c = d[1]
	_h = d[2]
	_bid = int(d[5])
	if int(d[3]) == 0:
		_fail("home airport not built")
	s.enqueue({"type": "difficulty", "tick": s.tick, "value": Defs.Difficulty.CHILL})
	c.add_colonists(250)
	for item in ArmsScr.ARMS_COUNT:
		c.arms.add(item, 0, 200)
	c.stock[Defs.Res.FUEL] += 50000
	s.transport.ports[int(d[3])].berths = 40   # navy-n10: a grown airport (8 + 30 planes based; 3 berths by default)
	TH.paint(s.world, _h.x + SEA0.x, _h.y + SEA0.y, _h.x + SEA1.x, _h.y + SEA1.y, Defs.Terrain.WATER)
	# a dock on the river beside the home airport, so the parked planes have a dock and a warship next to them
	var dock := -1
	for dy: int in [-21, -19, -23, -25, -27, -31]:
		var id: int = c.place_checked("dock", _h.x + 10, _h.y + dy)
		if id > 0:
			c.debug_complete(id)
			dock = dy
			break
	if dock == -1:
		_fail("no dock fits beside the home airport")
	main._attach(s)
	var g = s.players[int(main.me)].goals
	if g != null:
		g.dismissed = true
	var al = main.get_node_or_null("Alerts")
	if al != null and "goal_ui" in al and al.goal_ui != null:
		al.goal_ui.refresh()
	if "wp_markers" in main and main.wp_markers != null:
		main.wp_markers.visible = false
	main.hud_hidden = true   # F1 clean screen: no HUD, survival bar or squad chips over the planes
	main.set_hand("")
	main.mouse_override = Vector2(-4000, -4000)
	_sight()
	var a = s.army
	var sq: int = a.squads.create(AD.Faction.PLAYER)
	for dy: int in [dock + 3, dock + 5, dock - 2, dock + 8, dock - 5]:
		_ship = a.spawn_ship("destroyer", AD.Faction.PLAYER, _h.x + 13, _h.y + dy, sq)
		if _ship >= 0:
			break
	if _ship < 0:
		_fail("destroyer spawn refused on the river by the dock")
	for k: String in KINDS:
		var rows := _recruit(k, 2)
		for u: int in rows:
			_group.append([u, int(a.squad[u])])
	if _group.size() != 8:
		_fail("recruited %d of 8 shot planes" % _group.size())
	print("AIRSHOTS world tag=%s tick %d home %s airport bid %d dock dy %d destroyer row %d planes %d, %d ms" % [tag,
		s.tick, _h, _bid, dock, _ship, _group.size(), Time.get_ticks_msec() - t0])

## Recruit n planes of `cls` at the home airport; the new rows.
func _recruit(cls: String, n: int) -> Array:
	var a = s.army
	var before := {}
	for u in a.n:
		if a.state[u] != AD.St.FREE:
			before[u] = true
	var e: String = TA.rec(s, _bid, cls, n)
	if e != "":
		_fail("recruit %d %s: %s" % [n, cls, e])
	var rows: Array = []
	for u in a.n:
		if a.state[u] != AD.St.FREE and not before.has(u):
			rows.append(u)
	return rows

func _order(sq: int, p: Vector2i) -> String:
	s.army.sim = s
	var e: String = Air.order(s.army, sq, "go", posmod(p.x, Defs.WORLD_W), clampi(p.y, 0, Defs.WORLD_H - 1))
	s.army.sim = null
	return e

## Vision sources over the whole stage (shot-only: the mapfog is lit by the hero, colonists and buildings only).
func _sight() -> void:
	var ex = s.players[int(main.me)].explore
	if ex == null:
		return
	for yy in range(-60, 13, 12):
		for xx in range(-6, 81, 12):
			var tx: int = posmod(_h.x + xx, Defs.WORLD_W)
			var ty: int = clampi(_h.y + yy, 0, Defs.WORLD_H - 1)
			ex._move(Vector3i(-1, -1, 0), Vector3i(tx / Explore.CELL, ty / Explore.CELL, Explore.COLONIST_VISION))
	ex._settle(s.world)

# --- camera --------------------------------------------------------------------------------------------------

func _live_group() -> Array:
	var rows: Array = []
	for g: Array in _group:
		if s.army.is_live(int(g[0])):
			rows.append(int(g[0]))
	return rows

func _tile(u: int) -> Vector2i:
	return Vector2i(int(s.army.x[u]) >> 8, int(s.army.y[u]) >> 8)

func _px(t: Vector2i) -> Vector2:
	var tp := float(Defs.TILE_PX)
	return Vector2(posmod(t.x, Defs.WORLD_W) * tp + tp * 0.5, t.y * tp + tp * 0.5)

## Airborne rows of `rows` within r tiles of p.
func _near(rows: Array, p: Vector2i, r: int) -> int:
	var n := 0
	for u: int in rows:
		if not s.army.is_live(u) or (int(s.army.flags[u]) & AD.F_AIRBORNE) == 0:
			continue
		var t := _tile(u)
		if absi(Defs.wrap_dx(t.x, p.x)) <= r and absi(t.y - p.y) <= r:
			n += 1
	return n

func _centre(px: Vector2) -> void:
	var w := float(Defs.WORLD_W * Defs.TILE_PX)
	main.command.centre_on(Vector2(fposmod(px.x, w), px.y))

## The camera on the mean of: "group" the live shot planes (lifted 16 px, between the bodies and their shadows, when aloft), "park" the
## shot planes + the destroyer, "berth" the shot planes only.
func _follow(what: String) -> void:
	if what == "":
		return
	var rows := _live_group()
	if what == "park" and _ship >= 0 and s.army.is_live(_ship):
		rows.append(_ship)
	if rows.is_empty():
		return
	var a = s.army
	var w := float(Defs.WORLD_W)
	var f := Vector2(float(a.x[rows[0]]) / AD.SUB, float(a.y[rows[0]]) / AD.SUB)
	var sx := 0.0
	var sy := 0.0
	var up := 0
	for u: int in rows:
		sx += fposmod(float(a.x[u]) / AD.SUB - f.x + w * 0.5, w) - w * 0.5
		sy += float(a.y[u]) / AD.SUB - f.y
		if (int(a.flags[u]) & AD.F_AIRBORNE) != 0:
			up += 1
	f += Vector2(sx / rows.size(), sy / rows.size())
	var tp := float(Defs.TILE_PX)
	_centre(Vector2(f.x * tp, f.y * tp - (16.0 if up * 2 > rows.size() else 0.0)))

# --- shots, crash, FPS ---------------------------------------------------------------------------------------

func _shot(name: String) -> void:
	var av = main.army_view
	var rows: Array = []
	for u: int in _live_group():
		rows.append("%s@%s air=%d alt=%.0f vis=%d" % [AD.UNITS[int(s.army.kind[u])].id, _tile(u),
			1 if (int(s.army.flags[u]) & AD.F_AIRBORNE) != 0 else 0, av._alt[u] if u < av._alt.size() else -9.0,
			av._vis[u] if u < av._vis.size() else -1])
	if not bool(_step.get("save", true)):
		return
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("air_%s_%s.png" % [name, tag])
	if img.save_png(p) != OK:
		_fail("save failed: " + p)
	print("AIRSHOTS shot %s tick %d day_time %d zoom %.2f t %.1f s planes %d | %s -> %s" % [name, s.tick, s.day_time,
		float(main.zoom), _t, rows.size(), " | ".join(rows), p])

## A bomber and a fighter of the group shot down where they fly (hp 0, Army._die "shot down", as a hit does).
func _crash() -> void:
	var a = s.army
	var done: Array = []
	for want: String in ["bomber", "fighter"]:
		for u: int in _live_group():
			if AD.UNITS[int(a.kind[u])].id == want and not done.has(u):
				a.hp[u] = 0
				a._die(u, -1, "shot down")
				done.append(u)
				break
	print("AIRSHOTS crash rows %s (live after: %d)" % [str(done), _live_group().size()])

func _fps_recruit() -> void:
	var cls := ["fighter", "bomber", "scout_plane", "air_transport"]
	_fps_rows = []
	_fps_sqs = []
	for item in ArmsScr.ARMS_COUNT:   # the shot planes used up the kit; every FPS plane must recruit
		c.arms.add(item, 0, 500)
	for i in FPS_SQUADS:
		var rows := _recruit(cls[i % cls.size()], FPS_PER)
		if rows.is_empty():
			continue
		_fps_rows.append_array(rows)
		var sq := int(s.army.squad[rows[0]])
		_fps_sqs.append(sq)
		var e := _order(sq, _h + LAND + FPS_PTS[i % FPS_PTS.size()])
		if e != "":
			_fail("fps order squad %d: %s" % [sq, e])
	if _fps_rows.size() != FPS_SQUADS * FPS_PER:
		_fail("fps: recruited %d of %d planes" % [_fps_rows.size(), FPS_SQUADS * FPS_PER])

func _measure() -> void:
	if _t < 1.0:
		return
	var now := Time.get_ticks_usec()
	if _m_t0 < 0:
		_m_t0 = now
		return
	_m_frames += 1
	_m_view += int(main.army_view.last_usec)
	var mode := String(_step.mode)
	if mode == "fly":
		_m_aloft = maxi(_m_aloft, _near(_fps_rows, _h + LAND, 20))
	if now - _m_t0 < int(win * 1e6):
		return
	var secs := (now - _m_t0) / 1e6
	var fps := _m_frames / secs
	var vus := float(_m_view) / maxi(1, _m_frames)
	(_res[mode] as Array).append(fps)
	(_res["v" + mode] as Array).append(vus)
	if mode == "fly":
		(_res.aloft as Array).append(_m_aloft)
	print("AIRFPS rep=%d %s fps=%.2f frames=%d secs=%.2f view_us=%.0f aloft=%d live=%d" % [int(_step.rep), mode, fps,
		_m_frames, secs, vus, _m_aloft, _fps_rows.size()])
	_next()

static func _median(v: Array) -> float:
	if v.is_empty():
		return 0.0
	var o := v.duplicate()
	o.sort()
	return float(o[o.size() / 2])

func _finish() -> void:
	var fn := _median(_res.none)
	var ff := _median(_res.fly)
	var drop := (fn - ff) / fn * 100.0 if fn > 0.0 else 0.0
	var aloft := int(_median(_res.aloft))
	var verdict := "ok"
	if (_res.none as Array).size() < reps or (_res.fly as Array).size() < reps or aloft < FPS_SQUADS * FPS_PER - 3:
		verdict = "BAD"
	elif drop > CAP_PCT:
		verdict = "OVER"
	print("AIRFPS none=%.2f fly=%.2f drop=%.2f%% view_none_us=%.0f view_fly_us=%.0f aloft=%d cap=%.0f%% reps=%d win=%.1fs VERDICT %s" % [
		fn, ff, drop, _median(_res.vnone), _median(_res.vfly), aloft, CAP_PCT, reps, win, verdict])
	var av = main.army_view if main != null else null
	print("AIRSHOTS errors: %d%s view worst %d us" % [_errs.count + _fails, "" if _fails == 0 else " (%d setup failures)" % _fails,
		av.worst_usec if av != null else -1])
