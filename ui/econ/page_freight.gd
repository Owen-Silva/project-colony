extends "res://ui/econ/econ_page.gd"
## Freight (v023-freightui): the market for space on boats and planes, sold in slots of DE.FREIGHT_SLOT crates.
## Reads only snap.freight (sim/econ/freight.gd snapshot_part) and snap.market.price[DE.FREIGHT]; acts only through
## send(): the Transport minister's price cap and loss cover (econ_set_freight_cap / econ_freight_cover, an official's
## lever still moves: the host toasts the overrule), Buy out a carrier (econ_freight_nationalize) and Sell a town
## line to a family (econ_freight_privatize).
## Read-only sums the snapshot does not carry are computed here from lines[]: a carrier's vessels (one line = one
## vessel), its slots a day and its lowest price. A carrier's buy-out price (freight.buyout_price: fair value + 20 %)
## is snapshot companies[].buyout (v023-econphone): the button shows it short, its tooltip in full.
## Rows are pooled: a carrier or line keeps its row; the hourly update only rewrites text.

const Overview = preload("res://ui/econ/page_overview.gd")
const Prices = preload("res://ui/econ/page_prices.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const _DTF = preload("res://sim/transport/defs_transport.gd")

const WEEK := 7
const CAP_STEP := 50                     # mills per click (0.05 a slot; Shift-click 10 steps)
const CAP_HI := 500 * DE.MILLS           # stepper ceiling (the validator allows far more)
const CAP_PLAQUE := 52
const LEFT_W := 300
const VESSEL_NAMES := {"barge": "Barge", "ship": "Cargo ship", "plane": "Cargo plane"}
## Why a line takes no new bookings (freight.gd WHY_*), in plain words.
const WHY_TEXT := ["Taking bookings", "Paused: the cap is under its cost", "Paused: the price is under its cost",
	"Paused: capped, no loss cover", "Out of service"]
const CO_COLS := [["Carrier", 112], ["Owner", 124], ["Vessels", 44], ["Slots/day", 54], ["Price", 62], ["Profit/day", 66]]
const LN_COLS := [["Line", 98], ["Run by", 112], ["Booked", 62], ["Price", 62], ["Status", 160]]

var price_label: Label
var trend_arrow
var trend_label: Label
var chart: EconChart
var chart_note: Label
var cap_st
var cap_ap: Button
var cap_state: Label
var cap_cur := 0
var cap_dirty := false
var cover_btn: Button
var cost_label: Label
var lock_pc: PanelContainer
var lock_label: Label
var hand_btn: Button
var lock_role := ""
var lock_keys: Array = []
var list: VBoxContainer
var co_head: Control
var co_box: VBoxContainer
var co_empty: Label
var ln_head: Control
var ln_box: VBoxContainer
var ln_empty: Label
var foot: Label
var co_rows: Array = []
var ln_rows: Array = []
var _last_day := -1
var _buyout_wait: Dictionary = {}       # v023-wording: company id -> name, a Buy out sent and not yet seen in the news
## v023-wording: the news record the sim logs when a buy-out goes through (sim/econ/freight.gd _news): kind
## POLICY_CHANGE, subject news.POL_FREIGHT, a = company, b = freight.EV_NATIONALIZED * 10^12 + the price paid.
## tests/test_v023_wording.gd checks these match the sim's constants.
const NEWS_POL_FREIGHT := 16
const EV_NATIONALIZED := 1
const EV_SCALE := 1000000000000
var _history: Dictionary = {}

func build() -> void:
	var top := EUI.hbox(self, 8)
	var left := EUI.vbox(top, 2)
	GameTheme.set_min(left, Vector2(LEFT_W, 0))
	var right := EUI.vbox(top, 1)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build_cap(left)
	_build_price(right)

	var slot := EUI.spacer(self)
	slot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list = EUI.scroll(slot)
	var sc := list.get_parent() as ScrollContainer
	sc.name = "FreightScroll"
	sc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	co_head = _head_row(list, "Carriers", CO_COLS, "Family companies that own vessels and sell their slots.")
	co_box = EUI.vbox(list, 1)
	co_box.name = "Carriers"
	co_empty = EUI.note(list, "No carrier companies yet. A family buys a line you sell, or founds one at a busy port.")
	co_empty.name = "NoCarriers"
	EUI.label(list, "")
	ln_head = _head_row(list, "Lines", LN_COLS, "Each line is one vessel on a scheduled route. Booked = slots sold today out of its slots a day.")
	ln_box = EUI.vbox(list, 1)
	ln_box.name = "Lines"
	ln_empty = EUI.note(list, "No freight lines yet. Vessels on scheduled routes sell their space here.")
	ln_empty.name = "NoLines"
	foot = EUI.note(self, "")
	foot.name = "Bookings"
	visibility_changed.connect(func():
		if not is_visible_in_tree():
			_last_day = -1)

## Left column: the cap (heading + Hand back, brass "Run by" row, stepper + Apply + binding state), loss cover, costs.
func _build_cap(col: VBoxContainer) -> void:
	var head := EUI.hbox(col, 4)
	var h := EUI.heading(head, "Price cap")
	h.mouse_filter = Control.MOUSE_FILTER_PASS
	h.tooltip_text = "The most a line may charge for a new booking, per slot of %d crates. Bookings already made keep their price." % DE.FREIGHT_SLOT
	EUI.spacer(head)
	hand_btn = EUI.button(head, "Hand back", 15)
	hand_btn.name = "HandBack_freight"
	hand_btn.visible = false
	hand_btn.pressed.connect(func():
		if lock_role != "":
			for k in lock_keys:
				hand_back(lock_role, String(k)))
	lock_pc = PanelContainer.new()
	lock_pc.name = "Lock_freight"
	lock_pc.theme_type_variation = &"SlotSelected"
	lock_pc.mouse_filter = Control.MOUSE_FILTER_PASS
	lock_pc.visible = false
	col.add_child(lock_pc)
	lock_label = EUI.cell(lock_pc, "", 40)

	var row := EUI.hbox(col, 3)
	row.name = "Row_freight_cap"
	var nl := EUI.cell(row, "Cap a slot", 56)
	nl.mouse_filter = Control.MOUSE_FILTER_PASS
	nl.tooltip_text = "- and + move the cap (Shift-click: 10 steps); down to off. The first + from off starts at today's price."
	cap_st = EconStepper.new()
	cap_st.name = "Step_freight_cap"
	cap_st.setup(0, CAP_STEP, 0, CAP_HI, func(v): return "off" if int(v) == 0 else _bare(money(int(v))))
	cap_st.set_plaque_width(CAP_PLAQUE)
	row.add_child(cap_st)
	cap_st.changed.connect(_cap_changed)
	cap_ap = EUI.button(row, "Apply", 15)
	cap_ap.name = "Apply_freight_cap"
	cap_ap.disabled = true
	cap_ap.pressed.connect(_apply_cap)
	cap_state = EUI.cell(row, "", 40, true)
	cap_state.name = "CapState"
	cap_state.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cap_state.mouse_filter = Control.MOUSE_FILTER_PASS

	var crow := EUI.hbox(col, 3)
	var cl := EUI.cell(crow, "Town lines", 56)
	cl.mouse_filter = Control.MOUSE_FILTER_PASS
	cl.tooltip_text = "Lines the town owns. Under a cap below their cost they pause, unless the treasury covers the loss."
	cover_btn = EUI.button(crow, "", 15)
	cover_btn.name = "Cover_freight"
	cover_btn.toggle_mode = true
	cover_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cover_btn.pressed.connect(_toggle_cover)
	cost_label = EUI.cell(col, "", LEFT_W)
	cost_label.add_theme_color_override(&"font_color", EUI.MUTED)
	cost_label.name = "Costs"
	cost_label.mouse_filter = Control.MOUSE_FILTER_PASS
	cost_label.tooltip_text = ("Fleet cost: what a slot costs the whole fleet to run (crew, fuel, dues, wear), weighted by space. "
		+ "The market price will not stay under it for long.\nFuel: its price rises as the town's fuel stock runs low.")

## Right column: the national price, how it moved, and its daily closes.
func _build_price(col: VBoxContainer) -> void:
	var row := EUI.hbox(col, 4)
	price_label = EUI.cell(row, "", 138)
	price_label.name = "FreightPrice"
	price_label.mouse_filter = Control.MOUSE_FILTER_PASS
	price_label.tooltip_text = "The national freight price for one slot (%d crates) on a boat or plane. A cap holds it down at the cap." % DE.FREIGHT_SLOT
	trend_arrow = Overview.Arrow.new()
	row.add_child(trend_arrow)
	trend_label = EUI.cell(row, "", 40, true)
	trend_label.name = "FreightTrend"
	trend_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	trend_label.mouse_filter = Control.MOUSE_FILTER_PASS
	chart = EconChart.new()
	chart.name = "FreightChart"
	chart.art_size = Vector2i(PAGE_SIZE.x - LEFT_W - 8, 46)
	col.add_child(chart)
	chart_note = EUI.note(col, "")

func _head_row(parent: Control, title_text: String, cols: Array, tip: String) -> Control:
	var h := EUI.hbox(parent, 3)
	h.name = "Head_" + title_text
	for i in cols.size():
		var l := EUI.cell(h, title_text if i == 0 else String(cols[i][0]), int(cols[i][1]), i > 0)
		l.add_theme_color_override(&"font_color", EUI.MUTED)
		if i == 0:
			l.theme_type_variation = &"PanelTitle"
			l.mouse_filter = Control.MOUSE_FILTER_PASS
			l.tooltip_text = tip
	return h

## Column titles show only over real rows; an empty table keeps just its heading and the empty note.
static func _head_cols(h: Control, on: bool) -> void:
	var p := EconPhone.parts(h)          # v023-econphone: a wrapped row keeps its cells in its PhoneWrap
	for i in range(1, p.get_child_count()):
		(p.get_child(i) as Control).visible = on

func _bare(t: String) -> String:
	var sy := EUI.sym(snap)
	return t.trim_suffix(" " + sy) if sy != "" else t

# --- Update -----------------------------------------------------------------------------------------------------

func _fr() -> Dictionary:
	return snap.get("freight", {})

func update(s: Dictionary) -> void:
	var fr := _fr()
	var nat := _nat(s)
	_update_price(s, nat)
	_update_lock()
	cap_cur = int(fr.get("cap", 0))
	if not cap_dirty:
		cap_st.set_value(cap_cur)
	_mark_cap()
	var cov := bool(fr.get("cover", false))
	cover_btn.set_pressed_no_signal(cov)
	cover_btn.text = "Loss cover: on" if cov else "Loss cover: off"
	cover_btn.tooltip_text = ("The treasury pays town lines' losses while the cap is under their cost, so they keep running. Press to stop."
		if cov else "Town lines pause while the cap is under their cost. Press to have the treasury cover their losses instead.")
	var fc := int(fr.get("fleet_cost", 0))
	var cost := "Fleet cost %s a slot" % money(fc)
	if fc <= 0:
		cost = "Fleet cost: counted at day's end" if not (fr.get("lines", []) as Array).is_empty() else "Fleet cost: no vessels running yet"
	if fr.has("fuel_price"):
		cost += "   Fuel %s a unit" % money(int(fr.get("fuel_price", 0)))
	cost_label.text = cost
	_update_carriers(fr)
	_update_lines(fr)
	_check_buyouts(s)
	var open := int(fr.get("open_bookings", 0))
	foot.text = ("No open bookings." if open == 0 else ("1 open booking" if open == 1 else "%d open bookings" % open)
		+ ": booked at their price, paid on delivery.")

static func _nat(s: Dictionary) -> int:
	var pr: Array = (s.get("market", {}) as Dictionary).get("price", [])
	return int(pr[DE.FREIGHT]) if DE.FREIGHT < pr.size() else 0

func _update_price(s: Dictionary, nat: int) -> void:
	price_label.text = "Freight %s a slot" % money(nat)
	var day := int(s.get("day", 0))
	if day != _last_day:
		_last_day = day
		_history = screen.source.price_history() if screen != null else s.get("market", {})
		var series := Prices.closes(_history, day, DE.FREIGHT)
		chart.set_data([series], [EconChart.LINE_TEAL], {"fill": true, "fmt": money, "x_label": _chart_day})
		chart_note.text = "Daily closes, %s" % (("1 day" if series.size() == 1 else "%d days" % series.size())
			if not series.is_empty() else "after the first day")
	var week := Prices.closes(_history, day, DE.FREIGHT, WEEK)
	var avg := Prices.average(week)
	var bp := Prices.trend_bp(nat, avg)
	var color := EUI.trend_color(bp, false)   # dearer freight costs shippers more
	trend_arrow.set_dir(signi(bp), color)
	trend_arrow.visible = bp != 0 and not week.is_empty()
	if week.is_empty():
		trend_label.text = "no closes yet"
		trend_label.add_theme_color_override(&"font_color", EUI.MUTED)
	else:
		trend_label.text = ("steady vs %d-day avg" % week.size() if bp == 0
			else "%s %s vs %d-day avg" % ["up" if bp > 0 else "down", EUI.pct(absi(bp)), week.size()])
		trend_label.add_theme_color_override(&"font_color", color)
	trend_label.tooltip_text = "Today's price against the mean of the last %d daily closes." % week.size()

func _chart_day(i: int) -> String:
	var d := int(snap.get("day", 0)) - int(chart.series[0].size()) + i
	return EUI.date_text({"year": d / DE.YEAR_DAYS, "day": d})

## Cap state: off / binding (it stops at least one line the price alone would not) / above every line's cost.
func _cap_text() -> Array:
	var fr := _fr()
	if cap_cur <= 0:
		return ["No cap", EUI.MUTED, "Lines charge up to the national price."]
	if bool(fr.get("binding", false)):
		return ["Binding", EUI.BAD, "The cap is under some lines' cost: those lines take no new bookings (see Status)."]
	if cap_cur <= _nat(snap):   # the sim clamps the price down to the cap at each day close, so "at the cap" = held
		return ["Holds the price", P.BRASS[1], "The national price is held down at the cap; every line still covers its cost."]
	return ["Not binding", EUI.MUTED, "The national price is under the cap."]

func _mark_cap() -> void:
	cap_dirty = int(cap_st.value) != cap_cur
	cap_ap.disabled = not cap_dirty
	var pl: Label = cap_st.plaque
	if cap_dirty:
		pl.add_theme_color_override(&"font_color", P.BRASS[1])
		cap_state.text = "Not applied"
		cap_state.add_theme_color_override(&"font_color", P.BRASS[1])
		cap_state.tooltip_text = "Press Apply to set the cap to %s." % ("off" if int(cap_st.value) == 0 else money(int(cap_st.value)))
		return
	pl.remove_theme_color_override(&"font_color")
	var r := _cap_text()
	cap_state.text = String(r[0])
	cap_state.add_theme_color_override(&"font_color", r[1])
	cap_state.tooltip_text = String(r[2])

## The first + from "off" starts the cap at today's price (rounded down to a step), not at one step above nothing.
func _cap_changed(v: int) -> void:
	if cap_cur == 0 and v == CAP_STEP:
		var start := maxi(CAP_STEP, _nat(snap) / CAP_STEP * CAP_STEP)
		cap_st.set_value(mini(start, CAP_HI))
	_mark_cap()

func _apply_cap() -> void:
	if not cap_dirty:
		return
	var v := int(cap_st.value)
	send(CE.set_freight_cap(tick(), v))
	cap_dirty = false
	cap_ap.disabled = true
	status("Sent: freight cap %s. It takes effect within the hour." % ("off" if v == 0 else money(v) + " a slot"))

func _toggle_cover() -> void:
	var on := not bool(_fr().get("cover", false))
	cover_btn.set_pressed_no_signal(on)
	send(CE.freight_cover(tick(), on))
	status("Sent: loss cover for town lines %s." % ("on" if on else "off"))

func _update_lock() -> void:
	var row: Dictionary = EUI.owner_row(snap, "econ_set_freight_cap")
	lock_pc.visible = not row.is_empty()
	hand_btn.visible = false
	lock_keys = []
	lock_role = ""
	if row.is_empty():
		return
	var off: Dictionary = row.get("official", {})
	var r := int(row.get("role", -1))
	lock_role = String(row.get("id", DE.ROLE_IDS[r] if r >= 0 and r < DE.ROLE_COUNT else ""))
	var role_name := String(row.get("name", EUI.role_name(r)))
	var style := String(off.get("style", ""))
	var t := "Run by %s, %s%s" % [String(off.get("name", "an official")), role_name, (" (%s)" % style) if style != "" else ""]
	var mine: Array = []
	for h in row.get("held", []):
		var k := String((h as Dictionary).get("key", ""))
		if k.get_slice(":", 0) in ["freight_cap", "freight_cover"]:
			lock_keys.append(k)
			mine.append(String((h as Dictionary).get("label", k)))
	if not mine.is_empty():
		t += "   Set by you: " + ", ".join(mine)
	lock_label.text = t
	lock_pc.tooltip_text = t + "\nThe cap and cover still work: Apply overrules the minister, who stays on. What you set stays yours until you hand it back."
	hand_btn.visible = not mine.is_empty()
	hand_btn.tooltip_text = "Give %s back to the %s." % [", ".join(mine), role_name.to_lower()]

# --- Carriers and lines ---------------------------------------------------------------------------------------------

static func _ord(n: int) -> String:
	var suf := "th"
	if n % 100 < 11 or n % 100 > 13:
		suf = ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][n % 10]
	return "%d%s" % [n, suf]

