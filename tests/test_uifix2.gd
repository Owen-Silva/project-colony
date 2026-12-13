extends RefCounted
## Lane colony-uifix2 (QA-2 UI rows): tofu separator + unsupported world-name glyphs, the inventory catalog
## filling the panel at 720p / 768p / 1080p with a themed scrollbar, dark section headings, hotbar slot
## names that fit, and the duplicate world-name rule.

const Inventory = preload("res://ui/inventory.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const WorldStore = preload("res://game/world_store.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Contract = preload("res://ui/contract.gd")
const P = preload("res://game/art/palette.gd")

static func _bad_glyphs(text: String) -> String:
	var bad := ""
	for ch in text:
		if ch != "\n" and not PixelFont.GLYPHS.has(ch):
			bad += ch
	return bad

static func _labels(n: Node, out: Array) -> Array:
	if n is Label:
		out.append(n)
	for c in n.get_children():
		_labels(c, out)
	return out

static func _lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)

static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)

# --- 1. separator + unsupported glyphs ------------------------------------------------------------

func test_separator_is_a_font_glyph(t) -> void:
	t.check(_bad_glyphs(TitleMenu.SEP) == "" and _bad_glyphs(Inventory.SEP) == "", "separators use font glyphs")
	var row := TitleMenu.row_detail({"planet_name": "Leis Brosa", "difficulty": 0})
	t.check(_bad_glyphs(row) == "", "world row detail has tofu: [%s] in %s" % [_bad_glyphs(row), row])
	t.check(row.contains("Leis Brosa") and row.contains(TitleMenu.SEP), "row detail: " + row)
	var inv = Inventory.new()
	inv._hover("shelter", inv.tiles["shelter"])        # fills the tooltip (cost line has the separator)
	var bad := ""
	for l: Label in _labels(inv.root, []):
		bad += _bad_glyphs(l.text)
	t.check(bad == "", "inventory labels hold glyphs the pixel font lacks: [%s]" % bad)
	inv.free()

func test_world_names_degrade_to_font_glyphs(t) -> void:
	t.check(WorldStore.clean_text("Ünïcode ☃ Colony") == "Unicode Colony",
		"clean_text: %s" % WorldStore.clean_text("Ünïcode ☃ Colony"))
	t.check(WorldStore.clean_text("Straße  Étoile\t✨") == "Strasse Etoile", WorldStore.clean_text("Straße  Étoile\t✨"))
	var m := {"id": "snow", "name": "☃☃", "planet_name": "Véyra ★", "difficulty": 1}
	t.check(TitleMenu.row_name(m) == "snow", "all-unsupported name falls back to the id: " + TitleMenu.row_name(m))
	t.check(_bad_glyphs(TitleMenu.row_detail(m)) == "" and TitleMenu.row_detail(m).contains("Veyra"), TitleMenu.row_detail(m))
	var st = WorldStore.new(t.tmp_dir + "uifix2_glyphs/")
	var made: Dictionary = st.create_world("Ünïcode ☃ Colony", 5, 1, "Keÿla")
	t.check(String(made.get("name", "")) == "Unicode Colony" and String(made.get("planet_name", "")) == "Keyla",
		"stored names are cleaned: %s / %s" % [made.get("name"), made.get("planet_name")])
	t.check(not st.rename_world(String(made.id), "☃ ☃"), "a rename to only unsupported glyphs is refused like a blank one")

# --- 5. duplicate names ---------------------------------------------------------------------------

func test_duplicate_world_names_get_a_suffix(t) -> void:
	var st = WorldStore.new(t.tmp_dir + "uifix2_dupes/")
	var a: Dictionary = st.create_world("Alpha", 1, 1, "A")
	var a2: Dictionary = st.create_world("Alpha", 2, 1, "B")
	var b: Dictionary = st.create_world("Beta", 3, 1, "C")
	t.check(String(a.name) == "Alpha" and String(a2.name) == "Alpha (2)", "create: %s, %s" % [a.name, a2.name])
	t.check(st.rename_world(String(b.id), "alpha"), "rename ok")
	t.check(String(st.world_meta(String(b.id)).name) == "alpha (3)", "rename to a taken name (any case): %s" % st.world_meta(String(b.id)).name)
	t.check(st.rename_world(String(a.id), "Alpha") and String(st.world_meta(String(a.id)).name) == "Alpha",
		"renaming a world to its own name keeps it: %s" % st.world_meta(String(a.id)).name)
	t.check(st.rename_world(String(a2.id), "Alpha (2)") and String(st.world_meta(String(a2.id)).name) == "Alpha (2)",
		"own suffixed name kept: %s" % st.world_meta(String(a2.id)).name)
	t.check(st.rename_world(String(a.id), "Alpha (2)") and String(st.world_meta(String(a.id)).name) == "Alpha (4)",
		"suffixed name that is taken counts on: %s" % st.world_meta(String(a.id)).name)
	t.check(not st.rename_world(String(a.id), "   "), "blank rename still refused")
	var names := {}
	for m in st.list_worlds():
		names[String(m.name).to_lower()] = true
	t.check(names.size() == st.list_worlds().size(), "no two rows share a name: %s" % [names.keys()])

