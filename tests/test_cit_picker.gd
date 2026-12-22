extends RefCounted
## Lane cit-ui-picker: the two build pickers (E's ui/inventory.gd and Build mode's ui/build_dock.gd) under citizens.
## Off: no note, no chips, no key, no new nodes at all, tooltips as before. On (lane pub-priv's marks, own_marks.gd): a
## note says the player places public works, a Public / Family chip key shows, tiles / rows of the kinds families build
## (UiApi.kind_role "private" or "dual") carry the crest Family chip and stay pickable, public kinds are unmarked,
## every tooltip says who builds the kind, and E's picker still fits unscrolled at 720p / 1080p.

const Sim = preload("res://sim/sim.gd")
const Inventory = preload("res://ui/inventory.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")

const SEED := 4242

static func _sim(on: bool):
	Sim.citizens_new_worlds = on
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	return s

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

## First catalog kind with `role` that research doesn't lock in `s` ("" = none).
static func _kind(s, ids, role: String) -> String:
	for id in ids:
		if UiApi.kind_role(String(id)) == role and Contract.locked_text(s, String(id)) == "":
			return String(id)
	return ""

## Every glyph of the new text exists in the pixel font (no tofu).
func test_cit_picker_text_glyphs(t) -> void:
	var texts: Array = [Inventory.CIT_NOTE, Inventory.MORE_NOTE_CIT, "Families", BuildDock.KEY_PUBLIC, BuildDock.KEY_FAMILY,
		OwnMarks.PUBLIC_WORD, OwnMarks.FAMILY_WORD]
	texts.append_array(Inventory.CIT_TIP.values())
	for s: String in texts:
		for ch in s:
			t.check(ch == "\n" or PixelFont.GLYPHS.has(ch) or PixelFont.EXTRA.has(ch), "glyph '%s' missing (%s)" % [ch, s])
	for pub in [true, false]:
		var c: TextureRect = Inventory.own_chip(pub)
		t.check(c.texture != null and Vector2i(c.texture.get_size()) == OwnMarks.CHIP_SIZE, "chip %s texture %s" % [pub, c.texture])
		c.free()
		var k: HBoxContainer = Inventory.own_key(pub)
		var w := (k.get_node("Word") as Label)
		t.check(w.text == (OwnMarks.PUBLIC_WORD if pub else OwnMarks.FAMILY_WORD), "key word %s" % w.text)
		t.check(w.get_theme_color("font_color") == (OwnMarks.PUBLIC_TEXT if pub else OwnMarks.FAMILY_TEXT), "key colour %s" % pub)
		k.free()

func scene_test_cit_picker_off_unchanged(t) -> void:
	Sim.citizens_new_worlds = false
	var s = _sim(false)
	t.check(not UiApi.on(s), "flag off: no citizens")
	var inv = Inventory.new()
	t.root.add_child(inv)
	inv.open(s)
	t.check(not inv.cit_on() and not inv._cit_note.visible, "off: E's picker shows no citizens note")
	t.check(inv._cit_key == null and inv._cit_tags.is_empty(), "off: E's picker made no key or chips")
	t.check(inv.find_child("CitKey", true, false) == null and inv.find_child("FamiliesTag", true, false) == null,
		"off: no citizens nodes in E's picker")
	var shown := 0
	for id in inv._cit_tags:
		shown += 1 if (inv._cit_tags[id] as Control).visible else 0
	t.check(shown == 0, "off: %d Families tags shown" % shown)
	for id in inv.tiles:
		inv._hover(String(id), inv.tiles[id])
		t.check(not inv._tip_cit.visible and inv._tip_cit.text == "", "off: %s tooltip has a citizens line" % id)
	inv.close()
	t.root.remove_child(inv)
	inv.free()
	var dock = BuildDock.new()
	t.root.add_child(dock)
	dock.refresh(s)
	t.check(not dock.cit_on() and not dock._cit_note.visible, "off: the dock shows no citizens note")
	t.check(dock._cit_note.get_child_count() == 0 and dock._cit_tags.is_empty()
		and dock.find_child("FamiliesTag", true, false) == null, "off: the dock made no key or chips")
	shown = 0
	for id in dock._cit_tags:
		shown += 1 if (dock._cit_tags[id] as Control).visible else 0
	t.check(shown == 0, "off: %d dock Families tags shown" % shown)
	for id in dock.rows:
		var tip := String(dock.rows[id].tooltip_text)
		t.check(tip.begins_with(String(dock._tips[id])) and not tip.contains("Families") and not tip.contains("Public work"),
			"off: dock tooltip of %s changed: %s" % [id, tip])
	t.root.remove_child(dock)
	dock.free()
	Sim.citizens_new_worlds = false

