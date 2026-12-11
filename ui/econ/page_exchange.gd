extends "res://ui/econ/econ_page.gd"
## "Exchange" page (lane econui). Before the exchange exists: a "No stock exchange yet" card with each build
## condition as a bar (it is built automatically, at no cost). Once open: a scrolling ticker tape (SYM price
## +x.x%, green/red; it moves ONLY while this page is visible), the colony index chart, the stock list (symbol,
## name, price, day change, market cap, P/E, dividend, treasury stake) and the selected company: price chart,
## fundamentals, the treasury's stake with its 10 / 25 / 50 % badges, a share stepper (100s) with Buy / Sell,
## and with control (>= 50 %) the directives. While a Sovereign fund manager is in office the trade lever is
## theirs: the page says so and offers "Take back control" (a trade still goes through the host's take-back box).
## Built once; update(snap) rewrites texts in place (rows are rebuilt only when the listed set changes).
## Reads: exch {open, stocks[], index_hist[], ready | progress, index, index_chg_bp}, stocks[] {fid, sym, name,
## price, prev, chg_bp, shares, gov_shares | gov_pct, cap, eps, div_bp, hist[], directive}, firms.kind,
## ind.treasury, officials (fund role) and the currency.

const Art = preload("res://game/art/econ_art.gd")

const LIST_W := 316
const DETAIL_W := 288
const INNER_W := DETAIL_W - 14         # card content width (ResourceBar margins 7 + 7)
const IDX_H := 40
const LIST_H := 175
const ROW_H := 14
const CHART_H := 36
const SHARE_STEP := 100
const PAYOUT_DEFAULT := 4000
const JOBS_DEFAULT := 20
## List columns: [header, art width, right-aligned].
const COLS := [["Sym", 22, false], ["Company", 80, false], ["Price", 38, true], ["Day", 32, true],
	["Cap", 34, true], ["P/E", 24, true], ["Div", 24, true], ["Gov", 26, true]]
