extends CanvasLayer
## SPACE: "Load the ship", opened from the launch pad's panel. Left: who goes (the hero yes or no, settlers 0 to 8), what a
## first base needs and one button that packs for it. Right: my squads, each with a button (a squad goes whole), the goods free in storage with minus and plus, and how much
## still fits. Nothing leaves the town until "Load the ship" is pressed: the numbers here are a plan, started from what
## is already on the ship. More than that is sent as one load. Fewer goods: just those go back to storage. Fewer people or
## no hero: everything goes back first, and the plan is sent as soon as the ship is empty. game/space_ui.gd owns it and calls refresh() four times a second.
## A space fighter takes only its pilot: then nothing but the hero's own button is there to press.

signal command(cmd: Dictionary)
signal closed

const Defs = preload("res://sim/defs.gd")
const GT = preload("res://ui/game_theme.gd")
const C = preload("res://ui/contract.gd")
const Inventory = preload("res://ui/inventory.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const Commands = preload("res://sim/commands.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Families = preload("res://sim/families.gd")
const Flights = preload("res://sim/space/flights.gd")
const Ships = preload("res://sim/space/ship.gd")
const Pad = preload("res://sim/space/pad.gd")
const AD = preload("res://sim/army/army_defs.gd")
const R = Defs.Res

const WHY_RED := Color(0.62, 0.12, 0.08)
const LEFT_W := 144                  # art px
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
const NO_TOWN := C.NO_COLONY + "."
const NO_GOODS := "There are no free goods in storage."
const SHORT_LINE := "Not enough in town. %s."
const NO_SOLDIERS := "You have no soldiers here. Train some at a Barracks."
const SOLDIERS_H := 56               # art px: the squads' own list scrolls when it is longer, so the goods keep their room
const RIGHT_W := 238
const PANEL_W := 502                 # art px: the desktop page, both columns side by side
const GOOD_COLS := 8                 # icon, name, in town, -10, -1, number, +1, +10
const LOW_H := 360                   # art px: a window lower than this (a phone on its side) scrolls the page too
const PAGE_BAR := Inventory.SCROLLBAR_W + 1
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
var men_head: Control
var men_lbl: Label
var men_none: Label
var men_scroll: ScrollContainer
var men_list: VBoxContainer
var men_rows: Array = []             # per squad: {box, lbl, btn, why, id}; id -1 = the soldiers who are on the ship
var pad := -1
var plan := nobody()                 # "soldiers": aboard already and staying there, "squads": ids of my squads that go too, "men": both
var _uni = null
var _sim = null
var _me := 0
var _to := -1
var _open := false
var _can: Array = []                 # ids of the colonists who can go, eldest first
var _wait := 0                       # ms: the ship is being emptied for a smaller plan (0 = no)
var _fit_key := ""
var _before: Array = []              # my squads just before the ship was emptied: who gets off is a new squad
var _short := ""                     # its words, until the plan is changed by hand
var _col: VBoxContainer
var _cols: BoxContainer              # who goes | soldiers and goods; in `page` on a phone, one under the other when it is narrow
var _grid: GridContainer
var _side: HBoxContainer             # the grid and the room for the scroll bar
var _bar_room: Control
var _two := false                    # each good on two lines: a phone too narrow for the table
var page: ScrollContainer            # the phone's one scroll: title, note and "Load the ship" stay in sight
var _page_pad: MarginContainer
var _phone := Vector3.ZERO           # the phone layout in use: (width in art px or 0, low window, ui_scale); ZERO = desktop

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
	_col = col
	GT.set_sep(col, 5)
	panel.add_child(col)
	var top := HBoxContainer.new()
	col.add_child(top)
	title = _label(top, "Load the ship", "LoadTitle", 2)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(top, "Esc to close", "LoadEsc").modulate = Color(1, 1, 1, 0.7)
	_cols = BoxContainer.new()
	GT.set_sep(_cols, 6)
	_cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(_cols)
	var who := _box(_cols)
	who.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL       # a fighter's screen has only this side
	_left(who)
	var goods := _box(_cols)
	goods_box = goods.get_parent()
	_right(goods)
	page = ScrollContainer.new()
	page.name = "LoadPage"
	page.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	page.visible = false
	col.add_child(page)
	_page_pad = MarginContainer.new()
	_page_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_child(_page_pad)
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
	b.mouse_filter = Control.MOUSE_FILTER_PASS   # a finger on it moves the phone's page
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
		plan = nobody()
		refresh(_uni, _sim))

