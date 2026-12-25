extends SceneTree
## Lane rel-033: pictures of v0.3.3 with the sun and the weather on in new worlds (cloud: tools/qa/cloud_rel033_shots.sh).
## The title pages and the new world are reached by pressing the real buttons; then the hour and the sky are set in the
## sim. "R33 ..." lines say what each picture shows; "R33 DONE <tag> fail=N errors=N".
## A picture with a loading cover up is a ROW FAIL. A button whose middle is outside the window prints "R33 OFF ..." and is
## then pressed by its own signal: a ROW FAIL too, unless --known=<log of the --title-only run on v0.3.2> has the same line.

const QA = preload("res://tools/qa/qa_lib.gd")
const Defs = preload("res://sim/defs.gd")
const Sun = preload("res://sim/sun.gd")
const Weather = preload("res://sim/weather.gd")
const Town = preload("res://tests/test_crew_wage.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			if (why + code).contains("res://game/audio/") or (why + code).contains(".ogg"):
				return
			count += 1
			print("R33 error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var qa
var out := "shots"
var tag := "x"
var fails := 0
var title_only := false
var known: Array[String] = []     # "R33 OFF" lines of v0.3.2 at this size
var _errs := Errs.new()

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a == "--title-only":
			title_only = true
		elif a.begins_with("--known="):
			for l in FileAccess.get_file_as_string(a.substr(8)).split("\n"):
				if l.begins_with("R33 OFF "):
					known.append(l.strip_edges())
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, out)
	qa.main = main
	_run.call_deferred()

func _row(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
	print("R33 ROW %s %s" % ["OK" if ok else "FAIL", what])

func _shot(name: String) -> void:
	await qa.frames(3)
	_row(_cover() == "", "no loading cover on picture %s %s" % [name, _cover()])
	var p := out.path_join("r33_%s_%s.png" % [name, tag])
	root.get_texture().get_image().save_png(p)
	print("R33 SHOT %s" % p)

func _press(b: Button, what: String) -> void:
	_row(b != null, "button '%s'" % what)
	if b == null:
		return
	await qa.scroll_into_view(b)
	if _inside(b, what):
		await qa.click(b)
	else:
		_row(not b.disabled, "'%s' can be pressed (by its signal, it is outside the window)" % what)
		b.pressed.emit()
	await qa.wait(0.6)

## Is the button's middle (where a click goes) in the window? Up and down can be scrolled, so only x is compared.
func _inside(b: Button, what: String) -> bool:
	var win: Vector2 = root.get_visible_rect().size
	var r: Rect2 = QA.rect_of(b)
	if Rect2(Vector2.ZERO, win).has_point(r.get_center()):
		return true
	var side_out: bool = r.get_center().x < 0.0 or r.get_center().x >= win.x
	var line := "R33 OFF '%s' x=%d..%d of %d, %s" % [what, r.position.x, r.end.x, win.x, "beside" if side_out else "above or below"]
	print(line)
	print("R33 AT '%s' y=%d..%d of %d" % [what, r.position.y, r.end.y, win.y])
	if known.has(line):
		print("R33 ROW KNOWN off screen at %s, the same in v0.3.2: '%s'" % [tag, what])
	elif not title_only:
		_row(false, "'%s' is outside the window, not so in v0.3.2" % what)
	return false

## The loading screens that are drawn now: the landing's, the prewarm's and the busy card ("" = none).
func _cover() -> String:
	var up := ""
	for n in root.find_children("*", "CanvasLayer", true, false):
		if n.visible and not n.is_queued_for_deletion():
			for k in ["LandingCover", "PrewarmCover", "BusyCard"]:
				if String(n.name).contains(k):
					up += k + " "
	return up

## Wait until no cover was up for a whole second and the land's bake is in.
func _uncovered(who: String) -> void:
	var t0 := Time.get_ticks_msec()
	var clear_at := [t0]
	var clear := func() -> bool:
		if _cover() != "" or main.chunks.bake_pending():
			clear_at[0] = Time.get_ticks_msec()
		return Time.get_ticks_msec() - clear_at[0] >= 1000
	var ok: bool = await qa.until(clear, 120.0)
	_row(ok, "%s: the loading cover is gone after %.1f s %s" % [who, (Time.get_ticks_msec() - t0) / 1000.0, _cover()])

func _run() -> void:
	_row(await qa.until(func(): return main.title != null and main.title.visible, 20.0), "the title is up")
	await qa.wait(2.0)
	var t = main.title
	t.show_page("worlds")
	await qa.wait(0.5)
	await _press(qa.button("Create New World", t), "Create New World")
	_row(t._page == "create" and not t._host_new, "Create page from Select World")
	await _shot("1_create")
	if title_only:
		_inside(qa.node("Create", t), "Create")
	await _press(qa.button("Cancel", t), "Cancel")
	t.show_page("multiplayer")
	await qa.wait(0.8)
	await _shot("2_multiplayer")
	await _press(qa.node("NewWorldtoHost", t), "+ New world")
	_row(t._page == "create" and t._host_new, "Create page from Multiplayer")
	await _shot("3_create_to_host")
	await _press(qa.button("Cancel", t), "Cancel")
	_row(t._page == "multiplayer", "Cancel goes back to Multiplayer")
	if title_only:
		_end()
		return
	t.show_page("worlds")
	await qa.wait(0.5)
	await _press(qa.button("Create New World", t), "Create New World")
	await _press(qa.node("Create", t), "Create")
	_row(await qa.until(func(): return not main.title.visible and main.sim != null, 60.0), "the new world is up")
	_row(_cover() != "", "the check sees the loading cover right after Create: %s" % _cover())
	await _uncovered("new")
	await qa.wait(3.0)
	_close_cards()
	_row(main.sim.sun_on and main.sim.weather_on, "a new world has sun %s weather %s" % [main.sim.sun_on, main.sim.weather_on])
	await _sky_set("new")
	main._attach(Town._town(43, true))
	await _uncovered("town")
	await qa.wait(2.0)
	_close_cards()
	_row(main.sim.sun_on and main.sim.weather_on, "the town has sun %s weather %s" % [main.sim.sun_on, main.sim.weather_on])
	await _sky_set("town")
	_end()

func _end() -> void:
	print("R33 DONE %s fail=%d errors=%d" % [tag, fails, _errs.count])
	quit()

func _close_cards() -> void:
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()

func _hour(lt: int) -> void:
	var s = main.sim
	s.day_time = posmod(lt - Sun.offset(s.hero_tile().x), Defs.DAY_TICKS)

func _force(kind: int, level: int) -> void:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	s.wx_force = PackedInt32Array()
	Weather.force(s, kind, h.x, h.y, 30 * 90, level)

func _sky_set(who: String) -> void:
	main.sim.paused = true
	_force(Weather.CLEAR, 0)
	for d in [["day", 4000], ["dusk", Defs.NIGHT_START - 300], ["night", Defs.NIGHT_START + 1500]]:
		_hour(d[1])
		await qa.wait(3.0)
		print("R33 CLOCK %s %s '%s'" % [who, d[0], main.hud_survival.clock_label.text])
		await _shot("%s_%s" % [who, d[0]])
	_hour(4000)
	_force(Weather.RAIN, 3)
	await qa.wait(7.0)
	var h: Vector2i = main.sim.hero_tile()
	_row(Weather.stormy(Weather.cell_at(main.sim, h.x, h.y)), "a storm stands here, chip '%s'" % main.hud_survival.weather_chip.label.text)
	await _shot("%s_storm" % who)
	_hour(Defs.NIGHT_START - 300)
	await qa.wait(3.0)
	await _shot("%s_storm_dusk" % who)
