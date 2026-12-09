extends PanelContainer
## Options panel (used by the title menu, and by the pause menu with show_design_picker = false).
## Rows: FPS cap, VSync, Show on Discord (lane discord, added in _notification), Music volume (+ the music credits line), Sounds (opens the
## Sound page: Master, Music and each sound group, a slider + on/off each; lane sfx), Done alerts (one switch per kind),
## Death waypoint, "Title screen" design picker, Done. Changes apply and save at once.
## The parent sets `settings` (ui/settings.gd) and `prefs` (ui/ui_prefs.gd) before add_child, handles Esc,
## and listens to `closed` / `design_changed`.

signal closed
signal design_changed(id: String)

const GameTheme = preload("res://ui/game_theme.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")
const Settings = preload("res://ui/settings.gd")
const SfxIndex = preload("res://game/audio/sfx_index.gd")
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
# lane qol-alerts: done-alert switches (Settings.ALERT_KINDS), death waypoint.
# lane sfx: the Sound page (Master, Music, each sound group: slider + on/off). sfx_slider / sfx_value = its
# Interface row (the alert chimes' group; was the single "Sounds" slider).
var sound_button: Button
var sound_page: VBoxContainer
var sound_back: Button
var sound_credits: Label          # the Sound page's credits line (sound_credits_text(); hidden when there are none)
var level_sliders := {}           # "master" / "music" / group -> HSlider
var level_values := {}            # key -> Label
var mute_checks := {}             # key -> CheckButton (pressed = sound on)
var sfx_slider: HSlider
var sfx_value: Label
var _level_dragging := false
var _main_page: Control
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

	# lane sfx: one button here; the levels (master, music, every sound group: slider + on/off) live on the Sound page
	sound_button = Button.new()
	sound_button.name = "SoundLevels"
	sound_button.text = "Volume and mute..."
	sound_button.theme_type_variation = &"GameButton"
	sound_button.pressed.connect(show_sound_page.bind(true))
	v.add_child(_row("Sounds", sound_button))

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
	_main_page = v
	_build_sound_page(m)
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
	if sound_page != null and sound_page.visible:
		show_sound_page(false)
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
	_refresh_levels()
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

# ---- lane sfx: the Sound page ----
const LEVEL_LABEL := {"master": "Master", "music": "Music"}
## Every sound file's full credit (title, author, link, licence) lives in the public repo: an exported game carries
## no .md files, so the in-game line links there instead of naming a file the player cannot open.
const SOUND_CREDITS_URL := "https://github.com/Owen-Silva/project-colony/blob/main/game/audio/sfx/CREDITS.md"
## The Sound page does not scroll (it fits the 720 px window), so the credits are one short summary, not a name
## list: CC BY authors by name (their licence asks for it; past this many characters the rest become "N more CC BY
## creators"), every CC0 author counted per site.
const SOUND_CREDITS_MAX := 360

## The Sound page's credits line from the generated SfxIndex.CREDITS ([{author, license, site}], sorted), e.g.
## "Sound effects: Kenney (kenney.nl) and 32 Freesound.org creators, all CC0. Full list: <SOUND_CREDITS_URL>".
static func sound_credits_text(credits: Array = SfxIndex.CREDITS) -> String:
	if credits.is_empty():
		return ""
	var named: Array = []                         # "Author (CC BY 4.0)": a CC BY licence asks for the name
	var sites := {}                               # site -> Array of the CC0 authors there
	for c in credits:
		var lic := String(c.get("license", ""))
		var author := String(c.get("author", ""))
		if lic.begins_with("CC BY"):
			named.append("%s (%s)" % [author, lic])
		else:
			var site := String(c.get("site", ""))
			if not sites.has(site):
				sites[site] = []
			(sites[site] as Array).append(author)
	var groups: Array = []                        # one-author sites by name, then "N <Site> creators", most first
	var counted: Array = []
	for site: String in sites:
		var names: Array = sites[site]
		if names.size() == 1:
			var one := String(names[0])
			groups.append(one if site == "" or one.contains(site) else "%s (%s)" % [one, site])
		else:
			counted.append([names.size(), site])
	groups.sort()
	counted.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0] or (a[0] == b[0] and String(a[1]) < String(b[1])))
	for n: Array in counted:
		var site := String(n[1])
		groups.append("%d %s creators" % [n[0], site.substr(0, 1).to_upper() + site.substr(1) if site != "" else "other"])
	var keep := named.size()
	var text := _sound_credits_line(named, groups, keep)
	while text.length() > SOUND_CREDITS_MAX and keep > 1:
		keep -= 1
		text = _sound_credits_line(named, groups, keep)
	return text

## "A and B" / "A, B and C".
static func _and_join(items: Array) -> String:
	if items.size() <= 1:
		return "" if items.is_empty() else String(items[0])
	return ", ".join(PackedStringArray(items.slice(0, items.size() - 1))) + " and " + String(items[-1])

