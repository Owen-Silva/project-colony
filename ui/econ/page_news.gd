extends "res://ui/econ/econ_page.gd"
## News page (lane econui): the economy's headline feed, newest first. Each row: when, a red tag on big
## stories (EUI.is_big), the headline (EUI.news_text), the cause in words, and the size of the move, coloured.
## A row of carved toggle buttons filters by group (All / Prices / Jobs / Business / Money / Government).
## Read-only: no commands. Rows are rebuilt only in update() or on a filter change (never per frame).

const WholeRows = preload("res://ui/whole_rows.gd")

const FILTERS := ["All", "Prices", "Jobs", "Business", "Money", "Government"]
const LIST_H := 196          # art px of the scrolling feed

## Filter group per news kind (index into FILTERS; 0 = only under All).
const GROUP_OF := {
	DE.NewsKind.PRICE_MOVE: 1, DE.NewsKind.INFLATION: 1, DE.NewsKind.DEFLATION: 1, DE.NewsKind.SHOCK: 1, DE.NewsKind.FOOD_LOW: 1,
	DE.NewsKind.WAGE_MOVE: 2, DE.NewsKind.HIRE: 2, DE.NewsKind.LAYOFF: 2, DE.NewsKind.MIGRATION: 2,
	DE.NewsKind.FIRM_OPEN: 3, DE.NewsKind.FIRM_EXPAND: 3, DE.NewsKind.FIRM_MOTHBALL: 3, DE.NewsKind.FIRM_DISTRESS: 3, DE.NewsKind.FIRM_BANKRUPT: 3, DE.NewsKind.NOTABLE: 3,
	DE.NewsKind.RATE_CHANGE: 4, DE.NewsKind.RECESSION: 4, DE.NewsKind.RECOVERY: 4, DE.NewsKind.FIN_CRISIS: 4, DE.NewsKind.LISTING: 4, DE.NewsKind.STOCK_MOVE: 4,
	DE.NewsKind.CONTROL_STAKE: 4, DE.NewsKind.EXCHANGE_OPEN: 4,
	DE.NewsKind.CHARTER: 5, DE.NewsKind.TAX_CHANGE: 5, DE.NewsKind.POLICY_CHANGE: 5, DE.NewsKind.CONTRACT_POSTED: 5, DE.NewsKind.CONTRACT_AWARDED: 5,
	DE.NewsKind.CONTRACT_DONE: 5, DE.NewsKind.CONTRACT_FAILED: 5, DE.NewsKind.PRIVATIZED: 5, DE.NewsKind.NATIONALIZED: 5, DE.NewsKind.OFFICIAL_HIRED: 5,
	DE.NewsKind.OFFICIAL_FIRED: 5, DE.NewsKind.OFFICIAL_DECISION: 5, DE.NewsKind.OFFICIAL_CAUGHT: 5, DE.NewsKind.INVESTIGATION: 5,
}
## Kinds where a rise is bad news for most people (prices); RATE/TAX are neutral (brass).
const UP_BAD := [DE.NewsKind.PRICE_MOVE, DE.NewsKind.INFLATION]
const NEUTRAL := [DE.NewsKind.RATE_CHANGE, DE.NewsKind.TAX_CHANGE]
const FOOTER := "Newest first. Hover a story for the full line. Stories with the red BIG tag also pop up while this screen is closed."

var filter := 0
var filter_buttons: Array = []
var count_label: Label
var list: VBoxContainer
var head: HBoxContainer
var shown := 0               # rows in the list after the last rebuild (tests / screenshots)

func short_lists() -> Array:
	return [[list, 0, LIST_H]]

func build() -> void:
	var top := EUI.hbox(self, 3)
	EUI.heading(top, "News")
	EUI.note(top, "show:")
	for i in FILTERS.size():
		var b := EUI.button(top, String(FILTERS[i]), 15)
		b.name = "Filter_" + String(FILTERS[i])
		b.toggle_mode = true
		b.tooltip_text = _filter_tip(i)
		var fi := i
		b.pressed.connect(func(): set_filter(fi))
		filter_buttons.append(b)
	EUI.spacer(top)
	count_label = EUI.note(top, "")

	head = EUI.hbox(self, 4)
	_head_cell(head, "When", 92)
	_head_cell(head, "", 24)
	var story := _head_cell(head, "Story", 60)
	story.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_head_cell(head, "Why", 112)
	_head_cell(head, "Size", 44, true)

	list = EUI.scroll(self, Vector2(0, LIST_H))
	GameTheme.set_sep(list, 3)
	WholeRows.watch(list)
	EUI.note(self, FOOTER)
	_mark_filters()

func _head_cell(parent: Control, text: String, w: int, right := false) -> Label:
	var l := EUI.cell(parent, text, w, right)
	l.add_theme_color_override(&"font_color", EUI.MUTED)
	return l

func update(s: Dictionary) -> void:
	_rebuild(s)

