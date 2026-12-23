extends RefCounted
## Lane uifix-map (2026-12-05, QA run 1 fixes): the map's key list + power legend in the pixel font (V-9), the map's
## waypoint names at the HUD scale (V-14), the marker keep-clear avoiding the recent strip, the map's own zoom
## readout (V-15) and one Esc leaving command mode entered by a click on menu slot 2 (T-2).
## Scene tests in a 1280x720 SubViewport (ui scale 2), so sizes are those of a real 720p window.

const MapView = preload("res://game/map_view.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Contract = preload("res://ui/contract.gd")
const Sim = preload("res://sim/sim.gd")

const VP := Vector2i(1280, 720)

func _viewport(t) -> SubViewport:
	var sv := SubViewport.new()
	sv.size = VP
	sv.gui_disable_input = false
	t.root.add_child(sv)
	return sv

func _new_main(t, sv: SubViewport):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "uifix_map_saves/"
	m.worlds_dir = t.tmp_dir + "uifix_map_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()                               # the ui scale follows this viewport now, not a frame later
	m._process(0.016)
	_sort_all(m)
	return m

## Containers sort deferred: lay every one out now (parents first) so global rects are real this frame.
static func _sort_all(n: Node) -> void:
	for c in n.find_children("*", "Container", true, false):
		if (c as Control).is_visible_in_tree():
			c.notification(Container.NOTIFICATION_SORT_CHILDREN)

func _sim():
	var s = Sim.new()
	s.new_game(4242)
	return s

func _map(t, sv: SubViewport, s):
	var mv = MapView.new()
	sv.add_child(mv)
	mv.open(s, s.hero_tile().x, s.hero_tile().y)
	mv.update_frame(0.016)
	return mv

## A label's effective font size and whether its font is the game's pixel font (a FontFile from PixelFont).
static func _font_ok(l: Label, floor_px: int) -> bool:
	var f: Font = l.get_theme_font(&"font")
	var fs := l.get_theme_font_size(&"font_size")
	return fs >= floor_px and fs % PixelFont.SIZE == 0 and f is FontFile and (f as FontFile).fixed_size == PixelFont.SIZE

static func _key_ev(k: Key, pressed: bool) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

class Recorder extends RefCounted:
	var sizes: Array = []        # font sizes of draw_string calls
	var texts: Array = []
	func draw_texture_rect_region(_tex, _r: Rect2, _src: Rect2, _m := Color.WHITE, _t := false, _c := true) -> void:
		pass
	func draw_string(_font, _pos: Vector2, text: String, _a = 0, _w := -1.0, fs := 16, _m := Color.WHITE, _j = 3, _d = 0, _o = 0) -> void:
		sizes.append(fs)
		texts.append(text)

# --- V-9: key list + power legend ------------------------------------------------------------------------

func scene_test_uifix_map_keys_and_legend_pixel_font(t) -> void:
	var keep: int = GameTheme.ui_scale
	var sv := _viewport(t)
	var s = _sim()
	var mv = _map(t, sv, s)
	var k := GameTheme.scale_for(Vector2(VP))
	var floor_px := PixelFont.size_for(k)          # 18 px at 720p: the HUD's own text size
	var hint: Label = mv._hint
	t.check(_font_ok(hint, floor_px), "key list font: size %d (floor %d), font %s" % [hint.get_theme_font_size(&"font_size"),
		floor_px, hint.get_theme_font(&"font")])
	var card = hint.get_parent()
	while card != null and not (card is PanelContainer):
		card = card.get_parent()
	t.check(card != null and card != mv and StringName(card.theme_type_variation) == &"GamePanel",
		"key list sits on a parchment GamePanel card")
	t.check(hint.get_theme_color(&"font_color").get_luminance() < 0.35, "key list text is dark ink on parchment (lum %.2f)" % hint.get_theme_color(&"font_color").get_luminance())
	if card is Control:
		var r: Rect2 = (card as Control).get_global_rect()
		t.check(Rect2(Vector2.ZERO, Vector2(VP)).encloses(r) and r.position.x >= VP.x * 0.5 + 131.0 * k,
			"key card inside the screen, right of the pack box: %s" % r)
	mv.set_power_overlay(true)
	mv.update_frame(0.016)
	var lg: Label = mv._power_legend
	t.check(lg.visible and lg.text.begins_with("POWER"), "legend shows: '%s'" % lg.text)
	# v0.2.1 fix: with squads picked B / H are the army's tools, so the card lists the army keys, then the map's again.
	mv.army_keys = true
	mv.update_frame(0.016)
	# navy-n13: pan and zoom share the army card's first row, so B / R is row 4 (under Shift-click) and "Planes" fits in the same 9 rows.
	t.check(mv.ARMY_KEYS.size() == mv.MAP_KEYS.size(), "army card has the map card's %d rows (got %d)" % [mv.MAP_KEYS.size(), mv.ARMY_KEYS.size()])
	var words := func() -> String:
		var out := PackedStringArray()
		for l in mv._key_labels:
			out.append(l.text)
		return "|".join(out)
	t.check(words.call().contains("Shift-click|add a squad"), "squads picked: the key card has Shift-click (%s)" % words.call())
	t.check(mv._key_labels[8].text == "B / R" and mv._key_labels[9].text == "blockade / patrol",
		"squads picked: the key card says B blockade ('%s' '%s')" % [mv._key_labels[8].text, mv._key_labels[9].text])
	t.check(mv._key_labels[14].text == "Planes" and mv._key_labels[15].text == "AIR panel orders",
		"squads picked: the key card points planes to the AIR panel ('%s' '%s')" % [mv._key_labels[14].text, mv._key_labels[15].text])
	mv.army_keys = false
	mv.update_frame(0.016)
	t.check(mv._key_labels[10].text == "B" and mv._key_labels[11].text == "new waypoint",
		"no squads picked: B is a new waypoint again ('%s')" % mv._key_labels[11].text)
	# map-1222: every key once per list (B and H were in two rows), the family chips named once, distances say "tiles"
	for keys: Array in [mv.MAP_KEYS, mv.ARMY_KEYS]:
		var once := {}
		for row: Array in keys:
			for part in String(row[0]).replace("/", " ").replace(",", " ").split(" ", false):
				t.check(not once.has(part) or part == "drag", "the key list has '%s' once" % part)
				once[part] = true
		t.check(String(keys[-1][0]).begins_with("Chip") and String(keys[-1][1]) == "Family 3's site", "the last row names the family chips: %s" % [keys[-1]])
	t.check(words.call().contains("Chip 3|Family 3's site"), "the card shows it (%s)" % words.call())
	t.check(words.call().contains("Shift-click|pick a squad"), "no squads picked: the key card has Shift-click (%s)" % words.call())
	t.check(_font_ok(lg, floor_px), "legend font: size %d (floor %d)" % [lg.get_theme_font_size(&"font_size"), floor_px])
	t.check(lg.get_theme_color(&"font_color").get_luminance() < 0.35, "legend text is dark ink (lum %.2f)" % lg.get_theme_color(&"font_color").get_luminance())
	var lines := lg.text.split("\n")
	var w_max := 0
	for ln in lines:
		w_max = maxi(w_max, PixelFont.text_width(ln) * k)
	t.check(w_max <= int(MapView.WP_PANEL_W * k), "legend lines fit the left column (%d px > %d)" % [w_max, int(MapView.WP_PANEL_W * k)])
	mv.queue_free()
	sv.queue_free()
	GameTheme.ui_scale = keep

# --- V-14: waypoint names on the map ---------------------------------------------------------------------

func scene_test_uifix_map_waypoint_label_size(t) -> void:
	var keep: int = GameTheme.ui_scale
	var sv := _viewport(t)
	var s = _sim()
	var h: Vector2i = s.hero_tile()
	s.explore.waypoints.append({"id": 901, "name": "QA camp", "color": 0, "x": h.x, "y": h.y, "hidden": false, "auto": ""})
	var mv = _map(t, sv, s)
	var floor_px := PixelFont.size_for(GameTheme.scale_for(Vector2(VP)))
	t.check(mv.has_method("wp_label_scale"), "map_view.wp_label_scale() exists")
	if mv.has_method("wp_label_scale"):
		var o := Recorder.new()
		mv.callv(&"draw_waypoints", [o, mv, s, true, mv._wp_px(), Rect2(), mv.wp_label_scale()])   # (callv: parses on old code)
		var i: int = o.texts.find("QA camp")
		t.check(i >= 0 and int(o.sizes[i]) >= floor_px, "map waypoint name at %s px (floor %d)" % [o.sizes, floor_px])
	mv.queue_free()
	sv.queue_free()
	GameTheme.ui_scale = keep

# --- V-15: the map's zoom readout ------------------------------------------------------------------------

func scene_test_uifix_map_zoom_readout(t) -> void:
	var sv := _viewport(t)
	var s = _sim()
	var mv = _map(t, sv, s)
	t.check(mv.has_method("zoom_readout"), "map_view.zoom_readout() exists")
	if mv.has_method("zoom_readout"):
		var z0: float = mv.zoom_readout()
		mv.zoom_at(Vector2(VP) * 0.5, -1)
		var z1: float = mv.zoom_readout()
		t.check(is_equal_approx(z1, mv.ppt) and z1 < z0, "zoom out: readout %s -> %s (ppt %s)" % [z0, z1, mv.ppt])
		var txt: String = load("res://game/main.gd").status_text(false, 1, z1)
		t.check(txt.ends_with("Zoom %sx" % ("%d" % int(z1) if is_equal_approx(z1, roundf(z1)) else String.num(z1, 2))),
			"badge text for the map: '%s'" % txt)
	mv.queue_free()
	sv.queue_free()

# --- Keep-clear: the recent strip ------------------------------------------------------------------------

func scene_test_uifix_map_keep_clear_recent_strip(t) -> void:
	var keep: int = GameTheme.ui_scale
	var sv := _viewport(t)
	var m = _new_main(t, sv)
	var ids: Array = []
	for e in Contract.catalog():
		ids.append(String(e.id))
	for id in ids:
		m.set_hand(id)                            # 9 recents: the strip shows 2 rows, taller than the bar
	m.hud_colony.menu_bar.refresh_locks(m.sim)
	m._process(0.016)
	_sort_all(m)
	var strip: Control = m.hud_colony.menu_bar.recent_box
	t.check(strip.is_visible_in_tree(), "recent strip shows with a building in hand")
	var mk = m.wp_markers
	var vs := Vector2(VP)
	var sr: Rect2 = strip.get_global_rect()
	var safe: Rect2 = mk._safe_rect(vs)
	t.check(not safe.intersects(sr), "keep-clear %s overlaps the recent strip %s" % [safe, sr])
	# Without the health bar, hotbar and pack box above it (the strip alone decides the bottom edge; on the old code
	# nothing kept the markers off it then).
	var hidden: Array = [m.hud_survival.hp_bar]
	for n in ["_hotbar_col", "hotbar_box", "pack_box"]:
		var c = m.hud_colony.get(n)
		if c is Control and not (c as Control).is_ancestor_of(strip):
			hidden.append(c)
	for c: Control in hidden:
		c.visible = false
	t.check(strip.is_visible_in_tree(), "recent strip still shows with the others hidden")
	safe = mk._safe_rect(vs)
	t.check(not safe.intersects(sr), "health bar, hotbar, pack box hidden: keep-clear %s overlaps the recent strip %s" % [safe, sr])
	for c: Control in hidden:
		c.visible = true
	m.queue_free()
	sv.queue_free()
	GameTheme.ui_scale = keep

# --- T-2: one Esc after a click on slot 2 ----------------------------------------------------------------

func scene_test_uifix_map_slot2_click_one_esc(t) -> void:
	var keep: int = GameTheme.ui_scale
	var sv := _viewport(t)
	var m = _new_main(t, sv)
	var slot: Control = m.menu_bar.slots[1]
	var at: Vector2 = slot.get_global_rect().get_center()
	m.mouse_override = at
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	sv.push_input(mv, true)
	for down in [true, false]:
		var b := InputEventMouseButton.new()
		b.button_index = MOUSE_BUTTON_LEFT
		b.pressed = down
		b.position = at
		b.global_position = at
		b.button_mask = int(MOUSE_BUTTON_MASK_LEFT) if down else 0
		sv.push_input(b, true)
	t.check(m.command.is_active(), "a click on slot 2 (%s) enters command mode" % at)
	for down in [true, false]:
		sv.push_input(_key_ev(KEY_A, down), true)
	m._process(0.016)
	sv.push_input(_key_ev(KEY_ESCAPE, true), true)
	sv.push_input(_key_ev(KEY_ESCAPE, false), true)
	t.check(not m.command.is_active(), "one Esc leaves command mode entered by a slot-2 click")
	if m.command.is_active():
		m.command.leave(true)
	m.mouse_override = null
	m.queue_free()
	sv.queue_free()
	GameTheme.ui_scale = keep