func scene_test_cit_picker_on_marks(t) -> void:
	var s = _sim(true)
	t.check(UiApi.on(s), "flag on: citizens in the new world")
	var inv = Inventory.new()
	t.root.add_child(inv)
	inv.open(s)
	t.check(inv.cit_on() and inv._cit_note.visible and inv._cit_note.text == Inventory.CIT_NOTE, "on: E's picker shows the note")
	t.check(inv.more_note.visible and inv.more_note.text.contains("docks") and inv.more_note.text.contains("outposts")
		and inv.more_note.text.contains("Build mode") and not inv._hint.visible, "on: and where docks and outposts are: '%s'" % inv.more_note.text)
	t.check(inv._cit_key != null and inv._cit_key.visible and inv._cit_key.get_parent() == inv._head
		and inv._cit_key.get_index() == 1, "on: the Public / Family key sits after the title")
	var n_priv := 0
	for id in inv.tiles:
		var priv := Inventory.families_build(String(id))
		var tag: Control = inv._cit_tags.get(id, null)
		t.check((tag != null and tag.visible) == priv, "on: %s chip %s, families build %s" % [id, tag != null and tag.visible, priv])
		if priv:
			n_priv += 1
			t.check(inv.is_locked(String(id)) == (Contract.locked_text(s, String(id)) != ""), "on: the tag changed %s's lock" % id)
	t.check(n_priv > 0, "on: some private kinds in the catalog")
	var priv_id := _kind(s, inv.tiles.keys(), "private")
	var pub_id := _kind(s, inv.tiles.keys(), "public")
	t.check(priv_id != "" and pub_id != "", "on: an unlocked private (%s) and public (%s) kind" % [priv_id, pub_id])
	var got: Array = []
	inv.picked.connect(func(id: String) -> void: got.append(id))
	inv.pick(priv_id)
	t.check(got == [priv_id], "on: private %s still pickable (%s)" % [priv_id, got])
	t.check((inv._tile_bodies[priv_id] as Control).modulate == Color.WHITE, "on: private tile not dimmed like a lock")
	inv._hover(priv_id, inv.tiles[priv_id])
	t.check(inv._tip_cit.visible and inv._tip_cit.text.begins_with("Families build these for themselves:"), "on: private tooltip: %s" % inv._tip_cit.text)
	inv._hover(pub_id, inv.tiles[pub_id])
	t.check(inv._tip_cit.text.begins_with("Public work:"), "on: public tooltip: %s" % inv._tip_cit.text)
	t.check(not inv._cit_tags.has(pub_id), "on: public %s has no tag" % pub_id)
	if inv.tiles.has("mine"):
		inv._hover("mine", inv.tiles["mine"])
		t.check(inv._tip_cit.text.begins_with("Families build these too"), "on: dual tooltip: %s" % inv._tip_cit.text)
		t.check(inv._cit_tags.has("mine"), "on: dual mine carries the Family chip")
	inv.refresh(_sim(false))                 # another world without citizens: everything back off
	t.check(not inv._cit_note.visible and not (inv._cit_tags[priv_id] as Control).visible and not inv._tip_cit.visible
		and not inv._cit_key.visible, "off again: note, key, chip and tooltip line hidden")
	t.check(inv._hint.visible and inv.more_note.visible and inv.more_note.text == Inventory.MORE_NOTE, "off again: the hint and the docks note as before")
	inv.close()
	t.root.remove_child(inv)
	inv.free()

	var dock = BuildDock.new()
	t.root.add_child(dock)
	dock.refresh(s)
	t.check(dock.cit_on() and dock._cit_note.visible and dock._cit_note.get_child_count() == 1, "on: the dock shows the key")
	var key := dock._cit_note.get_child(0) as Control
	t.check(key.tooltip_text.contains(BuildDock.KEY_PUBLIC) and key.tooltip_text.contains(BuildDock.KEY_FAMILY)
		and key.find_child("PublicKey", false, false) != null and key.find_child("FamilyKey", false, false) != null,
		"on: the key is one line, its sentences on hover (lane fs-fix-ui item 5)")
	t.check(dock._cit_note.get_combined_minimum_size().y <= key.get_combined_minimum_size().y + 1, "on: the key is one row high")
	for id in dock.rows:
		var priv := Inventory.families_build(String(id))
		var tag: Control = dock._cit_tags.get(id, null)
		t.check((tag != null and tag.visible) == priv, "on: dock row %s chip %s, families build %s" % [id, tag != null and tag.visible, priv])
	var dgot: Array = []
	dock.picked.connect(func(id: String) -> void: dgot.append(id))
	dock.pick(priv_id)
	t.check(dgot == [priv_id], "on: dock private %s still pickable (%s)" % [priv_id, dgot])
	t.check(String(dock.rows[priv_id].tooltip_text).contains("Yours would be public"), "on: dock private tooltip")
	t.check(String(dock.rows[pub_id].tooltip_text).contains("Public work: the government's"), "on: dock public tooltip")
	t.check(not dock._cit_tags.has(pub_id), "on: dock public %s has no tag" % pub_id)
	var k := GameTheme.ui_scale
	t.check(dock._cit_note.get_combined_minimum_size().x <= (dock.rows[pub_id] as Control).get_combined_minimum_size().x + 1,
		"on: the dock note (%s) is wider than a row" % dock._cit_note.get_combined_minimum_size().x)
	dock.refresh(_sim(false))
	t.check(not dock._cit_note.visible and not (dock._cit_tags[priv_id] as Control).visible
		and not String(dock.rows[priv_id].tooltip_text).contains("Yours would be"), "off again: the dock is back to plain (k %d)" % k)
	t.root.remove_child(dock)
	dock.free()
	Sim.citizens_new_worlds = false

