extends CanvasLayer
## Stage 1B HUD: day clock (sun/moon bar), weather warning, shelter status, hero health,
## the storage-full banner, a controls help box (F1) and the Hard-mode game-over panel.
## Reads the sim to display; buttons emit signals that main.gd turns into actions.

signal load_last_pressed
signal title_pressed

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")

var clock_bar: Control
var clock_label: Label
var weather_label: Label
var hp_bar: Control
var hp_label: Label
var banner: PanelContainer
var banner_label: Label
var help: Label
var game_over_panel: PanelContainer
var planet_label: Label
var root: Control
var _help_t := 0.0

var _sim

const HELP_TEXT := "WASD move   Ctrl / double-tap W sprint   Shift sneak
" 	+ "Left click (hold): gather, attack, take down your building   Right click: place / open
" 	+ "1-9 / wheel: hotbar   E inventory   Q clear slot   M map   Tab colony   T or / console
" 	+ "Esc menu   P pause   - / = speed   F1 hide HUD   F2 screenshot   F3 debug   F5 zoom"
const HELP_SECONDS := 45.0

func _ready() -> void:
	layer = 6
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.apply(root)
	add_child(root)
	var card := PanelContainer.new()
	card.theme_type_variation = &"ResourceBar"
	card.position = Vector2(8, 6)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(card)
	var top := VBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(top)
	planet_label = _label(top, 13)
	planet_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.45))
	clock_bar = Control.new()
	clock_bar.custom_minimum_size = Vector2(170, 14)
	clock_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN   # not stretched to the label width
	clock_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clock_bar.draw.connect(_draw_clock)
	top.add_child(clock_bar)
	clock_label = _label(top, 14)
	weather_label = _label(top, 14)
	weather_label.add_theme_color_override("font_color", Color(1.0, 0.75, 0.35))

	help = _label(root, 13)
	help.text = HELP_TEXT
	help.modulate = Color(1, 1, 1, 0.85)
	help.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT, Control.PRESET_MODE_MINSIZE, 12)
	help.visible = false

	# Health: a themed bar just left of the hotbar's top edge (the hotbar is ~520 px wide, centred).
	var hp := ProgressBar.new()
	hp.theme_type_variation = &"HealthBar"
	hp.show_percentage = false
	hp.max_value = Defs.HERO_HP
	hp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(hp)
	hp.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	hp.offset_left = -262
	hp.offset_right = -12
	hp.offset_bottom = -(8 + 52 + 44)
	hp.offset_top = hp.offset_bottom - 26
	hp_bar = hp
	hp_label = _label(hp, 13)
	hp_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hp_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	banner = PanelContainer.new()
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := GameTheme._box(Color(0.6, 0.12, 0.08, 0.94), GameTheme.INK, 3, 6, 10.0)
	banner.add_theme_stylebox_override("panel", sb)
	banner_label = _label(banner, 15)
	banner.visible = false
	root.add_child(banner)
	banner.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 52)
	banner.grow_horizontal = Control.GROW_DIRECTION_BOTH

	_build_game_over()

func _label(parent: Node, size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _build_game_over() -> void:
	game_over_panel = PanelContainer.new()
	game_over_panel.theme_type_variation = &"GamePanel"
	game_over_panel.visible = false
	root.add_child(game_over_panel)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 24)
	game_over_panel.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	m.add_child(v)
	var t := _label(v, 26)
	t.text = "The colony is lost"
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var s := _label(v, 14)
	s.text = "Every colonist died and you are down (Hard)."
	var b1 := Button.new()
	b1.text = "Load last save"
	b1.focus_mode = Control.FOCUS_NONE
	b1.theme_type_variation = &"GameButton"
	b1.pressed.connect(func(): load_last_pressed.emit())
	v.add_child(b1)
	var b2 := Button.new()
	b2.text = "Back to title"
	b2.focus_mode = Control.FOCUS_NONE
	b2.theme_type_variation = &"GameButton"
	b2.pressed.connect(func(): title_pressed.emit())
	v.add_child(b2)
	game_over_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	game_over_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	game_over_panel.grow_vertical = Control.GROW_DIRECTION_BOTH

