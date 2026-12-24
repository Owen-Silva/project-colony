extends "res://ui/econ/econ_page.gd"
## "Exchange" page (lane econui). Before the exchange exists: a "No stock exchange yet" card with each build
## condition as a bar (it is built automatically, at no cost). Once open: a scrolling ticker tape (SYM price
## +x.x%, green/red; it moves ONLY while this page is visible), the colony index chart, the stock list (symbol,
## name, price, day change, market cap, P/E, dividend, treasury stake) and the selected company: price chart,
## fundamentals, the treasury's stake with its 10 / 25 / 50 % badges, a share stepper (100s) with Buy / Sell,
## and with control (>= 50 %) the directives. While a Sovereign fund manager is in office the trade lever is
## theirs: the page says so; a trade still goes through (the host toasts the overrule, the manager stays on).
## Built once; update(snap) rewrites texts in place (rows are rebuilt only when the listed set changes).
## Lane civs-d1: once we have met a civilization, three buttons over the list switch it between our own companies,
## the companies abroad (prices in OUR money; the same card buys and sells them, a quarter of each at most) and the
## foreign currencies (whose money, what one is worth in ours, where it is heading). Never shown before that.
## Reads: exch.foreign[] (sim/econ/civ_money.gd), fx.rates[], exch {open, stocks[], index_hist[], ready | progress, index, index_chg_bp}, stocks[] {fid, sym, name,
## price, prev, chg_bp, shares, gov_shares | gov_pct, cap, eps, div_bp, hist[], directive}, firms.kind,
## ind.treasury, officials (fund role) and the currency.

const Art = preload("res://game/art/econ_art.gd")

const EconPhone = preload("res://ui/econ/econ_phone.gd")

const LIST_W := 316
const DETAIL_W := 288
const INNER_W := DETAIL_W - 14         # card content width (ResourceBar margins 7 + 7)
const IDX_H := 40
const LIST_H := 175
const ROW_H := 14
const CHART_H := 36
const CHART_LEAST := 26            # its two price labels stand one above the other
const SHARE_STEP := 100
const PAYOUT_DEFAULT := 4000
const JOBS_DEFAULT := 20
## List columns: [header, art width, right-aligned].
const COLS := [["Sym", 24, false], ["Company", 78, false], ["Price", 38, true], ["Day", 32, true],
	["Cap", 34, true], ["P/E", 24, true], ["Div", 24, true], ["Gov", 26, true]]
const TABS := [["home", "Our companies"], ["abroad", "Companies abroad"], ["money", "Currencies"]]
const TABS_H := 24                     # what the button row takes from the list
const ABROAD_COLS := [["Sym", 28, false], ["Company", 108, false], ["Price", 38, true], ["Day", 32, true],
	["Div", 28, true], ["Ours", 34, true]]
const MONEY_COLS := [["Sym", 24, false], ["Money", 64, false], ["Whose", 78, false], ["Worth", 38, true],
	["Heading", 66, true]]
const STEADY_BP := 50                  # a rate within half a percent of its target is steady
const BADGE_TEXT := ["10% Dividends", "25% Large", "50% Control"]
const BADGE_TIP := ["Any stake pays the treasury its share of the dividends.",
	"A quarter of the company: a bigger share of the dividends, no extra say.",
	"50% stake: control. You can set the payout, a jobs floor and how it expands."]
## Directives (exchange.set_directive: d = {"kind": firms.DIR_IDS entry, "arg": int}).
const DIR_WORDS := {"none": "Board's own plan", "expand": "Expand whenever it can", "full_output": "Full output",
	"jobs": "Keep jobs", "payout": "Payout"}

var closed_box: VBoxContainer
var ready_box: VBoxContainer
var ready_rows := {}            # condition key -> {"icon", "bar", "val"}
var open_box: VBoxContainer
var tape: Tape
var idx_value: Label
var idx_chg: Label
var idx_note: Label
var idx_chart
var list: VBoxContainer
var rows := {}                  # fid -> {"btn": Button, "cells": [Label]}
var _row_fids: Array = []
var _by_fid := {}               # fid -> stock dict (current snapshot)
var sel_fid := -1
var tab_row: HBoxContainer
var tab_btns := {}              # tab id -> Button
var tab := "home"
var home_box: VBoxContainer
var abroad_box: VBoxContainer
var money_box: VBoxContainer
var abroad_list: VBoxContainer
var money_list: VBoxContainer
var heads := {}                 # list -> its header row
var abroad_rows := {}           # fid -> {"btn", "cells"}
var money_rows := {}            # currency id -> {"btn", "cells"}
var badge_row: HBoxContainer
var d_abroad: VBoxContainer
var d_whose: Label
var d_quarter: Label
var d_limit: Label

var d_sym: Label
var d_name: Label
var d_sector: Label
var d_price: Label
var d_arrow: TextureRect
var d_chg: Label
var d_note: Label
var d_chart
var fund := {}                  # fundamentals key -> value Label
var d_stake: Label
var d_ctrl: Label
var d_stake_bar: TextureRect
var badge_icons: Array = []
var share_step
var buy_btn: Button
var sell_btn: Button
var d_hint: Label
var d_lock: Label
var dir_box: VBoxContainer
var payout_step
var payout_btn: Button
var jobs_step
var jobs_btn: Button
var dir_btns := {}              # kind -> Button (none / expand / full_output)
var no_ctrl: Label
var _w := LIST_W                # art px of the market column (more where it stands alone: widen)

func build() -> void:
	closed_box = EUI.vbox(self, 4)
	closed_box.name = "Closed"
	closed_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	closed_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_build_closed()
	open_box = EUI.vbox(self, 3)
	open_box.name = "Open"
	open_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tape = Tape.new()
	tape.name = "Tape"
	open_box.add_child(tape)
	var body := EUI.hbox(open_box, 4)
	_build_market(body)
	_build_detail(body)
	open_box.visible = false