## With the note on, E's picker still fills the panel exactly (nothing widened), the header keeps its height (the
## note sits beside the title, so the catalog loses nothing) and every category shows without scrolling.
func scene_test_cit_picker_on_fits(t) -> void:
	var s = _sim(true)
	var inv = Inventory.new()
	t.root.add_child(inv)
	var old_scale := GameTheme.ui_scale
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		var k := GameTheme.scale_for(vp)
		GameTheme.ui_scale = k
		inv.root.theme = GameTheme.get_theme(k)
		GameTheme.rescale_tree(inv.root)
		inv.root.visible = true
		var top := inv._cit_note.get_parent().get_parent() as Control
		inv.refresh(_sim(false))
		inv.fit_to(vp)
		var head_off: float = top.get_combined_minimum_size().y
		inv.refresh(s)
		inv.fit_to(vp)
		t.check(inv._cit_note.visible, "%s: note shown" % vp)
		t.check(is_equal_approx(top.get_combined_minimum_size().y, head_off),
			"%s: header %.0f px tall with the note, %.0f without" % [vp, top.get_combined_minimum_size().y, head_off])
		var want: Vector2 = ((vp / float(k) - Inventory.MARGIN * 2.0).min(Inventory.MAX_ART) * k).floor()
		var got: Vector2 = inv.panel.get_combined_minimum_size()
		t.check(got.is_equal_approx(want), "%s: panel %s should be %s (the note widened it?)" % [vp, got, want])
		inv.panel.size = got
		_sort(inv.panel)
		t.check(inv._cit_note.size.x >= inv._cit_note.get_combined_minimum_size().x - 1, "%s: note clipped" % vp)
		t.check(inv.more_note.size.x >= inv.more_note.get_combined_minimum_size().x - 1, "%s: docks note clipped" % vp)
		var sc: ScrollContainer = inv.scroll
		var bar := sc.get_v_scroll_bar()
		var cb: Control = inv.catalog_box
		cb.size = Vector2(sc.size.x - bar.custom_minimum_size.x, cb.get_combined_minimum_size().y)
		_sort(cb)
		var bottom := 0.0
		for block: Control in cb.get_children():
			if block.find_child("Heading_Defence", false, false) == null:   # lane v021-simp-build: the Defence group
				bottom = maxf(bottom, block.position.y + block.get_combined_minimum_size().y)   # (last) may scroll
		t.check(bottom <= sc.size.y + 1, "%s: catalog %.0f px tall, visible %.0f (scrolls with the note on)" % [vp, bottom, sc.size.y])
	GameTheme.ui_scale = old_scale
	t.root.remove_child(inv)
	inv.free()
	Sim.citizens_new_worlds = false
