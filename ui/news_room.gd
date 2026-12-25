extends Control
## Lane phone-hud: the empty strip a full page keeps for news while it stands on the page (the Diplomacy desk's way,
## A14: ui/hud.gd finds it by its name, opens it to the news' height and closes it after). The height comes off the end
## of the part above it, so no word of the page moves and the news covers none.
## Most pages give their lists a set height, so nothing in them can shrink by itself: _hold() puts such a part in a box
## that shows less of it while the strip is open. The wheel still reaches the end of the part, and the page's own
## sums (_fit) see the same page as before.
## A page that can make its own list shorter does that instead (`fit`): the list keeps its sideways bar in view.
## The button the player holds, or pressed a moment ago, stays in view when the strip opens or grows (_keep).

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
	if _fit.is_valid():
		_fit.call()

func _input(e: InputEvent) -> void:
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
	if b.pressed and _panel.is_visible_in_tree():
		_press(b.position)

## Remember the button under `at` (a page draws the later of two on top) and the lists it stands in.
func _press(at: Vector2) -> void:
	_btn = null
	_at = Rect2()
	for c: BaseButton in _panel.find_children("*", "BaseButton", true, false):
		if c.is_visible_in_tree() and c.get_global_rect().has_point(at):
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
			if keep.has_area():
				down = maxf(down, minf(keep.end.y - size.y, keep.position.y))
			down = clampf(down, 0.0, h - size.y)
			part.position = Vector2(0.0, -down)
			part.size = Vector2(size.x, h)

	func _gui_input(e: InputEvent) -> void:
		var b := e as InputEventMouseButton
		if less <= 0.0 or b == null or not b.pressed or not (b.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]):
			return
		var to := clampf(down + (STEP if b.button_index == MOUSE_BUTTON_WHEEL_DOWN else -STEP), 0.0, maxf(0.0, part.size.y - size.y))
		if to != down:
			down = to
			keep = Rect2()
			queue_sort()
			accept_event()
