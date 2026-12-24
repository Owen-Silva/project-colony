extends RefCounted
## civs-c2: the "Civilizations" page of the Diplomacy desk. Left: every civilization I have met (never one I haven't)
## with its standing and what is signed, waiting or ending. Right: the chosen one: temper, prices, a war notice, every
## agreement between us as a card (older versions under the newest), or the agreement form (ui/diplo/civ_form.gd).
##
## Reads sim/civs/diplo.gd only; every press goes out through `send` as a command. The cards are rebuilt when the
## papers moved; the times, costs and greyed buttons follow twice a second.

const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const Words = preload("res://ui/diplo/deal_words.gd")
const CW = preload("res://ui/diplo/civ_words.gd")
const CivForm = preload("res://ui/diplo/civ_form.gd")
const WholeRows = preload("res://ui/whole_rows.gd")

const LEFT_ART := 142.0
const TEXT_ART := 312.0
const UNDER_ART := 12.0
const REST_MS := 2000         # a pressed button rests until the sim answered, or this long
const T_NONE := "You have not met another civilization yet. Explore, or wait for a caravan to find you."
const T_LETTERS := "Letters to civilizations get no reply. Offer them an agreement instead."

var box: HBoxContainer        # the whole page (the desk shows and hides it)
var rows_box: VBoxContainer
var none: Label
var part: VBoxContainer       # the right side while the form is closed
var head: HBoxContainer
var head_name: Label
var head_state: Label
var temper: Label
var prices: Label
var war_card: Control
var war_text: Label
var list: VBoxContainer
var scroll: ScrollContainer
var letters: Label
var why: Label
var offer_btn: Button
var surrender_btn: Button
var declare_btn: Button
var ask_card: Control         # "Declare war" was pressed once: what it costs, and yes or no
var ask_text: Label
var ask_yes: Button
var asking := false
var form: CivForm

var send: Callable
var badge: Callable           # the desk's red number
var sim = null
var me := -1
var cid := -1
var multi := false            # a multiplayer world: letters exist, and civs don't answer them
var rows := {}                # cid -> the row's button
var builds := 0               # tests
var row_builds := 0
var _rows_seen: Array = []
var _seen: Array = []
var _live: Array = []         # cards with something that moves
var _ask := []                # [paper id, term] whose Break was pressed once
var _rest := {}               # paper id (0 = a new offer) -> msec
var again := false            # drawn again at the desk's next frame
var _ver := -2

