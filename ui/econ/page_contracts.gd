extends "res://ui/econ/econ_page.gd"
## Contracts board (stage 4, model 8). The state posts a job (build this, or supply X a day for N days) with a
## budget; companies bid with their own workers; Owen awards a bid (or the auto-award rule picks at day end); then
## delivery, late fees, failure and re-tender. Left: the board in three views: Open (every bid with price, days,
## reputation and an Award button; Cancel), Active (winner, price, delivered/qty bar, due, LATE) and History (outcome).
## Right: the "Post a job" form (carved steppers only; budget defaults to an estimate) and the auto-award rule.
## Works minister in office: the header names them; every button still works (the host toasts the overrule and
## they stay on). Auto-award set by the player shows "set by you" and a "Hand back" button (v021-edminister). Reads snap.contracts / gov.cash / market.price / labor.wage / officials only.
## Rows are rebuilt in update() (once per econ hour or after a command), never per frame.

const Contracts = preload("res://sim/econ/contracts.gd")
const LIST_H := 228        # art px of the board list (page body is 235 tall)
const RIGHT_W := 196       # the form column
const ROW_W := 402         # widest board row (list column 404 minus the 2 px scrollbar)
const HIST_MAX := 40       # history rows shown (newest first)
const LABEL_W := 46        # form field label column

var sec := "open"          # board view: "open" | "active" | "history"
var sec_btns := {}         # view id -> Button
var lock_box: HBoxContainer
var lock_label: Label
var take_btn: Button
var list: VBoxContainer
var summary: Label
const SUMMARY_TIP := "Committed = budgets of open contracts + the unpaid part of signed ones.\nA new post needs the treasury (plus what the bank will lend) to cover it."

var f_kind := "build"      # form kind: "build" | "supply"
var kind_btns := {}        # "build"/"supply" -> Button
var bld_row: HBoxContainer
var good_row: HBoxContainer
var per_row: HBoxContainer
var bld_step               # EconStepper: DE.SECTORS index
var good_step              # EconStepper: index into _goods
var per_step               # EconStepper: units a day
var days_step              # EconStepper: deadline days
var budget_step            # EconStepper: mills
var est_note: Label
var post_btn: Button
var _goods: Array = []     # deliverable goods (services cannot be delivered)
var _form_ready := false

var auto_btn: Button
var mode_btns := {}        # "cheapest"/"best_value" -> Button
var _auto_on := false
## v0.2.4 merge-cd (govqa "texts trimmed"): the board's columns are sized from what they show. Column key ->
## [least art px, Label...] of the view being built; _fit_cols widens each column to its longest text.
var _cols := {}
const NOTE_INDENT := 8     # art px: a no-bids note starts under the company names of bid rows (ind 6 + gap 2)
const DAYS_GAP := 6        # art px after the "Days" column, so "Days" and "Reputation" (and a row's days and its bar) never touch
const REP_BAR_W := 30      # the reputation bar in a bid row (its number sits right of it, under "Reputation")
var _auto_mode := "cheapest"

var award_btns := {}       # "cid:fid" -> Button (rebuilt with the board)
var cancel_btns := {}      # cid -> Button

# --- Build ------------------------------------------------------------------------------------------------------

func build() -> void:
	for g in DE.G:
		if not bool(DE.GOOD_SERVICE[g]):
			_goods.append(g)
	var top := EUI.hbox(self, 4)
	EUI.heading(top, "Contracts")
	for id in ["open", "active", "history"]:
		var b := EUI.button(top, String(id).capitalize())
		b.name = "Sec_" + id
		b.toggle_mode = true
		var sid: String = id
		b.pressed.connect(func(): _show_section(sid))
		sec_btns[id] = b
	sec_btns.open.tooltip_text = "Contracts taking bids. Award one by hand, or let auto-award pick at the end of the day."
	sec_btns.active.tooltip_text = "Signed contracts being delivered or built."
	sec_btns.history.tooltip_text = "Finished, failed, cancelled and unbid contracts."
	EUI.spacer(top)
	lock_box = EUI.hbox(top, 4)
	lock_label = EUI.cell(lock_box, "", 190, true)
	lock_label.mouse_filter = Control.MOUSE_FILTER_PASS
	lock_label.add_theme_color_override(&"font_color", EUI.BAD)
	take_btn = EUI.button(lock_box, "Hand back")
	take_btn.name = "HandBack"
	take_btn.tooltip_text = "Give the auto-award rule back to the works minister."
	take_btn.pressed.connect(func(): hand_back("works", "auto_award"))
	lock_box.visible = false

	var body := EUI.hbox(self, 4)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var left := EUI.vbox(body, 1)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list = EUI.scroll(left, Vector2(0, LIST_H))
	var right := EUI.vbox(body, 3)
	GameTheme.set_min(right, Vector2(RIGHT_W, 0))
	_build_form(right)
	_build_auto(right)
	summary = EUI.note(right, "")
	# merge-cd: never trimmed; update() breaks it at a word onto a second line (_break_words), no autowrap
	summary.mouse_filter = Control.MOUSE_FILTER_PASS
	summary.tooltip_text = SUMMARY_TIP
	_set_kind("build")
	_show_section("open")

