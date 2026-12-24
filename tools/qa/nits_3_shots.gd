extends SceneTree
## Lane nits-3: every full page and the lane's seven faults in the real game (main.tscn, a town with citizens), at one
## window size. Uses no name that is new in the lane, so the same file runs on the base commit: there it shows the
## faults. For each picture: "N3 PAGE <shot> <rect>", and one "N3 FAULT <shot> <what>" for a page or a button past the
## window, a word that is cut or broken, or two parts that lie over each other. Every word and button of the page goes
## into rects.txt (the wide windows must be the same before and after). Ends with "N3 DONE <WxH> shots=N faults=N".
## Run: tools/qa/cloud_nits_3_shots.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Commands = preload("res://sim/commands.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const TICKS := 7200

class Friends extends RefCounted:
	signal roster_changed
	var role := "client"
	var code := ""
	var my_pid := 1
	func players_info() -> Array:
		var out := []
		for p in [["Player one", "Riverfolk"], ["Player two", "Stonehold"], ["Player number three", "Ashen"]]:
			var i := out.size()
			out.append({"pid": i, "name": p[0], "civ": p[1], "color": i, "online": i < 2, "host": i == 0, "me": i == 1,
				"banned": false, "ping": 40 if i < 2 else -1, "late": false})
		return out

var main
var qa
var out := "shots"
var size := Vector2i(1280, 720)
var faults := 0
var _rects: Array = []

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

func _fault(shot: String, what: String) -> void:
	faults += 1
	print("N3 FAULT %s: %s" % [shot, what])

## A picture, and the measures of `page` (the page's own panel).
func _shot(name: String, page: Control = null) -> void:
	await qa.wait(0.4)
	var was := Rect2()
	for i in 20:                                 # until the page stands still (the first one takes longest)
		if page == null or page.get_global_rect() == was:
			break
		was = page.get_global_rect()
		await qa.wait(0.2)
	await qa.shot(name)
	if page == null:
		return
	var win := Rect2(Vector2.ZERO, Vector2(size))
	var r := page.get_global_rect()
	print("N3 PAGE %s %s of %s%s" % [name, Rect2i(r), size, "" if page.is_visible_in_tree() else " NOT SHOWN"])
	if not page.is_visible_in_tree():
		_fault(name, "the page is not shown")
	if not win.grow(1.0).encloses(r):
		_fault(name, "page %s is past the window %s" % [Rect2i(r), size])
	var free: float = size.y - load("res://ui/menu_bar.gd").reserve_px(Vector2(size))
	if r.end.y > free + 1.0:                     # Economy and the desk do so by design, on both trees: compare them
		print("N3 LOW %s ends at %d, the menu bar's room starts at %d" % [name, r.end.y, free])
	_rects.append("%s | page | %s" % [name, Rect2i(r)])
	_read(page, win, null, name)

## What a list lets through, one direction at a time: where it cannot scroll, only what stands in it and in the lists
## around it; where it can, everything.
func _inner(clip: Rect2, sc: ScrollContainer) -> Rect2:
	var r := clip.intersection(sc.get_global_rect())
	if sc.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
		r.position.x = -1e6
		r.size.x = 2e6
	if sc.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
		r.position.y = -1e6
		r.size.y = 2e6
	return r

## Every shown word, button and list under `n`. `clip`: what the lists above let through; `by`: the nearest list.
func _read(n: Node, clip: Rect2, by: ScrollContainer, shot: String) -> void:
	for ch in n.get_children():
		if (ch is CanvasItem and not (ch as CanvasItem).visible) or (ch is Control and (ch as Control).modulate.a < 0.05):
			continue
		var c2 := clip
		var b2 := by
		if ch is Control:
			var c := ch as Control
			var r := c.get_global_rect()
			if (c is Label or c is BaseButton or c is ScrollContainer) and r.has_area():
				_judge(c, r, clip, by, shot)
			if c is ScrollContainer:
				c2 = _inner(clip, c)
				b2 = c
			elif c.clip_contents:
				continue                         # a strip that moves by itself
		_read(ch, c2, b2, shot)

## A list that cannot scroll sideways must keep its up-and-down bar beside what stands in it.
func _covered(r: Rect2, by: ScrollContainer) -> bool:
	if by == null or by.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED or not by.get_v_scroll_bar().is_visible_in_tree():
		return false
	var bar := by.get_v_scroll_bar().get_global_rect()
	return r.end.x > bar.position.x + 1.5 and r.position.x < bar.end.x

