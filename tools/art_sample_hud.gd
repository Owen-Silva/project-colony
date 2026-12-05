extends Control
## HUD skin sample (art lane): every themed piece laid out like the real game would, so the art
## lead can judge the skin over the world view. Not game code; the controls engineer builds the
## real HUD with the same variations (see ui/theme/game_theme.gd).
##   var hud = preload("res://tools/art_sample_hud.gd").new(); add_child(hud); hud.set_mode("hud")
## Modes: "hud" (in-game: resources, clock, hotbar, health, building panel, tooltip, console;
## the middle of the screen stays clear) and "home" (logo, menu buttons, world list).
## Layout is in art px on a 640x360 canvas: ui_scale = GameTheme.scale_for(viewport) (2 at 720p,
## 3 at 1080p), so 1280x720 and 1920x1080 show the same layout, just crisper/bigger.

const GameTheme = preload("res://ui/theme/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")
const Art = preload("res://game/art/art.gd")
const Defs = preload("res://sim/defs.gd")
const P = preload("res://game/art/palette.gd")

var mode := "hud"
var k := 2
var _art = null

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(_on_resized)
	_rebuild()

func set_mode(m: String) -> void:
	mode = m
	if is_inside_tree():
		_rebuild()

func _on_resized() -> void:
	if GameTheme.scale_for(size) != k:
		_rebuild()

func _rebuild() -> void:
	for c in get_children():
		c.queue_free()
	var vs := get_viewport_rect().size if size.y < 1.0 else size
	k = GameTheme.scale_for(vs)
	theme = GameTheme.get_theme(k)
	if mode == "home":
		_build_home()
	else:
		_build_hud()

# --- Helpers ---------------------------------------------------------------------------------

## Pin `c` to an anchor point (0..1 each axis) at an offset in art px; it grows away from the
## screen edge it is pinned to (centred when the anchor is 0.5).
func _pin(c: Control, ax: float, ay: float, ox: float, oy: float) -> Control:
	c.anchor_left = ax; c.anchor_right = ax
	c.anchor_top = ay; c.anchor_bottom = ay
	c.offset_left = ox * k; c.offset_right = ox * k
	c.offset_top = oy * k; c.offset_bottom = oy * k
	c.grow_horizontal = _grow(ax)
	c.grow_vertical = _grow(ay)
	return c

func _grow(a: float) -> int:
	if a <= 0.0:
		return Control.GROW_DIRECTION_END
	if a >= 1.0:
		return Control.GROW_DIRECTION_BEGIN
	return Control.GROW_DIRECTION_BOTH

func _panel(variation: StringName) -> PanelContainer:
	var p := PanelContainer.new()
	p.theme_type_variation = variation
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p

func _label(text: String, variation: StringName = &"", color := Color(0, 0, 0, 0)) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variation
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if color.a > 0.0:
		l.add_theme_color_override(&"font_color", color)
	return l

func _hbox(sep: int) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override(&"separation", sep * k)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return h

func _vbox(sep: int) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override(&"separation", sep * k)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return v

func _art_set():
	if _art == null:
		_art = Art.get_set()
	return _art

## A 16x16 art icon (or an empty box if that sprite has not been drawn yet).
func _icon(name: String, px: int = 16) -> TextureRect:
	var r := TextureRect.new()
	r.custom_minimum_size = Vector2(px, px) * k
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var s = _art_set()
	if s != null and s.has(name):
		r.texture = s.tex(name)
	return r

func _image_rect(im: Image) -> TextureRect:
	var r := TextureRect.new()
	r.texture = ImageTexture.create_from_image(im)
	r.custom_minimum_size = Vector2(im.get_size()) * k
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r

func _button(text: String, min_w: int = 0) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	b.custom_minimum_size = Vector2(min_w * k, 0)
	b.focus_mode = Control.FOCUS_NONE
	return b

# --- HUD mode --------------------------------------------------------------------------------