func short_lists() -> Array:
	return [[list, 0, LIST_H]]

func _build_form(parent: Control) -> void:
	var c := EUI.card(parent)
	EUI.heading(c, "Post a job")
	var kr := EUI.hbox(c, 2)
	for k in ["build", "supply"]:
		var b := EUI.button(kr, String(k).capitalize())
		b.name = "Kind_" + k
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var kk: String = k
		b.pressed.connect(func(): _set_kind(kk))
		kind_btns[k] = b
	kind_btns.build.tooltip_text = "A company builds it with its own crew and materials.\nPaid 25% at award, the rest as the work goes up."
	kind_btns.supply.tooltip_text = "A producer delivers goods to the colony stores every day.\nPaid for what arrives; late days cost the company a fee."
	bld_row = _field(c, "Building")
	bld_step = _stepper(bld_row, 84, true)
	bld_step.setup(maxi(0, DE.sector("housing")), 1, 0, DE.SECTORS.size() - 1, func(v): return _bname(String(DE.SECTORS[v].kind)))
	good_row = _field(c, "Good")
	good_step = _stepper(good_row, 84, true)
	good_step.setup(maxi(0, _goods.find(DE.good("planks"))), 1, 0, _goods.size() - 1, func(v): return EUI.good_name(int(_goods[v])))
	per_row = _field(c, "Per day")
	per_step = _stepper(per_row, 44, false)
	per_step.setup(10, 5, 5, 500, func(v): return EUI.num(v))
	var dr := _field(c, "Days")
	days_step = _stepper(dr, 44, false)
	days_step.setup(6, 1, 1, 60, func(v): return "%d d" % v)
	(dr.get_child(0) as Label).tooltip_text = "Deadline. Late days cost the company 1% of the price each; 3 days late and the job is re-tendered."
	(dr.get_child(0) as Label).mouse_filter = Control.MOUSE_FILTER_PASS
	var br := _field(c, "Budget")
	budget_step = _stepper(br, 84, false)
	budget_step.setup(1000 * DE.MILLS, 100 * DE.MILLS, 100 * DE.MILLS, 10000 * DE.MILLS, func(v): return money_short(v))
	(br.get_child(0) as Label).tooltip_text = "The most the state will pay. Companies whose price is higher do not bid."
	(br.get_child(0) as Label).mouse_filter = Control.MOUSE_FILTER_PASS
	est_note = EUI.note(c, "")
	est_note.clip_text = true
	est_note.mouse_filter = Control.MOUSE_FILTER_PASS
	post_btn = EUI.button(c, "Post contract")
	post_btn.name = "Post"
	post_btn.pressed.connect(_post)
	for st in [bld_step, good_step, per_step, days_step]:
		st.changed.connect(func(_v): _reestimate())

func _build_auto(parent: Control) -> void:
	var c := EUI.card(parent)
	auto_btn = EUI.button(c, "Auto-award: off")
	auto_btn.name = "Auto"
	auto_btn.toggle_mode = true
	auto_btn.tooltip_text = "On: each open contract goes to the rule's pick at the end of the day it was posted.\nOff: you award by hand (the state office's own refill tenders always auto-award, cheapest)."
	auto_btn.pressed.connect(func(): _set_auto(not _auto_on, _auto_mode))
	var r2 := EUI.hbox(c, 2)
	for m in [["cheapest", "Cheapest"], ["best_value", "Best value"]]:
		var b := EUI.button(r2, String(m[1]))
		b.name = "Mode_" + String(m[0])
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var mid: String = m[0]
		b.pressed.connect(func(): _set_auto(_auto_on, mid))
		mode_btns[m[0]] = b
	mode_btns.cheapest.tooltip_text = "Lowest price wins (ties: the faster bid)."
	mode_btns.best_value.tooltip_text = "Price weighed by reputation (up to 20% either way) and delivery time (1% a day)."

## Form row: a fixed label column, then the caller's control.
func _field(parent: Control, text: String) -> HBoxContainer:
	var h := EUI.hbox(parent, 2)
	EUI.cell(h, text, LABEL_W)
	return h

