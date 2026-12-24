extends CanvasLayer
## SPACE: "Load the ship", opened from the launch pad's panel. Left: who goes (the hero yes or no, settlers 0 to 8), what a
## first base needs and one button that packs for it. Right: the goods free in storage with minus and plus, and how much
## still fits. Nothing leaves the town until "Load the ship" is pressed: the numbers here are a plan, started from what
## is already on the ship. More than that is sent as one load; less goes back first (the sim only takes all of it back)
## and the plan is sent as soon as the ship is empty. game/space_ui.gd owns it and calls refresh() four times a second.
## A space fighter takes only its pilot: then nothing but the hero's own button is there to press.

signal command(cmd: Dictionary)
signal closed

const Defs = preload("res://sim/defs.gd")
const GT = preload("res://ui/game_theme.gd")
const C = preload("res://ui/contract.gd")
const Inventory = preload("res://ui/inventory.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Commands = preload("res://sim/commands.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Families = preload("res://sim/families.gd")
const Flights = preload("res://sim/space/flights.gd")
const Ships = preload("res://sim/space/ship.gd")
const Pad = preload("res://sim/space/pad.gd")
const R = Defs.Res

const WHY_RED := Color(0.62, 0.12, 0.08)
const LEFT_W := 158                  # art px
const FIT_MARGIN := 4
const MIN_ROWS := 40
const STEPS := [-10, -1, 1, 10]
const BACK_WAIT_MS := 4000           # the ship did not empty by then: the plan is dropped, the numbers follow the ship
## What a first base starts with: a crew, wood and stone for the first houses, food until the first harvest. Bread and
## meat stand in when there is little plain food.
const BASE_PEOPLE := 4
## All of it fits into the new town's first store, with a little room left to gather.
const BASE_GOODS := [[R.LOGS, 80], [R.STONE, 20], [R.PLANKS, 30]]
const BASE_FOOD := 100
const FOODS := [R.BREAD, R.MEAT, R.FOOD]
const BASE_LINE := "A first base needs at least 1 grown settler. Bring food, logs and stone too: nobody there has any. It has room for %d goods."
const SHORT_LINE := "Not enough in town. %s."
const OVER_LINE := "The new base has room for %d of these %d goods. %d will wait on the ship."
const NO_PILOT := "Pick your hero as the pilot."

var root: Control
var panel: PanelContainer
var title: Label
var hero_lbl: Label
var hero_btn: Button
var crew_lbl: Label
var crew_row: HBoxContainer
var crew_minus: Button
var crew_plus: Button
var crew_note: Label
var base_line: Label
var base_btn: Button
var short_lbl: Label                 # what "Pack for a new base" could not find
var clear_btn: Button
var room_lbl: Label
var room_bar: ProgressBar
var none_lbl: Label
var note: Label
var load_btn: Button
var scroll: ScrollContainer
var goods_box: Control               # the whole right side
var rows: Array = []                 # per good: {cells, have, n, btns}
var pad := -1
var plan := {"hero": false, "people": 0, "goods": {}}
var _uni = null
var _sim = null
var _me := 0
var _to := -1
var _open := false
var _can: Array = []                 # ids of the colonists who can go, eldest first
var _wait := 0                       # ms: the ship is being emptied for a smaller plan (0 = no)
var _fit_key := ""
var _short := ""                     # its words, until the plan is changed by hand

func _init() -> void:
	layer = 8
	name = "LoadScreen"
	root = Control.new()
	root.name = "LoadRoot"
	GT.apply(root).rescaled.connect(func(_s): _fit())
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
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)
	var col := VBoxContainer.new()
	GT.set_sep(col, 5)
	panel.add_child(col)
	var top := HBoxContainer.new()
	col.add_child(top)
	title = _label(top, "Load the ship", "LoadTitle", 2)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(top, "Esc to close", "LoadEsc").modulate = Color(1, 1, 1, 0.7)
	var cols := HBoxContainer.new()
	GT.set_sep(cols, 6)
	col.add_child(cols)
	var who := _box(cols)
	who.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL       # a fighter's screen has only this side
	_left(who)
	var goods := _box(cols)
	goods_box = goods.get_parent()
	_right(goods)
	note = _label(col, "", "LoadNote")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GT.set_min(note, Vector2(300, 9))
	load_btn = _button(col, "Load the ship", "LoadShip", 2)
	GT.set_min(load_btn, Vector2(0, 24))
	load_btn.pressed.connect(send)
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

