extends CanvasLayer
## The updater's button (game/updater.gd owns the state). Its own CanvasLayer above the title and the HUD; shown only
## once a newer version is known, then up until the player updates (no close button).
##   Title screen: a small card in the bottom-right corner: "Update available: vX.Y.Z" + [Update now].
##   In a world:   one compact [Update to vX.Y.Z] button in the bottom-left corner, above the menu bar.
##   Downloading / installing: the same spot shows a label + progress bar: percent, "MB of MB" and the speed; while
##   a failed attempt waits to retry, why and when (lane updater-dl). Failed: the reason in words (never a bare error
##   code), whether Retry goes on where it stopped, + [Retry] [Open download page].
##   macOS copy that cannot replace itself (updater.manual_reason): "move the game to Applications, or download it
##   again" + [Open download page] instead of [Update now].

const GameTheme = preload("res://ui/game_theme.gd")
const MENU_BAR_PATH = "res://ui/menu_bar.gd"     # read-only: reserve_px() = the bottom bar's height (if it has one)
const MANUAL_TEXT = "To update, move the game to your Applications\nfolder and open it again, or download it again."

var updater                         # game/updater.gd
var panel: PanelContainer
var _label: Label
var _bar: ProgressBar
var _btn_update: Button
var _btn_retry: Button
var _btn_page: Button
var _title_mode := true
var _scale := 0
## In a world the card sits bottom-left, left of the health bar (~0.34 of the width at any size): a label wider than
## this (theme units, x the UI scale) wraps at it instead of covering the bar. 1280x720 shots, lane updater-dl.
const WRAP_W := 176.0
var _menu_bar = null                # ui/menu_bar.gd when it has a static reserve_px(viewport_size)

func _ready() -> void:
	layer = 100
	panel = PanelContainer.new()
	panel.name = "UpdatePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	_label = Label.new()
	box.add_child(_label)
	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 100.0
	_bar.show_percentage = false
	box.add_child(_bar)
	var row := HBoxContainer.new()
	box.add_child(row)
	_btn_update = _button(row, "Update now", func(): updater.start_update())
	_btn_update.tooltip_text = "Saves your world, downloads the new version, then restarts the game"
	_btn_retry = _button(row, "Retry", func(): updater.start_update())
	_btn_page = _button(row, "Open download page", func(): updater.open_download_page())
	if ResourceLoader.exists(MENU_BAR_PATH):
		var mb = load(MENU_BAR_PATH)
		if mb is Script:
			for m in mb.get_script_method_list():
				if m.name == "reserve_px":
					_menu_bar = mb
	updater.changed.connect(_refresh)
	get_viewport().size_changed.connect(_layout)
	_refresh()

func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _process(_delta: float) -> void:
	var t: bool = updater.on_title()
	if t != _title_mode:
		_title_mode = t
		_refresh()

func _refresh() -> void:
	var st: int = updater.state
	panel.visible = st != updater.State.IDLE
	if not panel.visible:
		return
	var v: String = "v" + String(updater.latest.get("version", "?"))
	_label.visible = true
	_bar.visible = false
	_btn_update.visible = false
	_btn_retry.visible = false
	_btn_page.visible = false
	if st == updater.State.AVAILABLE and String(updater.manual_reason) != "":
		# macOS copy that cannot replace itself (run straight from Downloads, or a folder it cannot write to).
		_label.text = ("Update available: %s\n" if _title_mode else "Update %s is out.\n") % v + MANUAL_TEXT
		_btn_page.visible = true
	elif st == updater.State.AVAILABLE:
		_btn_update.visible = true
		if _title_mode:
			_label.text = "Update available: " + v
			_btn_update.text = "Update now"
		else:
			_label.visible = false
			_btn_update.text = "Update to " + v
	elif st == updater.State.DOWNLOADING:
		_bar.visible = true
		var p: float = updater.progress
		_label.text = download_text(v, p, int(updater.downloaded_bytes), int(updater.total_bytes), float(updater.speed_bps),
			String(updater.retry_note), float(updater.retry_in))
		_bar.value = p * 100.0 if p >= 0.0 else 0.0
	elif st == updater.State.INSTALLING:
		_label.text = "Installing %s..." % v
	elif st == updater.State.FAILED:
		_label.text = failed_text(String(updater.error_text), int(updater.resume_bytes()))
		_btn_retry.visible = true
		_btn_page.visible = true
	_layout()

static func _mb(b: int) -> String:
	return "%.1f" % (b / 1048576.0)

## The downloading label: "Downloading v0.2.5  34%" over "45.1 of 126.2 MB  590 KB/s"; while a failed attempt waits,
## why and when it tries again; after the wait, until bytes flow, "Reconnecting...".
static func download_text(v: String, p: float, got: int, total: int, speed: float, note: String, retry_in: float) -> String:
	var head := "Downloading %s  %d%%" % [v, int(p * 100.0)] if p >= 0.0 else "Downloading " + v
	var size := ("%s of %s MB" % [_mb(got), _mb(total)]) if total > 0 else "%s MB" % _mb(got)
	if retry_in >= 0.0:
		return "%s\nPaused: %s.\nTrying again in %d s (keeps the %s MB it has)" % [head, note, ceili(retry_in), _mb(got)]
	if note != "":
		return "%s\n%s  reconnecting (%s)..." % [head, size, note]
	if speed > 0.0:
		size += "  %.1f MB/s" % (speed / 1048576.0) if speed >= 1048576.0 else "  %d KB/s" % int(speed / 1024.0)
	return head + "\n" + size

## A card that wraps by width: a hard break inside a sentence (the next line starts lower case or "(") becomes a
## space, so the wrap does not leave one-word lines ("the\nconnection\nwas too slow"). Breaks before a new
## sentence stay.
static func flow_text(s: String) -> String:
	var re := RegEx.create_from_string("\n(?=[a-z(])")
	return re.sub(s, " ", true)

## The failed label: the reason (updater.error_text, in words) and what the two buttons do.
static func failed_text(err: String, keep: int) -> String:
	var t := err if err.begins_with("The download") else "Update failed: " + err
	if err.contains("download page"):
		return t
	if keep > 0:
		return t + "\nRetry goes on from %s MB,\nor get the game from the download page." % _mb(keep)
	return t + "\nRetry, or get the game from the download page."

func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := GameTheme.scale_for(vp)
	if k != _scale:
		_scale = k
		panel.theme = GameTheme.get_theme(k)
		_bar.custom_minimum_size = Vector2(110, 5) * k
	# Anchored to its corner and growing away from it, so a longer text (progress, an error) or a later theme/font
	# change resizes it in place instead of running off the screen.
	var m := 6.0 * k
	var lift := m
	if not _title_mode and _menu_bar != null:
		lift += float(_menu_bar.reserve_px(vp))   # in a world: bottom-left, just above the menu bar
	if _title_mode:
		panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)   # title: bottom-right
		panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		panel.offset_left = -m
		panel.offset_right = -m
	else:
		panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		panel.grow_horizontal = Control.GROW_DIRECTION_END
		panel.offset_left = m
		panel.offset_right = m
	_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_label.custom_minimum_size.x = 0.0
	if not _title_mode and _label.visible:
		var cap := WRAP_W * k
		var f := _label.get_theme_font("font")
		var fs := _label.get_theme_font_size("font_size")
		if f != null and f.get_multiline_string_size(_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > cap:
			_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			_label.custom_minimum_size.x = cap
			_label.text = flow_text(_label.text)
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	panel.offset_top = -lift
	panel.offset_bottom = -lift
	panel.reset_size()