## Per company from lines[]: {co -> [vessels, slots a day, lowest quote of a line taking bookings (0 = none)]}.
static func fleet_of(lines: Array) -> Dictionary:
	var out := {}
	for ln in lines:
		var co := int(ln.get("co", -1))
		if co < 0 or not bool(ln.get("on", false)):
			continue
		var a: Array = out.get(co, [0, 0, 0])
		a[0] += 1
		a[1] += int(ln.get("slots", 0))
		if int(ln.get("why", 0)) == 0:
			var q := int(ln.get("quote", 0))
			a[2] = q if a[2] == 0 else mini(a[2], q)
		out[co] = a
	return out

## A pooled table row: fixed cells (numbers right-aligned; a text last column stays left) and one action button.
func _row(box: VBoxContainer, cols: Array, btn_text: String, text_last: bool) -> Dictionary:
	var h := EUI.hbox(box, 3)
	GameTheme.set_min(h, Vector2(0, 15))
	var cells: Array = []
	for i in cols.size():
		var c := EUI.cell(h, "", int(cols[i][1]), i > 0 and not (text_last and i == cols.size() - 1))
		c.mouse_filter = Control.MOUSE_FILTER_PASS
		cells.append(c)
	var b := EUI.button(h, btn_text, 15)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return {"row": h, "cells": cells, "btn": b, "id": -1}