## Carved stepper; `picker` turns -/+ into </> (cycling a list). Plaque text clips so long names never widen the form.
func _stepper(parent: Control, plaque_w: int, picker: bool):
	var st = EconStepper.new()
	parent.add_child(st)
	st.set_plaque_width(plaque_w)
	st.plaque.clip_text = true
	st.plaque.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if picker:
		st.minus.text = "<"
		st.plus.text = ">"
	return st

# --- Update -----------------------------------------------------------------------------------------------------

func update(s: Dictionary) -> void:
	var c: Dictionary = s.get("contracts", {})
	_auto_on = bool(c.get("auto_on", false))
	_auto_mode = String(c.get("auto_mode", "cheapest"))
	_sync_auto()
	var row := EUI.owner_row(s, "econ_post_contract")
	lock_box.visible = not row.is_empty()
	if not row.is_empty():
		var who := String((row.get("official", {}) as Dictionary).get("name", ""))
		var held := false
		for h in row.get("held", []):
			held = held or String((h as Dictionary).get("key", "")) == "auto_award"
		lock_label.text = "Run by %s, Works minister%s" % [who if who != "" else "an official", "   Auto-award: set by you" if held else ""]
		lock_label.tooltip_text = "The works minister posts, awards and cancels contracts.\nYou can still act here: it overrules them and they stay on."
		take_btn.visible = held
	var n := {"open": 0, "active": 0, "history": 0}
	for it in _items():
		n[_bucket(String(it.get("state", "")))] += 1
	for id in sec_btns:
		(sec_btns[id] as Button).text = "%s %d" % [String(id).capitalize(), int(n[id])]
	var gov: Dictionary = s.get("gov", {})
	var owed := int(c.get("owed", 0))
	# lane v021-govfix G7: the currency once ("Committed 170 of 166k PTR"); merge-cd: breaks at a word, never trims
	var line := "Committed %s of %s%s" % [EUI.money_short({}, int(c.get("committed", 0))), money_short(int(gov.get("cash", 0))),
		(", owed " + money_short(owed)) if owed > 0 else ""]
	summary.text = _break_words(summary, line, RIGHT_W)
	summary.tooltip_text = "%s in the treasury.\n%s" % [line, SUMMARY_TIP]
	if not _form_ready:
		_form_ready = true
		_reestimate()
	else:
		budget_step.set_value(budget_step.value)    # currency symbol on the plaque
	_rebuild()

func _items() -> Array:
	var c: Dictionary = snap.get("contracts", {})
	return c.get("items", [])

func _bucket(state: String) -> String:
	if state == "open":
		return "open"
	if state == "awarded":
		return "active"
	return "history"

func _today() -> int:
	return int(snap.get("day", 0))

func _show_section(id: String) -> void:
	sec = id
	for k in sec_btns:
		(sec_btns[k] as Button).set_pressed_no_signal(k == id)
	_rebuild()

func _sync_auto() -> void:
	auto_btn.set_pressed_no_signal(_auto_on)
	auto_btn.text = "Auto-award: on" if _auto_on else "Auto-award: off"
	for m in mode_btns:
		(mode_btns[m] as Button).set_pressed_no_signal(m == _auto_mode)

# --- Board ------------------------------------------------------------------------------------------------------

func _rebuild() -> void:
	if list == null:
		return
	EUI.clear(list)
	award_btns.clear()
	cancel_btns.clear()
	_cols = {}
	_rebuild_rows()
	_fit_cols()

func _rebuild_rows() -> void:
	var pick: Array = []
	for it in _items():
		if _bucket(String(it.get("state", ""))) == sec:
			pick.append(it)
	match sec:
		"open":
			pick.reverse()                     # newest first
			if pick.is_empty():
				_msg("No open contracts.\nPost a job on the right: companies bid by the end of the day.\nIn a slump, public works are the fastest way to put people back to work.")
				return
			_bid_header()
			for i in pick.size():
				if i > 0:
					_seam()
				_open_block(pick[i])
		"active":
			pick.sort_custom(func(a, b): return int(a.get("due_d", 0)) < int(b.get("due_d", 0)))
			if pick.is_empty():
				_msg("No contract is being worked on.\nAwarded contracts show here with their progress and deadline.")
				return
			for i in pick.size():
				if i > 0:
					_seam()
				_active_block(pick[i])
		_:
			pick.sort_custom(_newer)
			if pick.is_empty():
				_msg("Nothing finished yet.")
				return
			for it in pick.slice(0, HIST_MAX):
				_history_row(it)

## History order: latest end day first, then the higher cid.
static func _newer(a: Dictionary, b: Dictionary) -> bool:
	var ea := int(a.get("end_d", 0))
	var eb := int(b.get("end_d", 0))
	return ea > eb or (ea == eb and int(a.get("cid", 0)) > int(b.get("cid", 0)))

