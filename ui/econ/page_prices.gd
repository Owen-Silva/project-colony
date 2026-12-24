extends "res://ui/econ/econ_page.gd"
## Read-only market prices. Build the buttons once and keep the chart outside the scrolling list.

const Art = preload("res://game/art/econ_art.gd")
const Inventory = preload("res://ui/inventory.gd")
const Overview = preload("res://ui/econ/page_overview.gd")

const WEEK := 7
const COLS := [
	["Good", 128, "Select a good to see its closing prices."],
	["Now", 81, "Market price per unit before retail markup and tax."],
	["7-day avg", 109, "Mean closing price over up to seven completed days."],
	["Trend", 72, "How far today's price is above or below the average."],
	["Sold/day", 71, "Average units sold per day, weighted toward recent days."],
	["Today", 75, "Units sold so far today."],
]

var rows: Array = []
var list: VBoxContainer
var head: HBoxContainer
var avg_header: Label
var chart: EconChart
var chart_title: Label
var note: Label
var selected := 0
var _last_day := -1
var _history: Dictionary = {}

func build() -> void:
	head = _line(self)
	for i in COLS.size():
		var l := _cell(head, i, String(COLS[i][0]))
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.tooltip_text = String(COLS[i][2])
		l.add_theme_color_override(&"font_color", EUI.MUTED)
		if i == 2:
			avg_header = l

	var slot := EUI.spacer(self)
	slot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list = EUI.scroll(slot)
	var scroll := list.get_parent() as ScrollContainer
	scroll.name = "PriceScroll"
	scroll.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	var fit := _fit_rows.bind(slot, scroll)
	slot.resized.connect(fit)
	list.minimum_size_changed.connect(fit)

	chart_title = EUI.label(self, "")
	chart_title.add_theme_color_override(&"font_color", EconChart.LINE_TEAL)
	chart = EconChart.new()
	chart.name = "PriceChart"
	chart.art_size = Vector2i(int(PAGE_SIZE.x), 70)
	add_child(chart)
	note = EUI.note(self, "")
	visibility_changed.connect(func():
		if not is_visible_in_tree():
			_last_day = -1)

func phone_tables() -> Array:
	return [{"rows": rows.map(func(r): return r.button.get_child(0)), "head": head,
		"caps": ["", "**", "Now", avg_header.text, "Trend", "Sold/day", "Today"]}]

## Leave unused height below the list so the chart caption stays put.
## Like the VBox, count gaps only between rows so the last scroll position lines up too.
func _fit_rows(slot: Control, scroll: ScrollContainer) -> void:
	if rows.is_empty():
		return
	if scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED:   # a phone: the page scrolls, the list shows whole
		scroll.offset_bottom = slot.size.y
		return
	var row: Button = rows[0].button
	var gap := list.get_theme_constant(&"separation")
	var pitch := row.get_combined_minimum_size().y + gap
	var count := floori((slot.size.y + gap) / pitch)
	scroll.offset_bottom = maxf(0.0, count * pitch - gap)
	var bar := scroll.get_v_scroll_bar()
	bar.custom_step = pitch
	bar.step = pitch
	bar.value = snappedf(bar.value, pitch)

## Fixed columns keep the header aligned when the scrollbar appears. Leave room for the row marker.
func _line(parent: Control) -> HBoxContainer:
	var h := EUI.hbox(parent, 7)
	GameTheme.set_min(EUI.label(h, ""), Vector2(4, 0))
	return h

func _cell(parent: Control, i: int, txt := "") -> Label:
	var l := EUI.label(parent, txt)
	GameTheme.set_min(l, Vector2(int(COLS[i][1]), 0))
	if i > 0:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return l

func _make_row(g: int) -> Dictionary:
	var b := Button.new()
	b.name = "Price_" + String(DE.GOOD_IDS[g])
	b.theme_type_variation = &"WorldListItem"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.visible = DE.good_shown(g)  # freight: listed while DE.FREIGHT_SHOWN (v023-freightui)
	if g == DE.FREIGHT:
		b.tooltip_text = "Freight is priced per slot (%d crates) on a boat or plane. Its cap and carriers are on the Freight tab." % DE.FREIGHT_SLOT
	GameTheme.set_min(b, Vector2(0, 17))
	list.add_child(b)
	b.pressed.connect(_select.bind(g))
	var h := _line(b)
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var good := EUI.hbox(h, 4)
	GameTheme.set_min(good, Vector2(int(COLS[0][1]), 0))
	Art.tex_rect(good, Inventory.good_icon(DE.res_of(g)), Vector2(13, 13))
	EUI.label(good, EUI.good_name(g))
	var now := _cell(h, 1)
	now.name = "Now"
	var avg := _cell(h, 2)
	avg.name = "Average"
	var trend := EUI.hbox(h, 3)
	GameTheme.set_min(trend, Vector2(int(COLS[3][1]), 0))
	trend.alignment = BoxContainer.ALIGNMENT_END
	var arrow := Overview.Arrow.new()
	trend.add_child(arrow)
	return {"button": b, "now": now, "avg": avg, "arrow": arrow, "trend": EUI.label(trend, ""),
		"rate": _cell(h, 4), "today": _cell(h, 5)}