# --- 3. headings ----------------------------------------------------------------------------------

func test_headings_use_dark_palette_colour(t) -> void:
	t.check(Inventory.HEADING == P.BRASS[0], "HEADING is palette BRASS[0]")
	var c := _contrast(Inventory.HEADING, P.PARCHMENT[2])
	t.check(c >= 7.0, "heading contrast on parchment %.2f < 7" % c)
	var inv = Inventory.new()
	var heads: Array = []
	for l: Label in _labels(inv.root, []):
		if String(l.name).begins_with("Heading_") or l.text == "Colony stock" or l == inv._pack_head:
			heads.append(l)
	t.check(heads.size() >= 6 + 2, "found %d headings" % heads.size())
	for l: Label in heads:
		t.check(l.get_theme_color("font_color") == Inventory.HEADING, "heading '%s' colour %s" % [l.text, l.get_theme_color("font_color")])
	inv.free()
	var scr = StorageScreen.new()
	for l: Label in [scr.pack_head, scr.store_head, scr.note]:
		t.check(l.get_theme_color("font_color") == Inventory.HEADING, "storage '%s' colour %s" % [l.text, l.get_theme_color("font_color")])
	scr.free()

# --- 4. slot names --------------------------------------------------------------------------------

func test_hotbar_slot_names_fit(t) -> void:
	var inv = Inventory.new()
	var ids: Array = []
	for e in Contract.catalog():
		ids.append(String(e.id))
		var s := Inventory.short_label(String(e.name))
		t.check(Inventory.label_width(s) < Inventory.SLOT_NAME_W and s.length() >= 3, "slot label '%s' for %s" % [s, e.name])
	inv.recent = ids.slice(0, 9)          # the recent row (bottom of the Build picker)
	for i in 9:
		var full := String(Contract.entry(ids[i]).get("name", ""))
		var shown: String = inv._slot_names[i].text
		t.check(Inventory.label_width(shown) < Inventory.SLOT_NAME_W, "slot %d shows '%s'" % [i, shown])
		t.check(shown == full or String(inv.slots[i].tooltip_text) == full, "slot %d short '%s' has no full-name tooltip" % [i, shown])
	inv.free()

# --- 2. catalog fills the panel -------------------------------------------------------------------

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

func scene_test_catalog_fills_panel_and_fits(t) -> void:
	var inv = Inventory.new()
	t.root.add_child(inv)
	inv.root.visible = true            # containers only lay out visible children
	var old_scale := GameTheme.ui_scale
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080)]:
		var k := GameTheme.scale_for(vp)
		GameTheme.ui_scale = k
		inv.root.theme = GameTheme.get_theme(k)
		GameTheme.rescale_tree(inv.root)
		inv.fit_to(vp)
		var want: Vector2 = ((vp / float(k) - Inventory.MARGIN * 2.0).min(Inventory.MAX_ART) * k).floor()
		var got: Vector2 = inv.panel.get_combined_minimum_size()
		t.check(got.x <= vp.x and got.y <= vp.y, "%s: panel %s bigger than the screen" % [vp, got])
		t.check(got.is_equal_approx(want), "%s: panel %s should fill to %s (content forced it bigger?)" % [vp, got, want])
		inv.panel.size = got
		_sort(inv.panel)
		var sc: ScrollContainer = inv.scroll
		var mid := sc.get_parent() as Control
		t.check(sc.size.x >= mid.size.x - (mid.get_child(1) as Control).size.x - 7 * k - 1, "%s: catalog %s doesn't fill the row %s" % [vp, sc.size, mid.size])
		t.check(sc.size.y >= mid.size.y - 1 and sc.size.y > 150 * k, "%s: catalog height %s of %s" % [vp, sc.size.y, mid.size.y])
		var bar := sc.get_v_scroll_bar()
		t.check(sc.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_AUTO and bar.custom_minimum_size.x == Inventory.SCROLLBAR_W * k,
			"%s: scrollbar mode %d width %s" % [vp, sc.vertical_scroll_mode, bar.custom_minimum_size.x])
		# every category, Industry included, sits inside the visible catalog at these sizes (no scrolling needed today)
		var cb: Control = inv.catalog_box
		cb.size = Vector2(sc.size.x - bar.custom_minimum_size.x, cb.get_combined_minimum_size().y)
		_sort(cb)
		var bottom := 0.0
		for block: Control in cb.get_children():
			if block.find_child("Heading_Defence", false, false) == null:   # lane v021-simp-build: the Defence group
				bottom = maxf(bottom, block.position.y + block.get_combined_minimum_size().y)   # (last) may scroll
			t.check(block.position.x + block.get_combined_minimum_size().x <= cb.size.x + 1,
				"%s: a category block overflows the catalog width" % vp)
		var ind: Control = inv.catalog_box.find_child("Heading_Industry", true, false)
		t.check(ind != null, "Industry heading exists")
		t.check(bottom <= sc.size.y + 1, "%s: catalog content %.0f px tall, visible %.0f (Industry below the fold)" % [vp, bottom, sc.size.y])
	GameTheme.ui_scale = old_scale
	t.root.remove_child(inv)
	inv.free()