## The squads of mine on this planet. A squad goes whole or not at all.
func _soldiers(v: VBoxContainer) -> void:
	men_head = HBoxContainer.new()
	v.add_child(men_head)
	var hd := _head(men_head, "Soldiers")
	hd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	men_lbl = _label(men_head, "", "SoldierLine")
	men_none = _label(v, NO_SOLDIERS, "NoSoldiers")
	_wrap(men_none)
	GT.set_min(men_none, Vector2(RIGHT_W, 0))
	men_scroll = ScrollContainer.new()
	men_scroll.name = "SoldierScroll"
	men_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(men_scroll)
	men_list = VBoxContainer.new()
	GT.set_sep(men_list, 2)
	men_scroll.add_child(men_list)

func _men_row(i: int) -> Dictionary:
	while men_rows.size() <= i:
		var box := VBoxContainer.new()
		GT.set_sep(box, 0)
		men_list.add_child(box)
		var h := HBoxContainer.new()
		box.add_child(h)
		var w := {"box": box, "id": -1}
		w["lbl"] = _label(h, "", "Squad")
		w.lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		w["btn"] = _button(h, "", "SquadGoes")
		GT.set_min(w.btn, Vector2(52, 0))   # "Go along" and "Stay here" are one width: the buttons stand in a column
		w.btn.pressed.connect(func(): _squad(int(w.id)))
		var room := Control.new()        # the scroll bar stands beside the buttons, not on them
		GT.set_min(room, Vector2(9, 0))
		h.add_child(room)
		w["why"] = _label(box, "", "SquadWhy")
		w.why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		GT.set_min(w.why, Vector2(RIGHT_W - 9, 0))
		w.why.add_theme_color_override("font_color", WHY_RED)
		men_rows.append(w)
	return men_rows[i]

func _right(v: VBoxContainer) -> void:
	_soldiers(v)
	var h := HBoxContainer.new()
	v.add_child(h)
	var hd := _head(h, "Goods")
	hd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	room_lbl = _label(h, "", "RoomLine")
	room_bar = ProgressBar.new()
	room_bar.name = "RoomBar"
	room_bar.show_percentage = false
	room_bar.max_value = Manifest.MAX_GOODS
	GT.set_min(room_bar, Vector2(RIGHT_W, 6))
	v.add_child(room_bar)
	none_lbl = _label(v, NO_GOODS, "NoGoods")
	scroll = ScrollContainer.new()
	scroll.name = "LoadScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var grid := GridContainer.new()
	_grid = grid
	grid.columns = GOOD_COLS
	GT.set_sep(grid, 3)
	var side := HBoxContainer.new()      # the scroll bar stands beside the last buttons, not on them
	_side = side
	GT.set_sep(side, 0)
	side.add_child(grid)
	_bar_room = Control.new()
	GT.set_min(_bar_room, Vector2(9, 0))
	side.add_child(_bar_room)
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
	page.scroll_vertical = 0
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

static func nobody() -> Dictionary:
	return {"hero": false, "people": 0, "goods": {}, "soldiers": 0, "squads": [], "men": 0}

## What is on this pad's ship now, in the plan's own shape.
func aboard() -> Dictionary:
	var s := ship_on(_uni, _sim, _me, pad)
	var g := {}
	for e in s.get("goods", []):
		g[int(e[0])] = int(g.get(int(e[0]), 0)) + int(e[1])
	var men := int(s.get("soldiers", 0))
	return {"hero": bool(s.get("hero", false)), "people": int(s.get("people", 0)), "goods": g, "soldiers": men, "squads": [], "men": men}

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

