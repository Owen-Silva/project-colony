extends Control
## Lane phone-hud: the empty strip a full page keeps for news while it stands on the page (the Diplomacy desk's way,
## A14: ui/hud.gd finds it by its name, opens it to the news' height and closes it after). The height comes off the end
## of the part above it, so no word of the page moves and the news covers none.
## Most pages give their lists a set height, so nothing in them can shrink by itself: _hold() puts such a part in a box
## that shows less of it while the strip is open. The wheel, a scroll bar in the page's edge and a finger still reach
## the end of the part, and the page's own sums (_fit) see the same page as before. Only what is really hidden scrolls:
## a list with three short rows in a tall box stays where it is when the news covers none of them (Hold.foot).
## A page that can make its own list shorter does that instead (`fit`): the list keeps its sideways bar in view.
## The button the player holds, or pressed a moment ago, stays in view when the strip opens or grows (_keep).

const GameTheme = preload("res://ui/game_theme.gd")
const BAR_W := 8                     # art px, as every list's bar (the page's edge is 11)
const LOOK_S := 0.25                 # how often an open strip looks whether its page became longer or shorter
const JUST_MS := 3000                # a button pressed this short a time ago is still looked at (the news is often its answer)

var _holds: Array[Hold] = []
var _panel: Control
var _fit := Callable()
var _less := 0.0                     # what the page gives up now, px
var _btn: BaseButton                 # the button pressed last on this page, and where it was then (the page may draw it anew)
var _at := Rect2()
var _down := false
var _ms := -JUST_MS
var _lists: Array[ScrollContainer] = []   # the lists round it
var _box: Hold                       # the box a finger drags, where the finger was, and the lists of the box under it
var _y := 0.0
var _under: Array[ScrollContainer] = []
var _wait := 0.0                     # till the next look at how long the parts are
var _sum := Vector2.ZERO             # the parts' heights and the page's room, as the last look found them

## The strip of the page `panel`, right under `part` (a child of a BoxContainer). `less`: what gives up the height, for a
## part that does not take the height that is left (SIZE_EXPAND). `fit`: the page's own sums, for a page that makes room by
## itself (it asks height()).
static func add(panel: Control, part: Control, less: Array, fit := Callable()) -> Control:
	var strip := new()
	strip._panel = panel
	strip._fit = fit
	strip.name = "NewsRoom"
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.visible = false
	var col := part.get_parent()
	col.add_child(strip)
	col.move_child(strip, part.get_index() + 1)
	for c: Control in less:
		strip._hold(c)
	strip.visibility_changed.connect(strip.take)
	panel.add_to_group(&"toast_over")
	return strip

func _hold(part: Control) -> void:
	var box := Hold.new()
	box.name = String(part.name) + "Hold"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var par := part.get_parent()
	var at := part.get_index()
	par.remove_child(part)
	par.add_child(box)
	par.move_child(box, at)
	box.part = part
	box.add_child(part)
	_holds.append(box)
	# The bar is the strip's child: the box would cut it, and the strip only shows while there is something to scroll.
	add_child(box.bar)
	box.bar.value_changed.connect(func(v): box.to(v))
	box.sort_children.connect(_place)
	var same := func():
		box.visible = part.visible
		box.size_flags_horizontal = part.size_flags_horizontal
		box.size_flags_vertical = part.size_flags_vertical
	same.call()
	part.visibility_changed.connect(same)
	part.size_flags_changed.connect(same)

## What the open strip takes from the page (0 while it is closed).
func height() -> float:
	if not visible:
		return 0.0
	return custom_minimum_size.y + float((get_parent() as Control).get_theme_constant(&"separation"))

## Give the strip its height (hud.gd calls it when the news grows or shrinks while the strip is open).
func take() -> void:
	var less := height()
	var btn := _held() if less > _less else Rect2()
	_less = less
	for box in _holds:
		box.give(less, btn)
	_sum = _sums()
	var past := _past() if less > 0.0 else 0.0
	if past > 0.0:
		for box in _holds:
			box.give(less + past, btn)
	if _fit.is_valid():
		_fit.call()

## small-9: how far the page is taller than its room on the screen, px (a full stock on a phone that lies down). The strip
## stood below the screen's edge there, and the news with it.
func _past() -> float:
	var room := _room()
	return ceilf(_panel.get_combined_minimum_size().y - room) if room > 0.0 else 0.0

## The height the page may have: that of what its centring box stands in. (The box itself grows with the page.)
func _room() -> float:
	var mid := _panel.get_parent() as CenterContainer
	return mid.get_parent_area_size().y if mid != null else 0.0