## charter_init pushes an opening quote. Only completed charter days count as closes.
## ph_head points to the next write. Return the requested tail oldest first, even across slot zero.
static func closes(history: Dictionary, day: int, g: int, limit := DE.PH_DAYS) -> Array:
	var n := mini(mini(day, int(history.get("ph_n", 0))), limit)
	var head := int(history.get("ph_head", 0))
	var out: Array = []
	for i in n:
		var slot := posmod(head - n + i, DE.PH_DAYS)
		out.append(int(history.ph[slot * DE.G + g]))
	return out

## val_d is household spending by class. There is no per-good history of value and volume
## to weight sales by, so each daily close has equal weight. Keep fractional mills for the trend.
static func average(prices: Array) -> float:
	var total := 0
	for price in prices:
		total += int(price)
	return float(total) / prices.size() if not prices.is_empty() else 0.0

static func trend_bp(now: int, avg: float) -> int:
	return roundi((now - avg) * DE.BP / avg) if avg > 0.0 else 0

func update(s: Dictionary) -> void:
	if rows.is_empty():
		for g in DE.G:
			rows.append(_make_row(g))
	var day := int(s.get("day", 0))
	if day != _last_day:
		_last_day = day
		_history = screen.source.price_history()
		_update_prices(s.market, day)
		_select(selected)

	# Only this counter changes between closes. Update it in place on the host's hourly snapshot.
	var sold: PackedInt64Array = screen.source.sold_today()
	for g in DE.G:
		rows[g].today.text = EUI.num(sold[g]) if g < sold.size() else "-"

func _update_prices(market: Dictionary, day: int) -> void:
	var n := mini(WEEK, mini(day, int(_history.get("ph_n", 0))))
	avg_header.text = "7-day avg" + (" (%s)" % _days(n) if n > 0 and n < WEEK else "")
	if n == 0:
		note.text = "Closing prices appear after the first day."
	elif n == 1:
		note.text = "The average uses the first day's closing price."
	else:
		note.text = "The average uses the last %d daily closing prices." % n
	for g in DE.G:
		var now := int(market.price[g])
		var avg := average(closes(_history, day, g, WEEK))
		var bp := EUI.shown_bp(trend_bp(now, avg))
		var color := EUI.trend_color(bp, false)  # Like News, a price rise costs buyers more.
		var r: Dictionary = rows[g]
		r.now.text = money(now)
		r.avg.text = money(int(avg)) if n > 0 else "-"
		r.rate.text = EUI.num(int(market.sales_ema[g]))
		r.arrow.set_dir(signi(bp), color)
		r.arrow.visible = bp != 0
		r.trend.text = _trend_text(bp) if n > 0 else "-"
		r.trend.add_theme_color_override(&"font_color", color)

static func _days(n: int) -> String:
	return "1 day" if n == 1 else "%d days" % n

static func _trend_text(bp: int) -> String:
	if EUI.shown_bp(bp) == 0:
		return "steady"
	return EUI.pct(absi(bp))

func _select(g: int) -> void:
	rows[selected].button.set_pressed_no_signal(false)
	selected = g
	rows[g].button.set_pressed_no_signal(true)
	var series := closes(_history, int(snap.day), g)
	chart_title.text = "%s  |  Closing prices  |  %s" % [EUI.good_name(g), _days(series.size())]
	chart.set_data([series], [EconChart.LINE_TEAL], {"fill": true, "fmt": money, "x_label": _chart_day})

## A flat series may reuse the same chart for many days. Read the date at hover time.
func _chart_day(i: int) -> String:
	var d := int(snap.day) - int(chart.series[0].size()) + i
	return EUI.day_text(d)

func test_actions() -> Array:
	return [{"name": "select a good sends nothing", "scenario": "boom",
		"do": func(): rows[1].button.pressed.emit(), "expect": []}]
