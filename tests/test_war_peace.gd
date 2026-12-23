extends RefCounted
## Ending a war with a civilization (lane war-l3): the time left on a paper, the words of the desk's news, the price of
## peace, offers from a tired civ, surrender and the days of peace after it. Worlds come from tests/test_civ_war.gd.

const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const TW = preload("res://tests/test_civ_war.gd")
const Defs = preload("res://sim/defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const TD = preload("res://tests/test_civ_desk.gd")
const CW = preload("res://ui/diplo/civ_words.gd")
const Contract = preload("res://ui/contract.gd")
const St = CivWar.St
const DAY := Defs.DAY_TICKS

func test_peace_left(t) -> void:
	var open := {"state": "offered", "at": 500, "until": Diplo.FAR}
	t.check(Diplo.left(open, 200) == 300 and Diplo.left(open, 900) == 0, "an open paper: ticks to the answer")
	open.state = "waiting"
	t.check(Diplo.left(open, 200) == 300, "my own offer: ticks to their answer")
	t.check(Diplo.left({"state": "signed", "at": 500, "until": 900}, 600) == 300, "a signed paper: ticks to its end")
	t.check(Diplo.left({"state": "signed", "at": 500, "until": Diplo.FAR}, 600) == -1, "a signed paper with no end date")

func test_peace_take_back_words(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	s.diplo = Diplo.new()
	for by in 2:
		var d: Dictionary = s.diplo._write(cid, 0, by, "offered" if by == 1 else "waiting", s.tick, s.tick + 1000, [[Diplo.PEACE, 0, 0, -1]], 0, 0, "", {})
		s.diplo.apply(s, 0, Commands.diplo_decline(s.tick, int(d.id)))
		t.check(String(d.state) == "declined", "closed: %s" % d)
		t.check(TW._news(s, "You took back your offer to ", 0) == 1, "my own offer is taken back, said once")
		t.check(TW._news(s, "You turned down the offer from ", 0) == by, "only theirs is turned down")
		t.check(s.event_to.back() == 0 and s.events.back() == s.players[0].trade.news.back().text, "the same words go to the player")

## A civ that falls while its soldiers are at your town: nothing they took is lost.
func test_peace_fallen_civ_loot(t) -> void:
	var w := TW._here(t)
	var s = w[0]
	if s == null or TW._state(s, w[1]) != St.HERE:
		return
	var cid: int = w[1]
	var r: Dictionary = s.civ_war.rows[cid]
	r.loot = [int(Defs.Res.LOGS), 25, int(Defs.Res.FOOD), 7]
	var logs: int = s.colony.ground.units
	var food := int(s.colony.stock[Defs.Res.FOOD])
	s.civs.life._collapse(s.civs.life.civ[cid], s.tick)
	s.civ_war.step(s)
	t.check(s.colony.ground.units == logs + 25, "the logs lie on the ground: %d, was %d" % [s.colony.ground.units, logs])
	t.check(int(s.colony.stock[Defs.Res.FOOD]) == food + 7, "the food is in the stores")
	t.check(TW._news(s, "left 32 stolen goods behind") == 1, "told")

## A grudge fades a point a day, but not while the civ's soldiers are out.
func test_peace_no_cooling_in_a_march(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var row: Array = TW._anger(s, cid)
	row[Diplo.WAR] = 1
	s.civ_war.rows = {cid: _row(cid, 0, St.WAIT)}
	for st in [St.WAIT, St.MUSTER, St.MARCH, St.HERE, St.LEAVE, St.HOME, St.REST]:
		s.civ_war.rows[cid].state = st
		row[Diplo.GRUDGE] = 90
		s.diplo._day(s, cid, 0, s.tick)
		var out: bool = st >= St.MUSTER and st <= St.LEAVE
		t.check(int(row[Diplo.GRUDGE]) == (90 if out else 89), "state %d: %d" % [st, row[Diplo.GRUDGE]])
	s.civ_war.rows[cid].state = St.MARCH
	s.civ_war.rows[cid].pid = 1
	row[Diplo.GRUDGE] = 90
	s.diplo._day(s, cid, 0, s.tick)
	t.check(int(row[Diplo.GRUDGE]) == 89, "a march on somebody else does not count")

static func _row(cid: int, pid: int, state: int) -> Dictionary:
	var r := {}
	for k in CivWar.K_INT:
		r[k] = 0
	for k in CivWar.K_ARR:
		r[k] = []
	r.cid = cid
	r.pid = pid
	r.state = state
	return r

## Peace turns the host round at once, and for TRUCE_DAYS no grudge makes a new war. The days are saved and hashed.
func test_peace_truce(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var row: Array = TW._anger(s, cid)
	t.check(not s.diplo.to_dict().has("truce") and not s.diplo.canonical().has("truce"), "nothing saved or hashed before a peace")
	t.check(TW._go(t, s, s.tick + 12 * DAY, cid, St.MARCH), "a host is on the road (state %d)" % TW._state(s, cid))
	var d: Dictionary = s.diplo._write(cid, 0, 1, "offered", s.tick, s.tick + DAY, [[Diplo.PEACE, 0, 0, -1]], 1, 0, "", {})
	s.diplo.apply(s, 0, Commands.diplo_accept(s.tick, int(d.id)))
	var from: int = s.tick
	t.check(String(d.state) == "signed" and int(row[Diplo.WAR]) == 0, "signed")
	t.check(int(s.civ_war.rows[cid].peace) == 1, "the host is told")
	t.check(TW._news(s, "Neither of you can start a new one for %d days." % Diplo.TRUCE_DAYS) == 1, "the player is told")
	t.check(TW._go(t, s, s.tick + 60, cid, St.HOME), "it turned back (state %d)" % TW._state(s, cid))
	var o: Dictionary = JSON.parse_string(JSON.stringify(s.diplo.to_dict()))
	var b := Diplo.new()
	b.from_dict(s, o)
	t.check(b.canonical() == s.diplo.canonical() and b.truce == s.diplo.truce and b.truce.size() == 1, "saved: %s" % b.truce)
	s.diplo._after(s, s.tick)
	while s.tick < from + Diplo.TRUCE_DAYS * DAY - 60:                 # (the paper itself held for one day only)
		row[Diplo.GRUDGE] = 100
		row[Diplo.ST] = -80
		TW._go(t, s, s.tick + 3000)
		if int(row[Diplo.WAR]) != 0 or int(row[Diplo.WARN]) != 0 or not s.civ_war.hosts_for(0).is_empty():
			t.check(false, "quarrel %d ticks after peace: %s" % [s.tick - from, row])
			return
	row[Diplo.GRUDGE] = 100
	TW._go(t, s, from + (Diplo.TRUCE_DAYS + 1) * DAY + 60)
	t.check(int(row[Diplo.WARN]) > 0 and s.diplo.truce.is_empty(), "after that it can warn again: %s %s" % [row, s.diplo.truce])

## The price of peace follows the war: down as they lose soldiers and tire, up while they stand at your town and rob it.
func test_peace_price(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var row: Array = TW._anger(s, cid)
	row[Diplo.WAR] = 1
	row[Diplo.GRUDGE] = 60
	var plain := int(Diplo.TEMPER_ASK[Diplo.temper(s, cid)]) + 5
	t.check(s.diplo.war_need(s, cid, 0, row) == plain, "no soldiers out: the anger alone")
	var r := _row(cid, 0, St.HERE)
	s.civ_war.rows = {cid: r}
	r.out = 20
	r.soldiers = 20
	var here: int = s.diplo.war_need(s, cid, 0, row)
	t.check(Diplo.HOST_HERE == St.HERE and here > plain, "at your town: %d, was %d" % [here, plain])
	r.state = St.LEAVE
	r.loot = [int(Defs.Res.FOOD), 80]
	t.check(s.diplo.war_need(s, cid, 0, row) > plain, "they robbed you")
	r.loot = []
	r.state = St.MARCH
	var last: int = s.diplo.war_need(s, cid, 0, row)
	t.check(last == plain, "on the road, nothing won or lost: %d" % last)
	for k in 5:
		r.lost = 4 * (k + 1)
		r.weary = 20 * (k + 1)
		var now: int = s.diplo.war_need(s, cid, 0, row)
		t.check(now <= last, "%d dead: %d, was %d" % [r.lost, now, last])
		last = now
	t.check(last == 0, "beaten: peace alone will do (%d)" % last)
	t.check(String(s.diplo.judge(s, cid, 0, [[Diplo.PEACE, 0, 0, -1]], 10, 0).act) == "sign", "they sign plain peace")
	r.pid = 1
	t.check(s.diplo.war_need(s, cid, 0, row) == plain, "a host against somebody else moves nothing")

## 40 food a day always buys peace, however well the war goes for them.
func test_peace_40_food(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var row: Array = TW._anger(s, cid)
	row[Diplo.WAR] = 1
	var ts := [[Diplo.PEACE, 0, 0, -1], [Diplo.TRIBUTE, 0, Diplo.TRIBUTE_MAX, Diplo.PAY.find("food")]]
	for c in s.civs.civ_ids():
		if not s.civs.life.alive(c):
			continue
		var o: Array = s.diplo._row(s, c, 0)
		o[Diplo.WAR] = 1
		o[Diplo.GRUDGE] = 100
		o[Diplo.ST] = -100
		var r := _row(c, 0, St.HERE)
		r.out = 60
		r.soldiers = 60
		r.loot = [int(Defs.Res.FOOD), 900]
		s.civ_war.rows = {c: r}
		var j: Dictionary = s.diplo.judge(s, c, 0, ts, 10, 0)
		t.check(String(j.act) == "sign", "civ %d (%s): %s" % [c, Diplo.TEMPERS[Diplo.temper(s, c)], j])

static func _tired(s, cid: int, weary: int, lost: int) -> Dictionary:
	var r := _row(cid, 0, St.REST)
	r.weary = weary
	r.lost = lost
	r.out = 20
	r.since = s.tick
	s.civ_war.rows = {cid: r}
	return r

static func _offers(s, cid: int) -> Array:
	return s.diplo.papers.filter(func(d): return int(d.civ) == cid and int(d.by) == 1)

## A civ that had enough writes to you itself, pays if it lost badly, and never more than it has. Turned down: it waits.
func test_peace_they_ask(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var row: Array = TW._anger(s, cid)
	row[Diplo.WAR] = 1
	row[Diplo.IDEA] = s.tick - Diplo.PEACE_AGAIN_DAYS * DAY
	var r := _tired(s, cid, 50, 0)
	s.diplo._day(s, cid, 0, s.tick)
	t.check(_offers(s, cid).is_empty() and int(r.weary) == 50 + CivWar.WEARY_DAY, "a day at war tires them: %d" % r.weary)
	r = _tired(s, cid, Diplo.WEARY_ASKS, 2)
	s.diplo._day(s, cid, 0, s.tick)
	var os := _offers(s, cid)
	t.check(os.size() == 1 and (os[0].terms as Array).size() == 1 and int(os[0].terms[0][0]) == Diplo.PEACE, "asks for plain peace: %s" % [os])
	t.check(TW._news(s, "is tired of this war") == 1, "news")
	s.diplo.apply(s, 0, Commands.diplo_decline(s.tick, int(os[0].id)))
	r = _tired(s, cid, Diplo.WEARY_ASKS, 15)
	var from: int = s.tick
	for i in range(1, Diplo.PEACE_AGAIN_DAYS):
		s.diplo._day(s, cid, 0, from + i * DAY)
	t.check(_offers(s, cid).size() == 1, "turned down: it waits")
	s.diplo._day(s, cid, 0, from + Diplo.PEACE_AGAIN_DAYS * DAY)
	os = _offers(s, cid)
	t.check(os.size() == 2 and (os[1].terms as Array).size() == 2, "then asks again, and pays: %s" % [os])
	if os.size() < 2 or (os[1].terms as Array).size() < 2:
		return
	var q: Array = os[1].terms[1]
	t.check(int(q[0]) == Diplo.TRIBUTE and int(q[1]) == 1 and int(q[2]) <= Diplo.TRIBUTE_MAX, "they pay you: %s" % [q])
	t.check(s.diplo._can_pay(s, cid, 0, q), "and can")
	s.diplo.apply(s, 0, Commands.diplo_accept(s.tick, int(os[1].id)))
	t.check(int(row[Diplo.WAR]) == 0 and String(os[1].state) == "signed", "taken: the war is over")

## The tribute they offer stays inside what they can pay, down to nothing at all.
func test_peace_offer_inside_its_means(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	TW._anger(s, cid)
	var c = s.civs.life.civ[cid]
	for stock in [60000000, 60000, 3000, 0]:
		c.food = stock
		c.goods = stock
		var q: Array = s.diplo._pay_term(s, cid, 0, 40)
		t.check(q.is_empty() or s.diplo._can_pay(s, cid, 0, q) and int(q[2]) >= 1 and int(q[2]) <= Diplo.TRIBUTE_MAX, "stock %d: %s" % [stock, q])
	t.check(s.diplo._pay_term(s, cid, 0, 40).is_empty(), "nothing in the stores, nothing promised")

## Giving up works in every state of a war, with every civ, also when things got worse until they answer. Never over 40.
func test_peace_surrender(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	TW._anger(s, w[1])
	s.colony.stock[int(Defs.Res.LOGS)] = 500
	var paid := {}
	for c in s.civs.civ_ids():
		if not s.civs.life.alive(c):
			continue
		for how in ["no host", "road", "nearly there", "here", "beaten", "rested"]:
			for g in [30, 60, 100]:
				var o: Array = s.diplo._row(s, c, 0)
				o[Diplo.WAR] = 1
				o[Diplo.GRUDGE] = g
				o[Diplo.ST] = -80
				var r := _row(c, 0, {"road": St.MARCH, "nearly there": St.MARCH, "here": St.HERE, "beaten": St.HOME, "rested": St.REST}.get(how, St.WAIT))
				r.since = s.tick - (3 * DAY if how == "rested" else 0)
				r.arrive_tick = s.tick + (DAY / 8 if how == "nearly there" else DAY)
				r.out = 20
				r.lost = 20 if how in ["beaten", "rested"] else 0
				r.weary = r.lost
				s.civ_war.rows = {} if how == "no host" else {c: r}
				var ts: Array = s.diplo.surrender_terms(s, c, 0)
				var what := "civ %d, %s, grudge %d: %s" % [c, how, g, ts]
				t.check(ts.size() == 2 and int(ts[1][2]) >= 1 and int(ts[1][2]) <= Diplo.TRIBUTE_MAX, "peace and a tribute: " + what)
				t.check(String(s.diplo.judge(s, c, 0, ts, Diplo.PEACE_DAYS, 0).act) == "sign", "taken now: " + what)
				if how == "nearly there" or how == "here":
					r.state = St.HERE
					r.loot = [int(Defs.Res.FOOD), 900]
				elif how == "rested":
					r.lost = 0
				o[Diplo.GRUDGE] = mini(100, g + 5)
				t.check(String(s.diplo.judge(s, c, 0, ts, Diplo.PEACE_DAYS, 0).act) == "sign", "and when it got worse: " + what)
				if g == 60:
					paid[how] = int(paid.get(how, 0)) + int(ts[1][2]) * int(preload("res://sim/trade.gd").CENTS[Diplo._res(ts[1])])
	t.check(paid["beaten"] < paid["road"] and paid["road"] < paid["here"], "cheaper when they lose, dearer when they win: %s" % paid)

## The same with the real buttons: surrender, take it back, surrender again, and the war is over the same day.
func scene_test_peace_surrender_button(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var row: Array = TW._anger(s, cid)
	s.colony.stock[int(Defs.Res.LOGS)] = 500
	var c := TD._solo(t, s)
	TD._show(t, c, cid)
	t.check(not c.find("OfferSurrender").visible, "no war: nothing to surrender")
	t.check(TW._go(t, s, s.tick + 12 * DAY, cid, St.MARCH), "at war, a host on the road")
	c.tick()
	var card := c.card(int(s.civ_war.rows[cid].paper))
	t.check(card != null and c.text("By", card) == "Expired terms from " + CW.name_of(s, cid), "the demand has run out")
	for i in 2:
		c.tick()
		var want: Array = s.diplo.surrender_terms(s, cid, 0)
		if not TD._press(t, c, "OfferSurrender"):
			break
		var cmd: Dictionary = c.desk.civs.form.command()
		t.check((cmd.terms as Array).map(Diplo._read_term) == want and int(cmd.days) == Diplo.PEACE_DAYS, "filled in: %s, want %s" % [cmd, want])
		t.check(c.text("CivHint").begins_with("Right now %s would take this." % CW.name_of(s, cid)), "says they take it: '%s'" % c.text("CivHint"))
		TD._press(t, c, "SendAgreement")
		TD._same(t, s, c, "surrender %d" % i)
		t.check(c.find("OfferSurrender").disabled and c.text("CivWhy").contains("Take yours back"), "one at a time: '%s'" % c.text("CivWhy"))
		if i == 0:
			TD._press(t, c, "TakeBackCiv", c.card(int(TD._last(s, c, cid).id)))
			t.check(String(TD._last(s, c, cid).state) == "declined", "taken back")
	TW._go(t, s, s.tick + Diplo.ANSWER_TICKS + 60)
	t.check(int(row[Diplo.WAR]) == 0 and String(TD._last(s, c, cid).state) == "signed", "the war is over the same day: %s" % TD._last(s, c, cid))
	t.check(TW._news(s, "You surrendered to ") == 1, "news")
	c.tick()
	t.check(not c.find("OfferSurrender").visible, "nothing left to surrender")
	TD._same(t, s, c, "after the war")
	c.host.queue_free()

static func _mustering(t) -> Array:
	var w := TW._world(t)
	if w[0] == null:
		return w
	TW._anger(w[0], w[1])
	t.check(TW._go(t, w[0], w[0].tick + 3 * DAY, w[1], St.MUSTER), "arms")
	return w

## Bandits put the march off: the demand stays open just as long. A game saved in the middle of it goes on the same.
func test_peace_demand_and_a_raid(t) -> void:
	var w := _mustering(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null or TW._state(s, cid) != St.MUSTER:
		return
	var r: Dictionary = s.civ_war.rows[cid]
	var d: Dictionary = s.civ_war.demand_of(s, cid, 0)
	t.check(not d.is_empty() and int(d.at) == int(r.launch_tick), "open until they leave: %s" % d)
	TW._go(t, s, s.tick + DAY / 2)
	_raid(s, s.tick)
	var due: int = s.tick + DAY
	TW._go(t, s, s.tick + 60)
	t.check(int(r.launch_tick) == due and int(d.at) == due, "both moved to %d: %d %d" % [due, r.launch_tick, d.at])
	t.check(TW._news(s, " demands: ") == 1, "said once")
	# saved in the middle
	var b = TW.Sim.new()
	t.check(TW.SaveSystem.from_json(TW.SaveSystem.to_json(s, 1), b) == "", "loads")
	t.check(b.state_hash() == s.state_hash(), "the same hash after loading")
	t.check(b.civ_war.demand_of(b, cid, 0) == d, "the same demand: %s" % b.civ_war.demand_of(b, cid, 0))
	TW._go(t, s, due - 60)
	t.check(String(d.state) == "offered" and int(r.state) == St.MUSTER, "still open a moment before")
	t.check(TW._go(t, s, due + 90, cid, St.MARCH), "then they leave (state %d)" % r.state)
	t.check(String(d.state) == "lapsed" and s.civ_war.demand_of(s, cid, 0).is_empty(), "and it is too late")

## The bandits come in the last moment, when the demand has just run out: it is written again.
func test_peace_demand_written_again(t) -> void:
	var w := _mustering(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null or TW._state(s, cid) != St.MUSTER:
		return
	var r: Dictionary = s.civ_war.rows[cid]
	var d: Dictionary = s.civ_war.demand_of(s, cid, 0)
	s.tick = int(d.at)
	s.diplo.step(s)
	_raid(s, s.tick - 1)
	s.civ_war._row_step(s, r, s.tick)
	var n: Dictionary = s.civ_war.demand_of(s, cid, 0)
	t.check(String(d.state) == "lapsed" and not n.is_empty() and int(n.at) == int(r.launch_tick) and int(n.at) > s.tick, "a new one: %s" % n)

static func _raid(s, at: int) -> void:
	s.raids.cols[CivWar.Raids.K_LAST_RAID] = at                          # (player 0)

## The demand on the desk: what they want, for how long, until when. Signed with the real button nobody leaves.
func scene_test_peace_demand_on_the_desk(t) -> void:
	var w := _mustering(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null or TW._state(s, cid) != St.MUSTER:
		return
	var nm := CW.name_of(s, cid)
	var c := TD._solo(t, s)
	TD._show(t, c, cid)
	for i in 2:
		var d: Dictionary = s.civ_war.demand_of(s, cid, 0)
		var card := c.card(int(d.id))
		var time := Contract.game_span(int(s.civ_war.rows[cid].launch_tick) - s.tick)
		t.check(c.text("By", card) == nm + " demands", "title '%s'" % c.text("By", card))
		t.check(c.text("WarText").contains("They leave in %s." % time) and c.text("State", card).begins_with("Their soldiers leave in %s." % time),
			"the time is the time they leave (%s): '%s' '%s'" % [time, c.text("WarText"), c.text("State", card)])
		t.check(c.text("WarText").contains("%d soldiers" % s.civ_war.rows[cid].soldiers), "how many")
		t.check(c.text("Days", card) == "It runs for 5 days.", "how long: '%s'" % c.text("Days", card))
		if (d.terms as Array).size() > 1:
			t.check(c.text("TermText", c.find("Term_1", card)).contains("%d " % d.terms[1][2]) and c.text("TermText", c.find("Term_1", card)).ends_with(" a day"), "how much")
		TD._same(t, s, c, "demand %d" % i)
		if i == 0:
			TW._go(t, s, s.tick + DAY / 4)
			_raid(s, s.tick)                                          # and the time moves with a raid
			TW._go(t, s, s.tick + 60)
			c.tick()
	TD._press(t, c, "Sign", c.card(int(s.civ_war.demand_of(s, cid, 0).id)))
	TW._go(t, s, s.tick + 60)
	t.check(TW._state(s, cid) == St.WAIT and TW._news(s, "Nobody marches") == 1, "they stay home (state %d)" % TW._state(s, cid))
	c.host.queue_free()

## What a civ says the moment one of its towns falls (town_fight.gd, and nobody else, calls capital_bare).
func test_peace_capital_bare(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var row: Array = TW._anger(s, cid)
	s.diplo.capital_bare(s, cid, s.tick)
	t.check(_offers(s, cid).is_empty(), "no war, no offer")
	row[Diplo.WAR] = 1
	s.diplo.capital_bare(s, cid, s.tick)
	var os := _offers(s, cid)
	t.check(os.size() == 1 and int(os[0].terms[1][0]) == Diplo.TRIBUTE and int(os[0].terms[1][1]) == 1, "peace and a tribute at once: %s" % [os])
	s.diplo.capital_bare(s, cid, s.tick)
	t.check(_offers(s, cid).size() == 1, "one offer at a time")
	var calls: Array = []
	for dir in ["res://sim", "res://ui", "res://net"]:
		_callers(dir, "capital_bare(", calls)
	calls.sort()
	t.check(calls == ["res://sim/civs/diplo.gd", "res://sim/civs/town_fight.gd"], "called when a town falls and nowhere else: %s" % [calls])

## Their town falls while they arm soldiers and ask you to pay: they ask for peace and pay you instead. Signed, nobody leaves.
func test_peace_capital_bare_demand(t) -> void:
	var w := _mustering(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null or TW._state(s, cid) != St.MUSTER:
		return
	var row: Array = s.diplo.rows[cid * 8]
	row[Diplo.WAR] = 1
	var ask: Dictionary = s.civ_war.demand_of(s, cid, 0)
	t.check(not ask.is_empty(), "they want something")
	s.diplo.capital_bare(s, cid, s.tick)
	var d: Dictionary = s.diplo.open_paper(cid, 0)
	t.check(String(ask.state) == "lapsed" and s.civ_war.demand_of(s, cid, 0).is_empty(), "not any more: %s" % ask)
	t.check(int(d.get("by", 0)) == 1 and d.terms.size() == 2 and int(d.terms[1][0]) == Diplo.TRIBUTE and int(d.terms[1][1]) == 1, "peace and a tribute: %s" % d)
	s.diplo.apply(s, 0, Commands.diplo_accept(s.tick, int(d.id)))
	TW._go(t, s, s.tick + 60)
	t.check(String(d.state) == "signed" and TW._state(s, cid) == St.WAIT and TW._news(s, "Nobody marches") == 1, "signed: they stay home (state %d)" % TW._state(s, cid))

static func _callers(dir: String, words: String, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			for i in FileAccess.get_file_as_string(dir + "/" + f).count(words):
				out.append(dir + "/" + f)
	for d in DirAccess.get_directories_at(dir):
		_callers(dir + "/" + d, words, out)

# --- One civ at war with two players at once: it has one army and one row, aimed at one of them at a time ------------------

## Two players, and a civ that can walk to both and is at war with both: [sim, civ id].
static func _two_wars(t) -> Array:
	var s = TW.TL._duo(t, 77, false)
	if s == null:
		return [null, -1]
	s.tick = TW.Raids.PROTECTION_TICKS + 5 * DAY
	s.civs.advance_to(s.tick, s.colony)
	var cid := -1
	for k in s.civs.civ_ids():
		for p in s.players:
			p.trade.meet(s, k, "test")
		if cid < 0 and s.civs.life.alive(k):
			cid = k
	for p in s.players:
		s.raids.set_colony(p.pid, p.colony.home.x, p.colony.home.y, 100, 0, 0, false)
	s.raids._next_event = 1 << 50
	var c = s.civs.life.civ[cid]
	var a: Vector2i = s.players[0].colony.home
	var b: Vector2i = s.players[1].colony.home
	var ok := false
	for i in range(1, 20):                        # (put it between them, where both can be marched on)
		c.x = posmod(a.x + Defs.wrap_dx(a.x, b.x) * i / 20, Defs.WORLD_W)
		c.y = a.y + (b.y - a.y) * i / 20
		ok = true
		for pid in 2:
			ok = ok and s.civ_war._reachable(s, cid, pid) and s.civ_war._edge(s, cid, pid).x >= 0
		if ok:
			break
	t.check(ok, "a place within reach of both: homes %s %s" % [a, b])
	if not ok:
		return [null, -1]
	TW._rich(s, cid)
	for pid in 2:
		TW._anger(s, cid, pid)[Diplo.WAR] = 1
	return [s, cid]

## Runs both wars until each has ended once, at most `days`. weak: the civ never has enough people to send anybody.
## signs: these players take the first offer of a tired civ, the others answer nothing.
## -> {offer: [day, day], over: [day, day], marched: [n, n]}, -1 = never.
static func _run_wars(t, s, cid: int, days: int, signs: Array, weak: bool) -> Dictionary:
	var o := {"offer": [-1, -1], "over": [-1, -1], "marched": [0, 0]}
	var from: int = s.tick
	for day in range(1, days + 1):
		var c = s.civs.life.civ[cid]
		if weak and c.away == 0:
			c.ad = 45000
			c.short = 0
		if not weak:
			TW._rich(s, cid)
		var was: int = TW._state(s, cid)
		TW._go(t, s, from + day * DAY)
		if TW._state(s, cid) == St.MUSTER and was != St.MUSTER:
			o.marched[int(s.civ_war.rows[cid].pid)] += 1
		for pid in 2:
			if int(o.over[pid]) >= 0:
				continue
			if int(o.offer[pid]) < 0 and TW._news(s, "is tired of this war", pid) > 0:
				o.offer[pid] = day
				var d: Dictionary = s.diplo.open_paper(cid, pid)
				if signs.has(pid) and String(d.get("state", "")) == "offered":
					s.diplo.apply(s, pid, Commands.diplo_accept(s.tick, int(d.id)))
			if int(s.diplo.rows[cid * 8 + pid][Diplo.WAR]) == 0:
				o.over[pid] = day
		if int(o.over[0]) >= 0 and int(o.over[1]) >= 0:
			break
	print("TWO WARS signs %s weak %s: %s, row %s" % [signs, weak, o, s.civ_war.host_info(cid)])
	return o

## Both take the peace a tired civ offers them: both are offered one and both wars end.
func test_peace_two_wars_both_sign(t) -> void:
	for weak in [false, true]:
		var w := _two_wars(t)
		if w[0] == null:
			return
		var o := _run_wars(t, w[0], w[1], 90, [0, 1], weak)
		t.check(int(o.offer[0]) > 0 and int(o.offer[1]) > 0, "weak %s: both are offered peace: %s" % [weak, o])
		t.check(int(o.over[0]) > 0 and int(o.over[1]) > 0, "weak %s: both wars end: %s" % [weak, o])

## One never answers anything: nobody is at war for ever. A civ that can march goes on against the silent one for about
## as long as it would against him alone, and the other is offered peace all the same. A civ too weak to march stays on
## the silent one (civ_war _scan), so the other hears nothing, but both quarrels cool down and end on the same day.
func test_peace_two_wars_one_silent(t) -> void:
	for weak in [false, true]:
		for silent in 2:
			var w := _two_wars(t)
			if w[0] == null:
				return
			var tag := "weak %s, player %d silent" % [weak, silent]
			var o := _run_wars(t, w[0], w[1], 400, [1 - silent], weak)
			t.check(int(o.over[0]) > 0 and int(o.over[1]) > 0, "%s: both wars end: %s" % [tag, o])
			t.check(int(o.offer[silent]) > 0, "%s: he was offered peace himself: %s" % [tag, o])
			if not weak:
				t.check(int(o.offer[1 - silent]) > 0 and int(o.over[1 - silent]) < int(o.over[silent]), "%s: the other is offered peace and is out first: %s" % [tag, o])

## The same silence with nobody else in it: that war ends by itself too.
func test_peace_one_war_silent(t) -> void:
	var w := _two_wars(t)
	if w[0] == null:
		return
	var r: Array = w[0].diplo.rows[int(w[1]) * 8 + 1]
	r[Diplo.WAR] = 0
	r[Diplo.GRUDGE] = 0
	r[Diplo.ST] = 0
	var o := _run_wars(t, w[0], w[1], 400, [], false)
	t.check(int(o.offer[0]) > 0 and int(o.over[0]) > 0, "alone and silent: offered peace, and the war ends: %s" % o)

# --- Peace is not free (war-l5) -------------------------------------------------------------------------------------------

## A host on the road, turned back by a paper: [sim, civ id, paper].
static func _bought(t, terms: Array) -> Array:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return [null, -1, {}]
	TW._anger(s, w[1])
	t.check(TW._go(t, s, s.tick + 12 * DAY, w[1], St.MARCH), "a host is on the road")
	var d: Dictionary = s.diplo._write(w[1], 0, 1, "offered", s.tick, s.tick + DAY, terms, 10, 0, "", {})
	s.diplo.apply(s, 0, Commands.diplo_accept(s.tick, int(d.id)))
	t.check(String(d.state) == "signed" and int(s.diplo.rows[int(w[1]) * 8][Diplo.WAR]) == 0, "peace is signed")
	return [s, w[1], d]

## Peace for a tribute, then only the tribute is broken, or never paid: the peace goes with it. A warning, a day, then war.
func test_peace_broken_price(t) -> void:
	var coal := Diplo.PAY.find("coal")
	for how in ["at once", "later", "unpaid"]:
		var b := _bought(t, [[Diplo.PEACE, 0, 0, -1], [Diplo.TRIBUTE, 0, 5, coal]])
		var s = b[0]
		if s == null:
			return
		var cid: int = b[1]
		var d: Dictionary = b[2]
		var row: Array = s.diplo.rows[cid * 8]
		s.colony.stock[Diplo._res([Diplo.TRIBUTE, 0, 1, coal])] = 0 if how == "unpaid" else 500
		if how == "later":
			TW._go(t, s, s.tick + DAY + DAY / 2)
		if how == "unpaid":
			TW._go(t, s, s.tick + DAY)
			t.check(TW._news(s, "Miss it again and the agreement is broken, and the peace with it.") == 1, "told what a second miss does")
			while s.tick < int(d.start) + 3 * DAY and String(d.state) == "signed":
				TW._go(t, s, s.tick + 30)
		else:
			var cost: int = s.diplo.break_cost(s, d, 1)
			t.check(cost == s.diplo.break_cost(s, d), "%s: dropping the price costs as much as dropping it all" % how)
			s.diplo.apply(s, 0, Commands.diplo_break(s.tick, int(d.id), 1))
		var from: int = s.tick
		t.check(String(d.state) == "broken" and not s.diplo.at_peace(cid, 0) and s.diplo.truce.is_empty(), "%s: the peace is over: %s %s" % [how, d, s.diplo.truce])
		t.check(int(row[Diplo.WARN]) > 0 and int(row[Diplo.WAR]) == 0 and TW._news(s, "The peace is over.") == 1, "%s: a warning, not war: %s" % [how, row])
		while s.tick < from + DAY - 60:
			TW._go(t, s, s.tick + 60)
			if int(row[Diplo.WAR]) != 0 or TW._state(s, cid) in [St.MARCH, St.HERE]:
				t.check(false, "%s: at war or on the road %d ticks after it" % [how, s.tick - from])
				return
		TW._rich(s, cid)
		t.check(TW._go(t, s, from + 10 * DAY, cid, St.MARCH) and int(row[Diplo.WAR]) == 1, "%s: they come after all (state %d, %s)" % [how, TW._state(s, cid), row])
		t.check(int(s.civ_war.rows[cid].launch_tick) >= from + DAY, "%s: a whole day later" % how)

## Which part takes the whole paper with it.
func test_peace_bundles(t) -> void:
	var peace := [Diplo.PEACE, 0, 0, -1]
	var ally := [Diplo.ALLY, 0, 0, -1]
	var pay := [Diplo.TRIBUTE, 0, 5, 0]
	var get := [Diplo.TRIBUTE, 1, 5, 0]
	var duty := [Diplo.TARIFF, 0, 0, -1]
	var cheap := [Diplo.TRADE, 1, 10, -1]
	var map := [Diplo.MAP, 1, 0, -1]
	for e in [[[peace, pay], 1, true, true], [[peace, pay], 0, false, true], [[ally, pay], 1, true, true], [[pay, cheap], 0, true, false],
			[[pay, cheap], 1, false, false], [[peace, get], 0, true, true], [[peace, get], 1, false, false], [[peace, duty], 1, true, true],
			[[pay, duty], 0, false, false], [[pay, map], 0, false, false], [[peace, ally], 1, false, false], [[pay], 0, true, false], [[peace, pay], -1, true, true]]:
		var d := {"terms": e[0]}
		t.check(Diplo.breaks_all(d, e[1]) == e[2] and Diplo.ends_peace(d, e[1]) == e[3], "%s part %d" % [e[0], e[1]])

## The desk says it before the button is pressed a second time, and the real button does what it said.
func scene_test_peace_broken_price_desk(t) -> void:
	var b := _bought(t, [[Diplo.PEACE, 0, 0, -1], [Diplo.TRIBUTE, 0, 5, Diplo.PAY.find("coal")]])
	var s = b[0]
	if s == null:
		return
	var cid: int = b[1]
	var d: Dictionary = b[2]
	var c := TD._solo(t, s)
	TD._show(t, c, cid)
	c.tick()
	var term = func(): return c.find("Term_1", c.card(int(d.id)))
	var cost: int = s.diplo.break_cost(s, d)
	t.check(c.text("TermCost", term.call()) == "costs %d" % cost, "the part shows the whole price: '%s'" % c.text("TermCost", term.call()))
	TD._press(t, c, "BreakTerm", term.call())
	c.tick()
	var said := c.text("Cost", c.card(int(d.id)))
	t.check(said.contains("breaks all of it") and said.contains(" %d standing" % cost) and said.contains("ends the peace"), "said first: '%s'" % said)
	t.check(String(d.state) == "signed", "nothing is broken yet")
	var st := Diplo.standing_of(s, cid, 0)
	TD._press(t, c, "BreakTerm", term.call())
	c.tick()
	t.check(String(d.state) == "broken" and not s.diplo.at_peace(cid, 0), "broken whole: %s" % d)
	t.check(Diplo.standing_of(s, cid, 0) == maxi(-100, st - cost), "for what it said: %d - %d = %d" % [st, cost, Diplo.standing_of(s, cid, 0)])
	TD._same(t, s, c, "after the break")
	c.host.queue_free()

## Every store is full to the brim with one good.
static func _full(s) -> void:
	var col = s.colony
	col.stock[int(Defs.Res.PLANKS)] += col.room_for(int(Defs.Res.PLANKS))
	col.stock[int(Defs.Res.FOOD)] += col.room_for(int(Defs.Res.FOOD))

## Stolen goods and full stores: nothing vanishes, and the news gives the real number.
func test_peace_loot_full_stores(t) -> void:
	var logs := int(Defs.Res.LOGS)
	var food := int(Defs.Res.FOOD)
	for how in ["some fall", "all fall", "never room"]:
		var w := TW._here(t)
		var s = w[0]
		if s == null or TW._state(s, w[1]) != St.HERE:
			return
		var r: Dictionary = s.civ_war.rows[w[1]]
		_full(s)
		t.check(s.colony.room_for(food) == 0 and s.colony.room_for(logs) == 0, "%s: no room" % how)
		r.loot = [logs, 25, food, 30]
		var ground: int = s.colony.ground.units
		var had := int(s.colony.stock[food])
		if how == "some fall":
			s.civ_war._drop_loot(s, r, 10, Vector2i(int(r.ex), int(r.ey)))
			t.check(s.colony.ground.units == ground + 25 and r.loot == [food, 30], "%s: logs on the ground, food in the bags: %s" % [how, r.loot])
			t.check(TW._news(s, "stolen goods back") == 0 and TW._news(s, "25 stolen goods lie on the ground") == 1, "%s: the news says so" % how)
			s.civ_war._drop_loot(s, r, 10, Vector2i(int(r.ex), int(r.ey)))
			t.check(r.loot == [food, 30] and TW._news(s, "stolen goods") == 1, "%s: said once" % how)
			s.colony.stock[food] = had - 12
			s.civ_war._drop_loot(s, r, 10, Vector2i(int(r.ex), int(r.ey)))
			t.check(int(s.colony.stock[food]) == had and r.loot == [food, 18] and TW._news(s, "got 12 stolen goods back") == 1, "%s: as much as fits: %s" % [how, r.loot])
			continue
		s.civ_war._remove(s, r)
		s.civ_war.step(s)
		t.check(TW._state(s, w[1]) == St.REST and r.loot == [food, 30] and s.colony.ground.units == ground + 25, "%s: %s" % [how, r.loot])
		t.check(TW._news(s, "30 stolen goods wait in the bags") == 1 and TW._news(s, "stolen goods back") == 0, "%s: the news says so" % how)
		var b := CivWar.new()
		b.bind(s.civs, s.difficulty)
		b.from_dict(JSON.parse_string(JSON.stringify(s.civ_war.to_dict())))
		t.check(b.canonical() == s.civ_war.canonical(), "%s: saved" % how)
		if how == "all fall":
			s.colony.stock[food] = had - 100
			s.civ_war.step(s)
			t.check(int(s.colony.stock[food]) == had - 70 and r.loot.is_empty() and TW._news(s, "got 30 stolen goods back") == 1, "%s: in as soon as there is room" % how)
		else:
			s.tick += CivWar.REST_DAYS * DAY
			s.civ_war._row_step(s, r, s.tick)
			t.check(r.loot.is_empty() and TW._news(s, "30 stolen goods spoiled") == 1 and int(s.colony.stock[food]) == had, "%s: told what is lost" % how)

## The same for a civ that falls while its soldiers are at your town.
func test_peace_fallen_civ_full_stores(t) -> void:
	var w := TW._here(t)
	var s = w[0]
	if s == null or TW._state(s, w[1]) != St.HERE:
		return
	_full(s)
	s.civ_war.rows[w[1]].loot = [int(Defs.Res.LOGS), 25, int(Defs.Res.FOOD), 7]
	s.civs.life._collapse(s.civs.life.civ[w[1]], s.tick)
	s.civ_war.step(s)
	t.check(TW._news(s, "left 25 stolen goods behind") == 1 and TW._news(s, "kept 7 stolen goods") == 1, "each by its real number")

## One player's war does not tire the civ in the other's: each war has its own count, also in a save.
func test_peace_two_wars_own_count(t) -> void:
	var w := _two_wars(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	s.civs.life.civ[cid].ad = 45000                                        # too few to send anybody: it waits, aimed at one of them
	TW._go(t, s, s.tick + 600)
	var war = s.civ_war
	var r: Dictionary = war.rows[cid]
	var a := int(r.pid)
	var b := 1 - a
	r.weary = 90
	r.out = 20
	r.lost = 15
	t.check(war.toll(cid, a) == [90, 20, 15] and war.toll(cid, b) == [0, 0, 0], "b's war has cost nothing")
	t.check(war.war_day(cid, b) == CivWar.WEARY_DAY and war.war_day(cid, a) == 90 + CivWar.WEARY_DAY, "a day at war tires each by itself")
	var need_b: int = s.diplo.war_need(s, cid, b, s.diplo.rows[cid * 8 + b])
	war._turn_to(s, r, b)
	t.check(int(r.pid) == b and [int(r.weary), int(r.out), int(r.lost)] == [CivWar.WEARY_DAY, 0, 0], "the row turns: %s" % r)
	t.check(war.toll(cid, a) == [94, 20, 15], "a's war kept its count: %s" % [war.toll(cid, a)])
	t.check(s.diplo.war_need(s, cid, b, s.diplo.rows[cid * 8 + b]) == need_b, "peace costs b the same whoever the row names")
	var q := CivWar.new()
	q.bind(s.civs, s.difficulty)
	q.from_dict(JSON.parse_string(JSON.stringify(war.to_dict())))
	t.check(q.canonical() == war.canonical() and q.toll(cid, a) == [94, 20, 15], "saved: %s" % [q.tolls])
	var old: Dictionary = war.to_dict()
	old.erase("tolls")
	q.from_dict(old)
	t.check(q.toll(cid, b) == war.toll(cid, b) and q.toll(cid, a) == [0, 0, 0] and not q.to_dict().has("tolls"), "an old save: the player the row names keeps it")
	war._turn_to(s, r, a)
	t.check(war.toll(cid, a) == [94, 20, 15] and war.tolls.size() == 1, "and back")
	s.diplo.rows[cid * 8 + b][Diplo.WAR] = 0
	s.diplo.rows[cid * 8 + b][Diplo.GRUDGE] = 0
	s.tick = (s.tick / 300 + 1) * 300
	war._scan(s, s.tick)
	t.check(war.tolls.is_empty(), "a war that is over leaves nothing: %s" % war.tolls)

## A civ that arms while a paper lies on the desk writes its demand as soon as the desk is clear, once.
func test_peace_demand_after_another_paper(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	TW._anger(s, cid)
	var d: Dictionary = s.diplo._write(cid, 0, 1, "offered", s.tick, s.tick + 6 * DAY, [[Diplo.TRADE, 0, 10, -1]], 10, 0, "", {})
	s.diplo._after(s, s.tick)
	t.check(TW._go(t, s, s.tick + 3 * DAY, cid, St.MUSTER), "arms")
	TW._go(t, s, s.tick + 600)
	t.check(s.civ_war.demand_of(s, cid, 0).is_empty() and String(d.state) == "offered", "one paper at a time")
	s.diplo.apply(s, 0, Commands.diplo_decline(s.tick, int(d.id)))
	TW._go(t, s, s.tick + 60)
	var n: Dictionary = s.civ_war.demand_of(s, cid, 0)
	t.check(not n.is_empty() and int(n.get("at", 0)) == int(s.civ_war.rows[cid].launch_tick) and TW._news(s, " demands: ") == 1, "the demand is there: %s" % n)
	if n.is_empty():
		return
	s.diplo.apply(s, 0, Commands.diplo_decline(s.tick, int(n.id)))
	TW._go(t, s, s.tick + 600)
	t.check(s.diplo.open_paper(cid, 0).is_empty() and TW._news(s, " demands: ") == 1, "turned down: not asked again")
