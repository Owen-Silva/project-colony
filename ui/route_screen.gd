extends CanvasLayer
## SPACE: "Cargo route", opened from a rocket's panel or the travel map: a ship that keeps flying the same trip. Where from
## and to, when it leaves, what it takes there and what it brings home (one list at a time), Start, Stop, Remove.
## Nothing changes before Start or Save is pressed: `plan` is only this screen's. What the ship does now is asked from
## sim/space/routes.gd, so the words here are what the ship itself goes by. game/space_ui.gd owns it and calls refresh()
## four times a second.

signal command(cmd: Dictionary)
signal closed

const Defs = preload("res://sim/defs.gd")
const GT = preload("res://ui/game_theme.gd")
const Inventory = preload("res://ui/inventory.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Commands = preload("res://sim/commands.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Routes = preload("res://sim/space/routes.gd")
const Books = preload("res://sim/space/books.gd")
const Pad = preload("res://sim/space/pad.gd")
const Ships = preload("res://sim/space/ship.gd")
const LoadScreen = preload("res://ui/load_screen.gd")

const WHY_RED := Color(0.62, 0.12, 0.08)
const INNER := 278                   # art px inside a box: with its frames the panel is 312, the narrowest screen is 320
const WIDE := 292                    # the same inside the panel
const SMALL_PAD := 3                 # beside the words of a small button (GameButton has 8)
const FIT_MARGIN := 4
const MIN_LIST := 36
const FIRST := 50                    # what a good starts with on the list
const KEEP_STEP := 10
const STEPS := [-10, -1, 1, 10]
const SIDES := ["out", "back"]
const ANY := "Any free place"
const E_GOODS := "Add a good to carry first."
const E_SAME := "Nothing has changed."
const E_STANDS := "The ship stands on this pad."
const E_ONE_PAD := "You have no other launch pad."

var root: Control
var panel: PanelContainer
var title: Label
var state_lbl: Label
var from_btn: Button
var to_btn: Button
var days_lbl: Label
var days_less: Button
var days_more: Button
var tabs: Array = []                 # out, back
var room_lbl: Label
var head: HBoxContainer
var scroll: ScrollContainer
var list: GridContainer
var picker: GridContainer            # "Add a good": all goods not on the list yet
var empty_lbl: Label
var add_btn: Button
var note: Label
var start_btn: Button
var stop_btn: Button
var clear_btn: Button
var rows: Array = []                 # KINDS rows of the list: {cells, icon, name, n, keep, btns, less, more}
var picks: Array = []                # per good: {cells, btn}
var ship := 0                        # the ship's id, 0 = a rocket on `pad` that has no row yet
var pad := 0
var plan := {}
var side := 0                        # which list shows
var picking := false
var _uni = null
var _me := 0
var _open := false
var _fit_key := ""
var _small: Array = []               # the buttons of the list's rows

func _init() -> void:
	layer = 8
	name = "RouteScreen"
	root = Control.new()
	root.name = "RouteRoot"
	GT.apply(root).rescaled.connect(func(_s):
		_small_look()
		_fit())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.45)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.name = "RoutePanel"
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)
	var col := VBoxContainer.new()
	GT.set_sep(col, 4)
	panel.add_child(col)
	var top := HBoxContainer.new()
	col.add_child(top)
	title = _label(top, "Cargo route", "RouteTitle", 2)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_trim(title)
	_label(top, "Esc to close", "RouteEsc").modulate = Color(1, 1, 1, 0.7)
	state_lbl = _label(col, "", "RouteState")
	state_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GT.set_min(state_lbl, Vector2(WIDE, 9))
	_trip(_box(col))
	_goods(_box(col))
	note = _label(col, "", "RouteNote")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GT.set_min(note, Vector2(WIDE, 9))
	var h := HBoxContainer.new()
	GT.set_sep(h, 3)
	col.add_child(h)
	start_btn = _button(h, "Start the route", "RouteStart")
	start_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GT.set_min(start_btn, Vector2(0, 20))
	start_btn.pressed.connect(func(): _send(1))
	stop_btn = _button(h, "Stop the route", "RouteStop")
	stop_btn.pressed.connect(func(): _send(0))
	clear_btn = _button(h, "Remove", "RouteClear")
	clear_btn.tooltip_text = "The ship has no route any more. Its goods stay."
	clear_btn.pressed.connect(_clear)
	root.visible = false

