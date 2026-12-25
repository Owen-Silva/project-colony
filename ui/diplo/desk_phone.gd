extends RefCounted
## qa-rows: the Diplomacy desk in a window too narrow for its 516 art px (a 393 or 320 px phone). The pages move into one
## page that scrolls up and down and EconPhone wraps their rows to the width, as the economy window does. A wide window
## gets every value back, and never makes this scroll at all.

const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")

const JUMP_FRAMES := 3        # the page has its new height a frame or two after a form opens

var on := false
var due := false              # something on the page changed: fit it again
var scroll: ScrollContainer = null

var _panel: PanelContainer
var _header: Control
var _bodies: Array            # the desk's pages, in the order they stand in its column
var _lists: Array             # the name lists: a fixed column on the left, the whole width here
var _forms: Array
var _col: VBoxContainer = null
var _w := 0.0
var _shown: Array = []        # the forms open at the last step
var _jump: Control = null
var _jump_n := 0
var _end: Control = null      # the list whose newest entry the page goes to (follow); null = the page stays where it is
var _from := 0
var _end_n := 0

func _init(panel: PanelContainer, header: Control, bodies: Array, lists: Array, forms: Array) -> void:
	_panel = panel
	_header = header
	_bodies = bodies
	_lists = lists
	_forms = forms

## The desk is `w` px wide now; `narrow` = too narrow for the desk as it is on a computer.
func place(narrow: bool, w: float) -> void:
	if narrow != on:
		_set_on(narrow)
	elif on and w != _w:
		_restore()
	if on and w != _w:
		due = true
	_w = w

func _set_on(yes: bool) -> void:
	on = yes
	due = yes
	var home := _header.get_parent()
	if yes and scroll == null:
		_col = EUI.scroll(home)
		scroll = _col.get_parent()
		scroll.name = "PhonePage"
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE      # A14: the bar coming up moves no word
		_col.minimum_size_changed.connect(_changed)
		_header.minimum_size_changed.connect(_changed)
	if not yes:
		_restore()
	for b: Control in _bodies:
		b.get_parent().remove_child(b)
		(_col if yes else home).add_child(b)
	for l: Control in _lists:
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL if yes else Control.SIZE_FILL
	scroll.visible = yes

## The sizes under the fit have changed (Close, on a phone): back to them, and fit again.
func anew() -> void:
	_restore()
	due = on

func _changed() -> void:
	due = on

func _restore() -> void:
	EconPhone.restore(_header)
	for b in _bodies:
		EconPhone.restore(b)

## Once a frame while the desk is open. True = parts were changed, so the desk must be placed again.
func step() -> bool:
	if not on:
		return false
	if _jump_n > 0:
		_jump_n -= 1
		scroll.scroll_vertical = int(_jump.global_position.y - _col.global_position.y)
	elif _end_n > 0:
		_end_n -= 1
		scroll.scroll_vertical = _from if _end == null else maxi(_from, ceili(_end.get_global_rect().end.y - _col.global_position.y - scroll.size.y))
	if not due:
		return false
	due = false
	var off := EconPhone.put_off
	var inner := maxf(_w - _panel.get_theme_stylebox(&"panel").get_minimum_size().x, 40.0)
	if EconPhone.upright(_header):
		EconPhone.thumbs(_header)         # the Close button as tall as every other button of a phone
	var n := _fit(_header, inner)
	var page := maxf(inner - scroll.get_v_scroll_bar().get_combined_minimum_size().x, 40.0)
	for b: Control in _bodies:
		if b.visible:
			n += _fit(b, page)
	var now := _forms.filter(func(f): return f.is_visible_in_tree())
	for f: Control in now:
		if not f in _shown:
			_jump = f                 # a form opens in the place of the list above its button: show it from its top
			_jump_n = JUMP_FRAMES
			_end_n = 0
	_shown = now
	if EconPhone.put_off != off:
		due = true                # a row whose button is held folds when it is let go
	return n > 0

func _fit(c: Control, w: float) -> int:
	var all := 0
	for i in 4:
		var n := EconPhone.fit(c, w)
		all += n
		if n == 0:
			break
	return all

## List `c` is about to be made again. fresh = another player's: show its newest entry, the last one. Otherwise a new entry
## is followed only by a page that shows the end of the list, and never upwards (the player may be at the buttons below).
## A page still on its way there goes on: opening a thread marks its letters read, which makes the list again.
## True = the page goes to the newest entry.
func follow(c: Control, fresh: bool) -> bool:
	if not on:
		return false
	var page := scroll.get_global_rect()
	var end := c.get_global_rect().end.y
	var going := _end_n > 0 and _end == c
	if not going or fresh:
		_from = 0 if fresh else scroll.scroll_vertical
	_end = c if fresh or going or end <= page.end.y + GameTheme.px(6) else null
	_end_n = JUMP_FRAMES
	_jump_n = 0
	return _end != null

## Another page: from its top. A jump the last page was still in the middle of is off.
func top() -> void:
	_jump_n = 0
	_end_n = 0
	if on:
		scroll.scroll_vertical = 0
