extends SceneTree
## Lane words-1222 screenshots in the real game, citizens on, at 1280x720 and 1920x1080 ("wd_<name>_<height>.png"):
##   first     the first steps card with one step left       short     "No stone. 3 sites wait for it." line
##   family    a family's site that saves up                 tall      the speed line beside a tall panel
##   overview  the Economy's words with a message up         officials the officials' styles and the list's summary
## Run: tools/qa/cloud_words.sh. Judge by "WD SUMMARY pass=N fail=0", then LOOK at the pictures.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]

var main
var out := "shots"
var _q: Array = []                  # [wait seconds, Callable] run in order
var _t := 0.0
var _pass := 0
var _fail := 0
var _family := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, _boot])
	for sz: Vector2i in SIZES:
		_steps(sz)
	_q.append([0.2, _charter])
	for sz: Vector2i in SIZES:
		_econ_steps(sz)
	_q.append([0.2, func(): print("WD SUMMARY pass=%d fail=%d" % [_pass, _fail])])

func _process(d: float) -> bool:
	_t += d
	if not _q.is_empty() and _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _ok(cond: bool, what: String) -> void:
	_pass += 1 if cond else 0
	_fail += 0 if cond else 1
	print("WD %s %s" % ["ok" if cond else "FAIL", what])

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png("%s/wd_%s.png" % [out, name])
	print("WD SHOT %s %dx%d" % [name, img.get_width(), img.get_height()])

func _goal_ui():
	return main.get_node("Alerts").goal_ui

func _site(kind: String, dx: int, own := 0) -> int:
	var c = main.sim.colony
	var b: Dictionary = c._new_building(kind, c.home.x + dx, c.home.y + 4)
	b["own"] = own
	c._add_building(b)
	return int(b.id)

func _boot() -> void:
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	var a = main.get_node_or_null("Alerts")
	if a != null and a.goal_ui == null:
		a.poll()
	main.sim.paused = true
	var c = main.sim.colony
	for i in 3:
		_site("mill", 6 + i * 4)
	var hid := int(c.agents[0].hh)
	_family = _site("house", -9, hid)
	c.cit_host.cit.hh.claims[hid * Defs.RES_COUNT + Defs.Res.PLANKS] = 0
	c.cit_host.cit.hh.claims[hid * Defs.RES_COUNT + Defs.Res.LOGS] = 9

func _stone(n: int) -> void:
	main.sim.colony.stock[Defs.Res.STONE] = n
	main.sim.colony.cit_host.cit.pub[Defs.Res.STONE] = n

func _first() -> void:
	var g = _goal_ui()
	g.auto_refresh = false
	g.refresh()
	for n in g.col.get_children():
		g.col.remove_child(n)
		n.queue_free()
	g._build_first([["Set a tax rate: Economy (Y), Taxes & levers", false], ["Hire a works crew", true], ["Open the market", true]])

func _steps(sz: Vector2i) -> void:
	var h := str(sz.y)
	var hs = func(): return main.hud_survival
	_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4)); _stone(40)])
	_q.append([1.0, func(): _ok(not hs.call().banner.visible, "%s: a new world has no line over the store ('%s')" % [h, hs.call().banner_label.text]); _first()])
	_q.append([0.5, func(): _shot("first_" + h); _goal_ui().auto_refresh = true; _stone(0)])
	_q.append([0.8, func(): main.sim.tick += 750])
	_q.append([0.8, func(): _shot("short_" + h); _ok(hs.call().banner.is_visible_in_tree() and hs.call().banner_label.text.begins_with("No stone. 3 sites wait"), "%s: '%s'" % [h, hs.call().banner_label.text])])
	_q.append([0.1, func(): main.select_building(_family)])
	_q.append([0.6, func(): _shot("family_" + h); main.hud_colony.panel.custom_minimum_size.y = sz.y * 0.8])
	_q.append([0.8, func(): _shot("tall_" + h); _tall_ok(h); main.hud_colony.panel.custom_minimum_size.y = 0; main.deselect()])

## The town signs its charter (the real buttons) and five economy days pass.
func _charter() -> void:
	var c = main.sim.colony
	var hid := _site("town_hall", 0)
	c.building(hid).done = true
	c._bld_changed()
	c.tech.unlock("civics")
	main.select_building(hid)
	main.hud_colony.charter.press_sign()
	main.hud_colony.charter.press_confirm()
	for i in 3:
		main.sim.step()
	main.deselect()
	for i in 5 * 24:
		c.econ.hour(main.sim)
	_ok(c.econ != null and c.econ.chartered(), "the town is chartered")

func _econ_steps(sz: Vector2i) -> void:
	var h := str(sz.y)
	_q.append([0.2, func(): root.get_window().size = sz])
	_q.append([0.5, func(): main.econ_screen.open(main.sim); main.econ_screen.show_page("overview"); main.hud.toast("The new farm has nobody to work in it yet")])
	_q.append([0.8, func(): _shot("overview_" + h); _toast_ok(h, "overview"); main.econ_screen.show_page("officials"); main.econ_screen.show_toast("Ironworks Company went bankrupt: 40 workers out of a job")])
	_q.append([0.8, func(): _shot("officials_" + h); _toast_ok(h, "officials"); main.econ_screen.toast.visible = false; main.econ_screen.show_page("business")])
	_q.append([0.8, func(): _shot("business_" + h); main.hud.toast("The outpost needs 20 stone and the town store holds 0. Build a quarry on grey rock first.")])
	_q.append([0.8, func(): _shot("long_" + h); _toast_ok(h, "long message"); main.econ_screen.close(); main.hud.toast("")])

func _tall_ok(h: String) -> void:
	var a: Rect2 = main.hud.status_label.get_global_rect()
	var p: Rect2 = main.hud_colony.panel.get_global_rect()
	_ok(p.has_area() and not a.intersects(p), "%s: the speed line %s keeps off the panel %s" % [h, a, p])

func _toast_ok(h: String, page: String) -> void:
	var tabs: Rect2 = main.econ_screen.tabs.get_global_rect()
	_ok(main.econ_screen.tabs.is_visible_in_tree(), "%s %s: the tabs show" % [h, page])
	for box: Control in [main.hud.toast_box, main.econ_screen.toast]:
		if box.is_visible_in_tree():
			_ok(not box.get_global_rect().intersects(tabs), "%s %s: the message %s keeps off the tabs %s" % [h, page, box.get_global_rect(), tabs])
