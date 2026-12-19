extends SceneTree
## Navy N2 proof shots: the three warships (patrol boat, destroyer, landing craft) sailing in the running game
## (main.tscn, game/army_view.gd drawing them), day and night, at 1x and zoomed in. Pattern of tools/army_view_tool.gd
## (--shots): a fresh CHILL game run 2 minutes, a sea painted away from home before the view attaches (shot-only
## edits to the tool's own sim), vision sources over it (soldiers light no mapfog), the free camera on the ships.
## Each job removes the last job's ships (Army.kill: "removed", no wreck), spawns a fresh three in three lanes
## 2 tiles apart at the sea's west end and orders each along its lane (Army.sail, a two-point route from its own tile
## to the east end: WaterRoute.validate wants the start too), so
## every shot shows all three close together whatever their speeds.
##   godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/ship_view_shots.gd --no-title -- \
##     --out=shots/ships --tag=1280x720
## Writes <out>/ship_<job>_<tag>.png; prints "SHIPVIEW <job> .." per shot (each ship: kind, tile, state, route kept,
## tiles sailed) and ONE closing line "SHIPVIEW SHOTS errors: N" (script errors + setup failures; 0 = good).
## Cloud: tools/cloud_ship_shots.sh.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Explore = preload("res://sim/explore.gd")

const PRE_TICKS := 2 * 60 * Defs.TICK_RATE
const ZOOM_IN := 2.0
const SETTLE_S := 2.2         # after the order: long enough to be under way and spread a little, short of the far end
const HOLD_S := 0.6           # the camera stops following this long before the shot (a still camera, as a player
                              # watching sees it; the night overlay reads the camera one frame late, see _lamp_report)