## Muted multi-line message (one clipped label per line: never widens the list).
func _msg(text: String) -> void:
	for line in text.split("\n"):
		var l := EUI.note(list, line)
		l.clip_text = true

func _seam() -> void:
	var s := HSeparator.new()
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	list.add_child(s)

func _bid_header() -> void:
	var h := EUI.hbox(list, 2)
	for c in [["", 6, "ind"], ["Company", 124, "name"], ["Price", 48, "price"], ["  Days", 26, "days"], ["Reputation", 0, "rep"],
			["", 0, "tag"]]:
		var l := _cell(h, String(c[0]), int(c[1]), String(c[2]), String(c[0]) == "Price")
		l.add_theme_color_override(&"font_color", EUI.MUTED)

## A board cell in column `key` (at least art_w art px; _fit_cols widens the column to its longest text).
func _cell(h: Control, text: String, art_w: int, key: String, right := false) -> Label:
	var l := EUI.cell(h, text, art_w, right)
	if not _cols.has(key):
		_cols[key] = [art_w]
	(_cols[key] as Array).append(l)
	return l

## merge-cd: text with a line break before each word that would take a line past art_w art px (measured in l's font).
## Not autowrap: an autowrapped Label asks for one glyph per line until it is laid out, so the page's minimum size
## blew past the screen (test_econ_ui fits: 926 px tall at 720p). Same break at every scale (art px).
func _break_words(l: Label, text: String, art_w: int) -> String:
	l.text = text
	if _text_w(l) <= art_w:
		return text
	var out := ""
	var line := ""
	for w in text.split(" "):
		var cand: String = w if line == "" else line + " " + w
		l.text = cand
		if line != "" and _text_w(l) > art_w:
			out += line + "\n"
			line = w
		else:
			line = cand
	return out + line

## Art px label l needs to show its whole text (its font at the current scale plus its stylebox's side margins).
func _text_w(l: Label) -> int:
	if not l.is_inside_tree() or l.text == "":
		return 0
	var f: Font = l.get_theme_font(&"font")
	if f == null:
		return 0
	var px: float = f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
	var sb: StyleBox = l.get_theme_stylebox(&"normal")
	if sb != null:
		px += sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)
	return int(ceil(px / float(maxi(1, GameTheme.ui_scale))))

## Every column as wide as its longest text (at least its least width); "Reputation" spans the bar and its number.
func _fit_cols() -> void:
	var ws := {}
	for key in _cols:
		var col: Array = _cols[key]
		var w: int = int(col[0])
		for i in range(1, col.size()):
			w = maxi(w, _text_w(col[i]))
		ws[key] = w
	if ws.has("days"):
		ws["days"] = int(ws.days) + DAYS_GAP
	if ws.has("rep"):
		var n: int = maxi(int(ws.get("repn", 0)), int(ws.rep) - REP_BAR_W - 2)
		ws["repn"] = n
		ws["rep"] = n + REP_BAR_W + 2
	for key in _cols:
		var col: Array = _cols[key]
		for i in range(1, col.size()):
			GameTheme.set_min(col[i], Vector2(int(ws[key]), 0))

func _open_block(it: Dictionary) -> void:
	var sp: Dictionary = it.get("spec", {})
	var cid := int(it.get("cid", -1))
	var budget := int(sp.get("budget", 0))
	var h := EUI.hbox(list, 4)
	var t := _cell(h, _title(it), 170, "otitle")
	t.mouse_filter = Control.MOUSE_FILTER_PASS
	t.tooltip_text = _spec_text(it)
	_cell(h, "budget " + money_short(budget), 80, "obudget")
	var age := _today() - int(it.get("posted_d", _today()))
	var state := bool(it.get("by_state", false))
	var a := _cell(h, ("state, " if state else "posted ") + ("today" if age <= 0 else "%d d ago" % age), 70, "oage")
	a.add_theme_color_override(&"font_color", EUI.MUTED)
	if state:
		a.mouse_filter = Control.MOUSE_FILTER_PASS
		a.tooltip_text = "Posted by the state office to refill reserves (always auto-awarded, cheapest)."
	EUI.spacer(h)
	var cb := EUI.button(h, "Cancel")
	cb.name = "Cancel_%d" % cid
	cb.tooltip_text = "Withdraw contract #%d. Nothing is paid." % cid
	cb.pressed.connect(func(): _act(CE.cancel_contract(tick(), cid), "Cancelled contract #%d." % cid))
	cancel_btns[cid] = cb
	var bids: Array = (it.get("bids", []) as Array).duplicate()
	if bids.is_empty():
		var why := "No company can take this on yet: raise the budget, give more days, or wait for capacity." if bool(it.get("nb", false)) \
			else "No bids yet: companies bid at the end of the day."
		# merge-cd: indented like a bid row's company name; wraps (every line indented), never cut mid-word
		var nh := EUI.hbox(list, 0)
		var ind := Control.new()
		ind.mouse_filter = Control.MOUSE_FILTER_IGNORE
		nh.add_child(ind)
		GameTheme.set_min(ind, Vector2(NOTE_INDENT, 0))
		var l := EUI.note(nh, "")
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		# v024-fit: broken at a word to the row width, not autowrap (an autowrapped label asked for its whole one-line width:
		# the board, and the page, came out 45 art px too wide in a fake with no bids)
		l.text = _break_words(l, why, ROW_W - NOTE_INDENT)
		return
	bids.sort_custom(func(x, y): return int(x.price) < int(y.price) or (int(x.price) == int(y.price) and int(x.days) < int(y.days)))
	var best := _pick(bids, _auto_mode)
	var days := int(sp.get("days", 0))
	for i in bids.size():
		_bid_row(cid, bids[i], i == best, budget, days)

