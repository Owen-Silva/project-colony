extends PanelContainer
## Options panel (used by the title menu, and by the pause menu with show_design_picker = false).
## Rows: FPS cap, VSync, Show on Discord (lane discord, added in _notification), Music volume (+ the music credits line), Sounds volume, Done alerts (one switch per kind),
## Death waypoint, "Title screen" design picker, Done. Changes apply and save at once.
## The parent sets `settings` (ui/settings.gd) and `prefs` (ui/ui_prefs.gd) before add_child, handles Esc,
## and listens to `closed` / `design_changed`.

signal closed
signal design_changed(id: String)

const GameTheme = preload("res://ui/game_theme.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")
## Every artist credited (Owen 12-07); Solace is CC BY 4.0 and needs it. Full lines: game/audio/music/CREDITS.md.
const MUSIC_CREDITS := "Music: Solace by Scott Buckley (CC BY 4.0) · Meadow Thoughts by écrivain · November Snow by The Cynic Project · Underwater Theme by Cleyton RX (CC0)"

var settings                      # ui/settings.gd instance (may be null in tests)
var prefs                         # ui/ui_prefs.gd instance (may be null)
var show_design_picker := true:
	set(v):
		show_design_picker = v
		if _design_row:
			_design_row.visible = v

var fps_option: OptionButton
var vsync_check: CheckButton
var music_slider: HSlider
var music_value: Label
var music_credits: Label
var _music_dragging := false
# lane qol-alerts: SFX volume, done-alert switches (Settings.ALERT_KINDS), death waypoint
var sfx_slider: HSlider
var sfx_value: Label
var _sfx_dragging := false
var alert_checks := {}            # kind -> CheckBox
var death_wp_check: CheckButton
const ALERT_LABELS := {"research": "Research", "building": "Buildings", "milestone": "Milestones", "trade": "Trade"}
var design_option: OptionButton
var done_button: Button
var _design_row: Control
var _design_ids: Array = []