func _init(parent: Control) -> void:
	box = EUI.hbox(parent, 6)
	box.name = "CivsTab"
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.visible = false
	rows_box = EUI.scroll(box, Vector2(LEFT_ART, 0))
	rows_box.name = "CivRows"
	GameTheme.set_sep(rows_box, 2)
	(rows_box.get_parent() as Control).size_flags_horizontal = Control.SIZE_FILL
	var right := EUI.vbox(box, 3)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	none = Words.wrap(right, T_NONE, TEXT_ART)
	none.name = "NoCivs"
	part = EUI.vbox(right, 2)
	part.size_flags_vertical = Control.SIZE_EXPAND_FILL
	head = EUI.hbox(part, 4)
	head_name = EUI.heading(head, "")
	head_name.name = "CivName"
	EUI.spacer(head)
	head_state = EUI.label(head, "")
	head_state.name = "CivStanding"
	temper = _muted(Words.wrap(part, "", TEXT_ART))
	temper.name = "Temper"
	prices = Words.wrap(part, "", TEXT_ART)
	prices.name = "Prices"
	var wc := EUI.card(part)
	war_card = wc.get_parent()
	war_card.name = "WarNotice"
	war_text = Words.wrap(wc, "", TEXT_ART)
	war_text.name = "WarText"
	war_text.add_theme_color_override(&"font_color", EUI.BAD)
	list = EUI.scroll(part)
	list.name = "Papers"
	GameTheme.set_sep(list, 3)
	scroll = list.get_parent()
	WholeRows.watch_deep(list)
	why = Words.wrap(part, "", TEXT_ART)
	why.name = "CivWhy"
	letters = _muted(Words.wrap(part, T_LETTERS, TEXT_ART))
	letters.name = "NoReply"
	var ac := EUI.card(part)
	ask_card = ac.get_parent()
	ask_card.name = "DeclareCard"
	ask_card.visible = false
	ask_text = Words.wrap(ac, "", TEXT_ART)
	ask_text.name = "DeclareText"
	var yn := EUI.hbox(ac, 3)
	ask_yes = EUI.button(yn, "Yes, declare war", 17)
	ask_yes.name = "DeclareYes"
	ask_yes.pressed.connect(_declare)
	var stay := EUI.button(yn, "No, stay at peace", 17)
	stay.name = "DeclareNo"
	stay.pressed.connect(func(): _set_asking(false))
	var btns := EUI.hbox(part, 3)
	offer_btn = EUI.button(btns, "Offer an agreement", 17)
	offer_btn.name = "OfferAgreement"
	offer_btn.pressed.connect(func(): open_form(0))
	surrender_btn = EUI.button(btns, "Offer to surrender", 17)
	surrender_btn.name = "OfferSurrender"
	surrender_btn.pressed.connect(open_surrender)
	declare_btn = EUI.button(btns, "Declare war", 17)
	declare_btn.name = "DeclareWar"
	declare_btn.pressed.connect(func(): _set_asking(true))
	form = CivForm.new(right)
	form.send = func(cmd):
		_rest[0] = Time.get_ticks_msec()
		send.call(cmd)
	form.done.connect(func():
		_seen = []
		if box.visible:
			refresh())

static func _muted(l: Label) -> Label:
	l.add_theme_color_override(&"font_color", EUI.MUTED)
	return l

# --- Public API --------------------------------------------------------------------------------------------------------

func open(p_sim, p_me: int, p_multi: bool) -> void:
	sim = p_sim
	me = p_me
	multi = p_multi
	box.visible = true
	forget()
	refresh()

func close() -> void:
	form.close()
	asking = false
	box.visible = false
	EUI.clear(list)
	forget()
	again = false
	form.again = false

func forget() -> void:
	_rows_seen = []
	_seen = []
	_live = []
	_ask = []
	_rest = {}

func select(c: int) -> void:
	if not c in CW.met(sim, me):
		return
	if c != cid:
		_rows_seen = []                 # the player's own click: drawn now, held or not
	cid = c
	_ask = []
	asking = false
	form.close()
	_seen = []
	refresh()

## A new agreement (0), or other terms for the offer `answer_to`.
func open_form(answer_to: int) -> void:
	if cid < 0:
		return
	_ask = []
	part.visible = false
	form.open(sim, me, cid, answer_to)

## Giving up a war: the same form, filled in. If they wait for my answer, it answers that offer.
func open_surrender() -> void:
	if cid < 0:
		return
	var o: Dictionary = CW.engine(sim).open_paper(cid, me)
	_ask = []
	part.visible = false
	form.open(sim, me, cid, int(o.id) if String(o.get("state", "")) == "offered" else 0, true)

static func version(s) -> int:
	var d = s.get("diplo") if s != null else null
	return int(d.version) if d != null else -1

## Who to show first: a civ that waits for my answer, one that warned me, the last one looked at, the first one met.
func _first(ids: Array) -> int:
	if cid in ids:
		return cid
	for c in ids:
		var s: Dictionary = CW.engine(sim).summary(sim, c, me)
		if String(s.open.get("state", "")) == "offered" or int(s.war_in) > 0:
			return c
	return int(ids[0]) if not ids.is_empty() else -1

