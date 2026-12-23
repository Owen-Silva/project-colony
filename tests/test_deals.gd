extends RefCounted
## Lane civs-b1 (sim/deals.gd): trade deals between two players and one-time map sharing. The rules and the words of
## every refusal, save / load and a joiner at each stage, races in one tick, hostile commands, the host's gate, the
## map copy (what is copied, what is not, what it costs), and that a game without deals saves and hashes as before.
## Helpers and synthetic routes come from tests/test_letters.gd.

const TL = preload("res://tests/test_letters.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Letters = preload("res://sim/letters.gd")
const Deals = preload("res://sim/deals.gd")
const Explore = preload("res://sim/explore.gd")
const World = preload("res://sim/world.gd")
const Lockstep = preload("res://net/lockstep.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Rel = preload("res://sim/army/relations.gd")

const L := Defs.Res.LOGS
const S := Defs.Res.STONE

static func _do(s, by: int, c: Dictionary) -> void:
	c["by"] = by
	s.enqueue_net(c)
	s.apply_due()

## The letters and deals gates of Sim.step, in its order, without the rest of the sim.
static func _adv(s, until: int) -> void:
	while s.tick < until:
		if s.letters != null and s.tick >= s.letters.next_due:
			s.letters.step(s)
		if s.deals != null and s.tick >= s.deals.next_due:
			s.deals.step(s)
		s.tick += 1

## Until no courier is out on its first leg.
static func _walk_all(s) -> void:
	for i in 20:
		var end := -1
		for c in s.letters.couriers:
			if int(c.leg) == 0:
				end = maxi(end, int(s.letters.leg_end(c)))
		if end < 0:
			return
		_adv(s, maxi(end, s.tick) + 1)

static func _home_all(s) -> void:
	for i in 20:
		var end := -1
		for c in s.letters.couriers:
			end = maxi(end, int(s.letters.leg_end(c)))
		if end < 0:
			return
		_adv(s, maxi(end, s.tick) + 1)

static func _stocked(t, seed: int):
	var s = TL._duo(t, seed, false)
	if s != null:
		s.players[0].colony.deposit_goods(L, 40)
		s.players[1].colony.deposit_goods(S, 40)
	return s

static func _offer(s, by := 0, to := 1, give := "logs", gn := 10, want := "stone", wn := 10, gmap := 0, wmap := 0) -> int:
	var n0: int = s.deals.next_id if s.deals != null else 1
	_do(s, by, Commands.deal_offer(s.tick, to, give, gn, want, wn, gmap, wmap, TL._route_for(s, by, to)))
	return n0 if s.deals != null and s.deals.next_id > n0 else 0

static func _accept(s, by: int, id: int, to: int) -> void:
	_do(s, by, Commands.deal_accept(s.tick, id, TL._route_for(s, by, to)))

## c is refused with exactly these words, to the sender only, and nothing changes; the screen's check says the same.
static func _refused(t, s, by: int, c: Dictionary, words: String, what: String) -> void:
	TL._ev0(s)
	var h: int = s.state_hash()
	var said := ""
	if s.deals != null:
		said = s.deals.offer_refusal(s, by, c) if String(c.op) == "offer" else s.deals.answer_refusal(s, by, c)
	_do(s, by, c)
	t.check(s.events.size() == 1 and String(s.events[0]) == words and int(s.event_to[0]) == by,
		"%s: \"%s\" (got %s)" % [what, words, s.events])
	t.check(s.state_hash() == h, what + ": nothing changed")
	t.check(said == words or said == "", what + ": the screen's check agrees (%s)" % said)

static func _free(s, pid: int, r: int, n: int) -> void:
	var col = s.players[pid].colony
	col.stock_reserved[r] = int(col.stock[r]) - n

static func _st(s, id: int) -> String:
	return String(s.deals.deal(id).get("state", "gone"))

# --- the whole way through -----------------------------------------------------------------------------------------

func test_deals_offer_accept_done(t) -> void:
	var s = _stocked(t, 701)
	if s == null:
		return
	var l0 := TL._stock(s, 0, L)
	var s1 := TL._stock(s, 1, S)
	var id := _offer(s, 0, 1, "logs", 10, "stone", 8, 0, 1)
	t.check(id == 1 and _st(s, id) == "sent", "the offer set out")
	var d: Dictionary = s.deals.deal(id)
	t.check(s.letters.letters.size() == 1 and int(s.letters.letters[0].deal) == id
		and String(s.letters.letters[0].text) == "I give 10 logs. You give 8 stone and a copy of your map.",
		"it walks as a letter: %s" % [s.letters.letters[0].text])
	t.check(TL._stock(s, 0, L) == l0, "an offer takes no goods")
	t.check(s.deals.outgoing(0).size() == 1 and s.deals.incoming(1).is_empty() and s.deals.list_for(1).is_empty(),
		"Sam can't see it before it arrives")
	_refused(t, s, 1, Commands.deal_accept(s.tick, id, TL._route_for(s, 1, 0)), "There is no such offer.", "accept before it arrives")
	_walk_all(s)
	t.check(_st(s, id) == "waiting" and int(d.until) == int(d.at) + 3 * Defs.DAY_TICKS, "it waits 3 days after arriving")
	t.check(s.deals.incoming(1).size() == 1 and s.deals.left(d, s.tick) > 0, "Sam sees it")
	var arr := TL._news(s, "arrived")
	t.check(arr.size() == 1 and String(arr[0].get("line", "")) == "Owen sent you an offer", "Sam's news: %s" % [arr])
	t.check(Deals.terms_text(s, d, 1) == "You give 8 stone and a copy of your map. Owen gives 10 logs."
		and Deals.terms_text(s, d, 0) == "You give 10 logs. Sam gives 8 stone and a copy of their map.", "terms: " + Deals.terms_text(s, d, 1))
	t.check(TL._stock(s, 0, L) == l0 and TL._stock(s, 1, S) == s1, "still nothing taken")
	_home_all(s)
	TL._ev0(s)
	_accept(s, 1, id, 0)
	t.check(_st(s, id) == "agreed" and TL._stock(s, 0, L) == l0 - 10 and TL._stock(s, 1, S) == s1 - 8,
		"both goods left in the same tick (%s)" % [s.events])
	t.check(s.letters.couriers.size() == 2, "two couriers")
	t.check(TL._events_for(s, 0, 0).has("Sam shared a map with you."), "the map line: %s" % [TL._events_for(s, 0, 0)])
	t.check(String(d.route) == "" and d.pts.is_empty(), "the way is dropped")
	var got0 := TL._stock(s, 0, S)
	_walk_all(s)
	t.check(_st(s, id) == "done" and String(d.parties[0].goods) == "here" and String(d.parties[1].goods) == "here"
		and int(d.parties[1].got) == 8 and TL._stock(s, 0, S) == got0 + 8, "both arrived: done (%s)" % [d])
	t.check(Deals.state_text(s, d, 0) == "Done.", "state words")
	_home_all(s)
	t.check(TL._ledger(s, 0) == "" and TL._ledger(s, 1) == "", "ledgers hold")

func test_deals_one_sided_and_map_only(t) -> void:
	var s = _stocked(t, 702)
	if s == null:
		return
	var id := _offer(s, 0, 1, "", 0, "", 0, 1, 1)
	_walk_all(s)
	_do(s, 1, Commands.deal_accept(s.tick, id))
	t.check(_st(s, id) == "done", "two maps, no goods: done at once, no way needed")
	_home_all(s)
	var i2 := _offer(s, 0, 1, "logs", 5, "", 0)
	_walk_all(s)
	_do(s, 1, Commands.deal_accept(s.tick, i2))
	t.check(i2 > 0 and _st(s, i2) == "agreed" and s.letters.couriers.filter(func(c): return int(c.pid) == 1).is_empty(), "Sam gives nothing: sends nobody")
	_walk_all(s)
	t.check(_st(s, i2) == "done", "one side's goods here: done")

# --- refusals ------------------------------------------------------------------------------------------------------

func test_deals_offer_refusals(t) -> void:
	var s = _stocked(t, 703)
	if s == null:
		return
	s.deals = Deals.new()
	var rt := TL._route_for(s, 0, 1)
	var tk: int = s.tick
	_refused(t, s, 0, Commands.deal_offer(tk, 0, "logs", 1, "", 0, 0, 0, rt), "You can't make a deal with yourself.", "yourself")
	_refused(t, s, 0, Commands.deal_offer(tk, 7, "logs", 1, "", 0, 0, 0, rt), "There is no such player to deal with.", "nobody")
	_refused(t, s, 0, Commands.deal_offer(tk, 1, "", 0, "", 0, 0, 0, rt), "The deal is empty: pick goods or a map.", "empty")
	_refused(t, s, 0, Commands.deal_offer(tk, 1, "logs", 0, "stone", 0, 0, 0, rt), "The deal is empty: pick goods or a map.", "zero of both")
	_refused(t, s, 0, Commands.deal_offer(tk, 1, "planks", 5, "", 0, 0, 0, rt), Letters.not_gift_text(), "not giftable")
	_refused(t, s, 0, Commands.deal_offer(tk, 1, "", 0, "gold", 5, 0, 0, rt), Letters.not_gift_text(), "asks for what can't be sent")
	_refused(t, s, 0, Commands.deal_offer(tk, 1, "logs", -5, "", 0, 0, 0, rt), Letters.cap_text(Letters.DT.M_SHIP), "negative")
	_refused(t, s, 0, Commands.deal_offer(tk, 1, "logs", Letters.gift_cap(0) + 1, "", 0, 0, 0, rt), Letters.cap_text(0), "over the foot cap")
	_refused(t, s, 0, Commands.deal_offer(tk, 1, "logs", 5, "", 0, 0, 0, ""), Letters.no_land_text("Sam"), "no route")
	_refused(t, s, 0, Commands.deal_offer(tk, 1, "logs", 5, "", 0, 0, 0, "", 2, []), Letters.no_port_text(2), "a ship without a harbour")
	s.players[1].defeated = true
	_refused(t, s, 0, Commands.deal_offer(tk, 1, "logs", 5, "", 0, 0, 0, rt), "Sam's colony has fallen.", "fallen")
	s.players[1].defeated = false
	t.check(not s.deals.has_state(), "no deal came of any of them")

## Lane ui-left: a player without a name is "Another player" at the start of a sentence, "another player" inside one,
## and a name that starts small stays as it was typed.
func test_deals_blank_name_starts_with_a_capital(t) -> void:
	var s = _stocked(t, 731)
	if s == null:
		return
	s.players[1].name = ""
	var rt: String = TL._route_for(s, 0, 1)
	s.players[1].defeated = true
	_refused(t, s, 0, Commands.deal_offer(s.tick, 1, "logs", 5, "", 0, 0, 0, rt), "Another player's colony has fallen.", "fallen")
	s.players[1].defeated = false
	var id := _offer(s, 1, 0, "stone", 5, "logs", 5)
	t.check(id > 0, "the player without a name sends an offer")
	_walk_all(s)
	var d: Dictionary = s.deals.deal(id)
	t.check(s.deals.state_text(s, d, 0) == "Another player is waiting for your answer.", s.deals.state_text(s, d, 0))
	t.check(s.deals.state_text(s, d, 1) == "Waiting for Owen to answer.", s.deals.state_text(s, d, 1))
	t.check(s.deals.terms_text(s, d, 0).contains(". Another player gives "), s.deals.terms_text(s, d, 0))
	_free(s, 1, S, 2)
	_refused(t, s, 0, Commands.deal_accept(s.tick, id, TL._route_for(s, 0, 1)), "Another player has 2 stone, the deal needs 5.", "too little stone")
	TL._ev0(s)
	_do(s, 0, Commands.deal_decline(s.tick, id))
	t.check(s.deals.state_text(s, d, 0) == "You turned the offer down.", s.deals.state_text(s, d, 0))
	id = _offer(s, 0, 1, "logs", 1, "", 0)
	_walk_all(s)
	TL._ev0(s)
	_do(s, 1, Commands.deal_decline(s.tick, id))
	t.check(s.events.has("Another player turned down your offer."), "the message to me: %s" % [s.events])
	s.players[1].name = "sam"
	t.check(s.deals.state_text(s, s.deals.deal(id), 0) == "sam turned the offer down.", s.deals.state_text(s, s.deals.deal(id), 0))

func test_deals_three_open_at_most(t) -> void:
	var s = _stocked(t, 704)
	if s == null:
		return
	for i in 3:                               # together: one after the other, the first lapses before the last arrives
		t.check(_offer(s, 0, 1, "logs", 1 + i, "", 0) == i + 1, "offer %d goes" % (i + 1))
	_walk_all(s)
	_home_all(s)
	t.check(s.deals.open_count(0) == 3, "3 open")
	_refused(t, s, 0, Commands.deal_offer(s.tick, 1, "logs", 1, "", 0, 0, 0, TL._route_for(s, 0, 1)),
		"You already have 3 offers open.", "a 4th")
	t.check(_offer(s, 1, 0, "stone", 1, "", 0) == 4, "Sam has his own three")
	_walk_all(s)
	t.check(s.deals.open_count(0) == 3 and _st(s, 4) == "waiting", "Owen's three still wait when Sam's offer arrives")
	_refused(t, s, 0, Commands.deal_counter(s.tick, 4, "logs", 1, "", 0, 0, 0, TL._route_for(s, 0, 1)),
		"You already have 3 offers open.", "a counter is an offer too")
	t.check(_st(s, 4) == "waiting", "and the refused counter leaves Sam's offer waiting")
	_do(s, 0, Commands.deal_withdraw(s.tick, 2))
	t.check(_st(s, 2) == "withdrawn" and _offer(s, 0, 1, "logs", 1, "", 0) == 5, "one taken back makes room")

func test_deals_accept_refusals(t) -> void:
	var s = _stocked(t, 705)
	if s == null:
		return
	var id := _offer(s)
	_walk_all(s)
	_home_all(s)
	var rt := TL._route_for(s, 1, 0)
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	var r0: int = c0.stock_reserved[L]
	var r1: int = c1.stock_reserved[S]
	_free(s, 0, L, 6)
	_refused(t, s, 1, Commands.deal_accept(s.tick, id, rt), "Owen has 6 logs, the deal needs 10.", "the offerer is short")
	c0.stock_reserved[L] = r0
	_free(s, 1, S, 6)
	_refused(t, s, 1, Commands.deal_accept(s.tick, id, rt), "You have 6 stone, the deal needs 10.", "the accepter is short")
	c1.stock_reserved[S] = r1
	_refused(t, s, 1, Commands.deal_accept(s.tick, id), Letters.no_land_text("Owen"), "goods to send but no route")
	for i in Letters.MAX_OUT:
		TL._send(s, 0, 1, "note %d" % i)
	_refused(t, s, 1, Commands.deal_accept(s.tick, id, rt), "All 3 of Owen's couriers are already on the road.", "the offerer's couriers are out")
	_home_all(s)
	for a in c0.agents:
		a.carry = L
	_refused(t, s, 1, Commands.deal_accept(s.tick, id, rt), "Owen has no colonist free to be a courier.", "nobody free")
	for a in c0.agents:
		a.carry = -1
	var stash: Array = c0.agents.slice(1)
	c0.agents.resize(1)
	_refused(t, s, 1, Commands.deal_accept(s.tick, id, rt), "Owen's colony needs more than one colonist to spare a courier.", "one colonist")
	c0.agents.append_array(stash)
	_refused(t, s, 0, Commands.deal_accept(s.tick, id, TL._route_for(s, 0, 1)), "You can't answer your own offer.", "accept my own")
	_refused(t, s, 0, Commands.deal_decline(s.tick, id), "You can't answer your own offer.", "decline my own")
	_refused(t, s, 1, Commands.deal_withdraw(s.tick, id), "Only the player who made an offer can take it back.", "take back his")
	_refused(t, s, 1, Commands.deal_accept(s.tick, 99, rt), "There is no such offer.", "an unknown id")
	s.game_over = true                        # player 0 acts between steps: his defeat is set here, as the sim sets it
	t.check(s.players[0].defeated, "Owen has fallen")
	_refused(t, s, 1, Commands.deal_accept(s.tick, id, rt), "Owen's colony has fallen.", "the offerer has fallen")
	s.game_over = false
	t.check(_st(s, id) == "waiting", "still waiting after all of it")
	_accept(s, 1, id, 0)
	t.check(_st(s, id) == "agreed", "and it still goes through")

# --- answers, time, losses -----------------------------------------------------------------------------------------

func test_deals_decline_withdraw_counter(t) -> void:
	var s = _stocked(t, 706)
	if s == null:
		return
	var a := _offer(s)
	_walk_all(s)
	TL._ev0(s)
	_do(s, 1, Commands.deal_decline(s.tick, a))
	t.check(_st(s, a) == "declined" and TL._events_for(s, 0, 0) == ["Sam turned down your offer."], "declined: %s" % [s.events])
	_refused(t, s, 1, Commands.deal_accept(s.tick, a, TL._route_for(s, 1, 0)), "That offer was already turned down.", "accept after it")
	_home_all(s)
	var b := _offer(s)
	_do(s, 0, Commands.deal_withdraw(s.tick, b))
	t.check(_st(s, b) == "withdrawn" and s.letters.couriers.size() == 1, "taken back on the road: its courier walks on")
	_walk_all(s)
	var last: Dictionary = TL._news(s, "arrived")[-1]
	t.check(String(last.get("line", "")) == "Owen sent you an offer, then took it back" and _st(s, b) == "withdrawn",
		"Sam's news says so: %s" % [last])
	_refused(t, s, 1, Commands.deal_accept(s.tick, b, TL._route_for(s, 1, 0)), "Owen took that offer back.", "accept it anyway")
	_home_all(s)
	var c := _offer(s)
	_walk_all(s)
	_refused(t, s, 1, Commands.deal_counter(s.tick, c, "", 0, "", 0, 0, 0, TL._route_for(s, 1, 0)),
		"The deal is empty: pick goods or a map.", "an empty counter declines nothing")
	TL._ev0(s)
	_do(s, 1, Commands.deal_counter(s.tick, c, "stone", 5, "logs", 12, 0, 0, TL._route_for(s, 1, 0)))
	var n: Dictionary = s.deals.deal(c + 1)
	t.check(_st(s, c) == "countered" and int(s.deals.deal(c).next) == c + 1 and int(n.prev) == c and String(n.state) == "sent"
		and int(n.parties[0].pid) == 1 and int(n.parties[1].pid) == 0, "one command: closed, and a linked offer the other way")
	t.check(TL._events_for(s, 0, 0) == ["Sam answered your offer with another one. It is on its way."], "words: %s" % [s.events])
	_walk_all(s)
	_accept(s, 0, c + 1, 1)
	t.check(_st(s, c + 1) == "agreed" and int(n.parties[0].res) == S and int(n.parties[1].n) == 12, "Owen accepts the counter")

func test_deals_lapse(t) -> void:
	var s = _stocked(t, 707)
	if s == null:
		return
	var id := _offer(s)
	_walk_all(s)
	_home_all(s)
	var d: Dictionary = s.deals.deal(id)
	_adv(s, int(d.until))
	t.check(_st(s, id) == "waiting" and s.deals.left(d, s.tick) == 0, "still there at the last tick")
	TL._ev0(s)
	_adv(s, int(d.until) + 1)
	t.check(_st(s, id) == "lapsed" and s.events == ["Your offer to Sam ran out.", "The offer from Owen ran out."]
		and s.event_to == [0, 1], "3 days: it ran out, both told (%s)" % [s.events])
	t.check(s.deals.next_due == Deals.FAR, "nothing left to wake for")
	_refused(t, s, 1, Commands.deal_accept(s.tick, id, TL._route_for(s, 1, 0)), "That offer has run out.", "too late")

func test_deals_goods_lost_on_the_road(t) -> void:
	var s = _stocked(t, 708)
	if s == null:
		return
	TL._war(s, Defs.Difficulty.HARD)
	var id := _offer(s)
	_walk_all(s)
	_home_all(s)
	_accept(s, 1, id, 0)
	t.check(_st(s, id) == "agreed", "a deal in the middle of a war (%s)" % [s.events])
	var l0 := TL._stock(s, 0, L)
	var h: Vector2i = s.players[0].colony.home
	s.army.spawn("militia", AD.player_faction(1), posmod(h.x + 40, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2, h.y * Defs.SUB + Defs.SUB / 2)
	TL._ev0(s)
	_walk_all(s)
	var d: Dictionary = s.deals.deal(id)
	t.check(_st(s, id) == "done" and String(d.parties[0].goods) == "lost" and String(d.parties[1].goods) == "here",
		"Owen's logs were robbed, Sam's stone came through: %s" % [d.parties])
	t.check(TL._stock(s, 0, L) == l0, "no refund")
	t.check(TL._events_for(s, 0, 0).has("The 10 logs you sent Sam for your deal were lost on the road.")
		and TL._events_for(s, 1, 0).has("The 10 logs from Owen for your deal were lost on the road."), "both told: %s" % [s.events])
	t.check(Deals.state_text(s, d, 0) == "Agreed, but your goods were lost on the road."
		and Deals.state_text(s, d, 1) == "Agreed, but the goods from Owen were lost on the road.", "both sides can read it")

func test_deals_offer_lost_on_the_road(t) -> void:
	var s = _stocked(t, 709)
	if s == null:
		return
	TL._war(s, Defs.Difficulty.HARD)
	var h: Vector2i = s.players[0].colony.home
	s.army.spawn("militia", AD.player_faction(1), posmod(h.x + 40, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2, h.y * Defs.SUB + Defs.SUB / 2)
	var id := _offer(s)
	TL._ev0(s)
	_walk_all(s)
	t.check(_st(s, id) == "lost" and TL._events_for(s, 0, 0).has("Your offer to Sam was lost on the road.")
		and s.deals.list_for(1).is_empty() and s.deals.open_count(0) == 0, "the offer never came: %s" % [s.events])

func test_deals_war_and_pacts_leave_them_alone(t) -> void:
	var s = _stocked(t, 710)
	if s == null:
		return
	_do(s, 0, Commands.pact(s.tick, 1, "offer", "peace"))
	_do(s, 1, Commands.pact(s.tick, 0, "accept", "peace"))
	var id := _offer(s)
	_walk_all(s)
	_home_all(s)
	_accept(s, 1, id, 0)
	t.check(s.relations.pact_of(0, 1) == Rel.PACT_PEACE and _st(s, id) == "agreed", "a deal in peace")
	_do(s, 0, Commands.pact(s.tick, 1, "break", "peace"))
	TL._war(s, Defs.Difficulty.HARD)
	_walk_all(s)
	t.check(_st(s, id) == "done" and int(s.deals.deal(id).parties[0].got) == 10, "the pact breaks, the goods still arrive")

func test_deals_restart(t) -> void:
	var s = _stocked(t, 711)
	if s == null:
		return
	var a := _offer(s)
	_walk_all(s)
	var b := _offer(s, 1, 0, "stone", 3, "", 0)
	TL._ev0(s)
	s.deals.on_restart(s, 0)
	t.check(_st(s, a) == "void" and _st(s, b) == "void" and s.deals.open_count(0) == 0 and s.deals.open_count(1) == 0,
		"Owen starts over: his offer and the one to him end")
	t.check(TL._events_for(s, 1, 0).has("The offer between you and Owen ended: their colony started over."), "Sam is told: %s" % [s.events])
	t.check(_offer(s, 1, 0, "stone", 3, "", 0) > 0, "and can offer again")

func test_deals_kept_twenty(t) -> void:
	var s = _stocked(t, 712)
	if s == null:
		return
	for i in Deals.KEEP + 4:
		_do(s, 1, Commands.deal_withdraw(s.tick, _offer(s, 1, 0, "stone", 1, "", 0)))
		_walk_all(s)
		_home_all(s)
	t.check(s.deals.deals.size() == Deals.KEEP and int(s.deals.deals[0].id) == 5, "only the newest %d answered ones stay (%d)"
		% [Deals.KEEP, s.deals.deals.size()])
	var open := _offer(s)
	t.check(s.deals.deals.size() == Deals.KEEP + 1 and _st(s, open) == "sent", "an open one is on top of them")

# --- races in one tick ---------------------------------------------------------------------------------------------

func test_deals_same_tick_races(t) -> void:
	for order in 2:
		var s = _stocked(t, 713 + order)
		if s == null:
			return
		var id := _offer(s)
		_walk_all(s)
		_home_all(s)
		TL._ev0(s)
		var acc := Commands.deal_accept(s.tick, id, TL._route_for(s, 1, 0))
		acc["by"] = 1
		var wd := Commands.deal_withdraw(s.tick, id)
		wd["by"] = 0
		for c in ([acc, wd] if order == 0 else [wd, acc]):
			s.enqueue_net(c)
		s.apply_due()
		if order == 0:
			t.check(_st(s, id) == "agreed" and TL._events_for(s, 0, 0).has("That deal is already agreed."), "accept first wins: %s" % [s.events])
		else:
			t.check(_st(s, id) == "withdrawn" and TL._events_for(s, 1, 0).has("Owen took that offer back.")
				and s.letters.couriers.is_empty(), "take back first wins: %s" % [s.events])
	var q = _stocked(t, 715)
	if q == null:
		return
	var i2 := _offer(q)
	_walk_all(q)
	_home_all(q)
	var l0 := TL._stock(q, 0, L)
	for i in 2:
		_accept(q, 1, i2, 0)
	t.check(TL._stock(q, 0, L) == l0 - 10 and q.letters.couriers.size() == 2 and String(q.events[-1]) == "That deal is already agreed.",
		"accepted twice: goods leave once")

# --- save, load, joiners -------------------------------------------------------------------------------------------

func test_deals_save_load_and_join(t) -> void:
	var s = _stocked(t, 716)
	if s == null:
		return
	var id := _offer(s, 0, 1, "logs", 10, "stone", 10, 1, 0)
	var copies: Array = []
	for stage in ["sent", "waiting", "agreed"]:
		if stage == "waiting":
			_walk_all(s)
			_home_all(s)
		elif stage == "agreed":
			_accept(s, 1, id, 0)
		for q in copies:                      # the copies made earlier get the same command at the same tick
			_adv(q, s.tick)
			if stage == "agreed":
				_accept(q, 1, id, 0)
		t.check(_st(s, id) == stage, "stage " + stage)
		var c = TL._copy(s)
		t.check(c != null and c.deals != null and c.state_hash() == s.state_hash() and c.deals.next_due == s.deals.next_due,
			stage + ": a loaded copy hashes the same")
		if c == null:
			return
		t.check(JSON.stringify(c.deals.to_dict()) == JSON.stringify(s.deals.to_dict()), stage + ": and saves the same")
		copies.append(c)
	_walk_all(s)
	_home_all(s)
	for i in copies.size():
		_adv(copies[i], s.tick)
		t.check(_st(copies[i], id) == "done" and copies[i].state_hash() == s.state_hash(), "copy %d ends the same" % i)
	for i in 40:                              # and with the whole sim running
		s.step()
		copies[2].step()
	t.check(copies[2].state_hash() == s.state_hash(), "40 full steps later too")

## A third player joins at each stage of a deal: the host applies player_join, the joiner loads the snapshot taken right
## after it, and both run the whole sim on with the same orders through the answer, the map copy and the arrival.
## Nothing is held twice on the way: what left the stores is on the couriers or arrived.
func test_deals_third_player_joins(t) -> void:
	for stage in ["sent", "waiting", "agreed"]:
		var s = _stocked(t, 730)
		if s == null:
			return
		var id := _offer(s, 0, 1, "logs", 10, "stone", 10, 1, 1)
		if stage != "sent":
			_walk_all(s)
		if stage == "agreed":
			_accept(s, 1, id, 0)
		t.check(_st(s, id) == stage, "%s: before the join" % stage)
		_do(s, -1, Commands.player_join(s.tick, s.next_pid(), "Late", "Late Folk", 2))   # -1: the host's own list
		t.check(s.players.size() == 3, stage + ": the third player is in")
		var c = TL._copy(s)
		t.check(c != null and c.state_hash() == s.state_hash(), stage + ": the joiner loads the same state")
		if c == null or s.players.size() != 3:
			return
		t.check(s.deals.list_for(2).is_empty() and c.deals.list_for(2).is_empty(), stage + ": the deal is not the third player's to see")
		_refused(t, s, 2, Commands.deal_accept(s.tick, id, TL._route_for(s, 2, 0)), "There is no such offer.", stage + ": nor to accept")
		_do(c, 2, Commands.deal_accept(c.tick, id, TL._route_for(c, 2, 0)))
		if stage == "waiting":                # answered at once: no step in between that could hide a difference
			for q in [s, c]:
				_accept(q, 1, id, 0)
				t.check(_st(q, id) == "agreed", "agreed on both")
		var bad := -1
		for i in 600:
			s.step()
			c.step()
			if i % 50 == 0 and bad < 0 and c.state_hash() != s.state_hash():
				bad = i
		t.check(bad < 0 and c.state_hash() == s.state_hash(), "%s: 600 full steps on, host and joiner agree (first differs %d)" % [stage, bad])
		for q in [s, c]:
			_walk_all(q)
			if stage == "sent":
				_accept(q, 1, id, 0)
				_walk_all(q)
			_home_all(q)
		t.check(_st(s, id) == "done" and _st(c, id) == "done" and c.state_hash() == s.state_hash(), stage + ": the deal ends the same on both")
		for i in 100:
			s.step()
			c.step()
		t.check(c.state_hash() == s.state_hash(), stage + ": and 100 steps after it")

## The goods of a deal are in exactly one place at any tick: the sender's store, the courier, or the receiver's store.
func test_deals_goods_never_twice(t) -> void:
	var s = _stocked(t, 731)
	if s == null:
		return
	var id := _offer(s, 0, 1, "logs", 10, "stone", 8)
	_walk_all(s)
	_home_all(s)
	var sum0 := _everywhere(s, id)
	_accept(s, 1, id, 0)
	t.check(_st(s, id) == "agreed" and _everywhere(s, id) == sum0, "at the accept: %s, was %s" % [_everywhere(s, id), sum0])
	var bad := 0
	for i in 40000:
		if s.letters.couriers.is_empty():
			break
		_adv(s, s.tick + 1)
		if _everywhere(s, id) != sum0:
			bad += 1
	t.check(bad == 0 and _st(s, id) == "done" and s.letters.couriers.is_empty(), "every tick until both couriers are home (%d wrong, %s)" % [bad, _st(s, id)])
	var c = TL._copy(s)
	t.check(c != null and _everywhere(c, id) == sum0, "nor after a load")

## [logs, stone] in both stores + on the road for deal id.
static func _everywhere(s, id: int) -> Array:
	var out := [TL._stock(s, 0, L) + TL._stock(s, 1, L), TL._stock(s, 0, S) + TL._stock(s, 1, S)]
	for q in s.deals.deal(id).parties:
		if String(q.goods) == "road":
			out[0 if int(q.res) == L else 1] += int(q.n)
	return out

## The save text without its wall-clock second ("saved_at", the one field that is not the game's): two saves of the same
## game made on both sides of a second's end differ in it alone. Everything else stays compared byte for byte.
static func _no_stamp(txt: String) -> String:
	return RegEx.create_from_string("\"saved_at\":\\d+").sub(txt, "\"saved_at\":0")

func test_deals_absent_changes_nothing(t) -> void:
	var s = _stocked(t, 717)
	if s == null:
		return
	TL._send(s, 0, 1, "hello", "logs", 2)
	var h: int = s.state_hash()
	var j := SaveSystem.to_json(s, 1)
	var a: Array = s.letters.canonical()
	t.check(not s.letters.letters[0].has("deal") and not s.to_dict().has("deals"), "a plain letter has no deal key")
	s.deals = Deals.new()
	t.check(s.state_hash() == h and _no_stamp(SaveSystem.to_json(s, 1)) == _no_stamp(j) and s.letters.canonical() == a, "an empty deals book is neither saved nor hashed")
	_do(s, 0, {"type": "deal", "tick": s.tick, "op": "steal"})
	t.check(s.state_hash() == h and s.events[-1] == "That isn't a deal.", "nor after a refusal")
	var c = TL._copy(s)
	t.check(c != null and c.deals == null and c.state_hash() == h, "a save without deals loads with none")

# --- hostile commands and the host's gate --------------------------------------------------------------------------

func _hostile() -> Array:
	var ok := Commands.deal_offer(0, 1, "logs", 5, "stone", 5, 0, 0, "00")
	var out: Array = [{"type": "deal"}, {"type": "deal", "op": 3}, {"type": "deal", "op": "OFFER"}, {"type": "deal", "op": ["offer"]}]
	for kv in [["to", "1"], ["to", -1], ["to", 1e18], ["to", 1.5], ["to", NAN], ["to", INF], ["to", null], ["give", 4], ["give", "x".repeat(999)],
			["gn", "5"], ["gn", 1e30], ["gn", {}], ["wn", []], ["gmap", 2], ["wmap", "yes"], ["route", 7], ["route", "0".repeat(5000)],
			["mode", 9], ["mode", "foot"]]:
		var c := ok.duplicate(true)
		c[kv[0]] = kv[1]
		out.append(c)
	for pts in ["x", [1, 2], [[1]], [[1, "2"], [3, 4]], [[1e300, 0], [0, 0]], range(5000)]:
		var c := ok.duplicate(true)
		c["mode"] = 2
		c["pts"] = pts
		out.append(c)
	for id in ["1", -1, 0, 1.5, 1e300, null, [1]]:
		for op in ["accept", "decline", "withdraw", "counter"]:
			out.append({"type": "deal", "op": op, "id": id})
	return out

func test_deals_hostile_commands(t) -> void:
	var s = _stocked(t, 718)
	if s == null:
		return
	_offer(s)
	_walk_all(s)
	var h: int = s.state_hash()
	for c in _hostile():
		c["tick"] = s.tick
		TL._ev0(s)
		_do(s, 0, c)
		t.check(s.state_hash() == h and s.events == ["That isn't a deal."], "refused: %s" % [str(c).left(110)])
	var extra := Commands.deal_decline(s.tick, 1)
	extra["junk"] = {"a": range(50)}
	t.check(Deals.read(extra) == {"type": "deal", "op": "decline", "id": 1}, "unknown keys are left behind")

func test_deals_gate(t) -> void:
	var s = _stocked(t, 719)
	if s == null:
		return
	var ls = Lockstep.new()
	ls.sim = s
	var dropped: Array = []
	ls.letter_dropped.connect(func(p, w): dropped.append([p, w]))
	for c in _hostile():
		t.check(ls.deal_gate(0, c, 100).is_empty(), "gate drops %s" % [str(c).left(110)])
	t.check(dropped.is_empty(), "silently")
	var id := _offer(s)
	_walk_all(s)
	var no := Commands.deal_decline(5, id)
	for i in 10:
		t.check(ls.deal_gate(1, no, 100) == {"type": "deal", "op": "decline", "id": id, "tick": 5}, "a decline costs no credit")
	var mp := Commands.deal_offer(5, 1, "", 0, "", 0, 1, 0, "")
	for i in Lockstep.LETTER_BURST:
		t.check(not ls.deal_gate(0, mp, 100).is_empty(), "offer %d of the burst" % (i + 1))
	t.check(ls.deal_gate(0, mp, 100).is_empty() and dropped == [[0, "slow"]], "the 4th is dropped: %s" % [dropped])
	t.check(ls.letter_gate(0, Commands.letter(5, 1, "hi", "", 0, "0"), 100).is_empty(), "letters share the bucket")
	t.check(ls.deal_gate(-1, mp, 100).is_empty(), "no colony, no deal")
	dropped.clear()
	ls.deal_bar = func(p): return p == 0
	t.check(ls.deal_gate(1, Commands.deal_accept(5, id), 100).is_empty() and dropped == [[1, "banned"]], "accept from a banned player")
	t.check(ls.deal_gate(1, Commands.deal_offer(5, 0, "", 0, "", 0, 1, 0, ""), 100).is_empty() and dropped.size() == 2, "offer to one")
	t.check(not ls.deal_gate(1, no, 100).is_empty(), "declining a banned player's offer is fine")
	ls.deal_bar = Callable()
	t.check(not ls.deal_gate(1, Commands.deal_accept(5, id), 100).is_empty(), "allowed again once the ban is gone")

# --- the map copy --------------------------------------------------------------------------------------------------

func test_deals_map_copy(t) -> void:
	var s = _stocked(t, 720)
	if s == null:
		return
	var w = s.world
	var a = s.players[0].explore
	var b = s.players[1].explore
	s.step()
	var h: Vector2i = s.players[0].colony.home
	var far := Vector2i(posmod(h.x + 700, Defs.WORLD_W), clampi(h.y, 60, Defs.WORLD_H - 60))
	a.reveal_disc(w, far.x, far.y, 20)
	w.tile(far.x, far.y)
	var was: int = w.tile(far.x, far.y)
	var made := Defs.Terrain.WATER if was != Defs.Terrain.WATER else Defs.Terrain.GRASS
	w.set_tile(far.x, far.y, made)            # changed after Owen left: he does not know, so Sam must not learn it
	var known: int = a.seen_tile(w, far.x, far.y)
	t.check(a.is_explored(far.x, far.y) and not a.is_live(far.x, far.y) and not b.is_explored(far.x, far.y), "setup")
	var live0: Dictionary = b.live.duplicate()
	var amask: Dictionary = a.masks.duplicate()
	var id := _offer(s, 0, 1, "", 0, "", 0, 1, 0)
	_walk_all(s)
	t.check(not b.is_explored(far.x, far.y), "an offer shows nothing")
	_do(s, 1, Commands.deal_accept(s.tick, id))
	t.check(TL._events_for(s, 1, 0).has("Owen shared a map with you."), "news: %s" % [TL._events_for(s, 1, 0)])
	var miss := 0
	for ck in amask:
		if (Explore._mask(amask[ck]) & ~Explore._mask(b.masks.get(ck, 0))) != 0:
			miss += 1
	t.check(miss == 0, "every cell Owen has explored is on Sam's map (%d chunks, %d short)" % [amask.size(), miss])
	t.check(b.seen_tile(w, far.x, far.y) == known, "as Owen last saw it (%d, now %d)" % [known, made])
	t.check(b.live == live0 and not b.is_live(far.x, far.y), "no live view comes with it")
	t.check(s.explored == a.masks, "Owen's own map is untouched")
	a.reveal_disc(w, posmod(far.x + 200, Defs.WORLD_W), far.y, 10)
	t.check(not b.is_explored(posmod(far.x + 200, Defs.WORLD_W), far.y), "one copy: what Owen finds later stays his")
	var c = TL._copy(s)
	t.check(c != null and c.state_hash() == s.state_hash(), "the copied map saves and hashes the same")
	for i in 40:
		s.step()
		c.step()
	t.check(c.state_hash() == s.state_hash(), "and plays on the same")

## Two explored maps of `chunks` chunks, half of them the same ones.
static func _maps(chunks: int) -> Array:
	var ex := [Explore.new(), Explore.new()]
	for k in 2:
		for i in chunks:
			var ck := i + k * (chunks / 2)
			ex[k].masks[ck] = -1 if i % 4 != 0 else (0x0F0F0F0F << (k * 4))
			ex[k].fog_dirty[ck] = true
	for k in 2:                               # terrain remembered on 1 chunk in 20
		for i in range(0, chunks, 20):
			var ck := i + k * (chunks / 2)
			var x := (ck % Defs.WORLD_WIDTH_CHUNKS) * Defs.CHUNK_SIZE
			var y := (ck / Defs.WORLD_WIDTH_CHUNKS) * Defs.CHUNK_SIZE
			var sc := {}
			for j in 40:
				sc[Defs.tkey(x + j % 32, y + j / 32 + 4)] = 1
			ex[k].seen[ck] = sc
	return ex

## As much of a Sim as the map copy reads.
class TwoMaps:
	var world
	var ex: Array
	func player(pid: int):
		return {"explore": ex[pid]}

static func _two(w, ex: Array) -> TwoMaps:
	var m := TwoMaps.new()
	m.world = w
	m.ex = ex
	return m

## Two big maps swapped, each knows half of the other's chunks already: [ms of the accept, worst tick after it, ticks].
func _cost(chunks: int, w) -> Array:
	var m := _two(w, _maps(chunks))
	var d := Deals.new()
	var t0 := Time.get_ticks_usec()
	d._share(m, 0, 1)
	d._share(m, 1, 0)
	var first := (Time.get_ticks_usec() - t0) / 1000.0
	var worst := 0.0
	var n := 0
	while not d.copies.is_empty():
		t0 = Time.get_ticks_usec()
		d._copy(m, Deals.COPY_CHUNKS)
		worst = maxf(worst, (Time.get_ticks_usec() - t0) / 1000.0)
		n += 1
	return [first, worst, n]

func test_deals_map_copy_cost(t) -> void:
	var w = World.new(4242)
	for n in [2000, 10000, 40000, 100000]:
		var first := 1e9
		var worst := 1e9
		var ticks := 0
		for i in 3:                           # the best of three: the machine is shared
			var c := _cost(n, w)
			first = minf(first, c[0])
			worst = minf(worst, c[1])
			ticks = c[2]
		print("DEALS MAPCOPY chunks=%d accept_ms=%.2f worst_tick_ms=%.2f ticks=%d" % [n, first, worst, ticks])
		t.check(ticks == 2 * n / Deals.COPY_CHUNKS, "%d chunks each way in %d ticks" % [n, ticks])
		if n <= 40000:                        # 100000 = half the planet each, printed only: the engine regrowing one
			t.check(worst < 4.0, "%d chunks: the worst tick took %.2f ms" % [n, worst])   # dictionary is ~5 ms there
		if n == 10000:
			t.check(first < 4.0, "two maps of 10000 chunks: the accept took %.2f ms" % first)

## A map too big for one tick: the deal is done at once, the map comes over the next ticks. Whoever loads in between
## goes on at the same chunk, and a restart in between leaves neither side with half a map.
func test_deals_map_copy_over_ticks(t) -> void:
	var s = _stocked(t, 721)
	if s == null:
		return
	s.step()
	var a = s.players[0].explore
	var b = s.players[1].explore
	for i in 2500:                            # out of key order, as walking about leaves them
		a.masks[(i * 7) % 2500] = -1
	for i in 1500:
		b.masks[2000 + (i * 7) % 1500] = 0x0F0F0F0F
	var id := _offer(s, 0, 1, "", 0, "", 0, 1, 1)
	_walk_all(s)
	_do(s, 1, Commands.deal_accept(s.tick, id))
	t.check(_st(s, id) == "done" and s.deals.copies.size() == 2, "done, both maps on their way (%s, %d)" % [_st(s, id), s.deals.copies.size()])
	var hashes := {}
	var loaded := []
	var r = null
	for i in 12:
		if s.deals.copies.is_empty():
			break
		var c = TL._copy(s)                   # a load before each of its ticks
		t.check(c != null and c.state_hash() == s.state_hash(), "tick %d of the copy: a load is the same" % i)
		loaded.append(c)
		if i == 1:
			r = TL._copy(s)
		hashes[s.state_hash()] = true
		s.step()
		for q in loaded:
			q.step()
			t.check(q.state_hash() == s.state_hash(), "tick %d of the copy: every loaded game goes on the same" % i)
	t.check(s.deals.copies.is_empty() and hashes.size() >= 4, "over %d ticks" % hashes.size())
	for q in [s] + loaded:
		t.check(_short(q.players[0].explore, q.players[1].explore) == 0 and _short(q.players[1].explore, q.players[0].explore) == 0, "both have both maps")
	if r != null:
		r.deals.on_restart(r, 0)
		t.check(r.deals.copies.is_empty() and _short(r.players[0].explore, r.players[1].explore) == 0, "a restart: Sam has the whole map first")

## The giver explores on while the map is being copied: the other side gets the map as it was when the deal was made,
## also on a machine that loads in between, and on a restart.
func test_deals_map_as_it_was(t) -> void:
	var s = _stocked(t, 723)
	if s == null:
		return
	s.step()
	var a = s.players[0].explore
	var b = s.players[1].explore
	for i in 2500:
		a.masks[i] = -1
	var row: int = Defs.WORLD_WIDTH_CHUNKS
	var half: int = 100 * row + 50            # last in key order: its turn comes two ticks after the deal
	a.masks[half] = 0x0F0F0F0F
	b.masks.erase(half)
	b.masks.erase(half + 1)
	a.masks.erase(half + 1)
	var id := _offer(s, 0, 1, "", 0, "", 0, 1, 0)
	_walk_all(s)
	_do(s, 1, Commands.deal_accept(s.tick, id))
	t.check(_st(s, id) == "done" and s.deals.copies.size() == 1, "done, one map on its way")
	if s.deals.copies.is_empty():
		return
	var early = TL._copy(s)
	var bytes: int = JSON.stringify(s.deals.to_dict()).length()
	for q in [s, early]:                      # Owen's scout looks round there, on both machines
		q.players[0].explore.reveal_disc(q.world, 50 * Defs.CHUNK_SIZE + 16, 100 * Defs.CHUNK_SIZE + 16, 30)
	t.check(Explore._mask(a.masks[half]) == -1 and a.masks.has(half + 1), "the giver knows more of it now")
	t.check(s.deals.copies[0].was == {half: 0x0F0F0F0F}, "the copy keeps the one old chunk (%s)" % s.deals.copies[0].was)
	t.check(early.state_hash() == s.state_hash(), "loaded before it: the same hash")
	var more: int = JSON.stringify(s.deals.to_dict()).length() - bytes
	t.check(more > 0 and more < 80, "one chunk adds %d bytes to the save" % more)
	var late = TL._copy(s)
	t.check(late != null and late.state_hash() == s.state_hash(), "loaded after it: the same hash")
	var bad = TL._copy(s)
	bad.deals.copies[0].was.clear()
	t.check(bad.state_hash() != s.state_hash(), "a machine that lost the old bits shows in the hash")
	var r = TL._copy(s)
	r.deals.on_restart(r, 0)
	var n := 0
	while not s.deals.copies.is_empty() and n < 20:
		for q in [s, early, late]:
			q.step()
		t.check(early.state_hash() == s.state_hash() and late.state_hash() == s.state_hash(), "tick %d: all the same" % n)
		n += 1
	t.check(n >= 2, "over %d ticks" % n)
	for q in [s, early, late, r]:
		var got = q.players[1].explore
		t.check(Explore._mask(got.masks.get(half, 0)) == 0x0F0F0F0F, "the old half only (%x)" % Explore._mask(got.masks.get(half, 0)))
		t.check(not got.masks.has(half + 1), "nothing of the chunk found later")
		t.check(got.masks.get(2499, 0) == -1, "the rest came over")
		t.check(q.players[0].explore.get("giving") == [], "nothing is kept once the copy is over")

## What the old bits cost, six players with maps of 40000 chunks each: one deal by each to the next one, all at once, the
## worst case (every map also grows by the copy written into it). A full snapshot is printed next to it.
func test_deals_map_as_it_was_cost(t) -> void:
	var w = World.new(4242)
	var ex := []
	for k in 3:
		ex.append_array(_maps(40000))
	var m := _two(w, ex)
	var d := Deals.new()
	var t0 := Time.get_ticks_usec()
	for k in 6:
		d._share(m, k, (k + 1) % 6)
	var accept := (Time.get_ticks_usec() - t0) / 1000.0
	var base: int = JSON.stringify(d.to_dict()).length()
	t0 = Time.get_ticks_usec()
	var snap := 0
	for k in 6:
		snap += JSON.stringify(ex[k].to_dict()).length()
	var snap_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var worst := 0.0
	var top := 0
	var rows := 0
	var n := 0
	while not d.copies.is_empty():
		t0 = Time.get_ticks_usec()
		d._copy(m, Deals.COPY_CHUNKS)
		worst = maxf(worst, (Time.get_ticks_usec() - t0) / 1000.0)
		n += 1
		if n % 10 == 0:
			var r := 0
			for c in d.copies:
				r += c.was.size()
			rows = maxi(rows, r)
			top = maxi(top, JSON.stringify(d.to_dict()).length())
	print("DEALS MAPWAS players=6 chunks=40000 accept_ms=%.2f save_bytes=%d worst_save_bytes=%d worst_rows=%d worst_tick_ms=%.2f ticks=%d snapshot_bytes=%d snapshot_ms=%.1f" % [
		accept, base, top, rows, worst, n, snap, snap_ms])
	t.check(top < base * 21 / 20, "the old bits add little: %d bytes at most, %d at the deal" % [top, base])

## Chunks of `from` with a cell `to` has not explored.
static func _short(from, to) -> int:
	var n := 0
	for ck in from.masks:
		if (Explore._mask(from.masks[ck]) & ~Explore._mask(to.masks.get(ck, 0))) != 0:
			n += 1
	return n

## The copy, in uneven pieces, ends with the same maps as cell by cell.
func test_deals_map_copy_same_as_slow(t) -> void:
	var w = World.new(4242)
	var ex := _maps(400)
	for k in 2:                               # a few chunks in every mix of the two, each remembering other terrain
		for ck in range(100, 300, 7):
			ex[k].masks[ck] = [0x0F0F0F0F, -1, 0x00FF00FF00FF00FF, 1][(ck + k * (ck / 7)) % 4]
		for ck in ex[k].seen:
			for tk in ex[k].seen[ck].keys():
				if ex[k].masks[ck] & Explore._tile_bit(tk) == 0:
					ex[k].seen[ck].erase(tk)      # only explored cells are remembered
				else:
					ex[k].seen[ck][tk] = 1 + k
	var want := []
	for k in 2:
		var bits := {}
		var mem := {}
		for q in [ex[1 - k], ex[k]]:          # my own memory wins where I have been
			for ck in q.masks:
				bits[ck] = int(bits.get(ck, 0)) | int(q.masks[ck])
			for ck in q.seen:
				for tk in q.seen[ck]:
					if q == ex[k] or int(ex[k].masks.get(ck, 0)) & Explore._tile_bit(tk) == 0:
						mem[tk] = q.seen[ck][tk]
		want.append([bits, mem])
	var d := Deals.new()
	var m := _two(w, ex)
	d._share(m, 0, 1)
	d._share(m, 1, 0)
	while not d.copies.is_empty():
		d._copy(m, 37)
	for k in 2:
		var mem := {}
		for ck in ex[k].seen:
			for tk in ex[k].seen[ck]:
				mem[tk] = ex[k].seen[ck][tk]
		t.check(ex[k].masks == want[k][0], "player %d: every cell of both (%d chunks)" % [k, ex[k].masks.size()])
		t.check(mem.size() > 0 and mem == want[k][1], "player %d: the terrain each last saw (%d tiles, want %d)" % [k, mem.size(), want[k][1].size()])