func _left(v: VBoxContainer) -> void:
	_head(v, "Who goes")
	hero_lbl = _label(v, "", "HeroLine")
	_wrap(hero_lbl)
	hero_btn = _button(v, "", "HeroGoes")
	hero_btn.pressed.connect(func():
		_short = ""
		plan.hero = not plan.hero
		refresh(_uni, _sim))
	crew_lbl = _label(v, "", "CrewLine")
	var h := HBoxContainer.new()
	crew_row = h
	GT.set_sep(h, 3)
	v.add_child(h)
	crew_minus = _button(h, "One less", "CrewMinus")
	crew_minus.pressed.connect(_crew.bind(-1))
	crew_plus = _button(h, "One more", "CrewPlus")
	crew_plus.pressed.connect(_crew.bind(1))
	crew_note = _label(v, "", "CrewNote")
	_wrap(crew_note)
	var gap := Control.new()             # may shrink to nothing
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(gap)
	base_line = _label(v, BASE_LINE % base_store(), "BaseLine")
	_wrap(base_line)
	base_line.add_theme_color_override("font_color", Inventory.HEADING)
	base_btn = _button(v, "Pack for a new base", "PackBase")
	base_btn.pressed.connect(pack_base)
	short_lbl = _label(v, "", "BaseShort")
	_wrap(short_lbl)
	short_lbl.add_theme_color_override("font_color", WHY_RED)
	short_lbl.visible = false
	clear_btn = _button(v, "Take everything off", "ClearLoad")
	clear_btn.pressed.connect(func():
		_short = ""
		plan = {"hero": false, "people": 0, "goods": {}}
		refresh(_uni, _sim))

func _right(v: VBoxContainer) -> void:
	var h := HBoxContainer.new()
	v.add_child(h)
	var hd := _head(h, "Goods")
	hd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	room_lbl = _label(h, "", "RoomLine")
	room_bar = ProgressBar.new()
	room_bar.name = "RoomBar"
	room_bar.show_percentage = false
	room_bar.max_value = Manifest.MAX_GOODS
	GT.set_min(room_bar, Vector2(238, 6))
	v.add_child(room_bar)
	none_lbl = _label(v, "There are no free goods in storage.", "NoGoods")
	scroll = ScrollContainer.new()
	scroll.name = "LoadScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = 8
	GT.set_sep(grid, 3)
	var side := HBoxContainer.new()      # the scroll bar stands beside the last buttons, not on them
	GT.set_sep(side, 0)
	side.add_child(grid)
	var bar_room := Control.new()
	GT.set_min(bar_room, Vector2(9, 0))
	side.add_child(bar_room)
	scroll.add_child(side)
	for r in Defs.RES_COUNT:
		var id: String = Defs.RES_IDS[r]
		var first := grid.get_child_count()
		var ic := TextureRect.new()
		ic.texture = Inventory.good_icon(r)
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		GT.set_min(ic, Vector2(14, 14))
		grid.add_child(ic)
		GT.set_min(_label(grid, String(Defs.RES_NAMES[r]).capitalize(), "Name_" + id), Vector2(52, 0))
		var have := _label(grid, "", "Have_" + id)
		GT.set_min(have, Vector2(50, 0))
		have.modulate = Color(1, 1, 1, 0.75)
		var btns: Array = []
		var n: Label = null
		for s in STEPS:
			if s == 1:
				n = _label(grid, "0", "Goes_" + id)
				GT.set_min(n, Vector2(22, 0))
				n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			var b := _button(grid, "%+d" % s, "Load%s%d_%s" % ["Less" if s < 0 else "More", absi(s), id])
			GT.set_min(b, Vector2(20, 15))
			b.pressed.connect(_good.bind(r, s))
			btns.append(b)
		rows.append({"cells": grid.get_children().slice(first), "have": have, "n": n, "btns": btns})

func _head(parent: Control, text: String) -> Label:
	var l := _label(parent, text, "Head_" + text.replace(" ", ""))
	l.add_theme_color_override("font_color", Inventory.HEADING)
	return l

func _wrap(l: Label) -> void:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GT.set_min(l, Vector2(LEFT_W, 0))

func _label(parent: Control, text: String, nm: String, size := 1) -> Label:
	var l := Label.new()
	l.name = nm
	l.text = text
	GT.set_font(l, size)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	parent.add_child(l)
	return l

func _button(parent: Control, text: String, nm: String, size := 1) -> Button:
	var b := Button.new()
	b.name = nm
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GT.set_font(b, size)
	parent.add_child(b)
	return b

# --- Open and close ----------------------------------------------------------------------------