func _bid_row(cid: int, b: Dictionary, best: bool, budget: int, days: int) -> void:
	var fid := int(b.get("fid", -1))
	var price := int(b.get("price", 0))
	var bd := int(b.get("days", 0))
	var rep := int(b.get("rep", 5000))
	var nm := _fname(fid)
	var h := EUI.hbox(list, 2)
	_cell(h, "", 6, "ind")
	_cell(h, nm, 124, "name")
	var pl := _cell(h, money_short(price), 48, "price", true)
	pl.mouse_filter = Control.MOUSE_FILTER_PASS
	pl.tooltip_text = "%s, %s of the budget" % [money(price), EUI.pct(price * 10000 / maxi(1, budget))]
	if price > budget:
		pl.add_theme_color_override(&"font_color", EUI.BAD)
	var dl := _cell(h, "  %d d" % bd, 26, "days")
	if days > 0 and bd > days:
		dl.add_theme_color_override(&"font_color", EUI.BAD)
		dl.mouse_filter = Control.MOUSE_FILTER_PASS
		dl.tooltip_text = "Later than the %d-day deadline: late fees apply." % days
	var rb := EUI.bar(h, REP_BAR_W)
	rb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rb.max_value = 10000
	rb.value = clampi(rep, 0, 10000)
	rb.tooltip_text = "Reputation %d of 100.\nOn time +2, late -5, failed -15 (new companies start at 50)." % (rep / 100)
	_cell(h, " %d" % (rep / 100), 18, "repn")
	var tag := _cell(h, ("auto pick" if _auto_on else ("best value" if _auto_mode == "best_value" else "cheapest")) if best else "", 0, "tag")
	tag.add_theme_color_override(&"font_color", EUI.GOOD)
	EUI.spacer(h)
	var ab := EUI.button(h, "Award")
	ab.name = "Award_%d_%d" % [cid, fid]
	ab.tooltip_text = "Sign with %s for %s, ready in %d days." % [nm, money(price), bd]
	ab.pressed.connect(func(): _act(CE.award(tick(), cid, fid), "Awarded #%d to %s for %s." % [cid, nm, money(price)]))
	award_btns["%d:%d" % [cid, fid]] = ab

func _active_block(it: Dictionary) -> void:
	var sp: Dictionary = it.get("spec", {})
	var fid := int(it.get("fid", -1))
	var price := int(it.get("price", 0))
	var h1 := EUI.hbox(list, 4)
	var t := _cell(h1, _title(it), 170, "atitle")
	t.mouse_filter = Control.MOUSE_FILTER_PASS
	t.tooltip_text = _spec_text(it)
	_cell(h1, _fname(fid), 116, "aname")
	_cell(h1, money_short(price), 60, "aprice", true)
	if bool(it.get("late", false)):
		var lt := EUI.label(h1, " LATE")
		lt.add_theme_color_override(&"font_color", EUI.BAD)
		lt.mouse_filter = Control.MOUSE_FILTER_PASS
		lt.tooltip_text = "Past the deadline: 1% of the price a day in fees; 3 days late and it is re-tendered."
	var h2 := EUI.hbox(list, 4)
	EUI.cell(h2, "", 6)
	var done := int(it.get("delivered", 0))
	var supply := String(sp.get("kind", "")) == "supply" or (not sp.has("kind") and int(it.get("kind", 0)) == 0)
	var total := int(sp.get("qty", 0)) if supply else int(it.get("work_h", sp.get("qty", 0)))
	var bar := EUI.bar(h2, 96)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.max_value = maxi(1, total)
	bar.value = clampi(done, 0, maxi(1, total))
	var prog := ""
	if total <= 0:
		prog = "work under way"
	elif supply:
		prog = "%s / %s delivered" % [EUI.num(done), EUI.num(total)]
	else:
		prog = "built %d%%" % (done * 100 / total)
	bar.tooltip_text = prog
	_cell(h2, prog, 96, "aprog")
	var left := int(it.get("due_d", _today())) - _today()
	var due := _cell(h2, ("due in %d d" % left) if left > 0 else ("due today" if left == 0 else "%d d late" % -left), 70, "adue")
	if left < 0 or bool(it.get("late", false)):
		due.add_theme_color_override(&"font_color", EUI.BAD)
	var pay := "paid " + money_short(int(it.get("paid", 0)))
	var fee := int(it.get("penalty", 0))
	var pc := _cell(h2, pay + ((", fees " + money_short(fee)) if fee > 0 else ""), 120, "apay")
	if fee > 0:
		pc.add_theme_color_override(&"font_color", EUI.BAD)

