extends RefCounted
## Lane space2: a screen about my colony, for a player who has none in this world (a visitor). The screen keeps its
## title row; everything else in `box` hides and one calm line (Contract.NO_COLONY) takes its place. A player with a
## colony never gets the line node at all, so the screen is the same as before.
##
##   if NoColony.cover(col, Contract.colony(sim) == null, 1, panel):
##       return                      # nothing of mine to show

const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const LINE := "NoColonyLine"
const HID := &"no_colony_hid"        # box meta: the children cover() hid (shown again when a colony turns up)
const MIN := &"no_colony_min"        # panel meta: its own minimum size (art px), put back the same way
const CARD_ART := Vector2(230, 0)    # the panel while it says only the line
const LINE_ART := Vector2(210, 44)

## none = I have no colony. The first `keep` children of `box` (its title row) stay; `also` = more nodes to hide.
## `panel`: a panel with a fixed size shrinks to a small card meanwhile. Returns `none`.
static func cover(box: Container, none: bool, keep := 1, panel: Control = null, also: Array = []) -> bool:
	var line := box.get_node_or_null(LINE) as Label
	if not none:
		if line != null and line.visible:
			_uncover(box, line, panel)
		return false
	if line == null:
		line = make_line()
		box.add_child(line)
	var hid: Array = box.get_meta(HID, [])
	for i in range(keep, box.get_child_count()):
		_hide(box.get_child(i), line, hid)
	for n in also:
		_hide(n, line, hid)
	box.set_meta(HID, hid)
	if panel != null and not panel.has_meta(MIN):
		panel.set_meta(MIN, panel.get_meta(&"gt_min", Vector2.ZERO))
		GameTheme.set_min(panel, CARD_ART)
	line.visible = true
	return true

static func make_line() -> Label:
	var l := Label.new()
	l.name = LINE
	l.text = Contract.NO_COLONY
	GameTheme.set_font(l, 1)
	GameTheme.set_min(l, LINE_ART)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

static func _hide(n, line: Label, hid: Array) -> void:
	if n is Control and n != line and (n as Control).visible:
		(n as Control).visible = false
		if not hid.has(n):
			hid.append(n)

static func _uncover(box: Container, line: Label, panel: Control) -> void:
	line.visible = false
	for n in box.get_meta(HID, []):
		if is_instance_valid(n):
			(n as Control).visible = true
	box.remove_meta(HID)
	if panel != null and panel.has_meta(MIN):
		GameTheme.set_min(panel, panel.get_meta(MIN))
		panel.remove_meta(MIN)
