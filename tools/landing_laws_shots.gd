extends SceneTree
## Lane landing-laws: screenshots of the Landing laws card on a NEW citizens world (cloud: tools/cloud_landing_laws.sh).
##   godot --path . --resolution 1280x720 -s tools/landing_laws_shots.gd --no-title -- --out=shots --tag=720
## Creates a world through main's real Create New World path (_on_new_world) with citizens on, then shoots: the card
## as it opens (Balanced lit), Free families lit (Right x2) with a toast raised (it must sit clear of the card), and
## the world after Esc (card gone, world running). Prints "LANDING SHOT <png> <size>", "LANDING <facts>" lines (real
## state at the shot) and "LANDING SHOTS errors: N". Lane land-card: "LANDING camp:" lines (is the landed party and the
## crate on screen and clear of the card) and the HUD's citizens line at the card shot and after Esc.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("LANDING SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _tick0 := 0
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

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("landing_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("LANDING SHOT %s %s" % [p, img.get_size()])

func _key(k: Key) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = true
	main._unhandled_input(e)

## Lane land-card: where the landed camp sits on screen at the shot. Each colonist's tile centre and the crate tile
## (colony.home) as screen points: on screen = inside the viewport, clear = on screen and outside the card's panel.
## "LANDING camp: crate clear=.. party clear a/N" + the HUD citizens line.
func _camp_report(c) -> void:
	var vp: Rect2 = root.get_visible_rect()
	var pr: Rect2 = c.panel.get_global_rect()
	var col = main.sim.colony
	var sub: int = Defs.SUB
	var clear := 0
	var on := 0
	for a in col.agents:
		var p: Vector2 = main.tile_to_screen(Vector2i(int(a.x) / sub, int(a.y) / sub))
		if vp.has_point(p):
			on += 1
			if not pr.has_point(p):
				clear += 1
	var cp: Vector2 = main.tile_to_screen(col.home)
	print("LANDING camp: viewport=%s card=%s crate at %s on_screen=%s clear=%s party on screen %d/%d clear %d/%d" % [
		vp.size, pr, cp, vp.has_point(cp), vp.has_point(cp) and not pr.has_point(cp), on, col.agents.size(), clear,
		col.agents.size()])
	var hl = main.hud_colony.cit_label
	print("LANDING hud citizens line: visible=%s '%s'" % [hl.visible, hl.text])

func _process(d: float) -> bool:
	_t += d
	if _step == 0 and _t > 2.0:
		var meta: Dictionary = main.world_store.create_world("Landing shots", 424242, Defs.Difficulty.CHILL, "")
		Sim.citizens_new_worlds = true
		main._on_new_world(String(meta.id))
		Sim.citizens_new_worlds = false
		_tick0 = int(main.sim.tick)
		_t = 0.0
		_step = 1
	elif _step == 1 and _t > 1.5:
		var c = main.landing_laws
		print("LANDING open=%s selected=%s tick=%d (at open %d) ui_scale=%d panel=%s" % [c.is_open(), c.selected,
			main.sim.tick, _tick0, preload("res://ui/game_theme.gd").ui_scale, c.panel.get_global_rect()])
		for id in c.tiles:
			var box: Control = c.tiles[id].get_child(0)
			print("LANDING card %s: %s" % [id, c.tiles[id].line_label.text])
			print("LANDING fit %s: content %d px, card %d px, fits=%s" % [id, box.get_combined_minimum_size().y,
				c.tiles[id].size.y, box.get_combined_minimum_size().y <= c.tiles[id].size.y])
		var host = main.sim.colony.cit_host   # lane cit-crew2-land: the landing ran before the card
		print("LANDING behind the card: landed=%s colonists=%d crate=%d" % [host != null and host.landed,
			main.sim.colony.agents.size(), host.crate_store if host != null else 0])
		_camp_report(c)
		_shot("card")
		_key(KEY_RIGHT)
		_key(KEY_RIGHT)
		main.hud.toast("A toast while the Landing laws card is open")
		_t = 0.0
		_step = 2
	elif _step == 2 and _t > 0.8:
		var c = main.landing_laws
		var tb: Control = main.hud.toast_box
		var clear: bool = not tb.visible or not tb.get_global_rect().intersects(c.panel.get_global_rect())
		print("LANDING selected=%s toast visible=%s rect=%s clear_of_card=%s tick=%d" % [c.selected, tb.visible,
			tb.get_global_rect(), clear, main.sim.tick])
		_shot("free_lit_toast")
		_key(KEY_ESCAPE)
		_t = 0.0
		_step = 3
	elif _step == 3 and _t > 1.5:
		_camp_report(main.landing_laws)
		var c = main.landing_laws
		print("LANDING after Esc: open=%s result=%s sent=%d tick=%d laws=%s" % [c.is_open(), c.result, c.sent.size(),
			main.sim.tick, preload("res://sim/citizens/ui_api.gd").laws(main.sim)])
		_shot("after_esc")
		print("LANDING SHOTS errors: %d" % _errs.count)
		quit(0)
	return false
