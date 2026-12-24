extends RefCounted
## civs-c2: the agreement form of the Diplomacy desk: the terms I put to a civilization, how long they run, and if they
## renew. Other terms for an offer (`answer_to`) start as that offer. The Send button asks the sim (`offer_refusal`)
## and shows its words; the amounts stop where the sim stops reading them (its own limits).

const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const Inventory = preload("res://ui/inventory.gd")
const Words = preload("res://ui/diplo/deal_words.gd")
const CW = preload("res://ui/diplo/civ_words.gd")

const TEXT_ART := 326.0
const LABELS := ["Better prices", "Duty on goods", "Stop trade", "Map", "Peace", "Alliance", "Tribute", "Return a town"]     # by kind; no longer than "Duty on goods", or the list's button cuts it
const SIDES := [["You give", "They give"], ["You take", "They take"], ["You stop", "They stop"], ["You share", "They share"],
	["Both", "Both"], ["Both", "Both"], ["You pay", "They pay"], ["You give", "You give"]]
const ROWS_ART := 99            # the terms scroll above this height, so Send never leaves the desk
const FIRST_N := [10, 0, 0, 0, 0, 0, 10, 0]

signal done                   # sent, or Back

var box: VBoxContainer
var title: Label
var terms_box: VBoxContainer
var scroll: ScrollContainer
var add_btn: Button
var days_n: Label
var days_btns: Array = []
var renew: CheckBox
var says: Label
var hint: Label
var why: Label
var send_btn: Button
var back_btn: Button

var send: Callable
var sim = null
var me := -1
var cid := -1
var answer_to := 0
var terms: Array = []         # [{k, s, n, res}] as the command carries them
var days := 20
var _surrender := false
var sends := 0                # tests
var again := false            # the term rows are drawn again at the next look (the desk's next frame)
var _open := false
var _to_end := false          # a new term is the last row: scroll there once the list has its new height

func _init(parent: Control) -> void:
	box = EUI.vbox(parent, 4)
	box.name = "CivForm"
	box.visible = false
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var top := EUI.hbox(box, 3)
	title = EUI.heading(top, "")
	title.name = "CivFormTitle"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_btn = EUI.button(top, "Add a term")
	add_btn.name = "AddTerm"
	add_btn.pressed.connect(func():
		_to_end = true
		add_term())
	terms_box = EUI.scroll(box)
	terms_box.name = "Terms"
	GameTheme.set_sep(terms_box, 2)
	scroll = terms_box.get_parent()
	scroll.size_flags_vertical = Control.SIZE_FILL
	terms_box.minimum_size_changed.connect(_fit)
	scroll.get_v_scroll_bar().changed.connect(func():
		if _to_end and scroll.get_v_scroll_bar().max_value > scroll.size.y:
			_to_end = false
			scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value))
	var dh := EUI.hbox(box, 3)
	EUI.cell(dh, "Runs for", 46)
	for by in [-10, -1, 0, 1, 10]:
		if by == 0:
			days_n = EUI.cell(dh, "", 66)
			days_n.name = "DaysN"
			days_n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			continue
		var b := EUI.button(dh, "%+d" % by)
		b.name = "Days%s%d" % ["Less" if by < 0 else "More", absi(by)]
		GameTheme.set_min(b, Vector2(24, 15))
		b.pressed.connect(func():
			days = clampi(days + by, 0, Diplo.MAX_DAYS)
			refresh())
		days_btns.append([by, b])
	renew = CheckBox.new()
	renew.name = "Renew"
	renew.text = "Renew it"
	renew.tooltip_text = "On the end date they look at it again, and it goes on if the terms still suit them."
	renew.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(renew, 1)
	renew.toggled.connect(func(_on): refresh())
	dh.add_child(renew)
	says = Words.wrap(box, "", TEXT_ART)
	says.name = "CivSays"
	hint = Words.wrap(box, "", TEXT_ART)
	hint.name = "CivHint"
	hint.add_theme_color_override(&"font_color", EUI.MUTED)
	var pad := Control.new()
	pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(pad)
	why = Words.wrap(box, "", TEXT_ART)
	why.name = "CivFormWhy"
	why.add_theme_color_override(&"font_color", EUI.BAD)
	var foot := EUI.hbox(box, 4)
	send_btn = EUI.button(foot, "Send offer", 17)
	send_btn.name = "SendAgreement"
	send_btn.pressed.connect(submit)
	back_btn = EUI.button(foot, "Back", 17)
	back_btn.name = "CivFormBack"
	back_btn.pressed.connect(close)