func open(uni, sim, me: int, p_pad: int, to: int) -> void:
	pad = p_pad
	_me = me
	_to = to
	_wait = 0
	_short = ""
	_open = true
	_uni = uni
	_sim = sim
	plan = aboard()
	root.visible = true
	scroll.scroll_vertical = 0
	refresh(uni, sim)

func close() -> void:
	if not _open:
		return
	_open = false
	_wait = 0
	root.visible = false
	_uni = null
	_sim = null
	closed.emit()

func is_open() -> bool:
	return _open

# --- The plan ----------------------------------------------------------------------------------

## What is on this pad's ship now, in the plan's own shape.
func aboard() -> Dictionary:
	var s := ship_on(_uni, _sim, _me, pad)
	var g := {}
	for e in s.get("goods", []):
		g[int(e[0])] = int(g.get(int(e[0]), 0)) + int(e[1])
	return {"hero": bool(s.get("hero", false)), "people": int(s.get("people", 0)), "goods": g}

## The ship being loaded on this pad ({} = none yet).
static func ship_on(uni, sim, me: int, p_pad: int) -> Dictionary:
	if uni == null or sim == null:
		return {}
	var here: int = uni.id_of(sim)
	for s: Dictionary in uni.ships(me):
		if int(s.phase) == 0 and int(s.pad) == p_pad and int(s.from) == here:
			return s
	return {}

## What stands on this pad (Ships.Kind): asked of the ship when one is being loaded, else of the pad itself.
static func kind_on(uni, sim, me: int, p_pad: int) -> int:
	var s := ship_on(uni, sim, me, p_pad)
	if not s.is_empty():
		return int(s.kind)
	var b = sim.colony.building(p_pad) if sim != null and sim.colony != null and p_pad > 0 else null
	return Pad.kind_of(b) if b != null else 0

func _crew(by: int) -> void:
	_short = ""
	plan.people = clampi(int(plan.people) + by, 0, _crew_max(aboard()))
	refresh(_uni, _sim)

func _good(r: int, by: int) -> void:
	var n := int(plan.goods.get(r, 0))
	var left := Manifest.MAX_GOODS - _count(plan)
	n = clampi(n + mini(by, left), 0, _have(r, aboard()))
	_set_good(r, n)
	_short = ""
	refresh(_uni, _sim)

func _set_good(r: int, n: int) -> void:
	if n > 0:
		plan.goods[r] = n
	else:
		plan.goods.erase(r)

static func _count(p: Dictionary) -> int:
	var n := 0
	for r in p.goods:
		n += int(p.goods[r])
	return n

## A new base has nothing but its first crate.
static func base_store() -> int:
	return int(Defs.bdef("crate").store)

## How many of these goods it takes in: like sim/colony.gd room_for(), some of the crate is kept for food.
static func base_takes(p: Dictionary) -> int:
	var store := base_store()
	var food := 0
	for r in p.goods:
		if int(Defs.MEAL_VALUE[int(r)]) > 0:
			food += int(p.goods[r])
	var kept := mini(store / 2, maxi(Defs.FOOD_ROOM_MIN, int(p.people) * Defs.FOOD_ROOM_PER_COLONIST))
	var other := mini(_count(p) - food, store - maxi(0, kept - food))
	return other + mini(food, store - other)

## "" or that not all of it fits into a new base.
static func over_line(p: Dictionary) -> String:
	var n := _count(p)
	var fits := base_takes(p)
	return OVER_LINE % [fits, n, n - fits] if n > fits else ""

## What could be on the ship of this good: free in storage, and what is aboard already.
func _have(r: int, on: Dictionary) -> int:
	return Manifest.free_goods(_sim.colony, r) + int(on.goods.get(r, 0))

func _crew_max(on: Dictionary) -> int:
	return mini(Manifest.MAX_PEOPLE, int(on.people) + _can.size())

## Hero, a crew and goods for a first base, as far as the town has them. The hero only if he can go.
func pack_base() -> void:
	var on := aboard()
	plan = {"hero": on.hero or hero_why() == "", "people": mini(BASE_PEOPLE, _crew_max(on)), "goods": {}}
	for e in BASE_GOODS:
		_set_good(e[0], mini(int(e[1]), _have(e[0], on)))
	var food := BASE_FOOD
	for r in FOODS:
		var n := mini(food, _have(r, on))
		_set_good(r, n)
		food -= n
	_short = short_line(plan)
	refresh(_uni, _sim)

