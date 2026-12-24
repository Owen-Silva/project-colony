extends RefCounted
## sim/civs/diplo.gd (lane civs-c1): agreements between a player and the planet's own civilizations. Most tests move the
## clock from one diplomacy event to the next (_run) and leave the rest of the sim still; the save and wiring tests step
## the whole sim.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const CW = preload("res://ui/diplo/civ_words.gd")
const Trade = preload("res://sim/trade.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const TL = preload("res://tests/test_letters.gd")
const Raids = preload("res://sim/army/raids.gd")
const DAY := Defs.DAY_TICKS

static func _world(seed := 77):
	var s = Sim.new()
	s.new_game(seed)
	for cid in s.civs.civ_ids():
		s.players[0].trade.meet(s, cid, "test")
	return s

static func _do(s, by: int, c: Dictionary) -> void:
	c["by"] = by
	c["tick"] = s.tick
	s.enqueue_net(c)
	s.apply_due()

## To tick `until`, diplomacy only.
static func _run(s, until: int) -> void:
	while s.diplo.next_due <= until:
		s.tick = maxi(s.tick, s.diplo.next_due)
		s.diplo.step(s)
	s.tick = until

## The pair's row with a set standing (made as the first command would).
static func _at(s, cid: int, st: int, pid := 0) -> Array:
	if s.diplo == null:
		s.diplo = Diplo.new()
	s.diplo.opened |= 1 << pid
	var w: Array = s.diplo._row(s, cid, pid)
	w[Diplo.ST] = st
	s.diplo._after(s, s.tick)
	return w

## A paper the civ wrote, accepted by the player with a real command. Returns it signed.
static func _signed(s, cid: int, terms: Array, days := 0, renew := 0, pid := 0) -> Dictionary:
	if s.diplo == null:
		_at(s, cid, 0, pid)
	var ts: Array = []
	for e in terms:
		ts.append(Diplo._read_term(e))
	var d: Dictionary = s.diplo._write(cid, pid, 1, "offered", s.tick, s.tick + 3 * DAY, ts, days, renew, "", {})
	_do(s, pid, Commands.diplo_accept(s.tick, int(d.id)))
	return d

static func _offer(s, cid: int, terms: Array, days := 0, renew := 0, pid := 0) -> Dictionary:
	_do(s, pid, Commands.diplo_offer(s.tick, cid, terms, days, renew))
	return s.diplo.open_paper(cid, pid) if s.diplo != null else {}

static func _news(s, words: String, pid := 0) -> int:
	return s.players[pid].trade.news.filter(func(e): return String(e.text).contains(words)).size()

static func _easy(s, temper := 0) -> int:
	for cid in s.civs.civ_ids():
		if Diplo.temper(s, cid) == temper:
			return cid
	return int(s.civs.civ_ids()[0])

func test_diplo_wire(t) -> void:
	var ok := Commands.diplo_offer(5, 1, [{"k": "trade", "s": 1, "n": 10}], 20, 1)
	t.check(Diplo.read(ok).get("civ") == 1, "a good offer reads")
	for bad in [{"op": "x"}, {"op": "offer", "civ": 1}, {"op": "offer", "civ": -1, "terms": ok.terms},
			{"op": "offer", "civ": 1, "terms": []}, {"op": "offer", "civ": 1, "terms": [5]},
			{"op": "offer", "civ": 1, "terms": [{"k": "trade", "s": 1, "n": 26}]},
			{"op": "offer", "civ": 1, "terms": [{"k": "trade", "s": 2, "n": 10}]},
			{"op": "offer", "civ": 1, "terms": [{"k": "tribute", "s": 0, "n": 5, "res": "planks"}]},
			{"op": "offer", "civ": 1, "terms": ok.terms, "days": 121}, {"op": "offer", "civ": 1, "terms": ok.terms, "days": 1.5},
			{"op": "accept"}, {"op": "accept", "id": "1"}, {"op": "break", "id": 1, "term": 6}, {"op": 7}]:
		t.check(Diplo.read(bad).is_empty(), "refused: %s" % [bad])
	t.check(Commands.scope_of("diplo") == Commands.PLAYER, "PLAYER scope")
	var s = Sim.new()
	s.new_game(77)
	var before: int = s.state_hash()
	var cid: int = s.civs.civ_ids()[0]
	var nm: String = Trade.civ_name(s, cid)
	s.events.clear()
	if not s.players[0].trade.is_met(cid):
		_do(s, 0, Commands.diplo_offer(0, cid, ok.terms, 20))
		t.check(s.diplo == null or not s.diplo.has_state(), "an offer to a civ you have not met leaves nothing")
		t.check(not str(s.events).contains(nm), "and does not name it: %s" % [s.events])
		t.check(not s.to_dict().has("diplo") and s.state_hash() == before, "no key, same hash")
		t.check(s.diplo.summary(s, cid, 0).is_empty(), "no summary of an unmet civ")

func test_diplo_gate(t) -> void:
	var g = Lockstep.new()
	var c := Commands.diplo_offer(5, 1, [{"k": "peace"}], 20)
	c["junk"] = "x"
	var n := 0
	for i in 40:
		var r: Dictionary = g.diplo_gate(1, c, 100)
		n += 0 if r.is_empty() else 1
		t.check(r.is_empty() or not r.has("junk"), "known keys only")
	t.check(n >= 1 and n < 40, "offers are rate limited (%d of 40)" % n)
	t.check(not g.diplo_gate(1, Commands.diplo_decline(5, 3), 100).is_empty(), "answers pass free")
	t.check(g.diplo_gate(-1, c, 100).is_empty(), "no pid, no command")

func test_diplo_offer_signed_and_ends(t) -> void:
	var s = _world()
	var cid := _easy(s)
	_at(s, cid, 45)
	var d := _offer(s, cid, [{"k": "peace"}], 20)
	t.check(String(d.get("state", "")) == "waiting", "the offer waits")
	var made: int = s.tick
	_run(s, made + Diplo.ANSWER_TICKS - 1)
	t.check(String(d.state) == "waiting", "no answer early")
	_run(s, made + Diplo.ANSWER_TICKS)
	t.check(String(d.state) == "signed" and String(d.why) == "ok", "signed: %s %s" % [d.state, d.why])
	t.check(int(d.until) == made + Diplo.ANSWER_TICKS + 20 * DAY, "ends 20 days later")
	t.check(s.diplo.at_peace(cid, 0) and _news(s, "signed an agreement") == 1, "in force, in the news")
	_run(s, int(d.until) - 2 * DAY - 1)
	t.check(_news(s, "ends in 2 days") == 0, "no early warning")
	_run(s, int(d.until) - 1)
	t.check(_news(s, "ends in 2 days") == 1 and s.diplo.at_peace(cid, 0), "told once, still in force")
	_run(s, int(d.until))
	t.check(String(d.state) == "ended" and not s.diplo.at_peace(cid, 0), "over on its date")
	t.check(int(s.diplo.rows[cid * 8][Diplo.GRUDGE]) == 0, "an end date costs nothing")

func test_diplo_renewal(t) -> void:
	var s = _world()
	var cid := _easy(s)
	_at(s, cid, 45)
	var d := _signed(s, cid, [{"k": "peace"}], 10, 1)
	var u := int(d.until)
	_run(s, u - 1)
	_at(s, cid, 45)
	_run(s, u)
	t.check(String(d.state) == "signed" and int(d.until) == u + 10 * DAY and _news(s, "renewed") == 1, "renewed for 10 more days")
	_do(s, 0, Commands.diplo_decline(s.tick, int(d.id)))
	t.check(String(d.state) == "signed" and int(d.renew) == 0, "decline on a signed one stops the renewal only")
	_run(s, u + 10 * DAY)
	t.check(String(d.state) == "ended", "then it ends")
	var e := _signed(s, cid, [{"k": "peace"}], 10, 1)
	_run(s, int(e.until) - 1)
	_at(s, cid, -50)
	_run(s, int(e.until))
	t.check(String(e.state) == "ended" and _news(s, "did not renew") == 1, "a civ that lost its trust does not renew")

func test_diplo_trade_terms(t) -> void:
	var s = _world()
	var cid: int = s.civs.civ_ids()[0]
	var other: int = s.civs.civ_ids()[1]
	t.check(Trade._adj(200, 80) == 160 and Trade._adj(1, 40) == 1, "price arithmetic")
	_signed(s, cid, [{"k": "trade", "s": 1, "n": 20}, {"k": "trade", "s": 0, "n": 5}], 20)
	t.check(s.diplo.price_pct(cid, 0) == [85, 115], "their goods 20-5 cheaper, yours better paid: %s" % [s.diplo.price_pct(cid, 0)])
	t.check(s.diplo.price_pct(other, 0) == [100, 100], "nobody else's prices move")
	_signed(s, cid, [{"k": "tariff", "s": 1, "n": 10}, {"k": "tariff", "s": 0, "n": 10}], 20)
	t.check(s.diplo.price_pct(cid, 0) == [75, 105], "duties on both sides: %s" % [s.diplo.price_pct(cid, 0)])
	var tr = s.players[0].trade
	s.colony.deposit_goods(Defs.Res.LOGS, 200)
	var a: Dictionary = tr.plan(s, cid, s.tick)
	var dip = s.diplo
	s.diplo = null
	var b: Dictionary = tr.plan(s, cid, s.tick)
	s.diplo = dip
	t.check(int(a.give_cents) >= int(b.give_cents), "your goods are worth more: %d, before %d" % [a.give_cents, b.give_cents])
	_signed(s, cid, [{"k": "embargo", "s": 0, "n": other}, {"k": "embargo", "s": 1, "n": other}], 5)
	t.check(s.diplo.barred(other, 0) and not s.diplo.barred(cid, 0), "you stopped trading with the other one")
	t.check(not bool(tr.plan(s, other, s.tick).ok) and (tr.plan(s, other, s.tick).load as Dictionary).is_empty(), "no caravan from it")
	t.check(s.civs.life.bans.has(cid * 64 + other) and s.civs.life.bans.has(other * 64 + cid), "and they two don't trade")
	_run(s, s.tick + 5 * DAY)
	t.check(not s.diplo.barred(other, 0) and s.civs.life.bans.is_empty(), "until the end date")

func test_diplo_maps(t) -> void:
	var s = _world()
	var cid: int = s.civs.civ_ids()[0]
	var ex = s.players[0].explore
	var land: Array = s.civs.civs[cid].territory
	var n0: int = ex.masks.size()
	var once := _signed(s, cid, [{"k": "map", "s": 1, "n": 0}])
	t.check(ex.masks.size() > n0 and ex.is_explored(int(land[0]), int(land[1])), "their land is on your map")
	t.check(String(once.state) == "done", "a single copy is done at once")
	var n1: int = hash(ex.masks)
	_run(s, s.tick + 3 * DAY)
	t.check(hash(ex.masks) == n1, "one copy does not grow")
	var on := _signed(s, cid, [{"k": "map", "s": 1, "n": 1}], 5)
	_run(s, int(on.until) - 1)
	var n2: int = hash(ex.masks)
	t.check(n2 != n1, "an ongoing share grows")
	_run(s, int(on.until) + 5 * DAY)
	t.check(hash(ex.masks) == n2, "and stops at its end date")

func test_diplo_counters(t) -> void:
	var s = _world()
	var cid := _easy(s, 1)
	_at(s, cid, 30)
	var j: Dictionary = s.diplo.judge(s, cid, 0, [[Diplo.ALLY, 0, 0, -1], [Diplo.TRADE, 1, 5, -1]], 20, 0)
	t.check(j.act == "counter" and j.why == "trust" and j.terms.size() == 1, "a term removed: %s" % [j])
	j = s.diplo.judge(s, cid, 0, [[Diplo.PEACE, 0, 0, -1]], 0, 0)
	t.check(j.act == "counter" and j.why == "long" and int(j.days) == 60, "a shorter end date: %s" % [j])
	j = s.diplo.judge(s, cid, 0, [[Diplo.TRADE, 1, 25, -1]], 20, 0)
	t.check(j.act == "counter" and j.why == "more", "more asked: %s" % [j])
	t.check(s.diplo._worth(s, cid, 0, j.terms, s.diplo.rows[cid * 8]) >= 2 - 30 / 4, "and that would be worth it")
	t.check(s.diplo.judge(s, cid, 0, j.terms, 20, 1).act == "sign", "its own counter is one it would sign")
	t.check(s.diplo.judge(s, cid, 0, [[Diplo.TRADE, 1, 25, -1]], 20, Diplo.MAX_ROUNDS).act == "decline", "no endless haggling")
	t.check(s.diplo.judge(s, cid, 0, [[Diplo.ALLY, 0, 0, -1]], 0, 0).act == "decline", "nothing left = declined")
	var d := _offer(s, cid, [{"k": "trade", "s": 1, "n": 25}], 20)
	_run(s, int(d.at))
	var c: Dictionary = s.diplo.open_paper(cid, 0)
	t.check(String(d.state) == "countered" and int(d.next) == int(c.id) and int(c.prev) == int(d.id), "the thread is linked")
	t.check(String(c.state) == "offered" and int(c.by) == 1 and int(c.round) == 1, "their paper waits for you")
	_do(s, 0, Commands.diplo_counter(s.tick, int(c.id), [{"k": "trade", "s": 1, "n": 5}], 20))
	var e: Dictionary = s.diplo.open_paper(cid, 0)
	t.check(int(e.prev) == int(c.id) and String(e.state) == "waiting" and int(e.round) == 1, "you can counter back")
	_run(s, int(e.at))
	t.check(String(e.state) == "signed", "5%% suits them: %s %s" % [e.state, e.why])
	_at(s, cid, -45)
	t.check(s.diplo.judge(s, cid, 0, [[Diplo.TRADE, 0, 25, -1]], 5, 0).why == "anger", "too angry to talk")

func test_diplo_break_cost(t) -> void:
	var s = _world()
	var cid := _easy(s, 2)
	var other := cid + 1 if s.civs.civs.has(cid + 1) else cid - 1
	_at(s, cid, 50)
	_at(s, other, 50)
	var size := clampi(75 + 25 * s.civs.life.pop_of(cid) / maxi(1, s.colony.population()), 75, 150)
	var d := _signed(s, cid, [{"k": "peace"}, {"k": "trade", "s": 1, "n": 5}], 20)
	var full: int = s.diplo.break_cost(s, d)
	t.check(full == 33 * 130 / 100 * size / 100, "peace 25 + trade 8, a proud civ, size %d%%: %d" % [size, full])
	t.check(s.diplo.break_cost(s, d, 1) == 8 * 130 / 100 * size / 100, "one term costs its own part")
	s.tick = int(d.start) + 10 * DAY
	t.check(s.diplo.break_cost(s, d) == full * 75 / 100, "half the time left: three quarters (%d of %d)" % [s.diplo.break_cost(s, d), full])
	s.tick = int(d.start)
	var st := int(s.diplo.rows[cid * 8][Diplo.ST])
	var shown := CW.cost_text(s, d)
	_do(s, 0, Commands.diplo_break(s.tick, int(d.id)))
	var w: Array = s.diplo.rows[cid * 8]
	t.check(shown.contains(" %d standing" % (st - int(w[Diplo.ST]))), "breaking both costs what was shown: " + shown)
	t.check(String(d.state) == "broken" and int(w[Diplo.ST]) == st - full and int(w[Diplo.GRUDGE]) == full, "standing %d -> %d" % [st, w[Diplo.ST]])
	t.check(int(s.diplo.rows[other * 8][Diplo.ST]) == 50 - full / 4, "others hear of it")
	t.check(int(w[Diplo.EMB]) == 1 and s.diplo.barred(cid, 0) and s.diplo.duty_of(cid, 0) == mini(40, full), "duty and embargo")
	t.check(_news(s, "You broke your agreement") == 1 and _news(s, "stopped trading") == 1, "both in the news")
	_run(s, s.tick + (full - Diplo.EMBARGO_OFF + 1) * DAY)
	t.check(not s.diplo.barred(cid, 0) and _news(s, "trades with you again") == 1, "it fades")

func test_diplo_war(t) -> void:
	var s = _world()
	var cid := _easy(s, 2)
	_at(s, cid, 20)
	var f := AD.Faction.CIV_FIRST + cid
	t.check(not s.diplo.war(0, f), "peace at the start")
	_run(s, s.tick + 40 * DAY)
	t.check(s.diplo.wars == 0 and int(s.diplo.rows[cid * 8][Diplo.GRUDGE]) == 0, "no grudge without a broken word")
	for i in 3:
		var d := _signed(s, cid, [{"k": "ally"}], 0)
		_do(s, 0, Commands.diplo_break(s.tick, int(d.id)))
	var w: Array = s.diplo.rows[cid * 8]
	t.check(int(w[Diplo.GRUDGE]) >= Diplo.WAR_AT and s.diplo.wars == 0, "deep grudge %d, not war yet" % w[Diplo.GRUDGE])
	var t0: int = s.tick
	_run(s, t0 + DAY)
	t.check(int(w[Diplo.WARN]) > 0 and s.diplo.wars == 0 and _news(s, "warns you") == 1, "a warning first")
	var at := int(w[Diplo.WARN])
	_run(s, at + DAY - 1)
	t.check(s.diplo.wars == 0, "a whole day of warning")
	_run(s, at + DAY)
	t.check(s.diplo.war(0, f) and s.diplo.war(f, 0) and not s.diplo.war(0, f + 1), "then war, this pair only")
	t.check(_news(s, "declared war") == 1 and s.diplo.barred(cid, 0), "news, and no trade")
	s._rel_sync()
	var n := AD.FACTION_MAX
	t.check(s.army.HOS[f] == 1 and s.army.HOS[f * n] == 1 and s.army.HOS[f + 1] == 0, "the army tables know")
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "saves at war")
	t.check(q.diplo.war(0, f) and q.army.HOS[f] == 1 and q.state_hash() == s.state_hash(), "a loaded war is the same")
	t.check(s.diplo.judge(s, cid, 0, [[Diplo.TRADE, 0, 25, -1]], 5, 0).why == "war", "only peace is on the table")
	var j: Dictionary = s.diplo.judge(s, cid, 0, [[Diplo.PEACE, 0, 0, -1]], 10, 0)
	t.check(j.act == "counter" and j.why == "more" and j.terms.any(func(q): return q[0] == Diplo.TRIBUTE and q[1] == 0),
		"and it has a price: %s at %d" % [j, s.diplo.standing(cid, 0)])
	_signed(s, cid, [{"k": "peace"}], 0)
	s._rel_sync()
	t.check(not s.diplo.war(0, f) and s.army.HOS[f] == 0 and _news(s, "is over") == 1, "peace ends it")

