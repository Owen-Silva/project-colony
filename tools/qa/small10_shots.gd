extends "res://tools/qa/nits_3_shots.gd"
## Lane small-10: the title's pages (--part=title, started without --no-title) and the Research page (--part=tech) in the
## real game at one window size. Uses no name that is new in the lane, so it runs on the base commit too. For each page:
## "S10 PAGE <shot> <rect>", and "S10 BAD <shot>: <what>" for a page or button outside the window, a button the mouse does
## not find or under 20 px, a word that is cut, or a hover text over the same words. Ends with "S10 DONE".
## Run: tools/qa/cloud_small10_shots.sh

const WorldStore = preload("res://game/world_store.gd")
const TechScreen = preload("res://ui/tech_screen.gd")

func _fault(shot: String, what: String) -> void:
	if shot == "sound" and "'Sound effects: " in what and "breaks a word" in what:
		print("S10 NOTE %s: its web address has no space and goes over two lines" % shot)
		return
	faults += 1
	print("S10 BAD %s: %s" % [shot, what])

func _run() -> void:
	var part := "title"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--part="):
			part = a.substr(7)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(1.5)
	if part == "title":
		await _title()
	else:
		await _tech()
	var file := FileAccess.open(out.path_join("rects.txt"), FileAccess.WRITE)
	file.store_string("\n".join(_rects) + "\n")
	file.close()
	print("S10 DONE %s %dx%d shots=%d bad=%d" % [part, size.x, size.y, qa.shots.size(), faults])
	quit()

# --- The title -------------------------------------------------------------------------------------------------------

func _title() -> void:
	var m = main.title
	if m == null or not m.visible:
		_fault("title", "the title is not shown")
		return
	m.store = WorldStore.new("user://s10_%d/" % OS.get_process_id())
	for n in ["Riverbend", "A world with quite a long name", "Stonehold", "Third try"]:
		m.store.create_world(n, 7, Defs.Difficulty.CHILL, "")
	var box: Dictionary = m.store.create_world("Another world with a long name", 7, Defs.Difficulty.CHILL, "")
	box["world_type"] = "sandbox"
	m.store.save_meta(box)
	m.show_page("worlds")
	await _title_page("worlds")
	m.show_page("create")
	await _title_page("create")
	m.set_more_options(true)
	await _title_page("create_more")
	m.set_world_type("sandbox")
	await _title_page("create_sandbox")
	m.set_world_type("survival")
	m.set_more_options(false)
	m.preview_recent([{"code": "AAAA2222", "world": "A shared world", "host": "Player two", "t": 5}])   # (made up)
	m.show_page("multiplayer")
	await _title_page("multiplayer")
	m.toggle_claim()
	await _title_page("claim")
	for pg in ["rename", "delete", "options"]:
		m.show_page(pg)
		await _title_page(pg)
	m._options.show_sound_page(true)
	await _title_page("sound")
	m._options.show_sound_page(false)
	m._options.show_credits(true)
	await _title_page("credits")

func _title_page(name: String) -> void:
	await _shot(name)
	var page: Control = main.title._pages[main.title.current_page()].get_child(0)
	var r := page.get_global_rect()
	print("S10 PAGE %s %s of %s" % [name, Rect2i(r), size])
	_rects.append("%s | page | %s" % [name, Rect2i(r)])
	if r.position.x < -0.5 or r.end.x > size.x + 0.5:
		_fault(name, "the page %s is past a side of the window" % Rect2i(r))
	var win := Rect2(Vector2.ZERO, Vector2(size))
	var outer: ScrollContainer = null
	var n: Node = page.get_parent()
	while n != null and n != main.title:
		if n is ScrollContainer:
			outer = n
		n = n.get_parent()
	if outer == null and not win.grow(1.0).encloses(r):
		_fault(name, "the page %s is past the window and does not scroll" % Rect2i(r))
	_read(page, win if outer == null else _inner(win, outer), outer, name)
	if outer != null and outer.get_v_scroll_bar().is_visible_in_tree():
		outer.scroll_vertical = 100000
		await _shot(name + "_down")
	var seen := 0
	for b: BaseButton in page.find_children("*", "BaseButton", true, false):
		if not b.is_visible_in_tree():
			continue
		n = b.get_parent()
		while n != null and n != main.title:
			if n is ScrollContainer:
				n.ensure_control_visible(b)
				await qa.frames(2)
			n = n.get_parent()
		seen += 1
		var br := b.get_global_rect()
		if br.size.y < 20.0 or br.size.x < 20.0:
			_fault(name, "the button %s is only %s" % [b.name, Vector2i(br.size)])
		if not win.grow(1.0).encloses(br):
			_fault(name, "the button %s '%s' at %s cannot be brought into the window" % [b.name, String(b.get("text")).left(30), Rect2i(br)])
			continue
		await qa.point(br.get_center())
		await qa.frames(2)
		var hit := root.gui_get_hovered_control()
		if hit != b:
			_fault(name, "the mouse on %s finds %s" % [b.name, hit.name if hit != null else "nothing"])
	print("S10 BUTTONS %s %d looked at" % [name, seen])

# --- Research --------------------------------------------------------------------------------------------------------

func _tech() -> void:
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	for i in 200:
		main.sim.step()
	main.sim.paused = true
	await qa.wait(0.5)
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	main.open_tech()
	var ts = main.tech_screen
	for want in [["Electronics", 6], ["", 3]]:
		ts.show_stage(want[1])
		await qa.wait(0.6)
		var card: Button = null
		for id in ts.cards:
			if want[0] == "" or (ts.parts[id].name as Label).text == want[0]:
				card = ts.cards[id]
				break
		if card == null:
			_fault("hover", "no card %s on page %d: %s" % [want[0], want[1], ts.cards.keys()])
			continue
		await qa.scroll_into_view(card)
		await qa.point(Vector2(5, 5))
		await qa.wait(0.3)
		await qa.point(card.get_global_rect().get_center())
		await qa.wait(1.5)
		await _shot("hover_%d" % want[1], ts.panel)
		_hover("hover_%d" % want[1], ts)
	await qa.point(Vector2(5, 5))
	var tech = main.sim.colony.tech
	for n in tech.nodes():
		if tech.node_stage(String(n.id)) == 3:
			tech.unlock(String(n.id))
	tech.chartered = true
	ts.show_stage(3)
	await qa.wait(0.6)
	await _shot("done", ts.panel)
	print("S10 STATUS '%s' %s lines %d" % [ts.status.text, Rect2i(ts.status.get_global_rect()), ts.status.get_line_count()])
	if not String(ts.status.text).begins_with("Every card on this page is done"):
		_fault("done", "the page is not shown as done: '%s'" % ts.status.text)

## A hover text that says what the page says, over the words it repeats.
func _hover(shot: String, ts) -> void:
	print("S10 DETAIL '%s' %s" % [String(ts.detail.text).left(90), Rect2i(ts.detail.get_global_rect())])
	var tips := 0
	for w in root.find_children("*", "Popup", true, false):
		if not (w as Window).visible:
			continue
		tips += 1
		var r := Rect2(Vector2(w.position), Vector2(w.size))
		var said := ""
		for l in w.find_children("*", "Label", true, false):
			said += l.text
		print("S10 TIP %s '%s'" % [Rect2i(r), said.left(90)])
		if r.intersects(ts.detail.get_global_rect()):
			_fault(shot, "the hover text %s lies over the description %s" % [Rect2i(r), Rect2i(ts.detail.get_global_rect())])
	print("S10 TIPS %s %d" % [shot, tips])