## Where a label's words are drawn: its box is often as wide as the whole row.
func _drawn(l: Label, r: Rect2) -> Rect2:
	var f: Font = l.get_theme_font(&"font")
	var fs := l.get_theme_font_size(&"font_size")
	var w := 0.0
	if l.autowrap_mode == TextServer.AUTOWRAP_OFF:
		for part in l.text.split("\n"):
			w = maxf(w, f.get_string_size(part, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	else:
		w = f.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, r.size.x, fs, l.max_lines_visible,
			TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).x
	w = minf(w, r.size.x)
	var at := r.position.x
	if l.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER:
		at += (r.size.x - w) / 2.0
	elif l.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT:
		at += r.size.x - w
	return Rect2(at, r.position.y, w, r.size.y)

func _judge(c: Control, r: Rect2, clip: Rect2, by: ScrollContainer, shot: String) -> void:
	var text := String(c.text) if c is Label or c is Button else ""
	_rects.append("%s | %s | %s | %s" % [shot, c.get_class(), text.replace("\n", " / "), Rect2i(r)])
	var what := "%s '%s'" % [&"word" if c is Label else c.name, text.replace("\n", " / ").left(44)]
	# past the edge (`clip` has no end where a list scrolls)
	var side := r.position.x < clip.position.x - 1.5 or r.end.x > clip.end.x + 1.5
	var tall := r.position.y < clip.position.y - 1.5 or r.end.y > clip.end.y + 1.5
	if (side or tall) and (text != "" or not c is Label):
		_fault(shot, "%s at %s is past %s" % [what, Rect2i(r), "the window" if by == null else "the list %s %s" % [by.name, Rect2i(clip)]])
	if _covered(_drawn(c, r) if c is Label else r, by):
		_fault(shot, "%s at %s lies under the bar of the list %s" % [what, Rect2i(r), by.name])
	if text == "":
		return
	var f: Font = c.get_theme_font(&"font")
	var fs := c.get_theme_font_size(&"font_size")
	var room := r.size.x
	if c is Button:
		room -= c.get_theme_stylebox(&"normal").get_minimum_size().x
		if c is OptionButton:
			var arrow := c.get_theme_icon(&"arrow")
			room -= (arrow.get_width() if arrow != null else 0) + c.get_theme_constant(&"h_separation")
	var wraps: bool = c.autowrap_mode != TextServer.AUTOWRAP_OFF
	var need := 0.0
	for part in (text.replace("\n", " ").split(" ", false) if wraps else text.split("\n")):
		need = maxf(need, f.get_string_size(part, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	if need > room + 1.5 and (wraps or c is Button or c.clip_text or c.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING):
		_fault(shot, "%s %s: needs %d, has %d" % [what, "breaks a word" if wraps else "is cut", need, room])
	if c is Label and c.max_lines_visible > 0 and c.get_line_count() > c.max_lines_visible:    # by design on a wide page
		print("N3 LINES %s %s shows %d of its %d lines" % [shot, what, c.max_lines_visible, c.get_line_count()])

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(1.0)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	while main.sim.tick < TICKS:                 # the same tick on every run, whatever the frames took
		main.sim.step()
	main.sim.paused = true
	main.cit_ui.sync()
	await qa.wait(1.0)
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	print("N3 START %dx%d tick %d scale %d" % [size.x, size.y, main.sim.tick, load("res://ui/game_theme.gd").ui_scale])
	await _people()
	await _gov()
	await _econ()
	await _storage()
	await _desks()
	await _menus()
	await _site()
	await _agreement()
	await _map()
	await _away()
	var file := FileAccess.open(out.path_join("rects.txt"), FileAccess.WRITE)
	file.store_string("\n".join(_rects) + "\n")
	file.close()
	print("N3 DONE %dx%d shots=%d faults=%d" % [size.x, size.y, qa.shots.size(), faults])
	quit()

func _people() -> void:
	main.overview.open(main.sim)
	await qa.wait(1.5)
	await _shot("overview", main.overview.panel)
	main.overview.close()
	var p = main.cit_ui.people
	p.open()
	await _shot("people", p.panel)
	p.show_side("notables")
	await _shot("notables", p.panel)
	p.show_side("families")
	p.close()

func _gov() -> void:
	var g = main.cit_ui.gov
	g.open()
	for tab: Array in g.TABS:
		g.show_tab(tab[0])
		await _shot("gov_" + String(tab[0]), g.panel)
	g.close()

func _econ() -> void:
	var e = main.econ_screen
	e.use_fake(Fake.make("boom"))
	e.open(null)
	for pg: Array in e.PAGES:
		e.show_page(pg[0])
		e.refresh_current()
		await _shot("econ_" + String(pg[0]), e.panel)
	e.close()

func _storage() -> void:
	for b in main.sim.colony.buildings:
		if Defs.BUILDINGS[b.kind].get("store", 0) > 0 and b.done:
			main.open_storage(int(b.id))
			await _shot("storage", main.storage_screen.panel)
			main.storage_screen.close()
			return
	print("N3 no storage")

func _desks() -> void:
	main.open_tech()
	for st in [1, 3, 5]:
		main.tech_screen.show_stage(st)
		await _shot("tech_%d" % st, main.tech_screen.panel)
	main.tech_screen.close()
	main.trade_screen.open(main.sim)
	await _shot("trade", main.trade_screen.panel)
	main.trade_screen.close()
	main.army_screen.open(main.sim)
	for i in main.army_screen.TABS.size():
		main.army_screen.show_tab(i)
		await _shot("army_%s" % String(main.army_screen.TABS[i]).to_lower(), main.army_screen.panel)
	main.army_screen.close()
	main.inventory.open(main.sim)
	await _shot("picker", main.inventory.panel)
	main.inventory.close()

func _menus() -> void:
	main.open_menu()
	main.hud.open_options()
	await _shot("settings", main.hud.options)
	main.hud.close_options()
	main.hud.close_menu()
	var pp = PlayersPanel.shared(main.hud)
	pp.open(Friends.new())
	await _shot("players", pp.panel)
	pp.close()

## Fault 4: the card of a building that is not done yet.
func _site() -> void:
	var c = main.sim.colony
	var h: Vector2i = main.sim.hero_tile()
	var had: int = c.buildings.size()
	for i in 400:
		main.sim.enqueue(Commands.place(main.sim.tick, "house", posmod(h.x - 20 + (i % 20) * 2, Defs.WORLD_W), h.y - 20 + (i / 20) * 2))
		main.sim.step()
		if c.buildings.size() > had:
			break
	if c.buildings.size() == had or c.buildings.back().done:
		_fault("site", "no building site was placed")
		return
	main.select_building(int(c.buildings.back().id))
	await qa.wait(0.8)
	var t: Label = main.hud_colony._title
	var page: Node = t
	while not page is PanelContainer:
		page = page.get_parent()
	await _shot("site", page)
	main.deselect()

## Fault 6: a term of an agreement, "You share" a map.
func _agreement() -> void:
	var s = main.sim
	var ids: Array = s.civs.civ_ids() if s.civs != null else []
	if ids.is_empty():
		_fault("agreement", "no civilization in this world")
		return
	s.players[0].trade.meet(s, ids[0], "test")
	main.open_diplomacy()
	var desk = main.civ_desk
	desk.show_civ(ids[0])
	await qa.wait(0.8)
	await _shot("desk", desk.panel)
	desk.civs.offer_btn.pressed.emit()
	await qa.wait(0.8)
	var row: Node = desk.civs.box.find_child("Row_0", true, false)
	if row == null:
		_fault("agreement", "no term row: '%s'" % desk.civs.offer_btn.tooltip_text)
	else:
		var kind: OptionButton = row.find_child("Kind", true, false)
		kind.select(Diplo.MAP)
		kind.item_selected.emit(Diplo.MAP)
		await qa.wait(0.8)
		await _shot("agreement", desk.panel)
		var side: OptionButton = desk.civs.box.find_child("Row_0", true, false).find_child("Side", true, false)
		print("N3 side '%s' %s" % [side.text, Rect2i(side.get_global_rect())])
	desk.close()

## Faults 3 (the key's card under the bar) and 5 (the crew bar over a pin's name).
func _map() -> void:
	main.toggle_map()
	await _shot("map")
	var keys: Control = main.find_child("MapKeys", true, false)
	var bar: Rect2 = main.menu_bar.bar_rect()
	var kr := keys.get_global_rect()
	print("N3 map key %s, bar %s, shown %s" % [Rect2i(kr), Rect2i(bar), keys.is_visible_in_tree()])
	if keys.is_visible_in_tree() and main.menu_bar.bar.is_visible_in_tree() and kr.intersects(bar):
		_fault("map", "the key %s lies under the bar %s" % [Rect2i(kr), Rect2i(bar)])
	main.toggle_map()
	var h: Vector2i = main.sim.hero_tile()
	for at: Vector2i in [Vector2i(0, -40), Vector2i(-6, -30), Vector2i(6, -26), Vector2i(-3, -18), Vector2i(3, -14)]:
		main.sim.enqueue(Commands.waypoint_add(main.sim.tick, posmod(h.x + at.x, Defs.WORLD_W), h.y + at.y, "Capital", 2))
		main.sim.step()
	await qa.wait(0.8)
	main.open_command()
	await _shot("command")
	var card: Rect2 = main.command.card.get_global_rect()
	print("N3 crew bar %s, pins %s" % [Rect2i(card), main.wp_markers.mark_rects()])
	for m: Rect2 in main.wp_markers.mark_rects():
		if m.intersects(card):
			_fault("command", "the crew bar %s lies over a pin %s" % [Rect2i(card), Rect2i(m)])
	main.command.leave(true)

## Fault 7: the Speed and Zoom badge over the "While you were away" card.
func _away() -> void:
	main.sim.players[0].away = {"born": 12, "came": 14, "built": 23, "tech": 5,
		"died": {"battle": 4, "cold": 2, "hunger": 31, "night stalker": 3, "old age": 11, "storm": 1},
		"t1": main.sim.tick, "t0": main.sim.tick - 283 * Defs.DAY_TICKS - Defs.DAY_TICKS / 2 - 1}
	await qa.wait(1.5)
	var card: Control = main.hud_survival.away_card
	await _shot("away", card)
	var badge: Control = main.hud.status_label
	print("N3 away card %s, badge %s shown %s" % [Rect2i(card.get_global_rect()), Rect2i(badge.get_global_rect()), badge.is_visible_in_tree()])
	if card.is_visible_in_tree() and badge.is_visible_in_tree() and card.get_global_rect().intersects(badge.get_global_rect()):
		_fault("away", "the badge lies over the card")
