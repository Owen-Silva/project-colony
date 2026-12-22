extends SceneTree
## Lane map-click: the M map in the real game (main.tscn) with a squad beside a barracks, at 1280x720 and 1920x1080.
## Every click is a real mouse button event pushed into the window.
##   click_building  a plain click on the barracks, a soldier 3 tiles from its middle: its panel is open, no squad picked
##   click_squad     Shift-click on the barracks with the squad standing on it: the squad is picked (its ring)
## Judge by "CLICK SHOT" (4 lines), no "CLICK BAD", "CLICK DONE", no SCRIPT ERROR. Run: tools/qa/cloud_map_click.sh.

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]
const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CmdArmy = preload("res://sim/army/commands_army.gd")
const AS = preload("res://tests/test_army_screen.gd")

var main
var out := "shots"
var _q: Array = []
var _t := 0.0
var _b: Dictionary = {}
var _sq := -1

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, _boot])
	_q.append([0.3, _world])
	_q.append([0.3, func(): main.open_map(); main.map_view.set_zoom_index(3)])
	for sz: Vector2i in SIZES:
		_q.append([0.3, func(): root.get_window().size = sz])
		_q.append([1.0, func(): _look(); _clear(); _stand(Vector2(3, 0))])
		_q.append([0.4, func(): _click(false)])
		_q.append([0.6, func(): _shot("click_building_%d" % sz.y, main.selected_id == int(_b.id) and not main.squad_chips.has_selection())])
		_q.append([0.2, func(): _clear(); _stand(Vector2.ZERO)])
		_q.append([0.4, func(): _click(true)])
		_q.append([0.6, func(): _shot("click_squad_%d" % sz.y, main.selected_id == 0 and main.squad_chips.selected == PackedInt32Array([_sq]))])
	_q.append([0.3, func(): print("CLICK DONE")])

func _process(d: float) -> bool:
	_t += d
	if not _q.is_empty() and _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _boot() -> void:
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()

func _world() -> void:
	var s = main.sim
	var c = s.players[int(main.me)].colony
	for i in Defs.RES_COUNT:
		c.stock[i] = maxi(int(c.stock[i]), 5000)
	for k in ["barracks", "house", "stone_house", "storage"]:
		var p := AS._spot(c, k)
		var id: int = c.place(k, p.x, p.y) if p.x >= 0 else 0
		if id > 0:
			c.complete(c.building(id))
			if k == "barracks":
				_b = c.building(id)
	s.enqueue(CmdArmy.army_spawn(s.tick, "militia", AD.player_faction(int(main.me)), c.home.x, c.home.y, 5))
	s.apply_due()
	main.squad_chips.refresh()
	var mine := PackedInt32Array()
	main.squad_chips._mine(s.army, mine)
	_sq = mine[0] if not mine.is_empty() else -1
	s.paused = true
	print("CLICK world barracks %s squad %d" % [_b.get("id", 0), _sq])

func _mid() -> Vector2:
	return Vector2(_b.x + _b.w * 0.5, _b.y + _b.h * 0.5)

func _look() -> void:
	main.map_view.center_on(_mid().x, _mid().y)

func _clear() -> void:
	main.squad_chips.clear()
	main.deselect()

func _stand(off: Vector2) -> void:
	var a = main.sim.army
	for u in a.squads.members[_sq]:
		a.x[u] = posmod(roundi((_mid().x + off.x) * Defs.SUB), Defs.WORLD_W_SUB)
		a.y[u] = roundi((_mid().y + off.y) * Defs.SUB)

func _click(shift: bool) -> void:
	var at: Vector2 = main.map_view.tile_pos_to_screen(_mid().x, _mid().y).round()
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		e.shift_pressed = shift
		root.push_input(e, true)

func _shot(name: String, ok: bool) -> void:
	var img := root.get_texture().get_image()
	img.save_png("%s/%s.png" % [out, name])
	print("CLICK SHOT %s %dx%d %s: building %d, squads %s" % [name, img.get_width(), img.get_height(), "ok" if ok else "CLICK BAD", main.selected_id, main.squad_chips.selected])
