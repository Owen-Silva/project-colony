extends RefCounted
## Art phase 2, UI lane: resource bar covers every resource, data-driven building panels,
## generic storage-full banner, HUD theme follows the window scale, no TileArt left in ui/.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

func _sim():
	var s = Sim.new()
	s.new_game(4242)
	return s

## A finished building of `kind` (not placed in the world: the panel only reads its fields).
func _done(s, kind: String) -> Dictionary:
	var b: Dictionary = s.colony._new_building(kind, 0, 0)
	b.done = true
	return b

func _text(s, b: Dictionary) -> String:
	return "\n".join(ColonyHud.building_lines(s, b)).to_lower()

func scene_test_art2_resource_bar_has_every_resource(t) -> void:
	var s = _sim()
	var hud = ColonyHud.new()
	t.root.add_child(hud)
	t.check(hud._res_counts.size() == Defs.RES_COUNT, "count labels: %d of %d" % [hud._res_counts.size(), Defs.RES_COUNT])
	t.check(hud._res_icons.size() == Defs.RES_COUNT, "icons: %d of %d" % [hud._res_icons.size(), Defs.RES_COUNT])
	for r in hud._res_icons.size():
		t.check(hud._res_icons[r].texture != null, "no icon for %s" % Defs.RES_NAMES[r])
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 3 + r
	hud.refresh(s, 0)
	for r in mini(hud._res_counts.size(), Defs.RES_COUNT):
		t.check(hud._res_chips[r].visible, "%s not shown while the colony holds some" % Defs.RES_NAMES[r])
		t.check(hud._res_counts[r].text == str(3 + r), "%s shows '%s'" % [Defs.RES_NAMES[r], hud._res_counts[r].text])
	t.check(hud.res_label.text.contains("Storage"), "status row: '%s'" % hud.res_label.text)
	hud.queue_free()

func test_art2_recipe_panels_show_their_own_input(t) -> void:
	var s = _sim()
	var mill := _text(s, _done(s, "mill"))
	t.check(mill.contains("wheat waiting") and mill.contains("-> 1 flour"), "mill panel: " + mill)
	t.check(not mill.contains("log"), "mill panel mentions logs: " + mill)
	for kind in Defs.BUILDINGS:
		var d: Dictionary = Defs.BUILDINGS[kind]
		if d.has("recipe"):
			var txt := _text(s, _done(s, kind))
			var i_name := String(Defs.RES_NAMES[int(d.recipe["in"])])
			var o_name := String(Defs.RES_NAMES[int(d.recipe["out"])])
			t.check(txt.contains(i_name + " waiting") and txt.contains(o_name), "%s panel: %s" % [kind, txt])

func test_art2_other_panels_are_data_driven(t) -> void:
	var s = _sim()
	var ranch := _done(s, "ranch")
	ranch.herd = 5
	ranch.fleece = 2
	var rt := _text(s, ranch)
	t.check(rt.contains("sheep: 5/%d" % int(Defs.BUILDINGS.ranch.pen)) and rt.contains("fleeces ready: 2"), "ranch: " + rt)
	for kind in ["shelter", "house", "stone_house"]:
		var ht := _text(s, _done(s, kind))
		t.check(ht.contains("beds used: 0/%d" % int(Defs.BUILDINGS[kind].beds)), "%s: %s" % [kind, ht])
	for kind in ["storage", "warehouse"]:
		var st := _text(s, _done(s, kind))
		t.check(st.contains("holds %d goods" % int(Defs.BUILDINGS[kind].store)), "%s: %s" % [kind, st])
	var ft := _text(s, _done(s, "farm"))
	t.check(ft.contains("harvests: food"), "farm without a bread chain: " + ft)
	var wt := _text(s, _done(s, "woodcutter"))
	t.check(wt.contains("gathers logs"), "woodcutter: " + wt)

func test_art2_storage_banner_is_generic(t) -> void:
	var s = _sim()
	var txt := SurvivalHud.storage_full_text(s.colony).to_lower()
	t.check(not txt.contains("sawmill"), "banner names the sawmill: " + txt)
	t.check(txt.contains("production"), "banner: " + txt)

func test_art2_no_tileart_in_ui(t) -> void:
	var hits: Array = []
	_scan("res://ui/", hits)
	t.check(hits.is_empty(), "TileArt still used in: %s" % ", ".join(hits))

func _scan(dir: String, hits: Array) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		if f.ends_with(".gd"):
			var src := FileAccess.get_file_as_string(dir + f)
			if src.contains("TileArt") or src.contains("tile_art.gd"):
				hits.append(dir + f)
	for sub in d.get_directories():
		_scan(dir + sub + "/", hits)

func test_art2_no_colonist_name_in_samples(t) -> void:
	var src := FileAccess.get_file_as_string("res://tools/art_sample_hud.gd")
	t.check(not src.contains("Ada "), "the HUD sample names a colonist")

## The HUD theme follows the window: 1080p -> scale 3 (27 px font), back to 720p -> scale 2.
func scene_test_art2_theme_follows_window_scale(t) -> void:
	var before: int = GameTheme.ui_scale
	var sv := SubViewport.new()
	sv.size = Vector2i(1920, 1080)
	t.root.add_child(sv)
	var c := Control.new()
	var l := Label.new()
	c.add_child(l)
	GameTheme.set_font(l, 1)
	var scaler = GameTheme.apply(c)
	sv.add_child(c)
	scaler._check()
	t.check(c.theme == GameTheme.get_theme(3), "1080p theme is not scale 3")
	t.check(l.get_theme_font_size(&"font_size") == PixelFont.size_for(3), "1080p font %d" % l.get_theme_font_size(&"font_size"))
	sv.size = Vector2i(1280, 720)
	scaler._check()
	t.check(c.theme == GameTheme.get_theme(2), "720p theme is not scale 2")
	t.check(l.get_theme_font_size(&"font_size") == PixelFont.size_for(2), "720p font %d" % l.get_theme_font_size(&"font_size"))
	sv.queue_free()
	GameTheme.ui_scale = before
