extends SceneTree
## Lane nits-2: what this lane changed, then every screen of the game (its sweep), in the real game (main.tscn, a town
## with citizens), at one window size. Uses no name that is new in the lane, so the same file runs on the base commit:
## the "before" pictures. After each picture the words on the screen are read: "N2 WORD <shot> <what> ..." names a word
## that is past the window, cut by its list's edge, or longer than its own box. Every four or so pictures land on one
## contact sheet (sheet_NN). Ends with "N2 DONE <WxH> shots=N words=N". Run: tools/qa/cloud_nits_2_shots.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Commands = preload("res://sim/commands.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const LONG := "The town charter is signed. The town's money is the crown. Your families can now earn, spend and save it, and the Economy screen shows where it goes."

var main
var qa
var out := "shots"
var size := Vector2i(1280, 720)
var words := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	_run.call_deferred()

func _shot(name: String) -> void:
	await qa.wait(0.5)
	await qa.shot(name)
	_read(root, 1.0, Rect2(Vector2.ZERO, Vector2(size)), null, name)

## Reads every shown word under `n`. `clip`: what the lists above let through; `by`: the list that clips.
func _read(n: Node, a: float, clip: Rect2, by: Control, shot: String) -> void:
	for ch in n.get_children():
		var a2 := a
		var c2 := clip
		var b2 := by
		if ch is CanvasLayer and not (ch as CanvasLayer).visible:
			continue
		if ch is CanvasItem:
			if not (ch as CanvasItem).visible:
				continue
			a2 = a * (ch as CanvasItem).modulate.a
			if a2 < 0.05:
				continue
		if ch is Control:
			var c := ch as Control
			var r := c.get_global_rect()
			var text := ""
			if c is Label or c is Button:
				text = String(c.text)
			if text != "" and r.size.x > 0.0 and clip.intersects(r):
				_judge(c, text, r, clip, by, shot)
			if c.clip_contents or c is ScrollContainer:
				c2 = clip.intersection(r)
				b2 = c
		_read(ch, a2, c2, b2, shot)

func _judge(c: Control, text: String, r: Rect2, clip: Rect2, by: Control, shot: String) -> void:
	var why := ""
	if not clip.grow(1.5).encloses(r):
		why = "past the window" if by == null else "cut by %s" % by.name
	elif c is Label and c.autowrap_mode != TextServer.AUTOWRAP_OFF:
		if c.max_lines_visible < 0 and c.get_visible_line_count() < c.get_line_count():
			why = "shows %d of %d lines" % [c.get_visible_line_count(), c.get_line_count()]
	elif c is Label or (c is Button and c.clip_text):
		var f: Font = c.get_theme_font("font")
		var w := 0.0
		for line in text.split("\n"):
			w = maxf(w, f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size("font_size")).x)
		if w > r.size.x + 1.5 and (c.clip_text or (c is Label and c.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING)):
			why = "needs %d, has %d wide" % [w, r.size.x]
	if why != "":
		words += 1
		print("N2 WORD %s: '%s' %s at %s (%s)" % [shot, text.replace("\n", " / ").left(50), why, Rect2i(r), str(c.get_path()).right(90)])

func _wp(at: Vector2i, nm: String) -> void:
	main.sim.enqueue(Commands.waypoint_add(main.sim.tick, posmod(at.x, Defs.WORLD_W), at.y, nm, 2))
	main.sim.step()

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(4.0)
	for i in 6:
		for j in 1200:
			main.sim.step()
		await qa.frames(1)
	main.cit_ui.sync()
	main.sim.paused = true
	await _shot("a_help")
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	await qa.wait(1.0)
	await _shot("a_hud")
	await _people()
	await _gov()
	await _econ()
	await _storage()
	await _desks()
	await _build()
	await _pins()
	await _menus()
	await _news()
	_sheets()
	print("N2 DONE %dx%d shots=%d words=%d" % [size.x, size.y, qa.shots.size(), words])
	quit()

func _people() -> void:
	main.overview.open(main.sim)
	await _shot("b_overview")
	var sc: Array = main.overview.panel.find_children("*", "ScrollContainer", true, false)
	for s: ScrollContainer in sc:
		s.scroll_vertical = 100000
	await _shot("b_overview_end")
	main.overview.close()
	var p = main.cit_ui.people
	p.open()
	await _shot("b_people")
	p.show_side("notables")
	await _shot("b_notables")
	p.show_side("families")
	p.close()

func _gov() -> void:
	var g = main.cit_ui.gov
	g.open()
	for tab: Array in g.TABS:
		g.show_tab(tab[0])
		await _shot("c_gov_" + String(tab[0]))
	g.close()

func _econ() -> void:
	var scr = main.econ_screen
	scr.use_fake(Fake.make("boom"))
	scr.open(null)
	for pg: Array in scr.PAGES:
		scr.show_page(pg[0])
		scr.refresh_current()
		await _shot("d_econ_" + String(pg[0]))
	scr.show_page("levers")
	scr.refresh_current()
	var list: ScrollContainer = scr.pages["levers"].find_child("Levers", true, false).get_parent()
	for at: int in [20, 45, 160, 330]:
		list.scroll_vertical = at
		var outer: Node = scr.pages["levers"].get_parent()
		while outer != null and not outer is ScrollContainer:
			outer = outer.get_parent()
		if outer != null:
			(outer as ScrollContainer).scroll_vertical = at
		await _shot("d_levers_%d" % at)
	scr.close()

