extends RefCounted
## Lane uifix-hud (QA run 1, 2026-12-05): HUD pieces that covered each other at 1280x720, 1366x768 and
## 1920x1080. V-6 console line over the health bar, V-7 console log drawn over a full screen, V-8 Controls card
## over the clock card, V-11 the slot-name flash over the More popup / under People, V-12 building panel vs the
## minimap (and the floating Speed/Zoom badge), V-13 the "Saved" toast as a bare word, V-16 VSync row without
## On/Off, V-18 the pause panel over the resource bar's third row.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]

# --- helpers ---------------------------------------------------------------------------------------------

## A main in its own SubViewport of size `vp`, ui scale following that viewport now (not a frame later).
func _main_at(t, vp: Vector2i):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "uifix_hud_saves/"
	m.worlds_dir = t.tmp_dir + "uifix_hud_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	m.set_hand("")
	return m

## Every container under `n` lays out now (a synchronous test gets no frame for the deferred sorts).
static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

## v034-join: a screen built late (m._process) guesses the scale from the headless root window, 64 px small: the margins
## then counted at 1x under a 2x or 3x panel. The game's own scale goes back first.
func _settle(m) -> void:
	GameTheme.ui_scale = GameTheme.scale_for(m.get_viewport().get_visible_rect().size)
	for i in 3:
		for r in [m.hud_colony.root, m.hud_survival.root, m.hud.root, m.console.box, m.menu_bar.more, m.menu_bar.hint_box]:
			_sort(r)
		for l: Label in m.hud_colony.panel.find_children("*", "Label", true, false):
			l.get_minimum_size()
		m.hud_colony._place_panel()

func _frames(m, n: int, dt := 0.016) -> void:
	for i in n:
		m._process(dt)
		m.hud_colony._process(dt)
		m.menu_bar._process(0.0)
		m.console._process(dt)

static func _badge_rect(m) -> Rect2:
	var badge: Label = m.hud.status_label
	var bs: Vector2 = badge.get_combined_minimum_size()
	return Rect2(Vector2(badge.get_global_rect().end.x - bs.x, badge.get_global_rect().position.y), bs)

func _rich(m) -> void:
	var c = m.sim.colony
	c.tech.unlock_all()
	for r in Defs.RES_COUNT:
		c.stock[r] = 10000                     # sandbox-like: every good, 5-digit counts (3 chip rows)
	for i in 3:
		m._process(0.3)
	_settle(m)

# --- V-6 / V-7 / V-8 / V-11 / V-13 / V-16 / V-18 at every size -----------------------------------------