# --- Public API --------------------------------------------------------------------------------------------------------

## surrender: filled in with peace and a tribute they would take now (all of it can be changed).
func open(p_sim, p_me: int, p_cid: int, p_answer: int, surrender := false) -> void:
	sim = p_sim
	me = p_me
	cid = p_cid
	answer_to = p_answer
	terms = []
	days = 20
	var rn := false
	if answer_to > 0:
		var d: Dictionary = CW.engine(sim).paper(answer_to)
		for q in d.get("terms", []):
			terms.append(Diplo.term_dict(q))
		days = int(d.get("days", 0))
		rn = int(d.get("renew", 0)) == 1
	_surrender = surrender
	if surrender:
		terms = CW.engine(sim).surrender_terms(sim, cid, me).map(Diplo.term_dict)
		days = Diplo.PEACE_DAYS
		rn = false
	renew.set_pressed_no_signal(rn)
	var nm := CW.name_of(sim, cid)
	title.text = "Other terms for %s" % nm if answer_to > 0 else "Offer %s an agreement" % nm
	if surrender:
		title.text = "Surrender to %s" % nm
	send_btn.text = "Send counter" if answer_to > 0 else "Send offer"
	_open = true
	box.visible = true
	if terms.is_empty():
		add_term()
	else:
		_build()

func close() -> void:
	if not _open:
		return
	_open = false
	box.visible = false
	done.emit()

func is_open() -> bool:
	return _open

func command() -> Dictionary:
	var rn := 1 if renew.button_pressed and days > 0 else 0
	if answer_to > 0:
		return Commands.diplo_counter(int(sim.tick), answer_to, terms.duplicate(true), days, rn)
	return Commands.diplo_offer(int(sim.tick), cid, terms.duplicate(true), days, rn)

func refusal() -> String:
	return "Add a term first." if terms.is_empty() else Diplo.offer_refusal(sim, me, command())

func submit() -> void:
	if not _open:
		return
	if refusal() != "":
		refresh()
		return
	sends += 1
	send.call(command())
	close()

## The first kind the form doesn't have yet and the sim would take.
func add_term() -> void:
	if terms.size() < Diplo.MAX_TERMS:
		for k in Diplo.KINDS.size():
			for s in ([1] if k in [Diplo.PEACE, Diplo.ALLY, Diplo.TOWN] else [1, 0]):
				var q := _fresh(k, s)
				if q.is_empty() or terms.any(func(e): return e.k == q.k and int(e.s) == int(q.s)):
					continue
				terms.append(q)
				if refusal() == "":
					_build()
					return
				terms.pop_back()
		terms.append(_fresh(Diplo.TRADE, 1))
	_build()

# --- Internals ---------------------------------------------------------------------------------------------------------

## Civs I have met besides this one: whom trade can be stopped with.
func targets() -> Array:
	return CW.met(sim, me).filter(func(c): return c != cid)

## Towns of this civ I hold: the ones I can give back.
func towns() -> Array:
	return sim.held_towns.towns_of(me).filter(func(sid): return sim.held_towns.can_give(me, cid, sid)) if sim.held_towns != null else []