## "Day 2  14:30": the day part maps to 06:00-20:00, the night to 20:00-06:00.
static func clock_text(day: int, t: int) -> String:
	var hours: float
	if t < Defs.NIGHT_START:
		hours = 6.0 + 14.0 * t / Defs.NIGHT_START
	else:
		hours = 20.0 + 10.0 * (t - Defs.NIGHT_START) / (Defs.DAY_TICKS - Defs.NIGHT_START)
	var h := int(hours) % 24
	var mins := int((hours - floorf(hours)) * 60.0)
	return "Day %d  %02d:%02d" % [day, h, mins]

## The planet's name in the corner card (set by main when a world starts).
func set_planet(name: String) -> void:
	planet_label.text = name
	planet_label.visible = name != ""

## The controls card: shown when a world starts, hides itself after HELP_SECONDS.
func show_help() -> void:
	help.visible = true
	_help_t = HELP_SECONDS

func _process(delta: float) -> void:
	if help.visible and _help_t > 0.0:
		_help_t -= delta
		if _help_t <= 0.0:
			help.visible = false

func refresh(sim) -> void:
	_sim = sim
	var c = sim.colony
	var night: bool = sim.is_night()
	var part := "Night" if night else ("Dusk" if sim.day_time >= Defs.NIGHT_START - Defs.DUSK_CALL else "Day")
	clock_label.text = "%s   %s   %s" % [clock_text(sim.day, sim.day_time), part, Defs.DIFFICULTY_NAMES[sim.difficulty]]
	var w := ""
	var warn: int = sim.storm_warning()
	if sim.storm_t > 0:
		w = "STORM (%d s): everyone slower%s" % [sim.storm_t / Defs.TICK_RATE, ", hurts outside shelters" if Defs.STORM_DMG[sim.difficulty] > 0 else ""]
	elif warn >= 0:
		w = "Storm coming in %d s: colonists will take shelter" % warn
	if sim.shelter_call() and c.population() > 0:
		var cap: int = c.shelter_capacity()
		w += ("\n" if w != "" else "") + "Sheltered %d/%d (shelter places %d)" % [c.sheltered_count(), c.population(), cap]
		if cap < c.population():
			w += ": build shelters or a campfire"
	if c.downed_count() > 0:
		w += ("\n" if w != "" else "") + "%d colonist(s) downed" % c.downed_count()
	weather_label.text = w
	weather_label.visible = w != ""
	if sim.hero_down > 0:
		hp_label.text = "Knocked out: back at base in %d s" % ceili(sim.hero_down / float(Defs.TICK_RATE))
	else:
		hp_label.text = "Health %d/%d%s" % [sim.hero_hp, Defs.HERO_HP, "   Cold!" if sim.hero_cold > 0 else ""]
	if c.storage_free() <= 0:
		banner.visible = true
		banner_label.text = "STORAGE FULL (%d/%d): gathering and the sawmill have stopped. Build a Storage (E: inventory, right-click to place)." % [c.stock_total(), c.capacity()]
	else:
		banner.visible = false
	game_over_panel.visible = sim.game_over
	(hp_bar as ProgressBar).value = sim.hero_hp
	clock_bar.queue_redraw()

func _draw_clock() -> void:
	if _sim == null:
		return
	var w := clock_bar.size.x
	var h := clock_bar.size.y
	var nf := float(Defs.NIGHT_START) / Defs.DAY_TICKS
	clock_bar.draw_rect(Rect2(0, 3, w, h - 6), Color(0, 0, 0, 0.6))
	clock_bar.draw_rect(Rect2(1, 4, (w - 2) * nf, h - 8), Color(0.55, 0.75, 0.95))
	clock_bar.draw_rect(Rect2(1 + (w - 2) * nf, 4, (w - 2) * (1.0 - nf), h - 8), Color(0.12, 0.14, 0.32))
	var x := 1 + (w - 2) * float(_sim.day_time) / Defs.DAY_TICKS
	if _sim.is_night():
		clock_bar.draw_circle(Vector2(x, h * 0.5), 5.0, Color(0.92, 0.94, 1.0))
		clock_bar.draw_circle(Vector2(x + 2, h * 0.5 - 1), 4.0, Color(0.12, 0.14, 0.32))
	else:
		clock_bar.draw_circle(Vector2(x, h * 0.5), 5.0, Color(1.0, 0.85, 0.25))
	if _sim.storm_t > 0 or _sim.storm_warning() >= 0:
		clock_bar.draw_rect(Rect2(0, 0, w, h), Color(1.0, 0.7, 0.3), false, 1.0)