## Why a new offer can't be started now: the sim's words for an offer of peace, unless they are about peace itself
## (the form shows those for the terms picked there).
func offer_stop() -> String:
	for q in [{"k": "map", "s": 0, "n": 0}, {"k": "peace", "s": 0, "n": 0}]:
		var no: String = Diplo.offer_refusal(sim, me, Commands.diplo_offer(int(sim.tick), cid, [q], 0, 0))
		if no == "" or no.begins_with("You already have that"):
			return ""
		if q.k == "peace":
			return no
	return ""

## Does the page wait to be drawn again?
func due() -> bool:
	return again or form.again

func refresh() -> void:
	if sim == null or not box.visible:
		return
	again = false
	if version(sim) != _ver:
		_ver = version(sim)
		_rest = {}                   # the sim answered
	var ids := CW.met(sim, me)
	cid = _first(ids)
	_rows(ids)
	none.visible = cid < 0
	part.visible = cid >= 0 and not form.is_open()
	if cid < 0:
		return
	if form.is_open():
		form.refresh()
		return
	_head()
	var now := [cid, _ver, _ask.duplicate()]
	if now != _seen and not (not _seen.is_empty() and int(_seen[0]) == cid and EUI.held(list)):
		var keep := scroll.scroll_vertical if not _seen.is_empty() and int(_seen[0]) == cid else 0
		_seen = now
		_build()
		scroll.set_deferred(&"scroll_vertical", keep)
		for b in WholeRows._boxes(list):      # the new cards: no line of theirs is ever drawn cut in half
			(b as Container).sort_children.connect(WholeRows._soon.bind(list, true))
	live()

# --- Drawing -----------------------------------------------------------------------------------------------------------

func _rows(ids: Array) -> void:
	var now: Array = []
	for c in ids:
		var ln: Array = CW.row_line(sim, me, c)
		var st := Diplo.standing_of(sim, c, me)
		var word := CW.cap(Diplo.standing_word(st)) if CW.alive(sim, c) else ""
		if Diplo.standing_word(st) == "hostile" and String(ln[0]).begins_with("At peace"):
			word = ""                # a signed peace holds whatever they think of me: "Hostile" beside it read as a war
		var o: Dictionary = CW.engine(sim).open_paper(c, me)
		now.append([c, CW.name_of(sim, c), word, _tone(st), ln[0], ln[1], c == cid, String(o.get("state", "")) == "offered"])
	if now == _rows_seen:
		for c in rows:                # a click on the row that is chosen already turned its light off
			rows[c].set_pressed_no_signal(c == cid)
		return
	if not _rows_seen.is_empty() and EUI.held(rows_box):
		return
	_rows_seen = now
	row_builds += 1
	EUI.clear(rows_box)
	rows = {}
	for r in now:
		var b := Button.new()
		b.name = "CivRow_%d" % int(r[0])
		b.theme_type_variation = &"WorldListItem"
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.set_pressed_no_signal(bool(r[6]))
		b.tooltip_text = String(r[1])
		GameTheme.set_min(b, Vector2(LEFT_ART - 10, 28))
		rows_box.add_child(b)
		b.pressed.connect(select.bind(int(r[0])))
		rows[int(r[0])] = b
		var m := MarginContainer.new()
		m.mouse_filter = Control.MOUSE_FILTER_IGNORE
		m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		m.add_theme_constant_override(&"margin_left", int(GameTheme.px(8)))
		m.add_theme_constant_override(&"margin_right", int(GameTheme.px(5)))
		for side in [&"margin_top", &"margin_bottom"]:
			m.add_theme_constant_override(side, int(GameTheme.px(2)))
		b.add_child(m)
		var c := EUI.vbox(m, 0)
		c.alignment = BoxContainer.ALIGNMENT_CENTER
		var h := EUI.hbox(c, 3)
		var nm := EUI.cell(h, String(r[1]), 20)
		nm.name = "Who"
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_tint(EUI.note(h, String(r[2])), int(r[3])).name = "Standing"
		if bool(r[7]):
			badge.call(h, 1)
		var ln := EUI.cell(c, String(r[4]), 20)
		ln.name = "Line"
		_tint(ln, int(r[5]))