## My squads on this planet, in id order.
func _my_squads() -> Array:
	var A = _sim.army
	if A == null or _town() == null:
		return []
	return range(A.squads.n).filter(func(s): return A.squads.is_live(s) and A.squads.size(s) > 0 and int(A.squads.faction[s]) == AD.player_faction(_me) \
			and _squad_error(s) != Manifest.E_SQUAD)

## "" or the sim's reason why this squad can't step aboard, whatever else goes.
func _squad_error(id: int) -> String:
	return Manifest._squads_error(_sim, _town(), _me, [id], {})

func _squad(id: int) -> void:
	_short = ""
	if id < 0:
		plan.soldiers = 0 if int(plan.soldiers) > 0 else int(aboard().soldiers)
	elif plan.squads.has(id):
		plan.squads.erase(id)
	else:
		plan.squads.append(id)
	refresh(_uni, _sim)

## The soldiers who stay aboard and those of the squads that go. A squad that is gone or can't go any more is dropped.
func _muster() -> void:
	plan.squads = plan.squads.filter(func(id): return _squad_error(id) == "")
	plan.men = int(plan.soldiers)
	for id in plan.squads:
		plan.men += int(_sim.army.squads.size(id))

## The ship was emptied for a smaller plan: the soldiers who were to stay aboard are new squads in town now. They go again.
func _again() -> void:
	for id in _my_squads():
		if int(plan.soldiers) > 0 and not _before.has(id) and not plan.squads.has(id) and _squad_error(id) == "":
			plan.squads.append(id)
	plan.soldiers = 0

func _show_soldiers(on: Dictionary) -> void:
	var has_town: bool = _town() != null
	var ids := _my_squads()
	if int(on.soldiers) > 0:
		ids.push_front(-1)
	_show(men_head, has_town or not ids.is_empty())
	_show(men_none, has_town and ids.is_empty())
	_show(men_scroll, not ids.is_empty())
	_text(men_lbl, "%d of %d" % [plan.men, Manifest.MAX_SOLDIERS])
	for i in maxi(ids.size(), men_rows.size()):
		var w := _men_row(i)
		_show(w.box, i < ids.size())
		if i >= ids.size():
			continue
		var id := int(ids[i])
		var n := int(on.soldiers) if id < 0 else int(_sim.army.squads.size(id))
		var goes: bool = int(plan.soldiers) > 0 if id < 0 else plan.squads.has(id)
		var why := ""
		if not goes:
			why = _squad_error(id) if id >= 0 else ""
			if why == "" and int(plan.men) + n > Manifest.MAX_SOLDIERS:
				why = Manifest.E_SOLDIERS % Manifest.MAX_SOLDIERS
		w.id = id
		var who := "On the ship" if id < 0 else "Squad %d" % (id + 1)      # its number in the army window
		_text(w.lbl, "%s: %d soldier%s" % [who, n, "" if n == 1 else "s"])
		_text(w.btn, "Stay here" if goes else "Go along")
		_off(w.btn, why)
		_text(w.why, why)
		_show(w.why, why != "")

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
	var c = _town()
	return (Manifest.free_goods(c, r) if c != null else 0) + int(on.goods.get(r, 0))

## MY colony on the planet of this ship, null = I have none there. Never `sim.colony`: that is player 0's.
func _town():
	var p = _sim.player(_me)
	return p.colony if p != null else null

func _crew_max(on: Dictionary) -> int:
	return mini(Manifest.MAX_PEOPLE, int(on.people) + _can.size())

## Hero, a crew and goods for a first base, as far as the town has them. The hero only if he can go.
func pack_base() -> void:
	var on := aboard()
	plan = {"hero": on.hero or hero_why() == "", "people": mini(BASE_PEOPLE, _crew_max(on)), "goods": {},
		"soldiers": plan.soldiers, "squads": plan.squads, "men": plan.men}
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
	if int(p.hero.down) > 0:
		return Manifest.E_DOWN
	return Manifest.E_RIDING if _sim.hero_riding(_me) else ""