const BADGE_TEXT := ["10% Dividends", "25% Blocking", "50% Control"]
const BADGE_TIP := ["10% stake: the treasury gets dividends and the board's report on the company.",
	"25% stake: a blocking minority. The state can veto a liquidation and rescue the firm with a treasury loan.",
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
var take_btn: Button
var d_hint: Label
var d_lock: Label
var dir_box: VBoxContainer
var payout_step
var payout_btn: Button
var jobs_step
var jobs_btn: Button
var dir_btns := {}              # kind -> Button (none / expand / full_output)
var no_ctrl: Label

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
	var hdr := EUI.hbox(col, 2)
	_pad(hdr, 9)
	for c in COLS:
		var l := EUI.cell(hdr, String(c[0]), int(c[1]), bool(c[2]))
		l.add_theme_color_override(&"font_color", EUI.MUTED)
	list = EUI.scroll(col, Vector2(LIST_W, LIST_H))
	list.name = "Stocks"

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
	EUI.spacer(tr)
	take_btn = EUI.button(tr, "Take back control")
	take_btn.name = "TakeBack"
	take_btn.tooltip_text = "Fire the Sovereign fund manager: trading returns to you at once."
	take_btn.pressed.connect(func(): take_back("fund"))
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
	_update_index(ex, stocks.size())
	_update_list(stocks)
	tape.set_items(_tape_items(stocks))
	if not _by_fid.has(sel_fid):
		sel_fid = _default_pick(stocks)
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
		out.append(["gdp", "Yearly output", int(r.gdp), int(r.gdp_need), "%s / %s" % [money_short(int(r.gdp)), money_short(int(r.gdp_need))]])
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
			var v := EUI.cell(h, "", 92, true)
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
	idx_chg.text = EUI.pct_signed(chg) + " today"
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
		(cells[3] as Label).text = EUI.pct_signed(chg)
		(cells[3] as Label).add_theme_color_override(&"font_color", EUI.trend_color(chg))
		(cells[4] as Label).text = _amt(_cap(st))
		(cells[5] as Label).text = _pe(st)
		(cells[6] as Label).text = EUI.pct((int(st.div_bp) + 50) / 100 * 100) if st.has("div_bp") else "-"   # whole % fits the cell; the panel shows one decimal
		(cells[7] as Label).text = EUI.pct(bp)     # 0% = the treasury holds none (known, so not "-")
		(cells[7] as Label).add_theme_color_override(&"font_color", EUI.GOOD if bp >= 5000 else P.UI_TEXT)
		(row.btn as Button).tooltip_text = "%s (%s): %s a share, %s today" % [String(st.get("name", "")),
			String(st.get("sym", "")), money(int(st.get("price", 0))), EUI.pct_signed(chg)]

func _make_row(fid: int) -> Dictionary:
	var b := Button.new()
	b.theme_type_variation = &"WorldListItem"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.name = "Stock_%d" % fid
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(b, Vector2(0, ROW_H))
	list.add_child(b)
	var h := EUI.hbox(null, 2)
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	b.add_child(h)
	_pad(h, 9)
	var cells: Array = []
	for c in COLS:
		cells.append(EUI.cell(h, "", int(c[1]), bool(c[2])))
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
	var st := _sel()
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
	d_sector.text = EUI.sector_name(kind) if kind >= 0 else ""
	d_price.text = money(price)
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
	var lvl := "Control" if bp >= 5000 else ("Blocking stake" if bp >= 2500 else ("Board report" if bp >= 1000 else ""))
	d_ctrl.text = lvl
	d_ctrl.add_theme_color_override(&"font_color", EUI.GOOD if bp >= 5000 else EUI.MUTED)
	d_stake_bar.texture = Art.stake_bar(bp, INNER_W)
	d_stake_bar.tooltip_text = "Treasury stake %s. Marks at 10%%, 25%% and 50%%." % EUI.pct(bp)
	for i in 3:
		(badge_icons[i] as TextureRect).texture = Art.badge(i, bp >= int(Art.STAKE_MARKS[i]))
	var free := maxi(0, int(st.get("shares", 0)) - gov)
	var hi := maxi(SHARE_STEP, maxi(free, gov) / SHARE_STEP * SHARE_STEP)
	share_step.setup(clampi(int(share_step.value), SHARE_STEP, hi), SHARE_STEP, SHARE_STEP, hi, func(v): return EUI.num(v))
	_trade_state()
	var control := bp >= 5000 or bool(st.get("control", false))
	dir_box.visible = control
	no_ctrl.visible = not control
	no_ctrl.text = "Hold 50% to direct it: payout, a jobs floor, expansion."
	var cur := String(_directive_of(st).get("kind", ""))
	for k in dir_btns:
		(dir_btns[k] as Button).set_pressed_no_signal(k == cur)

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
	buy_btn.disabled = n > free or cost > cash
	sell_btn.disabled = n > gov
	buy_btn.tooltip_text = "Buy %s shares for about %s (buying lifts the price)." % [EUI.num(n), money(cost)] if not buy_btn.disabled \
		else ("Only %s shares are not the treasury's." % EUI.num(free) if n > free else "The treasury has %s." % money(cash))
	sell_btn.tooltip_text = "Sell %s shares for about %s." % [EUI.num(n), money(cost)] if not sell_btn.disabled \
		else "The treasury holds %s shares." % EUI.num(gov)
	var part := n * 10000 / maxi(1, int(st.get("shares", 1)))
	d_hint.text = "%s shares (%s) ~ %s. Treasury %s" % [EUI.num(n), EUI.pct(part), money(cost), money_short(cash)]
	var own := EUI.owner_row(snap, "econ_buy_shares")
	var locked := not own.is_empty()
	take_btn.visible = locked
	d_lock.visible = locked
	if locked:
		var who := String((own.get("official", {}) as Dictionary).get("name", ""))
		d_lock.text = "Run by %s, Sovereign fund manager" % (who if who != "" else "an official")

# --- Commands -----------------------------------------------------------------------------------------------

func _buy() -> void:
	_trade(true)

func _sell() -> void:
	_trade(false)

func _trade(buy: bool) -> void:
	var st := _sel()
	if st.is_empty():
		return
	var n := int(share_step.value)
	var cmd := CE.buy_shares(tick(), sel_fid, n) if buy else CE.sell_shares(tick(), sel_fid, n)
	var mine := owner_of(cmd).is_empty()
	send(cmd)
	if mine:
		status("%s %s %s shares for about %s." % ["Buying" if buy else "Selling", EUI.num(n), String(st.get("sym", "")),
			money(n * int(st.get("price", 0)))])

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
		{"name": "locked buy (fund manager)", "scenario": "big", "do": _t_locked_buy,
			"expect": [{"type": "econ_fire_official", "role": "fund"}, {"type": "econ_buy_shares", "fid": 5, "n": 100}]},
		{"name": "take back control", "scenario": "big", "do": func(): take_btn.pressed.emit(),
			"expect": [{"type": "econ_fire_official", "role": "fund"}]},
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
	if screen != null:
		screen.confirm_take_back()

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
		(it.get_child(2) as TextureRect).texture = ART.arrow(chg > 0, true) if chg != 0 else null
		var l := it.get_child(3) as Label
		l.text = EU.pct_signed(chg)
		l.add_theme_color_override(&"font_color", PAL.STAMINA[3] if chg > 0 else (PAL.HEALTH[3] if chg < 0 else PAL.CANVAS[2]))

	func _notification(what: int) -> void:
		if what == NOTIFICATION_VISIBILITY_CHANGED or what == NOTIFICATION_ENTER_TREE or what == NOTIFICATION_EXIT_TREE:
			_update_proc()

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