func _ready() -> void:
	get_viewport().size_changed.connect(_fit)

# --- Building ----------------------------------------------------------------------------------

func _box(parent: Control) -> VBoxContainer:
	var b := PanelContainer.new()
	b.theme_type_variation = &"ResourceBar"
	parent.add_child(b)
	var v := VBoxContainer.new()
	GT.set_sep(v, 3)
	b.add_child(v)
	return v

func _trip(v: VBoxContainer) -> void:
	var g := GridContainer.new()
	g.columns = 2
	GT.set_sep(g, 4)
	v.add_child(g)
	_head(g, "From")
	from_btn = _button(g, "", "RouteFrom")
	from_btn.pressed.connect(_next_pad.bind("a"))
	_head(g, "To")
	to_btn = _button(g, "", "RouteTo")
	to_btn.pressed.connect(_next_pad.bind("b"))
	for b: Button in [from_btn, to_btn]:
		_trim(b)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_head(g, "Leaves")
	var h := HBoxContainer.new()
	GT.set_sep(h, 3)
	g.add_child(h)
	days_less = _button(h, "-", "RouteDaysLess")
	days_less.pressed.connect(_days.bind(-1))
	days_more = _button(h, "+", "RouteDaysMore")
	days_more.pressed.connect(_days.bind(1))
	for b: Button in [days_less, days_more]:
		GT.set_min(b, Vector2(15, 0))
	days_lbl = _label(h, "", "RouteDays")

