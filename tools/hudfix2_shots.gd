extends SceneTree
## Lane hudfix2 (12-05): screenshots + an error count in the real game (--no-title).
##   strip_<tag>.png        zoom 1, a building in hand, the recent strip full (bug 2: tiles below the hero)
##   map_z<ppt>_<tag>.png   the map (M) at every map zoom, centred on the hero (bug 3: 1 px vertical line)
##   mapseam_z<ppt>_<tag>.png  the same at the world's east-west seam (x = 0)
## then opens/closes every menu-bar screen, opens the More popup, quick-saves and quick-loads, and prints
##   HUDFIX2 errors: <all> already-connected: <n>   (bug 1), each distinct message with the step it came in.
## Usage: <godot> --path . --resolution 1280x720 -s tools/hudfix2_shots.gd -- --no-title --seed=77 --out=DIR --tag=720
## Cloud: tools/cloud_hudfix2.sh.

const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")

class Errs extends Logger:
	var step := "boot"
	var msgs: Array[String] = []
	var _mx := Mutex.new()
	func _log_error(_function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_ERROR or error_type == ERROR_TYPE_SCRIPT:
			_mx.lock()
			msgs.append("[%s] %s:%d: %s" % [step, file, line, rationale if rationale != "" else code])
			_mx.unlock()

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _zi := 0
var _errs := Errs.new()

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	_t += d
	var s = main.sim if main != null else null
	match _step:
		0:
			if _t > 3.0:
				_errs.step = "hand"
				main._set_zoom(1.0)
				var ids: Array = []
				for e in Contract.catalog_all():
					var id := String(e.get("id", ""))
					if Contract.is_buildable(id) and ids.size() < 9:
						ids.append(id)
				for id in ids:
					main.set_hand(id)
				main.set_hand(ids[0])
				s.events.clear()
				s.event_to.clear()   # (Sim.event: the parallel recipient list)
				_next()
		1:
			if _t > 1.5:
				_shot("strip_" + tag)
				main.set_hand("")
				_errs.step = "map"
				main.open_map()
				var v = main.map_view
				v.zoom_at(v.size * 0.5, -20)
				_zi = 0
				_next()
		2:
			if _t > 1.2:
				var v = main.map_view
				_shot("map_z%s_%s" % [str(v.ppt), tag])
				if _zi < v.ZOOMS.size() - 1:
					v.zoom_at(v.size * 0.5, 1)
					_zi += 1
					_t = 0.0
				else:
					v.center_on(0.0, s.hero_y / float(Defs.SUB))
					v.zoom_at(v.size * 0.5, -20)
					_zi = 0
					_next()
		3:
			if _t > 1.2:
				var v = main.map_view
				_shot("mapseam_z%s_%s" % [str(v.ppt), tag])
				if _zi < 3:
					v.zoom_at(v.size * 0.5, 1)
					_zi += 1
					_t = 0.0
				else:
					main.close_map()
					_tp = 0
					_teleport(s, 4608)          # explored land across a region border (x = 18 * 256)
					_step = 20
					_t = 0.0
		20, 22:
			if _t > 5.0:
				_errs.step = "map_explored"
				main.open_map()
				var v = main.map_view
				v.center_on(s.hero_x / float(Defs.SUB), s.hero_y / float(Defs.SUB))
				v.zoom_at(v.size * 0.5, -20)
				_zi = 0
				_next()
		21, 23:
			if _t > 1.2:
				var v = main.map_view
				_shot("%s_z%s_%s" % ["mapreg" if _step == 21 else "mapwrap", str(v.ppt), tag])
				if _zi < v.ZOOMS.size() - 1:
					v.zoom_at(v.size * 0.5, 1)
					_zi += 1
					_t = 0.0
				elif _step == 21:
					main.close_map()
					_teleport(s, 1)             # explored land across the world's east-west seam
					_next()
				else:
					main.close_map()
					_step = 4
					_t = 0.0
		4:
			if _t > 0.5:
				for i in 9:
					_errs.step = "menu%d" % (i + 1)
					main.press_menu(i)
					main.press_menu(i)
				_errs.step = "more"
				main.menu_bar.open_more()
				main.menu_bar.close_more()
				_errs.step = "save"
				main.quick_save()
				_next()
		5:
			if _t > 0.5:
				_errs.step = "load"
				main.quick_load()
				_next()
		6:
			if _t > 1.0:
				_errs.step = "hand2"
				main.set_hand(String(main.recent[0]) if not main.recent.is_empty() else "")
				_next()
		7, 8, 9, 10:
			# tooltips over cached HUD controls (Godot parents the tooltip popup to the hovered control)
			if _t > 1.5:
				var hc = main.hud_colony
				var targets := [hc.menu_bar._recent_slots[0], hc.menu_bar.slots[0], hc._res_chips[0], hc.menu_bar.slots[4]]
				var c: Control = targets[_step - 7]
				_errs.step = "hover%d" % (_step - 7)
				var ev := InputEventMouseMotion.new()
				ev.position = c.get_global_rect().get_center()
				ev.global_position = ev.position
				root.push_input(ev)
				if _step == 8:
					_shot("hover_" + tag)
				_next()
		11:
			if _t > 1.5:
				_shot("hover2_" + tag)
				var ac := 0
				var counts := {}
				for m in _errs.msgs:
					if m.contains("already connected"):
						ac += 1
					counts[m] = int(counts.get(m, 0)) + 1
				print("HUDFIX2 errors: %d already-connected: %d (%s)" % [_errs.msgs.size(), ac, tag])
				var n := 0
				for m in counts:
					print("HUDFIX2 err x%d %s" % [counts[m], m])
					n += 1
					if n == 12:
						break
				return true
	return false

var _tp := 0
## Hero to tile x (same row), standing at the tile centre: the map centres on x + 0.5 (edges at pixel centres
## at odd px per tile).
func _teleport(s, x: int) -> void:
	var y: int = s.hero_y / Defs.SUB
	s.hero_x = x * Defs.SUB + Defs.SUB / 2
	s.hero_y = y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	print("HUDFIX2 teleport hero to %d,%d" % [x, y])

func _next() -> void:
	_step += 1
	_t = 0.0

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join(name + ".png")
	img.save_png(p)
	print("HUDFIX2 SHOT %s %s" % [p, img.get_size()])