func _update_carriers(fr: Dictionary) -> void:
	var comps: Array = fr.get("companies", [])
	var fleet := fleet_of(fr.get("lines", []))
	while co_rows.size() < comps.size():
		var d := _row(co_box, CO_COLS, "Buy out", false)
		(d.btn as Button).pressed.connect(func(): _nationalize(d))
		co_rows.append(d)
	for i in co_rows.size():
		var d: Dictionary = co_rows[i]
		(d.row as Control).visible = i < comps.size()
		if i >= comps.size():
			continue
		var c: Dictionary = comps[i]
		d.id = int(c.get("id", i))
		d["name"] = String(c.get("name", ""))
		(d.row as Control).name = "Carrier_%d" % int(d.id)
		var on := bool(c.get("active", false))
		var f: Array = fleet.get(int(d.id), [0, 0, 0])
		var gen := int(c.get("gen", 0))
		var cl: Array = d.cells
		cl[0].text = String(d["name"])
		cl[0].tooltip_text = "%s. Cash %s. Since it was founded: takings %s, running costs %s, wear %s, profit tax %s; paid its owners %s." % [String(d["name"]),
			money(int(c.get("cash", 0))), money(int(c.get("rev", 0))), money(int(c.get("cost", 0))), money(int(c.get("wear", 0))),
			money(int(c.get("tax", 0))), money(int(c.get("div", 0)))]
		cl[1].text = String(c.get("family", "")) + ("" if gen <= 0 else ", %s gen." % _ord(gen + 1))
		cl[1].tooltip_text = "The family that owns it%s." % ("" if gen <= 0 else ("; run by its %s generation" % _ord(gen + 1)))
		var pk := int(c.get("port_kind", -1))
		if pk >= 0:                                  # v023-freight4: founded by the family at a port short of crew
			cl[1].tooltip_text += " It founded the company at the %s when goods waited there for crew." % \
				String(_DTF.PORT_NAMES.get(pk, "port")).to_lower()
		cl[2].text = EUI.num(int(f[0])) if on else "-"
		cl[3].text = EUI.num(int(f[1])) if on else "-"
		cl[2].tooltip_text = "Vessels in service."
		cl[3].tooltip_text = "Slots its vessels carry a day."
		cl[4].text = _bare(money(int(f[2]))) if on and int(f[2]) > 0 else "-"
		cl[4].tooltip_text = "Its lowest price a slot for a new booking (a carrier adds its margin to its cost, never above the national price or the cap)."
		var pl := int(c.get("pl_day", 0))
		cl[5].text = _bare(EUI.money_signed(snap, pl)) if on else "closed"
		cl[5].tooltip_text = "Its profit on the last full day, after wear and before tax." if on else "Closed: its lines are town lines now."
		cl[5].add_theme_color_override(&"font_color", (EUI.GOOD if pl > 0 else (EUI.BAD if pl < 0 else EUI.MUTED)) if on else EUI.MUTED)
		for k in 5:
			if on:
				cl[k].remove_theme_color_override(&"font_color")
			else:
				cl[k].add_theme_color_override(&"font_color", EUI.MUTED)
		var b: Button = d.btn
		b.name = "BuyOut_%d" % int(d.id)
		b.visible = on
		var price := int(c.get("buyout", -1))
		d["price"] = price
		b.text = "Buy out" if price < 0 else "Buy out %s" % _bare(money_short(price))
		b.tooltip_text = ("Nationalise %s: the treasury pays the family %s, its fair value (vessels + cash - debts) plus 20%%. "
			+ "Its lines become town lines.") % [String(d["name"]), "its price" if price < 0 else money(price)]
	co_head.visible = true
	_head_cols(co_head, not comps.is_empty())
	co_empty.visible = comps.is_empty()

