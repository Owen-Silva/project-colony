extends VBoxContainer
## Lane v021-spendlist (Owen 12-11: "how do you see the money that the government is spending?"): the "Where the
## money goes" list on Taxes & levers (left column, under the taxes). One row per spending line of gov.budget()'s
## yearly rate (the same dict the budget strip's Spending cell sums), biggest first: plain name, money a year, a share
## bar, the change against last year (budget().spend_prev; blank in the charter year). The rows' ints add up to the
## strip's Spending exactly; a "Spending" total row says so. Interest on the debt is shown apart below it (the strip
## keeps it out of Spending too). Hover a row: what the line is and which control changes it. Read-only, UI only.
## Built once (build), rewritten by show_budget() when the levers page updates (never per frame).

const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")

const NAME_W := 84
const AMT_W := 64
const BAR_W := 60
const CHG_W := 44

## Row key -> [name, budget keys summed into it, what it is, the control that changes it]. sale_gov and state_buy are
## both the state's reserve buying, one row (their sum keeps the total exact).
const LINES := [
	["wage_public", "Public wages", ["wage_public"],
		"Pay for the state's own workers: the Works crew and the staff of public buildings.",
		"Public Labour / Skilled / Prof. under Wages & benefit on this page, or the Works crew and the building staff on the Government window (G)."],
	["benefit", "Benefit", ["benefit"],
		"Paid every day to each adult out of work.",
		"Benefit under Wages & benefit on this page (more jobs also means fewer to pay)."],
	["contract_pay", "Contracts", ["contract_pay"],
		"Paid to firms for the goods and buildings of finished public contracts.",
		"the Contracts tab (post or cancel contracts)."],
	["subsidy", "Subsidies", ["subsidy"],
		"Added by the state to each unit of a subsidised good that firms sell.",
		"Subsidy under Subsidies & reserves on this page (pick the good first)."],
	["reserve", "Reserve buying", ["sale_gov", "state_buy"],
		"Goods the state buys at market to keep its reserves full.",
		"Reserve under Subsidies & reserves on this page (pick the good first)."],
	["official_salary", "Officials' pay", ["official_salary"],
		"Salaries of the ministers and officials.",
		"the Officials tab (hire or fire)."],
]

var page = null                  # the levers page (money formatters, snapshot currency)
var head: HBoxContainer
var head_note: Label
var rows := {}                   # key -> {row, name, amt, bar, chg, v, prev}
var list: VBoxContainer
var total: Dictionary = {}       # the Spending total row {row, name, amt}
var interest_row: Dictionary = {}
var note: Label                  # pending / empty note
var order: Array = []            # row keys, biggest first (tests)
var sum_rows := 0                # the ints the rows show, added up (tests: == the strip's Spending)

func build(pg) -> void:
	page = pg
	name = "SpendList"
	GameTheme.set_sep(self, 1)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var top := Control.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(top, Vector2(0, 4))
	add_child(top)
	head = EUI.hbox(self, 3)
	head.name = "SpendHead"
	var h := EUI.heading(head, "Where the money goes")
	h.mouse_filter = Control.MOUSE_FILTER_PASS
	h.tooltip_text = "What the government spends, a year at today's pace (the budget strip's Spending, line by line)."
	EUI.spacer(head)
	head_note = EUI.note(head, "a year")
	head_note.mouse_filter = Control.MOUSE_FILTER_PASS
	list = EUI.vbox(self, 1)
	list.name = "SpendRows"
	for d in LINES:
		rows[String(d[0])] = _row(list, String(d[0]), String(d[1]))
	total = _row(self, "total", "Spending")
	(total.name as Label).theme_type_variation = &"PanelTitle"
	(total.row as Control).tooltip_text = "All the lines above, a year: the budget strip's Spending."
	# "Interest on debt" did not fit NAME_W (trimmed to "Interest on de..." at both resolutions); the hover says it in full.
	interest_row = _row(self, "interest", "Debt interest")
	note = EUI.note(self, "")
	note.name = "SpendNote"
	note.visible = false

func _row(parent: Control, key: String, nm: String) -> Dictionary:
	var r := EUI.hbox(parent, 4)
	r.name = "Spend_" + key
	r.mouse_filter = Control.MOUSE_FILTER_PASS
	var n := EUI.cell(r, nm, NAME_W)
	var a := EUI.cell(r, "", AMT_W, true)
	var b := EUI.bar(r, BAR_W)
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var c := EUI.cell(r, "", CHG_W, true)
	return {"row": r, "name": n, "amt": a, "bar": b, "chg": c, "v": 0, "prev": 0}