func _history_row(it: Dictionary) -> void:
	var st := String(it.get("state", ""))
	var h := EUI.hbox(list, 2)
	var t := _cell(h, _title(it), 128, "htitle")
	t.mouse_filter = Control.MOUSE_FILTER_PASS
	t.tooltip_text = _spec_text(it)
	var out := "Done"
	var col: Color = EUI.GOOD
	match st:
		"done":
			if bool(it.get("late", false)):
				out = "Done late"
				col = EUI.MUTED
		"failed":
			out = "Failed"
			col = EUI.BAD
		"no_bids":
			out = "No bids"
			col = EUI.MUTED
		"cancelled":
			out = "Cancelled"
			col = EUI.MUTED
		_:
			out = st.capitalize()
			col = EUI.MUTED
	var ol := _cell(h, out, 54, "hout")
	ol.add_theme_color_override(&"font_color", col)
	var fid := int(it.get("fid", -1))
	_cell(h, _fname(fid) if fid >= 0 else "-", 96, "hname")
	var paid := int(it.get("paid", 0))
	var fee := int(it.get("penalty", 0))
	var ml := _cell(h, ("fee " + money_short(fee)) if fee > 0 else (("paid " + money_short(paid)) if paid > 0 else ""), 76, "hmoney")
	if fee > 0:
		ml.add_theme_color_override(&"font_color", EUI.BAD)
		ml.mouse_filter = Control.MOUSE_FILTER_PASS
		ml.tooltip_text = "Paid %s for the work delivered; the company paid %s in late fees." % [money(paid), money(fee)]
	var ago := _today() - int(it.get("end_d", _today()))
	var when := "" if int(it.get("end_d", -1)) < 0 else ("today" if ago <= 0 else "%d d ago" % ago)
	var wl := _cell(h, when, 36, "hwhen", true)
	wl.add_theme_color_override(&"font_color", EUI.MUTED)

## "#12 Build Housing" / "#13 Supply 40 Planks".
func _title(it: Dictionary) -> String:
	var sp: Dictionary = it.get("spec", {})
	if String(sp.get("kind", "")) == "supply":
		return "#%d Supply %s %s" % [int(it.get("cid", 0)), EUI.num(int(sp.get("qty", 0))), EUI.good_name(DE.good(String(sp.get("good", ""))))]
	return "#%d Build %s" % [int(it.get("cid", 0)), _bname(String(sp.get("bkind", "")))]

func _spec_text(it: Dictionary) -> String:
	var sp: Dictionary = it.get("spec", {})
	var d := int(sp.get("days", 0))
	var head := ""
	if String(sp.get("kind", "")) == "supply":
		var q := int(sp.get("qty", 0))
		head = "Deliver %s %s within %d days (about %s a day)." % [EUI.num(q), EUI.good_name(DE.good(String(sp.get("good", "")))), d,
			EUI.num((q + maxi(1, d) - 1) / maxi(1, d))]
	else:
		head = "Build a %s within %d days." % [_bname(String(sp.get("bkind", ""))).to_lower(), d]
	var tail := "\nBudget %s." % money(int(sp.get("budget", 0)))
	if bool(it.get("by_state", false)):
		tail += "\nPosted by the state office to refill reserves (always auto-awarded, cheapest)."
	return head + tail

## Building kind -> "Coal mine".
static func _bname(kind: String) -> String:
	var s := kind.replace("_", " ")
	return s.substr(0, 1).to_upper() + s.substr(1) if s != "" else "Building"

func _fname(fid: int) -> String:
	return EUI.firm_name(snap, fid)