func test_diplo_tribute(t) -> void:
	var s = _world()
	var cid: int = s.civs.civ_ids()[0]
	var col = s.colony
	var r: int = Defs.Res.FOOD
	col.withdraw(r, int(col.stock[r]))
	col.deposit_goods(r, 30)
	var have := int(col.stock[r])
	var c = s.civs.life.civ[cid]
	var pool := int(c.food)
	var d := _signed(s, cid, [{"k": "tribute", "s": 0, "n": 20, "res": "food"}, {"k": "peace"}], 20)
	_run(s, s.tick + DAY)
	t.check(int(col.stock[r]) == have - 20 and int(c.food) == pool + Trade.pm_of(r, 20), "20 food moved: %d of %d" % [col.stock[r], have])
	_run(s, s.tick + DAY)
	t.check(_news(s, "could not pay") == 1 and d.terms.size() == 2, "one miss is a warning")
	_run(s, s.tick + DAY)
	t.check(String(d.state) == "broken" and _news(s, "did not pay") == 1, "two break the paper: the tribute was the price of the peace")
	t.check(int(s.diplo.rows[cid * 8][Diplo.GRUDGE]) > 0 and not s.diplo.at_peace(cid, 0), "and the peace is over")

func test_diplo_civ_writes_first(t) -> void:
	var s = _world()
	var cid: int = s.civs.civ_ids()[0]
	var w := _at(s, cid, 40)
	_run(s, s.tick + 5 * DAY)
	t.check(s.diplo.open_paper(cid, 0).is_empty(), "not at once")
	w[Diplo.ST] = 40
	_run(s, s.tick + 2 * DAY)
	var d: Dictionary = s.diplo.open_paper(cid, 0)
	t.check(not d.is_empty() and int(d.by) == 1 and _news(s, "sends you an offer") >= 1, "a friendly civ writes")
	if d.is_empty():
		return
	_run(s, int(d.at))
	t.check(String(d.state) == "lapsed", "and its offer runs out")