func _build_closed() -> void:
	var wrap := EUI.hbox(closed_box, 0)
	wrap.alignment = BoxContainer.ALIGNMENT_CENTER
	var c := EUI.card(wrap, Vector2(372, 0))
	GameTheme.set_sep(c, 4)
	var top := EUI.hbox(c, 6)
	Art.tex_rect(top, Art.hall(), Vector2(32, 24))
	var tv := EUI.vbox(top, 1)
	EUI.heading(tv, "No stock exchange yet")
	EUI.label(tv, "It is built for you, at no cost, once the economy is big enough.")
	EUI.note(tv, "Then companies list shares, and the treasury can buy stakes.")
	ready_box = EUI.vbox(c, 2)

func _build_market(body: HBoxContainer) -> void:
	var col := EUI.vbox(body, 3)
	GameTheme.set_min(col, Vector2(LIST_W, 0))
	var ih := EUI.hbox(col, 4)
	EUI.heading(ih, "Colony index")
	idx_value = EUI.label(ih, "")
	idx_chg = EUI.label(ih, "")
	EUI.spacer(ih)
	idx_note = EUI.note(ih, "")
	idx_chart = EconChart.new()
	idx_chart.name = "IndexChart"
	idx_chart.art_size = Vector2i(LIST_W, IDX_H)
	col.add_child(idx_chart)
	tab_row = EUI.hbox(col, 3)
	tab_row.name = "Tabs"
	for t in TABS:
		var b := EUI.button(tab_row, String(t[1]))
		b.name = "Tab_" + String(t[0])
		b.toggle_mode = true
		b.pressed.connect(_show_tab.bind(String(t[0])))
		tab_btns[t[0]] = b
	tab_row.visible = false
	home_box = EUI.vbox(col, 3)
	list = _table(home_box, COLS, LIST_H)
	list.name = "Stocks"
	abroad_box = EUI.vbox(col, 3)
	abroad_list = _table(abroad_box, ABROAD_COLS, LIST_H - TABS_H)
	abroad_list.name = "Abroad"
	money_box = EUI.vbox(col, 3)
	money_list = _table(money_box, MONEY_COLS, LIST_H - TABS_H)
	money_list.name = "Currencies"
	_show_tab("home")

func phone_tables() -> Array:
	var out: Array = []
	for row in [[list, rows, COLS], [abroad_list, abroad_rows, ABROAD_COLS], [money_list, money_rows, MONEY_COLS]]:
		var caps: Array = ["", "*", "**"]
		for c in (row[2] as Array).slice(2):
			caps.append(("=" if String(c[0]) == "Whose" else "") + String(c[0]))
		out.append({"rows": (row[1] as Dictionary).values().map(func(r): return r.btn.get_child(0)), "head": heads[row[0]], "caps": caps})
	return out

func short_lists() -> Array:
	return [[list, LIST_W, LIST_H - (TABS_H if tab_row.visible else 0)], [abroad_list, LIST_W, LIST_H - TABS_H], [money_list, LIST_W, LIST_H - TABS_H]]

## One column (1024x768): the index, the tables and the price chart take the whole width, the table columns in proportion.
func widen(w: int) -> void:
	w = maxi(w, LIST_W)
	if w == _w:
		return
	_w = w
	idx_chart.art_size.x = w
	d_chart.art_size.x = INNER_W if w == LIST_W else w - DETAIL_W + INNER_W
	for ch in [idx_chart, d_chart]:
		if ch._tex != null:
			ch._redraw()
	for table in [[list, rows, COLS], [abroad_list, abroad_rows, ABROAD_COLS], [money_list, money_rows, MONEY_COLS]]:
		_col_widths(EconPhone.parts(heads[table[0]]).get_children().slice(1), table[2])      # the first child is the pad
		for r in (table[1] as Dictionary).values():
			_col_widths(r.cells, table[2])

func _col_widths(cells: Array, cols: Array) -> void:
	for i in cols.size():
		GameTheme.set_min(cells[i], Vector2(int(cols[i][1]) * _w / LIST_W, 0))

## The lists first; then the company card closes up its rows, and one that is still too tall gives up chart height.
func fit_short() -> void:
	super()
	GameTheme.set_sep(d_chart.get_parent(), 1 if short > 0 else 2)
	d_chart.art_size = Vector2i(INNER_W, CHART_H)
	d_chart.art_size = Vector2i(INNER_W, maxi(CHART_H - over(), CHART_LEAST))

## A column header and the scrolling list under it; returns the list.
func _table(box: VBoxContainer, cols: Array, art_h: int) -> VBoxContainer:
	var hdr := EUI.hbox(box, 2)
	_pad(hdr, 9)
	for c in cols:
		var l := EUI.cell(hdr, String(c[0]), int(c[1]), bool(c[2]))
		l.add_theme_color_override(&"font_color", EUI.MUTED)
	var into := EUI.scroll(box, Vector2(LIST_W, art_h))
	heads[into] = hdr
	return into

func _show_tab(id: String) -> void:
	tab = id
	for k in tab_btns:
		(tab_btns[k] as Button).set_pressed_no_signal(k == id)
	home_box.visible = id == "home"
	abroad_box.visible = id == "abroad"
	money_box.visible = id == "money"