## Index of the bid the auto rule would take (mirrors contracts.gd _pick).
func _pick(bs: Array, mode: String) -> int:
	var best := -1
	var best_s := 0
	var best_d := 0
	for i in bs.size():
		var b: Dictionary = bs[i]
		var sc := int(b.get("price", 0))
		if mode == "best_value":
			sc = Contracts._scaled(sc, 10000 + (5000 - int(b.get("rep", 5000))) * 2000 / 5000)
			sc = Contracts._scaled(sc, 10000 + int(b.get("days", 0)) * 100)
		if best < 0 or sc < best_s or (sc == best_s and int(b.get("days", 0)) < best_d):
			best = i
			best_s = sc
			best_d = int(b.get("days", 0))
	return best

# --- Form -------------------------------------------------------------------------------------------------------

func _set_kind(k: String) -> void:
	f_kind = k
	for kk in kind_btns:
		(kind_btns[kk] as Button).set_pressed_no_signal(kk == k)
	bld_row.visible = k == "build"
	good_row.visible = k == "supply"
	per_row.visible = k == "supply"
	_reestimate()

## The spec exactly as contracts.post reads it.
func _spec() -> Dictionary:
	var d: int = days_step.value
	if f_kind == "build":
		return {"kind": "build", "budget": int(budget_step.value), "bkind": String(DE.SECTORS[bld_step.value].kind), "cell": -1, "days": d}
	var g: int = _goods[good_step.value]
	return {"kind": "supply", "budget": int(budget_step.value), "good": String(DE.GOOD_IDS[g]), "qty": int(per_step.value) * d, "days": d}

func _post() -> void:
	var n := Contracts.count_active(_items())
	if n >= Contracts.ACTIVE_MAX:
		status(Contracts.FULL % n)     # the sim would refuse it with the same words
		return
	var sp := _spec()
	var what := _title({"cid": 0, "spec": sp}).substr(3)
	_act(CE.post_contract(tick(), sp), "Posted: %s, budget %s. Bids come in by the end of the day." % [what, money(int(sp.budget))])

## Budget back to the estimate whenever the job changes (the player sets the budget last).
func _reestimate() -> void:
	if budget_step == null:
		return
	var e := _estimate()
	var v: int = maxi(DE.MILLS, int(e.v))
	var st := _nice(maxi(DE.MILLS, v / 10))
	v = (v + st - 1) / st * st
	budget_step.setup(v, st, st, mini(v * 10, DE.MONEY_LIMIT - 1), func(x): return money_short(x))
	est_note.text = String(e.line)
	est_note.tooltip_text = String(e.tip)

## {v: mills, line: short note, tip: hover text}.
func _estimate() -> Dictionary:
	var d: int = days_step.value
	if f_kind == "supply":
		var g: int = _goods[good_step.value]
		var qty: int = int(per_step.value) * d
		var unit := _price(g)
		var sv := unit * qty * 12 / 10
		return {"v": sv, "line": "%s in all, est. %s" % [EUI.num(qty), money_short(sv)],
			"tip": "%s %s at the market price %s, plus 20%% for the producer's margin.\nBudget resets to this when you change the job." % [
				EUI.num(qty), EUI.good_name(g).to_lower(), money(unit)]}
	var si: int = bld_step.value
	var kind := String(DE.SECTORS[si].kind)
	var bh := maxi(1, int(DE.SECTORS[si].build_h))
	var items := _items()
	for i in range(items.size() - 1, -1, -1):
		var it: Dictionary = items[i]
		var sp: Dictionary = it.get("spec", {})
		if String(sp.get("kind", "")) == "build" and String(sp.get("bkind", "")) == kind:
			var p := int(it.get("price", 0))
			var last := p * 11 / 10 if p > 0 else int(sp.get("budget", 0))
			var bn := _bname(kind).to_lower()
			var tip := ("The last %s contract was signed at %s; this is that plus 10%%." % [bn, money(p)]) if p > 0 \
				else ("The last %s contract had a budget of %s." % [bn, money(last)])
			return {"v": last, "line": "est. %s (last %s)" % [money_short(last), bn], "tip": tip}
	var per := 0
	var n := 0
	for it in items:
		var sp: Dictionary = it.get("spec", {})
		if String(sp.get("kind", "")) != "build":
			continue
		var osi := DE.sector(String(sp.get("bkind", "")))
		var p := int(it.get("price", 0)) if int(it.get("price", 0)) > 0 else int(sp.get("budget", 0))
		if osi >= 0 and p > 0:
			per += p / maxi(1, int(DE.SECTORS[osi].build_h))
			n += 1
	if n > 0:
		var avg := per / n * bh
		return {"v": avg, "line": "est. %s (other builds)" % money_short(avg),
			"tip": "Average cost per build hour of %d past build contracts x %d hours for a %s." % [n, bh, _bname(kind).to_lower()]}
	var w := _wage_lab()
	var rough := bh * w / 8 * 6 * 2 * 12 / 10
	return {"v": rough, "line": "rough est. %s" % money_short(rough),
		"tip": "No build contracts yet: a crew of 6 for %d hours at the labour wage, doubled for materials, plus 20%%." % bh}

