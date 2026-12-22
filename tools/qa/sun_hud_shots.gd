extends SceneTree
## Lane sun-l6: the sun + weather HUD in the running game (cloud: tools/qa/cloud_sun_hud.sh).
##   godot --path . --resolution 1280x720 -s tools/qa/sun_hud_shots.gd --no-title --seed=424242 -- --out=shots --tag=1280x720
## The world is set up through the sim (sun on, weather on, hour, sky); the tooltip, the overview and the console are
## reached with real mouse and key events. "SUNHUD ROW OK|FAIL ..." per check, "SUNHUD SUMMARY res=.. fail=N errors=N".

const Defs = preload("res://sim/defs.gd")
const Sun = preload("res://sim/sun.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const Chip = preload("res://ui/weather_chip.gd")
const Contract = preload("res://ui/contract.gd")
const Sandbox = preload("res://sim/sandbox.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("SUNHUD error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var hud
var out := "shots"
var tag := "x"
var fails := 0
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
	_run()

func _row(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
	print("SUNHUD ROW %s %s" % ["OK" if ok else "FAIL", what])

func _wait(s: float) -> void:
	await create_timer(s).timeout

func _shot(name: String) -> void:
	await process_frame
	await process_frame
	var p := out.path_join("sunhud_%s_%s.png" % [name, tag])
	root.get_texture().get_image().save_png(p)
	print("SUNHUD SHOT %s clock='%s' chip='%s' card=%s" % [p, hud.clock_label.text,
		hud.weather_chip.label.text if hud.weather_chip.visible else "", _card()])

func _card() -> Rect2:
	return hud._top.get_global_rect()

func _key(k: Key, uni := 0) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.unicode = uni if down else 0
		e.pressed = down
		root.push_input(e)
	await process_frame

func _type(s: String) -> void:
	for i in s.length():
		await _key(KEY_SPACE if s[i] == " " else OS.find_keycode_from_string(s[i].to_upper()), s.unicode_at(i))

func _hover(at: Vector2) -> void:
	for d in [Vector2(-2, 0), Vector2.ZERO]:
		Input.warp_mouse(at + d)
		var mv := InputEventMouseMotion.new()
		mv.position = at + d
		mv.global_position = at + d
		mv.relative = Vector2(2, 0)
		root.push_input(mv, true)
		await process_frame

func _hour(lt: int) -> void:
	var s = main.sim
	s.day_time = posmod(lt - Sun.offset(s.hero_tile().x), Defs.DAY_TICKS)

func _sky(kind: int, level: int) -> void:
	var s = main.sim
	s.wx_force = PackedInt32Array()
	var h: Vector2i = s.hero_tile()
	Weather.force(s, kind, h.x, h.y, 30 * 90, level)

func _run() -> void:
	await _wait(5.0)
	hud = main.hud_survival
	hud.close_help()
	var s = main.sim
	var c = s.colony
	s.paused = true
	await _wait(0.5)
	await _shot("0_off")
	_row(not hud.weather_chip.visible and hud._top.custom_minimum_size.x == 0.0, "off: no chip, no reserved width")
	s.sun_on = true
	s._wx_start(false)
	_sky(Weather.CLEAR, 0)
	_hour(300)
	await _wait(0.5)
	await _shot("1_dawn")
	var w0 := _card()
	_hour(Defs.NIGHT_START + 900)
	await _wait(0.5)
	await _shot("2_night")
	_row(s.is_night_at(s.hero_tile().x), "night where I stand")
	_hour(4000)
	var h: Vector2i = s.hero_tile()
	_sky(Weather.RAIN, 1)
	await _wait(0.5)
	var w1 := _card()
	_row(w1.position == w0.position and w1.size.x == w0.size.x, "same card, one row more: %s -> %s" % [w0, w1])
	for k in [Weather.RAIN, Weather.FOG, Weather.GALE, Weather.HEAT, Weather.SNOW]:
		for lv in [1, 2, 3]:
			_sky(k, lv)
			await _wait(0.2)
			var lab: Label = hud.weather_chip.label
			_row(_card() == w1 and _card().encloses(lab.get_global_rect()), "steady card, text inside: '%s'" % lab.text)
	await _shot("5_snow")
	# drought: the farm's panel and the overview
	_sky(Weather.HEAT, 2)
	s.paused = false      # the sim hands each colony its weather when it steps
	await _wait(1.5)
	s.paused = true
	c.drought_days = WD.DROUGHT_ONSET_DAYS + 1
	var dry := Chip.drought_line(c)
	_row(dry != "", "drought line '%s'" % dry)
	var p: Vector2i = Sandbox._spot(s, "farm", h + Vector2i(2, -2))
	var id: int = c.place_checked("farm", p.x, p.y) if p.x >= 0 else 0
	_row(id != 0, "a farm at %s" % p)
	if id != 0:
		c.debug_complete(id)
		main.select_building(id)
	await _wait(1.0)
	await _shot("6_drought_farm")
	main.deselect()
	await _key(KEY_4)
	await _wait(1.0)
	var lab7: Label = main.overview.values["Drought"]
	_row(main.overview.is_open() and lab7.is_visible_in_tree() and lab7.text != "" and dry.to_lower().ends_with(lab7.text.to_lower()), "4 opens the overview, its drought row: '%s'" % lab7.text)
	await _shot("7_drought_overview")
	await _key(KEY_4)
	await _wait(0.3)
	_row(not main.overview.is_open(), "4 closes the overview")
	# console, typed
	s.paused = false
	await _key(KEY_SLASH, 0x2f)
	await _wait(0.3)
	_row(main.console.is_open(), "/ opens the console")
	main.console._set_text("/")
	for l in ["time", "weather", "weather snow 90"]:
		if not main.console.is_open():
			await _key(KEY_SLASH, 0x2f)
			await _wait(0.2)
			main.console._set_text("/")
		await _type(l)
		_row(main.console.edit.text == "/" + l, "typed '%s'" % main.console.edit.text)
		await _key(KEY_ENTER)
		await _wait(0.8)
	_row((Weather.cell_at(s, h.x, h.y) & 7) == Weather.SNOW, "typed /weather snow 90: it snows here")
	if not main.console.is_open():
		await _key(KEY_SLASH, 0x2f)
	await _wait(0.4)
	await _shot("8_console")
	# home is in the tropics (weather moves west there): on to the mid latitudes, where it comes from the west
	await _key(KEY_ESCAPE)
	for dx in range(0, Defs.WORLD_W, 512):
		s.enqueue(Contract.cheat(s.tick, "tp", [h.x + dx, Defs.WORLD_H / 2 + WD.TROPIC_BAND + 700]))
		await _wait(0.6)
		if s.hero_tile().y > h.y + 500:
			break
	h = s.hero_tile()
	_row(absi(h.y - Defs.WORLD_H / 2) > WD.TROPIC_BAND, "the hero stands at %s" % h)
	await _wait(4.0)
	s.paused = true
	await _wait(0.3)
	# real weather on its way from the west: walk the clock forward until the sim says so (its own table, nothing forced)
	s.wx_force = PackedInt32Array()
	var t0: int = s.tick - posmod(s.tick, WD.REFRESH)
	var found := false
	for i in 20000:
		s.tick = t0 + i * WD.REFRESH * 10
		Weather.refresh(s)
		var st := Chip.look(s, h.x, h.y)
		if int(st.mode) == Chip.COMING and int(st.kind) == Weather.RAIN and Chip.from_word(int(st.b)).contains("west"):
			found = true
			break
	_row(found, "rain on its way from the west at tick %d" % s.tick)
	await _wait(0.5)
	await _shot("9_rain_coming")
	_row(_card() == w1, "the card did not move: %s -> %s" % [w1, _card()])
	await _hover(hud.weather_chip.get_global_rect().get_center())
	await _wait(1.2)
	await _shot("10_tooltip")
	_row(root.gui_get_hovered_control() == hud.weather_chip, "the mouse is on the chip: %s" % root.gui_get_hovered_control())
	print("SUNHUD TIP " + String(hud.weather_chip.tooltip_text).replace("\n", " | "))
	await _hover(Vector2(root.size) * Vector2(0.5, 0.5))
	await _storm()
	await _far_apart()
	print("SUNHUD SUMMARY res=%s fail=%d errors=%d" % [tag, fails, _errs.count])
	quit()

## wave-b: one real storm (nothing forced), first on its way, then here: the chip, the edge haze, the map's picture and
## the rain on screen against what the sim itself says.
func _storm() -> void:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	var wv = main.night.weather
	var t0: int = s.tick - posmod(s.tick, WD.REFRESH)
	var inc := Vector4i(-1, 0, 0, 0)
	for i in range(1, 40000):
		s.tick = t0 + i * WD.REFRESH * 5
		Weather.refresh(s)
		inc = Weather.incoming(s, h.x, h.y)
		if inc.x > 600 and inc.x < 1500 and inc.y == Weather.RAIN and inc.z == 3 and Weather.cell_at(s, h.x, h.y) & 7 == 0:
			break
	_hour(1800)                       # daylight: the rain and the haze are easy to see
	var ok := inc.x > 600 and inc.x < 1500 and inc.z == 3
	_row(ok, "a real storm on its way at tick %d: eta %d ticks, moves %d" % [s.tick, inc.x, inc.w])
	if not ok:
		return
	await _wait(6.0)                  # the haze fades in
	inc = Weather.incoming(s, h.x, h.y)
	var chip := Chip.look(s, h.x, h.y)
	_row(int(chip.mode) == Chip.COMING and bool(chip.storm) and int(chip.ticks) == inc.x and int(chip.kind) == inc.y,
		"chip '%s' = the sim's incoming %s" % [hud.weather_chip.label.text, inc])
	var mv := Vector2(Weather.DIR_DX[inc.w], Weather.DIR_DY[inc.w]).normalized()
	_row(wv.edge_amt > 0.2 and wv.edge_dir.dot(mv) < -0.99, "edge haze %.2f on side %s, the storm moves %s" % [wv.edge_amt, wv.edge_dir, mv])
	await _shot("11_storm_coming")
	await _map_shot("12_storm_coming_map", h)
	# the promise kept: at tick + eta (the table is made every REFRESH ticks) it is here, one table before it is not
	var due: int = s.tick + inc.x
	s.tick = due - WD.REFRESH
	Weather.refresh(s)
	var before: int = Weather.cell_at(s, h.x, h.y) & 7
	s.tick = due + WD.REFRESH
	Weather.refresh(s)
	var b := Weather.cell_at(s, h.x, h.y)
	_row(before == Weather.CLEAR and (b & 7) == Weather.RAIN and Weather.stormy(b), "the storm arrives when the chip said (before %d, then %d level %d)" % [before, b & 7, (b >> 3) & 3])
	_hour(1800)
	await _wait(6.0)
	chip = Chip.look(s, h.x, h.y)
	_row(int(chip.mode) == Chip.HERE and int(chip.kind) == Weather.RAIN and wv.kind == Weather.RAIN and wv.rain > 0.5,
		"chip '%s', rain on screen %.2f" % [hud.weather_chip.label.text, wv.rain])
	await _shot("13_storm_here")
	await _map_shot("14_storm_here_map", h)

func _map_shot(name: String, h: Vector2i) -> void:
	main.open_map()
	main.map_view.set_zoom_index(0)
	main.map_view.center_on(h.x + 0.5, h.y + 0.5)
	await _wait(1.5)
	await _shot(name)
	main.close_map()
	await _wait(0.3)

## wave-b: the same moment on the clock card of a player here and of one a third of the world further east.
func _far_apart() -> void:
	var s = main.sim
	s.wx_force = PackedInt32Array()
	Weather.refresh(s)
	var a: Vector2i = s.hero_tile()
	var x := a.x
	for dx in range(Defs.WORLD_W / 3, Defs.WORLD_W / 3 + 6000, 400):
		s.paused = false
		s.enqueue(Contract.cheat(s.tick, "tp", [posmod(a.x + dx, Defs.WORLD_W), a.y]))
		await _wait(0.6)
		x = s.hero_tile().x
		if x != a.x:
			break
	s.paused = true
	s.day_time = posmod(Defs.NIGHT_START - 900 - Sun.offset(a.x), Defs.DAY_TICKS)
	await _wait(3.0)
	var there: String = hud.clock_label.text
	await _shot("15_player_east")
	s.enqueue(Contract.cheat(s.tick, "tp", [a.x, a.y]))
	s.paused = false
	await _wait(0.6)
	s.paused = true
	s.day_time = posmod(Defs.NIGHT_START - 900 - Sun.offset(a.x), Defs.DAY_TICKS)
	await _wait(3.0)
	var here: String = hud.clock_label.text
	await _shot("16_player_west")
	var gap: int = posmod(Sun.offset(x) - Sun.offset(a.x), Defs.DAY_TICKS)
	_row(x != a.x and here != there and gap > Defs.DAY_TICKS / 4, "same moment: '%s' here, '%s' %d tiles east (%d ticks later)" % [here, there, posmod(x - a.x, Defs.WORLD_W), gap])