func _fresh(k: int, s: int) -> Dictionary:
	var q := {"k": Diplo.KINDS[k], "s": 0 if k in [Diplo.PEACE, Diplo.ALLY, Diplo.TOWN] else s, "n": FIRST_N[k], "res": ""}
	if k == Diplo.EMBARGO:
		if targets().is_empty():
			return {}
		q.n = targets()[0]
	elif k == Diplo.TOWN:
		if towns().is_empty():
			return {}
		q.n = towns()[0]
	elif k == Diplo.TRIBUTE:
		q.res = Diplo.PAY[0]
	return q

## [lowest, highest] amount the sim reads, [] = this kind has none.
static func limits(k: int) -> Array:
	match k:
		Diplo.TRADE:
			return [Diplo.TRADE_PCT_MIN, Diplo.TRADE_PCT_MAX]
		Diplo.TARIFF:
			return [0, Diplo.TARIFF_MAX]
		Diplo.TRIBUTE:
			return [1, Diplo.TRIBUTE_MAX]
	return []

func _build() -> void:
	again = false
	EUI.clear(terms_box)
	for i in terms.size():
		_term_row(i)
	refresh()

## The list is as tall as its rows, up to ROWS_ART.
func _fit() -> void:
	scroll.custom_minimum_size.y = minf(terms_box.get_combined_minimum_size().y, ROWS_ART * GameTheme.ui_scale)

func _changed() -> void:
	_to_end = false
	again = true                     # not while the pressed control is still sending its signal

func _term_row(i: int) -> void:
	var q: Dictionary = terms[i]
	var k := Diplo.KINDS.find(String(q.k))
	var row := EUI.vbox(terms_box, 2)
	row.name = "Row_%d" % i
	var h := EUI.hbox(row, 2)
	var kp := _option(h, "Kind", 101)       # "Duty on goods". The desk is as wide as the row with an amount: 1 art px is left
	for j in Diplo.KINDS.size():
		kp.add_item(LABELS[j])
	kp.set_item_disabled(Diplo.EMBARGO, targets().is_empty())
	kp.set_item_disabled(Diplo.TOWN, towns().is_empty())
	kp.select(k)
	kp.item_selected.connect(func(j):
		terms[i] = _fresh(j, int(q.s))
		_changed())
	var sp := _option(h, "Side", 95 if k == Diplo.MAP else 79 if k == Diplo.EMBARGO else 78)     # "They share", "They stop", "They take"
	for t in (SIDES[k] if SIDES[k][0] != SIDES[k][1] else [SIDES[k][0]]):
		sp.add_item(t)
	sp.select(int(q.s))
	sp.clip_text = false                 # nits-3: as wide as its longest words ("You share" lost its last letter)
	sp.fit_to_longest_item = true
	sp.disabled = sp.item_count < 2
	sp.item_selected.connect(func(j):
		q.s = j
		refresh())
	var lim := limits(k)
	if not lim.is_empty():
		for by in [-5, -1, 0, 1, 5]:
			if by == 0:
				var n := EUI.cell(h, _amount(k, int(q.n)), 18)
				n.name = "N"
				n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				continue
			var b := EUI.button(h, "%+d" % by)
			b.name = "%s%d" % ["Less" if by < 0 else "More", absi(by)]
			GameTheme.set_min(b, Vector2(19, 15))
			b.disabled = int(q.n) <= int(lim[0]) if by < 0 else int(q.n) >= int(lim[1])
			b.pressed.connect(func():
				q.n = clampi(int(q.n) + by, int(lim[0]), int(lim[1]))
				_changed())
	if k == Diplo.TRIBUTE:
		var h2 := EUI.hbox(row, 2)      # its own line: beside the amount it would cut the words
		EUI.cell(h2, "Paid each day in", 96)
		var rp := _option(h2, "Good", 110)
		rp.remove_theme_constant_override(&"h_separation")     # its icon stands clear of its words
		for r in Diplo.PAY:
			var res := Defs.res_index(r)
			rp.add_icon_item(Inventory.good_icon(res), LettersView.res_name(res).capitalize())
		rp.select(Diplo.PAY.find(String(q.res)))
		rp.item_selected.connect(func(j):
			q.res = Diplo.PAY[j]
			refresh())
	elif k == Diplo.MAP:
		var mp := _option(h, "Often", 80)
		mp.add_item("Once")
		mp.add_item("Every day")
		mp.select(int(q.n))
		mp.item_selected.connect(func(j):
			q.n = j
			refresh())
	elif k == Diplo.EMBARGO:
		var tp := _option(h, "With", 104)
		tp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var ids := targets()
		for c in ids:
			tp.add_item("with " + CW.name_of(sim, c))
		tp.select(ids.find(int(q.n)))
		tp.item_selected.connect(func(j):
			q.n = ids[j]
			refresh())
	elif k == Diplo.TOWN:
		var np := _option(h, "Town", 112)
		np.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var held := towns()
		for sid in held:
			np.add_item(String(sim.civs.sets[sid].name))
		np.select(held.find(int(q.n)))
		np.item_selected.connect(func(j):
			q.n = held[j]
			refresh())
	var x := EUI.button(h, "X")
	if k != Diplo.EMBARGO:
		x.size_flags_horizontal = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END     # at the right end. A spacer would cost a gap more
	x.name = "Remove"
	x.tooltip_text = "Take this term out"
	GameTheme.set_min(x, Vector2(15, 15))
	x.pressed.connect(func():
		terms.remove_at(i)
		_changed())