func _build_hud() -> void:
	# Resource strip (top-left).
	var res := _panel(&"ResourceBar")
	var row := _hbox(9)
	var counts := [40, 10, 30, 6]
	for i in Defs.RES_NAMES.size():
		var chip := _hbox(2)
		chip.add_child(_icon("icon/" + Defs.RES_NAMES[i]))
		var l := _label(str(counts[i]))
		l.custom_minimum_size.x = PixelFont.text_width("000") * k
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		chip.add_child(l)
		row.add_child(chip)
	res.add_child(row)
	add_child(_pin(res, 0, 0, 6, 6))

	# Tooltip sample (as if hovering the logs chip).
	var tip := _panel(&"GameTooltip")
	var tv := _vbox(1)
	tv.add_child(_label("Logs  40 / 150"))
	tv.add_child(_label("Chopped from trees.", &"", P.UI_TEXT.lerp(P.PARCHMENT[0], 0.45)))
	tip.add_child(tv)
	add_child(_pin(tip, 0, 0, 14, 38))

	# Day / clock chip (top-right).
	var day := _panel(&"ResourceBar")
	var dr := _hbox(4)
	dr.add_child(_image_rect(UiArt.sky_icon(false)))
	var dl := _label("Day 3   08:30")
	dl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	dr.add_child(dl)
	day.add_child(dr)
	add_child(_pin(day, 1, 0, -6, 6))

	# Health + hotbar (bottom-centre).
	var col := _vbox(3)
	var hrow := _hbox(0)
	var hp := ProgressBar.new()
	hp.theme_type_variation = &"HealthBar"
	hp.show_percentage = false
	hp.value = 70
	hp.custom_minimum_size = Vector2(108 * k, 0)
	hp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hrow.add_child(hp)
	col.add_child(hrow)
	var bar := _panel(&"SlotBar")
	var slots := _hbox(2)
	for i in 9:
		var sl := _panel(&"SlotSelected" if i == 2 else &"Slot")
		var cell := Control.new()
		cell.custom_minimum_size = Vector2(16, 16) * k
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if i < 6:
			var ic := _icon("icon/" + Defs.BUILD_ORDER[i])
			ic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			cell.add_child(ic)
		var key := _label(str(i + 1), &"HudLabel", P.BRASS[4] if i == 2 else P.UI_TEXT_LIGHT)
		key.position = Vector2(-4, -5) * k
		cell.add_child(key)
		sl.add_child(cell)
		slots.add_child(sl)
	bar.add_child(slots)
	col.add_child(bar)
	add_child(_pin(col, 0.5, 1, 0, -6))

	# Building panel (right-middle).
	var gp := _panel(&"GamePanel")
	gp.custom_minimum_size.x = 150 * k
	var pv := _vbox(4)
	var head := _hbox(4)
	head.add_child(_icon("icon/sawmill"))
	var title := _label("Sawmill", &"PanelTitle")
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(title)
	pv.add_child(head)
	pv.add_child(HSeparator.new())
	var desc := _label("Turns logs into planks. 1 log makes 2 planks.")
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.custom_minimum_size.x = 128 * k
	pv.add_child(desc)
	var wrow := _hbox(3)
	var wl := _label("Workers 2 / 2")
	wl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	wrow.add_child(wl)
	wrow.add_child(_button("-", 14))
	wrow.add_child(_button("+", 14))
	pv.add_child(wrow)
	var stock := _hbox(3)
	stock.add_child(_icon("icon/logs"))
	var sl1 := _label("5")
	sl1.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	stock.add_child(sl1)
	stock.add_child(_label(" >", &"", P.PARCHMENT[0]))
	stock.add_child(_icon("icon/planks"))
	var sl2 := _label("8 / 12")
	sl2.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	stock.add_child(sl2)
	pv.add_child(stock)
	var close := _button("Close")
	close.size_flags_horizontal = Control.SIZE_SHRINK_END
	pv.add_child(close)
	gp.add_child(pv)
	add_child(_pin(gp, 1, 0.5, -6, -10))

	# Console (bottom-left).
	var con := _panel(&"ConsoleBox")
	con.custom_minimum_size.x = 168 * k
	var cv := _vbox(2)
	cv.add_child(_label("A settler joined the colony.", &"HudLabel"))
	cv.add_child(_label("Sawmill finished building!", &"HudLabel", P.BRASS[4]))
	var le := LineEdit.new()
	le.text = "/give planks 10"
	le.focus_mode = Control.FOCUS_NONE
	cv.add_child(le)
	con.add_child(cv)
	add_child(_pin(con, 0, 1, 6, -6))