## Who is not here can't stay here: where he is instead (as game/planet_view.gd hero_line says it), or that he is down.
func _hero_line(aboard_now: bool) -> String:
	if plan.hero:
		return "Your hero goes along."
	var at: int = _uni.where(_me)
	if not aboard_now and at != _uni.id_of(_sim):
		return "Your hero is on %s." % _uni.body_name(at) if at >= 0 else "Your hero is on a ship."
	match hero_why():
		Manifest.E_DOWN:
			return "Your hero is knocked out."
		Manifest.E_RIDING:
			return "Your hero is riding: get off first."
	return "Your hero stays here."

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
	if (on.hero and not plan.hero) or int(plan.people) < int(on.people) or int(plan.soldiers) < int(on.soldiers):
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
	if not plan.squads.is_empty():
		want["squads"] = plan.squads.duplicate()
	var g: Array = []
	for r in plan.goods:
		var d := int(plan.goods[r]) - int(on.goods.get(r, 0))
		if d > 0:
			g.append([int(r), d])
	if not g.is_empty():
		want["goods"] = g
	return want

## Goods the plan has fewer of than the ship, [[res, n]..]. [] too when somebody is to step off: then all goes back.
func _back(on: Dictionary) -> Array:
	if (on.hero and not plan.hero) or int(plan.people) < int(on.people) or int(plan.soldiers) < int(on.soldiers):
		return []
	var out: Array = []
	for r in on.goods:
		var d := int(on.goods[r]) - int(plan.goods.get(r, 0))
		if d > 0:
			out.append([int(r), d])
	return out

static func same(a: Dictionary, b: Dictionary) -> bool:
	if a.hero != b.hero or int(a.people) != int(b.people) or a.goods.size() != b.goods.size():
		return false
	if int(a.soldiers) != int(b.soldiers) or a.squads != b.squads:
		return false
	for r in a.goods:
		if int(b.goods.get(r, 0)) != int(a.goods[r]):
			return false
	return true

static func empty(p: Dictionary) -> bool:
	return not p.hero and int(p.people) == 0 and p.goods.is_empty() and int(p.men) == 0

func send() -> void:
	if not _open or _wait > 0 or load_btn.disabled:
		return
	var on := aboard()
	var back: Array = [] if empty(plan) else _back(on)
	if not back.is_empty():
		command.emit(Commands.space_unload(_sim.tick, pad, {"goods": back}))
		on = on.duplicate(true)
		for g in back:
			on.goods[g[0]] = int(on.goods[g[0]]) - int(g[1])
		var rest := _more(on)
		if not rest.is_empty():
			command.emit(Commands.space_load(_sim.tick, pad, rest))
		close()
		return
	var want := _more(on)
	if want.is_empty():
		command.emit(Commands.space_unload(_sim.tick, pad))
		if empty(plan):
			close()
			return
		_wait = Time.get_ticks_msec()
		_before = _my_squads()
		refresh(_uni, _sim)
		return
	command.emit(Commands.space_load(_sim.tick, pad, want))
	close()

# --- Drawing -----------------------------------------------------------------------------------

