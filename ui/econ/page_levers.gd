extends "res://ui/econ/econ_page.gd"
## Taxes & levers page (lane econui): every policy lever the player (or an official) pulls.
##   Budget strip (a year: revenue, spending, interest, balance, debt), then a scroll area:
##   left  Taxes: income tax for all classes / per class, profit, sales, land (caps DE.TAX_CAP_BP)
##   right Interest rate (+ Auto toggle) and Wages & benefit (minimum wage, benefit, public wages per class)
##   below Subsidies & reserves: a carved-button good picker, subsidy (bp) and state reserve (units) for it
##   and an "Expected" strip with the instant estimate for the lever being changed.
## Each lever: EconStepper -> pending value (brass plaque) -> estimate worked out at once from the snapshot ->
## Apply sends the CE command through send() (an official's lever still moves: the host toasts the overrule).
## A lever group run by an official shows a brass line "Run by <name>, <role> (<style>)"; settings the player holds
## from them add "Set by you: ..." and a "Hand back" button at the end of the heading row (v021-edminister).

const SpendList = preload("res://ui/econ/spend_list.gd")
const SCROLL_H := 150        # least art px of the scrolling lever area: it takes what the page leaves (look-fix: the Expected box may need more lines)
const FX_W := 536            # art px of a line of the Expected box
const COL_W := 290           # art px of each lever column
const NAME_W := 64
const MONEY_NAME_W := 74
const PCT_PLAQUE := 44
const MONEY_PLAQUE := 46

const WholeRows = preload("res://ui/whole_rows.gd")
const TAX_STEP := [50, 50, 50, 10]       # bp per click: income, profit, sales, land
const RATE_STEP := 25
const MONEY_STEP := 500                  # mills per click (0.50 coin)
const MONEY_HI := 500 * DE.MILLS         # stepper ceiling for wages / benefit (validator allows far more)
const SUB_STEP := 250
const RES_STEP := 10
const RES_HI := 99990

## Short names for the good picker (DE.GOOD_NAMES are too long for the grid).
const PICK_NAMES := {"household": "Household", "luxury": "Luxury", "constr": "Building"}
const PICK_COLS := 7

var lv := {}                 # key -> lever dict {key, ty, st, ap, dl, cur, dirty, make, fx, ctx}
var locks := {}              # group -> {row, label, btn, role_id, keys}
## Held-setting key prefixes (officials.setting_key) per lever group.
const GROUP_KEYS := {"tax": ["tax"], "rate": ["rate"], "wages": ["min_wage", "benefit", "pub_wage", "jobs"],
	"subsidy": ["subsidy"], "reserve": ["reserve"]}
var budget_cells := {}       # rev / spend / interest / balance / debt -> Label
var budget_head: Label
var fx_a: Label
var fx_b: Label
var auto_btn: Button
var pick_buttons: Array = []
var auto_res: Button          # small-5: "Auto" beside the reserve's Apply, while the number is the player's own
var picked := 6              # DE good index shown in the subsidy / reserve rows (bread)
var sub_title: Label
var res_title: Label
var last_key := ""           # the lever the Expected strip describes
var wage_note: Label
var bw := {}                 # v021-govborrow Borrowing box: info / step / borrow / repay / note -> Control
var spend_list = null        # v021-spendlist "Where the money goes" list (ui/econ/spend_list.gd), left column under Taxes
var lever_scroll: ScrollContainer
## simp-c item 3: the eight tax levers sit in one "Tax rates" card with ONE Apply (TaxApply). Each pending tax is sent
## as its own econ_set_tax command (the same commands and values a per-row Apply sent), in TAX_KEYS order: the
## all-classes rate first, so a class rate changed with it still wins.
var tax_keys: Array = []
var tax_apply: Button
var tax_pending: Label
## Lane fs-econ-4 (Owen 12-16, "Balanced start + warning"): the Tax rates card says in plain words when spending runs
## past what the state takes in. bud_bal / bud_ok are the Budget strip's own yearly balance (gov.budget rates:
## revenue - spending - interest) and whether a day has closed; pending tax edits move it by their estimates a year.
var tax_gap: Label
var bud_bal := 0
var bud_ok := false
var bud_cash := 0                  # lane fs-econ-4 #1: the treasury now (the warning says how long it covers the gap)

var _body: VBoxContainer

func short_lists() -> Array:
	return [[_body, 0, SCROLL_H]]

func build() -> void:
	_build_budget()
	var body := EUI.scroll(self, Vector2(0, SCROLL_H))
	_body = body
	body.name = "Levers"
	GameTheme.set_sep(body, 4)
	lever_scroll = body.get_parent() as ScrollContainer
	var cols := EUI.hbox(body, 6)
	var left := _col(cols)
	_build_taxes(left)
	# v021-spendlist: the left column is shorter than the right (Wages & benefit + Borrowing), so the list sits under
	# the taxes without moving any lever; only Subsidies & reserves (already below the fold) moves down.
	spend_list = SpendList.new()
	left.add_child(spend_list)
	spend_list.build(self)
	_build_money(_col(cols))
	_build_goods(body)
	WholeRows.watch_deep(body)
	_build_effect()

## v021-spendlist: scroll the lever area so the whole "Where the money goes" list shows (Spending cell click).
func show_spend_list() -> void:
	if spend_list == null or lever_scroll == null:
		return
	lever_scroll.ensure_control_visible(spend_list.note if spend_list.note.visible else spend_list.interest_row.row)
	lever_scroll.ensure_control_visible(spend_list.head)

