extends RefCounted
## civs-b2: the Diplomacy desk (ui/diplo_screen.gd), pressed through its REAL controls. Two whole letters UIs (Owen's
## and Sam's) sit on ONE real sim; a press sends the command straight into it. After every step the words on screen
## must say what the sim's record says. Only the road search is a stand-in (the synthetic route of test_letters.gd).

const TL = preload("res://tests/test_letters.gd")
const TD = preload("res://tests/test_deals.gd")
const OD = preload("res://tests/test_orbit_drops.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Deals = preload("res://sim/deals.gd")
const Letters = preload("res://sim/letters.gd")
const Rel = preload("res://sim/army/relations.gd")
const Contract = preload("res://ui/contract.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const Desk = preload("res://ui/diplo_screen.gd")
const Words = preload("res://ui/diplo/deal_words.gd")
const PactLog = preload("res://ui/diplo/pact_log.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Rig = preload("res://tests/clicks_rig.gd")

const L := Defs.Res.LOGS
const S := Defs.Res.STONE

class RoadJob extends RefCounted:
	var keys := PackedInt32Array()
	var reason := 0
	func step(_us: int) -> bool:
		return true

class Host extends Node:
	var sim = null
	var me := 0
	var hud = null
	var sent: Array = []
	func _enq(c: Dictionary) -> void:
		sent.append(c)
		var x := c.duplicate(true)
		x["by"] = me
		sim.enqueue_net(x)
		sim.apply_due()

class Session extends RefCounted:
	signal roster_changed
	signal pings_changed
	signal sys_line(line: Dictionary)
	var role := "host"
	var code := "ABCD-1234"
	var my_pid := 0
	var list: Array = []
	var sys_lines: Array = []
	func players_info() -> Array:
		return list.duplicate(true)

class Client extends RefCounted:
	var ui
	var host
	var session
	var desk
	func tick(n := 4) -> void:
		for i in n:
			ui._process(0.6)
			if desk.is_open():
				desk._process(0.6)
	func find(nm: String, inside: Node = null) -> Node:
		return (inside if inside != null else desk.root).find_child(nm, true, false)
	func text(nm: String, inside: Node = null) -> String:
		var n := find(nm, inside)
		return String(n.text) if n != null else "<no %s>" % nm
	func card(id: int) -> Node:
		return desk.view.list.find_child("Deal_%d" % id, true, false)

static func _client(t, s, me: int, names := ["Owen", "Sam"], host = null) -> Client:
	var c := Client.new()
	c.host = host if host != null else Host.new()
	c.host.sim = s
	c.host.me = me
	t.root.add_child(c.host)
	c.session = Session.new()
	c.session.my_pid = me
	for i in names.size():
		c.session.list.append({"pid": i, "name": names[i], "civ": "", "color": i, "online": true, "host": i == 0,
			"me": i == me, "banned": false, "ping": -1, "late": false})
	c.ui = LettersUI.new()
	t.root.add_child(c.ui)
	c.ui.attach(c.host, c.session)
	c.desk = c.ui.desk
	c.desk.finder.job_fn = func(_w, a: Vector2i, b: Vector2i):
		var j := RoadJob.new()
		j.keys = TL._walk(a, b)
		return j
	return c

static func _setup(t, seed: int) -> Array:
	Contract.unbind_net()
	Contract.me_override = -1
	PlayersPanel.removed_pids.clear()
	LettersView.stand_in = null
	var s = TD._stocked(t, seed)
	return [s, _client(t, s, 0), _client(t, s, 1)] if s != null else []

static func _end(cs: Array) -> void:
	for i in range(1, cs.size()):
		cs[i].ui.detach()
		cs[i].ui.queue_free()
		cs[i].host.queue_free()

## A real press: the button must be there, on screen and not greyed.
static func _press(t, c: Client, nm: String, inside: Node = null) -> void:
	var b = c.find(nm, inside)
	var fit: bool = b != null and b.is_visible_in_tree() and not b.disabled
	t.check(fit, "%s can be pressed (%s)" % [nm, "missing" if b == null else "shown %s greyed %s, why '%s' '%s'" % [b.is_visible_in_tree(),
		b.disabled, c.text("FormWhy"), c.text("DeskWhy")]])
	if fit:
		b.pressed.emit()
	c.tick()

## What a mouse click does to a toggle button: it flips, then says it was pressed.
static func _click_row(c: Client, b: Button) -> void:
	b.set_pressed_no_signal(not b.button_pressed)
	b.pressed.emit()
	c.tick()

static func _pick(t, c: Client, nm: String, good: String) -> void:
	var o: OptionButton = c.find(nm)
	t.check(o != null and o.is_visible_in_tree(), nm + " is on screen")
	var i: int = Commands.GIFTABLE.find(good) + 1
	o.select(i)
	o.item_selected.emit(i)

static func _tick_box(c: Client, nm: String, on: bool) -> void:
	c.find(nm).button_pressed = on

## The card of deal `id` on c's screen says what the record says: both sides, the state, the time left.
static func _same(t, s, c: Client, id: int, what: String) -> void:
	c.tick()
	var d: Dictionary = s.deals.deal(id)
	var me: int = c.host.me
	var card := c.card(id)
	t.check(card != null and card.is_visible_in_tree(), "%s: %s sees deal %d" % [what, "Owen" if me == 0 else "Sam", id])
	if card == null:
		return
	t.check(c.text("State", card) == Deals.state_text(s, d, me), "%s: state '%s' = '%s'" % [what, c.text("State", card), Deals.state_text(s, d, me)])
	for side in [["Give", Deals.mine(d, me)], ["Get", Deals.theirs(d, me)]]:
		var row := c.find(side[0], card)
		var q: Dictionary = side[1]
		if int(q.res) >= 0:
			t.check(c.text("Goods", row) == "%d %s" % [int(q.n), LettersView.res_name(int(q.res))], "%s: %s %s" % [what, side[0], c.text("Goods", row)])
		elif not bool(q.map):
			t.check(c.text("Goods", row) == "nothing", "%s: %s nothing" % [what, side[0]])
		t.check((c.find("Map", row) != null) == bool(q.map), "%s: %s map %s" % [what, side[0], q.map])
	t.check((c.find("Left", card) != null) == (String(d.state) == "waiting"), what + ": the time left shows only while it waits")
	if String(d.state) == "waiting":
		t.check(c.text("Left", card) == "The offer ends in %s." % Contract.game_span(s.deals.left(d, s.tick)), what + ": " + c.text("Left", card))
	var open_btns: bool = c.find("Accept", card) != null or c.find("TakeBack", card) != null
	t.check(open_btns == Deals.is_open(d), what + ": answers only on an open offer")

static func _road(s) -> void:
	TD._walk_all(s)
	TD._home_all(s)

static func _waiting_badge(c: Client, pid: int) -> int:
	var n := c.find("N", c.desk.rows[pid])
	return int(n.text) if n != null else 0

# --- the whole way through -------------------------------------------------------------------------------------------

func scene_test_offer_counter_counter_accept(t) -> void:
	var r := _setup(t, 751)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	var b: Client = r[2]
	var logs0 := [TL._stock(s, 0, L), TL._stock(s, 1, L)]
	var st0 := [TL._stock(s, 0, S), TL._stock(s, 1, S)]
	a.ui.toggle_mailbox()
	a.tick()
	t.check(a.desk.is_open() and a.text("HeadName") == "Sam" and a.find("Empty") != null, "L: the desk, Sam, nothing yet")
	_press(t, a, "OfferDeal")
	t.check(a.find("Form").is_visible_in_tree() and not a.desk.thread_part.visible, "the form takes the thread's place")
	t.check(a.find("SendOffer").disabled and a.text("FormWhy") == "The deal is empty: pick goods or a map.", "empty: " + a.text("FormWhy"))
	_pick(t, a, "GivePick", "logs")
	_pick(t, a, "WantPick", "stone")
	_press(t, a, "WantLess1")
	_press(t, a, "WantLess1")
	_tick_box(a, "WantMap", true)
	a.tick()
	t.check(a.text("GiveN") == "10" and a.text("WantN") == "8", "10 for 8")
	t.check(a.text("Says") == "If Sam says yes, you give 10 logs and get 8 stone and a copy of their map.", a.text("Says"))
	t.check(a.text("Store") == "You have %d logs in your store. Nothing leaves it until Sam says yes. You can't see how much Sam has." % Letters.gift_free(s.players[0].colony, L), a.text("Store"))
	t.check(a.text("Trip").begins_with("The trip takes ") and a.text("Trip").ends_with(" on foot."), a.text("Trip"))
	_press(t, a, "SendOffer")
	t.check(s.deals != null and TD._st(s, 1) == "sent" and a.desk.thread_part.visible, "the offer set out, back to the thread")
	_same(t, s, a, 1, "sent")
	t.check(TL._stock(s, 0, L) == logs0[0], "nothing left the store")
	b.ui.open_deals(0)
	b.tick()
	t.check(b.card(1) == null and _waiting_badge(b, 0) == 0, "Sam can't see it yet")
	b.desk.close()
	_road(s)
	b.tick()
	t.check(b.ui.last_toast == "Owen offers you a deal (L to read)" and b.ui.toasts == 1 and b.ui.chimes == 1, "toast + chime: " + b.ui.last_toast)
	b.ui.toggle_mailbox()
	b.tick()
	_same(t, s, a, 1, "waiting")
	_same(t, s, b, 1, "waiting")
	t.check(_waiting_badge(b, 0) == 1 and _waiting_badge(a, 1) == 0, "one thing waits for Sam, none for Owen")
	t.check(b.text("AcceptNote", b.card(1)) == "If you accept, 8 stone leave your store right now (you have %d). Owen gets a copy of your map right now." % Letters.gift_free(s.players[1].colony, S), b.text("AcceptNote", b.card(1)))
	# Sam's counter: 8 stone for 12 logs, no map
	_press(t, b, "Counter", b.card(1))
	t.check(b.text("GiveN") == "8" and b.text("WantN") == "10" and b.find("GiveMap").button_pressed, "the form starts as Owen's offer, seen from Sam")
	_press(t, b, "WantMore1")
	_press(t, b, "WantMore1")
	_tick_box(b, "GiveMap", false)
	b.tick()
	_press(t, b, "SendOffer")
	t.check(TD._st(s, 1) == "countered" and TD._st(s, 2) == "sent", "countered")
	_same(t, s, a, 1, "countered")
	_same(t, s, b, 2, "counter sent")
	_road(s)
	_same(t, s, a, 2, "counter waiting")
	var give := a.find("Give", a.card(2))
	var gets := a.find("Get", a.card(2))
	t.check(a.text("Old", give) == "10" and a.text("Goods", give) == "12 logs" and a.find("Old", give).has_meta(&"struck"), "10 struck, 12 logs beside it")
	t.check(a.find("Old", gets) == null and a.text("OldMap", gets) == "a copy of their map", "the map struck, the stone as it was")
	t.check(a.card(2).get_parent().get_index() == a.card(1).get_index() + 1, "it stands right under the offer it answers")
	# Owen counters again: 11 logs for 9 stone
	_press(t, a, "Counter", a.card(2))
	_press(t, a, "GiveLess1")
	_press(t, a, "WantMore1")
	_press(t, a, "SendOffer")
	_road(s)
	_same(t, s, b, 3, "second counter")
	t.check(TD._st(s, 2) == "countered" and b.text("Old", b.find("Give", b.card(3))) == "8" and b.text("Old", b.find("Get", b.card(3))) == "12", "both amounts marked")
	_press(t, b, "Accept", b.card(3))
	t.check(TD._st(s, 3) == "agreed" and TL._stock(s, 0, L) == logs0[0] - 11 and TL._stock(s, 1, S) == st0[1] - 9, "agreed, both goods left")
	_same(t, s, a, 3, "agreed")
	_same(t, s, b, 3, "agreed")
	t.check(a.text("MyGoods", a.card(3)) == "Your 11 logs: on the road." and a.text("TheirGoods", a.card(3)) == "The 9 stone from Sam: on the road.", "where the goods are: " + a.text("MyGoods", a.card(3)))
	TD._walk_all(s)
	_same(t, s, a, 3, "done")
	_same(t, s, b, 3, "done")
	t.check(TD._st(s, 3) == "done" and TL._stock(s, 1, L) == logs0[1] + 11 and TL._stock(s, 0, S) == st0[0] + 9, "the goods landed on both sides")
	t.check(a.text("TheirGoods", a.card(3)) == "The 9 stone from Sam: arrived.", a.text("TheirGoods", a.card(3)))
	t.check(a.desk.is_open() and a.ui.last_toast == "The goods from Sam arrived", "desk open: no 'L to read': " + a.ui.last_toast)
	_end(r)

func scene_test_decline_withdraw_lapse(t) -> void:
	var r := _setup(t, 752)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	var b: Client = r[2]
	a.ui.open_deals(1)
	b.ui.open_deals(0)
	for i in 3:
		_press(t, a, "OfferDeal")
		_pick(t, a, "GivePick", "logs")
		a.tick()
		_press(t, a, "SendOffer")
		_road(s)
		_same(t, s, b, i + 1, "offer %d" % (i + 1))
	_press(t, b, "Decline", b.card(1))
	_same(t, s, a, 1, "declined")
	_same(t, s, b, 1, "declined")
	t.check(TD._st(s, 1) == "declined" and a.text("State", a.card(1)) == "Sam turned the offer down.", a.text("State", a.card(1)))
	_press(t, a, "TakeBack", a.card(2))
	_same(t, s, a, 2, "taken back")
	_same(t, s, b, 2, "taken back")
	t.check(TD._st(s, 2) == "withdrawn" and _waiting_badge(b, 0) == 1, "one is left for Sam")
	TD._adv(s, int(s.deals.deal(3).until) + 1)
	_same(t, s, a, 3, "lapsed")
	_same(t, s, b, 3, "lapsed")
	t.check(TD._st(s, 3) == "lapsed" and _waiting_badge(b, 0) == 0, "it ran out")
	_end(r)

## Sam leaves with a deal and a peace offer open: Owen's screen says both wait for him, not a time (v0.3.1).
func scene_test_offers_wait_for_who_is_offline(t) -> void:
	var r := _setup(t, 752)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	TL._war(s, Defs.Difficulty.HARD)
	TD._offer(s)
	_road(s)
	a.ui.open_deals(1)
	a.tick()
	_press(t, a, "Pact_offer_%d" % Rel.PACT_PEACE)
	t.check(a.text("Left", a.card(1)).begins_with("The offer ends in ") and not a.text("PactWhy").contains("waits"), a.text("Left", a.card(1)))
	TD._do(s, -1, Commands.player_offline(s.tick, 1))
	a.tick()
	t.check(a.text("Left", a.card(1)) == "The offer waits until Sam is back.", a.text("Left", a.card(1)))
	t.check(a.text("PactWhy").contains("Your offer waits until Sam is back."), "the pact offer: '%s'" % a.text("PactWhy"))
	t.check(not a.find("TakeBack", a.card(1)).disabled and not a.find("Pact_withdraw_%d" % Rel.PACT_PEACE).disabled, "both can be taken back")
	TD._do(s, -1, Commands.player_online(s.tick, 1))
	a.tick()
	t.check(a.text("Left", a.card(1)).begins_with("The offer ends in ") and not a.text("PactWhy").contains("waits"), "back: a time again")
	_end(r)

func scene_test_refusals_shown(t) -> void:
	var r := _setup(t, 753)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	var b: Client = r[2]
	for i in 3:                      # together: one after the other, the first would lapse
		TD._offer(s, 0, 1, "logs", 10, "stone", 10)
	_road(s)
	a.ui.open_deals(1)
	a.tick()
	t.check(a.find("OfferDeal").disabled and a.text("DeskWhy") == "You already have 3 offers open.", "a 4th: " + a.text("DeskWhy"))
	b.ui.open_deals(0)
	b.tick()
	t.check(not b.find("Accept", b.card(1)).disabled and not b.find("Why", b.card(1)).visible, "Sam could accept")
	var c1 = s.players[1].colony
	var res0: int = c1.stock_reserved[S]
	TD._free(s, 1, S, 6)
	b.tick()
	t.check(b.find("Accept", b.card(1)).disabled and b.text("Why", b.card(1)) == "You have 6 stone, the deal needs 10.", "too little in store: " + b.text("Why", b.card(1)))
	t.check(b.text("AcceptNote", b.card(1)).contains("(you have 6)") and not b.find("Decline", b.card(1)).disabled, "Decline still goes")
	c1.stock_reserved[S] = res0
	b.tick()
	t.check(not b.find("Accept", b.card(1)).disabled, "enough again: Accept is back")
	# a counter costs one of Sam's own three
	for i in 3:
		TD._offer(s, 1, 0, "stone", 1, "", 0)
	TD._walk_all(s)
	t.check(TD._st(s, 1) == "waiting" and s.deals.open_count(1) == 3, "Owen's first offer still waits, Sam has three open")
	b.tick()
	t.check(b.find("Counter", b.card(1)).disabled and b.text("Why", b.card(1)).ends_with("You already have 3 offers open."), "no counter: " + b.text("Why", b.card(1)))
	# banned: nothing can be agreed, the words say so, Decline still works
	a.session.list[1].banned = true
	b.session.list[0].banned = true
	a.tick()
	b.tick()
	t.check(Desk.T_BANNED == String(load("res://net/session.gd").T_DEAL_BANNED), "the banned words are the session's own")
	t.check(a.text("DeskWhy") == Desk.T_BANNED and a.text("Line", a.desk.rows[1]) == "Banned", a.text("DeskWhy"))
	t.check(b.find("Accept", b.card(1)).disabled and b.text("Why", b.card(1)) == Desk.T_BANNED, b.text("Why", b.card(1)))
	_press(t, b, "Decline", b.card(1))
	t.check(TD._st(s, 1) == "declined", "Decline still works")
	_end(r)

func scene_test_map_share(t) -> void:
	var r := _setup(t, 754)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	var b: Client = r[2]
	s.step()
	var h: Vector2i = s.players[0].colony.home
	var far := Vector2i(posmod(h.x + 700, Defs.WORLD_W), clampi(h.y, 60, Defs.WORLD_H - 60))
	s.players[0].explore.reveal_disc(s.world, far.x, far.y, 20)
	a.ui.open_deals(1)
	a.tick()
	_press(t, a, "OfferDeal")
	_tick_box(a, "GiveMap", true)
	a.tick()
	t.check(a.text("Says") == "If Sam says yes, you give a copy of your map and get nothing.", a.text("Says"))
	_press(t, a, "SendOffer")
	_road(s)
	b.ui.toggle_mailbox()
	_same(t, s, b, 1, "a map offer")
	t.check(b.text("AcceptNote", b.card(1)) == "If you accept, nothing leaves your store." and b.find("SendBy", b.card(1)) == null, "Sam sends nobody")
	t.check(not s.players[1].explore.is_explored(far.x, far.y), "not on Sam's map yet")
	_press(t, b, "Accept", b.card(1))
	t.check(TD._st(s, 1) == "done" and s.players[1].explore.is_explored(far.x, far.y), "accepted: it is on Sam's map")
	_same(t, s, a, 1, "map done")
	_end(r)

## first-hour job 7: "All 3 of your couriers are already on the road." stands over Write / Offer, never over the peace
## and alliance buttons, which still work. Red without diplo_screen.gd `_head` writing `why` and `pact_why` apart.
func scene_test_couriers_line_only_by_its_buttons(t) -> void:
	var r := _setup(t, 755)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	TL._war(s, Defs.Difficulty.HARD)      # attacks are on: only then are there peace and alliance buttons
	for i in Letters.MAX_OUT:
		TL._send(s, 0, 1, "note %d" % i)
	a.ui.open_deals(1)
	a.tick()
	t.check(a.find("OfferDeal").disabled and a.text("DeskWhy") == Letters.couriers_text(), "no deal now: " + a.text("DeskWhy"))
	t.check(a.find("DeskWhy").get_parent() == a.find("OfferDeal").get_parent().get_parent(), "the line is in the half of Offer a deal")
	t.check(not a.find("DeskWhy").get_parent().is_ancestor_of(a.desk.pact_box), "and not in the half of the alliance buttons")
	t.check(not a.find("PactWhy").visible, "nothing stops an alliance: '%s'" % a.text("PactWhy"))
	_press(t, a, "Pact_offer_%d" % Rel.PACT_ALLY)
	t.check(s.relations.offer_of(0, 1) == Rel.PACT_ALLY, "the alliance offer goes out with every courier away")
	_end(r)

func scene_test_peace_from_the_desk(t) -> void:
	var r := _setup(t, 755)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	var b: Client = r[2]
	TL._war(s, Defs.Difficulty.HARD)
	a.ui.open_deals(1)
	b.ui.open_deals(0)
	a.tick()
	b.tick()
	t.check(a.text("HeadState") == "At war" and a.text("Line", a.desk.rows[1]) == "At war", "war on both: " + a.text("HeadState"))
	_press(t, a, "Pact_offer_%d" % Rel.PACT_PEACE)
	t.check(s.relations.offer_of(0, 1) == Rel.PACT_PEACE and a.text("HeadState") == String(PlayersPanel.pact_view(s, 0, 1).text), a.text("HeadState"))
	b.tick()
	t.check(_waiting_badge(b, 0) == 1 and b.text("HeadState") == "At war, offers peace", "it waits for Sam: " + b.text("HeadState"))
	t.check(b.text("Pact_accept_%d" % Rel.PACT_PEACE) == "Accept peace", b.text("Pact_accept_%d" % Rel.PACT_PEACE))
	_press(t, b, "Pact_accept_%d" % Rel.PACT_PEACE)
	TD._adv(s, s.tick + PactLog.EVERY)
	a.tick()
	b.tick()
	t.check(s.relations.pact_of(0, 1) == Rel.PACT_PEACE, "peace in the sim")
	t.check(a.text("HeadState") == "Peace" and b.text("HeadState") == "Peace" and a.text("Line", a.desk.rows[1]) == "Peace", "and on both screens")
	t.check(a.find("Pact", a.desk.view.list) != null and b.find("Pact", b.desk.view.list) != null, "the thread tells it")
	_press(t, a, "Pact_break_%d" % Rel.PACT_PEACE)
	t.check(s.relations.pact_left(0, 1, s.tick) == 0, "Break asks once more")
	a.desk._head()       # the button's words follow the frame after the press
	t.check(a.text("Pact_break_%d" % Rel.PACT_PEACE) == "Break it?", a.text("Pact_break_%d" % Rel.PACT_PEACE))
	t.check(a.text("PactWhy") == "In 1 day you can fight again. Everyone hears it.", "and says what it does: '%s'" % a.text("PactWhy"))
	_press(t, a, "Pact_break_%d" % Rel.PACT_PEACE)
	t.check(s.relations.pact_left(0, 1, s.tick) > 0 and a.text("HeadState").begins_with("Peace ends in "), a.text("HeadState"))
	_end(r)

## The same desk when Sam has only soldiers from orbit here and no town: his row tells the truth, and both sides can press.
func scene_test_peace_without_a_town(t) -> void:
	Contract.unbind_net()
	Contract.me_override = -1
	PlayersPanel.removed_pids.clear()
	LettersView.stand_in = null
	var w: Array = OD._guest()
	var s = w[0]
	OD._open(s, [0])
	var a := _client(t, s, 0)
	var b := _client(t, s, 1)
	a.ui.open_deals(1)
	b.ui.open_deals(0)
	a.tick()
	b.tick()
	t.check(a.text("Line", a.desk.rows[1]) == "No colony here yet" and a.desk.pact_box.get_child_count() == 0, "nobody is down: " + a.text("Line", a.desk.rows[1]))
	t.check(OD.Drops.land(s, 1, 0, [OD._made(4)], OD.NC._land(s, w[1], 60)) == "", "they land")
	a.tick()
	b.tick()
	t.check(a.text("Line", a.desk.rows[1]) == "At war" and a.text("HeadState") == "At war", "%s / %s" % [a.text("Line", a.desk.rows[1]), a.text("HeadState")])
	t.check(not a.find("WriteLetter").is_visible_in_tree() and not a.find("OfferDeal").is_visible_in_tree(), "no courier finds a town of his")
	_press(t, a, "Pact_offer_%d" % Rel.PACT_PEACE)
	b.tick()
	t.check(b.text("HeadState") == "At war, offers peace", b.text("HeadState"))
	_press(t, b, "Pact_accept_%d" % Rel.PACT_PEACE)
	a.tick()
	t.check(s.relations.pact_of(0, 1) == Rel.PACT_PEACE and a.text("HeadState") == "Peace" and b.text("HeadState") == "Peace", "peace: %s / %s" % [a.text("HeadState"), b.text("HeadState")])
	_end([s, a, b])

func scene_test_they_leave_mid_thread(t) -> void:
	var r := _setup(t, 756)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	TL._war(s, Defs.Difficulty.HARD)
	TD._offer(s, 1, 0, "stone", 5, "logs", 5)
	_road(s)
	a.ui.open_deals(1)
	a.tick()
	_same(t, s, a, 1, "Sam's offer")
	a.session.list[1].online = false
	a.tick()
	t.check(a.text("On", a.desk.rows[1]) == "Offline" and not a.find("Accept", a.card(1)).disabled, "Sam left: Offline, his offer still stands")
	# away-fix 7: the sim keeps an offer to who is away until he is back, so the button is on and says that (it was grey)
	t.check(not a.find("Pact_offer_%d" % Rel.PACT_PEACE).disabled and a.text("PactWhy") == "They are away. Your offer waits until they are back.", a.text("PactWhy"))
	s.deals.on_restart(s, 1)
	_same(t, s, a, 1, "Sam started over")
	t.check(a.text("State", a.card(1)) == "The offer ended when a colony started over.", a.text("State", a.card(1)))
	s.players[1].defeated = true
	a.tick()
	t.check(a.text("Line", a.desk.rows[1]) == "Their colony has fallen" and a.find("OfferDeal").disabled and a.find("WriteLetter").disabled
		and a.text("DeskWhy") == "Sam's colony has fallen.", "fallen: %s / %s" % [a.text("Line", a.desk.rows[1]), a.text("DeskWhy")])
	t.check(a.desk.pact_box.get_children().all(func(x): return x.is_queued_for_deletion() or x.disabled), "no pact with a fallen colony")
	a.session.list.remove_at(1)
	a.tick()
	t.check(a.desk.is_open() and a.find("Nobody").visible and not a.desk.thread_part.visible, "gone from the list: nobody to deal with")
	_end(r)

func scene_test_ways_in_and_out(t) -> void:
	var r := _setup(t, 757)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	var b: Client = r[2]
	t.check(not a.desk.is_processing() and not a.desk.root.visible, "closed: no processing")
	# the Players panel's Deals button
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(a.session)
	t.check(p.buttons.has("deals_1") and not p.buttons.has("deals_0"), "Deals on Sam's row, not on mine")
	b.ui.detach()                    # one letters UI in a real game: only Owen's answers the call here
	p.buttons["deals_1"].pressed.emit()
	a.tick()
	t.check(a.desk.is_open() and a.desk.pid == 1, "it opens the desk at Sam")
	p.close()
	p.queue_free()
	# a click on the row that is already chosen keeps its mark (a real click switches a toggle first)
	a.desk.rows[1].set_pressed_no_signal(false)
	a.desk.rows[1].pressed.emit()
	t.check(a.desk.pid == 1 and a.desk.rows[1].button_pressed, "Sam's row stays marked when it is clicked again")
	# an empty mailbox fits in the desk
	for b2 in ["TabLetters", "Sent", "Inbox"]:
		_press(t, a, b2)
		var need: float = a.desk.panel.get_combined_minimum_size().y
		t.check(a.find("Empty").visible and need <= a.desk.PANEL_ART.y * GameTheme.ui_scale, "%s, no letters: the desk needs %s of %s" % [b2, need, a.desk.PANEL_ART.y * GameTheme.ui_scale])
	_press(t, a, "TabPlayers")
	# Esc: the form first, then the desk
	_press(t, a, "OfferDeal")
	t.check(a.ui.escape() and a.desk.is_open() and not a.desk.form.is_open(), "Esc: back to the thread")
	t.check(a.ui.escape() and not a.desk.is_open(), "Esc: closed")
	# the inbox card of an offer opens the thread
	TD._offer(s, 1, 0, "stone", 5, "", 0)
	_road(s)
	a.ui.toggle_mailbox()
	_press(t, a, "TabLetters")
	t.check(a.ui.mailbox.is_open() and a.find("LettersTab").is_visible_in_tree() and not a.desk.players_box.visible, "the Letters tab")
	_press(t, a, "SeeDeal")
	t.check(a.desk.tab == "players" and a.desk.pid == 1 and a.card(1) != null and not a.ui.mailbox.is_open(), "See the deal: the thread")
	# a letter shown in the thread is read, once
	TL._send(s, 1, 0, "Need stone?")
	_road(s)
	var n0: int = a.host.sent.size()
	a.tick()
	var reads: Array = a.host.sent.slice(n0).filter(func(c): return String(c.type) == "letter_read")
	t.check(reads.size() == 1 and s.letters.unread(0) == 0, "read once, by being shown: %s" % [reads])
	# nothing is rebuilt while nothing changes
	var v0 := [a.desk.view.builds, a.desk.row_builds]
	for i in 200:
		a.desk._process(0.016)
	t.check([a.desk.view.builds, a.desk.row_builds] == v0, "200 idle frames: no rebuild (%s, %s)" % [v0, [a.desk.view.builds, a.desk.row_builds]])
	# a click on the chosen row (it turns a toggle button off) leaves it lit
	for i in 2:
		_click_row(a, a.desk.rows[1])
		t.check(a.desk.rows[1].button_pressed and a.desk.pid == 1, "click %d on Sam's row: still lit" % (i + 1))
	# write over the desk
	_press(t, a, "WriteLetter")
	t.check(a.ui.write_dialog.is_open() and a.ui.write_dialog.to == 1, "Write a letter: the dialog, to Sam")
	a.ui.escape()
	t.check(a.ui.key(KEY_L) and not a.ui.is_open(), "L closes")
	_end(r)

# --- lane nits-2: the map changes while the desk is open ----------------------------------------------------------------

## Runs the search that is on to its end (the desk does it 2 ms a frame).
static func _find_way(c: Client) -> void:
	for i in 20000:
		if not c.desk.finder.busy():
			break
		c.desk.finder.step()
	c.tick()

## A wall on tile `k`, written the way the sim writes one.
static func _wall(s, k: int) -> void:
	var at := Defs.key_tile(k)
	s.world.blocked[k] = 999999
	s.players[0].colony._note_change({"x": at.x, "y": at.y, "w": 1, "h": 1}, true, true, s.players[0].colony.buildings[0])

## The REAL road search. A building on the road that was found: the desk looks again by itself, and Accept sends a road the
## host lets through. A building beside the road costs no search.
func scene_test_a_building_on_the_road_is_walked_round(t) -> void:
	const CR = preload("res://sim/courier_route.gd")
	for seed: int in [751, 752, 753, 754, 755, 756]:
		var r := _setup(t, seed)
		if r.is_empty():
			continue
		var s = r[0]
		var b: Client = r[2]
		TD._offer(s, 0, 1, "logs", 10, "stone", 10)
		_road(s)
		b.desk.finder.job_fn = Callable()
		b.ui.open_deals(0)
		b.tick()
		_find_way(b)
		var home: Vector2i = s.players[1].colony.home
		var way: Dictionary = b.desk.finder.ask(s, 1, 0, 0)
		if int(way.st) != 1:
			print("SAY nits2 seed %d: no road on foot, the next one" % seed)
			_end(r)
			continue
		t.check(CR.land_ok(s.world, home, way.route) == "", "the road found is one the host lets through")
		t.check(not b.find("Accept", b.card(1)).disabled, "Accept can be pressed: '%s'" % b.text("DeskWhy"))
		var n: int = b.desk.finder.searches
		b.tick()
		var keys: PackedInt32Array = CR.decode(home, way.route)
		var on := {}
		for k in keys:
			on[k] = true
		var mid := Defs.key_tile(keys[keys.size() / 2])
		for dx in range(1, 40):
			var k := Defs.tkey(mid.x + dx, mid.y)
			if not on.has(k) and not s.world.blocked.has(k):
				_wall(s, k)
				break
		b.tick()
		t.check(b.desk.finder.searches == n and not b.desk.finder.busy(), "a building beside the road: no new search")
		_wall(s, keys[keys.size() / 2])
		t.check(CR.land_ok(s.world, home, way.route) == "building", "a building stands on the road")
		b.tick(1)
		t.check(b.desk.finder.searches == n + 1, "the desk looks for a new road (%d searches, was %d)" % [b.desk.finder.searches, n])
		_find_way(b)
		b.tick()
		t.check(b.desk.finder.searches == n + 1, "once (%d)" % (b.desk.finder.searches - n))
		b.host.sent.clear()
		_press(t, b, "Accept", b.card(1))
		var sent: Array = b.host.sent.filter(func(x): return String(x.get("route", "")) != "")
		t.check(sent.size() == 1 and CR.land_ok(s.world, home, String(sent[0].route)) == "", "Accept sends a road the host lets through")
		t.check(TD._st(s, 1) == "agreed", "agreed: " + TD._st(s, 1))
		_end(r)
		return
	t.check(false, "no seed had a road on foot")

## Walls all round my home: no way on foot. A wall more somewhere costs no search; the walls gone, the desk looks again
## by itself (it kept saying there was no way).
func scene_test_a_way_opens_when_the_buildings_in_it_go(t) -> void:
	for seed: int in [751, 752, 753, 754, 755, 756]:
		var r := _setup(t, seed)
		if r.is_empty():
			continue
		var s = r[0]
		var b: Client = r[2]
		TD._offer(s, 0, 1, "logs", 10, "stone", 10)
		_road(s)
		b.desk.finder.job_fn = Callable()
		b.ui.open_deals(0)
		b.tick()
		_find_way(b)
		if int(b.desk.finder.ask(s, 1, 0, 0).st) != 1:
			print("SAY nits2 seed %d: no road on foot, the next one" % seed)
			_end(r)
			continue
		var home: Vector2i = s.players[1].colony.home
		var mine: Array = []
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var k := Defs.tkey(posmod(home.x + dx, Defs.WORLD_W), home.y + dy)
				if (dx != 0 or dy != 0) and not s.world.blocked.has(k):
					_wall(s, k)
					mine.append(k)
		b.tick()
		_find_way(b)
		t.check(not mine.is_empty() and int(b.desk.finder.ask(s, 1, 0, 0).st) == 2, "%d walls round my home: no way on foot" % mine.size())
		var n: int = b.desk.finder.searches
		for dx in range(5, 40):
			var k := Defs.tkey(posmod(home.x + dx, Defs.WORLD_W), home.y)
			if not s.world.blocked.has(k):
				_wall(s, k)
				break
		b.tick()
		b.desk.finder.ask(s, 1, 0, 0)
		t.check(b.desk.finder.searches == n and not b.desk.finder.busy(), "a wall more opens no way: no new search")
		var col = s.players[0].colony
		for k: int in mine:
			var at := Defs.key_tile(k)
			s.world.blocked.erase(k)
			col._note_change({"x": at.x, "y": at.y, "w": 1, "h": 1}, false, true, col.buildings[0])
		b.tick()
		b.desk.finder.ask(s, 1, 0, 0)
		t.check(b.desk.finder.searches == n + 1, "the walls went: the desk looks again (%d searches, was %d)" % [b.desk.finder.searches, n])
		_find_way(b)
		t.check(int(b.desk.finder.ask(s, 1, 0, 0).st) == 1, "and finds the way")
		_end(r)
		return
	t.check(false, "no seed had a road on foot")

## away-fix 7: peace offered to a friend who is away, by the real button: the sim keeps it, the desk says it waits, and it
## is there to accept when he is back.
func scene_test_offer_to_who_is_away(t) -> void:
	var r := _setup(t, 7341)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	TL._war(s, Defs.Difficulty.HARD)
	s.set_present(1, false)
	s.relations.set_presence(1, false, s.tick)
	a.session.list[1].online = false
	a.ui.open_deals(1)
	a.tick()
	t.check(a.text("PactWhy") == "They are away. Your offer waits until they are back.", a.text("PactWhy"))
	_press(t, a, "Pact_offer_%d" % Rel.PACT_PEACE)
	t.check(s.relations.offer_of(0, 1) == Rel.PACT_PEACE and s.relations.offer_rests(0, 1), "the sim keeps it until he is back")
	t.check(a.text("PactWhy") == "Your offer waits until Sam is back.", a.text("PactWhy"))
	s.set_present(1, true)
	s.relations.set_presence(1, true, s.tick)
	a.session.list[1].online = true
	t.check(s.relations.offer_left(0, 1, s.tick) == Rel.PACT_OFFER_TICKS, "he is back: %d ticks to answer" % s.relations.offer_left(0, 1, s.tick))
	_end(r)

## v032-join: the thread is made anew every game hour (its "just now" words move on). When that fell between pressing
## Accept and letting go, the button was gone and the click did nothing (the two-player test, 12:59 on the clock).
func scene_test_click_across_the_full_hour_counts(t) -> void:
	var r := _setup(t, 751)
	if r.is_empty():
		return
	var s = r[0]
	var a: Client = r[1]
	a.ui.open_deals(1)
	a.tick()
	_press(t, a, "OfferDeal")
	_pick(t, a, "GivePick", "logs")
	_tick_box(a, "WantMap", true)
	a.tick()
	_press(t, a, "SendOffer")
	_road(s)
	t.check(TD._st(s, 1) == "waiting", "Sam has the offer: " + TD._st(s, 1))
	# Sam's desk in a window of a real size, so that real mouse events find its buttons
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	var b := _client({"root": sv}, s, 1)
	r.append(b)
	b.ui.open_deals(0)
	for i in 4:
		b.tick(1)
		for sc in b.ui.find_children("ThemeScaler", "", true, false):
			sc._check()
		Rig._sort(b.ui)
	var acc: Button = b.find("Accept", b.card(1))
	var at := acc.get_global_rect().get_center()
	t.check(acc.is_visible_in_tree() and not acc.disabled and sv.get_visible_rect().encloses(acc.get_global_rect()), "Accept is on the screen: %s" % acc.get_global_rect())
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	sv.push_input(mv, true)
	_mouse(sv, at, true)
	t.check(acc.is_pressed(), "the mouse holds Accept down")
	var n: int = b.desk.view.builds
	TD._adv(s, (int(s.tick) / Desk.AGO_TICKS + 1) * Desk.AGO_TICKS)
	b.desk._process(0.6)
	b.desk._process(0.6)
	Rig._sort(b.ui)
	t.check(b.desk.view.builds == n, "no new cards while Accept is held down")
	_mouse(sv, at, false)
	t.check(TD._st(s, 1) == "agreed", "let go after the full hour: the deal is " + TD._st(s, 1))
	b.tick()
	t.check(b.desk.view.builds > n and b.text("State", b.card(1)) == Deals.state_text(s, s.deals.deal(1), 1), "then the thread moves on: " + b.text("State", b.card(1)))
	_end(r)
	sv.queue_free()

static func _mouse(vp: Viewport, at: Vector2, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.position = at
	e.global_position = at
	vp.push_input(e, true)