func refresh(uni, sim) -> void:
	if not _open or uni == null or sim == null:
		return
	_uni = uni
	_sim = sim
	var town = _town()
	_can = _who_can(town) if town != null else []
	var pilot := kind_on(uni, sim, _me, pad) == Ships.Kind.FIGHTER
	if pilot:
		var hero = plan.hero
		plan = nobody()
		plan.hero = hero
		_short = ""
	for n in [crew_lbl, crew_row, base_btn, goods_box]:
		_show(n, not pilot)
	var on := aboard()
	if _wait > 0:
		if empty(on):                       # everything is back in town: now the smaller plan
			_again()
			var want := _more(on)
			_wait = 0
			if not want.is_empty():
				command.emit(Commands.space_load(sim.tick, pad, want))
			close()
			return
		if Time.get_ticks_msec() - _wait > BACK_WAIT_MS:
			_wait = 0
			plan = on
	var hw := hero_why()
	if hw != "" and not on.hero and plan.hero:
		plan.hero = false
	_text(hero_lbl, _hero_line(on.hero))
	_text(hero_btn, "Stay here" if plan.hero else "Go along")
	_off(hero_btn, "" if plan.hero or on.hero else hw)
	var top := _crew_max(on)
	plan.people = mini(int(plan.people), top)
	_text(crew_lbl, "Settlers: %d of %d" % [plan.people, Manifest.MAX_PEOPLE])
	_off(crew_minus, "" if int(plan.people) > 0 else "Nobody is picked yet.")
	var full := "The ship has room for %d settlers." % Manifest.MAX_PEOPLE
	_off(crew_plus, "" if int(plan.people) < top else full if top >= Manifest.MAX_PEOPLE else "Nobody else can leave the town." if town != null else NO_TOWN)
	_text(crew_note, Flights.E_FIGHTER if pilot else "%d grown colonists can leave the town." % (_can.size() + int(on.people)) if town != null else NO_TOWN)
	plan.soldiers = mini(int(plan.soldiers), int(on.soldiers)) if _wait == 0 else int(plan.soldiers)
	_muster()
	_show_soldiers(on)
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
		if _two:
			_show(w.two, see)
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
	_text(none_lbl, NO_GOODS if town != null else NO_TOWN)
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

## "Your hero, 4 settlers, 12 soldiers and 120 goods."
static func load_line(p: Dictionary) -> String:
	var out: Array = []
	if p.hero:
		out.append("your hero")
	if int(p.people) > 0:
		out.append("%d settler%s" % [p.people, "" if int(p.people) == 1 else "s"])
	if int(p.men) > 0:
		out.append("%d soldier%s" % [p.men, "" if int(p.men) == 1 else "s"])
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
	if _fit_phone(vp):
		return
	var men := minf(men_list.get_combined_minimum_size().y, SOLDIERS_H * k)
	if men_scroll.custom_minimum_size.y != men:
		men_scroll.custom_minimum_size = Vector2(0, men)
		men_scroll.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k
	var want := (scroll.get_child(0) as Control).get_combined_minimum_size().y
	var other := panel.get_combined_minimum_size().y - (scroll.custom_minimum_size.y if scroll.is_visible_in_tree() else 0.0)
	var head := scroll.position.y + 8.0 * k if scroll.is_visible_in_tree() else 0.0          # the goods column's own head: the left column may be the taller one
	var key := "%s|%d|%d|%d" % [vp, int(want), int(other), int(head)]
	if key == _fit_key:
		return
	_fit_key = key
	var reserve := GameMenuBar.reserve_px(vp)
	root.offset_bottom = -reserve
	var room := vp.y - reserve - 2.0 * FIT_MARGIN * k
	var fixed := title.get_combined_minimum_size().y + note.get_combined_minimum_size().y + load_btn.get_combined_minimum_size().y + 40.0 * k
	var h := floorf(clampf(room - fixed - head, minf(want, MIN_ROWS * k), want))
	scroll.custom_minimum_size = Vector2(0, h)
	scroll.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k