func test_diplo_two_players(t) -> void:
	var s = TL._duo(t, 77, false)
	if s == null:
		return
	var cid: int = s.civs.civ_ids()[0]
	for p in s.players:
		p.trade.meet(s, cid, "test")
	_at(s, cid, 45, 0)
	_at(s, cid, 45, 1)
	var a := _signed(s, cid, [{"k": "peace"}], 20, 0, 0)
	var b := _signed(s, cid, [{"k": "peace"}], 20, 0, 1)
	_do(s, 1, Commands.diplo_break(s.tick, int(a.id)))
	t.check(String(a.state) == "signed", "nobody breaks another's agreement")
	_do(s, 0, Commands.diplo_break(s.tick, int(a.id)))
	t.check(String(a.state) == "broken" and String(b.state) == "signed", "0's is broken, 1's holds")
	t.check(s.diplo.standing(cid, 0) < s.diplo.standing(cid, 1), "standing %d and %d" % [s.diplo.standing(cid, 0), s.diplo.standing(cid, 1)])
	t.check(s.diplo.barred(cid, 0) and not s.diplo.barred(cid, 1), "only 0 is shut out")
	t.check(_news(s, "You broke", 1) == 0, "1 reads nothing of it")
	s.diplo.on_restart(s, 0)
	t.check(s.diplo.papers_of(0).is_empty() and s.diplo.papers_of(1).size() == 1 and not s.diplo.rows.has(cid * 8), "a restart clears 0 only")