func scene_test_uifix_hud_layout_every_size(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var m = _main_at(t, vp)
		var k: int = GameTheme.ui_scale
		t.check(k == GameTheme.scale_for(Vector2(vp)), "%s: ui scale %d" % [vp, k])
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		_rich(m)
		var bar: Rect2 = m.menu_bar.bar_rect()
		var res: Rect2 = m.hud_colony._res_bar.get_global_rect()
		t.check(bar.has_area() and res.has_area(), "%s: no menu bar / resource bar rect" % vp)

		# V-6: the console's input line clears the health bar (and the menu bar)
		m.open_console("")
		_settle(m)
		var cr: Rect2 = m.console.box.get_global_rect()
		var hp: Rect2 = m.hud_survival.hp_bar.get_global_rect()
		t.check(m.console.is_open() and m.console.box.visible, "%s: console did not open" % vp)
		t.check(view.encloses(cr), "%s: console %s off screen" % [vp, cr])
		t.check(not cr.intersects(hp), "%s: console %s covers the health bar %s" % [vp, cr, hp])
		t.check(not cr.intersects(bar), "%s: console %s covers the menu bar %s" % [vp, cr, bar])
		m.console.print_line("Time set to day")
		m.console.close()
		_frames(m, 1)
		t.check(m.console.box.visible, "%s: console log not shown after closing" % vp)

		# V-7 + V-11: People (a full screen): the log hides under it, the slot-name flash stays off it
		m.press_menu(m.menus.slot_of("people"))
		_frames(m, 2)
		_settle(m)
		t.check(m.overview.is_open(), "%s: People did not open" % vp)
		t.check(not m.console.box.is_visible_in_tree(), "%s: console log drawn over the People screen" % vp)
		var ov: Rect2 = m.overview.root.get_global_rect()
		var hb: Control = m.menu_bar.hint_box
		if hb.visible:
			t.check(not hb.get_global_rect().intersects(ov), "%s: slot-name flash %s under the People screen %s" % [vp, hb.get_global_rect(), ov])
		m.press_menu(m.menus.slot_of("people"))
		_frames(m, 2)
		t.check(not m.overview.is_open(), "%s: People did not close" % vp)
		t.check(m.console.box.is_visible_in_tree(), "%s: console log not back after People closed" % vp)

		# V-11: More: the flash stays off the popup
		m.press_menu(m.menus.slot_of("more"))
		_frames(m, 1)
		_settle(m)
		m.menu_bar._place_popups()
		var more: Rect2 = m.menu_bar.more.get_global_rect()
		t.check(m.menu_bar.more_open(), "%s: More did not open" % vp)
		if hb.visible:
			t.check(not hb.get_global_rect().intersects(more), "%s: slot-name flash %s covers the More popup %s" % [vp, hb.get_global_rect(), more])
			t.check(view.encloses(hb.get_global_rect()), "%s: flash %s off screen" % [vp, hb.get_global_rect()])
		t.check(not more.intersects(bar), "%s: More popup %s covers the bar %s" % [vp, more, bar])
		m.menu_bar.close_more()
		m.menu_bar._hint_t = 0.0
		hb.visible = false

		# V-8: More > Controls clears the clock card, the health bar and the menu bar
		m._more_action("help")
		_settle(m)
		var help: Control = m.hud_survival.help
		var hr: Rect2 = help.get_global_rect()
		var clock: Rect2 = m.hud_survival._card.get_global_rect()
		t.check(help.visible, "%s: Controls card not shown" % vp)
		t.check(view.encloses(hr), "%s: Controls card %s off screen" % [vp, hr])
		t.check(not hr.intersects(clock), "%s: Controls card %s covers the clock card %s" % [vp, hr, clock])
		t.check(not hr.intersects(hp), "%s: Controls card %s covers the health bar %s" % [vp, hr, hp])
		t.check(not hr.intersects(bar), "%s: Controls card %s covers the menu bar %s" % [vp, hr, bar])
		m.hud_survival.close_help()

		# V-13: "Saved" is a readable toast box (pixel font in a themed panel), off the bars
		m.hud.toast("Saved")
		_frames(m, 1)
		_settle(m)
		var tb = m.hud.get("toast_box")
		t.check(tb is PanelContainer, "%s: no toast box (the toast is a bare word in the badge)" % vp)
		if tb is PanelContainer:
			var tr: Rect2 = tb.get_global_rect()
			var tl: Label = tb.find_children("*", "Label", true, false)[0] if tb.find_children("*", "Label", true, false).size() > 0 else null
			t.check(tb.visible and tl != null and tl.text == "Saved", "%s: toast box not showing 'Saved'" % vp)
			t.check(String(tb.theme_type_variation) in ["GameTooltip", "GamePanel"], "%s: toast box style %s" % [vp, tb.theme_type_variation])
			if tl != null:
				t.check(tl.get_theme_font_size(&"font_size") >= PixelFont.size_for(k, 1), "%s: toast font %d" % [vp, tl.get_theme_font_size(&"font_size")])
			t.check(tr.size.y >= 14 * k and tr.size.x >= 30 * k, "%s: toast box %s too small" % [vp, tr.size])
			t.check(view.encloses(tr), "%s: toast %s off screen" % [vp, tr])
			t.check(not tr.intersects(res), "%s: toast %s over the resource bar %s" % [vp, tr, res])
			t.check(not tr.intersects(bar), "%s: toast %s over the menu bar" % [vp, tr])
		t.check(not m.hud.status_label.text.contains("Saved"), "%s: the badge still carries the toast as a bare word" % vp)

		# V-18: the pause panel clears the resource bar (3 chip rows) and the menu bar
		m.open_menu()
		_settle(m)
		var pr: Rect2 = m.hud.panel.get_global_rect()
		t.check(m.hud.panel.visible, "%s: pause panel not shown" % vp)
		t.check(view.encloses(pr), "%s: pause panel %s off screen" % [vp, pr])
		t.check(not pr.intersects(res), "%s: pause panel %s covers the resource bar %s" % [vp, pr, res])
		t.check(not pr.intersects(bar), "%s: pause panel %s covers the menu bar %s" % [vp, pr, bar])

		# V-16: the VSync row says On / Off
		m.hud.open_options()
		_settle(m)
		var o = m.hud.options
		t.check(o != null and o.visible, "%s: options not shown" % vp)
		if o != null:
			var orr: Rect2 = o.get_global_rect()
			t.check(not orr.intersects(bar), "%s: options %s cover the menu bar" % [vp, orr])
			var st = o.settings
			if st != null:
				var was: bool = bool(st.vsync)
				st.vsync = true
				o._refresh()
				t.check(o.vsync_check.text == "On", "%s: VSync on reads '%s'" % [vp, o.vsync_check.text])
				st.vsync = false
				o._refresh()
				t.check(o.vsync_check.text == "Off", "%s: VSync off reads '%s'" % [vp, o.vsync_check.text])
				st.vsync = was
				o._refresh()
		m.hud.close_menu()
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# --- V-12: building panel + minimap + badge ------------------------------------------------------------

func scene_test_uifix_hud_panel_keeps_minimap(t) -> void:
	var keep: int = GameTheme.ui_scale
	# Lane lv-port-2: the machine shop lands on random ground, so some runs had two red "can't reach" lines more and a
	# panel too tall for the room under the badge. Both cases run at every size now: the flag is set here each time.
	for vc: Array in SIZES.map(func(x): return [x, false]) + SIZES.map(func(x): return [x, true]):
		var vp: Vector2i = vc[0]
		var cut: bool = vc[1]
		var m = _main_at(t, vp)
		var k: int = GameTheme.ui_scale
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		var s = m.sim
		var c = s.colony
		c.tech.unlock_all()
		for r in Defs.RES_COUNT:
			c.stock[r] = 40
		var h: Vector2i = s.hero_tile()
		var b: Dictionary = c._new_building("machine_shop", posmod(h.x + 20, Defs.WORLD_W), h.y + 20)
		b.done = true
		c._add_building(b)
		if cut:                                       # closed-off: the mark alone, on open land, is no red line any more
			for y in range(int(b.y) - 1, int(b.y) + int(b.h) + 1):
				for x in range(int(b.x) - 1, int(b.x) + int(b.w) + 1):
					if not Rect2i(int(b.x), int(b.y), int(b.w), int(b.h)).has_point(Vector2i(x, y)):
						s.world.set_tile(x, y, Defs.Terrain.WATER)
		b["wear"] = 90
		s.enqueue(Commands.set_target(s.tick, int(b.id), 10))
		for i in 2:
			m._process(0.05)
		m.select_building(int(b.id))
		for i in 3:
			b["unreach"] = c.tick + 100000 if cut else 0
			m._process(0.3)
			b["unreach"] = c.tick + 100000 if cut else 0
			m.hud_colony.show_building(s, int(b.id))
			_settle(m)
		var hc = m.hud_colony
		t.check(hc.panel.visible, "%s: building panel not shown" % vp)
		if m.minimap == null:
			t.check(false, "%s: no minimap in this build" % vp)
			m.get_parent().queue_free()
			continue
		if not m.minimap.visible:
			m.toggle_minimap()                    # N: the minimap shows with the panel open
			for i in 2:
				m._process(0.3)
				b["unreach"] = c.tick + 100000 if cut else 0
				m.hud_colony.show_building(s, int(b.id))
				_settle(m)
		t.check(m.minimap.visible, "%s: minimap hidden with a building selected" % vp)
		var pr: Rect2 = hc.panel.get_global_rect()
		var mm: Rect2 = m.minimap.get_global_rect()
		var bar: Rect2 = m.menu_bar.bar_rect()
		t.check(view.encloses(pr), "%s: panel %s off screen" % [vp, pr])
		t.check(not pr.intersects(mm), "%s: panel %s covers the minimap %s" % [vp, pr, mm])
		t.check(not pr.intersects(bar), "%s: panel %s covers the menu bar %s" % [vp, pr, bar])
		var cl: Rect2 = hc._hotbar_rect()
		if pr.size.y <= cl.position.y - mm.end.y - 18 * k:   # room for it between the badge and the pack box
			t.check(not pr.intersects(cl), "%s: panel %s covers the hotbar / pack box %s" % [vp, pr, cl])
		print("  uifix-hud %s cut=%s: panel %s, minimap %s, bottom cluster %s" % [vp, cut, pr, mm, cl])
		t.check(hc._alert.visible == cut, "%s: red line shown %s, flag %s" % [vp, hc._alert.visible, cut])
		var ib: ScrollContainer = hc._info_box
		var hid: float = hc._info.get_combined_minimum_size().y - ib.size.y      # details below the fold
		print("    details %s px, %d hidden, scroll mode %d" % [ib.size, int(hid), ib.vertical_scroll_mode])
		# v034-join: all of them, or three lines of them in a scroll box. Three whole lines are 29 art px, not 30.
		t.check(hid <= 0.5 or ib.size.y >= 30 * k, "%s: details squeezed to %s, %d px hidden" % [vp, ib.size, int(hid)])
		var mid: ScrollContainer = hc._mid_box
		var rolls: bool = ib.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED or mid.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
		print("    middle part %d of %d px, scrolls %s, hint '%s'" % [int(mid.size.y), int(hc._mid.size.y), rolls, hc._hint.text])
		t.check(not rolls or not hc._hint.visible or hc._hint.text != str(hc.get("HINT_STORE")), "%s cut=%s: part of the card scrolls under the long hint" % [vp, cut])
		if ib.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED:
			t.check(hid <= 0.5, "%s: %d px of details cut with no scroll bar" % [vp, int(hid)])
		else:
			# v034-join: a card narrow enough to stand beside the bar shows its whole middle part, and its details may
			# scroll there, but only once the card has taken all the height down to the screen's edge.
			var no_room: bool = pr.end.y >= view.end.y - 8 * k and mid.size.y >= hc._mid.size.y - 0.5
			t.check(hid > 0.0 and (cut or no_room), "%s cut=%s: details scroll with %d px hidden, card %s" % [vp, cut, int(hid), pr])
			t.check(ib.get_v_scroll_bar().max_value >= hc._info.get_combined_minimum_size().y - 0.5, "%s: can't scroll to the last line" % vp)
		for w: Control in [hc._title, hc._alert, hc._hint]:
			t.check(not w.visible or pr.encloses(w.get_global_rect()), "%s: %s %s outside the panel %s" % [vp, w.name, w.get_global_rect(), pr])
		t.check(not pr.intersects(hc._res_bar.get_global_rect()), "%s: panel %s covers the resource bar" % [vp, pr])
		var br := _badge_rect(m)
		t.check(m.hud.status_label.visible and m.hud.status_label.text != "", "%s: badge not shown" % vp)
		t.check(not br.intersects(pr), "%s: badge %s inside the panel %s" % [vp, br, pr])
		t.check(not br.intersects(mm), "%s: badge %s over the minimap %s" % [vp, br, mm])
		t.check(br.position.y >= mm.end.y and br.position.y <= mm.end.y + 8 * k, "%s: badge %s not under the minimap %s (floats)" % [vp, br, mm])
		t.check(br.end.x >= vp.x - 8 * k, "%s: badge %s not at the right edge (floats left of the panel)" % [vp, br])
		if cut:                                       # a way there again: the full details come back
			b["unreach"] = 0
			for i in 2:
				hc.show_building(s, int(b.id))
				_settle(m)
			# the same rule as above: only the details may scroll, and only once the card has all the height
			var back: Rect2 = hc.panel.get_global_rect()
			var whole: bool = mid.size.y >= hc._mid.size.y - 0.5
			print("    a way again: panel %s, middle part %d of %d px, details %d of %d px, scroll mode %d" % [back, int(mid.size.y), int(hc._mid.size.y),
				int(ib.size.y), int(hc._info.get_combined_minimum_size().y), ib.vertical_scroll_mode])
			t.check(whole, "%s: the middle part still scrolls with room again: %d of %d px" % [vp, int(mid.size.y), int(hc._mid.size.y)])
			t.check(ib.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED or back.end.y >= view.end.y - 8 * k, "%s: details still scroll with room again: card %s" % [vp, back])
		m.deselect()
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep
