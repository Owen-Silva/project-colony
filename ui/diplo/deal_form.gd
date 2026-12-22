extends RefCounted
## civs-b2: the deal form of the Diplomacy desk: a new offer, or a counter-offer to one (`answer_to`). It stands where
## the thread stands. The Send button asks the sim (`offer_refusal` / `answer_refusal`) and shows its own words when it
## would say no; nothing here decides on its own what is allowed.

const Commands = preload("res://sim/commands.gd")
const Deals = preload("res://sim/deals.gd")
const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Letters = preload("res://sim/letters.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const Inventory = preload("res://ui/inventory.gd")
const Words = preload("res://ui/diplo/deal_words.gd")
const WayFinder = preload("res://ui/diplo/way_finder.gd")

const TEXT_ART := 326.0

signal done                   # sent, or Back

var box: VBoxContainer        # the form's whole body (the desk shows and hides it)
var title: Label
var give_pick: OptionButton
var want_pick: OptionButton
var give_n: Label
var want_n: Label
var give_btns: Array = []     # -10, -1, +1, +10
var want_btns: Array = []
var give_map: CheckBox
var want_map: CheckBox
var mode_pick: OptionButton
var trip: Label
var says: Label
var store: Label
var why: Label
var send_btn: Button
var back_btn: Button

var finder
var send: Callable
var sim = null
var me := -1
var to := -1
var who := ""
var stop := ""
var answer_to := 0            # the offer this one answers (0 = a new offer)
var give := ""                # a GIFTABLE id, "" = nothing
var want := ""
var gn := 0
var wn := 0
var mode := 0
var sends := 0                # tests
var _open := false

func _init(parent: Control) -> void:
	box = EUI.vbox(parent, 4)
	box.name = "Form"
	box.visible = false
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	title = EUI.heading(box, "")
	title.name = "FormTitle"
	var a := _side("You give", "Give", give_btns, func(i): _pick(true, i), func(by): _add(true, by))
	give_pick = a[0]
	give_n = a[1]
	give_map = _check("Share my map", "GiveMap", "They get a copy of what you have explored so far. They don't see what you explore later.")
	var b := _side("You want", "Want", want_btns, func(i): _pick(false, i), func(by): _add(false, by))
	want_pick = b[0]
	want_n = b[1]
	want_map = _check("Ask for their map", "WantMap", "You get a copy of what they have explored so far.")
	var mh := EUI.hbox(box, 4)
	EUI.cell(mh, "Send by", 46)
	mode_pick = _option(mh, "SendBy", 70)
	mode_pick.item_selected.connect(func(i): pick_mode(int(WayFinder.MODES[i])))
	trip = EUI.note(mh, "")
	trip.name = "Trip"
	trip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	trip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	says = Words.wrap(box, "", TEXT_ART)
	says.name = "Says"
	store = Words.wrap(box, "", TEXT_ART)
	store.name = "Store"
	var pad := Control.new()
	pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(pad)
	why = Words.wrap(box, "", TEXT_ART)
	why.name = "FormWhy"
	var foot := EUI.hbox(box, 4)
	send_btn = EUI.button(foot, "Send offer", 17)
	send_btn.name = "SendOffer"
	send_btn.pressed.connect(submit)
	back_btn = EUI.button(foot, "Back", 17)
	back_btn.name = "FormBack"
	back_btn.pressed.connect(close)

func _side(head: String, nm: String, btns: Array, pick: Callable, add: Callable) -> Array:
	var h := EUI.hbox(box, 3)
	EUI.cell(h, head, 46)
	var o := _option(h, nm + "Pick", 124)
	o.item_selected.connect(pick)
	var n: Label
	for by in [-10, -1, 0, 1, 10]:
		if by == 0:
			n = EUI.cell(h, "0", 20)
			n.name = nm + "N"
			n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			continue
		var b := EUI.button(h, "%+d" % by)
		b.name = "%s%s%d" % [nm, "Less" if by < 0 else "More", absi(by)]
		GameTheme.set_min(b, Vector2(24, 15))
		b.pressed.connect(add.bind(by))
		btns.append(b)
	return [o, n]

func _option(parent: Control, nm: String, art_w: int) -> OptionButton:
	var o := OptionButton.new()
	o.name = nm
	o.focus_mode = Control.FOCUS_NONE
	o.clip_text = true
	o.fit_to_longest_item = false
	o.add_theme_constant_override(&"icon_max_width", int(GameTheme.px(10)))
	GameTheme.set_font(o, 1)
	GameTheme.set_min(o, Vector2(art_w, 15))
	parent.add_child(o)
	return o

func _check(text: String, nm: String, tip: String) -> CheckBox:
	var h := EUI.hbox(box, 3)
	EUI.cell(h, "", 46)
	var c := CheckBox.new()
	c.name = nm
	c.text = text
	c.tooltip_text = tip
	c.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(c, 1)
	c.toggled.connect(func(_on): refresh())
	h.add_child(c)
	return c

# --- Public API --------------------------------------------------------------------------------------------------------

## A new offer to `p_to`, or (p_answer > 0) a counter-offer: it starts as the offer it answers, seen from my side.
func open(p_sim, p_me: int, p_to: int, p_who: String, p_answer: int, p_stop: String) -> void:
	sim = p_sim
	me = p_me
	to = p_to
	who = p_who
	stop = p_stop
	answer_to = p_answer
	give = ""
	want = ""
	gn = 0
	wn = 0
	mode = DT.M_FOOT
	var gm := false
	var wm := false
	if answer_to > 0:
		var d: Dictionary = Words.engine(sim).deal(answer_to)
		var a := Deals.mine(d, me)
		var b := Deals.theirs(d, me)
		if not a.is_empty() and not b.is_empty():
			give = _id(int(a.res))
			gn = int(a.n) if give != "" else 0
			gm = bool(a.map)
			want = _id(int(b.res))
			wn = int(b.n) if want != "" else 0
			wm = bool(b.map)
	give_map.set_pressed_no_signal(gm)
	want_map.set_pressed_no_signal(wm)
	title.text = "A counter-offer to %s" % who if answer_to > 0 else "Offer %s a deal" % who
	send_btn.text = "Send counter-offer" if answer_to > 0 else "Send offer"
	_fill()
	_open = true
	box.visible = true
	refresh()

func close() -> void:
	if not _open:
		return
	_open = false
	box.visible = false
	done.emit()

func is_open() -> bool:
	return _open

func pick_mode(m: int) -> void:
	mode = m
	finder.drop()
	gn = mini(gn, cap(true))
	refresh()

## The most of one good a side may give: what my way carries, and for their side the most any way carries (they choose
## their own when they accept).
func cap(mine: bool) -> int:
	if not mine:
		return Letters.gift_cap(DT.M_SHIP)
	var pp: Array = WayFinder.ports(sim, me, to, mode)
	return Letters.gift_cap(DT.M_FOOT if mode == DT.M_FOOT or pp[1] == 0 else mode)

## The command as the form stands now, with the way found so far.
func command(way: Dictionary) -> Dictionary:
	var gm := 1 if give_map.button_pressed else 0
	var wm := 1 if want_map.button_pressed else 0
	if answer_to > 0:
		return Commands.deal_counter(int(sim.tick), answer_to, give, gn, want, wn, gm, wm, String(way.route), mode, way.pts)
	return Commands.deal_offer(int(sim.tick), to, give, gn, want, wn, gm, wm, String(way.route), mode, way.pts)

func refusal(cmd: Dictionary) -> String:
	if stop != "":
		return stop
	var dl = Words.engine(sim)
	return dl.answer_refusal(sim, me, cmd) if answer_to > 0 else dl.offer_refusal(sim, me, cmd)

func submit() -> void:
	if not _open:
		return
	var cmd := command(finder.ask(sim, me, to, mode))
	if refusal(cmd) != "":
		refresh()
		return
	sends += 1
	send.call(cmd)
	close()

# --- Internals ---------------------------------------------------------------------------------------------------------

static func _id(res: int) -> String:
	var nm := String(Defs.RES_NAMES[res]) if res >= 0 and res < Defs.RES_COUNT else ""
	return nm if nm in Commands.GIFTABLE else ""

static func _res(id: String) -> int:
	return Defs.res_index(id) if id != "" else -1

func _fill() -> void:
	for o: OptionButton in [give_pick, want_pick]:
		o.clear()
		o.add_item("Nothing")
		for g in Commands.GIFTABLE:
			var r := Defs.res_index(String(g))
			var t: String = LettersView.res_name(r).capitalize()
			if o == give_pick:
				t += " (%d)" % Words.have(sim, me, r)      # the line under the form says "You have 245 logs"
			o.add_icon_item(Inventory.good_icon(r), t)
	give_pick.select(Commands.GIFTABLE.find(give) + 1)
	want_pick.select(Commands.GIFTABLE.find(want) + 1)
	WayFinder.fill_modes(mode_pick, sim, me, mode)

func _pick(mine: bool, i: int) -> void:
	var id := String(Commands.GIFTABLE[i - 1]) if i >= 1 and i <= Commands.GIFTABLE.size() else ""
	var n := 0
	if id != "":
		n = clampi(gn if mine else wn, 1, cap(mine))
		if (gn if mine else wn) == 0:
			n = 10
	if mine:
		give = id
		gn = n
	else:
		want = id
		wn = n
	refresh()

func _add(mine: bool, by: int) -> void:
	if (give if mine else want) == "":
		return
	if mine:
		gn = clampi(gn + by, 1, cap(true))
	else:
		wn = clampi(wn + by, 1, cap(false))
	refresh()

## "If Sam says yes, you give 10 stone and get 20 logs and a copy of their map."
func says_text() -> String:
	var g := Words.gives(_res(give), gn, "a copy of your map" if give_map.button_pressed else "")
	var w := Words.gives(_res(want), wn, "a copy of their map" if want_map.button_pressed else "")
	if g == "nothing" and w == "nothing":
		return "Pick what you give and what you want."
	return "If %s says yes, you give %s and get %s." % [who, g, w]

func store_text() -> String:
	var out: Array = []
	if give != "":
		var h := Words.have(sim, me, _res(give))
		out.append("You have %s in your store. Nothing leaves it until %s says yes." % [Words.goods(_res(give), h), who])
		if h < gn:
			out.append("That is less than you offer, so %s can't accept yet." % who)
	if want != "":
		out.append("You can't see how much %s has." % who)
	return " ".join(out)

## Every label, the greyed buttons and the sim's reason (on a press, and twice a second while the form is open).
func refresh() -> void:
	if not _open or sim == null:
		return
	give_n.text = str(gn)
	want_n.text = str(wn)
	for i in 4:
		var by: int = [-10, -1, 1, 10][i]
		give_btns[i].disabled = give == "" or (gn <= 1 if by < 0 else gn >= cap(true))
		want_btns[i].disabled = want == "" or (wn <= 1 if by < 0 else wn >= cap(false))
	says.text = says_text()
	store.text = store_text()
	store.add_theme_color_override(&"font_color", EUI.BAD if give != "" and Words.have(sim, me, _res(give)) < gn else EUI.MUTED)
	var way: Dictionary = finder.ask(sim, me, to, mode)
	var t := WayFinder.trip_text(way)
	if t != "" and int(way.fuel) > 0:
		t += " It burns %d fuel." % int(way.fuel)
	if String(way.no_port) != "":
		t = String(way.no_port) + " " + t
	trip.text = t
	var no: Array = [refusal(command(way)), false]
	if stop == "":
		if finder.stale(way, no[0], Words.sim_name(sim, to)):
			way = finder.ask(sim, me, to, mode)
		no = WayFinder.words(way, no[0], Words.sim_name(sim, to))
	why.text = String(no[0])
	why.add_theme_color_override(&"font_color", EUI.MUTED if bool(no[1]) else EUI.BAD)
	send_btn.disabled = String(no[0]) != ""