## The colour goes with the sim's own word for the standing, so the same word never shows in two colours.
static func _tone(st: int) -> int:
	return int({"hostile": 2, "cold": 2, "neutral": 0}.get(Diplo.standing_word(st), 1))

static func _tint(l: Label, tone: int) -> Label:
	l.add_theme_color_override(&"font_color", [EUI.MUTED, EUI.GOOD, EUI.BAD][tone])
	return l

func _head() -> void:
	var on := CW.alive(sim, cid)
	var st := Diplo.standing_of(sim, cid, me)
	head_name.text = CW.name_of(sim, cid)
	head_state.text = "%s (standing %d)" % [CW.cap(Diplo.standing_word(st)), st] if on else "Gone"
	_tint(head_state, _tone(st) if on else 0)
	temper.text = String(CW.TEMPER_TEXT[Diplo.TEMPERS[Diplo.temper(sim, cid)]])
	temper.visible = on
	var p: Array = CW.price_line(sim, me, cid)
	prices.text = String(p[0])
	prices.visible = prices.text != ""
	_tint(prices, int(p[1]))
	war_text.text = CW.war_text(sim, me, cid)
	war_card.visible = war_text.text != ""
	letters.visible = multi
	var no := offer_stop()
	offer_btn.disabled = no != "" or _resting(0)
	var mine: bool = String(CW.engine(sim).open_paper(cid, me).get("state", "")) == "waiting"
	surrender_btn.visible = on and bool(CW.engine(sim).summary(sim, cid, me).get("war", false))
	surrender_btn.disabled = mine or _resting(0)
	if surrender_btn.visible and mine:
		no += " Take yours back to offer something else."
	var s: Dictionary = CW.engine(sim).summary(sim, cid, me)
	declare_btn.visible = on and int(sim.difficulty) != Defs.Difficulty.PEACEFUL and not bool(s.get("war", false)) \
		and int(s.get("war_in", 0)) == 0 and int(s.get("war_mine", 0)) == 0
	asking = asking and declare_btn.visible
	declare_btn.disabled = asking or _resting(-1)
	ask_card.visible = asking
	if asking:
		var stop := Diplo.declare_refusal(sim, me, cid)
		ask_text.text = CW.declare_text(sim, me, cid) if stop == "" else stop
		ask_yes.disabled = stop != "" or _resting(-1)
	why.text = no
	why.visible = no != ""

func _set_asking(on: bool) -> void:
	asking = on
	again = true

func _declare() -> void:
	if Diplo.declare_refusal(sim, me, cid) == "":
		_rest[-1] = Time.get_ticks_msec()
		send.call(Commands.diplo_war(int(sim.tick), cid))
	_set_asking(false)

func _heading(text: String) -> void:
	_muted(EUI.note(list, text)).name = "Part_" + text.get_slice(" ", 0)

## The open offer, then what is signed, then what is over (newest first). A paper that answered another stands above
## it, the older versions set in under it.
func _build() -> void:
	builds += 1
	EUI.clear(list)
	_live = []
	var dip = CW.engine(sim)
	var all: Array = dip.papers_of(me, "", cid)
	var under := {}                # ids shown under a newer version
	for d in all:
		if int(d.next) > 0 and not dip.paper(int(d.next)).is_empty():
			under[int(d.id)] = true
	var groups := [[], [], []]
	for i in range(all.size() - 1, -1, -1):
		var d: Dictionary = all[i]
		if not under.has(int(d.id)):
			groups[0 if Diplo.is_open(d) else (1 if String(d.state) == "signed" else 2)].append(d)
	for g in 3:
		if not groups[g].is_empty():
			_heading(["Waiting for an answer", "Signed", "Before"][g])
		for d in groups[g]:
			_card(d, false)
			var o: Dictionary = dip.paper(int(d.prev))
			while not o.is_empty():
				_card(o, true)
				o = dip.paper(int(o.prev))
	if all.is_empty():
		Words.wrap(list, "Nothing agreed with %s yet." % CW.name_of(sim, cid), TEXT_ART).name = "NoPapers"