func _update_lines(fr: Dictionary) -> void:
	var lines: Array = fr.get("lines", [])
	var names := {}
	for c in fr.get("companies", []):
		names[int(c.get("id", -1))] = String(c.get("name", ""))
	while ln_rows.size() < lines.size():
		var d := _row(ln_box, LN_COLS, "Sell", true)
		(d.btn as Button).pressed.connect(func(): _privatize(d))
		ln_rows.append(d)
	for i in ln_rows.size():
		var d: Dictionary = ln_rows[i]
		(d.row as Control).visible = i < lines.size()
		if i >= lines.size():
			continue
		var ln: Dictionary = lines[i]
		d.id = int(ln.get("id", i))
		(d.row as Control).name = "Line_%d" % int(d.id)
		var co := int(ln.get("co", -1))
		var on := bool(ln.get("on", false))
		var why_i := clampi(int(ln.get("why", 0)), 0, WHY_TEXT.size() - 1)
		var kind := String(ln.get("kind", ""))
		var slots := int(ln.get("slots", 0))
		var cl: Array = d.cells
		cl[0].text = "%d. %s" % [int(d.id) + 1, VESSEL_NAMES.get(kind, kind.capitalize())]
		cl[0].tooltip_text = "Its full cost: %s a slot (crew, fuel, dues, wear at its full schedule)." % money(int(ln.get("unit", 0)))
		cl[1].text = "The town" if co < 0 else String(names.get(co, "Carrier %d" % co))
		cl[1].tooltip_text = ("A town line: the treasury runs it and is paid on delivery." if co < 0
			else "Run by %s, a family company." % String(cl[1].text))
		cl[2].text = "%s/%s" % [EUI.num(int(ln.get("sold", 0))), EUI.num(slots)] if on else "-"
		cl[2].tooltip_text = "Slots sold today out of the %s it carries a day." % EUI.num(slots)
		cl[3].text = _bare(money(int(ln.get("quote", 0)))) if on else "-"
		cl[3].tooltip_text = "Its price a slot for a new booking."
		cl[4].text = String(WHY_TEXT[why_i])
		cl[4].tooltip_text = String(WHY_TEXT[why_i]) + "."
		cl[4].add_theme_color_override(&"font_color", EUI.GOOD if why_i == 0 else (EUI.MUTED if why_i == 4 else EUI.BAD))
		var b: Button = d.btn
		b.name = "Sell_%d" % int(d.id)
		b.visible = co < 0 and on
		b.tooltip_text = "Privatise: a family buys this line at its book value and runs it as a new carrier company."
	_head_cols(ln_head, not lines.is_empty())
	ln_empty.visible = lines.is_empty()