func _build_detail(body: HBoxContainer) -> void:
	var dc := EUI.card(body, Vector2(DETAIL_W, 0))
	(dc.get_parent() as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	(dc.get_parent() as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(dc, 2)
	var t := EUI.hbox(dc, 4)
	d_sym = EUI.heading(t, "")
	d_name = EUI.cell(t, "", 150)
	EUI.spacer(t)
	d_sector = EUI.note(t, "")
	var pr := EUI.hbox(dc, 3)
	d_price = EUI.label(pr, "")
	GameTheme.set_font(d_price, 2)
	d_arrow = Art.tex_rect(pr, null, Vector2(5, 3))
	d_chg = EUI.label(pr, "")
	EUI.spacer(pr)
	d_note = EUI.note(pr, "per share, today")
	d_chart = EconChart.new()
	d_chart.name = "PriceChart"
	d_chart.art_size = Vector2i(INNER_W, CHART_H)
	dc.add_child(d_chart)
	var g := EUI.grid(dc, 6, 1)
	for k in ["Market cap", "Shares", "Dividend", "Earnings/sh", "P/E", "Last close"]:
		EUI.note(g, k if k in ["Market cap", "Earnings/sh"] else "  " + k)
		fund[k] = EUI.cell(g, "", 34, true)
	var sr := EUI.hbox(dc, 4)
	d_stake = EUI.label(sr, "")
	EUI.spacer(sr)
	d_ctrl = EUI.label(sr, "")
	d_stake_bar = Art.tex_rect(dc, null, Vector2(INNER_W, 8))
	var br := EUI.hbox(dc, 8)
	badge_row = br
	for i in 3:
		var bh := EUI.hbox(br, 2)
		bh.mouse_filter = Control.MOUSE_FILTER_PASS
		bh.tooltip_text = BADGE_TIP[i]
		badge_icons.append(Art.tex_rect(bh, null, Vector2(9, 9)))
		EUI.label(bh, BADGE_TEXT[i])
	var tr := EUI.hbox(dc, 3)
	share_step = EconStepper.new()
	share_step.name = "Shares"
	share_step.set_plaque_width(36)
	share_step.setup(SHARE_STEP, SHARE_STEP, SHARE_STEP, 10000, func(v): return EUI.num(v))
	share_step.changed.connect(func(_v): _trade_state())
	tr.add_child(share_step)
	buy_btn = EUI.button(tr, "Buy")
	buy_btn.name = "Buy"
	buy_btn.pressed.connect(_buy)
	sell_btn = EUI.button(tr, "Sell")
	sell_btn.name = "Sell"
	sell_btn.pressed.connect(_sell)
	d_hint = EUI.cell(dc, "", INNER_W)
	d_lock = EUI.cell(dc, "", INNER_W)
	d_lock.add_theme_color_override(&"font_color", EUI.BAD)
	dir_box = EUI.vbox(dc, 2)
	dir_box.name = "Directives"
	var r1 := EUI.hbox(dir_box, 3)
	EUI.cell(r1, "Payout", 50)
	payout_step = EconStepper.new()
	payout_step.name = "Payout"
	payout_step.set_plaque_width(30)
	payout_step.setup(PAYOUT_DEFAULT, 500, 0, 10000, func(v): return EUI.pct(v))
	r1.add_child(payout_step)
	payout_btn = EUI.button(r1, "Set payout")
	payout_btn.name = "SetPayout"
	payout_btn.tooltip_text = "Share of each quarter's profit paid out as dividends (the treasury gets its part)."
	payout_btn.pressed.connect(func(): _directive("payout", int(payout_step.value)))
	var r2 := EUI.hbox(dir_box, 3)
	EUI.cell(r2, "Jobs floor", 50)
	jobs_step = EconStepper.new()
	jobs_step.name = "Jobs"
	jobs_step.set_plaque_width(30)
	jobs_step.setup(JOBS_DEFAULT, 5, 0, 5000, func(v): return EUI.num(v))
	r2.add_child(jobs_step)
	jobs_btn = EUI.button(r2, "Keep jobs")
	jobs_btn.name = "SetJobs"
	jobs_btn.tooltip_text = "A jobs programme: the company keeps at least this many workers, even at a loss."
	jobs_btn.pressed.connect(func(): _directive("jobs", int(jobs_step.value)))
	var r3 := EUI.hbox(dir_box, 3)
	for k in ["none", "expand", "full_output"]:
		var b := EUI.button(r3, {"none": "Board's plan", "expand": "Expand", "full_output": "Full output"}[k])
		b.name = "Dir_" + k
		b.toggle_mode = true
		b.tooltip_text = {"none": "Let the board run the company its own way again.",
			"expand": "Expand whenever financing allows, even below the usual return.",
			"full_output": "Produce at full capacity whatever the price: a supply guarantee."}[k]
		var kk: String = k
		b.pressed.connect(func(): _directive(kk, 0))
		dir_btns[k] = b
	no_ctrl = EUI.cell(dc, "", INNER_W)
	no_ctrl.add_theme_color_override(&"font_color", EUI.MUTED)
	d_abroad = EUI.vbox(dc, 1)
	d_abroad.name = "AbroadNotes"
	d_whose = EUI.cell(d_abroad, "", INNER_W)
	d_quarter = EUI.cell(d_abroad, "", INNER_W)
	d_limit = EUI.cell(d_abroad, "", INNER_W)
	d_limit.add_theme_color_override(&"font_color", EUI.MUTED)
	d_abroad.visible = false

static func _pad(parent: Control, art_w: int) -> void:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(c, Vector2(art_w, 0))
	parent.add_child(c)

# --- Update -------------------------------------------------------------------------------------------------

func update(s: Dictionary) -> void:
	var ex: Dictionary = s.get("exch", {})
	var on := bool(ex.get("open", false))
	closed_box.visible = not on
	open_box.visible = on
	if not on:
		_update_closed(ex)
		return
	var stocks: Array = ex.get("stocks", [])
	_by_fid.clear()
	for st in stocks:
		_by_fid[int(st.get("fid", -1))] = st
	var abroad: Array = []
	for r in ex.get("foreign", []):
		if r.has("fid"):
			abroad.append(_abroad_stock(r))
			_by_fid[int(r.fid)] = abroad[-1]
	abroad.sort_custom(func(a, b): return int(a.fid) < int(b.fid))
	var rates: Array = []
	for r in (s.get("fx", {}) as Dictionary).get("rates", []):
		if r.has("owner"):
			rates.append(r)
	_update_index(ex, stocks.size())
	_update_list(stocks)
	_update_tabs(abroad, rates)
	tape.set_items(_tape_items(stocks + abroad))
	if not _by_fid.has(sel_fid):
		sel_fid = _default_pick(stocks if not stocks.is_empty() else abroad)
		_reset_steppers()
	_show_detail()

## Build conditions from exch.ready (fake) or exch.progress (L5): [key, label, have, need, text].
func _conditions(ex: Dictionary) -> Array:
	var r: Dictionary = ex.get("ready", ex.get("progress", {}))
	var out: Array = []
	if r.has("firms_need"):
		out.append(["firms", "Private companies", int(r.firms), int(r.firms_need), "%s / %s" % [EUI.num(int(r.firms)), EUI.num(int(r.firms_need))]])
	if r.has("pop_need"):
		out.append(["pop", "Population", int(r.pop), int(r.pop_need), "%s / %s" % [EUI.num(int(r.pop)), EUI.num(int(r.pop_need))]])
	if r.has("eligible_need"):
		out.append(["eligible", "Companies fit to list", int(r.eligible), int(r.eligible_need), "%d / %d" % [int(r.eligible), int(r.eligible_need)]])
	if r.has("years_need"):
		out.append(["years", "Years since charter", int(r.years), int(r.years_need), "%d / %d" % [int(r.years), int(r.years_need)]])
	elif r.has("days_need"):
		out.append(["days", "Days since charter", int(r.days), int(r.days_need), "%s / %s" % [EUI.num(int(r.days)), EUI.num(int(r.days_need))]])
	if r.has("gdp_need"):
		out.append(["gdp", "Yearly output", int(r.gdp), int(r.gdp_need), "%s / %s" % [EUI.money_short({}, int(r.gdp)), money_short(int(r.gdp_need))]])   # G8: the currency once
	if r.has("loans"):
		var ok := int(r.loans) > 0
		out.append(["loans", "Banks lending to firms", 1 if ok else 0, 1, "yes" if ok else "not yet"])
	return out

func _update_closed(ex: Dictionary) -> void:
	var conds := _conditions(ex)
	var keys: Array = []
	for c in conds:
		keys.append(c[0])
	if keys != ready_rows.keys():
		EUI.clear(ready_box)
		ready_rows.clear()
		for c in conds:
			var h := EUI.hbox(ready_box, 4)
			var ic := Art.tex_rect(h, null, Vector2(7, 6))
			EUI.cell(h, String(c[1]), 120)
			var b := EUI.bar(h, 120)
			var v := EUI.cell(h, "", 110, true)
			v.size_flags_horizontal = Control.SIZE_EXPAND_FILL   # lane v021-govfix G8: the card's spare width, never a trim
			v.mouse_filter = Control.MOUSE_FILTER_PASS
			ready_rows[c[0]] = {"icon": ic, "bar": b, "val": v}
	var met := 0
	for c in conds:
		var row: Dictionary = ready_rows[c[0]]
		var ok: bool = int(c[2]) >= int(c[3])
		met += 1 if ok else 0
		(row.icon as TextureRect).texture = Art.check(ok)
		(row.bar as ProgressBar).max_value = maxi(1, int(c[3]))
		(row.bar as ProgressBar).value = clampi(int(c[2]), 0, maxi(1, int(c[3])))
		(row.val as Label).text = String(c[4])
		(row.val as Label).tooltip_text = "%s: %s" % [String(c[1]), String(c[4])]
		(row.val as Label).add_theme_color_override(&"font_color", EUI.GOOD if ok else P.UI_TEXT)
	if conds.is_empty():
		EUI.clear(ready_box)
		ready_rows.clear()
		EUI.note(ready_box, "The exchange's conditions are not known yet.")
		ready_rows["_none"] = {}

func _update_index(ex: Dictionary, n: int) -> void:
	var ih: Array = ex.get("index_hist", [])
	var v := int(ex.get("index", ih[ih.size() - 1] if not ih.is_empty() else 10000))
	var chg := 0
	if ex.has("index_chg_bp"):
		chg = int(ex.index_chg_bp)
	elif ih.size() >= 2:
		chg = (int(ih[ih.size() - 1]) - int(ih[ih.size() - 2])) * 10000 / maxi(1, int(ih[ih.size() - 2]))
	idx_value.text = EUI.index_text(v)
	chg = EUI.shown_bp(chg)
	idx_chg.text = (EUI.pct_signed(chg) if chg != 0 else "no change") + " today"
	idx_chg.add_theme_color_override(&"font_color", EUI.trend_color(chg))
	idx_note.text = "%d listed" % n
	var series: Array = ih if ih.size() >= 2 else [v, v]
	var up: bool = int(series[series.size() - 1]) >= int(series[0])
	idx_chart.set_data([series], [EconChart.LINE_GREEN if up else EconChart.LINE_RED],
		{"fill": true, "fmt": func(x): return EUI.index_text(int(x)), "x_label": _days_ago.bind(series.size())})

static func _days_ago(i: int, n: int) -> String:
	var d := n - 1 - i
	return "today" if d == 0 else ("%d day%s ago" % [d, "" if d == 1 else "s"])

func _update_list(stocks: Array) -> void:
	var fids: Array = []
	for st in stocks:
		fids.append(int(st.get("fid", -1)))
	if fids != _row_fids:
		EUI.clear(list)
		rows.clear()
		for fid in fids:
			rows[fid] = _make_row(int(fid))
		_row_fids = fids
	for st in stocks:
		var row: Dictionary = rows[int(st.get("fid", -1))]
		var cells: Array = row.cells
		var chg := int(st.get("chg_bp", 0))
		var bp := _stake_bp(st)
		(cells[0] as Label).text = String(st.get("sym", ""))
		(cells[1] as Label).text = String(st.get("name", ""))
		(cells[2] as Label).text = _amt(int(st.get("price", 0)))
		chg = EUI.shown_bp(chg)
		(cells[3] as Label).text = EUI.pct_signed(chg)
		(cells[3] as Label).add_theme_color_override(&"font_color", EUI.trend_color(chg))
		(cells[4] as Label).text = _amt(_cap(st))
		(cells[5] as Label).text = _pe(st)
		(cells[6] as Label).text = EUI.pct((int(st.div_bp) + 50) / 100 * 100) if st.has("div_bp") else "-"   # whole % fits the cell; the panel shows one decimal
		(cells[7] as Label).text = EUI.pct(bp)     # 0% = the treasury holds none (known, so not "-")
		(cells[7] as Label).add_theme_color_override(&"font_color", EUI.GOOD if bp >= 5000 else P.UI_TEXT)
		(row.btn as Button).tooltip_text = "%s (%s): %s a share, %s today" % [String(st.get("name", "")),
			String(st.get("sym", "")), money(int(st.get("price", 0))), EUI.pct_signed(chg)]

## A company abroad as a stock row like ours: every amount in our money (exchange.snapshot_part).
static func _abroad_stock(r: Dictionary) -> Dictionary:
	var hist: Array = r.get("hist", [])
	var price := int(r.get("price_ours", 0))
	var prev := int(hist[hist.size() - 2]) if hist.size() >= 2 else price
	var n := maxi(1, int(r.shares))
	var out := {"fid": int(r.fid), "abroad": true, "sym": String(r.sym), "name": String(r.name), "price": price,
		"prev": prev, "chg_bp": (price - prev) * 10000 / maxi(1, prev), "shares": int(r.shares),
		"gov_shares": int(r.gov_shares), "cap": price * int(r.shares), "hist": hist, "sector": int(r.sector),
		"div_bp": int(r.dv) * 4 * 10000 / maxi(1, int(r.price)), "eps": 0, "ask": int(r.ask), "bid": int(r.bid),
		"left": int(r.get("left", 0)), "owner": String(r.owner), "cur": String(r.cur),
		"cur_name": String(r.get("cur_name", "")), "lq": int(r.lq) * price / maxi(1, int(r.price))}
	out["eps"] = int(out.lq) * 4 / n
	return out

func _update_tabs(abroad: Array, rates: Array) -> void:
	var on := not abroad.is_empty() or not rates.is_empty()
	if on != tab_row.visible:
		tab_row.visible = on
		GameTheme.set_min(list.get_parent() as Control, Vector2(LIST_W, LIST_H - (TABS_H if on else 0)))
	if not on:
		if tab != "home":
			_show_tab("home")
		return
	var fids: Array = abroad.map(func(a): return a.fid)
	if fids != abroad_rows.keys():
		EUI.clear(abroad_list)
		abroad_rows.clear()
		for a in abroad:
			abroad_rows[a.fid] = _make_row(int(a.fid), abroad_list, ABROAD_COLS)
	for a in abroad:
		var row: Dictionary = abroad_rows[a.fid]
		var txt := [a.sym, a.name, _amt(a.price), EUI.pct_signed(a.chg_bp), EUI.pct((int(a.div_bp) + 50) / 100 * 100), EUI.pct(_stake_bp(a))]
		for i in txt.size():
			(row.cells[i] as Label).text = String(txt[i])
		(row.cells[3] as Label).add_theme_color_override(&"font_color", EUI.trend_color(EUI.shown_bp(int(a.chg_bp))))
		(row.btn as Button).tooltip_text = "%s, a company of %s: %s a share" % [a.name, a.owner, money(a.price)]
	var ids: Array = rates.map(func(r): return r.id)
	if ids != money_rows.keys():
		EUI.clear(money_list)
		money_rows.clear()
		for id in ids:
			var made := _make_row(-1, money_list, MONEY_COLS)
			(made.btn as Button).name = "Money_" + String(id).replace(":", "_")
			(made.btn as Button).pressed.connect(_pick_money.bind(String(id)))
			money_rows[id] = made
	for r in rates:
		var row: Dictionary = money_rows[r.id]
		var head := _heading(r)
		var txt := [r.symbol, r.name, r.owner, rate_text(int(r.rate_bp)), head]
		for i in txt.size():
			(row.cells[i] as Label).text = String(txt[i])
		(row.cells[4] as Label).add_theme_color_override(&"font_color",
			EUI.trend_color(1 if head == "rising" else (-1 if head == "falling" else 0)))
		(row.btn as Button).disabled = not abroad.any(func(a): return String(a.cur) == String(r.id))   # rel-fix: no company to show
		(row.btn as Button).tooltip_text = ("%s has fallen. Nobody takes its money, the %s, any more." % [r.owner, r.name]) if r.dead else \
			"The %s is the money of %s. One is worth %s of our coins; it is %s." % [r.name, r.owner, rate_text(int(r.rate_bp)), head]

## Our coins for one of theirs, 3 decimals.
static func rate_text(bp: int) -> String:
	return "%d.%03d" % [bp / 10000, bp % 10000 / 10]

static func _heading(r: Dictionary) -> String:
	if bool(r.get("dead", false)):
		return "not used now"
	var gap := (int(r.target_bp) - int(r.rate_bp)) * 10000 / maxi(1, int(r.rate_bp))
	return "rising" if gap > STEADY_BP else ("falling" if gap < -STEADY_BP else "steady")

## A currency's row shows that civilization's first company in the card.
func _pick_money(id: String) -> void:
	for k in money_rows:
		(money_rows[k].btn as Button).set_pressed_no_signal(k == id)
	for fid in abroad_rows:
		if String((_by_fid[fid] as Dictionary).cur) == id:
			_select(int(fid))
			return
	_show_detail()                         # none is listed: the card and the marked row stay as they are

func _make_row(fid: int, into: VBoxContainer = null, cols: Array = COLS) -> Dictionary:
	var b := Button.new()
	b.theme_type_variation = &"WorldListItem"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.name = "Stock_%d" % fid
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(b, Vector2(0, ROW_H))
	(into if into != null else list).add_child(b)
	var h := EUI.hbox(null, 2)
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	b.add_child(h)
	_pad(h, 9)
	var cells: Array = []
	for c in cols:
		cells.append(EUI.cell(h, "", int(c[1]), bool(c[2])))
	if _w != LIST_W:
		_col_widths(cells, cols)
	if fid >= 0:
		b.pressed.connect(_select.bind(fid))
	return {"btn": b, "cells": cells}

func _tape_items(stocks: Array) -> Array:
	var out: Array = []
	for st in stocks:
		out.append({"sym": String(st.get("sym", "")), "price": _amt(int(st.get("price", 0))), "chg": int(st.get("chg_bp", 0))})
	return out

# --- Selected company -----------------------------------------------------------------------------------------

## First pick: the company with the treasury's biggest stake (its own holdings first), else the first listed.
static func _default_pick(stocks: Array) -> int:
	var best := -1
	var best_bp := 0
	for st in stocks:
		var bp := _stake_bp(st)
		if best < 0 or bp > best_bp:
			best = int(st.get("fid", -1))
			best_bp = bp
	return best

func _sel() -> Dictionary:
	return _by_fid.get(sel_fid, {})

func _select(fid: int) -> void:
	sel_fid = fid
	_reset_steppers()
	_show_detail()

## A new pick starts from 100 shares and the company's current directive values (or the defaults).
func _reset_steppers() -> void:
	share_step.set_value(SHARE_STEP)
	var cur: Dictionary = _directive_of(_sel())
	var kind := String(cur.get("kind", ""))
	payout_step.set_value(int(cur.get("arg", PAYOUT_DEFAULT)) if kind == "payout" else PAYOUT_DEFAULT)
	jobs_step.set_value(int(cur.get("arg", JOBS_DEFAULT)) if kind == "jobs" else JOBS_DEFAULT)

static func _directive_of(st: Dictionary) -> Dictionary:
	var d = st.get("directive", {})
	return d if typeof(d) == TYPE_DICTIONARY else {}

static func _stake_bp(st: Dictionary) -> int:
	if st.has("gov_pct"):
		return int(st.gov_pct)
	return int(st.get("gov_shares", 0)) * 10000 / maxi(1, int(st.get("shares", 1)))

static func _gov_shares(st: Dictionary) -> int:
	if st.has("gov_shares"):
		return int(st.gov_shares)
	return int(st.get("shares", 0)) * int(st.get("gov_pct", 0)) / 10000

static func _cap(st: Dictionary) -> int:
	return int(st.get("cap", int(st.get("price", 0)) * int(st.get("shares", 0))))

## Price / yearly earnings with one decimal ("-" for a loss or unknown earnings).
static func _pe(st: Dictionary) -> String:
	var eps := int(st.get("eps", 0))
	if not st.has("eps") or eps <= 0:
		return "-"
	var pe10 := int(st.get("price", 0)) * 10 / eps
	return "%d.%d" % [pe10 / 10, pe10 % 10] if pe10 < 1000 else str(pe10 / 10)

## Coins without the symbol for tight cells: "12.40", "1,240", "12.4k".
static func _amt(mills: int) -> String:
	var a := absi(mills)
	var txt := ("%d.%02d" % [a / DE.MILLS, (a % DE.MILLS) / 10]) if a < 100 * DE.MILLS else EUI.short(a / DE.MILLS)
	return ("-" if mills < 0 else "") + txt

func _show_detail() -> void:
	for fid in rows:
		(rows[fid].btn as Button).set_pressed_no_signal(int(fid) == sel_fid)
	for fid in abroad_rows:
		(abroad_rows[fid].btn as Button).set_pressed_no_signal(int(fid) == sel_fid)
	var st := _sel()
	var away := bool(st.get("abroad", false))
	for k in money_rows:
		(money_rows[k].btn as Button).set_pressed_no_signal(away and String(st.cur) == String(k))
	d_abroad.visible = away
	badge_row.visible = not away
	if st.is_empty():
		d_sym.text = ""
		d_name.text = "No companies listed yet"
		d_hint.text = "Companies list once they have been profitable for a while."
		buy_btn.disabled = true
		sell_btn.disabled = true
		dir_box.visible = false
		return
	var price := int(st.get("price", 0))
	var chg := int(st.get("chg_bp", 0))
	d_sym.text = String(st.get("sym", ""))
	d_name.text = String(st.get("name", ""))
	var kind := EUI.firm_col(snap, sel_fid, "kind") if EUI.firm_row(snap, sel_fid) >= 0 else -1
	if away:
		kind = int(st.sector)
	d_sector.text = EUI.sector_name(kind) if kind >= 0 else ""
	d_price.text = money(price)
	chg = EUI.shown_bp(chg)
	d_arrow.texture = Art.arrow(chg > 0, false) if chg != 0 else null
	d_chg.text = EUI.pct_signed(chg)
	d_chg.add_theme_color_override(&"font_color", EUI.trend_color(chg))
	var hist: Array = st.get("hist", [])
	var series: Array = hist if hist.size() >= 2 else [int(st.get("prev", price)), price]
	var up: bool = int(series[series.size() - 1]) >= int(series[0])
	d_chart.set_data([series], [EconChart.LINE_GREEN if up else EconChart.LINE_RED],
		{"fill": true, "fmt": func(x): return money_short(int(x)), "x_label": _days_ago.bind(series.size())})
	(fund["Market cap"] as Label).text = _amt(_cap(st))
	(fund["Shares"] as Label).text = EUI.short(int(st.get("shares", 0)))
	(fund["Dividend"] as Label).text = EUI.pct(int(st.div_bp)) if st.has("div_bp") else "-"
	(fund["Earnings/sh"] as Label).text = _amt(int(st.eps)) if st.has("eps") else "-"
	(fund["P/E"] as Label).text = _pe(st)
	(fund["Last close"] as Label).text = _amt(int(st.prev)) if st.has("prev") else "-"
	var bp := _stake_bp(st)
	var gov := _gov_shares(st)
	d_stake.text = ("Treasury holds %s (%s shares)" % [EUI.pct(bp), EUI.num(gov)]) if bp > 0 else "The treasury holds no shares."
	var lvl := "Control" if bp >= 5000 else ("Large stake" if bp >= 2500 else "")
	d_ctrl.text = lvl
	d_ctrl.add_theme_color_override(&"font_color", EUI.GOOD if bp >= 5000 else EUI.MUTED)
	d_stake_bar.texture = Art.stake_bar(bp, INNER_W)
	d_stake_bar.tooltip_text = "Treasury stake %s. Marks at 10%%, 25%% and 50%%." % EUI.pct(bp)
	for i in 3:
		(badge_icons[i] as TextureRect).texture = Art.badge(i, bp >= int(Art.STAKE_MARKS[i]))
	var free := int(st.left) if away else maxi(0, int(st.get("shares", 0)) - gov)
	var hi := maxi(SHARE_STEP, maxi(free, gov) / SHARE_STEP * SHARE_STEP)
	share_step.setup(clampi(int(share_step.value), SHARE_STEP, hi), SHARE_STEP, SHARE_STEP, hi, func(v): return EUI.num(v))
	_trade_state()
	var control := bp >= 5000 or bool(st.get("control", false))
	dir_box.visible = control
	no_ctrl.visible = not control and not away
	if away:
		d_ctrl.text = ""
		d_whose.text = "A company of %s. Its money is the %s." % [st.owner, st.cur_name]
		var lq := int(st.lq)
		d_quarter.text = "Last quarter: %s" % ("a profit of %s." % money(lq) if lq > 0 else \
			("a loss of %s, so no dividend." % money(-lq) if lq < 0 else "no report yet."))
		d_quarter.add_theme_color_override(&"font_color", EUI.BAD if lq < 0 else P.UI_TEXT)
		d_limit.text = "We may own a quarter of a company abroad, no more."
	no_ctrl.text = "Hold 50% to direct it: payout, a jobs floor, expansion."
	var cur := String(_directive_of(st).get("kind", ""))
	for k in dir_btns:
		(dir_btns[k] as Button).set_pressed_no_signal(k == cur)

## The shares Buy or Sell trades: the number on the stepper. Abroad never more than there is to buy or to sell, so a last
## part of a lot can go too (rel-fix; Exchange._trade_foreign does the same).
func _amount(st: Dictionary, buy: bool) -> int:
	var n := int(share_step.value)
	if not bool(st.get("abroad", false)):
		return n
	var most := int(st.left) if buy else _gov_shares(st)
	return mini(n, most) if most > 0 else n

## Buy / Sell limits, the cost line and the fund-manager lock.
func _trade_state() -> void:
	var st := _sel()
	if st.is_empty():
		return
	var n := int(share_step.value)
	var price := int(st.get("price", 0))
	var gov := _gov_shares(st)
	var free := maxi(0, int(st.get("shares", 0)) - gov)
	var cash := int((snap.get("ind", {}) as Dictionary).get("treasury", 0))
	var cost := n * price
	var away := bool(st.get("abroad", false))
	if away:
		free = int(st.left)
		cost = _amount(st, true) * int(st.ask)
	buy_btn.disabled = _amount(st, true) > free or cost > cash
	sell_btn.disabled = _amount(st, false) > gov
	buy_btn.tooltip_text = "Buy %s shares for about %s (buying lifts the price)." % [EUI.num(n), money(cost)] if not buy_btn.disabled \
		else ("Only %s shares are not the treasury's." % EUI.num(free) if n > free else "The treasury has %s." % money(cash))
	sell_btn.tooltip_text = "Sell %s shares for about %s." % [EUI.num(n), money(cost)] if not sell_btn.disabled \
		else "The treasury holds %s shares." % EUI.num(gov)
	var part := n * 10000 / maxi(1, int(st.get("shares", 1)))
	d_hint.text = "%s shares (%s) ~ %s. Treasury %s" % [EUI.num(n), EUI.pct(part), money(cost), money_short(cash)]
	if away:
		var nb := _amount(st, true)
		var ns := _amount(st, false)
		var back := ns * int(st.bid)
		d_hint.text = "%s shares: buy %s, sell %s. Treasury %s" % [EUI.num(n), _amt(cost), _amt(back), money_short(cash)] if nb == ns else \
			"Buy %s for %s, sell %s for %s. Treasury %s" % [EUI.num(nb), _amt(cost), EUI.num(ns), _amt(back), money_short(cash)]
		buy_btn.tooltip_text = "Buy %s shares for %s, today's price with the traders' fee." % [EUI.num(nb), money(cost)] if not buy_btn.disabled \
			else ("We may buy %s more shares: a quarter of the company at most." % EUI.num(free) if nb > free else "The treasury has %s." % money(cash))
		if not sell_btn.disabled:
			sell_btn.tooltip_text = "Sell %s shares for %s, today's price less the traders' fee." % [EUI.num(ns), money(back)]
	var own := EUI.owner_row(snap, "econ_buy_shares")
	var locked := not own.is_empty()
	d_lock.visible = locked
	if locked:
		var who := String((own.get("official", {}) as Dictionary).get("name", ""))
		d_lock.text = "Run by %s, Sovereign fund manager. Your trades overrule them; they stay on." % (who if who != "" else "an official")

# --- Commands -----------------------------------------------------------------------------------------------

func _buy() -> void:
	_trade(true)

func _sell() -> void:
	_trade(false)

func _trade(buy: bool) -> void:
	var st := _sel()
	if st.is_empty():
		return
	var n := _amount(st, buy)
	var cmd := CE.buy_shares(tick(), sel_fid, n) if buy else CE.sell_shares(tick(), sel_fid, n)
	send(cmd)
	if not cmd.is_empty():
		var each := int(st.get("price", 0))
		if st.has("ask"):
			each = int(st.ask if buy else st.bid)
		status("%s %s %s shares for about %s." % ["Buying" if buy else "Selling", EUI.num(n), String(st.get("sym", "")),
			money(n * each)])

func _directive(kind: String, arg: int) -> void:
	var st := _sel()
	if st.is_empty():
		return
	send(CE.set_directive(tick(), sel_fid, {"kind": kind, "arg": arg}))
	var what: String = DIR_WORDS.get(kind, kind)
	if kind == "payout":
		what += " " + EUI.pct(arg)
	elif kind == "jobs":
		what += ": at least %s" % EUI.num(arg)
	status("%s: %s." % [String(st.get("name", "")), what])

# --- Test protocol (tests/test_econ_ui.gd) ---------------------------------------------------------------------

func test_actions() -> Array:
	return [
		{"name": "buy 200", "scenario": "boom", "do": _t_buy,
			"expect": [{"type": "econ_buy_shares", "fid": 5, "n": 200}]},
		{"name": "sell 100", "scenario": "boom", "do": _t_sell,
			"expect": [{"type": "econ_sell_shares", "fid": 5, "n": 100}]},
		{"name": "directive: payout", "scenario": "boom", "do": _t_payout,
			"expect": [{"type": "econ_set_directive", "fid": 5, "d": {"kind": "payout", "arg": 4500}}]},
		{"name": "directive: jobs floor", "scenario": "boom", "do": _t_jobs,
			"expect": [{"type": "econ_set_directive", "fid": 5, "d": {"kind": "jobs", "arg": 25}}]},
		{"name": "directive: expand", "scenario": "boom", "do": _t_expand,
			"expect": [{"type": "econ_set_directive", "fid": 5, "d": {"kind": "expand", "arg": 0}}]},
		{"name": "overrule buy (fund manager stays)", "scenario": "big", "do": _t_locked_buy,
			"expect": [{"type": "econ_buy_shares", "fid": 5, "n": 100}]},
	]

func _t_pick(fid: int) -> void:
	(rows[fid].btn as Button).pressed.emit()

func _t_buy() -> void:
	_t_pick(5)
	share_step.nudge(1)
	buy_btn.pressed.emit()

func _t_sell() -> void:
	_t_pick(5)
	sell_btn.pressed.emit()

func _t_payout() -> void:
	_t_pick(5)
	payout_step.nudge(1)
	payout_btn.pressed.emit()

func _t_jobs() -> void:
	_t_pick(5)
	jobs_step.nudge(1)
	jobs_btn.pressed.emit()

func _t_expand() -> void:
	_t_pick(5)
	(dir_btns["expand"] as Button).pressed.emit()

func _t_locked_buy() -> void:
	_t_pick(5)
	buy_btn.pressed.emit()

# --- Ticker tape --------------------------------------------------------------------------------------------

## The watchable tape: one strip (two copies of the items side by side) moved left a whole art px at a time.
## Processing runs ONLY while the tape is visible in the tree (the Exchange page shown, the screen open);
## moving the strip's position is the only per-frame work (no redraws, no relayout).
class Tape extends Control:
	const GT = preload("res://ui/game_theme.gd")
	const PAL = preload("res://game/art/palette.gd")
	const ART = preload("res://game/art/econ_art.gd")
	const EU = preload("res://ui/econ/econ_ui.gd")
	const H := 13
	const GAP := 14
	const SPEED := 16.0          # art px per second

	var strip: HBoxContainer
	var copies: Array = []
	var off := 0.0               # screen px scrolled
	var moves := 0               # frames the strip moved (tests / probes)

	func _init() -> void:
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		GT.set_min(self, Vector2(0, H))
		var bg := TextureRect.new()
		bg.texture = ART.tape_bg()
		bg.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		bg.stretch_mode = TextureRect.STRETCH_SCALE
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(bg)
		strip = HBoxContainer.new()
		strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		GT.set_sep(strip, GAP)
		add_child(strip)
		for i in 2:
			var c := HBoxContainer.new()
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE
			GT.set_sep(c, GAP)
			strip.add_child(c)
			copies.append(c)
		set_process(false)

	## items: [{sym, price (text), chg (bp)}]. Reuses item nodes when the count is unchanged.
	func set_items(items: Array) -> void:
		for c in copies:
			var box := c as HBoxContainer
			if box.get_child_count() != items.size():
				for ch in box.get_children():
					box.remove_child(ch)
					ch.queue_free()
				for i in items.size():
					box.add_child(_make_item())
			for i in items.size():
				_fill(box.get_child(i), items[i])
		strip.reset_size()
		strip.position = Vector2(-floorf(off / GT.ui_scale) * GT.ui_scale, 2 * GT.ui_scale)
		_update_proc()

	func _make_item() -> HBoxContainer:
		var h := HBoxContainer.new()
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		GT.set_sep(h, 3)
		for i in 2:
			_lab(h, PAL.BRASS[3] if i == 0 else PAL.UI_TEXT_LIGHT)
		ART.tex_rect(h, null, Vector2(5, 3))
		_lab(h, PAL.UI_TEXT_LIGHT)
		return h

	func _lab(parent: Control, col: Color) -> Label:
		var l := Label.new()
		GT.set_font(l, 1)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.add_theme_color_override(&"font_color", col)
		parent.add_child(l)
		return l

	func _fill(it: Node, d: Dictionary) -> void:
		var chg := int(d.get("chg", 0))
		(it.get_child(0) as Label).text = String(d.get("sym", ""))
		(it.get_child(1) as Label).text = String(d.get("price", ""))
		chg = EU.shown_bp(chg)
		(it.get_child(2) as TextureRect).texture = ART.arrow(chg > 0, true) if chg != 0 else null
		var l := it.get_child(3) as Label
		l.text = EU.pct_signed(chg)
		l.add_theme_color_override(&"font_color", PAL.STAMINA[3] if chg > 0 else (PAL.HEALTH[3] if chg < 0 else PAL.CANVAS[2]))

	func _notification(what: int) -> void:
		if what == NOTIFICATION_VISIBILITY_CHANGED or what == NOTIFICATION_ENTER_TREE or what == NOTIFICATION_EXIT_TREE:
			_update_proc()
		elif what == NOTIFICATION_RESIZED and strip != null:      # a new UI scale: the words keep their place in the tape
			strip.position.y = 2 * GT.ui_scale

	func _update_proc() -> void:
		set_process(is_inside_tree() and is_visible_in_tree() and not copies.is_empty() and (copies[0] as Node).get_child_count() > 0)

	func _process(dt: float) -> void:
		if not is_visible_in_tree():
			set_process(false)
			return
		var k := float(GT.ui_scale)
		var half := (copies[0] as Control).get_combined_minimum_size().x + GAP * k
		strip.position.y = 2 * k
		if half <= size.x:
			strip.position.x = 0
			return
		off = fmod(off + SPEED * k * dt, half)
		var x := -floorf(off / k) * k
		if x != strip.position.x:
			strip.position.x = x
			moves += 1