func _card(d: Dictionary, under: bool) -> void:
	var id := int(d.id)
	var holder: Control = list
	if under:
		holder = MarginContainer.new()       # (a box to WholeRows: its card's lines are rows like the others')
		holder.mouse_filter = Control.MOUSE_FILTER_PASS
		holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		GameTheme.set_indent(holder, int(UNDER_ART))
		list.add_child(holder)
	var card := EUI.card(holder)
	var pc := card.get_parent() as Control
	pc.name = "Paper_%d" % id
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var w := TEXT_ART - (UNDER_ART if under else 0.0)
	var h := EUI.hbox(card, 3)
	var nm := CW.name_of(sim, cid)
	var by := "You offered" if int(d.by) == 0 else nm + " offers"
	if int(d.prev) > 0:
		by = "You asked for other terms" if int(d.by) == 0 else nm + " asks for other terms"
	if String(d.state) == "signed":
		by = "Agreement with " + nm
	elif String(d.state) == "lapsed":
		by = "Expired terms from " + nm
	elif int(CW.demand_of(sim, cid, me).get("id", 0)) == id:
		by = nm + " demands"
	EUI.label(h, by).name = "By"
	EUI.spacer(h)
	EUI.note(h, LettersView.ago_text(int(sim.tick), int(d.start) if String(d.state) == "signed" else int(d.made))).name = "Ago"
	GameTheme.set_min(EUI.hbox(h), Vector2(4, 0))      # clear of the scroll bar
	var c := {"id": id, "d": d}
	var signed := String(d.state) == "signed"
	_terms(card, d, w, signed, c)
	var len_t := days_text(d)
	if len_t != "" and not signed:
		_muted(Words.wrap(card, len_t, w)).name = "Days"
	c["state"] = Words.wrap(card, "", w)
	c.state.name = "State"
	if signed:
		if int(d.renew) == 1:
			_muted(EUI.note(card, "On the end date it renews, if they still agree.")).name = "Renews"
		c["cost"] = _muted(Words.wrap(card, "", w))
		c.cost.name = "Cost"
	_live.append(c)
	if under or not (Diplo.is_open(d) or signed):
		return
	var b := EUI.hbox(card, 3)
	c["btns"] = []
	if signed:
		if _ask == [id, -1]:
			_btn(b, c, "Yes, break it", "BreakYes", func(): _do(id, Commands.diplo_break(int(sim.tick), id, -1)))
			_btn(b, c, "Keep it", "BreakNo", func(): _set_ask([]))
		else:
			_btn(b, c, "Break it" if (d.terms as Array).size() == 1 else "Break all of it", "Break", func(): _set_ask([id, -1]))
			if not _ask.is_empty() and int(_ask[0]) == id:      # one term's Break was pressed
				_btn(b, c, "Keep it", "BreakNo", func(): _set_ask([]))
		if int(d.renew) == 1:
			_btn(b, c, "Don't renew", "StopRenew", func(): _do(id, Commands.diplo_decline(int(sim.tick), id)))
	elif String(d.state) == "offered":
		_btn(b, c, "Sign", "Sign", func(): _do(id, Commands.diplo_accept(int(sim.tick), id)))
		_btn(b, c, "Counter", "CounterCiv", func(): open_form(id))
		_btn(b, c, "Decline", "DeclineCiv", func(): _do(id, Commands.diplo_decline(int(sim.tick), id)))
	else:
		_btn(b, c, "Take it back", "TakeBackCiv", func(): _do(id, Commands.diplo_decline(int(sim.tick), id)))
	c["why"] = Words.wrap(card, "", w)
	c.why.name = "PaperWhy"