func _sums() -> Vector2:
	var h := 0.0
	for box in _holds:
		h += box.part.get_combined_minimum_size().y
	return Vector2(h, _room())

func _process(dt: float) -> void:
	if not visible:
		return
	_wait -= dt
	for box in _holds:
		if box.less > 0.0 and (box.moved or _wait <= 0.0) and box.is_visible_in_tree():
			box.measure()
	if _wait <= 0.0:
		_wait = LOOK_S
		if _sums() != _sum:              # the page grew or shrank, or its room did
			take()
	_place()

## Each box's bar stands right of the box, in the page's edge, on none of its words and on no list's own bar.
func _place() -> void:
	for box in _holds:
		var on := box.less > 0.0 and box.over() > 0.5 and box.is_visible_in_tree()
		box.bar.visible = on
		if on:
			box.bar.custom_minimum_size.x = BAR_W * GameTheme.ui_scale
			box.bar.size = Vector2(BAR_W * GameTheme.ui_scale, box.size.y)
			box.bar.global_position = box.global_position + Vector2(box.size.x, 0.0)

## A finger on a bare spot of a box drags it, as it drags a list. (A touch comes as a mouse event the engine made of it.)
func _take_box(at: Vector2) -> void:
	_box = null
	_under = []
	for box in _holds:
		if box.less <= 0.0 or not box.is_visible_in_tree() or not box.get_global_rect().has_point(at):
			continue
		for c: Control in box.find_children("*", "Control", true, false):
			if not c.is_visible_in_tree() or not _shows(c, box, at):
				continue
			if c is ScrollContainer:
				_under.append(c)
			elif c is Slider or c is ScrollBar or c is LineEdit or c is TextEdit or (c is BaseButton and not c.disabled):
				return                       # that takes the finger itself
		_box = box
		_y = at.y
		return

## `at` is on a part of `c` that shows: every list between it and `box` cuts off what reaches past its edge.
static func _shows(c: Control, box: Control, at: Vector2) -> bool:
	if not c.get_global_rect().has_point(at):
		return false
	var p := c.get_parent() as Control
	while p != null and p != box:
		if (p.clip_contents or p is ScrollContainer) and not p.get_global_rect().has_point(at):
			return false
		p = p.get_parent() as Control
	return true

## A list under the finger that still has a way to go in that direction goes first, as with the wheel.
func _pull(y: float) -> void:
	var by := _y - y
	_y = y
	if DisplayServer.is_touchscreen_available():
		for l in _under:
			if is_instance_valid(l) and l.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
				var bar := l.get_v_scroll_bar()
				if (by > 0.0 and bar.value < bar.max_value - bar.page - 0.5) or (by < 0.0 and bar.value > 0.5):
					return
	_box.to(_box.down + by)

func _input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and _box != null:
		_pull(e.position.y)
		return
	var b := e as InputEventMouseButton
	if b == null:
		return
	if b.button_index != MOUSE_BUTTON_LEFT:
		if b.pressed:
			_btn = null                  # the wheel: the player looks elsewhere now
			_at = Rect2()
		return
	_ms = Time.get_ticks_msec()
	_down = b.pressed
	_box = null
	if b.pressed and _panel.is_visible_in_tree():
		_press(b.position)
		if b.device == InputEvent.DEVICE_ID_EMULATION or DisplayServer.is_touchscreen_available():
			_take_box(b.position)

## Remember the button under `at` (a page draws the later of two on top) and the lists it stands in.
func _press(at: Vector2) -> void:
	_btn = null
	_at = Rect2()
	for c: BaseButton in _panel.find_children("*", "BaseButton", true, false):
		if c.is_visible_in_tree() and _shows(c, _panel, at):
			_btn = c
			_at = c.get_global_rect()
	var old := _lists
	_lists = []
	var p: Node = _btn.get_parent() if _btn != null else null
	while p != null and p != _panel:
		if p is ScrollContainer:
			_lists.append(p)
			if not p.sort_children.is_connected(_look_soon):
				p.sort_children.connect(_look_soon)
		p = p.get_parent()
	for l in old:
		if is_instance_valid(l) and not l in _lists:
			l.sort_children.disconnect(_look_soon)

## Where the button stands that is held down or was pressed a moment ago (no area: there is none).
func _held() -> Rect2:
	if not _down and Time.get_ticks_msec() - _ms > JUST_MS:
		return Rect2()
	if is_instance_valid(_btn) and _btn.is_visible_in_tree():
		_at = _btn.get_global_rect()
	return _at

func _look_soon() -> void:
	if _less > 0.0:
		look.call_deferred()             # a list that is being laid out does not move its rows a second time