# --- Home mode -------------------------------------------------------------------------------

func _build_home() -> void:
	var logo := TextureRect.new()
	logo.texture = UiArt.logo_texture("Project\nColony", k)
	logo.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_pin(logo, 0.5, 0, 0, 14))

	var splash := _label("Settle a brand new world!", &"HudLabel", P.BRASS[4])
	add_child(_pin(splash, 0.5, 0, 0, 104))

	var body := _hbox(14)
	var menu := _vbox(5)
	for t in ["Singleplayer", "Options", "Quit"]:
		var b := _button(t, 140)
		b.add_theme_font_size_override(&"font_size", PixelFont.size_for(k, 2))
		menu.add_child(b)
	body.add_child(menu)

	var wp := _panel(&"GamePanel")
	wp.custom_minimum_size.x = 236 * k
	var wv := _vbox(3)
	wv.add_child(_label("Your worlds", &"PanelTitle"))
	var group := ButtonGroup.new()
	var worlds := [
		["Maple Hollow", "Verdance", 1, "Today 14:02", "6 h 40 m"],
		["Second Landing", "Cindra", 2, "Yesterday", "2 h 05 m"],
		["Sheep Island", "Aquor", 0, "Nov 28", "48 m"],
	]
	var diff_col := [P.STAMINA[1], P.WATER[1], P.HEALTH[1]]
	for i in worlds.size():
		var w: Array = worlds[i]
		var row := Button.new()
		row.theme_type_variation = &"WorldListItem"
		row.toggle_mode = true
		row.button_group = group
		row.button_pressed = i == 0
		row.focus_mode = Control.FOCUS_NONE
		row.custom_minimum_size = Vector2(0, 30 * k)
		var rh := _hbox(6)
		rh.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		rh.offset_left = 10 * k; rh.offset_right = -7 * k
		rh.offset_top = 4 * k; rh.offset_bottom = -4 * k
		var lv := _vbox(2)
		lv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lv.add_child(_label(w[0]))
		var sub := _hbox(4)
		sub.add_child(_label("Planet " + w[1], &"", P.UI_TEXT.lerp(P.PARCHMENT[0], 0.45)))
		sub.add_child(_label(Defs.DIFFICULTY_NAMES[w[2]], &"", diff_col[w[2]]))
		lv.add_child(sub)
		rh.add_child(lv)
		var rv := _vbox(2)
		var a := _label(w[3]); a.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var b2 := _label(w[4], &"", P.UI_TEXT.lerp(P.PARCHMENT[0], 0.45)); b2.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		rv.add_child(a)
		rv.add_child(b2)
		rh.add_child(rv)
		row.add_child(rh)
		wv.add_child(row)
	var acts := _hbox(4)
	acts.alignment = BoxContainer.ALIGNMENT_END
	acts.add_child(_button("New world"))
	acts.add_child(_button("Play", 48))
	wv.add_child(acts)
	wp.add_child(wv)
	body.add_child(wp)
	add_child(_pin(body, 0.5, 0, 0, 124))

	add_child(_pin(_label("Project Colony  v0.4 dev", &"HudLabel"), 0, 1, 6, -5))