func _nationalize(d: Dictionary) -> void:
	if int(d.id) < 0:
		return
	send(CE.freight_nationalize(tick(), int(d.id)))
	var price := int(d.get("price", -1))
	var nm := String(d.get("name", "the carrier"))
	_buyout_wait[int(d.id)] = nm
	status(buyout_sent_text(nm, "" if price < 0 else money(price)))

## v023-wording: the sim prices a buy-out when the command goes through (freight.nationalize: buyout_price at that
## tick), so the price on the button is only an estimate. about = the button's price as money text ("" = not known).
static func buyout_sent_text(nm: String, about: String) -> String:
	if about == "":
		return "Sent: buy out %s at fair value + 20%%, priced when it goes through (within the hour)." % nm
	return "Sent: buy out %s (about %s; final price when it goes through, within the hour)." % [nm, about]

## The price the town actually paid for company co, read from the sim's news record of the buy-out (-1 = not yet).
static func buyout_paid(items: Array, co: int) -> int:
	for it in items:
		if int(it.get("kind", -1)) != DE.NewsKind.POLICY_CHANGE or int(it.get("subject", -1)) != NEWS_POL_FREIGHT:
			continue
		var b := int(it.get("b", 0))
		if int(it.get("a", -1)) == co and b / EV_SCALE == EV_NATIONALIZED:
			return b % EV_SCALE
	return -1