## A list round that button became shorter: scroll it as far as the button needs. Laid out and drawn in the same frame.
func look() -> void:
	_place()
	if _less <= 0.0:
		return
	for l in _lists:
		var r := _held()
		if not r.has_area() or not is_instance_valid(l) or not l.is_visible_in_tree():
			continue
		var box := l.get_global_rect()
		var bar := l.get_h_scroll_bar()
		var foot := box.end.y - (bar.size.y if bar.visible else 0.0)
		var by := ceilf(minf(r.end.y - foot, r.position.y - box.position.y))
		if by > 0.0:
			var was := l.scroll_vertical
			l.scroll_vertical += int(by)
			_at.position.y -= l.scroll_vertical - was

## The box round a part. Closed it is as good as not there: as big as its part, no clipping, no mouse. Its height is
## worked out when it is asked for, never a frame later: the pages measure themselves in the frame they change in.
class Hold extends Container:
	const STEP := 24.0
	var part: Control
	var less := 0.0
	var down := 0.0          # how far the part is scrolled up in the box
	var keep := Rect2()      # what stays in view, in the part (no area: nothing)
	var bar := VScrollBar.new()
	var foot := 0.0          # where the last thing in the part ends, in the part
	var moved := false       # laid out since the last look: what is inside gets its places after the box

	## How much of the part does not show. Empty room under its last row is not counted.
	func over() -> float:
		return foot - size.y

	## The page's rows can change while the news is up.
	func measure() -> void:
		moved = false
		var y := clampf(_end(part) - part.global_position.y, 0.0, part.size.y)
		if y != foot:
			foot = y
			_show_bar()
			if down > maxf(0.0, over()):
				queue_sort()

	## The lower edge (on the screen) of the last thing that shows in `c`. A box that only lays out others is as long as
	## they are, not as tall as it was made; a list cuts them off at its own edge.
	static func _end(c: Control) -> float:
		if not c.visible or (c is Label and c.text == ""):
			return -INF
		var own := c.get_global_rect().end.y
		var plain := c.get_class() == "Control" or (c is Container and not c is PanelContainer)
		if not plain or c.has_method(&"_draw") or not c.get_signal_connection_list(&"draw").is_empty():
			return own
		if c is ScrollContainer and c.get_h_scroll_bar().visible:
			return own
		var y := -INF
		for k in c.get_children():
			if k is Control:
				y = maxf(y, _end(k))
		return minf(y, own) if c.clip_contents or c is ScrollContainer else y

	func _show_bar() -> void:
		bar.set_block_signals(true)      # the bar follows the box here, not the box the bar
		bar.max_value = maxf(foot, size.y)
		bar.page = size.y
		bar.value = down
		bar.set_block_signals(false)

	## Scroll to `y`; false = it stands there already.
	func to(y: float) -> bool:
		y = clampf(y, 0.0, maxf(0.0, over()))
		if less <= 0.0 or y == down:
			return false
		down = y
		keep = Rect2()
		queue_sort()
		return true

	func give(h: float, btn := Rect2()) -> void:
		if h == less:
			return
		less = h
		keep = Rect2()
		if btn.has_area() and part.get_global_rect().encloses(btn):
			keep = Rect2(btn.position - part.global_position, btn.size)
		clip_contents = h > 0.0
		mouse_filter = Control.MOUSE_FILTER_PASS if h > 0.0 else Control.MOUSE_FILTER_IGNORE
		if h <= 0.0:
			down = 0.0
		update_minimum_size()
		queue_sort()

	func _get_minimum_size() -> Vector2:
		if part == null:
			return Vector2.ZERO
		var m := part.get_combined_minimum_size()
		return Vector2(m.x, maxf(0.0, m.y - less))

	func _notification(what: int) -> void:
		if what == NOTIFICATION_SORT_CHILDREN and part != null:
			var h := maxf(size.y, part.get_combined_minimum_size().y)
			part.size = Vector2(size.x, h)
			foot = h if less <= 0.0 else clampf(_end(part) - part.global_position.y, 0.0, h)
			moved = true
			if keep.has_area():
				down = maxf(down, minf(keep.end.y - size.y, keep.position.y))
			down = clampf(down, 0.0, maxf(0.0, over()))
			part.position = Vector2(0.0, -down)
			_show_bar()

	func _gui_input(e: InputEvent) -> void:
		var b := e as InputEventMouseButton
		if less <= 0.0 or b == null or not b.pressed or not (b.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]):
			return
		if to(down + (STEP if b.button_index == MOUSE_BUTTON_WHEEL_DOWN else -STEP)):
			accept_event()
