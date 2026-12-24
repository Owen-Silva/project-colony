extends RefCounted
## The "Notable people" side of the People screen (lane notable): the people this colony came to know by name
## (sim/econ/notables.gd), today's on top, everyone who fell or died under them, and the picked person's portrait, worth
## over time and story. ui/people_screen.gd owns the window and calls build() once and refresh() on its own poll, only
## while this side is showing. Read-only: every word and number comes from the sim's record.

const EUI = preload("res://ui/econ/econ_ui.gd")
const EconChart = preload("res://ui/econ/econ_chart.gd")
const EconArt = preload("res://game/art/econ_art.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const CHART_ART := Vector2i(250, 44)
const STORY_ART_H := 96
const NOBODY := "Nobody yet. A person earns a name by running one of the 5 biggest companies, or one listed on the exchange, or by being among the richest 1% of citizens."
const NO_CHARTER := "Nobody yet. Names are earned in the economy, which starts with the charter."

var list_box: VBoxContainer
var detail: VBoxContainer
var none_label: Label
var rows := {}                     # agent id -> Button
var selected := 0
var face: TextureRect
var name_label: Label
var title_label: Label
var family_label: Label
var worth_label: Label
var chart
var story_box: VBoxContainer
var _list: ScrollContainer
var _sim = null
var _sig := ""
var _story_sig := ""

## The colony's notables module, null without an economy.
static func module(sim):
	var c = UiApi.my_colony(sim)
	return c.econ.notables if c != null and c.econ != null else null

## "Mara Venn, Runs Coldwater Mining" for a colonist with a name, "" for everyone else.
static func tag(sim, aid: int) -> String:
	var n = module(sim)
	var r: Dictionary = n.of(aid) if n != null else {}
	return "" if r.is_empty() else "%s: %s" % [n.name_of(r), n.title_of(r)]

static func name_only(sim, aid: int) -> String:
	var n = module(sim)
	var r: Dictionary = n.of(aid) if n != null else {}
	return "" if r.is_empty() else n.name_of(r)

func build(left: Control, right: Control, list_art: Vector2) -> void:
	list_box = EUI.scroll(left, list_art)
	list_box.name = "NotableList"
	_list = list_box.get_parent()
	detail = EUI.vbox(right, 2)
	detail.name = "NotableDetail"
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var h := EUI.hbox(detail, 5)
	face = EconArt.tex_rect(h, null, EconArt.PORTRAIT)
	var v := EUI.vbox(h, 1)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label = EUI.heading(v, "")
	name_label.name = "NotableName"
	title_label = _wrapped(EUI.label(v, ""))
	title_label.name = "NotableTitle"
	family_label = EUI.note(v, "")
	family_label.name = "NotableFamily"
	family_label.add_theme_color_override(&"font_color", GameTheme.TEXT_MUTED)
	worth_label = _wrapped(EUI.label(detail, ""))
	worth_label.name = "NotableWorth"
	chart = EconChart.new()
	chart.art_size = CHART_ART
	detail.add_child(chart)
	for ax in ["AxisHi", "AxisLo"]:            # this page is brighter than the economy pages' chart box
		var l = chart.find_child(ax, true, false)
		if l != null:
			l.add_theme_color_override(&"font_color", GameTheme.TEXT_MUTED)
	EUI.heading(detail, "Their story")
	story_box = EUI.scroll(detail, Vector2(0, STORY_ART_H))
	story_box.name = "NotableStory"
	none_label = _wrapped(EUI.label(right, ""))
	none_label.name = "NoNotables"
	none_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	show(false)

static func _wrapped(l: Label) -> Label:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l

func show(on: bool) -> void:
	_list.visible = on
	detail.visible = on and selected != 0
	none_label.visible = on and selected == 0
	_sig = ""
	_story_sig = ""

func refresh(sim) -> void:
	_sim = sim
	var n = module(sim)
	var now: Array = n.live() if n != null else []
	var old: Array = n.past() if n != null else []
	var by := {}
	var sig := ""
	for r in now + old:
		by[int(r.id)] = r
		sig += "%d:%s:%s|" % [int(r.id), n.name_of(r), n.title_of(r)]
	if not by.has(selected):
		selected = int((now + old)[0].id) if not by.is_empty() else 0
	if (sig != _sig or rows.size() != by.size()) and (_sig == "" or not EUI.held(list_box)):
		_sig = sig
		EUI.clear(list_box)
		rows.clear()
		for r in now:
			_row(n, r)
		if not old.is_empty():
			EUI.heading(list_box, "Others and former")
		for r in old:
			_row(n, r)
	for id in rows:
		(rows[id] as Button).set_pressed_no_signal(id == selected)
	detail.visible = selected != 0
	none_label.visible = selected == 0
	if selected == 0:
		none_label.text = NOBODY if n != null else NO_CHARTER
		return
	_fill(n, by[selected])

func _row(n, r: Dictionary) -> void:
	var h := EUI.hbox(list_box, 3)
	EconArt.tex_rect(h, EconArt.cameo(EconArt.name_seed(n.name_of(r)), -1), EconArt.CAMEO)
	var b := EUI.button(h, "%s\n%s" % [n.name_of(r), n.title_of(r)], 24)
	b.name = "Notable_%d" % int(r.id)
	b.toggle_mode = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.tooltip_text = b.text
	var id := int(r.id)
	b.pressed.connect(func():
		selected = id
		refresh(_sim))
	rows[id] = b

func _fill(n, r: Dictionary) -> void:
	var who: String = n.name_of(r)
	face.texture = EconArt.portrait(EconArt.name_seed(who), -1)
	_put(name_label, who)
	_put(title_label, n.title_of(r))
	_put(family_label, "Family %d" % int(r.cr))
	var cur := {"currency": {"symbol": n.econ().currency.symbol()}}
	var ws: Array = r.ws
	_put(worth_label, "%s %s, at most %s" % ["Family worth when they died" if int(r.st) == n.St.DEAD else "Family worth",
		EUI.money_short(cur, int(r.w)), EUI.money_short(cur, int(r.pk))])
	worth_label.tooltip_text = "The family's buildings at today's prices, and their own share of a company they own"
	worth_label.mouse_filter = Control.MOUSE_FILTER_PASS
	if int(r.st) != n.St.DEAD and not ws.is_empty() and int(ws[ws.size() - 1]) != int(r.w):
		ws = ws + [int(r.w)]                   # the line ends at today's worth, the number written above it
	chart.visible = ws.size() >= 2             # one sample is no line yet
	if chart.visible:
		chart.set_data([ws], [EconChart.LINE_BRASS], {"fill": true, "fmt": func(v): return EUI.money_short(cur, int(v))})
	var sig := str(r.id) + str(r.ev)
	if sig == _story_sig:
		return
	_story_sig = sig
	EUI.clear(story_box)
	for line in n.story(r):
		var l := _wrapped(EUI.label(story_box, "%s: %s" % [EUI.day_short(int(line[0])), String(line[1])]))
		l.tooltip_text = EUI.day_text(int(line[0]))
		l.mouse_filter = Control.MOUSE_FILTER_PASS

static func _put(l: Label, t: String) -> void:
	if l.text != t:
		l.text = t