const MIN_SAILED := 5         # ... and the slowest of the three at least this many tiles from where it spawned
const GIVE_UP_S := 9.0
const BW := 78                # painted box: 2 grass, 2 sand, then water; two small islands off the lanes
const BH := 30
const LANE_GAP := 2           # lanes 2 tiles apart: all three clear of the HUD at the zoomed shot
const KINDS := ["patrol_boat", "destroyer", "landing_craft"]

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("SHIPVIEW error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots/ships"
var tag := "x"
var _errs := Errs.new()
var _t := 0.0
var _pxf := Vector2.ZERO        # canvas origin last frame, for the per-frame camera step
var _dxf := Vector2.ZERO
var _fd := 0.0
var _boot := true
var _ok := true
var _home := Vector2i.ZERO
var _box := Vector2i(-1, -1)
var _jobs: Array = [
	{"name": "day_1x", "night": false, "zoom": 1.0},
	{"name": "day_zoom", "night": false, "zoom": ZOOM_IN},
	{"name": "night_1x", "night": true, "zoom": 1.0},
	{"name": "night_zoom", "night": true, "zoom": ZOOM_IN},
]
var _j := -1
var _ships := PackedInt32Array()
var _start: Array = []        # Vector2i spawn tile per ship of _ships

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	Engine.max_fps = 0
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	_t += d
	if _boot:
		if _t < 3.0:
			return false
		_boot = false
		_build()
		_next()
		return false
	if _j >= _jobs.size():
		var av = main.get("army_view")
		print("SHIPVIEW SHOTS errors: %d%s view worst %d us" % [_errs.count + (0 if _ok else 1),
			"" if _ok else " (setup failed)", av.worst_usec if av != null else -1])
		return true
	var job: Dictionary = _jobs[_j]
	var cxf: Vector2 = main.get_viewport().get_canvas_transform().origin
	_dxf = cxf - _pxf
	_pxf = cxf
	_fd = d
	_light(bool(job.night))
	if _t < SETTLE_S - HOLD_S:
		_track()
	if _t > SETTLE_S and (_slowest() >= MIN_SAILED or _t > GIVE_UP_S):
		_shot(String(job.name))
		_next()
	return false

# --- world ---------------------------------------------------------------------------------------------------

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	s = Sim.new()
	s.new_game(4242)
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in PRE_TICKS:
		s.step()
	_home = s.colony.home
	_box = _find()
	if _box.x >= 0 or _box.y >= 0:
		_paint()
	main._attach(s)
	# Shot-only, as tools/army_view_tool.gd: no goal strip, no waypoint pins, no hand cursor in the frame.
	var g = s.players[int(main.me)].goals
	if g != null:
		g.dismissed = true
	var al = main.get_node_or_null("Alerts")
	if al != null and "goal_ui" in al and al.goal_ui != null:
		al.goal_ui.refresh()
	if "wp_markers" in main and main.wp_markers != null:
		main.wp_markers.visible = false
	main.set_hand("")
	main.mouse_override = Vector2(-4000, -4000)
	_sight()
	print("SHIPVIEW world tag=%s tick %d home %s sea box %s (%dx%d), %d ms" % [tag, s.tick, _home, _box, BW, BH,
		Time.get_ticks_msec() - t0])

## Top-left tile of a BW x BH box (rings 40..140 round home) of passable tiles (no building, no water already).
func _find() -> Vector2i:
	for r in range(40, 141, 4):
		for k in range(-r, r + 1, 4):
			for side in 4:
				var cx := _home.x + (k if side < 2 else (r if side == 2 else -r))
				var cy := _home.y + ((r if side == 0 else -r) if side < 2 else k)
				var bx := cx - BW / 2
				var by := cy - BH / 2
				if by < 4 or by + BH >= Defs.WORLD_H - 4:
					continue
				var bad := false
				for yy in BH:
					for xx in BW:
						if not s.world.passable(posmod(bx + xx, Defs.WORLD_W), by + yy):
							bad = true
							break
					if bad:
						break
				if not bad:
					return Vector2i(bx, by)
	print("SHIPVIEW no %dx%d passable box round home" % [BW, BH])
	_ok = false
	return Vector2i(-1, -1)

func _paint() -> void:
	for yy in BH:
		for xx in BW:
			var t := Defs.Terrain.GRASS
			if xx >= 2 and xx < BW - 2 and yy >= 2 and yy < BH - 2:
				t = Defs.Terrain.SAND
			if xx >= 4 and xx < BW - 4 and yy >= 4 and yy < BH - 4:
				t = Defs.Terrain.WATER
			# two islands clear of the lanes (rows BH/2 - 3 .. BH/2 + 3): grass with a sand rim
			if _isle(xx, yy, 44, 5, 9, 4) or _isle(xx, yy, 22, 21, 8, 4):
				t = Defs.Terrain.SAND
			if _isle(xx - 1, yy - 1, 44, 5, 7, 2) or _isle(xx - 1, yy - 1, 22, 21, 6, 2):
				t = Defs.Terrain.GRASS
			s.world.set_tile(posmod(_box.x + xx, Defs.WORLD_W), _box.y + yy, t)

func _isle(xx: int, yy: int, x0: int, y0: int, w: int, h: int) -> bool:
	return xx >= x0 and xx < x0 + w and yy >= y0 and yy < y0 + h

## Vision sources over the sea (shot-only: the mapfog is lit by the hero, colonists and buildings only).
func _sight() -> void:
	if _box.x < 0 and _box.y < 0:
		return
	var ex = s.players[int(main.me)].explore
	if ex == null:
		return
	for yy in [8, BH - 8]:
		for xx in range(8, BW, 18):
			var tx: int = posmod(_box.x + xx, Defs.WORLD_W)
			var ty: int = clampi(_box.y + yy, 0, Defs.WORLD_H - 1)
			ex._move(Vector3i(-1, -1, 0), Vector3i(tx / Explore.CELL, ty / Explore.CELL, Explore.COLONIST_VISION))
	ex._settle(s.world)

func _light(night: bool) -> void:
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = (Defs.NIGHT_START + 30 * 40) if night else (Defs.DAY_TICKS * 3 / 10)

# --- ships + camera ------------------------------------------------------------------------------------------

func _next() -> void:
	_j += 1
	_t = 0.0
	if _j >= _jobs.size():
		return
	var job: Dictionary = _jobs[_j]
	_light(bool(job.night))
	_launch()
	_track()   # first: entering command mode starts its own zoom glide, which the line below cancels
	main.command._z_t = 1.0
	main._set_zoom(float(job.zoom))

func _launch() -> void:
	var a = s.army
	for u in _ships:
		if a.is_live(u):
			a.kill(u)
	_ships = PackedInt32Array()
	_start = []
	if _box.x < 0 and _box.y < 0:
		return
	var cy := _box.y + BH / 2
	for i in KINDS.size():
		var ly := cy + (i - 1) * LANE_GAP
		var sq: int = a.squads.create(AD.Faction.PLAYER)
		var u: int = a.spawn_ship(KINDS[i], AD.Faction.PLAYER, _box.x + 8, ly, sq)
		if u < 0:
			print("SHIPVIEW spawn %s refused at %d,%d" % [KINDS[i], _box.x + 8, ly])
			_ok = false
			continue
		_ships.append(u)
		var p0 := Vector2i(int(a.x[u]) >> 8, int(a.y[u]) >> 8)
		_start.append(p0)
		var why: String = a.sail(sq, [p0, Vector2i(posmod(_box.x + BW - 8, Defs.WORLD_W), p0.y)])
		if why != "":
			print("SHIPVIEW sail %s refused: %s" % [KINDS[i], why])
			_ok = false

## Tiles the least-travelled ship has sailed since it spawned.
func _slowest() -> int:
	var a = s.army
	var lo := 1 << 30
	for i in _ships.size():
		var u: int = _ships[i]
		if not a.is_live(u):
			continue
		var p: Vector2i = _start[i]
		lo = mini(lo, absi(Defs.wrap_dx(int(a.x[u]) >> 8, p.x)) + absi((int(a.y[u]) >> 8) - p.y))
	return lo if lo < (1 << 30) else 0

## The free camera on the mean position of the live ships (else the sea box's centre).
func _track() -> void:
	if _box.x < 0 and _box.y < 0:
		return
	var a = s.army
	var w := float(Defs.WORLD_W)
	var f := Vector2(float(_box.x + BW / 2), float(_box.y + BH / 2))
	var sx := 0.0
	var sy := 0.0
	var n := 0
	for u in _ships:
		if not a.is_live(u):
			continue
		sx += fposmod(float(a.x[u]) / AD.SUB - f.x + w * 0.5, w) - w * 0.5
		sy += float(a.y[u]) / AD.SUB - f.y
		n += 1
	if n > 0:
		f += Vector2(sx / n, sy / n)
	var tp := float(Defs.TILE_PX)
	main.command.centre_on(Vector2(fposmod(f.x, w) * tp + tp * 0.5, f.y * tp + tp * 0.5))

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("ship_%s_%s.png" % [name, tag])
	img.save_png(p)
	var a = s.army
	var rows: Array = []
	for i in _ships.size():
		var u: int = _ships[i]
		if not a.is_live(u):
			rows.append("dead")
			continue
		var p0: Vector2i = _start[i]
		var tx := int(a.x[u]) >> 8
		var ty := int(a.y[u]) >> 8
		rows.append("%s@%d,%d st=%d route=%s sailed=%d" % [AD.UNITS[int(a.kind[u])].id, tx, ty, int(a.state[u]),
			a.ships.route.has(u), absi(Defs.wrap_dx(tx, p0.x)) + absi(ty - p0.y)])
	print("SHIPVIEW %s tick %d day_time %d zoom %.2f t %.1f s %s -> %s" % [name, s.tick, s.day_time,
		float(main.zoom), _t, " | ".join(rows), p])
	if bool(_jobs[_j].night):
		_lamp_report(name)

## Night: where the night overlay put the lamp pools last frame vs where each hull's anchor was drawn (screen px),
## so a slip in the lamp anchors' transform shows as numbers, not just as a pool beside the hull.
func _lamp_report(name: String) -> void:
	var av = main.army_view
	var xf: Transform2D = main.get_viewport().get_canvas_transform()
	var ys: Transform2D = main.ysort.get_global_transform()
	var hulls: Array = []
	for u: int in _ships:
		if s.army.is_live(u) and u < av._lx.size():
			hulls.append("%d@%s" % [u, _v(xf * ys * Vector2(av._lx[u], av._ly[u]))])
	var anc: Array = []
	for an: Node2D in av._anchors:
		anc.append("%s/%s" % [_v(xf * an.global_position), _v(an.get_global_transform_with_canvas().origin)])
	var arr: PackedVector4Array = main.night.mat.get_shader_parameter("lights")
	var li: Array = []
	for k in mini(int(main.night.light_count), arr.size()):
		li.append("%s r%d" % [_v(Vector2(arr[k].x, arr[k].y)), roundi(arr[k].z)])
	print("SHIPLAMP %s zoom %.2f frame %d ms cam_step %s xf %s ys %s sg_same %s hulls %s | anchors %s | lights %s" % [name, float(main.zoom),
		roundi(_fd * 1000.0), _v(_dxf), _v(xf.origin), _v(ys.origin), str(av._sg_root.transform.is_equal_approx(ys)), " ".join(hulls), " ".join(anc),
		" ".join(li)])

static func _v(p: Vector2) -> String:
	return "%d,%d" % [roundi(p.x), roundi(p.y)]