func _storage() -> void:
	var c = main.sim.colony
	var keep: Array = c.stock.duplicate()
	c.stock[Defs.Res.LOGS] += 215000
	for b in c.buildings:
		main.select_building(int(b.id))
		break
	await qa.wait(1.0)
	await _shot("e_crate_full")
	main.deselect()
	for i in keep.size():
		c.stock[i] = keep[i]
	var seen := {}
	for b in c.buildings:
		if seen.has(b.kind) or seen.size() >= 7:
			continue
		seen[b.kind] = true
		main.select_building(int(b.id))
		await qa.wait(0.6)
		await _shot("e_panel_" + String(b.kind))
	main.deselect()
	for b in c.buildings:
		if Defs.BUILDINGS[b.kind].get("store", 0) > 0 and b.done:
			main.open_storage(int(b.id))
			await _shot("e_storage")
			main.storage_screen.close()
			break

func _desks() -> void:
	main.open_tech()
	for st in [1, 3, 5]:
		main.tech_screen.show_stage(st)
		await _shot("f_tech_%d" % st)
	main.tech_screen.close()
	main.trade_screen.open(main.sim)
	await _shot("f_trade")
	main.trade_screen.close()
	main.army_screen.open(main.sim)
	for i in main.army_screen.TABS.size():
		main.army_screen.show_tab(i)
		await _shot("f_army_%s" % String(main.army_screen.TABS[i]).to_lower())
	main.army_screen.close()
	main.open_diplomacy()
	await _shot("f_desk")
	main.civ_desk.close()

func _build() -> void:
	main.inventory.open(main.sim)
	await _shot("g_picker")
	main.inventory.scroll.scroll_vertical = 100000
	await _shot("g_picker_end")
	main.inventory.close()
	main.build_mode.enter()
	await qa.wait(0.5)
	var dock = main.build_mode.dock
	await _shot("g_build")
	for kind: String in ["warehouse", "house", "solar_panel"]:
		dock.pick(kind)
		await _shot("g_card_%s" % kind)
		print("N2 card %s: scrolled %d" % [kind, dock.scroll.scroll_vertical])
	for i in 3:
		qa.wheel(dock.scroll.get_global_rect().get_center(), false)
		await qa.wait(0.2)
	await _shot("g_card_wheel")
	main.set_hand("")
	main.build_mode.leave(true)

func _pins() -> void:
	var h: Vector2i = main.sim.hero_tile()
	for dx in 5:
		_wp(Vector2i(h.x - 8 + dx * 4, h.y - 5 - dx), "Top %d" % dx)
	await qa.wait(1.0)
	await _shot("h_pins_near")
	for dy in [0, -40, -80, 40]:
		_wp(Vector2i(h.x - 80, h.y + dy), "Capital")
	await qa.wait(1.0)
	print("N2 pins: bar %s, marks %s" % [main.hud_colony.top_rect(), main.wp_markers.mark_rects()])
	await _shot("h_pins")

func _menus() -> void:
	main.toggle_map()
	await _shot("i_map")
	main.toggle_map()
	main.open_waypoint_here()
	await _shot("i_waypoint")
	await qa.tap(KEY_ESCAPE)
	main.open_command()
	await _shot("i_command")
	main.command.leave(true)
	main.menu_bar.open_more()
	await _shot("i_more")
	main.menu_bar.close_more()
	main.open_console("")
	await _shot("i_console")
	await qa.tap(KEY_ESCAPE)
	main.open_menu()
	await _shot("i_pause")
	main.hud.open_options()
	await _shot("i_options")
	main.hud.close_options()
	main.hud.close_menu()

func _news() -> void:
	var hud = main.hud
	main.open_diplomacy()
	await qa.wait(1.0)
	hud.toast(LONG)
	await _shot("j_news_desk")
	print("N2 news %s over %s" % [hud.toast_box.get_global_rect(), main.civ_desk.panel.get_global_rect()])
	main.civ_desk.close()

## Four phones or four wide windows on each sheet.
func _sheets() -> void:
	var cols := 4 if size.x < 700 else 2
	var per := 4
	var n := 0
	for i in range(0, qa.shots.size(), per):
		var rows := ceili(per / float(cols))
		var sheet := Image.create(cols * (size.x + 8), rows * (size.y + 8), false, Image.FORMAT_RGB8)
		sheet.fill(Color.MAGENTA)
		var names := []
		for k in mini(per, qa.shots.size() - i):
			var img := Image.load_from_file(out.path_join(qa.shots[i + k]))
			if img == null:
				continue
			img.convert(Image.FORMAT_RGB8)
			sheet.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i((k % cols) * (size.x + 8), (k / cols) * (size.y + 8)))
			names.append(qa.shots[i + k])
		sheet.save_png(out.path_join("sheet_%02d.png" % n))
		print("N2 sheet_%02d: %s" % [n, ", ".join(names)])
		n += 1