## One credits line naming the first `keep` CC BY authors (the rest become "N more CC BY creators").
static func _sound_credits_line(named: Array, groups: Array, keep: int) -> String:
	var by: Array = named.slice(0, keep)
	if keep < named.size():
		by.append("%d more CC BY creators" % (named.size() - keep))
	var body := ""
	if by.is_empty():
		body = _and_join(groups) + ", all CC0"
	elif groups.is_empty():
		body = _and_join(by)
	else:
		body = _and_join(by) + "; CC0: " + _and_join(groups)
	return "Sound effects: " + body + ". Full list: " + SOUND_CREDITS_URL

func _build_sound_page(m: Control) -> void:
	sound_page = VBoxContainer.new()
	sound_page.name = "SoundPage"
	sound_page.add_theme_constant_override("separation", 10)
	sound_page.visible = false
	m.add_child(sound_page)
	var title := Label.new()
	title.text = "Sound"
	title.add_theme_font_size_override("font_size", 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sound_page.add_child(title)
	var keys: Array = ["master", "music"]
	keys.append_array(Settings.GROUPS)
	for k: String in keys:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 12)
		var sl := HSlider.new()
		sl.name = "Level_" + k
		sl.min_value = 0
		sl.max_value = 100
		sl.step = 1
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sl.value_changed.connect(_on_level.bind(k))
		sl.drag_started.connect(func(): _level_dragging = true)
		sl.drag_ended.connect(_on_level_drag_end)
		h.add_child(sl)
		var lv := Label.new()
		lv.add_theme_font_size_override("font_size", 17)
		lv.custom_minimum_size = Vector2(44, 0)
		lv.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		h.add_child(lv)
		var cb := CheckButton.new()
		cb.name = "On_" + k
		cb.tooltip_text = "Sound on / off"
		cb.add_theme_font_size_override("font_size", 15)
		cb.toggled.connect(_on_mute.bind(k))
		h.add_child(cb)
		level_sliders[k] = sl
		level_values[k] = lv
		mute_checks[k] = cb
		sound_page.add_child(_row(String(LEVEL_LABEL.get(k, Settings.GROUP_LABEL.get(k, k))), h))
	sfx_slider = level_sliders["ui"]
	sfx_value = level_values["ui"]
	sound_credits = Label.new()
	sound_credits.name = "SoundCredits"
	sound_credits.text = sound_credits_text()
	sound_credits.visible = sound_credits.text != ""
	sound_credits.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sound_credits.custom_minimum_size = Vector2(464, 0)    # as MusicCredits: an autowrap label needs a width
	sound_credits.add_theme_font_size_override("font_size", 13)
	sound_credits.modulate = Color(1, 1, 1, 0.75)
	sound_page.add_child(sound_credits)
	sound_back = Button.new()
	sound_back.name = "SoundBack"
	sound_back.text = "Back"
	sound_back.theme_type_variation = &"GameButton"
	sound_back.custom_minimum_size = Vector2(0, 46)
	sound_back.pressed.connect(show_sound_page.bind(false))
	sound_page.add_child(sound_back)

## Swap between the main Options page and the Sound page (Back returns; open() always starts on the main page).
func show_sound_page(on: bool) -> void:
	if sound_page == null:
		return
	_refresh()
	sound_page.visible = on
	_main_page.visible = not on
	if on:
		level_sliders["master"].grab_focus()
	elif sound_button:
		sound_button.grab_focus()

func _refresh_levels() -> void:
	for k: String in level_sliders:
		var sl: HSlider = level_sliders[k]
		sl.set_value_no_signal(settings.level(k) if settings != null else 70)
		sl.editable = settings != null
		var cb: CheckButton = mute_checks[k]
		cb.set_pressed_no_signal(not settings.muted(k) if settings != null else true)
		cb.disabled = settings == null
		_level_text(k)

func _level_text(k: String) -> void:
	var v := int(level_sliders[k].value)
	level_values[k].text = "Off" if v <= 0 else "%d" % v
	var cb: CheckButton = mute_checks[k]
	cb.text = "On" if cb.button_pressed else "Off"

## Live onto the bus; saved at once from keys/clicks, at drag end while dragging (no file write per step).
func _on_level(val: float, k: String) -> void:
	_level_text(k)
	if settings == null:
		return
	settings.set_level(k, int(val))
	settings.apply_audio()
	if k == "music" and music_slider:
		music_slider.set_value_no_signal(int(val))
		_music_text()
	if not _level_dragging:
		settings.save_cfg()

func _on_level_drag_end(_changed: bool) -> void:
	_level_dragging = false
	if settings != null:
		settings.save_cfg()

func _on_mute(on: bool, k: String) -> void:
	_level_text(k)
	if settings == null:
		return
	settings.set_muted(k, not on)
	settings.apply_audio()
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