## "" or what a base pack has too little of: "Not enough in town. Food: 40 of 100. Logs: 10 of 80."
static func short_line(p: Dictionary) -> String:
	var out: Array = []
	var food := 0
	for r in FOODS:
		food += int(p.goods.get(r, 0))
	if int(p.people) < BASE_PEOPLE:
		out.append("Settlers: %d of %d" % [p.people, BASE_PEOPLE])
	if food < BASE_FOOD:
		out.append("Food: %d of %d" % [food, BASE_FOOD])
	for e in BASE_GOODS:
		var n := int(p.goods.get(e[0], 0))
		if n < int(e[1]):
			out.append("%s: %d of %d" % [String(Defs.RES_NAMES[e[0]]).capitalize(), n, e[1]])
	return "" if out.is_empty() else SHORT_LINE % ". ".join(out)

## "" or why the hero can't step aboard.
func hero_why() -> String:
	var p = _sim.player(_me)
	if p == null or not p.present or _uni.where(_me) != _uni.id_of(_sim):
		return Manifest.E_HERO
	return Manifest.E_DOWN if int(p.hero.down) > 0 else ""

## Ids of the grown colonists the sim lets go, one always staying behind to run the town.
func _who_can(c) -> Array:
	var out: Array = []
	var grown := 0
	for a in c.agents:
		if not Families.can_work(a):
			continue
		grown += 1
		if not bool(a.down) and not a.has("sv") and not Manifest._notable(c, int(a.id)):
			out.append(int(a.id))
	if out.size() >= grown:
		out.resize(maxi(0, grown - 1))
	return out

## Plan minus ship. {} = the plan is smaller somewhere: the ship has to be emptied first.
func _more(on: Dictionary) -> Dictionary:
	if (on.hero and not plan.hero) or int(plan.people) < int(on.people):
		return {}
	for r in on.goods:
		if int(plan.goods.get(r, 0)) < int(on.goods[r]):
			return {}
	var want := {}
	if plan.hero and not on.hero:
		want["hero"] = true
	var n := int(plan.people) - int(on.people)
	if n > 0:
		want["people"] = _can.slice(0, n)
	var g: Array = []
	for r in plan.goods:
		var d := int(plan.goods[r]) - int(on.goods.get(r, 0))
		if d > 0:
			g.append([int(r), d])
	if not g.is_empty():
		want["goods"] = g
	return want

static func same(a: Dictionary, b: Dictionary) -> bool:
	if a.hero != b.hero or int(a.people) != int(b.people) or a.goods.size() != b.goods.size():
		return false
	for r in a.goods:
		if int(b.goods.get(r, 0)) != int(a.goods[r]):
			return false
	return true

static func empty(p: Dictionary) -> bool:
	return not p.hero and int(p.people) == 0 and p.goods.is_empty()

func send() -> void:
	if not _open or _wait > 0 or load_btn.disabled:
		return
	var on := aboard()
	var want := _more(on)
	if want.is_empty():
		command.emit(Commands.space_unload(_sim.tick, pad))
		if empty(plan):
			close()
			return
		_wait = Time.get_ticks_msec()
		refresh(_uni, _sim)
		return
	command.emit(Commands.space_load(_sim.tick, pad, want))
	close()

# --- Drawing -----------------------------------------------------------------------------------