## Pick a filter group (0 = All) and rebuild the rows from the current snapshot.
func set_filter(i: int) -> void:
	filter = clampi(i, 0, FILTERS.size() - 1)
	_mark_filters()
	_rebuild(snap)
	refit()

func phone_tables() -> Array:
	return [{"rows": list.get_children().filter(func(c): return c is HBoxContainer), "head": head, "line": true,
		"caps": ["**", "*", "=", "=Why", "*"]}]

func _mark_filters() -> void:
	for i in filter_buttons.size():
		(filter_buttons[i] as Button).set_pressed_no_signal(i == filter)

func _filter_tip(i: int) -> String:
	match i:
		1: return "Price moves, inflation and shocks"
		2: return "Wages, hiring, layoffs and migration"
		3: return "Businesses opening, growing, closing"
		4: return "Interest rate, recessions, the exchange"
		5: return "Taxes, policy, contracts and officials"
	return "Every story"

## Items newest first (by seq, then hour), whatever order the snapshot keeps.
static func sorted_items(s: Dictionary) -> Array:
	var n: Dictionary = s.get("news", {})
	var items: Array = []
	for it in n.get("items", []):
		if typeof(it) == TYPE_DICTIONARY:
			items.append(it)
	items.sort_custom(func(a, b):
		if int(a.get("seq", 0)) != int(b.get("seq", 0)):
			return int(a.get("seq", 0)) > int(b.get("seq", 0))
		return int(a.get("h", 0)) > int(b.get("h", 0)))
	return items

static func group_of(it: Dictionary) -> int:
	return int(GROUP_OF.get(int(it.get("kind", -1)), 0))

func _rebuild(s: Dictionary) -> void:
	if list == null:
		return
	EUI.clear(list)
	var items := sorted_items(s)
	var total := items.size()
	shown = 0
	for it in items:
		if filter != 0 and group_of(it) != filter:
			continue
		_row(s, it)
		shown += 1
	if shown == 0:
		var l := EUI.note(list, "No news yet: stories appear as prices, jobs and businesses move." if total == 0
			else "No %s stories right now." % String(FILTERS[filter]).to_lower())
		l.name = "Empty"
	count_label.text = ("%d stories" % total) if filter == 0 else ("%d of %d stories" % [shown, total])

func _row(s: Dictionary, it: Dictionary) -> void:
	var row := EUI.hbox(list, 4)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var text := EUI.news_text(s, it)
	var big := EUI.is_big(it)
	var when := time_text(int(it.get("h", 0)))
	var why := EUI.news_why(it)
	row.tooltip_text = "%s\n%s%s%s" % [text, EUI.day_text(int(it.get("h", 0)) / DE.HOURS_PER_DAY), (". Why: " + why) if why != "" else "",
		("\nBig story: it popped up as a notice." if big else "")]
	var t := EUI.cell(row, when, 92)
	t.add_theme_color_override(&"font_color", EUI.MUTED)
	var tag := EUI.cell(row, "", 24)
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if big:
		_tag_style(tag)
	var story := EUI.cell(row, text, 60)
	story.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var c := EUI.cell(row, why if why != "" else "-", 112)
	c.add_theme_color_override(&"font_color", EUI.MUTED)
	var mag := magnitude(it)
	var m := EUI.cell(row, String(mag[0]), 44, true)
	m.add_theme_color_override(&"font_color", mag[1])

## The red tag the footer names: flat palette fill behind light text, no margins (keeps the 9 px row).
func _tag_style(l: Label) -> void:
	l.text = "BIG"
	var sb := StyleBoxFlat.new()
	sb.bg_color = P.CLOTH_RED[1]
	l.add_theme_stylebox_override(&"normal", sb)
	l.add_theme_color_override(&"font_color", P.UI_TEXT_LIGHT)

## [text, colour] for the size column: the signed move, or jobs for hiring/layoffs.
static func magnitude(it: Dictionary) -> Array:
	var k := int(it.get("kind", -1))
	var mb := EUI.shown_bp(int(it.get("mag_bp", 0)))
	if mb != 0:
		var col: Color = P.BRASS[1] if k in NEUTRAL else EUI.trend_color(mb, not k in UP_BAD)
		return [EUI.pct_signed(mb), col]
	var a := int(it.get("a", 0))
	if a > 0 and k == DE.NewsKind.LAYOFF:
		return ["-%d jobs" % a, EUI.BAD]
	if a > 0 and k == DE.NewsKind.HIRE:
		return ["+%d jobs" % a, EUI.GOOD]
	return ["", P.UI_TEXT]

## Absolute econ hour -> "Year 2, day 5": the one economy calendar (EUI.day_text / day_short, lane fs-fix-econ #8;
## was "Y2 D5"). No hour: the game clock is the one clock.
static func time_text(h: int) -> String:
	return EUI.day_short(h / DE.HOURS_PER_DAY)

## No commands on this page.
func test_actions() -> Array:
	return []
