extends RefCounted
## Lane small-10: small screen repairs. Point 1: every page of the title fits a narrow window. Points 2, 3: Research.
## Only user://test_tmp/<pid>/small10/ is touched.

const Defs = preload("res://sim/defs.gd")
const WorldStore = preload("res://game/world_store.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const Ambient = preload("res://game/art/ambient.gd")
const Art = preload("res://game/art/art.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Fit = preload("res://tests/test_tech_screen_fit.gd")
const TechScreen = preload("res://ui/tech_screen.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const SIZES := [Vector2i(320, 568), Vector2i(393, 852), Vector2i(844, 390), Vector2i(1280, 720), Vector2i(1920, 1080)]
const PAGES := ["worlds", "create", "more", "sandbox", "multiplayer", "claim", "rename", "delete", "options", "sound", "credits"]

var TMP := "user://test_tmp/%d/small10/" % OS.get_process_id()

## [menu, its viewport]
func _menu(t, vp: Vector2i) -> Array:
	if DirAccess.dir_exists_absolute(TMP):
		WorldStore._remove_tree(TMP)
	DirAccess.make_dir_recursive_absolute(TMP)
	var sv := SubViewport.new()
	sv.size = vp
	sv.gui_disable_input = false
	t.root.add_child(sv)
	var m = TitleMenu.new()
	m.store = WorldStore.new(TMP + "worlds/")
	for n in ["Held", "A world with quite a long name", "Third", "Fourth"]:
		m.store.create_world(n, 7, Defs.Difficulty.CHILL, "")
	var p = UiPrefs.new()
	p.path = TMP + "prefs.cfg"
	m.prefs = p
	sv.add_child(m)
	m.open()
	return [m, sv]

## One of PAGES, laid out.
func _show(m, page: String) -> void:
	m.show_page("home")
	match page:
		"more", "sandbox":
			m.show_page("create")
			m.set_world_type("sandbox" if page == "sandbox" else "survival")
			m.set_more_options(true)
		"claim":
			m.show_page("multiplayer")
			m.toggle_claim()
		"sound", "credits":
			m.show_page("options")
			if page == "sound":
				m._options.show_sound_page(true)
			else:
				m._options.show_credits(true)
		_:
			m.show_page(page)
	_settle(m)

func _settle(m) -> void:
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	for i in 4:                    # (what the engine does at idle time: a wrapped line knows its height only after its width)
		for l in m.find_children("*", "Label", true, false):
			l.update_minimum_size()
		for f in ["_fit_ask", "_fit_more_options", "_fit_multiplayer", "_fit_pages"]:
			if m.has_method(f):
				m.call(f)
		_lists(m)
		Rig._sort(m)

## A list learns how tall its words are when it is asked its own size: a container asks its children, but nobody asks
## the outermost list here (the engine does at idle time).
static func _lists(m) -> void:
	for sc: ScrollContainer in m.find_children("*", "ScrollContainer", true, false):
		sc.get_combined_minimum_size()

static func _panel(m) -> Control:
	return m._pages[m.current_page()].get_child(0)

## Bring `c` into view in every list it stands in, inner lists first.
static func _reach(m, c: Control) -> void:
	var n: Node = c.get_parent()
	while n != null and n != m:
		if n is ScrollContainer:
			n.ensure_control_visible(c)
			Rig._sort(n)
		n = n.get_parent()

static func _under(sv: SubViewport, at: Vector2) -> Control:
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	sv.push_input(mv, true)
	return sv.gui_get_hovered_control()

func scene_test_small10_title_pages_fit(t) -> void:
	for vp: Vector2i in SIZES:
		var r := _menu(t, vp)
		var m = r[0]
		var win := Rect2(Vector2.ZERO, vp)
		for page: String in PAGES:
			_show(m, page)
			var panel := _panel(m)
			var pr := panel.get_global_rect()
			print("SMALL10 %s %s %s" % [vp, page, pr])
			t.check(panel.is_visible_in_tree() and pr.position.x >= 0.0 and pr.end.x <= vp.x, "%s %s: the page %s is cut at a side" % [vp, page, pr])
			for l: Label in panel.find_children("*", "Label", true, false):
				if l.is_visible_in_tree() and l.text != "":
					var lr := l.get_global_rect()
					t.check(lr.position.x >= pr.position.x and lr.end.x <= pr.end.x + 0.5, "%s %s: '%s' at %s runs out of the page" % [vp, page, l.text.left(40), lr])
			var seen := 0
			for b: BaseButton in panel.find_children("*", "BaseButton", true, false):
				if not b.is_visible_in_tree():
					continue
				seen += 1
				_reach(m, b)
				var br := b.get_global_rect()
				t.check(br.size.y >= 20.0 and br.size.x >= 20.0, "%s %s: %s is only %s" % [vp, page, b.name, br.size])
				t.check(win.grow(0.5).encloses(br), "%s %s: %s at %s cannot be brought into the window" % [vp, page, b.name, br])
				var hit := _under(r[1], br.get_center())
				t.check(hit == b, "%s %s: the mouse on %s at %s finds %s" % [vp, page, b.name, br, hit.name if hit != null else "nothing"])
			t.check(seen >= 2, "%s %s: %d buttons looked at" % [vp, page, seen])
		r[1].free()

## The three buttons that could not be pressed, by the mouse.
func scene_test_small10_title_pages_press(t) -> void:
	for vp: Vector2i in SIZES:
		var r := _menu(t, vp)
		var m = r[0]
		_show(m, "worlds")
		_click(r, m._create_btn)
		t.check(m.current_page() == "create", "%s: Create New World opens its page: %s" % [vp, m.current_page()])
		_settle(m)
		_click(r, _panel(m).find_child("Cancel", true, false))
		t.check(m.current_page() == "worlds", "%s: Cancel goes back: %s" % [vp, m.current_page()])
		_show(m, "create")
		var had: int = m.store.list_worlds().size()
		_click(r, _panel(m).find_child("Create", true, false))
		t.check(m.store.list_worlds().size() == had + 1, "%s: Create makes a world: %d, had %d" % [vp, m.store.list_worlds().size(), had])
		r[1].free()

func _click(r: Array, c: Control) -> void:
	_reach(r[0], c)
	Rig.click_at(r[1], c.get_global_rect().get_center())

## A window with room keeps the pages as they were built, also after it was narrow.
func scene_test_small10_wide_as_built(t) -> void:
	var r := _menu(t, Vector2i(1280, 720))
	var m = r[0]
	var first := {}
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(320, 568), Vector2i(1280, 720)]:
		r[1].size = vp
		for page: String in ["worlds", "create", "more", "multiplayer"]:
			_show(m, page)
			if vp.x < 1280:
				continue
			var now := []
			for c: Control in _panel(m).find_children("*", "Control", true, false):
				if c.is_visible_in_tree():
					now.append("%s %s" % [c.get_class(), c.get_global_rect()])
			if not first.has(page):
				first[page] = now
				var pr := _panel(m).get_global_rect()
				var w: float = {"worlds": 760.0, "create": 620.0, "more": 620.0, "multiplayer": 940.0}[page]
				t.check(pr.size.x == w and absf(pr.get_center().x - 640.0) <= 1.0 and absf(pr.get_center().y - 360.0) <= 1.0, "%s: %s wide and in the middle: %s" % [page, w, pr])
			else:
				var other := []
				for i in now.size():
					if i >= first[page].size() or now[i] != first[page][i]:
						other.append("%s, was %s" % [now[i], first[page][i] if i < first[page].size() else "-"])
				t.check(other.is_empty() and now.size() == first[page].size(), "%s: wide again, but not as before: %s" % [page, other.slice(0, 3)])
	r[1].free()

## The rows of Select World and of Multiplayer's Host list say all of their words, a tag beside a long name too, and the
## list opens on its picked row. (From 720 px high a long name still ends in a dot, as it was built.)
func scene_test_small10_world_rows_say_it_all(t) -> void:
	for vp: Vector2i in SIZES.slice(0, 3):
		var r := _menu(t, vp)
		var m = r[0]
		var box: Dictionary = m.store.create_world("Another world with a long name", 7, Defs.Difficulty.CHILL, "")
		box["world_type"] = "sandbox"          # (its tag stands beside the name)
		m.store.save_meta(box)
		for page: String in ["worlds", "multiplayer"]:
			_show(m, page)
			var rows: Dictionary = m._rows if page == "worlds" else m._host_rows
			t.check(rows.size() == 5, "%s %s: %d rows" % [vp, page, rows.size()])
			for b: Button in rows.values():
				var br := b.get_global_rect()
				var over := INF               # (free room over and under the row's words)
				var under := INF
				for l: Label in b.find_children("*", "Label", true, false):
					over = minf(over, l.get_global_rect().position.y - br.position.y)
					under = minf(under, br.end.y - l.get_global_rect().end.y)
					var lr := l.get_global_rect()
					var f := l.get_theme_font("font")
					var need := 0.0
					for part in (l.text.split(" ", false) if l.autowrap_mode != TextServer.AUTOWRAP_OFF else [l.text]):
						need = maxf(need, f.get_string_size(part, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x)
					t.check(need <= lr.size.x + 0.5 and lr.size.y >= l.get_combined_minimum_size().y - 0.5, "%s %s: '%s' is cut: needs %d, has %s" % [vp, page, l.text, need, lr.size])
					t.check(br.grow(0.5).encloses(lr), "%s %s: '%s' at %s runs out of its row %s" % [vp, page, l.text, lr, br])
				t.check(over >= 4.0 and under >= 4.0, "%s %s: words %d px under the top edge and %d over the bottom edge of their row" % [vp, page, over, under])
			if page == "worlds":
				var pick: Control = rows[m._selected]
				var list: Rect2 = m._list_scroll.get_global_rect()
				t.check(pick.get_global_rect().position.y >= list.position.y - 0.5, "%s: the list opens with its picked row %s cut at the top %s" % [vp, pick.get_global_rect(), list])
		r[1].free()

# --- point 5: the decoration and the real weather ---------------------------------------------------------------

func _decor(t, biome: int, live: bool) -> Node2D:
	var sv := SubViewport.new()           # (a window as wide as the game's: a few kinds are thin, "fog" is 7 bits here)
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	var a: Node2D = Ambient.new()
	sv.add_child(a)
	a.set_process(false)
	a.setup(Art.get_set(), 11)
	Ambient.view_biome = biome
	a.set("live_weather", live)
	for i in 3:
		a._process(0.1)
	return a

## Rain, snow, sand and fog of a biome fall all day long. Where the world has real weather they are not drawn (and cost
## nothing); dust, wind, ash, embers, leaves and petals stay, and a world without live weather keeps them all.
func scene_test_small10_decoration_leaves_weather_to_the_sky(t) -> void:
	for b in range(1, Biomes.STORM.size()):
		var kind: String = Biomes.STORM[b]
		var a := _decor(t, b, false)
		t.check(a.weather == kind and a._wp.size() > 0, "no live weather, %s: '%s' with %d bits, as before" % [kind, a.weather, a._wp.size()])
		a.get_parent().free()
		a = _decor(t, b, true)
		if kind in ["rain", "downpour", "snow", "blizzard", "sandstorm", "fog"]:
			t.check(a.weather == "" and a._wp.size() == 0 and (a._wx == null or not a._wx.visible), "live weather, %s: '%s' with %d bits falls on a clear day" % [kind, a.weather, a._wp.size()])
			t.check(a.spawn_flock(), "live weather, %s: birds fly on a clear day" % kind)
			a.night = true                # colony_view: night, or the real storm where the camera looks
			a._process(0.1)
			t.check(a._flocks.is_empty() and not a.spawn_flock(), "live weather, %s: no birds in the real storm" % kind)
		else:
			t.check(a.weather == kind and a._wp.size() > 0, "live weather, %s: '%s' with %d bits stays" % [kind, a.weather, a._wp.size()])
		a.get_parent().free()
	var c := _decor(t, Biomes.STORM.find("downpour"), false)   # "/weather on" in a running world
	c.set("live_weather", true)
	c._process(0.1)
	t.check(c.weather == "" and c._wp.size() == 0 and not c._wx.visible, "switched on while it falls: '%s', %d bits, shown %s" % [c.weather, c._wp.size(), c._wx.visible])
	c.get_parent().free()
	Ambient.view_biome = 0

## The world view tells the decoration, every frame.
func scene_test_small10_view_tells_the_decoration(t) -> void:
	var m = load("res://tests/test_build_mode.gd").new()._new_main(t)
	var cv = m.colony_view
	var was: bool = m.sim.weather_on
	for on: bool in [false, true, false]:
		m.sim.weather_on = on
		cv._amb_t = 9.0
		cv._update_ambient(0.016)
		t.check(cv.ambient.get("live_weather") == on, "live weather %s: the decoration knows %s" % [on, cv.ambient.get("live_weather")])
	m.sim.weather_on = was
	m.queue_free()
	Ambient.view_biome = 0

# --- Research (points 2, 3) ------------------------------------------------------------------------------------------

## The Research page in a window of its own: [screen, viewport]
func _research(t, vp: Vector2i, s) -> Array:
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var ts = TechScreen.new()
	sv.add_child(ts)
	Fit._scale(ts)
	ts.open(s)
	_read_page(ts, s)
	return [ts, sv]

func _read_page(ts, s) -> void:
	for i in 3:
		ts.refresh(s)
		Fit._layout(ts.root)

## The page's own strip says what the card is for, so the card shows no hover text over it.
func scene_test_small10_research_card_words_once(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = Fit._sim(0)
	s.colony.tech.levels_on = true
	var r := _research(t, Vector2i(1280, 720), s)
	var ts = r[0]
	var looked := 0
	for page: int in [3, 4, 6, 8]:
		ts.show_stage(page)
		t.check(ts.page == page, "page %d opens" % page)
		_read_page(ts, s)
		for id: String in ts.cards:
			looked += 1
			ts.hovered = id
			ts.refresh(s)
			var words := String(ts._node(id).desc)
			t.check(words != "" and ts.detail.text.contains(words), "%s: the strip says '%s', not '%s'" % [id, ts.detail.text, words])
			t.check(ts.cards[id].tooltip_text == "", "%s: a hover text says it again: '%s'" % [id, ts.cards[id].tooltip_text])
		ts.hovered = ""
	t.check(looked >= 30, "%d cards looked at" % looked)
	ts.close()
	r[1].free()
	GameTheme.ui_scale = keep

## Research's first line is read whole in a narrow window and stays one line in a wide one.
func scene_test_small10_research_line_is_whole(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		for case: String in ["done", "later", "queue"]:
			var what := "%s %s" % [vp, case]
			var s = Fit._sim(12 if case == "queue" else 0)
			var tech = s.colony.tech
			tech.levels_on = true
			if case == "done":
				for n in tech.nodes():
					if tech.node_stage(String(n.id)) == 3:
						tech.unlock(String(n.id))
				tech.chartered = true
			var r := _research(t, vp, s)
			var ts = r[0]
			ts.show_stage(6 if case == "later" else 3)
			_read_page(ts, s)
			var l: Label = ts.status
			if case == "later":
				t.check(l.text.contains("aren't open yet"), "%s: '%s'" % [what, l.text])
			if case == "done":
				t.check(l.text.begins_with("Every card on this page is done"), "%s: '%s'" % [what, l.text])
			var f := l.get_theme_font(&"font")
			var wide := f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
			var one := l.autowrap_mode == TextServer.AUTOWRAP_OFF
			if vp.x < 640:
				t.check(wide <= l.size.x + 0.5 if one else not l.clip_text and l.get_minimum_size().y <= l.size.y + 0.5,
					"%s: '%s' is cut: %.0f px in %s" % [what, l.text, wide, l.size])
			else:
				t.check(one and l.get_line_count() == 1, "%s: one line, as before" % what)
			var win := Rect2(Vector2.ZERO, Vector2(vp.x, float(vp.y) - GameMenuBar.reserve_px(Vector2(vp))))
			Fit._inside(t, what + " panel", ts.panel.get_global_rect(), win)
			ts.close()
			r[1].free()
			GameTheme.ui_scale = keep