## join-3: a war that starts at the end of a tick is in the army tables before the next one (a hero acts before that
## tick's own sync), so a joiner who loads right there has the same tables as the host.
func test_diplo_war_tables_same_tick(t) -> void:
	var s = _world()
	s.tick = Raids.PROTECTION_TICKS      # (a new colony's shield keeps it out of its wars: the next test)
	var cid := _easy(s, 2)
	_at(s, cid, 20)
	for i in 3:
		var d := _signed(s, cid, [{"k": "ally"}], 0)
		_do(s, 0, Commands.diplo_break(s.tick, int(d.id)))
	var w: Array = s.diplo.rows[cid * 8]
	_run(s, s.tick + DAY)
	_run(s, int(w[Diplo.WARN]) + DAY - 1)
	t.check(s.diplo.wars == 0, "the last tick of the warning")
	for i in 3:
		if s.diplo.wars == 0:
			s.step()
	var f := AD.Faction.CIV_FIRST + cid
	t.check(s.diplo.war(0, f), "a real step declared the war")
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "loads")
	t.check(s.army.HOS[f] == 1, "the army knows of the war at once")
	t.check(q.army.HOS == s.army.HOS and q.army.HOSM == s.army.HOSM, "the same tables at once")

## A war that starts under a new colony's shield counts from the tick the shield ends. Who loads at any tick round both has the
## host's tables.
func test_diplo_war_tables_shield_ends(t) -> void:
	var s = _world()
	var cid := _easy(s, 2)
	_at(s, cid, 20)
	var f := AD.Faction.CIV_FIRST + cid
	for i in 3:
		var d := _signed(s, cid, [{"k": "ally"}], 0)
		_do(s, 0, Commands.diplo_break(s.tick, int(d.id)))
	_run(s, s.tick + DAY)                # (the warning comes with the civ's next day, the war a day after it)
	var warn := int(s.diplo.rows[cid * 8][Diplo.WARN])
	t.check(warn > 0 and s.diplo.wars == 0, "warned at %d" % warn)
	_run(s, warn + DAY - 1)
	for i in 3:
		_step_and_join(t, s)
	t.check(s.diplo.war(0, f), "war (tick %d, warned at %d)" % [s.tick, warn])
	t.check(s.raids.colony_shielded(0, s.tick), "still shielded at %d" % s.tick)
	t.check(s.army.HOS[f] == 0, "the army is out of it")
	t.check(s.tick <= Raids.PROTECTION_TICKS - 3, "some of the shield is left at %d" % s.tick)
	_run(s, Raids.PROTECTION_TICKS - 3)
	for i in 6:
		_step_and_join(t, s)
		t.check(s.army.HOS[f] == int(s.tick >= Raids.PROTECTION_TICKS), "tick %d: in the war is %d" % [s.tick, s.army.HOS[f]])
	t.check(s.diplo.war(0, f), "the same war, nobody declared it again")

