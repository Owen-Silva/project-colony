extends RefCounted
## Lane look-fix: a scrolling list shows whole rows only. A row its list's edge would cut is not drawn until it fits, so
## no line of text is ever sliced in half. Works for rows of any height; a row taller than half the list is left alone.
## Runs when the list is laid out, scrolled or resized, never per frame.

const META := &"whole_row_a"      # the row's own alpha while it is hidden

## Watch `list`, the direct child of a ScrollContainer.
static func watch(list: Container) -> void:
	var sc := list.get_parent() as ScrollContainer
	if sc == null:
		return
	list.sort_children.connect(fit.bind(list))
	sc.resized.connect(fit.bind(list))
	sc.get_v_scroll_bar().value_changed.connect(func(_v): fit(list))

static func fit(list: Container) -> void:
	var sc := list.get_parent() as ScrollContainer
	if sc == null or sc.size.y <= 0.0:
		return
	var top := float(sc.scroll_vertical)
	var end := top + sc.size.y
	for ch in list.get_children():
		var row := ch as Control
		if row == null or not row.visible:
			continue
		var y0 := row.position.y
		var y1 := y0 + row.size.y
		var cut := row.size.y <= sc.size.y * 0.5 and ((y0 < top - 0.5 and y1 > top + 0.5) or (y0 < end - 0.5 and y1 > end + 0.5))
		if cut and not row.has_meta(META):
			row.set_meta(META, row.modulate.a)
			row.modulate.a = 0.0
		elif not cut and row.has_meta(META):
			row.modulate.a = float(row.get_meta(META))
			row.remove_meta(META)

## True when every row drawn is whole (tests).
static func ok(list: Container) -> bool:
	var sc := list.get_parent() as ScrollContainer
	for ch in list.get_children():
		var row := ch as Control
		if row == null or not row.visible or row.modulate.a <= 0.0 or row.size.y > sc.size.y * 0.5:
			continue
		var y0 := row.position.y - sc.scroll_vertical
		if (y0 < -0.5 and y0 + row.size.y > 0.5) or (y0 < sc.size.y - 0.5 and y0 + row.size.y > sc.size.y + 0.5):
			return false
	return true