func _goods(v: VBoxContainer) -> void:
	var h := HBoxContainer.new()
	GT.set_sep(h, 3)
	v.add_child(h)
	for i in 2:
		var b := _button(h, "", ["RouteOut", "RouteBack"][i])
		b.toggle_mode = true
		_trim(b)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func():
			side = i
			picking = false
			scroll.scroll_vertical = 0
			refresh(_uni))
		tabs.append(b)
	room_lbl = _label(v, "", "RouteRoom")
	room_lbl.add_theme_color_override("font_color", Inventory.HEADING)
	head = HBoxContainer.new()
	GT.set_sep(head, 2)
	v.add_child(head)
	for e in [["", 0], ["Carry", 104], ["Keep in town", 63], ["", 20]]:   # over the columns of _row()
		var l := _label(head, e[0], "RouteHead" + String(e[0]).replace(" ", ""))
		GT.set_min(l, Vector2(e[1], 0))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.modulate = Color(1, 1, 1, 0.75)
	(head.get_child(0) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	empty_lbl = _label(v, "", "RouteEmpty")
	scroll = ScrollContainer.new()
	scroll.name = "RouteScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	GT.set_min(scroll, Vector2(INNER, 0))
	v.add_child(scroll)
	var both := VBoxContainer.new()
	GT.set_sep(both, 0)
	var beside := HBoxContainer.new()    # the scroll bar stands beside the last buttons, not on them
	GT.set_sep(beside, 0)
	beside.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	both.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	beside.add_child(both)
	var bar_room := Control.new()
	GT.set_min(bar_room, Vector2(Inventory.SCROLLBAR_W + 1, 0))
	beside.add_child(bar_room)
	scroll.add_child(beside)
	list = GridContainer.new()
	list.columns = 9                     # the cells of _row(): one more or less and every row slides
	GT.set_sep(list, 2)
	both.add_child(list)
	for i in Routes.KINDS:
		_row(i)
	picker = GridContainer.new()
	picker.columns = 6
	GT.set_sep(picker, 2)
	both.add_child(picker)
	for r in Defs.RES_COUNT:
		var ic := _icon(picker)
		ic.texture = Inventory.good_icon(r)
		var b := _button(picker, _good(r), "RoutePick_" + String(Defs.RES_IDS[r]))
		GT.set_min(b, Vector2(68, 15))
		b.pressed.connect(_add.bind(r))
		picks.append({"cells": [ic, b], "btn": b})
	add_btn = _button(v, "", "RouteAdd")
	add_btn.pressed.connect(func():
		picking = not picking
		scroll.scroll_vertical = 0
		refresh(_uni))

func _row(i: int) -> void:
	var first := list.get_child_count()
	var w := {"icon": _icon(list), "btns": []}
	w["name"] = _label(list, "", "RouteName_%d" % i)
	GT.set_min(w.name, Vector2(50, 0))
	w.name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_trim(w.name)
	for s: int in STEPS:
		if s == 1:
			w["n"] = _number("RouteTake_%d" % i, 20)
		var b := _button(list, "%+d" % s, "Route%s%d_%d" % ["Less" if s < 0 else "More", absi(s), i])
		GT.set_min(b, Vector2(19 if absi(s) == 10 else 14, 15))
		b.pressed.connect(_amount.bind(i, s))
		w.btns.append(b)
		_small.append(b)
	var h := HBoxContainer.new()
	GT.set_sep(h, 2)
	list.add_child(h)
	w["less"] = _button(h, "-", "RouteKeepLess_%d" % i)
	w.less.pressed.connect(_keep.bind(i, -KEEP_STEP))
	w["keep"] = _number("RouteKeep_%d" % i, 26, h)
	w["more"] = _button(h, "+", "RouteKeepMore_%d" % i)
	w.more.pressed.connect(_keep.bind(i, KEEP_STEP))
	for b: Button in [w.less, w.more]:
		GT.set_min(b, Vector2(14, 15))
		_small.append(b)
	var x := _button(list, "x", "RouteOff_%d" % i)
	x.tooltip_text = "Take it off the list."
	GT.set_min(x, Vector2(14, 15))
	x.pressed.connect(_drop.bind(i))
	_small.append(x)
	w["cells"] = list.get_children().slice(first)
	rows.append(w)

func _number(nm: String, wide: int, parent: Control = list) -> Label:
	var l := _label(parent, "", nm)
	GT.set_min(l, Vector2(wide, 0))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l

func _icon(parent: Control) -> TextureRect:
	var ic := TextureRect.new()
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	GT.set_min(ic, Vector2(14, 14))
	parent.add_child(ic)
	return ic

func _head(parent: Control, text: String) -> Label:
	var l := _label(parent, text, "RouteHead_" + text)
	l.add_theme_color_override("font_color", Inventory.HEADING)
	return l

func _label(parent: Control, text: String, nm: String, size := 1) -> Label:
	var l := Label.new()
	l.name = nm
	l.text = text
	GT.set_font(l, size)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	parent.add_child(l)
	return l

func _button(parent: Control, text: String, nm: String) -> Button:
	var b := Button.new()
	b.name = nm
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GT.set_font(b, 1)
	parent.add_child(b)
	return b

## Words that can be long (names of ships and planets) end in "..." and never make the panel wider; _name_tip() has them whole.
static func _trim(c: Control) -> void:
	c.clip_text = true
	c.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if c is Label:
		c.mouse_filter = Control.MOUSE_FILTER_PASS

static func trimmed(c: Control) -> bool:
	var font := c.get_theme_font(&"font")
	var wide := font.get_string_size(c.text, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size(&"font_size")).x
	return wide > c.size.x - c.get_theme_stylebox(&"normal").get_minimum_size().x + 0.5

## The hover text of trimmed words: all of them, then `why` the button is off.
static func _name_tip(c: Control, why := "") -> void:
	var tip := why
	if trimmed(c):
		tip = c.text if why == "" else c.text + "\n" + why
	if c.tooltip_text != tip:
		c.tooltip_text = tip

## The rows' buttons in the theme's look with less room beside the words, at every scale.
func _small_look() -> void:
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var sb: StyleBox = root.theme.get_stylebox(st, &"GameButton").duplicate()
		sb.content_margin_left = GT.px(SMALL_PAD)
		sb.content_margin_right = GT.px(SMALL_PAD)
		for b: Button in _small:
			b.add_theme_stylebox_override(st, sb)

static func _good(r: int) -> String:
	return String(Defs.RES_NAMES[r]).capitalize()

# --- Open and close ----------------------------------------------------------------------------

## `p_ship` = the ship's id, or 0 and `p_pad` = my pad at home its rocket stands on.
func open(uni, me: int, p_ship: int, p_pad: int) -> void:
	_uni = uni
	_me = me
	ship = p_ship
	pad = p_pad
	side = 0
	picking = false
	_find()
	plan = saved()
	if plan.is_empty():
		var mine := _home_pads()
		var on_pad := _stands_on()
		plan = {"a": on_pad if on_pad > 0 else (int(mine[0]) if not mine.is_empty() else 0), "b": 0, "out": [], "back": [], "days": 0, "on": 0}
	_open = true
	root.visible = true
	scroll.scroll_vertical = 0
	refresh(uni)

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	_uni = null
	closed.emit()

func is_open() -> bool:
	return _open

# --- The ship and its route --------------------------------------------------------------------

## The ship's own row in the sim ({} = a rocket that was never loaded and has no route yet).
func row() -> Dictionary:
	return _uni.fleet.ship(ship) if ship > 0 else {}

func _find() -> void:
	if ship <= 0:
		ship = int(LoadScreen.ship_on(_uni, _uni.home, _me, pad).get("id", 0))

## The route the ship has, as this screen sends it; {} = none.
func saved() -> Dictionary:
	var rt: Dictionary = row().get("route", {})
	if rt.is_empty():
		return {}
	var out := {}
	for k in ["a", "b", "days", "on"]:
		out[k] = int(rt[k])
	for k in SIDES:
		out[k] = (rt[k] as Array).duplicate(true)
	return out

## Is there still a ship, or a rocket on the pad.
func stands() -> bool:
	if ship > 0:
		return not row().is_empty() and int(row().pid) == _me
	var b = Routes._pad(_uni.home, _me, pad)
	return b != null and b.has("rk")

## The pad at home the ship stands on now, 0 = it is somewhere else.
func _stands_on() -> int:
	var r := row()
	if r.is_empty():
		return pad
	return int(r.get("pad", 0)) if int(r.ph) == Ships.Ph.LOADING and int(r.from) == _uni.HOME else 0

func _home_pads() -> Array:
	return Pad.of(_uni.home, _me)

## 0 = any free place. A planet asleep shows no pads: then only what the route already has can stay.
func _away_pads() -> Array:
	var to: int = _uni.target()
	var out: Array = [0]
	if _uni.bodies.has(to):
		out += Pad.of(_uni.bodies[to], _me)
	elif int(plan.b) > 0:
		out.append(int(plan.b))
	return out

func _next_pad(k: String) -> void:
	var all := _home_pads() if k == "a" else _away_pads()
	if not all.is_empty():
		plan[k] = int(all[(all.find(int(plan[k])) + 1) % all.size()])
	refresh(_uni)

func _days(by: int) -> void:
	plan.days = clampi(int(plan.days) + by, 0, Routes.DAYS_MAX)
	refresh(_uni)

func _mine() -> Array:
	return plan[SIDES[side]]

func _left() -> int:
	return Manifest.MAX_GOODS - _mine().reduce(func(n, e): return n + int(e[1]), 0)

func _add(r: int) -> void:
	var n := mini(FIRST, _left())
	if n > 0 and _mine().size() < Routes.KINDS and not _mine().any(func(e): return int(e[0]) == r):
		_mine().append([r, n, 0])
	picking = false
	refresh(_uni)

func _drop(i: int) -> void:
	if i < _mine().size():
		_mine().remove_at(i)
	refresh(_uni)

func _amount(i: int, by: int) -> void:
	if i < _mine().size():
		var e: Array = _mine()[i]
		e[1] = clampi(int(e[1]) + mini(by, _left()), 1, Manifest.MAX_GOODS)
	refresh(_uni)

func _keep(i: int, by: int) -> void:
	if i < _mine().size():
		var e: Array = _mine()[i]
		e[2] = clampi(int(e[2]) + by, 0, Routes.KEEP_MAX)
	refresh(_uni)

func _send(on: int) -> void:
	if not _open or (start_btn if on == 1 else stop_btn).disabled:
		return
	var want: Dictionary = (plan if on == 1 else saved()).duplicate(true)   # Stop keeps the settings the ship has
	if want.is_empty():
		return
	want.on = on
	command.emit(Commands.space_route(_uni.tick, ship, pad if ship <= 0 else 0, want))

func _clear() -> void:
	if _open and ship > 0:
		command.emit(Commands.space_route(_uni.tick, ship, 0, {}))
		close()

## How much of a good this side's town has; -1 = no town.
func _have(r: int) -> int:
	var id: int = _uni.HOME if side == 0 else _uni.target()
	if _uni.population(_me, id) < 0:
		return -1
	if _uni.bodies.has(id):
		return Manifest.free_goods(_uni.bodies[id].player(_me).colony, r)
	var stock: Array = Books._town_of(_uni.naps[id].books, _me).get("stock", [])
	return int(stock[r]) / Books.K if r < stock.size() else 0

# --- Drawing -----------------------------------------------------------------------------------

static func pad_name(all: Array, id: int) -> String:
	return ANY if id == 0 else ("Launch pad %d" % (all.find(id) + 1) if all.has(id) else "A pad that is gone")

static func days_line(n: int) -> String:
	if n == 0:
		return "when all goods are there"
	return "every day, with what is there" if n == 1 else "every %d days, with what is there" % n

func refresh(uni) -> void:
	if not _open or uni == null:
		return
	_uni = uni
	_find()
	var has := saved()
	var on: bool = int(has.get("on", 0)) == 1
	var there: String = uni.body_name(uni.target()) if uni.target() >= 0 else "?"
	_text(title, "Cargo route" if ship <= 0 else "Cargo route: %s" % Routes.ship_name(row()))
	_name_tip(title)
	var st: Array = Routes.state(uni, row()) if not has.is_empty() else ["No route yet.", Routes.CALM, []]
	_text(state_lbl, String(st[0]))
	state_lbl.add_theme_color_override("font_color", WHY_RED if st[1] == Routes.STUCK else Inventory.HEADING)
	var home := _home_pads()
	_text(from_btn, "%s: %s" % [uni.body_name(uni.HOME), pad_name(home, int(plan.a))])
	var here := _stands_on()
	_off_named(from_btn, E_STANDS if here > 0 and here == int(plan.a) else E_ONE_PAD if home.size() < 2 and home.has(int(plan.a)) else "")
	var away := _away_pads()
	_text(to_btn, "%s: %s" % [there, ANY if int(plan.b) == 0 else pad_name(away.slice(1), int(plan.b)) if uni.bodies.has(uni.target()) else "Your launch pad"])
	_off_named(to_btn, "" if away.size() > 1 or int(plan.b) != 0 else "You have no launch pad there.")
	_text(days_lbl, days_line(int(plan.days)))
	_off(days_less, "" if int(plan.days) > 0 else "It leaves as soon as it can.")
	_off(days_more, "" if int(plan.days) < Routes.DAYS_MAX else "That is the longest wait.")
	_text(tabs[0], "Take to %s" % there)
	_text(tabs[1], "Bring home")
	for i in 2:
		_name_tip(tabs[i])
		if tabs[i].button_pressed != (side == i):
			tabs[i].set_pressed_no_signal(side == i)
	_list()
	var why := why_not(has, on)
	_text(note, why if why != E_SAME else "")
	note.add_theme_color_override("font_color", WHY_RED)
	_text(start_btn, "Save the change" if on else "Start the route")
	_off(start_btn, why)
	_show(stop_btn, on)
	_show(clear_btn, not has.is_empty())
	_fit()

func _list() -> void:
	var mine := _mine()
	var left := _left()
	_text(room_lbl, "Room for %d more of %d" % [left, Manifest.MAX_GOODS])
	_show(head, not picking and not mine.is_empty())
	_show(empty_lbl, not picking and mine.is_empty())
	_text(empty_lbl, "The ship flies there empty." if side == 0 else "The ship comes home empty.")
	_show(scroll, picking or not mine.is_empty())
	_show(list, not picking)
	_show(picker, picking)
	for i in rows.size():
		var w: Dictionary = rows[i]
		var see := i < mine.size()
		for cell in w.cells:
			_show(cell, see)
		if not see:
			continue
		var e: Array = mine[i]
		if w.icon.get_meta("good", -1) != int(e[0]):
			w.icon.set_meta("good", int(e[0]))
			w.icon.texture = Inventory.good_icon(int(e[0]))
		_text(w.name, _good(int(e[0])))
		_name_tip(w.name)
		_text(w.n, str(int(e[1])))
		_text(w.keep, str(int(e[2])))
		for k in STEPS.size():
			var why := ""
			if STEPS[k] < 0:
				why = "" if int(e[1]) > 1 else "Press x to take it off the list."
			elif left <= 0:
				why = Manifest.E_GOODS_MAX % Manifest.MAX_GOODS
			_off(w.btns[k], why)
		_off(w.less, "" if int(e[2]) > 0 else "All of it may go.")
	if picking:
		for r in picks.size():
			var see: bool = not mine.any(func(e): return int(e[0]) == r)
			for cell in picks[r].cells:
				_show(cell, see)
			var have := _have(r)
			var tip := "%d in town" % have if have >= 0 else ""
			if picks[r].btn.tooltip_text != tip:
				picks[r].btn.tooltip_text = tip
	_text(add_btn, "Back to the list" if picking else "Add a good")
	_off(add_btn, "" if picking else Manifest.E_GOODS_MAX % Manifest.MAX_GOODS if left <= 0
		else "A list has room for %d kinds of goods." % Routes.KINDS if mine.size() >= Routes.KINDS else "")

## "" or why Start (or Save) can't be pressed: the reasons are the sim's own.
func why_not(has: Dictionary, on: bool) -> String:
	if plan.out.is_empty() and plan.back.is_empty():
		return E_GOODS
	var want := plan.duplicate(true)
	want.on = 1
	if on and has == want:
		return E_SAME
	var r := row()
	if not r.is_empty() and Routes._people(r.load):
		return Routes.E_PEOPLE
	return Routes._pads_error(_uni, _me, r, pad, want)

func _text(l: Control, t: String) -> void:
	if l.text != t:
		l.text = t

static func _show(n: Control, on: bool) -> void:
	if n.visible != on:
		n.visible = on

## Off with the reason as its hover text; "" = on.
static func _off(b: Button, why: String) -> void:
	if b.disabled != (why != ""):
		b.disabled = why != ""
	if b.tooltip_text != why:
		b.tooltip_text = why

static func _off_named(b: Button, why: String) -> void:
	if b.disabled != (why != ""):
		b.disabled = why != ""
	_name_tip(b, why)

## The whole list when it fits above the menu bar, else what is left of the screen, and it scrolls.
func _fit() -> void:
	if not root.is_inside_tree() or not _open:
		return
	var vp := root.get_viewport().get_visible_rect().size
	var k := float(GT.scale_for(vp))
	var want := (scroll.get_child(0) as Control).get_combined_minimum_size().y
	var other := panel.get_combined_minimum_size().y - (scroll.custom_minimum_size.y if scroll.visible else 0.0)
	var key := "%s|%d|%d" % [vp, int(want), int(other)]
	if key == _fit_key:
		return
	_fit_key = key
	var reserve := GameMenuBar.reserve_px(vp)
	root.offset_bottom = -reserve
	var h := floorf(clampf(vp.y - reserve - 2.0 * FIT_MARGIN * k - other, minf(want, MIN_LIST * k), want))
	scroll.custom_minimum_size = Vector2(INNER * k, h)
	scroll.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k