## spend: the strip's spending dict (tag id -> mills a year); prev: last year's (tag id -> mills, {} = none);
## interest: a year at today's debt; pending: no full economy day yet (the strip shows "-").
func show_budget(spend: Dictionary, prev: Dictionary, interest: int, pending: bool) -> void:
	var tot := 0
	var any_prev := false
	for k in prev:
		if int(prev[k]) != 0:
			any_prev = true
	var keys: Array = []
	var covered := {}
	for d in LINES:
		var key := String(d[0])
		var v := 0
		var pv := 0
		for t in d[2]:
			v += int(spend.get(t, 0))
			pv += int(prev.get(t, 0))
			covered[String(t)] = true
		var rw: Dictionary = rows[key]
		rw.v = v
		rw.prev = pv
		tot += v
		keys.append(key)
	# A spending key this list has no row for still counts (the total must match the strip): shown as "Other".
	var other := 0
	for k in spend:
		if not covered.has(String(k)):
			other += int(spend[k])
	tot += other
	sum_rows = 0
	keys.sort_custom(func(x, y): return int(rows[x].v) > int(rows[y].v) or (int(rows[x].v) == int(rows[y].v) and _order_of(x) < _order_of(y)))
	order = keys
	var mx := maxi(1, tot + maxi(0, interest))
	for i in keys.size():
		var key := String(keys[i])
		var rw: Dictionary = rows[key]
		list.move_child(rw.row, i)
		_fill(rw, int(rw.v), int(rw.prev), mx, pending, any_prev, _line(key))
		sum_rows += int(rw.v)
	if other != 0:
		sum_rows += other
	(total.amt as Label).text = "-" if pending else page.money_short(tot)
	(total.bar as ProgressBar).visible = false
	(total.chg as Label).text = ""
	total.v = tot
	(total.row as Control).tooltip_text = ("All the lines above, a year: the budget strip's Spending (%s).%s" % [
		"-" if pending else page.money(tot), ("\nIncludes %s of other spending." % page.money(other)) if other != 0 else ""])
	interest_row.v = interest
	_fill(interest_row, interest, 0, mx, false, false, ["interest",
		"Interest on the government's debt, a year (debt x the bank's rate for the state). Not in Spending: the strip shows it as Interest.",
		"Pay back under Borrowing on this page (less debt), or the Bank rate."])
	(interest_row.chg as Label).text = ""
	head_note.text = "a year, vs last yr" if any_prev else "a year"
	head_note.tooltip_text = ("Money a year at today's pace; the last column is the change against last year's total."
		if any_prev else "Money a year at today's pace. The change against last year shows from the second charter year.")
	if pending:
		note.text = "Shows once the first economy day ends."
	elif tot == 0 and interest == 0:
		note.text = "The state spends nothing yet."
	else:
		note.text = ""
	note.visible = note.text != ""

func _fill(rw: Dictionary, v: int, pv: int, mx: int, pending: bool, any_prev: bool, line: Array) -> void:
	var amt := rw.amt as Label
	var chg := rw.chg as Label
	var bar := rw.bar as ProgressBar
	amt.text = "-" if pending else page.money_short(v)
	var zero := v == 0 and not pending
	(rw.name as Label).add_theme_color_override(&"font_color", EUI.MUTED if zero else P.UI_TEXT)
	amt.add_theme_color_override(&"font_color", EUI.MUTED if zero else P.UI_TEXT)
	bar.max_value = mx
	bar.value = 0 if pending else maxi(0, v)
	var ctext := ""
	var dv := v - pv
	if any_prev and not pending:
		if pv > 0:
			dv = EUI.shown_bp(int(int(dv) * DE.BP / pv))
			ctext = EUI.pct_signed(dv)
		elif v > 0:
			ctext = "new"
	chg.text = ctext
	chg.add_theme_color_override(&"font_color", EUI.trend_color(dv, false) if ctext != "" and ctext != "new" else EUI.MUTED)
	var tip := String(line[1])
	tip += "\nA year: %s." % ("- (no full day yet)" if pending else page.money(v))
	if any_prev:
		tip += " Last year: %s." % page.money(pv)
	tip += "\nChange it: " + String(line[2])
	(rw.row as Control).tooltip_text = tip

## [key, what it is, the control] of a LINES row.
func _line(key: String) -> Array:
	for d in LINES:
		if String(d[0]) == key:
			return [key, String(d[3]), String(d[4])]
	return [key, "", ""]

func _order_of(key) -> int:
	for i in LINES.size():
		if String(LINES[i][0]) == String(key):
			return i
	return 99

## Row text for tests: key -> [name, amount text, change text, tooltip, value int].
func row_text(key: String) -> Array:
	var rw: Dictionary = rows.get(key, interest_row if key == "interest" else (total if key == "total" else {}))
	if rw.is_empty():
		return []
	return [String((rw.name as Label).text), String((rw.amt as Label).text), String((rw.chg as Label).text),
		String((rw.row as Control).tooltip_text), int(rw.v)]