static func _amount(k: int, n: int) -> String:
	return str(n) if k == Diplo.TRIBUTE else "%d%%" % n

func _option(parent: Control, nm: String, art_w: int) -> OptionButton:
	var o := OptionButton.new()
	o.name = nm
	o.focus_mode = Control.FOCUS_NONE
	o.clip_text = true
	o.fit_to_longest_item = false
	o.add_theme_constant_override(&"icon_max_width", int(GameTheme.px(10)))
	o.add_theme_constant_override(&"h_separation", 0)     # words to arrow: the button's own margin is enough
	GameTheme.set_font(o, 1)
	GameTheme.set_min(o, Vector2(art_w, 15))
	parent.add_child(o)
	return o

## "If Oakhold says yes: you give Oakhold 10% better prices, neither attacks the other."
func says_text() -> String:
	var nm := CW.name_of(sim, cid)
	var parts: Array = []
	for e in terms:
		parts.append(Defs.one_words(Diplo.term_text(sim, Diplo._read_term(e), nm)))
	return "" if parts.is_empty() else "If %s says yes: %s." % [nm, ", ".join(parts)]

func hint_text() -> String:
	var nm := CW.name_of(sim, cid)
	var most := Diplo.max_days(Diplo.standing_of(sim, cid, me))
	var out := "%s answers in about %s." % [nm, Contract.game_span(Diplo.ANSWER_TICKS)]
	if most > 0 and not terms.all(func(e): return Diplo._spent(Diplo._read_term(e))):
		out += " At your standing they sign for %d days at most, and never without an end date." % most
	if _surrender and not terms.is_empty():
		var ts: Array = terms.map(Diplo._read_term)
		var yes: bool = String(CW.engine(sim).judge(sim, cid, me, ts, days, 0).act) == "sign"
		out = ("Right now %s would take this. " if yes else "Right now %s would not take this. ") % nm + out
	return out

func refresh() -> void:
	if not _open or sim == null:
		return
	if again:
		_build()
		return
	add_btn.disabled = terms.size() >= Diplo.MAX_TERMS
	days_n.text = "no end date" if days == 0 else ("1 day" if days == 1 else "%d days" % days)
	for e in days_btns:
		e[1].disabled = days <= 0 if int(e[0]) < 0 else days >= Diplo.MAX_DAYS
	renew.disabled = days == 0
	says.text = says_text()
	hint.text = hint_text()
	var no := refusal()
	why.text = no
	send_btn.disabled = no != ""