static func buyout_done_text(nm: String, paid: String) -> String:
	return "Bought out %s for %s (the price when it went through)." % [nm, paid]

## Once the sim's news shows a sent buy-out went through, the status line says the price it really paid.
func _check_buyouts(s: Dictionary) -> void:
	if _buyout_wait.is_empty():
		return
	var items: Array = (s.get("news", {}) as Dictionary).get("items", [])
	for co in _buyout_wait.keys():
		var paid := buyout_paid(items, int(co))
		if paid >= 0:
			status(buyout_done_text(String(_buyout_wait[co]), money(paid)))
			_buyout_wait.erase(co)

func _privatize(d: Dictionary) -> void:
	if int(d.id) < 0:
		return
	send(CE.freight_privatize(tick(), int(d.id)))
	status("Sent: sell line %d to a family. It takes effect within the hour." % (int(d.id) + 1))

## Drives the real controls (stepper + Apply, the cover toggle, Buy out, Sell). Values follow tools/econ_ui_fake.gd
## _freight(): boom = cap 2000 not binding, cover off, carriers 0 (active) and 1 (closed), town line 3.
func test_actions() -> Array:
	return [
		{"name": "freight cap +1 step", "scenario": "boom", "do": func():
			cap_st.nudge(1)
			cap_ap.pressed.emit(),
			"expect": [{"type": "econ_set_freight_cap", "n": 2000 + CAP_STEP}]},
		{"name": "freight cap down to off", "scenario": "boom", "do": func():
			cap_st.set_value(CAP_STEP)
			cap_st.nudge(-1)
			cap_ap.pressed.emit(),
			"expect": [{"type": "econ_set_freight_cap", "n": 0}]},
		{"name": "loss cover on", "scenario": "boom", "do": func(): cover_btn.pressed.emit(),
			"expect": [{"type": "econ_freight_cover", "on": true}]},
		{"name": "buy out a carrier", "scenario": "boom", "do": func(): (co_rows[0].btn as Button).pressed.emit(),
			"expect": [{"type": "econ_freight_nationalize", "co": 0}]},
		{"name": "sell a town line", "scenario": "boom", "do": func(): (ln_rows[3].btn as Button).pressed.emit(),
			"expect": [{"type": "econ_freight_privatize", "line": 3}]},
		{"name": "no carriers: nothing to press", "scenario": "early", "do": func(): pass, "expect": []},
	]