## A window too narrow or too low for the desktop page: the columns move into one page that scrolls (narrow: one under the
## other), the lists in it are as long as they are, and the buttons are big enough for a thumb. False = the desktop page.
func _fit_phone(vp: Vector2) -> bool:
	var k := float(GT.ui_scale)
	var low := vp.x >= 320.0 and vp.y < LOW_H * float(GT.scale_for(vp))
	var w := EconPhone.narrow(vp, PANEL_W + (PAGE_BAR if low else 0), FIT_MARGIN)
	var now := Vector3(w, 1.0 if low else 0.0, k) if low or w > 0.0 else Vector3.ZERO
	if now != _phone:
		_lay_out(now)
	if now == Vector3.ZERO:
		return false
	var free := (w if w > 0.0 else floorf(vp.x / k) - 2.0 * FIT_MARGIN) * k - panel.get_theme_stylebox(&"panel").get_minimum_size().x
	var box := scroll.get_parent().get_parent() as PanelContainer
	if w > 0.0 and not _two and _grid.get_combined_minimum_size().x > free - PAGE_BAR * k - box.get_theme_stylebox(&"panel").get_minimum_size().x:
		_two_lines(true)
	EconPhone.settle(_cols, free - PAGE_BAR * k)
	EconPhone.settle(note, free)
	EconPhone.settle(load_btn, free)
	var reserve := GameMenuBar.reserve_px(vp)
	root.offset_bottom = -reserve
	var want := _page_pad.get_combined_minimum_size().y
	var other := panel.get_combined_minimum_size().y - page.custom_minimum_size.y
	var h := floorf(clampf(vp.y - reserve - 2.0 * FIT_MARGIN * k - other, minf(want, MIN_ROWS * k), want))
	if page.custom_minimum_size.y != h:
		page.custom_minimum_size = Vector2(0, h)
	return true

## Each good on two lines (icon, name, "in town" | the buttons and the number, over the whole width), or back in the table.
func _two_lines(on: bool) -> void:
	if on == _two:
		return
	_two = on
	_grid.columns = 1 if on else GOOD_COLS
	GT.set_sep(_grid, 8 if on else 3)
	for w: Dictionary in rows:
		var lines: Array = [_grid, _grid]
		if on:
			var two := VBoxContainer.new()
			two.name = "Two_" + String(w.n.name).trim_prefix("Goes_")
			two.visible = w.n.visible
			two.size_flags_horizontal = Control.SIZE_EXPAND_FILL   # else the buttons stop where "in town" stops
			GT.set_sep(two, 2)
			lines = [HBoxContainer.new(), HBoxContainer.new()]
			for h: HBoxContainer in lines:
				GT.set_sep(h, 3)
				two.add_child(h)
			_grid.add_child(two)
			w["two"] = two
		for i in w.cells.size():
			var c: Control = w.cells[i]
			c.get_parent().remove_child(c)
			lines[0 if i < 3 else 1].add_child(c)
			if i == 1 or i > 2:              # "in town" is set in _lay_out
				c.size_flags_horizontal = Control.SIZE_EXPAND_FILL if on else Control.SIZE_FILL
		if not on:
			_grid.remove_child(w.two)
			w.two.queue_free()
			w.erase("two")

func _lay_out(now: Vector3) -> void:
	var was_phone := _phone != Vector3.ZERO
	var phone := now != Vector3.ZERO
	var thin := now.x > 0.0
	_phone = now
	_fit_key = ""
	for c: Control in [_cols, note, load_btn]:
		EconPhone.restore(c)
	_two_lines(false)
	if phone != was_phone:
		_cols.get_parent().remove_child(_cols)
		if phone:
			_page_pad.add_child(_cols)
		else:
			_col.add_child(_cols)
			_col.move_child(_cols, 1)
	page.visible = phone
	_cols.vertical = thin
	_page_pad.add_theme_constant_override(&"margin_right", PAGE_BAR * GT.ui_scale)
	page.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * GT.ui_scale
	GT.set_min(panel, Vector2(now.x, 0))
	if phone:                                # the lists in the page do not scroll on their own
		scroll.custom_minimum_size = Vector2.ZERO
		men_scroll.custom_minimum_size = Vector2.ZERO
	_bar_room.visible = not thin
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL if thin else Control.SIZE_FILL
	_side.size_flags_horizontal = _grid.size_flags_horizontal   # else the goods take no more than they need
	for w: Dictionary in rows:               # "1200 in town" takes a second line where the row has no room for it
		w.have.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if thin else TextServer.AUTOWRAP_OFF
		w.have.size_flags_horizontal = Control.SIZE_EXPAND_FILL if thin else Control.SIZE_FILL