func refresh(uni, sim) -> void:
	if not _open or uni == null or sim == null or sim.colony == null:
		return
	_uni = uni
	_sim = sim
	_can = _who_can(sim.colony)
	var pilot := kind_on(uni, sim, _me, pad) == Ships.Kind.FIGHTER
	if pilot:
		plan = {"hero": plan.hero, "people": 0, "goods": {}}
		_short = ""
	for n in [crew_lbl, crew_row, base_btn, goods_box]:
		_show(n, not pilot)
	var on := aboard()
	if _wait > 0:
		if empty(on):                       # everything is back in town: now the smaller plan
			var want := _more(on)
			_wait = 0
			command.emit(Commands.space_load(sim.tick, pad, want))
			close()
			return
		if Time.get_ticks_msec() - _wait > BACK_WAIT_MS:
			_wait = 0
			plan = on
	var hw := hero_why()
	if hw != "" and not on.hero and plan.hero:
		plan.hero = false
	_text(hero_lbl, "Your hero goes along." if plan.hero else "Your hero stays here.")
	_text(hero_btn, "Stay here" if plan.hero else "Go along")
	_off(hero_btn, "" if plan.hero or on.hero else hw)
	var top := _crew_max(on)
	plan.people = mini(int(plan.people), top)
	_text(crew_lbl, "Settlers: %d of %d" % [plan.people, Manifest.MAX_PEOPLE])
	_off(crew_minus, "" if int(plan.people) > 0 else "Nobody is picked yet.")
	var full := "The ship has room for %d settlers." % Manifest.MAX_PEOPLE
	_off(crew_plus, "" if int(plan.people) < top else full if top >= Manifest.MAX_PEOPLE else "Nobody else can leave the town.")
	_text(crew_note, Flights.E_FIGHTER if pilot else "%d grown colonists can leave the town." % (_can.size() + int(on.people)))
	var fresh: bool = _to >= 0 and not uni.planets_of(_me).has(_to)
	_show(base_line, fresh and not pilot)
	_text(short_lbl, _short)
	_show(short_lbl, _short != "")
	var left := Manifest.MAX_GOODS - _count(plan)
	_text(room_lbl, "Room for %d more of %d" % [left, Manifest.MAX_GOODS])
	room_bar.value = Manifest.MAX_GOODS - left
	var any := false
	for r in rows.size():
		var have := _have(r, on)
		var n := mini(int(plan.goods.get(r, 0)), have)
		_set_good(r, n)
		var w: Dictionary = rows[r]
		var see := have > 0
		any = any or see
		for cell in w.cells:
			_show(cell, see)
		if not see:
			continue
		_text(w.have, "%d in town" % (have - n))
		_text(w.n, str(n))
		for i in STEPS.size():
			var e := ""
			if STEPS[i] < 0:
				e = "" if n > 0 else "None of it is on the ship."
			elif left <= 0:
				e = Manifest.E_GOODS_MAX % Manifest.MAX_GOODS
			elif n >= have:
				e = "All of it is on the ship."
			_off(w.btns[i], e)
	_show(none_lbl, not any)
	_show(scroll, any)
	var why := why_not(on)
	if pilot and _wait == 0 and empty(plan) and empty(on):
		why = NO_PILOT
	var over := over_line(plan) if fresh and _wait == 0 else ""
	_text(note, over if over != "" else why if why != "" else load_line(plan))
	note.add_theme_color_override("font_color", WHY_RED if over != "" or (why != "" and not same(plan, on)) else Inventory.HEADING)
	_off(load_btn, why)
	_text(load_btn, "Empty the ship" if empty(plan) and not empty(on) else "Load the ship")
	_off(clear_btn, "Nothing is picked yet." if empty(plan) else "")
	_fit()

## "" or why "Load the ship" can't be pressed.
func why_not(on: Dictionary) -> String:
	if _wait > 0:
		return "Taking things off the ship first."
	if empty(plan) and empty(on):
		return "Pick who and what goes."
	if same(plan, on):
		return "All of this is on the ship."
	return ""

## "Your hero, 4 settlers and 120 goods."
static func load_line(p: Dictionary) -> String:
	var out: Array = []
	if p.hero:
		out.append("your hero")
	if int(p.people) > 0:
		out.append("%d settler%s" % [p.people, "" if int(p.people) == 1 else "s"])
	var n := _count(p)
	if n > 0:
		out.append("%d goods" % n)
	if out.is_empty():
		return "Nothing on the ship."
	var last: String = out.pop_back()
	return "On the ship: %s." % (last if out.is_empty() else ", ".join(out) + " and " + last)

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

## As ui/storage_screen.gd: all rows when they fit above the menu bar, else what is left of the screen.
func _fit() -> void:
	if not root.is_inside_tree() or not _open:
		return
	var vp := root.get_viewport().get_visible_rect().size
	var k := float(GT.scale_for(vp))
	var want := (scroll.get_child(0) as Control).get_combined_minimum_size().y
	var other := panel.get_combined_minimum_size().y - (scroll.custom_minimum_size.y if scroll.is_visible_in_tree() else 0.0)
	var key := "%s|%d|%d" % [vp, int(want), int(other)]
	if key == _fit_key:
		return
	_fit_key = key
	var reserve := GameMenuBar.reserve_px(vp)
	root.offset_bottom = -reserve
	var head := scroll.position.y + 8.0 * k          # the goods column's own head: the left column may be the taller one
	var room := vp.y - reserve - 2.0 * FIT_MARGIN * k
	var fixed := title.get_combined_minimum_size().y + note.get_combined_minimum_size().y + load_btn.get_combined_minimum_size().y + 40.0 * k
	var h := floorf(clampf(room - fixed - head, minf(want, MIN_ROWS * k), want))
	scroll.custom_minimum_size = Vector2(0, h)
	scroll.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k