func _on_spend_click(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		show_spend_list()

func _col(parent: Control) -> VBoxContainer:
	var v := EUI.vbox(parent, 2)
	GameTheme.set_min(v, Vector2(COL_W, 0))
	return v

# --- Build ------------------------------------------------------------------------------------------------------

func _build_budget() -> void:
	var c := EUI.card(self)
	var h := EUI.hbox(c, 4)
	budget_head = EUI.hover_label(h, "Budget a year")
	budget_head.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(budget_head, 1)
	for k in [["rev", 96], ["spend", 100], ["interest", 102], ["balance", 102], ["debt", 88]]:
		var l := EUI.cell(h, "", int(k[1]))
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		budget_cells[String(k[0])] = l
	# v021-spendlist: clicking Spending scrolls the "Where the money goes" list into view.
	budget_cells.spend.mouse_filter = Control.MOUSE_FILTER_STOP
	budget_cells.spend.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	budget_cells.spend.gui_input.connect(_on_spend_click)

func _build_taxes(outer: VBoxContainer) -> void:
	var col := EUI.card(outer)
	(col.get_parent() as Control).name = "TaxCard"
	# the one Apply sits in the title row and its "N rates not sent" note on the line under it: the card is taller
	# than the lever area, so an Apply under Land tax was cut in half at 720p and 1080p
	var h := EUI.hbox(col, 3)
	EUI.heading(h, "Tax rates")
	tax_apply = EUI.button(h, "Apply", 15)
	tax_apply.name = "TaxApply"
	tax_apply.disabled = true
	tax_apply.tooltip_text = "Send every tax rate you changed below. Nothing changes until you press it."
	tax_apply.pressed.connect(_apply_taxes)
	EUI.spacer(h)
	var caps := EUI.hover_label(h, "caps 60/50/30/5%", "Highest rates: income 60%, profit 50%, sales 30%, land 5%.")
	caps.add_theme_color_override(&"font_color", EUI.MUTED)
	_lock_row(col, h, "tax", "econ_set_tax")
	var air := Control.new()     # the brass frame is drawn 2 art px past its box: it covered the top of the next line
	air.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(air, Vector2(0, 2))
	col.add_child(air)
	var sub := EUI.hbox(col, 3)
	var inc := EUI.hover_label(sub, "Income tax by class", "Each class pays a share of its income: wages, or for owners "
		+ "profits, dividends and rent.")
	inc.add_theme_color_override(&"font_color", EUI.MUTED)
	EUI.spacer(sub)
	tax_pending = EUI.note(sub, "")
	tax_pending.name = "TaxPending"
	tax_gap = EUI.label(col, "")
	tax_gap.name = "TaxGap"
	tax_gap.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tax_gap.mouse_filter = Control.MOUSE_FILTER_PASS
	tax_gap.add_theme_color_override(&"font_color", EUI.BAD)
	tax_gap.visible = false
	_lever(col, "inc_all", "All classes", "econ_set_tax", _pct_fmt(), TAX_STEP[0], 0, int(DE.TAX_CAP_BP[0]),
		func(v): return CE.set_tax(tick(), "income", -1, v), _fx_income_all,
		"The headline rate: moving it scales every class's rate (the schedule stays progressive).", PCT_PLAQUE, NAME_W, true)
	for c in DE.CLS_COUNT:
		var cc: int = c
		_lever(col, "inc%d" % c, EUI.class_name_of(c), "econ_set_tax", _pct_fmt(), TAX_STEP[0], 0, int(DE.TAX_CAP_BP[0]),
			func(v): return CE.set_tax(tick(), "income", cc, v), func(v): return _fx_income(cc, v),
			"Income tax on %s %s." % [EUI.class_name_of(c), "wages" if c < DE.WORK_CLS else "income (profits, dividends, rent)"],
			PCT_PLAQUE, NAME_W, true)
	var names := {"profit": "Profit tax", "sales": "Sales tax", "land": "Land tax"}
	var tips := {"profit": "Share of business profits.", "sales": "Added to shop prices of goods.",
		"land": "Yearly share of land and building value."}
	for i in range(1, 4):
		var which: String = DE.TAX_WHICH[i]
		var wi: int = i
		_lever(col, which, String(names[which]), "econ_set_tax", _pct_fmt(), int(TAX_STEP[i]), 0, int(DE.TAX_CAP_BP[i]),
			func(v): return CE.set_tax(tick(), which, -1, v), func(v): return _fx_tax(wi, v),
			"%s Cap %s." % [tips[which], EUI.pct(int(DE.TAX_CAP_BP[i]))], PCT_PLAQUE, NAME_W, true)

func _build_money(col: VBoxContainer) -> void:
	var h := EUI.hbox(col, 3)
	EUI.heading(h, "Interest rate")
	EUI.spacer(h)
	_lock_row(col, h, "rate", "econ_set_rate")
	auto_btn = EUI.button(h, "Auto", 15)
	auto_btn.name = "AutoRate"
	auto_btn.toggle_mode = true
	auto_btn.pressed.connect(_toggle_auto)
	_lever(col, "rate", "Bank rate", "econ_set_rate", _pct_fmt(), RATE_STEP, 0, DE.RATE_MAX_BP,
		func(v): return CE.set_rate(tick(), v), _fx_rate, "The central bank's rate: the price of every loan.")
	var h2 := EUI.hbox(col, 3)
	EUI.heading(h2, "Wages & benefit")
	EUI.spacer(h2)
	wage_note = EUI.note(h2, "a day")
	_lock_row(col, h2, "wages", "econ_set_min_wage")
	_lever(col, "min_wage", "Minimum wage", "econ_set_min_wage", _money_fmt(true), MONEY_STEP, 0, MONEY_HI,
		func(v): return CE.set_min_wage(tick(), v), _fx_min_wage, "No business may pay less (0 = off).", MONEY_PLAQUE, MONEY_NAME_W)
	_lever(col, "benefit", "Benefit", "econ_set_benefit", _money_fmt(false), MONEY_STEP, 0, MONEY_HI,
		func(v): return CE.set_benefit(tick(), v), _fx_benefit, "Paid to each person out of work.", MONEY_PLAQUE, MONEY_NAME_W)
	for c in DE.WORK_CLS:
		var cc: int = c
		_lever(col, "pub%d" % c, "Public %s" % ["Labour", "Skilled", "Prof."][c], "econ_set_pub_wage", _money_fmt(false),
			MONEY_STEP, 0, MONEY_HI, func(v): return CE.set_pub_wage(tick(), cc, v), func(v): return _fx_pub(cc, v),
			"Wage of %s public jobs." % EUI.class_name_of(c), MONEY_PLAQUE, MONEY_NAME_W)
	_build_borrow(col)

## v021-govborrow (Owen 12-11: "how would i go about borrowing money as the government?"): debt, the bank's rate for
## the state, interest a year and how much more it lends; an amount; Borrow / Pay back (lockstep commands
## econ_gov_borrow / econ_gov_repay). The note says what the press does to the interest a year before it is sent.
func _build_borrow(col: VBoxContainer) -> void:
	var h := EUI.hbox(col, 3)
	h.name = "BorrowHead"
	EUI.heading(h, "Borrowing")
	EUI.spacer(h)
	var rl := EUI.hover_label(h, "", "The rate the bank charges the state: the bank rate plus a premium once debt passes 60% of GDP.")
	rl.add_theme_color_override(&"font_color", EUI.MUTED)
	var info := EUI.cell(col, "", 60)
	info.name = "BorrowInfo"
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.mouse_filter = Control.MOUSE_FILTER_PASS
	var row := EUI.hbox(col, 3)
	row.name = "Row_borrow"
	var nl := EUI.cell(row, "Amount", MONEY_NAME_W)
	nl.mouse_filter = Control.MOUSE_FILTER_PASS
	nl.tooltip_text = "How much to borrow or pay back (Shift-click: the largest / smallest)."
	var st = EconStepper.new()
	st.name = "Step_borrow"
	var n_steps: int = CE.BORROW_STEPS.size()
	st.setup(0, 1, 0, n_steps - 1, func(i): return _bare(money_short(_borrow_amt(i))))
	st.set_plaque_width(MONEY_PLAQUE)
	row.add_child(st)
	var bb := EUI.button(row, "Borrow", 15)
	bb.name = "Borrow"
	var rb := EUI.button(row, "Pay back", 15)
	rb.name = "PayBack"
	var note := EUI.label(col, "")
	note.name = "BorrowNote"
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(note, Vector2(COL_W, 0))
	note.add_theme_color_override(&"font_color", EUI.MUTED)
	bw = {"head": h, "rate": rl, "info": info, "row": row, "step": st, "borrow": bb, "repay": rb, "note": note}
	st.changed.connect(func(_v): _update_borrow(snap))
	bb.pressed.connect(_borrow_press)
	rb.pressed.connect(_repay_press)

static func _borrow_amt(i: int) -> int:
	return int(CE.BORROW_STEPS[clampi(i, 0, CE.BORROW_STEPS.size() - 1)]) * DE.MILLS

func _borrow_press() -> void:
	var amt := _borrow_amt(int(bw.step.value))
	send(CE.gov_borrow(tick(), amt))
	status("Sent: borrow %s. The bank answers within the hour." % money(amt))

func _repay_press() -> void:
	var amt := _borrow_amt(int(bw.step.value))
	send(CE.gov_repay(tick(), amt))
	status("Sent: pay back %s. It goes through within the hour." % money(amt))

## The Borrowing box from gov.budget (debt, rate_bp, interest, room, repay_max, borrow_at / repay_at previews).
func _update_borrow(s: Dictionary) -> void:
	if bw.is_empty():
		return
	var gov: Dictionary = s.get("gov", {})
	var b: Dictionary = gov.get("budget", {})
	var on := bool(s.get("chartered", true))
	for k in ["info", "row", "rate"]:
		(bw[k] as Control).visible = on
	var note: Label = bw.note
	if not on:
		note.text = "No money until the charter."
		return
	var debt := int(b.get("debt", gov.get("debt", 0)))
	var rbp := int(b.get("rate_bp", (s.get("bank", {}) as Dictionary).get("rate_bp", 0)))
	var interest := int(b.get("interest", debt * rbp / DE.BP))
	var room := int(b.get("room", 0))
	var keep := int(b.get("keep", 0))
	(bw.rate as Label).text = "bank lends at %s" % EUI.pct(rbp)
	var info: Label = bw.info
	info.text = "Debt %s  Interest %s a year  Room %s" % [_bare(money_short(debt)), _bare(money_short(interest)),
		_bare(money_short(room))]
	info.tooltip_text = ("Public debt %s. Interest %s a year at %s. The bank lends the state up to 150%% of GDP: %s more now." %
		[money(debt), money(interest), EUI.pct(rbp), money(room)]) + (("\nKept from your borrowing: %s (the treasury does not pay it back by itself)." % money(keep)) if keep > 0 else "")
	var i := int(bw.step.value)
	var amt := _borrow_amt(i)
	var b_at: Array = b.get("borrow_at", [])
	var r_at: Array = b.get("repay_at", [])
	var lines: Array = []
	var why := ""
	if i < b_at.size():
		var got := int(b_at[i][0])
		var after := int(b_at[i][1])
		why = String(b_at[i][2])
		if why != "":
			lines.append("Borrow: the bank will not lend the state more now.")
		elif got < amt:
			lines.append("Borrow: the bank lends only %s; interest +%s a year." % [money_short(got), money_short(after - interest)])
		else:
			lines.append("Borrow %s: interest +%s a year." % [money_short(amt), money_short(after - interest)])
	if debt <= 0:
		lines.append("Pay back: no debt.")
	elif bool(b.get("in_arrears", false)):
		lines.append("Pay back: not while bills are unpaid.")
	elif i < r_at.size():
		var paid := int(r_at[i][0])
		var after := int(r_at[i][1])
		if paid <= 0:
			lines.append("Pay back: nothing spare (keeps %s for a day of bills)." % money_short(int(b.get("day_need", 0))))
		elif paid < amt and paid >= debt:
			lines.append("Pay back %s: the whole debt; saves %s a year." % [money_short(paid), money_short(interest - after)])
		elif paid < amt:
			lines.append("Pay back: only %s (keeps a day of bills); saves %s a year." % [money_short(paid), money_short(interest - after)])
		else:
			lines.append("Pay back %s: saves %s a year." % [money_short(amt), money_short(interest - after)])
	note.text = " ".join(lines)
	var bb: Button = bw.borrow
	bb.disabled = why != ""
	bb.tooltip_text = why
	(bw.repay as Button).disabled = debt <= 0 or bool(b.get("in_arrears", false)) or (i < r_at.size() and int(r_at[i][0]) <= 0)

func _build_goods(body: VBoxContainer) -> void:
	var h := EUI.hbox(body, 3)
	EUI.heading(h, "Subsidies & reserves")
	EUI.spacer(h)
	EUI.note(h, "pick a good")
	var g := EUI.grid(body, PICK_COLS, 2)
	for i in DE.G:
		var b := EUI.button(g, String(PICK_NAMES.get(DE.GOOD_IDS[i], DE.GOOD_NAMES[i])), 15)
		b.name = "Pick_" + String(DE.GOOD_IDS[i])
		b.visible = DE.good_shown(i) and i != DE.FREIGHT  # freight: never subsidised or stockpiled (a service; its lever is the Freight page cap)
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var gi: int = i
		b.pressed.connect(func(): pick(gi))
		pick_buttons.append(b)
	var cols := EUI.hbox(body, 6)
	var left := _col(cols)
	var sh := EUI.hbox(left, 3)
	sub_title = EUI.cell(sh, "", 60)
	sub_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lock_row(left, sh, "subsidy", "econ_set_subsidy")
	_lever(left, "subsidy", "Subsidy", "econ_set_subsidy", _pct_fmt(), SUB_STEP, 0, DE.SUBSIDY_MAX_BP,
		func(v): return CE.set_subsidy(tick(), String(DE.GOOD_IDS[picked]), v), _fx_subsidy,
		"The treasury pays producers this share of the price of every unit sold.")
	var right := _col(cols)
	var rh := EUI.hbox(right, 3)
	res_title = EUI.cell(rh, "", 60)
	res_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lock_row(right, rh, "reserve", "econ_set_reserve")
	_lever(right, "reserve", "Reserve", "econ_set_reserve", func(v): return EUI.num(v), RES_STEP, 0, RES_HI,
		func(v): return CE.set_reserve(tick(), String(DE.GOOD_IDS[picked]), v), _fx_reserve,
		"The state office sells only what is above this. Workshops and families leave a number you set yourself alone.")
	var ap: Button = lv.reserve.ap
	auto_res = EUI.button(ap.get_parent(), "Auto", 15)       # small-5: the way back from a number of your own
	auto_res.name = "AutoReserve"
	auto_res.tooltip_text = "The town sets this number itself again, as it did when the charter was signed."
	auto_res.visible = false
	ap.get_parent().move_child(auto_res, ap.get_index() + 1)
	auto_res.pressed.connect(_auto_reserve)

func _build_effect() -> void:
	var c := EUI.card(self)
	var h := EUI.hbox(c, 4)
	var t := EUI.label(h, "Expected")
	t.add_theme_color_override(&"font_color", P.BRASS[1])
	GameTheme.set_min(t, Vector2(42, 0))
	var v := EUI.vbox(h, 1)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fx_a = _fx_line(v)
	fx_a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fx_b = _fx_line(v)
	fx_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fx_b.add_theme_color_override(&"font_color", EUI.MUTED)
	_idle_effect()

## A line of the Expected box: long words go on to the next line, so an estimate is always read whole. Broken by hand
## (set_note): an autowrapping label asks for a very tall box until it is laid out, and pushed the page off the screen.
static func _fx_line(parent: Control) -> Label:
	return EUI.label(parent, "")

func _set_fx(a: String, b: String) -> void:
	GameTheme.set_note(fx_a, a, FX_W)
	GameTheme.set_note(fx_b, b, FX_W)

func _idle_effect() -> void:
	_set_fx("Change a lever with - and + (Shift-click: 10 steps) to see its effect here before you apply it.",
		"Revenue and costs move at once; spending reacts within a day; prices and jobs over the next quarters.")

## One lever row: [name] [- plaque +] [Apply] [estimate]. `shared`: no Apply of its own (a tax: the card's TaxApply).
func _lever(parent: Control, key: String, label: String, ty: String, fmt: Callable, step: int, lo: int, hi: int,
		make: Callable, fx: Callable, tip: String, plaque_w := PCT_PLAQUE, name_w := NAME_W, shared := false) -> Dictionary:
	var row := EUI.hbox(parent, 3)
	row.name = "Row_" + key
	var nl := EUI.cell(row, label, name_w)
	nl.mouse_filter = Control.MOUSE_FILTER_PASS
	nl.tooltip_text = tip
	var st = EconStepper.new()
	st.name = "Step_" + key
	st.setup(0, step, lo, hi, fmt)
	st.set_plaque_width(plaque_w)
	row.add_child(st)
	var ap: Button = null
	if shared:
		tax_keys.append(key)
	else:
		ap = EUI.button(row, "Apply", 15)
		ap.name = "Apply_" + key
		ap.disabled = true
	var dl := EUI.cell(row, "", 40, true)
	dl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dl.mouse_filter = Control.MOUSE_FILTER_PASS
	var d := {"key": key, "ty": ty, "st": st, "ap": ap, "dl": dl, "cur": 0, "dirty": false, "make": make, "fx": fx}
	st.changed.connect(func(v): _changed(d, v))
	if ap != null:
		ap.pressed.connect(func(): _apply(d))
	lv[key] = d
	return d

## Brass "Run by ..." line (full column width, under the group heading) + "Hand back" at the end of the heading row
## `head` (shown only while the player holds some of the group's settings from the official). Hidden while nobody
## else runs the lever.
func _lock_row(parent: Control, head: HBoxContainer, group: String, ty: String) -> void:
	var pc := PanelContainer.new()
	pc.name = "Lock_" + group
	pc.theme_type_variation = &"SlotSelected"
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pc.mouse_filter = Control.MOUSE_FILTER_PASS
	parent.add_child(pc)
	var row := pc
	var l := EUI.cell(pc, "", 40)
	var b := EUI.button(head, "Hand back", 15)
	b.name = "HandBack_" + group
	var lk := {"row": row, "pc": pc, "label": l, "btn": b, "role_id": "", "ty": ty, "keys": []}
	b.pressed.connect(func():
		if String(lk.role_id) != "":
			for k in lk.keys:
				hand_back(String(lk.role_id), String(k)))
	row.visible = false
	b.visible = false
	locks[group] = lk

func _pct_fmt() -> Callable:
	return func(v): return EUI.pct(v)

func _money_fmt(off_at_zero: bool) -> Callable:
	return func(v): return "off" if off_at_zero and v == 0 else _bare(money(v))

## Money text without the currency symbol (tight cells; the heading names the currency).
func _bare(t: String) -> String:
	var sy := EUI.sym(snap)
	return t.trim_suffix(" " + sy) if sy != "" else t

# --- Update -----------------------------------------------------------------------------------------------------

func update(s: Dictionary) -> void:
	_update_budget(s)
	var tax := _tax()
	var cls: Array = tax.get("income_cls", [])
	_set_cur("inc_all", int(tax.get("income", 0)))
	for c in DE.CLS_COUNT:
		_set_cur("inc%d" % c, int(cls[c]) if c < cls.size() else 0)
	for i in range(1, 4):
		_set_cur(String(DE.TAX_WHICH[i]), int(tax.get(DE.TAX_WHICH[i], 0)))
	var bank: Dictionary = s.get("bank", {})
	_set_cur("rate", int(bank.get("rate_bp", (s.get("ind", {}) as Dictionary).get("rate_bp", 0))))
	var on := bool(bank.get("auto", false))
	auto_btn.set_pressed_no_signal(on)
	auto_btn.text = "Auto: on" if on else "Auto: off"
	auto_btn.tooltip_text = ("The central bank sets the rate itself, following inflation and jobs. Press to set it yourself."
		if on else "You set the rate. Press to let the central bank set it (auto).")
	var gov: Dictionary = s.get("gov", {})
	_set_cur("min_wage", int(gov.get("min_wage", 0)))
	_set_cur("benefit", int(gov.get("benefit", 0)))
	var pw: Array = gov.get("pub_wage", [])
	for c in DE.WORK_CLS:
		_set_cur("pub%d" % c, int(pw[c]) if c < pw.size() else 0)
	wage_note.text = ("%s a day" % EUI.sym(s)) if EUI.sym(s) != "" else "a day"
	_update_borrow(s)
	_update_goods()
	for g in locks:
		_update_lock(g)
	if last_key != "" and lv.has(last_key) and bool(lv[last_key].dirty):
		_show_effect(lv[last_key])
	else:
		last_key = ""
		_idle_effect()
	_update_tax_gap()     # lane fs-fix-econ #7: after every lever's new value (the spending ones come after the taxes)

## New snapshot value for a lever: a pending (not yet applied) edit survives; everything else shows the snapshot.
func _set_cur(key: String, v: int) -> void:
	var d: Dictionary = lv[key]
	d.cur = v
	if not bool(d.dirty):
		d.st.set_value(v)
	_mark(d)

func _mark(d: Dictionary) -> void:
	d.dirty = int(d.st.value) != int(d.cur)
	if d.ap != null:
		(d.ap as Button).disabled = not bool(d.dirty)
		if String(d.key) in SPEND_KEYS:
			_update_tax_gap()
	else:
		_update_tax_apply()
	var pl: Label = d.st.plaque
	if bool(d.dirty):
		pl.add_theme_color_override(&"font_color", P.BRASS[1])
	else:
		pl.remove_theme_color_override(&"font_color")
	var r: Array = (d.fx as Callable).call(int(d.st.value))
	var dl: Label = d.dl
	dl.text = String(r[0]).replace(" " + EUI.sym(snap), "") if EUI.sym(snap) != "" else String(r[0])
	dl.tooltip_text = String(r[1]) + "\n" + String(r[2])
	dl.add_theme_color_override(&"font_color", P.BRASS[1] if bool(d.dirty) else EUI.MUTED)

func _changed(d: Dictionary, _v: int) -> void:
	_mark(d)
	last_key = String(d.key)
	_show_effect(d)

func _show_effect(d: Dictionary) -> void:
	var r: Array = (d.fx as Callable).call(int(d.st.value))
	var own := owner_of((d.make as Callable).call(int(d.st.value)))
	_set_fx(String(r[1]), String(r[2]) + (("  Run by the %s: Apply overrules them (they stay on)." % String(own.role_name).to_lower())
		if not own.is_empty() and not bool(own.get("held", false)) else ("  Set by you." if not own.is_empty() else "")))

func _apply(d: Dictionary) -> void:
	if not bool(d.dirty):
		return
	if d.ap == null:
		_apply_taxes()
		return
	var cmd: Dictionary = (d.make as Callable).call(int(d.st.value))
	if not cmd.is_empty():
		_remember_sent(String(d.key), int(d.st.value))
	send(cmd)
	d.dirty = false
	(d.ap as Button).disabled = true
	_update_tax_gap()
	if not cmd.is_empty():
		status("Sent: %s. It takes effect within the hour." % GameTheme.note_text(fx_a).get_slice(":", 0))

## Tax keys with a pending (changed, not sent) rate, in TAX_KEYS order.
func pending_taxes() -> Array:
	var out: Array = []
	for k in tax_keys:
		if bool(lv[k].dirty):
			out.append(k)
	return out

func _update_tax_apply() -> void:
	if tax_apply == null:
		return
	var n := pending_taxes().size()
	tax_apply.disabled = n == 0
	tax_pending.text = "" if n == 0 else ("1 rate not sent yet" if n == 1 else "%d rates not sent yet" % n)
	tax_pending.add_theme_color_override(&"font_color", P.BRASS[1] if n > 0 else EUI.MUTED)
	_update_tax_gap()

## The yearly balance at the rates on the card: the strip's balance plus each pending tax's estimate a year.
## Lane fs-fix-econ #7: the warning also moves with the spending levers on this page (benefit, public wages: their
## pending edits, as the taxes'), and it stays live after Apply. The sim's yearly balance is an average over closed
## days (rate_days), so a rate sent today reached it only a share at a time (days at the new rate / rate_days): the
## warning read the old balance for days after Apply (stale until a closed day or a reopen). Each sent change keeps
## its yearly estimate here until the closed days at the new rate fill the window (sent_y).
func tax_gap_y() -> int:
	var d := _income_dd(_income_after())
	for k in pending_taxes():
		if not String(k).begins_with("inc"):
			d += _tax_dd(String(k), int(lv[k].st.value))
	for k in SPEND_KEYS:
		if lv.has(k) and bool(lv[k].dirty):
			d -= _spend_dd(String(k), int(lv[k].st.value))
	return bud_bal + int(roundf(d * DE.YEAR_DAYS + _sent_raw()))     # rounded once: Apply moves d into the sent part

## A tax or a spending lever the warning follows is moved and not sent yet ("At the rates you set ... would be").
func pending_gap() -> bool:
	if not pending_taxes().is_empty():
		return true
	for k in SPEND_KEYS:
		if lv.has(k) and bool(lv[k].dirty):
			return true
	return false

## Spending levers the warning follows: each one's change a day if moved to v (the same estimates the rows show).
const SPEND_KEYS := ["benefit", "pub0", "pub1", "pub2"]
func _spend_dd(key: String, v: int) -> float:
	var old := int(lv[key].cur)
	if key == "benefit":
		return float(_unemployed()) * float(v - old)
	if key.begins_with("pub"):
		return float(_ai("labor", "public", int(key.substr(3)))) * float(v - old)
	return 0.0

## Sent changes not yet fully in the sim's yearly rate: [econ day sent, change a day (+ = more for the treasury)].
var sent: Array = []

## The part of the sent changes the sim's yearly balance does not show yet, a year: each one's estimate x the share
## of the rate window (rate_days closed days) still at the old rate. An entry whose window is full is dropped.
func sent_y() -> int:
	return int(roundf(_sent_raw()))

func _sent_raw() -> float:
	var days := int(((snap.get("gov", {}) as Dictionary).get("budget", {}) as Dictionary).get("rate_days", 0))
	var today := int(snap.get("day", 0))
	var y := 0.0
	var keep: Array = []
	for e in sent:
		var n := today - int(e[0])
		if days <= 0 or n >= days:
			continue
		keep.append(e)
		y += float(e[1]) * DE.YEAR_DAYS * float(days - maxi(0, n)) / float(days)
	sent = keep
	return y

## Before a send: remember a lever's yearly change (a tax's revenue or a spending lever's cost) for sent_y.
func _remember_sent(key: String, v: int) -> void:
	var dd := 0.0
	if key in SPEND_KEYS:
		dd = -_spend_dd(key, v)
	elif key == "inc_all" or key.begins_with("inc"):
		return     # income rates go in together (_remember_income)
	else:
		dd = _tax_dd(key, v)
	if absf(dd) >= 1.0:
		sent.append([int(snap.get("day", 0)), dd])

## The treasury now, from an economy snapshot (the state's cash; the charter grant is in it).
static func cash_of(s: Dictionary) -> int:
	return int((s.get("gov", {}) as Dictionary).get("cash", (s.get("ind", {}) as Dictionary).get("treasury", 0)))

## The warning's words for a yearly balance (empty when taxes cover spending). With the treasury (cash >= 0) it also
## says how long the savings cover the gap at that pace (lane fs-econ-4: a new town starts with the charter grant, so
## a deficit is a runway, not a crisis): days under two years, else whole years.
static func gap_text(money_s: String, bal_y: int, pending: bool, cash: int = -1) -> String:
	if bal_y >= 0:
		return ""
	var t := ("At the rates you set, spending would be %s a year more than taxes bring in." if pending
		else "Spending is %s a year more than taxes bring in.") % money_s
	if cash < 0:
		return t
	if cash == 0:
		return t + " The treasury is empty."
	var days: int = int(float(cash) * DE.YEAR_DAYS / float(-bal_y))
	if days < 1:
		return t + " Savings cover less than a day."
	if days < 2 * DE.YEAR_DAYS:
		return t + (" Savings cover about 1 day." if days == 1 else " Savings cover about %d days." % days)
	if days >= 100 * DE.YEAR_DAYS:
		return t + " Savings cover it for more than 100 years."
	return t + " Savings cover about %d years." % (days / DE.YEAR_DAYS)

func _update_tax_gap() -> void:
	if tax_gap == null:
		return
	var pend := pending_gap()
	var g := tax_gap_y()
	var t := gap_text(money(-g), g, pend, bud_cash) if bud_ok else ""
	tax_gap.text = t
	tax_gap.visible = t != ""
	var sy := sent_y()
	tax_gap.tooltip_text = ("Revenue - spending - interest a year (the Budget strip's Balance: %s)%s%s. %s "
		+ "to close it, or borrow.") % [money(bud_bal),
		(", with the rates sent but not yet in the closed days: %s" % money(bud_bal + sy)) if sy != 0 else "",
		(", with the rates not sent yet: %s" % money(g)) if pend else "",
		"Tax is high already: cut spending" if preload("res://ui/econ/page_overview.gd").taxes_high(snap) else "Raise a tax or cut spending"]

## Treasury change a day if tax key moved to v (the same estimates the rows show). The all-classes rate scales the
## whole schedule (government.set_tax: class rate x v / headline, capped), so it is modelled that way.
func _tax_dd(key: String, v: int) -> float:
	var i := DE.TAX_WHICH.find(key)
	if i <= 0:
		return 0.0
	var old := int(lv[key].cur)
	var rev := _flow("tax_" + key)
	if old > 0:
		return rev * float(v - old) / float(old)
	if key == "profit":
		var pq := 0.0
		for p in (snap.get("firms", {}) as Dictionary).get("profit_q", []):
			pq += maxf(0.0, float(p))
		return pq / DE.QUARTER_DAYS * float(v) / 10000.0
	return 0.0

## The class rates the pending income edits would leave, in the order the one Apply sends them: the all-classes rate
## first (scales the schedule as government.set_tax does), then each changed class rate.
func _income_after(all_v: int = -1) -> Array:
	var cls: Array = _tax().get("income_cls", [])
	var head := int(_tax().get("income", 0))
	var cap := int(DE.TAX_CAP_BP[0])
	var out: Array = []
	var v := all_v if all_v >= 0 else (int(lv.inc_all.st.value) if bool(lv.inc_all.dirty) else -1)
	for c in DE.CLS_COUNT:
		var o := int(cls[c]) if c < cls.size() else 0
		if v >= 0:
			o = clampi(o * v / head if head > 0 else v, 0, cap)
		if all_v < 0 and bool(lv["inc%d" % c].dirty):
			o = int(lv["inc%d" % c].st.value)
		out.append(o)
	return out

## Income tax a day at class rates nr against today's (the rows' estimate: class base x yesterday's scale).
func _income_dd(nr: Array) -> float:
	var cls: Array = _tax().get("income_cls", [])
	var k := _income_k()
	var dd := 0.0
	for c in DE.CLS_COUNT:
		var o := int(cls[c]) if c < cls.size() else 0
		dd += _cls_base(c) * k * float(int(nr[c]) - o) / 10000.0
	return dd

## The card's one Apply: every pending tax as its own econ_set_tax (all classes first, then each class, then profit,
## sales, land), the same commands the per-row Apply buttons used to send.
func _apply_taxes() -> void:
	var keys := pending_taxes()
	var n := 0
	var inc := _income_dd(_income_after())
	if absf(inc) >= 1.0:
		sent.append([int(snap.get("day", 0)), inc])
	for k in keys:
		if not String(k).begins_with("inc"):
			_remember_sent(String(k), int(lv[k].st.value))
	for k in keys:
		var d: Dictionary = lv[k]
		var cmd: Dictionary = (d.make as Callable).call(int(d.st.value))
		send(cmd)
		d.dirty = false
		if not cmd.is_empty():
			n += 1
	_update_tax_apply()
	if n > 0:
		status(("Sent 1 tax rate. It takes effect within the hour." if n == 1
			else "Sent %d tax rates. They take effect within the hour." % n))

func _toggle_auto() -> void:
	var on := not bool((snap.get("bank", {}) as Dictionary).get("auto", false))
	auto_btn.set_pressed_no_signal(on)
	_set_fx("Auto rate on: the central bank sets the rate each meeting, following inflation and jobs." if on
		else "Auto rate off: the rate stays where you set it.", "The bank's moves show in the news.")
	send(CE.set_rate_auto(tick(), on))

func _update_lock(group: String) -> void:
	var lk: Dictionary = locks[group]
	var row: Dictionary = EUI.owner_row(snap, String(lk.ty))
	if group == "reserve":
		row = {}
		var own := owner_of(CE.set_reserve(0, String(DE.GOOD_IDS[picked]), 0))
		if not own.is_empty():
			row = _role_row(int(own.role))
	(lk.row as Control).visible = not row.is_empty()
	(lk.btn as Control).visible = false
	lk.keys = []
	if row.is_empty():
		lk.role_id = ""
		return
	var off: Dictionary = row.get("official", {})
	var r := int(row.get("role", -1))
	lk.role_id = String(row.get("id", DE.ROLE_IDS[r] if r >= 0 and r < DE.ROLE_COUNT else ""))
	var role_name := String(row.get("name", EUI.role_name(r)))
	var style := EUI.style_text(String(off.get("style", "")))
	var t := "Run by %s, %s%s" % [String(off.get("name", "an official")), role_name, (" (%s)" % style) if style != "" else ""]
	var mine: Array = []
	for h in row.get("held", []):
		var k := String((h as Dictionary).get("key", ""))
		if k.get_slice(":", 0) in GROUP_KEYS.get(group, []):
			lk.keys.append(k)
			mine.append(String((h as Dictionary).get("label", k)))
	if not mine.is_empty():
		t += "   Set by you: " + ", ".join(mine)
	(lk.label as Label).text = t
	(lk.pc as Control).tooltip_text = t + "\nThe levers still work: Apply overrules the official, who stays on. What you set stays yours until you hand it back."
	(lk.btn as Control).visible = not mine.is_empty()
	(lk.btn as Button).tooltip_text = "Give %s back to the %s." % [", ".join(mine), role_name.to_lower()]

func _role_row(r: int) -> Dictionary:
	for row in (snap.get("officials", {}) as Dictionary).get("roles", []):
		if int(row.get("role", -1)) == r:
			return row
	return {}

## Budget strip: gov.budget (a year) when the sim gives it, else yesterday's ledger flows x YEAR_DAYS.
func _update_budget(s: Dictionary) -> void:
	var gov: Dictionary = s.get("gov", {})
	var b: Dictionary = gov.get("budget", {})
	var rev := {}
	var spend := {}
	var interest := 0
	var est := false
	var days := -1               # closed days behind the yearly rate (-1 = not given)
	if b.has("rev_rate") and b.has("spend_rate"):
		rev = b.rev_rate
		spend = b.spend_rate
		interest = int(b.get("interest", 0))
		days = int(b.get("rate_days", DE.YEAR_DAYS))
	elif b.has("rev") and b.has("spend"):
		rev = b.rev
		spend = b.spend
		interest = int(b.get("interest", 0))
	else:
		est = true
		for k in _flows():
			var v := int(_flows()[k]) * DE.YEAR_DAYS
			if String(k).begins_with("tax_"):
				rev[k] = v
			elif String(k) == "interest_loan":
				interest = v
			elif String(k) in ["wage_public", "benefit", "contract_pay", "subsidy", "official_salary"]:
				spend[k] = v
	var rt := _sum_d(rev)
	var st := _sum_d(spend)
	var bal := rt - st - interest
	var debt := int(gov.get("debt", (s.get("ind", {}) as Dictionary).get("gov_debt", 0)))
	var pending := days == 0     # no full day closed yet: no yearly rate to show
	bud_bal = int(b.bal_rate) if b.has("bal_rate") else bal     # the sim's own yearly balance (the Overview's too)
	bud_ok = not pending and not est
	bud_cash = cash_of(s)
	budget_cells.rev.text = "Revenue " + ("-" if pending else money_short(rt))
	budget_cells.rev.tooltip_text = "Revenue a year:\n" + _lines(rev)
	budget_cells.spend.text = "Spending " + ("-" if pending else money_short(st))
	budget_cells.spend.tooltip_text = "Spending a year:\n" + _lines(spend) + "\nClick: see where the money goes."
	budget_cells.interest.text = "Interest " + money_short(interest)
	budget_cells.interest.tooltip_text = "Interest on the government's debt, a year (debt x the bank's rate for the state)."
	budget_cells.balance.text = "Balance " + ("-" if pending else ("+" if bal > 0 else "") + money_short(bal))
	budget_cells.balance.add_theme_color_override(&"font_color", EUI.MUTED if pending else EUI.trend_color(bal))
	budget_cells.balance.tooltip_text = "Revenue - spending - interest, a year. Treasury now: %s." % money(bud_cash)
	budget_cells.debt.text = "Debt " + money_short(debt)
	budget_cells.debt.tooltip_text = "Government debt: %s." % money(debt)
	budget_head.tooltip_text = _rate_tip(est, days)
	if spend_list != null:
		spend_list.show_budget(spend, b.get("spend_prev", {}) if not est else {}, interest, pending)

## How the yearly rate was made (v021-govborrow: a rate a year, not this year so far).
static func _rate_tip(est: bool, days: int) -> String:
	if est:
		return "Estimated from yesterday's flows x %d days." % DE.YEAR_DAYS
	if days < 0:
		return "This year's budget so far."
	if days == 0:
		return "The budget a year shows once the first economy day ends (interest and debt are live)."
	if days >= DE.YEAR_DAYS:
		return "The last %d days: a year at today's pace (interest at today's debt)." % DE.YEAR_DAYS
	return "A year at the pace of the %d day%s so far (x %d / %d; interest at today's debt)." % [days,
		"" if days == 1 else "s", DE.YEAR_DAYS, days]

const FLOW_NAMES := {"tax_income": "Income tax", "tax_profit": "Profit tax", "tax_sales": "Sales tax", "tax_land": "Land tax",
	"state_sale": "State sales", "wage_public": "Public wages", "benefit": "Benefit", "contract_pay": "Contracts",
	"subsidy": "Subsidies", "official_salary": "Officials' pay", "sale_gov": "State purchases", "interest_loan": "Interest"}

func _lines(d: Dictionary) -> String:
	var out: Array = []
	for k in d:
		out.append("  %s: %s" % [String(FLOW_NAMES.get(k, String(k).capitalize())), money(int(d[k]))])
	return "\n".join(out) if not out.is_empty() else "  (none yet)"

static func _sum_d(d: Dictionary) -> int:
	var t := 0
	for k in d:
		t += int(d[k])
	return t

## Show the subsidy / reserve rows for good g (the picker's carved buttons call this).
func pick(g: int) -> void:
	picked = clampi(g, 0, DE.G - 1)
	lv.subsidy.dirty = false
	lv.reserve.dirty = false
	_update_goods()
	_update_lock("subsidy")
	_update_lock("reserve")
	if last_key in ["subsidy", "reserve"]:
		last_key = ""
		_idle_effect()

func _update_goods() -> void:
	var gov: Dictionary = snap.get("gov", {})
	var sub: Array = gov.get("subsidy", [])
	var res: Array = gov.get("reserve", [])
	for i in pick_buttons.size():
		var b: Button = pick_buttons[i]
		b.set_pressed_no_signal(i == picked)
		var sv := int(sub[i]) if i < sub.size() else 0
		var r := DE.res_of(i)
		var rv := int(res[r]) if r >= 0 and r < res.size() else 0
		b.text = String(PICK_NAMES.get(DE.GOOD_IDS[i], DE.GOOD_NAMES[i])) + ("*" if sv > 0 or rv > 0 else "")
		b.tooltip_text = "%s: price %s, subsidy %s, reserve %s" % [DE.GOOD_NAMES[i], money(_price(i)), EUI.pct(sv),
			EUI.num(rv) if r >= 0 else "-"]
	var nm := String(DE.GOOD_NAMES[picked])
	sub_title.text = "%s: price %s" % [nm, money(_price(picked))]
	var rr := DE.res_of(picked)
	_set_cur("subsidy", int(sub[picked]) if picked < sub.size() else 0)
	auto_res.visible = rr >= 0 and _own_reserve(gov, rr)       # first: the text beside it is shorter while it shows
	_set_cur("reserve", int(res[rr]) if rr >= 0 and rr < res.size() else 0)
	if rr < 0:
		lv.reserve.st.set_disabled(true)
		lv.reserve.ap.disabled = true
	res_title.text = ("%s in stock: the state keeps a reserve" % nm) if rr >= 0 else ("%s is a service: no stock to reserve" % nm)

## Did the player set the reserve of resource r himself? (JSON may bring the list as floats.)
static func _own_reserve(gov: Dictionary, r: int) -> bool:
	for q in gov.get("reserve_own", []):
		if int(q) == r:
			return true
	return false

func _auto_reserve() -> void:
	lv.reserve.dirty = false
	lv.reserve.st.set_value(int(lv.reserve.cur))
	auto_res.visible = false                    # the next snapshot shows it again if the order was refused
	_mark(lv.reserve)
	send(CE.set_reserve_auto(tick(), String(DE.GOOD_IDS[picked])))
	status("Sent: the town sets the %s reserve again. It takes effect within the hour." % String(DE.GOOD_NAMES[picked]).to_lower())

# --- Snapshot reads -----------------------------------------------------------------------------------------------

func _tax() -> Dictionary:
	return (snap.get("gov", {}) as Dictionary).get("tax", {})

func _flows() -> Dictionary:
	return (snap.get("ledger", {}) as Dictionary).get("flows_prev_day", {})

func _flow(tag: String) -> float:
	return float(_flows().get(tag, 0))

func _ai(part: String, key: String, i: int) -> int:
	var a: Array = (snap.get(part, {}) as Dictionary).get(key, [])
	return int(a[i]) if i >= 0 and i < a.size() else 0

func _price(g: int) -> int:
	return _ai("market", "price", g)

## Taxable income a day of class c (mills): market wage x employed; owners: income x members (hh.income ext).
func _cls_base(c: int) -> float:
	if c < DE.WORK_CLS:
		return float(_ai("labor", "wage", c)) * float(_ai("hh", "emp", c))
	return float(_ai("hh", "income", c)) * float(_ai("hh", "pop", c))

## Scale so the per-class split adds up to yesterday's income tax (1.0 when unknown).
func _income_k() -> float:
	var cls: Array = _tax().get("income_cls", [])
	var w := 0.0
	for c in DE.CLS_COUNT:
		w += float(int(cls[c]) if c < cls.size() else 0) * _cls_base(c) / 10000.0
	var f := _flow("tax_income")
	return f / w if w > 0.0 and f > 0.0 else 1.0

func _ms(m: float, signed := true) -> String:
	var v := int(roundf(m))
	return ("+" if signed and v > 0 else "") + money_short(v)

func _unemployed() -> int:
	var t := 0
	for c in DE.CLS_COUNT:
		t += maxi(0, _ai("hh", "lf", c) - _ai("hh", "emp", c))
	return t

# --- Instant estimates: fx(v) -> [short cell, line 1, line 2] -----------------------------------------------------

func _fx_income(c: int, v: int) -> Array:
	var d: Dictionary = lv["inc%d" % c]
	var old := int(d.cur)
	var cname := EUI.class_name_of(c)
	var k := _income_k()
	var rev := _cls_base(c) * k * float(old) / 10000.0
	if v == old:
		return ["%s/day" % _ms(rev, false), "%s pay %s income tax: about %s a day." % [cname, EUI.pct(old), _ms(rev, false)],
			"Raise it for revenue; cut it to leave %s more to spend." % cname]
	var dd := _cls_base(c) * k * float(v - old) / 10000.0
	var n := _ai("hh", "emp", c) if c < DE.WORK_CLS else _ai("hh", "pop", c)
	var per := _cls_base(c) / maxf(1.0, float(n)) * float(absi(v - old)) / 10000.0
	return ["%s/day" % _ms(dd), "%s income tax %s -> %s: %s a day for the treasury." % [cname, EUI.pct(old), EUI.pct(v), _ms(dd)],
		"Each %s %s keeps %s %s a day; their spending reacts within a day." % [cname, "worker" if c < DE.WORK_CLS else "household",
			money(int(per)), "less" if v > old else "more"]]

func _fx_income_all(v: int) -> Array:
	# lane fs-econ-4: the headline rate SCALES every class (government.set_tax), it does not set one flat rate
	var cls: Array = _tax().get("income_cls", [])
	var nr := _income_after(v)
	var dd := _income_dd(nr)
	var parts: Array = []
	var after: Array = []
	for c in DE.CLS_COUNT:
		parts.append("%s %s" % [EUI.class_name_of(c), EUI.pct(int(cls[c]) if c < cls.size() else 0)])
		after.append(EUI.pct(int(nr[c])))
	if v == int(lv.inc_all.cur):
		return ["scales all 4", "Rates now: %s (headline %s)." % [", ".join(parts), EUI.pct(v)],
			"The headline rate scales every class's rate, so the schedule stays progressive."]
	return ["%s/day" % _ms(dd), "Headline income tax %s: classes %s, %s a day for the treasury." % [EUI.pct(v), " / ".join(after), _ms(dd)],
		"Every class's rate scales with it (now %s); spending reacts within a day." % ", ".join(parts)]

func _fx_tax(i: int, v: int) -> Array:
	var which: String = DE.TAX_WHICH[i]
	var old := int(lv[which].cur)
	var rev := _flow("tax_" + which)
	var nm := String({"profit": "Profit tax", "sales": "Sales tax", "land": "Land tax"}[which])
	if v == old:
		return ["%s/day" % _ms(rev, false), "%s %s brings about %s a day." % [nm, EUI.pct(old), _ms(rev, false)], _tax_note(which, 0, 0.0)]
	var dd := 0.0
	if old > 0:
		dd = rev * float(v - old) / float(old)
	elif which == "profit":
		var pq := 0.0
		for p in (snap.get("firms", {}) as Dictionary).get("profit_q", []):
			pq += maxf(0.0, float(p))
		dd = pq / DE.QUARTER_DAYS * float(v) / 10000.0
	return ["%s/day" % _ms(dd), "%s %s -> %s: %s a day for the treasury." % [nm, EUI.pct(old), EUI.pct(v), _ms(dd)],
		_tax_note(which, v - old, dd)]

func _tax_note(which: String, dv: int, dd: float) -> String:
	var more := dv > 0
	match which:
		"profit":
			if dv == 0:
				return "Higher profit tax leaves businesses less to expand and hire with."
			return "Businesses keep %s %s a day: %s over the next quarters." % [_ms(absf(dd), false), "less" if more else "more",
				"fewer expansions and new firms" if more else "more room to expand and hire"]
		"sales":
			var old := int(lv.sales.cur)
			if dv == 0:
				return "Sales tax is added to shop prices: everyone pays it, the poor most of their income."
			var pb := dv * 10000 / (10000 + old)
			return "Shop prices about %s; households pay %s %s a day, so they buy a little %s." % [EUI.pct_signed(pb),
				_ms(absf(dd), false), "more" if more else "less", "less" if more else "more"]
		_:
			return "Paid by owners of land and buildings; rents and costs follow slowly."

func _fx_rate(v: int) -> Array:
	var old := int(lv.rate.cur)
	var led: Dictionary = snap.get("ledger", {})
	var lf := float(led.get("loans_firm", 0))
	var lg := float(led.get("loans_gov", 0))
	var auto := bool((snap.get("bank", {}) as Dictionary).get("auto", false))
	var infl := int((snap.get("ind", {}) as Dictionary).get("infl_bp", 0))
	if v == old:
		return ["real %s" % EUI.pct(old - infl), "Rate %s, inflation %s: real rate %s (%s)." % [EUI.pct(old), EUI.pct(infl),
			EUI.pct(old - infl), "auto" if auto else "manual"],
			"Raise it to cool prices; cut it to get businesses borrowing and hiring."]
	var df := lf * float(v - old) / 10000.0
	var dg := lg * float(v - old) / 10000.0
	return ["%s/year" % _ms(df), "Rate %s -> %s: loans %s; businesses pay %s a year on %s of loans." % [EUI.pct(old), EUI.pct(v),
		"dearer" if v > old else "cheaper", _ms(df), money_short(int(lf))],
		"The treasury pays %s a year on its debt. Borrowing and building react first; inflation follows in about 2 quarters.%s" % [
			_ms(dg), " Auto is on: the bank may move it again at its next meeting." if auto else ""]]

func _fx_min_wage(v: int) -> Array:
	var w0 := _ai("labor", "wage", 0)
	var emp := _ai("hh", "emp", 0)
	if v == 0:
		return ["off" if int(lv.min_wage.cur) == 0 else "no floor", "Minimum wage off: the market sets every wage (Labour earns %s)." % money(w0),
			"A floor above the market wage raises Labour pay but makes hiring dearer."]
	if v <= w0:
		return ["below market", "Minimum wage %s: below the Labour wage (%s), no effect today." % [money(v), money(w0)],
			"It becomes a floor if wages fall in a slump."]
	var extra := float(emp) * float(v - w0)
	return ["%s/day" % _ms(extra), "Minimum wage %s: %s above the Labour wage (%s)." % [money(v), EUI.pct((v - w0) * 10000 / maxi(1, w0)), money(w0)],
		"Labour pay rises by up to %s a day in total; businesses that can't afford it hire fewer or lay off." % _ms(extra, false)]

func _fx_benefit(v: int) -> Array:
	var old := int(lv.benefit.cur)
	var u := _unemployed()
	var cost := float(u) * float(v)
	if v == old:
		return ["%s/day" % _ms(cost, false), "%s out of work: the benefit costs about %s a day." % [EUI.num(u), _ms(cost, false)],
			"It keeps spending up in a slump; it is paid from the treasury."]
	return ["%s/day" % _ms(float(u) * float(v - old)), "Benefit %s -> %s a day: %s people out of work cost %s a day (%s)." % [money(old), money(v),
		EUI.num(u), _ms(cost, false), _ms(float(u) * float(v - old))],
		"A higher benefit keeps spending up when jobs are scarce; a lower one saves the treasury."]

func _fx_pub(c: int, v: int) -> Array:
	var old := int(lv["pub%d" % c].cur)
	var n := _ai("labor", "public", c)
	var mkt := _ai("labor", "wage", c)
	var cname := EUI.class_name_of(c)
	if v == old:
		return ["market %s" % money(mkt), "%s public jobs at %s a day (market wage %s)." % [EUI.num(n), money(old), money(mkt)],
			"Businesses must pay close to the public wage to keep %s workers." % cname]
	return ["%s/day" % _ms(float(n) * float(v - old)), "Public %s wage %s -> %s: payroll %s a day (%s jobs)." % [cname, money(old), money(v),
		_ms(float(n) * float(v - old)), EUI.num(n)],
		"Market %s wage is %s: %s" % [cname, money(mkt), "businesses must raise pay to keep staff." if v > mkt else "public jobs pay less than businesses."]]

func _units(g: int) -> float:
	var m: Dictionary = snap.get("market", {})
	var a: Array = m.get("sales_ema", m.get("supply", []))
	return float(a[g]) if g < a.size() else 0.0

func _fx_subsidy(v: int) -> Array:
	var old := int(lv.subsidy.cur)
	var nm := String(DE.GOOD_NAMES[picked])
	var day := float(_price(picked)) * _units(picked)
	if v == old:
		return ["%s/day" % _ms(day * float(old) / 10000.0, false) if old > 0 else "none",
			"%s subsidy %s: costs about %s a day at today's sales." % [nm, EUI.pct(old), _ms(day * float(old) / 10000.0, false)],
			"Producers get a share of the price back on each unit: they make more and the price eases."]
	return ["%s/day" % _ms(day * float(v - old) / 10000.0), "%s subsidy %s -> %s: about %s a day at today's sales." % [nm, EUI.pct(old), EUI.pct(v),
		_ms(day * float(v) / 10000.0, false)],
		"Producers %s; the price %s over the next days." % ["make more" if v > old else "make less", "eases" if v > old else "firms up"]]

func _fx_reserve(v: int) -> Array:
	var old := int(lv.reserve.cur)
	var nm := String(DE.GOOD_NAMES[picked]).to_lower()
	if DE.res_of(picked) < 0:
		return ["-", "%s can't be stored." % String(DE.GOOD_NAMES[picked]), "Reserves are for goods the colony keeps in stock."]
	var tight := auto_res != null and auto_res.visible       # Auto takes the room of "keeps 1,234" (small-5)
	if v == old:
		return ["yours" if tight else "keeps %s" % EUI.num(old), "The state keeps %s %s in stock." % [EUI.num(old), nm],
			"The reserve is not sold, but the town's own power stations may burn it." if DE.res_of(picked) == DE.Defs.Res.COAL
			else "It sells only what is above the reserve, and buys up to a number you set yourself."]
	var dv := v - old
	var short := ("+" if dv > 0 else "-") + EUI.num(absi(dv)) if tight else "%s %s" % ["buys" if dv > 0 else "frees", EUI.num(absi(dv))]
	return [short, "%s reserve %s -> %s: %s %s %s (about %s)." % [String(DE.GOOD_NAMES[picked]),
		EUI.num(old), EUI.num(v), "buys" if dv > 0 else "releases", EUI.num(absi(dv)), nm, money(absi(dv) * _price(picked))],
		"Held back from the market until a shortage; %s" % ("a bigger reserve can raise the price now." if dv > 0 else "the extra goes on sale.")]

# --- Tests ------------------------------------------------------------------------------------------------------

## Drives the real controls: stepper +1 then Apply (or a toggle / picker / take-back button). Values follow
## tools/econ_ui_fake.gd ("early": no officials; "crash": finance, governor, works and labour filled).
func test_actions() -> Array:
	var step := func(key: String) -> void:
		lv[key].st.nudge(1)
		(lv[key].ap as Button if lv[key].ap != null else tax_apply).pressed.emit()
	return [
		{"name": "income tax Labour", "scenario": "early", "do": func(): step.call("inc0"),
			"expect": [{"type": "econ_set_tax", "which": "income", "cls": 0, "bp": 1050}]},
		{"name": "income tax all classes", "scenario": "early", "do": func(): step.call("inc_all"),
			"expect": [{"type": "econ_set_tax", "which": "income", "cls": -1, "bp": 1550}]},
		{"name": "profit tax", "scenario": "early", "do": func(): step.call("profit"),
			"expect": [{"type": "econ_set_tax", "which": "profit", "bp": 2050}]},
		{"name": "sales tax", "scenario": "early", "do": func(): step.call("sales"),
			"expect": [{"type": "econ_set_tax", "which": "sales", "bp": 550}]},
		{"name": "land tax", "scenario": "early", "do": func(): step.call("land"),
			"expect": [{"type": "econ_set_tax", "which": "land", "bp": 60}]},
		{"name": "interest rate", "scenario": "early", "do": func(): step.call("rate"),
			"expect": [{"type": "econ_set_rate", "bp": 425}]},
		{"name": "auto rate off", "scenario": "early", "do": func(): auto_btn.pressed.emit(),
			"expect": [{"type": "econ_set_rate_auto", "on": false}]},
		{"name": "minimum wage", "scenario": "early", "do": func(): step.call("min_wage"),
			"expect": [{"type": "econ_set_min_wage", "n": 500}]},
		{"name": "benefit", "scenario": "early", "do": func(): step.call("benefit"),
			"expect": [{"type": "econ_set_benefit", "n": 5300}]},
		{"name": "public wage Skilled", "scenario": "early", "do": func(): step.call("pub1"),
			"expect": [{"type": "econ_set_pub_wage", "cls": 1, "n": 22100}]},
		{"name": "subsidy bread", "scenario": "early", "do": func():
			(pick_buttons[DE.good("bread")] as Button).pressed.emit()
			step.call("subsidy"),
			"expect": [{"type": "econ_set_subsidy", "good": "bread", "bp": 250}]},
		{"name": "reserve planks", "scenario": "early", "do": func():
			(pick_buttons[DE.good("planks")] as Button).pressed.emit()
			step.call("reserve"),
			"expect": [{"type": "econ_set_reserve", "good": "planks", "n": 30}]},
		{"name": "reserve planks automatic again", "scenario": "early", "do": func():
			(pick_buttons[DE.good("planks")] as Button).pressed.emit()
			if auto_res.visible:
				auto_res.pressed.emit(),
			"expect": [{"type": "econ_set_reserve", "good": "planks", "n": -1}]},
		{"name": "borrow 10k", "scenario": "early", "do": func(): (bw.borrow as Button).pressed.emit(),
			"expect": [{"type": "econ_gov_borrow", "n": 10000 * DE.MILLS}]},
		{"name": "pay back 25k", "scenario": "crash", "do": func():
			bw.step.nudge(1)
			(bw.repay as Button).pressed.emit(),
			"expect": [{"type": "econ_gov_repay", "n": 25000 * DE.MILLS}]},
		{"name": "overrule income tax (finance minister stays)", "scenario": "crash", "do": func(): step.call("inc0"),
			"expect": [{"type": "econ_set_tax", "which": "income", "cls": 0, "bp": 1250}]},
		{"name": "overrule rate (governor stays)", "scenario": "crash", "do": func(): step.call("rate"),
			"expect": [{"type": "econ_set_rate", "bp": 925}]},
		{"name": "hand back taxes", "scenario": "crash", "do": func():
			locks.tax.role_id = "finance"
			locks.tax.keys = ["tax:income:0"]
			(locks.tax.btn as Button).pressed.emit(),
			"expect": [{"type": "econ_hand_back", "role": "finance", "key": "tax:income:0"}]},
	]