static func _step_and_join(t, s) -> void:
	s.step()
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "loads")
	t.check(q.army.HOS == s.army.HOS and q.army.HOSM == s.army.HOSM, "tick %d: the same tables" % s.tick)

## join-3: the only player with dealings starts over, then somebody joins. The next paper has the same number on both.
func test_diplo_save_after_restart(t) -> void:
	var s = _world()
	var cid: int = s.civs.civ_ids()[0]
	_signed(s, cid, [{"k": "peace"}])
	s.diplo.on_restart(s, 0)
	t.check(s.diplo.papers.is_empty() and s.diplo.rows.is_empty() and s.diplo.opened == 0, "nothing left but the count")
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "loads")
	t.check(q.state_hash() == s.state_hash(), "same hash")
	t.check(q.diplo != null and q.diplo.next_id == s.diplo.next_id, "the count of papers is kept")
	var a := _signed(s, cid, [{"k": "peace"}])
	var b := _signed(q, cid, [{"k": "peace"}])
	t.check(int(a.id) == int(b.id), "paper %d and %d" % [int(a.id), int(b.id)])
	t.check(q.state_hash() == s.state_hash(), "same hash after the next paper")

func test_diplo_save_mid_agreement(t) -> void:
	var s = _world()
	var ids: Array = s.civs.civ_ids()
	_signed(s, ids[0], [{"k": "map", "s": 1, "n": 1}, {"k": "embargo", "s": 1, "n": ids[1]}, {"k": "trade", "s": 1, "n": 10}], 9, 1)
	_signed(s, ids[1], [{"k": "peace"}])
	_at(s, ids[2], 30)
	_offer(s, ids[2], [{"k": "trade", "s": 1, "n": 25}], 0)
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "loads")
	t.check(q.diplo != null and q.state_hash() == s.state_hash(), "same hash")
	t.check(q.diplo.next_due == s.diplo.next_due and q.diplo.canonical() == s.diplo.canonical(), "same clock")
	t.check(q.civs.life.bans == s.civs.life.bans and not q.civs.life.bans.is_empty(), "the embargo is in the civs' trade again")
	while s.tick < Diplo.ANSWER_TICKS + 1500:      # real steps: the answer and a civ day come from sim.step
		s.step()
		q.step()
		if s.tick % 500 == 0 and s.state_hash() != q.state_hash():
			t.check(false, "apart at %d" % s.tick)
			return
	t.check(s.diplo.papers_of(0, "waiting").is_empty(), "sim.step answered the offer")
