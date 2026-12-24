extends Control
## Lane phone-hud: the empty strip a full page keeps for news while it stands on the page (the Diplomacy desk's way,
## A14: ui/hud.gd finds it by its name, opens it to the news' height and closes it after). The height comes off the end
## of the part above it, so no word of the page moves and the news covers none.
## Most pages give their lists a set height, so nothing in them can shrink by itself: _hold() puts such a part in a box
## that shows less of it while the strip is open. The wheel still reaches the end of the part, and the page's own
## sums (_fit) see the same page as before.

var _holds: Array[Hold] = []

## The strip of the page `panel`, right under `part` (a child of a BoxContainer). `less`: what gives up the height, for a
## part that does not take the height that is left (SIZE_EXPAND).
static func add(panel: Control, part: Control, less: Array) -> Control:
	var strip := new()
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

## Give the strip its height (hud.gd calls it when the news grows or shrinks while the strip is open).
func take() -> void:
	var less := 0.0
	if visible:
		less = custom_minimum_size.y + float((get_parent() as Control).get_theme_constant(&"separation"))
	for box in _holds:
		box.give(less)

## The box round a part. Closed it is as good as not there: as big as its part, no clipping, no mouse. Its height is
## worked out when it is asked for, never a frame later: the pages measure themselves in the frame they change in.
class Hold extends Container:
	const STEP := 24.0
	var part: Control
	var less := 0.0
	var down := 0.0          # how far the part is scrolled up in the box

	func give(h: float) -> void:
		if h == less:
			return
		less = h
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
			queue_sort()
			accept_event()
