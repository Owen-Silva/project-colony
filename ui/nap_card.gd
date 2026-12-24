extends PanelContainer
## SPACE: "While you were away": what one town of mine did while its planet slept, shown once when the planet wakes.
## The rows come from Universe.news(me); game/space_ui.gd owns the card and asks it 4 times a second (look). A sleep of
## less than a day gets no card. Nothing here writes to a sim. (My own absence from the game is ui/away_card.gd.)

const GT = preload("res://ui/game_theme.gd")
const Defs = preload("res://sim/defs.gd")
const Inventory = preload("res://ui/inventory.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const WRAP := 190                     # art px
const COLS := 3                       # goods beside each other
const MOST := 6                       # goods on the card; the rest are one line
const MIN_DAYS := 1                  # game days of sleep before the card comes at all
const JUST := 300                     # ticks: a wake that new when I come into the world still gets its card

signal show_pressed(body: int)

var row := {}                         # the news on the card, {} = closed
var title: Label
var line: Label
var goods: GridContainer
var more: Label
var people: Label
var hungry: Label
var go: Button
var ok: Button
var _hud
var _seen := {}                       # body id -> tick of the newest wake I know
var _first := -1                      # the tick of my first look

func setup(hud) -> void:
	_hud = hud
	name = "NapCard"
	theme_type_variation = &"GamePanel"
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var v := VBoxContainer.new()
	GT.set_sep(v, 3)
	add_child(v)
	title = _label(v, "AwayTitle", 2)
	title.theme_type_variation = &"PanelTitle"
	title.text = "While you were away"
	line = _label(v, "AwayLine", 1)
	goods = GridContainer.new()
	goods.name = "AwayGoods"
	goods.columns = COLS * 2
	GT.set_sep(goods, 3)
	v.add_child(goods)
	more = _label(v, "AwayMore", 1)
	people = _label(v, "AwayPeople", 1)
	hungry = _label(v, "AwayHungry", 1)
	hungry.add_theme_color_override("font_color", EUI.BAD)
	var h := HBoxContainer.new()
	h.alignment = BoxContainer.ALIGNMENT_END
	GT.set_sep(h, 4)
	v.add_child(h)
	go = _button(h, "AwayShow", "Show the town")
	go.pressed.connect(func():
		var id := int(row.get("body", -1))
		close()
		show_pressed.emit(id))
	ok = _button(h, "AwayOk", "OK")
	ok.pressed.connect(close)

func _label(box: Control, n: String, font: int) -> Label:
	var l := Label.new()
	l.name = n
	GT.set_font(l, font)
	if font == 1:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		GT.set_min(l, Vector2(WRAP, 0))
	box.add_child(l)
	return l

func _button(box: Control, n: String, text: String) -> Button:
	var b := Button.new()
	b.name = n
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GT.set_font(b, 1)
	box.add_child(b)
	return b

func is_open() -> bool:
	return visible

func close() -> void:
	visible = false
	row = {}

## My own absence (ui/away_card.gd) has the screen first: this card steps aside and comes back after it.
func aside(on: bool) -> void:
	if not row.is_empty():
		visible = not on

## Another world.
func reset() -> void:
	close()
	_seen.clear()
	_first = -1

## 4 times a second. `free` = nothing lies over the world, `here` = the planet on my screen.
func look(news: Array, tick: int, free: bool, here: int) -> void:
	if _first < 0:
		_first = tick
	if visible:
		go.visible = int(row.body) != here
		_place()
		return
	if not free:
		return
	for r: Dictionary in news:
		if int(r.tick) <= int(_seen.get(int(r.body), _first - JUST)):
			continue
		_seen[int(r.body)] = int(r.tick)
		if int(r.days) >= MIN_DAYS:
			_show(r, here)
			return

func _show(r: Dictionary, here: int) -> void:
	row = r
	line.text = "Your town on %s went on for %s without you." % [r.name, days(int(r.days))]
	for c in goods.get_children():
		goods.remove_child(c)
		c.queue_free()
	var list: Array = r.goods.duplicate()
	list.sort_custom(func(a, b): return absi(int(a[1])) > absi(int(b[1])) if absi(int(a[1])) != absi(int(b[1])) else int(a[0]) < int(b[0]))
	for g in list.slice(0, MOST):
		_good(int(g[0]), int(g[1]))
	goods.visible = not list.is_empty()
	more.text = "And %d more goods changed." % (list.size() - MOST) if list.size() > MOST + 1 else "And one more good changed."
	more.visible = list.size() > MOST
	if list.is_empty():
		more.text = "The storage holds the same as before."
		more.visible = true
	people.text = people_line(int(r.came), int(r.born))
	people.visible = people.text != ""
	hungry.text = "They had too little food for %s." % days(int(r.hungry_days))
	hungry.visible = int(r.hungry_days) > 0
	go.visible = int(r.body) != here
	visible = true
	_place()

func _good(res: int, n: int) -> void:
	var ic := TextureRect.new()
	ic.texture = Inventory.good_icon(res)
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	GT.set_min(ic, Vector2(12, 12))
	goods.add_child(ic)
	var l := Label.new()
	l.name = "Away_" + String(Defs.RES_IDS[res])
	l.text = "%+d %s" % [n, Defs.RES_NAMES[res]]
	GT.set_font(l, 1)
	GT.set_min(l, Vector2(48, 0))
	if n < 0:
		l.add_theme_color_override("font_color", EUI.BAD)
	goods.add_child(l)

static func days(n: int) -> String:
	return "a day" if n == 1 else "%d days" % n

static func people_line(came: int, born: int) -> String:
	var out: Array = []
	if came > 0:
		out.append("One settler moved in." if came == 1 else "%d settlers moved in." % came)
	if born > 0:
		out.append("One child was born." if born == 1 else "%d children were born." % born)
	return " ".join(out)

func _place() -> void:
	var sz := get_combined_minimum_size()
	var b: Rect2 = _hud.bottom_rect()
	var foot: float = b.position.y if b.size.y > 0.0 else _hud.root.size.y
	var f: Control = _hud.root.get_node_or_null("FlightCard")
	if f != null and f.visible:
		foot = f.position.y
	var p := Vector2(roundf((_hud.root.size.x - sz.x) * 0.5), foot - sz.y - 4.0 * GT.ui_scale)
	if size != sz:
		size = sz
	if position != p:
		position = p