func _price(g: int) -> int:
	var m: Dictionary = snap.get("market", {})
	var ids = m.get("ids", [])
	var pr = m.get("price", [])
	var i: int = g                                  # ids missing: prices are in DE good order
	if typeof(ids) == TYPE_ARRAY or typeof(ids) == TYPE_PACKED_STRING_ARRAY:
		if not ids.is_empty():
			i = ids.find(String(DE.GOOD_IDS[g]))
			if i < 0 and typeof(ids) == TYPE_ARRAY:
				i = ids.find(g)
	return int(pr[i]) if i >= 0 and i < pr.size() and int(pr[i]) > 0 else int(DE.GOOD_BASE[g])

func _wage_lab() -> int:
	var lab: Dictionary = snap.get("labor", {})
	var w = lab.get("wage", [])
	return int(w[0]) if not w.is_empty() and int(w[0]) > 0 else 10 * DE.MILLS

## 1 / 2 / 5 x 10^n mills, at least one coin.
static func _nice(x: int) -> int:
	var p := DE.MILLS
	while p * 10 <= x:
		p *= 10
	if x >= p * 5:
		return p * 5
	if x >= p * 2:
		return p * 2
	return p

# --- Actions ----------------------------------------------------------------------------------------------------

func _set_auto(on: bool, mode: String) -> void:
	var words := "on" if on else "off"
	if _act(CE.auto_award(tick(), on, mode), "Auto-award %s (%s)." % [words, "best value" if mode == "best_value" else "cheapest"]):
		_auto_on = on
		_auto_mode = mode
		_rebuild()
	_sync_auto()

## Send through the host (an official's lever still moves: the host toasts the overrule). Always true now.
func _act(cmd: Dictionary, msg: String) -> bool:
	send(cmd)
	if msg != "":
		status(msg)
	return true

# --- Test hooks (scene_test_econ_ui_every_control_emits_its_command) ---------------------------------------------

func test_actions() -> Array:
	var fk: Dictionary = load("res://tools/econ_ui_fake.gd").make("boom")
	var cid := -1
	var fid := -1
	for it in fk.contracts.items:
		if String(it.state) == "open" and not (it.bids as Array).is_empty():
			cid = int(it.cid)
			fid = int(it.bids[0].fid)
			break
	return [
		{"name": "post build", "scenario": "boom", "do": _t_post_build, "expect": [{"type": "econ_post_contract"}]},
		{"name": "post supply", "scenario": "boom", "do": _t_post_supply, "expect": [{"type": "econ_post_contract"}]},
		{"name": "award a bid", "scenario": "boom", "do": func(): _t_award(cid, fid),
			"expect": [{"type": "econ_award", "cid": cid, "fid": fid}]},
		{"name": "cancel", "scenario": "boom", "do": func(): _t_cancel(cid), "expect": [{"type": "econ_cancel_contract", "cid": cid}]},
		{"name": "auto-award best value, on", "scenario": "boom", "do": _t_auto,
			"expect": [{"type": "econ_auto_award", "on": false, "mode": "best_value"}, {"type": "econ_auto_award", "on": true, "mode": "best_value"}]},
		{"name": "overrule post (works minister stays)", "scenario": "crash", "do": _t_post_build,
			"expect": [{"type": "econ_post_contract"}]},
		{"name": "hand back auto-award", "scenario": "crash", "do": func(): take_btn.pressed.emit(),
			"expect": [{"type": "econ_hand_back", "role": "works", "key": "auto_award"}]},
	]

func _t_post_build() -> void:
	(kind_btns.build as Button).pressed.emit()
	bld_step.nudge(1)
	days_step.nudge(1)
	budget_step.nudge(1)
	post_btn.pressed.emit()

func _t_post_supply() -> void:
	(kind_btns.supply as Button).pressed.emit()
	good_step.nudge(1)
	per_step.nudge(1)
	days_step.nudge(-1)
	post_btn.pressed.emit()

func _t_award(cid: int, fid: int) -> void:
	(sec_btns.open as Button).pressed.emit()
	var b: Button = award_btns.get("%d:%d" % [cid, fid])
	if b != null:
		b.pressed.emit()

func _t_cancel(cid: int) -> void:
	(sec_btns.open as Button).pressed.emit()
	var b: Button = cancel_btns.get(cid)
	if b != null:
		b.pressed.emit()

func _t_auto() -> void:
	(mode_btns.best_value as Button).pressed.emit()
	auto_btn.pressed.emit()

