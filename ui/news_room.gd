extends Control
## Lane phone-hud: the empty strip a full page keeps for news while it stands on the page (the Diplomacy desk's way,
## A14: ui/hud.gd finds it by its name, opens it to the news' height and closes it after). The height comes off the end
## of the part above it, so no word of the page moves and the news covers none.
## Most pages give their lists a set height, so nothing in them can shrink by itself: hold() puts such a part in a box
## that shows less of it while the strip is open. The wheel still reaches the end of the part, and the page's own
## sums (_fit) see the same page as before.

var _holds: Array[ScrollContainer] = []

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
	strip.visibility_changed.connect(strip._take)
	strip.minimum_size_changed.connect(strip._take)
	panel.add_to_group(&"toast_over")
	return strip

func _hold(part: Control) -> void:
	var box := ScrollContainer.new()
	box.name = String(part.name) + "Hold"
	box.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var par := part.get_parent()
	var at := part.get_index()
	par.remove_child(part)
	par.add_child(box)
	par.move_child(box, at)
	box.add_child(part)
	_holds.append(box)
	var same := func():
		box.visible = part.visible
		box.size_flags_horizontal = part.size_flags_horizontal
		box.size_flags_vertical = part.size_flags_vertical
	same.call()
	part.visibility_changed.connect(same)
	part.size_flags_changed.connect(same)
	part.minimum_size_changed.connect(_take)
	_give(box, 0.0)

func _take() -> void:
	var less := 0.0
	if visible:
		less = custom_minimum_size.y + float((get_parent() as Control).get_theme_constant(&"separation"))
	for box in _holds:
		_give(box, less)

## Closed, the box is as good as not there: as big as its part, no bar, no clipping, no mouse.
func _give(box: ScrollContainer, less: float) -> void:
	var on := less > 0.0
	var h := maxf(0.0, (box.get_child(0) as Control).get_combined_minimum_size().y - less) if on else 0.0
	if on == box.clip_contents and box.custom_minimum_size.y == h:
		return
	box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER if on else ScrollContainer.SCROLL_MODE_DISABLED
	box.custom_minimum_size.y = h
	box.clip_contents = on
	box.mouse_filter = Control.MOUSE_FILTER_PASS if on else Control.MOUSE_FILTER_IGNORE
	if not on:
		box.scroll_vertical = 0
