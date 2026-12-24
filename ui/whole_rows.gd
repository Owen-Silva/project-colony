extends RefCounted
## Lane look-fix: a scrolling list starts with a whole row. A row its list's top edge would cut is not drawn until it fits,
## so no list begins with half a line. The row the bottom edge cuts does show, as far as it goes: it is the sign that the
## list goes on (lane edge-032; hidden, it left a blank strip and a list that looked finished). It waits too while less than
## LEAST of it would show: the tops of a few letters look like dirt. Rows of any height; a row taller than half the list is
## left alone.
## Runs when the list is laid out, scrolled or resized, never per frame: those only note the list down, and each noted
## list is measured once, just before the frame is drawn (one layout sorts a dozen boxes; the picture is never late).
## A framed row is as tall as what stands in its frame: with only the empty edge of the frame cut, the row stays (lane nits-2).
## On a phone the lists of a page stand open and the page itself scrolls: then the page is watched (note, release), and its
## lists look through to it.
## A row that waits takes no mouse either, so it cannot be clicked and shows no tooltip.

const META := &"whole_row_a"      # the row's own alpha while it is hidden
const LEAST := 0.4                # this much of a row must show at the list's bottom edge

static var _todo := {}            # instance id of a list -> true: its rows sit in boxes (fit_deep)

static func _soon(list: Container, deep: bool) -> void:
	if _todo.is_empty() and not RenderingServer.frame_pre_draw.is_connected(flush):
		RenderingServer.frame_pre_draw.connect(flush, CONNECT_ONE_SHOT)
	_todo[list.get_instance_id()] = deep

## Measure the noted lists now (the frame does it; tests call it).
static func flush() -> void:
	var now := _todo
	_todo = {}
	for id: int in now:
		var list := instance_from_id(id) as Container
		if list == null or not list.is_inside_tree():
			continue
		if now[id]:
			fit_deep(list)
		else:
			fit(list)

## The ScrollContainer `list` scrolls in: its parent, or the one around the MarginContainer it is padded with.
static func _scroller(list: Container) -> ScrollContainer:
	var p := list.get_parent()
	return (p.get_parent() if p is MarginContainer else p) as ScrollContainer

## How far down in the ScrollContainer's content `list` starts (its padding).
static func _top(list: Container) -> float:
	return list.position.y if list.get_parent() is MarginContainer else 0.0

## Watch `list`, the child of a ScrollContainer (or of a MarginContainer in one).
static func watch(list: Container) -> void:
	var sc := _scroller(list)
	if sc == null:
		return
	var again := _soon.bind(list, false)
	list.sort_children.connect(again)
	sc.resized.connect(again)
	sc.get_v_scroll_bar().value_changed.connect(func(_v): _soon(list, false))

## Measure `list` before the next frame: its boxes were built or moved after watch_deep.
static func note(list: Container) -> void:
	_soon(list, true)

## Show every row under `c` again: its list no longer scrolls, or another one does now.
static func release(c: Node) -> void:
	if c is Control:
		_show(c, true)
	for ch in c.get_children():
		release(ch)

static func _open_list(c: Control) -> bool:
	return c is ScrollContainer and (c as ScrollContainer).vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED

static func fit(list: Container) -> void:
	var sc := _scroller(list)
	if sc == null or sc.size.y <= 0.0 or _open_list(sc):
		return
	for ch in list.get_children():
		var row := ch as Control
		if row == null or not row.visible:
			continue
		_show(row, not _row_cut(row, _top(list) + row.position.y, sc))

## The same for a list whose rows sit inside boxes (cards, columns, grids): every box in `list` as it is now is walked
## down to its rows. Call it once the boxes are built; rows that come later into those boxes are fine.
static func watch_deep(list: Container) -> void:
	var sc := _scroller(list)
	if sc == null:
		return
	var again := _soon.bind(list, true)
	list.sort_children.connect(again)
	for box in _boxes(list):
		(box as Container).sort_children.connect(again)
	sc.resized.connect(again)
	sc.get_v_scroll_bar().value_changed.connect(func(_v): _soon(list, true))

static func fit_deep(list: Container) -> void:
	var sc := _scroller(list)
	if sc == null or sc.size.y <= 0.0 or _open_list(sc):
		return
	for r in rows_deep(list, _top(list)):
		_show(r[0], not _row_cut(r[0], float(r[1]), sc))

static func ok_deep(list: Container) -> bool:
	var sc := _scroller(list)
	for r in rows_deep(list, _top(list)):
		var row: Control = r[0]
		if row.modulate.a > 0.0 and _row_cut(row, float(r[1]), sc):
			return false
	return true

## [[row, its top inside `list`]] of every shown row.
static func rows_deep(list: Container, y := 0.0) -> Array:
	var out: Array = []
	for ch in list.get_children():
		var c := ch as Control
		if c == null or not c.visible:
			continue
		if _is_box(c):
			out.append_array(rows_deep(c, y + c.position.y))
		else:
			out.append([c, y + c.position.y])
	return out

static func _boxes(list: Container) -> Array:
	var out: Array = []
	for ch in list.get_children():
		if ch is Control and _is_box(ch):
			out.append(ch)
			out.append_array(_boxes(ch))
	return out

## A box holds rows; a row is a line of things side by side, or one thing. Columns side by side are a box.
static func _is_box(c: Control) -> bool:
	if c is VBoxContainer or c is GridContainer or c is MarginContainer or _open_list(c) or c.name == &"PhoneWrap":
		return true
	if c is PanelContainer or c is HBoxContainer:
		return c.get_children().any(func(x): return x is VBoxContainer or x.name == &"PhoneWrap")
	return false

## True when `row`, which stands `y` down in the list, has to wait: the top edge of `sc` cuts it (a frame may be cut while
## all it holds shows), or the bottom edge leaves less than LEAST of it.
static func _row_cut(row: Control, y: float, sc: ScrollContainer) -> bool:
	var top := float(sc.scroll_vertical)
	var foot := top + sc.size.y
	var end := y + row.size.y
	if row.size.y > sc.size.y * 0.5:
		return false
	if y < foot - 0.5 and end > foot + 0.5 and foot - y < row.size.y * LEAST:
		return true
	var words := y + (row.get_theme_stylebox(&"panel").get_margin(SIDE_TOP) if row is PanelContainer else 0.0)
	return words < top - 0.5 and end > top + 0.5

static func _show(row: Control, on: bool) -> void:
	if not on and not row.has_meta(META):
		row.set_meta(META, row.modulate.a)
		row.modulate.a = 0.0
		row.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	elif on and row.has_meta(META):
		row.modulate.a = float(row.get_meta(META))
		row.remove_meta(META)
		row.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED

## True when no row is drawn that has to wait (tests).
static func ok(list: Container) -> bool:
	var sc := _scroller(list)
	for ch in list.get_children():
		var row := ch as Control
		if row != null and row.visible and row.modulate.a > 0.0 \
				and _row_cut(row, _top(list) + row.position.y, sc):
			return false
	return true
