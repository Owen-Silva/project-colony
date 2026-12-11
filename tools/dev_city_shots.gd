extends SceneTree
## Lane exchange-start: the dev-only Developed city (sim/dev_city.gd) in the running game, landed the way the title's
## Create New World lands it (main._land_new_world on a meta with dev_start "city"). Cloud: tools/cloud_dev_city_shots.sh.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/dev_city_shots.gd --no-title -- --out=shots --tag=720
## Shots: 0_title_create (the Create New World form, Developed city picked: DevBuild.force_dev_starts, as a dev
## build shows it), 1_city (camera on the town hall at 1x), 2_city_wide (0.5x), 3_gov_economy (Government on its
## Economy tab), 4_exchange (Economy window, Exchange tab: ticker, index chart, stock list, the first company picked
## so its price chart shows). Prints "DCSHOT <png> <size>" per shot, "DCSHOT city ..." with the landing stats and
## "DCSHOTS errors: N" at the end (engine and script errors while it ran).

const Defs = preload("res://sim/defs.gd")
const DevBuild = preload("res://game/dev_build.gd")

const SEED := 4242

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("DCSHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _errs := Errs.new()

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	DevBuild.force_dev_starts = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("devcity_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("DCSHOT %s %s" % [p, img.get_size()])

func _look_at(t: Vector2i, zoom: float) -> void:
	var s = main.sim
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(zoom)
	main._reset_view()

func _hall(c) -> Vector2i:
	for b in c.buildings:
		if String(b.kind) == "town_hall":
			return Vector2i(int(b.x) + 1, int(b.y) + 1)
	return c.home

func _process(d: float) -> bool:
	_t += d
	if _step == 0 and _t > 3.0:
		# The Create New World form as a dev build shows it, the Developed city picked.
		var tm = main.title
		if tm != null:
			tm.visible = true
			tm.open()
			tm.show_page("create")
			tm.set_world_type("survival")
			tm.set_survival_start("city")
		_step = 1
		_t = 0.0
	elif _step == 1 and _t > 1.0:
		_shot("0_title_create")
		var meta: Dictionary = main.world_store.create_world("Developed city", SEED, Defs.Difficulty.CHILL, "")
		meta["dev_start"] = "city"
		main.world_store.save_meta(meta)
		var t0 := Time.get_ticks_msec()
		var err: String = main._land_new_world(String(meta.id))
		var ms := Time.get_ticks_msec() - t0
		if main.title != null:
			main.title.visible = false
		var c = main.sim.colony
		var e = c.econ
		var sp: Dictionary = e.exchange.snapshot_part() if e != null else {}
		print("DCSHOT city land_err='%s' land_ms=%d agents=%d buildings=%d walls=%d open=%s listed=%s tick=%d" % [err, ms,
			c.agents.size(), c.buildings.size(), c.walls.n, str(sp.get("open", false)), str(sp.get("listed", 0)), main.sim.tick])
		main.mouse_override = Vector2(-4000, -4000)
		_look_at(_hall(c), 1.0)
		_step = 2
		_t = 0.0
	elif _step == 2 and _t > 2.5:
		_shot("1_city")
		_look_at(_hall(main.sim.colony), 0.5)
		_step = 3
		_t = 0.0
	elif _step == 3 and _t > 2.0:
		_shot("2_city_wide")
		main.press_menu(main.menus.slot_of("economy"))
		if main.cit_ui != null and main.cit_ui.gov != null:
			main.cit_ui.gov.show_tab("economy")
		_step = 4
		_t = 0.0
	elif _step == 4 and _t > 1.5:
		var g = main.cit_ui.gov if main.cit_ui != null else null
		print("DCSHOT gov_economy open=%s econ_chartered=%s" % [str(g != null and g.is_open()), str(main.econ_chartered())])
		_shot("3_gov_economy")
		if g != null and g.econ_open_button != null:
			g.econ_open_button.pressed.emit()
		_step = 5
		_t = 0.0
	elif _step == 5 and _t > 1.0:
		var scr = main.econ_screen
		if scr != null:
			scr.show_page("exchange")
		_step = 6
		_t = 0.0
	elif _step == 6 and _t > 1.0:
		var scr = main.econ_screen
		var pg = scr.pages.get("exchange") if scr != null else null
		var ex: Dictionary = main.sim.colony.econ.exchange.snapshot_part()
		var stocks: Array = ex.get("stocks", [])
		if pg != null and not stocks.is_empty() and pg.has_method("_select"):
			pg._select(int(stocks[0].get("fid", -1)))
		_step = 7
		_t = 0.0
	elif _step == 7 and _t > 2.5:
		var scr = main.econ_screen
		print("DCSHOT exchange window_open=%s page_visible=%s" % [str(scr != null and scr.is_open()),
			str(scr != null and scr.pages.has("exchange") and scr.pages["exchange"].visible)])
		_shot("4_exchange")
		print("DCSHOTS errors: %d" % _errs.count)
		return true
	return false