func _ready() -> void:
	theme_type_variation = &"GamePanel"
	if theme == null:
		GameTheme.apply(self)
	custom_minimum_size = Vector2(500, 0)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 18)
	add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)   # v0.1.5: 10 (was 14) so the Show on Discord row still fits 1280x720
	m.add_child(v)
	var title := Label.new()
	title.text = "Options"
	title.add_theme_font_size_override("font_size", 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(title)

	fps_option = OptionButton.new()
	fps_option.name = "FpsCap"
	for c in _caps():
		fps_option.add_item("Uncapped" if int(c) == 0 else "%d FPS" % int(c))
	fps_option.item_selected.connect(_on_fps)
	v.add_child(_row("FPS cap", fps_option))

	vsync_check = CheckButton.new()
	vsync_check.name = "VSync"
	vsync_check.toggled.connect(_on_vsync)
	v.add_child(_row("VSync", vsync_check))

	var mh := HBoxContainer.new()
	mh.add_theme_constant_override("separation", 12)
	music_slider = HSlider.new()
	music_slider.name = "MusicVolume"
	music_slider.min_value = 0
	music_slider.max_value = 100
	music_slider.step = 1
	music_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	music_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	music_slider.value_changed.connect(_on_music)
	music_slider.drag_started.connect(func(): _music_dragging = true)
	music_slider.drag_ended.connect(_on_music_drag_end)
	mh.add_child(music_slider)
	music_value = Label.new()
	music_value.add_theme_font_size_override("font_size", 17)
	music_value.custom_minimum_size = Vector2(44, 0)
	music_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	mh.add_child(music_value)
	v.add_child(_row("Music", mh))
	music_credits = Label.new()
	music_credits.name = "MusicCredits"
	music_credits.text = MUSIC_CREDITS
	music_credits.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# The panel's inner width: an autowrap label with no width asks for one word a line (the panel grew to 1744 px).
	music_credits.custom_minimum_size = Vector2(464, 0)
	music_credits.add_theme_font_size_override("font_size", 13)
	music_credits.modulate = Color(1, 1, 1, 0.75)
	v.add_child(music_credits)

	var sh := HBoxContainer.new()
	sh.add_theme_constant_override("separation", 12)
	sfx_slider = HSlider.new()
	sfx_slider.name = "SfxVolume"
	sfx_slider.min_value = 0
	sfx_slider.max_value = 100
	sfx_slider.step = 1
	sfx_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sfx_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sfx_slider.value_changed.connect(_on_sfx)
	sfx_slider.drag_started.connect(func(): _sfx_dragging = true)
	sfx_slider.drag_ended.connect(_on_sfx_drag_end)
	sh.add_child(sfx_slider)
	sfx_value = Label.new()
	sfx_value.add_theme_font_size_override("font_size", 17)
	sfx_value.custom_minimum_size = Vector2(44, 0)
	sfx_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sh.add_child(sfx_value)
	v.add_child(_row("Sounds", sh))

	var ah := HBoxContainer.new()
	ah.name = "Alerts"
	ah.add_theme_constant_override("separation", 6)
	for k: String in ALERT_LABELS:
		var cb := CheckBox.new()
		cb.name = "Alert_" + k
		cb.text = ALERT_LABELS[k]
		cb.add_theme_font_size_override("font_size", 15)
		cb.toggled.connect(_on_alert.bind(k))
		alert_checks[k] = cb
		ah.add_child(cb)
	v.add_child(_row("Alerts", ah))

	death_wp_check = CheckButton.new()
	death_wp_check.name = "DeathWaypoint"
	death_wp_check.text = "Last knocked out"
	death_wp_check.toggled.connect(_on_death_wp)
	v.add_child(_row("Death waypoint", death_wp_check))

	design_option = OptionButton.new()
	design_option.name = "TitleScreen"
	design_option.item_selected.connect(_on_design)
	_design_row = _row("Title screen", design_option)
	_design_row.visible = show_design_picker
	v.add_child(_design_row)

	done_button = Button.new()
	done_button.name = "Done"
	done_button.text = "Done"
	done_button.theme_type_variation = &"GameButton"
	done_button.custom_minimum_size = Vector2(0, 46)
	done_button.pressed.connect(func(): closed.emit())
	v.add_child(done_button)
	_refresh()

func _row(label: String, ctl: Control) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	var l := Label.new()
	l.text = label
	l.add_theme_font_size_override("font_size", 18)
	l.custom_minimum_size = Vector2(164, 0)    # v0.1.5: 164 (was 150) fits "Show on Discord", so every control lines up
	h.add_child(l)
	ctl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctl.custom_minimum_size = Vector2(0, 40)
	ctl.add_theme_font_size_override("font_size", 17)
	h.add_child(ctl)
	return h

func _caps() -> Array:
	return settings.FPS_CAPS if settings != null else [0, 60, 120, 144]

## Refresh every row from settings/prefs and focus the first control.
func open() -> void:
	visible = true
	_refresh()
	if fps_option:
		fps_option.grab_focus()

func _refresh() -> void:
	if fps_option == null:
		return
	var caps := _caps()
	fps_option.select(maxi(0, caps.find(int(settings.fps_cap)) if settings != null else 0))
	vsync_check.set_pressed_no_signal(bool(settings.vsync) if settings != null else false)
	_vsync_text()
	fps_option.disabled = settings == null
	vsync_check.disabled = settings == null
	music_slider.set_value_no_signal(int(settings.music_volume) if settings != null else 70)
	music_slider.editable = settings != null
	_music_text()
	sfx_slider.set_value_no_signal(int(settings.sfx_volume) if settings != null else 70)
	sfx_slider.editable = settings != null
	_sfx_text()
	for k: String in alert_checks:
		var cb: CheckBox = alert_checks[k]
		cb.set_pressed_no_signal(settings.alert_on(k) if settings != null else true)
		cb.disabled = settings == null
	death_wp_check.set_pressed_no_signal(bool(settings.death_waypoint) if settings != null else true)
	death_wp_check.disabled = settings == null
	design_option.clear()
	_design_ids = HomeLoader.list_designs()
	var cur := _current_design()
	for i in _design_ids.size():
		design_option.add_item(HomeLoader.display_name(_design_ids[i]))
		if _design_ids[i] == cur:
			design_option.select(i)

func _current_design() -> String:
	var id := ""
	if prefs != null:
		id = String(prefs.home_design)
	if id == "" or not _design_ids.has(id):
		id = HomeLoader.default_design()
	return id

func _on_fps(i: int) -> void:
	if settings == null:
		return
	settings.fps_cap = int(_caps()[i])
	settings.apply()
	settings.save_cfg()

## The switch alone read as an empty row (QA run 1 V-16): it says On / Off beside the knob.
func _vsync_text() -> void:
	vsync_check.text = "On" if vsync_check.button_pressed else "Off"

func _on_vsync(on: bool) -> void:
	_vsync_text()
	if settings == null:
		return
	settings.vsync = on
	settings.apply()
	settings.save_cfg()

func _music_text() -> void:
	music_value.text = "Off" if int(music_slider.value) <= 0 else "%d" % int(music_slider.value)

## Live onto the Music bus; saved at once from keys/clicks, at drag end while dragging (no file write per step).
func _on_music(val: float) -> void:
	_music_text()
	if settings == null:
		return
	settings.music_volume = int(val)
	settings.apply_audio()
	if not _music_dragging:
		settings.save_cfg()

func _on_music_drag_end(_changed: bool) -> void:
	_music_dragging = false
	if settings != null:
		settings.save_cfg()

func _sfx_text() -> void:
	sfx_value.text = "Off" if int(sfx_slider.value) <= 0 else "%d" % int(sfx_slider.value)

## Live onto the SFX bus; saved like the music slider (at drag end while dragging).
func _on_sfx(val: float) -> void:
	_sfx_text()
	if settings == null:
		return
	settings.sfx_volume = int(val)
	settings.apply_audio()
	if not _sfx_dragging:
		settings.save_cfg()

func _on_sfx_drag_end(_changed: bool) -> void:
	_sfx_dragging = false
	if settings != null:
		settings.save_cfg()

func _on_alert(on: bool, kind: String) -> void:
	if settings == null:
		return
	settings.alerts[kind] = on
	settings.save_cfg()

func _on_death_wp(on: bool) -> void:
	if settings == null:
		return
	settings.death_waypoint = on
	settings.save_cfg()

func _on_design(i: int) -> void:
	select_design(_design_ids[i])

## Picks a title-screen design (as if chosen in the list): saves prefs and emits design_changed.
func select_design(id: String) -> void:
	if prefs != null:
		prefs.home_design = id
		prefs.save_cfg()
	var idx := _design_ids.find(id)
	if idx >= 0 and design_option and design_option.selected != idx:
		design_option.select(idx)
	design_changed.emit(id)

# ---- Discord presence (lane discord): the "Show on Discord" row, added under VSync after _ready() built the panel.
var discord_check: CheckButton

func _notification(what: int) -> void:
	if what == NOTIFICATION_READY and vsync_check != null and discord_check == null:
		discord_check = CheckButton.new()
		discord_check.name = "ShowOnDiscord"
		discord_check.toggled.connect(_on_discord)
		var vrow := vsync_check.get_parent()
		vrow.get_parent().add_child(_row("Show on Discord", discord_check))
		vrow.get_parent().move_child(discord_check.get_parent(), vrow.get_index() + 1)
		_discord_sync()
	elif what == NOTIFICATION_VISIBILITY_CHANGED and is_visible_in_tree() and discord_check != null:
		_discord_sync()

func _discord_sync() -> void:
	var has: bool = settings != null and settings.has_method("discord_on")
	discord_check.set_pressed_no_signal(settings.discord_on() if has else true)
	discord_check.disabled = not has
	discord_check.text = "On" if discord_check.button_pressed else "Off"

func _on_discord(on: bool) -> void:
	discord_check.text = "On" if on else "Off"
	if settings != null and settings.has_method("set_discord_on"):
		settings.set_discord_on(on)
