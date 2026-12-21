extends SceneTree
## Lane civ-news: the News tab in the real game. 24 days of the civs' own life pass, half of the civs are met, one is
## found on foot; then the REAL Trade menu slot and News tab are clicked, every row is compared with sim.civs.news(), and the
## found civ's line is clicked (the map must open on it). At 1920x1080, then 1280x720.
## Prints "CIVNEWS ok|FAIL <what>", "CIVNEWS row <text>", "CIVNEWS raw <event>" and "CIVNEWS SUMMARY checks=N fail=M".
## Usage (cloud, xvfb): <godot> --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/qa/civ_news_shots.gd -- --no-title --seed=11 --out=shots

const Defs = preload("res://sim/defs.gd")
const CivMarks = preload("res://game/civ_marks.gd")
const TradeScreen = preload("res://ui/trade_screen.gd")

var main
var out := "shots"
var checks := 0
var fails := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _check(ok: bool, what: String) -> void:
	checks += 1
	fails += 0 if ok else 1
	print("CIVNEWS %s %s" % ["ok" if ok else "FAIL", what])

func _wait(sec: float) -> void:
	await create_timer(sec).timeout

func _click(c: Control, at := Vector2(-1, -1)) -> void:
	var p: Vector2 = c.get_global_transform_with_canvas() * (at if at.x >= 0 else c.size / 2.0)
	for down in [null, true, false]:
		var e: InputEventMouse = InputEventMouseMotion.new() if down == null else InputEventMouseButton.new()
		e.position = p
		e.global_position = p
		if down != null:
			e.button_index = MOUSE_BUTTON_LEFT
			e.pressed = down
		root.push_input(e, true)
		await process_frame

func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.save_png(out.path_join(name + ".png"))
	print("CIVNEWS SHOT %s %s" % [name, img.get_size()])

func _hero_to(s, x: int, y: int) -> void:
	s.hero_x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

func _run() -> void:
	await _wait(3.0)
	var s = main.sim
	s.tick += 24 * Defs.DAY_TICKS
	s.day += 24
	s.civs.advance_to(s.tick)
	var ids: Array = s.civs.civ_ids()
	for i in ids.size():
		if i % 2 == 0:
			s.trade.meet(s, ids[i], "explored")
	# walk up to the capital of the met civ with the newest event
	var pick := -1
	for l in TradeScreen.civ_lines(s, s.trade):
		pick = int(l.civ)
		break
	_check(pick >= 0, "the sim has news about a met civ")
	if pick < 0:
		_done()
		return
	var home := Vector2i(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)
	for sid in s.civs.sets:
		var st: Dictionary = s.civs.sets[sid]
		if int(st.civ) == pick and int(st.idx) == 0:
			_hero_to(s, int(st.x), int(st.y))
	s.step()
	CivMarks.of(s).update(s)
	_hero_to(s, home.x, home.y)
	s.step()
	s.events.clear()
	for res in [["1080", Vector2i(1920, 1080)], ["720", Vector2i(1280, 720)]]:
		root.get_window().size = res[1]
		await _wait(1.5)
		await _one(s, res[0], pick)
	_done()

func _one(s, res: String, pick: int) -> void:
	main.press_menu(main.menus.slot_of("trade"))
	await _wait(0.7)
	var scr = main.trade_screen
	await _click(scr.news_tab)
	await _wait(0.7)
	_check(scr.news_box.is_visible_in_tree(), res + ": the News tab opens on a click")
	var want: Array = TradeScreen.news_lines(s)
	_check(scr.news_rows.size() == want.size() and not want.is_empty(), "%s: %d rows" % [res, scr.news_rows.size()])
	for r in s.civs.life.news:
		if s.trade.is_met(int(r[1])) and res == "1080":
			print("CIVNEWS raw %s" % [r])
	var row_of = null
	for i in mini(want.size(), scr.news_rows.size()):
		var row = scr.news_rows[i]
		var l: Label = row.get_child(1)
		var wide := l.get_theme_font(&"font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
		print("CIVNEWS row %s | %s | %d of %d px" % [row.get_child(0).text, l.text, wide, l.size.x])
		_check(l.text == want[i].text, "%s: row %d is the sim's line" % [res, i])
		_check(row.get_global_rect().end.x <= scr.get_viewport().get_visible_rect().size.x, "%s: row %d is on screen" % [res, i])
		for cid in s.civs.civ_ids():
			var n := String(s.civs.civs[cid].name)
			if not s.trade.is_met(cid) and String(row.tooltip_text).contains(n):
				_check(false, "%s: row %d names unmet %s" % [res, i, n])
		if int(want[i].civ) == pick:         # the last one: a line about its life, below the "Met ..." lines
			row_of = row
	await _shot("civ_news_" + res)
	var sc: Node = scr.news_box
	while sc != null and not sc is ScrollContainer:
		sc = sc.get_parent()
	if sc != null and row_of != null:
		sc.ensure_control_visible(row_of)
		await _wait(0.4)
		await _shot("civ_news_down_" + res)
	_check(row_of != null, res + ": a line about the found civ")
	if row_of == null:
		return
	await _click(row_of, Vector2(row_of.size.x / 2.0, row_of.size.y / 2.0))
	await _wait(1.0)
	var at: Array = TradeScreen.place_of(s, pick)
	var mv = main.map_view
	_check(mv.visible and not scr.is_open(), res + ": a click on it opens the map and closes Trade")
	_check(not at.is_empty() and absf(mv.mcx - at[0] - 0.5) < 1.0 and absf(mv.mcy - at[1] - 0.5) < 1.0, "%s: centred on %s (%.1f, %.1f)" % [res, at, mv.mcx, mv.mcy])
	await _shot("civ_news_map_" + res)
	main.press_menu(main.menus.slot_of("map"))
	await _wait(0.5)

func _done() -> void:
	print("CIVNEWS SUMMARY checks=%d fail=%d" % [checks, fails])
	quit(0 if fails == 0 else 1)