static func days_text(d: Dictionary) -> String:
	var n := int(d.days)
	if n <= 0:
		return "" if (d.terms as Array).all(func(q): return Diplo._spent(q)) else "It has no end date."
	return "It runs for %s%s." % ["1 day" if n == 1 else "%d days" % n, ", then renews if they still agree" if int(d.renew) == 1 else ""]

## The terms in the sim's words. Against the version before: a new or changed term is green, what it was is struck out.
func _terms(card: Control, d: Dictionary, w: float, signed: bool, c: Dictionary) -> void:
	var nm := CW.name_of(sim, cid)
	var before: Dictionary = CW.engine(sim).paper(int(d.prev))
	var old: Array = before.get("terms", [])
	var ts: Array = d.terms
	c["costs"] = []
	for i in ts.size():
		var q: Array = ts[i]
		var row := EUI.hbox(card, 3)
		row.name = "Term_%d" % i
		var parts: bool = signed and ts.size() > 1 and not Diplo._spent(q)
		var l := Words.wrap(row, CW.cap(Defs.one_words(Diplo.term_text(sim, q, nm))), w - (112.0 if parts else 0.0))
		l.name = "TermText"
		if not before.is_empty() and not q in old:
			l.add_theme_color_override(&"font_color", EUI.GOOD)
		if parts:
			EUI.spacer(row)
			var id := int(d.id)
			var ask: bool = _ask == [id, i]
			c["btns"] = []
			var cost := _muted(EUI.note(row, ""))
			cost.name = "TermCost"
			c.costs.append([i, cost])
			var b := EUI.button(row, "Yes, break" if ask else "Break")
			b.name = "BreakTerm"
			b.pressed.connect((func(): _do(id, Commands.diplo_break(int(sim.tick), id, i))) if ask else (func(): _set_ask([id, i])))
			c["term_btns"] = c.get("term_btns", []) + [b]
	for q in old:
		if not q in ts:
			Words.struck(card, CW.cap(Defs.one_words(Diplo.term_text(sim, q, nm)))).name = "OldTerm"

func _btn(parent: Control, c: Dictionary, text: String, nm: String, f: Callable) -> void:
	var b := EUI.button(parent, text)
	b.name = nm
	b.pressed.connect(f)
	c.btns.append(b)

func _set_ask(a: Array) -> void:
	_ask = a
	again = true                     # not while the pressed button is still sending its signal

func _do(id: int, cmd: Dictionary) -> void:
	if Diplo.answer_refusal(sim, me, cmd) != "":
		again = true
		return
	_ask = []
	send.call(cmd)
	_rest[id] = Time.get_ticks_msec()
	live()

func _resting(id: int) -> bool:
	return _rest.has(id) and Time.get_ticks_msec() - int(_rest[id]) < REST_MS

## Times, costs and greyed buttons.
func live() -> void:
	for c in _live:
		var d: Dictionary = c.d
		var st: Array = CW.state_line(sim, d)
		c.state.text = String(st[0])
		_tint(c.state, int(st[1]))
		if c.has("cost"):
			var part: int = int(_ask[1]) if not _ask.is_empty() and int(_ask[0]) == int(c.id) else -1
			c.cost.text = CW.cost_text(sim, d, part if part < (d.terms as Array).size() else -1)
		for e in c.costs:
			e[1].text = "costs %d" % CW.engine(sim).break_cost(sim, d, int(e[0]))
		if not c.has("why"):
			continue
		var op := {"signed": "break", "offered": "accept"}.get(String(d.state), "decline") as String
		var cmd := Commands.diplo_decline(int(sim.tick), int(c.id))
		if op == "break":
			cmd = Commands.diplo_break(int(sim.tick), int(c.id), -1)
		elif op == "accept":
			cmd = Commands.diplo_accept(int(sim.tick), int(c.id))
		var no: String = Diplo.answer_refusal(sim, me, cmd)
		c.why.text = no
		c.why.visible = no != ""
		for b in c.btns + c.get("term_btns", []):
			b.disabled = no != "" or _resting(int(c.id))
