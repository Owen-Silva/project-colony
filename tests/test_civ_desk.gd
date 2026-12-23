extends RefCounted
## civs-c2: the "Civilizations" page of the Diplomacy desk (ui/diplo/civ_view.gd, civ_form.gd) and the prices on the
## Trade screen, pressed through their REAL controls: every kind of term offered, signed, broken, declined and countered
## once, in single player and by both players of a two player world. After every step the words and numbers on screen
## must be the sim's own.

const TDS = preload("res://tests/test_diplo_screen.gd")
const TC = preload("res://tests/test_civ_diplo.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Trade = preload("res://sim/trade.gd")
const Desk = preload("res://ui/diplo_screen.gd")
const TradeScreen = preload("res://ui/trade_screen.gd")
const CW = preload("res://ui/diplo/civ_words.gd")
const DAY := Defs.DAY_TICKS

## One player at the desk. ui = the letters UI that owns it (null = single player).
class Seat extends RefCounted:
	var desk
	var host
	var ui = null
	var me := 0
	func tick(n := 3) -> void:
		for i in n:
			if ui != null:
				ui._process(0.6)
			if desk.is_open():
				desk._process(0.6)
	func find(nm: String, inside: Node = null) -> Node:
		return (inside if inside != null else desk.civs.box).find_child(nm, true, false)
	func text(nm: String, inside: Node = null) -> String:
		var n := find(nm, inside)
		return String(n.text) if n != null else "<no %s>" % nm
	func card(id: int) -> Node:
		return find("Paper_%d" % id, desk.civs.list)

static func _solo(t, s) -> Seat:
	var c := Seat.new()
	c.host = TDS.Host.new()
	c.host.sim = s
	t.root.add_child(c.host)
	c.desk = Desk.new()
	c.desk.solo = true
	c.host.add_child(c.desk)
	c.desk.sim_fn = func(): return s
	c.desk.infos_fn = func(): return []
	c.desk.roster_fn = func(): return {}
	c.desk.enq = c.host._enq
	c.desk.open(0)
	return c

static func _seat(client, me: int) -> Seat:
	var c := Seat.new()
	c.host = client.host
	c.ui = client.ui
	c.desk = client.desk
	c.me = me
	c.ui.open_deals(-1)              # what the Letters button and main.open_diplomacy do
	c.desk.show_civ()
	c.tick()
	return c

static func _meet(s, pid: int) -> void:
	for cid in s.civs.civ_ids():
		s.players[pid].trade.meet(s, cid, "test")

## A fresh, friendly pair: no grudge, no warning.
static func _calm(s, c: Seat, cid: int, st := 95) -> void:
	var w: Array = TC._at(s, cid, st, c.me)
	for i in [Diplo.GRUDGE, Diplo.DUTY, Diplo.EMB, Diplo.WARN, Diplo.WAR, Diplo.MISS]:
		w[i] = 0
	w[Diplo.IDEA] = s.tick                      # it writes nothing by itself for a while
	s.diplo.word[c.me] = 0
	s.diplo._after(s, s.tick)
	c.tick()

static func _press(t, c: Seat, nm: String, inside: Node = null) -> bool:
	var b = c.find(nm, inside)
	var fit: bool = b != null and b.is_visible_in_tree() and not b.disabled
	t.check(fit, "%s can be pressed (%s; '%s' '%s')" % [nm, "missing" if b == null else "shown %s greyed %s" % [b.is_visible_in_tree(),
		b.disabled], c.text("CivWhy"), c.text("CivFormWhy")])
	if fit:
		b.pressed.emit()
		c.tick()
	return fit

static func _pick(t, c: Seat, nm: String, i: int, inside: Node = null) -> void:
	var o = c.find(nm, inside)
	var fit: bool = o != null and o.is_visible_in_tree() and not o.disabled and i < o.item_count and not o.is_item_disabled(i)
	t.check(fit, "%s: choice %d can be picked" % [nm, i])
	if fit:
		o.select(i)
		o.item_selected.emit(i)
		c.tick()

static func _row(c: Seat, cid: int) -> Button:
	return c.desk.civs.rows.get(cid)

static func _show(t, c: Seat, cid: int) -> void:
	var b := _row(c, cid)
	t.check(b != null and b.is_visible_in_tree(), "the civ has a row")
	b.set_pressed_no_signal(not b.button_pressed)     # what a mouse click does to a toggle button
	b.pressed.emit()
	c.tick()

## Everything on the page is what the sim says.
static func _same(t, s, c: Seat, what: String) -> void:
	c.tick()
	var cid: int = c.desk.civs.cid
	var nm := Trade.civ_name(s, cid)
	var st := Diplo.standing_of(s, cid, c.me)
	t.check(c.text("CivName") == nm, "%s: name '%s'" % [what, c.text("CivName")])
	t.check(c.text("CivStanding").to_lower() == "%s (standing %d)" % [Diplo.standing_word(st), st], "%s: '%s' = %d" % [what, c.text("CivStanding"), st])
	t.check(c.text("Temper").to_lower().begins_with(Diplo.TEMPERS[Diplo.temper(s, cid)]), "%s: temper '%s'" % [what, c.text("Temper")])
	if s.diplo == null:
		return
	var pr: Array = s.diplo.price_pct(cid, c.me)
	if s.diplo.barred(cid, c.me):
		t.check(c.text("Prices").begins_with("No caravans"), "%s: no caravans '%s'" % [what, c.text("Prices")])
	elif int(pr[0]) != 100 or int(pr[1]) != 100:
		t.check(c.text("Prices").contains("pay %d%%" % pr[0]) and c.text("Prices").contains("get %d%%" % pr[1]), "%s: %s '%s'" % [what, pr, c.text("Prices")])
	var ps: Array = s.diplo.papers_of(c.me, "", cid)
	var cards := 0
	for k in c.desk.civs.list.find_children("Paper_*", "", true, false):
		cards += 1 if String(k.name).trim_prefix("Paper_").is_valid_int() else 0
	t.check(cards == ps.size(), "%s: %d cards for %d papers" % [what, cards, ps.size()])
	for d in ps:
		var card := c.card(int(d.id))
		if card == null:
			t.check(false, "%s: paper %d has no card" % [what, d.id])
			continue
		for i in d.terms.size():
			var want := Diplo.term_text(s, d.terms[i], nm)
			var got := c.text("TermText", c.find("Term_%d" % i, card))
			t.check(got.to_lower() == want.to_lower(), "%s: term '%s' = '%s'" % [what, got, want])
		t.check(c.text("State", card) == String(CW.state_line(s, d)[0]) and c.text("State", card) != "", "%s: state '%s'" % [what, c.text("State", card)])
		if String(d.state) == "signed":
			t.check(c.text("Cost", card).contains(" %d standing" % s.diplo.break_cost(s, d)), "%s: cost '%s' = %d" % [what, c.text("Cost", card), s.diplo.break_cost(s, d)])

static func _last(s, c: Seat, cid: int) -> Dictionary:
	var ps: Array = s.diplo.papers_of(c.me, "", cid) if s.diplo != null else []
	return ps.back() if not ps.is_empty() else {}

## The term of kind k the way I give it, chosen in the first row of the open form.
static func _choose(t, c: Seat, k: int) -> void:
	_pick(t, c, "Kind", k, c.find("Row_0"))
	if not k in [Diplo.PEACE, Diplo.ALLY]:
		_pick(t, c, "Side", 0, c.find("Row_0"))
	if k == Diplo.MAP:
		var side: OptionButton = c.find("Side", c.find("Row_0"))
		t.check(side.get_item_text(0) == "You share" and side.get_item_text(1) == "They share", "both sides share a map")
		_pick(t, c, "Often", 1, c.find("Row_0"))

## Break paper d with its two presses: the cost stands there first, the first press sends nothing.
static func _break(t, s, c: Seat, cid: int, d: Dictionary, what: String) -> void:
	var cost: int = s.diplo.break_cost(s, d)
	var sent: int = c.host.sent.size()
	t.check(cost > 0 and c.text("Cost", c.card(d.id)).contains(" %d standing" % cost), "%s: '%s' says %d" % [what, c.text("Cost", c.card(d.id)), cost])
	_press(t, c, "Break", c.card(d.id))
	t.check(c.host.sent.size() == sent and String(d.state) == "signed", what + ": the first press only asks")
	t.check(c.text("Cost", c.card(d.id)).contains(" %d standing" % cost), what + ": the cost stays in sight while it asks")
	var st := Diplo.standing_of(s, cid, c.me)
	_press(t, c, "BreakYes", c.card(d.id))
	t.check(String(d.state) == "broken", "%s: broken (%s)" % [what, d.state])
	t.check(Diplo.standing_of(s, cid, c.me) == st - cost, "%s: standing %d - %d = %d" % [what, st, cost, Diplo.standing_of(s, cid, c.me)])
	t.check(c.text("State", c.card(d.id)) == "You broke it.", "%s: '%s'" % [what, c.text("State", c.card(d.id))])
	_same(t, s, c, what)

## A paper the civ wrote: `side` 1 = it gives.
static func _theirs(s, c: Seat, cid: int, k: int, other: int) -> Dictionary:
	var n: int = {Diplo.TRADE: 10, Diplo.MAP: 1, Diplo.TRIBUTE: 5, Diplo.EMBARGO: other}.get(k, 0)
	var q := Diplo._read_term({"k": Diplo.KINDS[k], "s": 0 if k in [Diplo.PEACE, Diplo.ALLY] else 1, "n": n, "res": "logs" if k == Diplo.TRIBUTE else ""})
	var d: Dictionary = s.diplo._write(cid, c.me, 1, "offered", s.tick, s.tick + 3 * DAY, [q], 15, 0, "", {})
	s.diplo._after(s, s.tick)
	c.tick()
	return d

## Every kind of term: offered, signed, broken; theirs signed, declined and countered.
static func _walk(t, s, c: Seat, who: String) -> void:
	var cid := TC._easy(s)
	var other: int = s.civs.civ_ids().filter(func(x): return x != cid)[0]
	_calm(s, c, cid)
	_show(t, c, cid)
	_same(t, s, c, who + " start")
	for k in Diplo.KINDS.size():
		var what := "%s %s" % [who, Diplo.KINDS[k]]
		if k == Diplo.TOWN:   # (a town I hold: scene_test_town_term)
			_press(t, c, "OfferAgreement")
			t.check((c.find("Kind", c.find("Row_0")) as OptionButton).is_item_disabled(k), what + ": greyed while I hold no town of theirs")
			c.desk.civs.form.close()
			c.tick()
			continue
		_calm(s, c, cid)
		s.players[c.me].colony.deposit_goods(Defs.Res.LOGS, 40)
		# mine: offered
		_press(t, c, "OfferAgreement")
		_choose(t, c, k)
		var cmd: Dictionary = c.desk.civs.form.command()
		t.check(Diplo.offer_refusal(s, c.me, cmd) == "" and c.text("CivFormWhy") == "", "%s: '%s'" % [what, c.text("CivFormWhy")])
		t.check(c.text("CivSays").contains(Diplo.term_text(s, Diplo._read_term(cmd.terms[0]), Trade.civ_name(s, cid))), "%s: says '%s'" % [what, c.text("CivSays")])
		_press(t, c, "SendAgreement")
		var d := _last(s, c, cid)
		t.check(String(d.get("state", "")) == "waiting" and int(d.terms[0][0]) == k and int(d.days) == 20, "%s: the sim has it: %s" % [what, d])
		t.check(c.find("OfferAgreement").disabled and c.text("CivWhy") == Diplo.offer_refusal(s, c.me, Commands.diplo_offer(s.tick, cid, [{"k": "map", "s": 0, "n": 0}])),
			"%s: a second offer is greyed: '%s'" % [what, c.text("CivWhy")])
		_same(t, s, c, what + " waiting")
		# signed, then broken
		TC._run(s, s.tick + Diplo.ANSWER_TICKS)
		t.check(String(d.state) == "signed", "%s: they sign (%s %s)" % [what, d.state, d.why])
		_same(t, s, c, what + " signed")
		if String(d.state) == "signed":
			_break(t, s, c, cid, d, what + " broken")
		# theirs: signed
		_calm(s, c, cid)
		d = _theirs(s, c, cid, k, other)
		_same(t, s, c, what + " offered")
		t.check(_row(c, cid).find_child("Line", true, false).text == "They want an answer", what + ": the row says they wait")
		_press(t, c, "Sign", c.card(d.id))
		t.check(String(d.state) == "signed", "%s: I signed (%s)" % [what, d.state])
		_same(t, s, c, what + " signed by me")
		TC._do(s, c.me, Commands.diplo_break(s.tick, d.id))
		# theirs: declined
		_calm(s, c, cid)
		d = _theirs(s, c, cid, k, other)
		_press(t, c, "DeclineCiv", c.card(d.id))
		t.check(String(d.state) == "declined", "%s: I declined (%s)" % [what, d.state])
		_same(t, s, c, what + " declined")
		# theirs: countered. The same terms open; one more day
		_calm(s, c, cid)
		d = _theirs(s, c, cid, k, other)
		_press(t, c, "CounterCiv", c.card(d.id))
		var f = c.desk.civs.form
		t.check(f.is_open() and f.answer_to == int(d.id) and f.days == 15 and Diplo._read_term(f.terms[0]) == d.terms[0], "%s: the same terms open: %s" % [what, f.terms])
		_press(t, c, "DaysLess1")
		_press(t, c, "SendAgreement")
		var e := _last(s, c, cid)
		t.check(String(d.state) == "countered" and int(e.prev) == int(d.id) and int(e.days) == 14 and int(e.by) == 0, "%s: countered %s" % [what, e])
		var new_i: int = c.card(e.id).get_index()
		t.check(c.card(d.id).get_parent().get_index() == new_i + 1, what + ": the older version stands under it")
		_same(t, s, c, what + " countered")
		_press(t, c, "TakeBackCiv", c.card(e.id))
		t.check(String(e.state) == "declined", what + ": taken back")
		_same(t, s, c, what + " taken back")

func scene_test_every_term_single_player(t) -> void:
	var s = TC._world()
	var c := _solo(t, s)
	c.tick()
	t.check(c.desk.civs.box.is_visible_in_tree() and not c.desk.tab_players.visible and not c.desk.tab_letters.visible, "single player: this page alone")
	t.check(not c.find("NoReply").visible, "no letters in single player, so no line about them")
	_walk(t, s, c, "solo")
	c.host.queue_free()

## war-l6: a town of theirs I hold goes back on a paper made with the real controls.
func scene_test_town_term(t) -> void:
	var s = TC._world()
	var c := _solo(t, s)
	c.tick()
	var cid := TC._easy(s)
	_calm(s, c, cid)
	var sid: int = s.civs.civs[cid].settlements.back()
	s.held_towns._take(s, sid, c.me, s.tick, 0)
	s.held_towns.rows[sid].clock = 0
	_show(t, c, cid)
	_press(t, c, "OfferAgreement")
	_pick(t, c, "Kind", Diplo.TOWN, c.find("Row_0"))
	var town: String = s.civs.sets[sid].name
	t.check(c.text("CivSays").contains(town), "the paper names %s: '%s'" % [town, c.text("CivSays")])
	var st := Diplo.standing_of(s, cid, c.me)
	_press(t, c, "SendAgreement")
	var d := _last(s, c, cid)
	t.check(String(d.get("state", "")) == "waiting" and int(d.terms[0][0]) == Diplo.TOWN and int(d.terms[0][2]) == sid, "the sim has it: %s" % d)
	TC._run(s, s.tick + Diplo.ANSWER_TICKS)
	t.check(String(d.state) == "signed" and not s.held_towns.rows.has(sid) and s.civs.civs[cid].settlements.has(sid), "signed, and the town is theirs again: %s %s" % [d.state, d.why])
	t.check(Diplo.standing_of(s, cid, c.me) > st, "they trust me more: %d, was %d" % [Diplo.standing_of(s, cid, c.me), st])
	_same(t, s, c, "town given back")
	c.host.queue_free()

func scene_test_every_term_two_players(t) -> void:
	var w := TDS._setup(t, 711)
	if w.is_empty():
		return
	var s = w[0]
	for p in 2:
		_meet(s, p)
	if s.civs.civ_ids().size() < 2:
		t.check(false, "two civilizations in this world")
		return
	var a := _seat(w[1], 0)
	var b := _seat(w[2], 1)
	t.check(a.find("NoReply").is_visible_in_tree() and a.text("NoReply").contains("no reply"), "it says that letters get no reply: '%s'" % a.text("NoReply"))
	_walk(t, s, a, "Owen")
	t.check(b.find("NoPapers") != null, "Owen's agreements are not on Sam's screen")
	_walk(t, s, b, "Sam")
	_same(t, s, a, "Owen after Sam")
	# the number beside the tab, seen from the Players tab
	var cid := TC._easy(s)
	_calm(s, a, cid)
	_theirs(s, a, cid, Diplo.PEACE, 0)
	a.desk.tab_players.pressed.emit()
	a.tick()
	t.check(a.desk.tab_civs.text == "Civilizations (1)" and b.desk.tab_civs.text == "Civilizations", "1 waits for Owen, none for Sam: '%s' '%s'" % [a.desk.tab_civs.text, b.desk.tab_civs.text])
	a.desk.tab_civs.pressed.emit()
	a.tick()
	t.check(a.desk.civs.box.is_visible_in_tree(), "and back")
	TDS._end(w)

func scene_test_unmet_civs_are_not_named(t) -> void:
	var s = TC.Sim.new()
	s.new_game(77)
	var c := _solo(t, s)
	c.tick()
	var ids: Array = s.civs.civ_ids()
	var met: Array = s.players[0].trade.met_ids()
	if met.is_empty():
		t.check(c.find("NoCivs").is_visible_in_tree() and not c.desk.civs.part.visible, "nobody met: it says so")
		s.players[0].trade.meet(s, ids[0], "test")
		met = [ids[0]]
	c.tick()
	t.check(c.desk.civs.rows.keys() == met, "a row for each civ I met only: %s of %s" % [met, ids])
	_press(t, c, "OfferAgreement")
	if met.size() == 1:
		var o: OptionButton = c.find("Kind", c.find("Row_0"))
		t.check(o.is_item_disabled(Diplo.EMBARGO), "nobody else met: there is nobody to stop trade with")
	var all := _words(c.desk.root)
	for x in ids:
		t.check(x in met or not all.contains(Trade.civ_name(s, x)), "civ %d is not named" % x)
	c.host.queue_free()

static func _words(n: Node) -> String:
	var out := ""
	for prop in [&"text", &"tooltip_text"]:
		if prop in n:
			out += String(n.get(prop)) + "\n"
	if n is OptionButton:
		for i in n.item_count:
			out += n.get_item_text(i) + "\n"
	for k in n.get_children(true):
		out += _words(k)
	return out

## The same word for a standing always has the same colour: every standing from -100 to 100.
func test_standing_colour_follows_the_word(t) -> void:
	var want := {"hostile": 2, "cold": 2, "neutral": 0, "friendly": 1, "close": 1}
	var bad: Array = []
	for st in range(-100, 101):
		if preload("res://ui/diplo/civ_view.gd")._tone(st) != want[Diplo.standing_word(st)]:
			bad.append(st)
	t.check(bad.is_empty(), "standings whose colour does not match their word: %s" % [bad])

func scene_test_row_stays_lit_and_idle_is_quiet(t) -> void:
	var s = TC._world()
	var c := _solo(t, s)
	var ids: Array = s.civs.civ_ids()
	for i in 2:                                   # the same row twice: lit both times
		_show(t, c, ids[0])
		t.check(_row(c, ids[0]).button_pressed, "press %d: the chosen row is lit" % (i + 1))
	_show(t, c, ids[1])
	t.check(_row(c, ids[1]).button_pressed and not _row(c, ids[0]).button_pressed and c.desk.civs.cid == ids[1], "the next one takes over")
	var n := [c.desk.civs.builds, c.desk.civs.row_builds]
	c.tick(20)
	t.check(n == [c.desk.civs.builds, c.desk.civs.row_builds], "nothing is drawn again while nothing happens: %s" % [n])
	c.host.queue_free()

func scene_test_answers_costs_and_warnings(t) -> void:
	var s = TC._world()
	var c := _solo(t, s)
	var cid := TC._easy(s)
	var nm := Trade.civ_name(s, cid)
	_calm(s, c, cid, -60)
	_show(t, c, cid)
	# declined, with their reason
	_press(t, c, "OfferAgreement")
	_choose(t, c, Diplo.TRADE)
	_press(t, c, "SendAgreement")
	var d := _last(s, c, cid)
	TC._run(s, s.tick + Diplo.ANSWER_TICKS)
	t.check(String(d.state) == "declined" and d.why != "", "they said no: %s" % d.why)
	c.tick()
	t.check(c.text("State", c.card(d.id)) == "%s said no. %s" % [nm, Diplo.reason_text(d.why)], "the reason: '%s'" % c.text("State", c.card(d.id)))
	# a counter, with their reason, over my version
	_calm(s, c, cid, 30)
	_press(t, c, "OfferAgreement")
	_choose(t, c, Diplo.TRADE)
	for i in 10:
		_press(t, c, "DaysMore10")
	t.check(c.text("DaysN") == "120 days" and c.find("DaysMore10").disabled, "120 days is the most the sim reads: '%s'" % c.text("DaysN"))
	_press(t, c, "SendAgreement")
	d = _last(s, c, cid)
	TC._run(s, s.tick + Diplo.ANSWER_TICKS)
	var e := _last(s, c, cid)
	t.check(int(e.prev) == int(d.id) and String(e.state) == "offered", "too long: they ask for other terms (%s %s)" % [d.state, d.why])
	_same(t, s, c, "their counter")
	t.check(c.text("State", c.card(e.id)).begins_with(Diplo.reason_text(e.why)) and e.why != "", "why: '%s'" % c.text("State", c.card(e.id)))
	t.check(c.text("Days", c.card(e.id)).contains("%d days" % e.days), "how long: '%s'" % c.text("Days", c.card(e.id)))
	_press(t, c, "Sign", c.card(e.id))
	_same(t, s, c, "their counter signed")
	_break(t, s, c, cid, e, "their counter broken")
	# one part of two, and the renew switch
	_calm(s, c, cid)
	var g: Dictionary = TC._signed(s, cid, [{"k": "peace"}, {"k": "tariff", "s": 1, "n": 0}], 20, 1)
	c.tick()
	var card := c.card(g.id)
	for i in 2:
		t.check(c.text("TermCost", c.find("Term_%d" % i, card)) == "costs %d" % s.diplo.break_cost(s, g, i), "part %d: '%s'" % [i, c.text("TermCost", c.find("Term_%d" % i, card))])
	_press(t, c, "StopRenew", card)
	t.check(int(g.renew) == 0 and String(g.state) == "signed" and c.find("StopRenew", c.card(g.id)) == null, "it no longer renews and still runs")
	var sent: int = c.host.sent.size()
	_press(t, c, "BreakTerm", c.find("Term_1", c.card(g.id)))
	t.check(c.host.sent.size() == sent, "one part: the first press only asks")
	_press(t, c, "BreakNo", c.card(g.id))
	t.check(c.text("BreakTerm", c.find("Term_1", c.card(g.id))) == "Break" and c.host.sent.size() == sent, "Keep it: nothing happened")
	var cost: int = s.diplo.break_cost(s, g, 1)
	var st := Diplo.standing_of(s, cid, 0)
	_press(t, c, "BreakTerm", c.find("Term_1", c.card(g.id)))
	_press(t, c, "BreakTerm", c.find("Term_1", c.card(g.id)))
	t.check(Diplo.standing_of(s, cid, 0) == st - cost and s.diplo.at_peace(cid, 0), "the duty term is gone for %d, the peace holds" % cost)
	_same(t, s, c, "one part broken")
	# a warning: who, why, how long
	_calm(s, c, cid, -60)
	var w: Array = TC._at(s, cid, -60)
	s.tick += DAY
	w[Diplo.WARN] = s.tick - DAY / 2
	w[Diplo.GRUDGE] = 70
	s.diplo._after(s, s.tick)
	c.tick()
	var sm: Dictionary = s.diplo.summary(s, cid, 0)
	t.check(int(sm.war_in) == DAY / 2, "the sim: war in half a day")
	t.check(c.find("WarText").is_visible_in_tree() and c.text("WarText").contains(nm) and c.text("WarText").contains("12 game hours") and c.text("WarText").contains("Why:"),
		"the notice: '%s'" % c.text("WarText"))
	t.check(_row(c, cid).find_child("Line", true, false).text == "War in 12 game hours", "the row: '%s'" % _row(c, cid).find_child("Line", true, false).text)
	w[Diplo.WARN] = 0
	w[Diplo.WAR] = 1
	s.diplo._after(s, s.tick)
	_same(t, s, c, "at war")
	t.check(c.text("WarText").contains("at war with you") and c.text("Prices").contains("war"), "at war: '%s' '%s'" % [c.text("WarText"), c.text("Prices")])
	c.host.queue_free()

func scene_test_form_controls(t) -> void:
	var s = TC._world()
	var c := _solo(t, s)
	var cid := TC._easy(s)
	_calm(s, c, cid)
	_show(t, c, cid)
	_press(t, c, "OfferAgreement")
	var f = c.desk.civs.form
	for k in [Diplo.TRADE, Diplo.TARIFF, Diplo.TRIBUTE]:
		_pick(t, c, "Kind", k, c.find("Row_0"))
		for nm in ["Less5", "More5"]:
			for i in 60:
				if c.find(nm, c.find("Row_0")).disabled:
					break
				c.find(nm, c.find("Row_0")).pressed.emit()
				c.tick(1)
			t.check(int(f.terms[0].n) == int(f.limits(k)[0 if nm == "Less5" else 1]) and not Diplo.read(f.command()).is_empty(), "%s %s stops at %d, which the sim reads" % [Diplo.KINDS[k], nm, f.terms[0].n])
			t.check(c.text("N", c.find("Row_0")).trim_suffix("%") == str(f.terms[0].n), "and shows it")
	while not c.find("AddTerm").disabled:
		var n0: int = f.terms.size()
		_press(t, c, "AddTerm")
		if f.terms.size() == n0:
			break
	t.check(f.terms.size() == Diplo.MAX_TERMS and f.refusal() == c.text("CivFormWhy"), "six terms at most: %d '%s'" % [f.terms.size(), c.text("CivFormWhy")])
	_pick(t, c, "Kind", Diplo.PEACE, c.find("Row_0"))
	_pick(t, c, "Kind", Diplo.PEACE, c.find("Row_1"))
	t.check(c.find("SendAgreement").disabled and c.text("CivFormWhy") == "The same term is in there twice.", "greyed with the sim's words: '%s'" % c.text("CivFormWhy"))
	_press(t, c, "Remove", c.find("Row_1"))
	t.check(f.terms.size() == Diplo.MAX_TERMS - 1, "X takes one out")
	c.find("Renew").button_pressed = true
	c.tick()
	t.check(int(f.command().renew) == 1, "the renew switch goes out with it")
	for i in 3:
		if not c.find("DaysLess10").disabled:
			_press(t, c, "DaysLess10")
	t.check(c.text("DaysN") == "no end date" and int(f.command().renew) == 0 and c.find("Renew").disabled, "no end date, so nothing to renew")
	_press(t, c, "CivFormBack")
	t.check(not f.is_open() and c.host.sent.is_empty() and c.find("OfferAgreement").is_visible_in_tree(), "Back sends nothing")
	c.host.queue_free()

func scene_test_trade_screen_prices(t) -> void:
	var s = TC._world()
	var cid := TC._easy(s)
	TC._at(s, cid, 60)
	var scr = TradeScreen.new()
	scr.sim = s
	t.root.add_child(scr)
	scr.open(s)
	var line := func() -> String:
		scr.refresh(s)
		for p in scr._parts:
			if int(p.id) == cid:
				return String(p.prices.text)
		return "<no card>"
	t.check(line.call() == "Their usual prices", "nothing agreed: '%s'" % line.call())
	TC._signed(s, cid, [{"k": "trade", "s": 1, "n": 10}], 20)
	var pr: Array = s.diplo.price_pct(cid, 0)
	t.check(int(pr[0]) == 90 and line.call().contains("%d%%" % pr[0]) and line.call().contains("%d%%" % pr[1]), "better prices: '%s' = %s" % [line.call(), pr])
	var w: Array = TC._at(s, cid, 0)
	w[Diplo.GRUDGE] = 20
	w[Diplo.DUTY] = 20
	s.diplo._after(s, s.tick)
	t.check(s.diplo.duty_of(cid, 0) == 0 or line.call().contains("duty on your goods is %d%%" % s.diplo.duty_of(cid, 0)), "their duty: '%s' = %d" % [line.call(), s.diplo.duty_of(cid, 0)])
	w[Diplo.EMB] = 1
	s.diplo._after(s, s.tick)
	t.check(s.diplo.barred(cid, 0) and line.call().begins_with("No caravans: "), "stopped: '%s'" % line.call())
	var got := []
	scr.agreements.connect(func(x): got.append(x))
	for p in scr._parts:
		if int(p.id) == cid:
			t.check(p.deal.is_visible_in_tree() and not p.deal.disabled, "Agreements can be pressed")
			p.deal.pressed.emit()
	t.check(got == [cid], "Agreements asks for the desk at this civ: %s" % [got])
	t.root.remove_child(scr)
	scr.queue_free()
