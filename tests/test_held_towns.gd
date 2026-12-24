extends RefCounted
## A town you took and keep (lane war-l6, sim/civs/held_towns.gd): the choice, tax, unrest, the rising, giving it back.
## Worlds come from tests/test_civ_war.gd, the war and the soldiers from tests/test_town_fight.gd.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const Held = preload("res://sim/civs/held_towns.gd")
const Trade = preload("res://sim/trade.gd")
const Raids = preload("res://sim/army/raids.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const TF = preload("res://tests/test_town_fight.gd")
const TW = preload("res://tests/test_civ_war.gd")
const WF = preload("res://tests/test_war_fix.gd")
const DAY := Defs.DAY_TICKS

## At war with a civ whose town `v` (0 = its capital) just fell to 24 soldiers of player 0:
## [sim, civ, town, the squads, the middle of the town]. The fight itself is test_town_fight.gd's.
static func _fallen(t, v := 0) -> Array:
	var w := TF._siege(t) if v == 0 else _villages(t, v)
	var s = w[0]
	if s == null:
		return [null]
	var cid: int = w[1]
	var sid: int = s.civs.civs[cid].settlements[v]
	TF._level(s, Defs.Difficulty.HARD)
	var mid := TownFight._plaza_mid(s.civs.layout(sid))
	var mine := TF._troops(s, 24, mid[0], mid[1])
	TF._steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight")
		return [null]
	TF._defenders_gone(s, sid)
	s.town_fight.rows[sid].hold = TownFight.HOLD_TICKS - 60
	TF._steps(s, 90)
	t.check(int(s.town_fight.rows[sid].won) == 1 and s.held_towns.asks.has(sid), "it fell and he may choose")
	if not s.held_towns.asks.has(sid):
		return [null]
	return [s, cid, sid, mine, mid]

static var _seed := 0
## As TF._siege, against a civ in reach that has a village `v`.
static func _villages(t, v: int) -> Array:
	for seed in ([_seed] if _seed > 0 else [77, 4242, 9001, 5, 11, 12, 13, 21, 22, 23]):
		var s = Sim.new()
		s.new_game(seed)
		for cid in s.civs.civ_ids():
			if s.civs.civs[cid].settlements.size() <= v or not s.civs.life.alive(cid) or not s.civ_war._reachable(s, cid, 0) or s.civ_war._edge(s, cid, 0).x < 0:
				continue
			_seed = seed
			for c in s.civs.civ_ids():
				s.players[0].trade.meet(s, c, "test")
			s.tick = Raids.PROTECTION_TICKS + 5 * DAY
			s.civs.advance_to(s.tick, s.colony)
			s.raids.set_colony(0, s.colony.home.x, s.colony.home.y, 100, 0, 0, false)
			s.raids._next_event = 1 << 50
			TW._rich(s, cid)
			TF._war(s, cid)
			t.check(s.diplo.wars != 0, "at war")
			return [s, cid]
	t.check(false, "no civ with a village %d in reach" % v)
	return [null, -1]

static func _do(s, op: String, sid: int, v := 0, pid := 0) -> void:
	s.held_towns.apply(s, pid, Commands.held_town(s.tick, op, sid, v))

## The day of a held town goes by now, without the ticks between.
static func _day(s, sid: int, men := -1) -> void:
	var r: Dictionary = s.held_towns.rows[sid]
	s.held_towns._day(s, r, int(s.held_towns.guards(s)[sid]) if men < 0 else men, s.tick)

static func _host(s, cid: int) -> int:
	return int(s.civ_war.rows[cid].soldiers) if s.civ_war.rows.has(cid) else 0

static func _st(s, cid: int, pid := 0) -> int:
	return s.diplo.standing(cid, pid, s)

static func _sum(s, cid: int, k: String) -> int:
	var n := int(s.civs.life.civ[cid].get(k))
	for sid in s.held_towns.rows:
		if int(s.held_towns.rows[sid].civ) == cid:
			n += int(s.held_towns.rows[sid][k])
	return n

static func _same(t, s, what: String) -> Variant:
	var b = TF._copy(s)
	t.check(b.state_hash() == s.state_hash(), "%s: saved and loaded%s" % [what, TF._unlike(s, b)])
	for sid in s.civs.sets:
		if str(s.civs.settlement(sid)) != str(b.civs.settlement(sid)):
			t.check(false, "%s: %s reads the same: %s, not %s" % [what, sid, b.civs.settlement(sid), s.civs.settlement(sid)])
	return b

func test_nothing_held(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	t.check(not s.held_towns.has_state() and not s.to_dict().has("held_towns"), "a world without a held town saves nothing")
	t.check(Commands.SCOPE.get("held_town") == Commands.PLAYER, "his command alone")

func test_choice(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	var town: String = s.civs.sets[sid].name
	var a: Dictionary = s.held_towns.asks[sid]
	t.check(int(a.pid) == 0 and int(a.until) - s.tick > DAY - 120 and int(a.until) - s.tick <= DAY, "a day to choose")
	t.check(s.held_towns.keep_refusal(s, 0, sid) == "", "he may keep it: %s" % s.held_towns.keep_refusal(s, 0, sid))
	t.check(s.held_towns.keep_refusal(s, 1, sid) != "", "nobody else may")
	var h: int = s.state_hash()
	s.held_towns.apply(s, 0, {"op": "keep", "sid": 99999})
	s.held_towns.apply(s, 0, {"op": "nonsense", "sid": sid})
	_do(s, "tax", sid, 2)
	_do(s, "back", sid)
	t.check(s.state_hash() == h, "a refused command changes nothing")
	var b = _same(t, s, "the choice")
	# Loot and leave.
	var st := _st(b, cid)
	var others := {}
	for e in b.held_towns.word_cost(b, 0, cid, -Held.LOOT_HIT):
		others[e[0]] = e
	_do(b, "loot", sid)
	t.check(not b.held_towns.asks.has(sid) and b.town_fight.bags.size() == s.town_fight.bags.size(), "he goes with the loot")
	t.check(_st(b, cid) == maxi(-100, st - Held.LOOT_HIT), "it costs %d with them: %d, was %d" % [Held.LOOT_HIT, _st(b, cid), st])
	t.check(others.size() > 1, "others know him")
	for k in others:
		t.check(_st(b, k) == int(others[k][2]), "%d heard of it: %d, the paper said %s" % [k, _st(b, k), others[k]])
	# No answer is the same.
	b = TF._copy(s)
	b.held_towns.asks[sid].until = b.tick
	TF._steps(b, 30)
	t.check(not b.held_towns.has_state() and TW._news(b, "you robbed %s" % town) == 1, "no answer: he goes with the loot")
	# Peace ends it.
	b = TF._copy(s)
	b.diplo._row(b, cid, 0)[Diplo.WAR] = 0
	b.diplo._after(b, b.tick)
	t.check(b.held_towns.keep_refusal(b, 0, sid) != "", "not after peace")
	# Keep.
	st = _st(s, cid)
	var c = s.civs.life.civ[cid]
	var ppl: int = c.ch + c.ad + c.el
	s.enqueue(Commands.held_town(s.tick + 1, "keep", sid))
	TF._steps(s, 3)
	t.check(s.held_towns.rows.has(sid) and s.held_towns.asks.is_empty(), "it is his")
	if not s.held_towns.rows.has(sid):
		return
	var r: Dictionary = s.held_towns.rows[sid]
	t.check(not s.civs.civs[cid].settlements.has(sid) and s.civs.life.alive(cid), "the civ goes on without it")
	t.check(c.ch + c.ad + c.el + int(r.ch) + int(r.ad) + int(r.el) == ppl, "nobody is counted twice")
	t.check(_st(s, cid) == maxi(-100, st - Held.KEEP_HIT), "it costs %d, not the loot too: %d, was %d" % [Held.KEEP_HIT, _st(s, cid), st])
	t.check(s.town_fight.bags.is_empty() and not s.town_fight.fighting(sid), "the loot stays there")
	t.check(int(r.unrest) == Held.UNREST_START and int(r.tax) == Held.Tax.LIGHT, "%s" % r)
	var o: Dictionary = s.civs.settlement(sid)
	t.check(int(o.get("held", -1)) == 0 and int(o.pop) == Held.people(r) and not o.ruins, "%s" % o)
	_same(t, s, "kept")
	h = s.state_hash()
	s.held_towns.info(s, sid)
	s.civs.layout(sid)
	t.check(s.state_hash() == h, "looking changes nothing")

## The loot settles the choice: it comes home, or everybody who carried it dies.
func test_the_loot_settles_it(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	var town: String = s.civs.sets[sid].name
	t.check(int(s.held_towns.asks[sid].loot) == 1 and s.town_fight.bags.size() == 1, "there is loot: %s" % [s.town_fight.bags])
	if s.town_fight.bags.is_empty():
		return
	var st := _st(s, cid)
	var b = TF._copy(s)
	for u in b.town_fight.bags[0].us.duplicate():
		b.army.kill(u)
	TF._steps(b, 60)
	t.check(b.town_fight.bags.is_empty() and not b.held_towns.has_state(), "all dead: the choice is over")
	t.check(TW._news(b, "The loot from %s is lost" % town) == 1 and TW._news(b, "you robbed %s." % town) == 0, "he is told what happened, once")
	t.check(_st(b, cid) == maxi(-100, st - Held.LOOT_HIT), "and they know who came: %d, was %d" % [_st(b, cid), st])
	_same(t, b, "the loot is lost")
	# Home with a part of it.
	b = TF._copy(s)
	var bag: Dictionary = b.town_fight.bags[0]
	b.town_fight._unload(b, bag, b.players[0], [bag.us[0]])
	t.check(not bag.got.is_empty() and b.held_towns.keep_refusal(b, 0, sid) == "The loot has left %s. You can not keep the town any more." % town, "some is home: %s" % b.held_towns.keep_refusal(b, 0, sid))
	TF._steps(b, 60)
	t.check(not b.held_towns.has_state() and TW._news(b, "you robbed %s." % town) == 1 and TW._news(b, "is lost") == 0, "he has chosen to leave")

func test_capital(t) -> void:
	var w := _fallen(t, 0)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	var all: Array = s.civs.civs[cid].settlements.duplicate()
	var nm: String = s.civs.life.civ[cid].name
	var st := _st(s, cid)
	t.check(s.held_towns.keep_hit(sid) == Held.KEEP_CAPITAL_HIT, "a capital costs more")
	var others: Array = s.held_towns.word_cost(s, 0, cid, -Held.KEEP_CAPITAL_HIT)
	_do(s, "keep", sid)
	t.check(s.held_towns.towns_of(0).size() == all.size() and s.civs.civs[cid].settlements.is_empty(), "its villages come along")
	t.check(not s.civs.life.alive(cid), "the civ has lost")
	for e in others.slice(1):
		t.check(_st(s, e[0]) == int(e[2]), "%s heard" % [e])
	t.check(int(s.diplo._row(s, cid, 0)[Diplo.WAR]) == 0 and s.diplo.papers.filter(func(d): return int(d.civ) == cid and (Diplo.is_open(d) or String(d.state) == "signed")).is_empty(),
		"no war and no paper of theirs stays")
	t.check(st >= -100, "")
	var b = _same(t, s, "a kept capital")
	TF._steps(s, 60)
	TF._steps(b, 60)
	t.check(b.state_hash() == s.state_hash(), "and goes on the same%s" % TF._unlike(s, b))
	# The day step of the others goes on with a civ without a town.
	s.civs.advance_to(s.tick + 2 * DAY, s.colony)
	t.check(not s.civs.life.alive(cid), "it stays gone")
	# Given back: a small civ with the old name.
	var ppl := 0
	for q in all:
		ppl += Held.people(s.held_towns.rows[q])
	for q in all:
		_do(s, "back", q)
	t.check(s.civs.life.alive(cid) and s.civs.civs[cid].settlements == all and s.held_towns.rows.is_empty(), "%s is back with %s" % [nm, s.civs.civs[cid].settlements])
	var c = s.civs.life.civ[cid]
	t.check(absi((c.ch + c.ad + c.el) / 1000 - ppl) <= all.size() and c.name == nm, "with its people: %d of %d" % [(c.ch + c.ad + c.el) / 1000, ppl])
	_same(t, s, "a civ that is back")
	s.civs.advance_to(s.tick + 3 * DAY, s.colony)
	t.check(s.civs.life.alive(cid), "and lives")

## The town `sid` falls to player `pid`, as in _fallen.
static func _falls_to(t, s, sid: int, pid: int) -> bool:
	var mid := TownFight._plaza_mid(s.civs.layout(sid))
	TF._troops(s, 24, mid[0], mid[1], pid)
	TF._steps(s, 30 - s.tick % 30 + 1)
	if not s.town_fight.fighting(sid):
		t.check(false, "a fight for %d" % sid)
		return false
	TF._defenders_gone(s, sid)
	s.town_fight.rows[sid].hold = TownFight.HOLD_TICKS - 60
	TF._steps(s, 90)
	var ok: bool = s.held_towns.asks.has(sid) and int(s.held_towns.asks[sid].pid) == pid
	t.check(ok, "it fell to player %d: %s" % [pid, s.held_towns.asks.get(sid)])
	return ok

## Two players at war with the same civ, and its town `v` (0 = its capital) fell to the first: [sim, civ, capital, village].
static func _two_at_war(t, v := 0) -> Array:
	var w := _villages(t, 1)
	var s = w[0]
	if s == null or not WF._second(t, s, w[1]):
		return [null]
	TF._war(s, w[1], 0)   # (still, or again: days went by)
	t.check(TownFight._at_war(s, w[1], 0) and TownFight._at_war(s, w[1], 1), "both are at war with them")
	TF._level(s, Defs.Difficulty.HARD)
	var l: Array = s.civs.civs[w[1]].settlements
	return [s, w[1], int(l[0]), int(l[1])] if _falls_to(t, s, int(l[v]), 0) else [null]

## rev-held 1: he keeps the capital while another player's choice about a village is open: that choice stays his.
func test_capital_leaves_the_choice_of_another(t) -> void:
	var w := _two_at_war(t)
	var s = w[0]
	if s == null or not _falls_to(t, s, w[3], 1):
		return
	var cid: int = w[1]
	var seat: int = w[2]
	var vil: int = w[3]
	var n: int = s.civs.civs[cid].settlements.size()
	var pre: Dictionary = s.held_towns.preview(seat, s)
	t.check(pre.cap and int(pre.left) == 1 and int(pre.villages) == n - 2, "the paper knows: %s of %d" % [pre, n])
	var st := _st(s, cid, 1)
	var ppl := _sum(s, cid, "ch") + _sum(s, cid, "ad") + _sum(s, cid, "el")
	_do(s, "keep", seat)
	t.check(s.held_towns.holder(seat) == 0 and s.held_towns.towns_of(0).size() == n - 1, "the capital is his, and the villages nobody else is in: %s" % [s.held_towns.rows.keys()])
	t.check(s.held_towns.asks.has(vil) and int(s.held_towns.asks[vil].pid) == 1 and not s.held_towns.rows.has(vil), "the other one still has his choice")
	t.check(_st(s, cid, 1) == st, "and nobody thinks less of him: %d, was %d" % [_st(s, cid, 1), st])
	t.check(s.civs.life.alive(cid) and s.civs.civs[cid].settlements == [vil] and int(s.civs.civs[cid].capital) == vil, "they live on there: %s" % [s.civs.civs[cid]])
	t.check(int(s.civs.settlement(vil).pop) > 0, "with their own people: %s" % [s.civs.settlement(vil)])
	t.check(_sum(s, cid, "ch") + _sum(s, cid, "ad") + _sum(s, cid, "el") == ppl, "nobody is counted twice or lost")
	t.check(TW._news(s, "lives on in %s" % s.civs.sets[vil].name) == 1 and TW._news(s, "is no more") == 0, "he is told")
	var b = _same(t, s, "a village left to another")
	TF._steps(s, 60)
	TF._steps(b, 60)
	t.check(b.state_hash() == s.state_hash(), "and goes on the same%s" % TF._unlike(s, b))
	t.check(s.held_towns.keep_refusal(s, 1, vil) == "", "he may keep it: %s" % s.held_towns.keep_refusal(s, 1, vil))
	_do(s, "keep", vil, 0, 1)
	t.check(s.held_towns.holder(vil) == 1 and s.held_towns.holder(seat) == 0 and not s.civs.life.alive(cid), "he keeps it: now the civ has lost")
	_same(t, s, "both kept")

## rev-held 2: the same while the other one still fights for the village.
func test_capital_leaves_the_fight_of_another(t) -> void:
	var w := _two_at_war(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var vil: int = w[3]
	var c: Dictionary = s.civs.sets[vil]
	TF._troops(s, 12, int(c.x), int(c.y) + int(c.r) + 10, 1)
	TF._steps(s, 30 - s.tick % 30 + 1)
	t.check(s.town_fight.rows.has(vil) and int(s.town_fight.rows[vil].won) == 0, "he fights for the village")
	if not s.town_fight.rows.has(vil):
		return
	var b = TF._copy(s)
	_do(s, "keep", w[2])
	t.check(s.held_towns.holder(w[2]) == 0 and not s.held_towns.rows.has(vil), "the capital is taken, that village is not")
	t.check(s.town_fight.rows.has(vil) and s.civs.life.alive(cid) and int(s.civs.civs[cid].capital) == vil, "and his fight goes on")
	TF._steps(s, 60)
	t.check(s.town_fight.rows.has(vil), "also after the next pass")
	_same(t, s, "a fight left to another")
	# He is away: nobody is fighting there, so it goes with the capital.
	b.players[1].present = false
	_do(b, "keep", w[2])
	t.check(b.held_towns.holder(vil) == 0 and not b.civs.life.alive(cid), "nobody there to fight: it comes along")

func test_day(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	_do(s, "keep", sid)
	var r: Dictionary = s.held_towns.rows[sid]
	r.ad = 100000
	r.food = 50000000
	t.check(Held.need_of(r) == 10, "1 soldier for 10 grown-ups: %d" % Held.need_of(r))
	r.unrest = Held.UNREST_CALM - 1
	t.check(Held.need_of(r) == 1, "a calm town needs one")
	t.check(int(s.held_towns.guards(s)[sid]) == 24 and s.held_towns._soldiers(s, 0, sid) == 24, "24 are there: %d" % s.held_towns.guards(s)[sid])
	# Unrest.
	for e in [[10, Held.Tax.LIGHT, 0, -40], [9, Held.Tax.LIGHT, 0, 60], [10, Held.Tax.NONE, 0, -70], [9, Held.Tax.FULL, 0, 60], [10, Held.Tax.FULL, 1, 40]]:
		r.unrest = 600
		r.days = 5
		r.ad = 100000
		r.food = 0 if e[2] else 50000000
		var ch: int = r.ch
		if e[2]:   # nothing to eat: they need more than they keep
			r.ch = 0
		_do(s, "tax", sid, e[1])
		if e[2]:
			var season: int = s.tick
			while Held.CD.SEASON_FOOD_PCT[Held.LC.season_of(s.tick)] > 90:
				s.tick += DAY
			_day(s, sid, e[0])
			s.tick = season
		else:
			_day(s, sid, e[0])
		r.ch = ch
		t.check(int(r.unrest) == 600 + e[3], "%s: unrest %d" % [e, r.unrest])
	# Tax.
	s.tick = s.tick / DAY * DAY
	var col = s.colony
	r.due = []
	var paid := []
	for v in 3:
		r.tax = v
		r.tf = 0
		r.tg = 0
		var pm := 0
		for i in 4:
			_day(s, sid, 10)
			for k in range(0, r.last.size(), 2):
				pm += Trade.pm_of(r.last[k], r.last[k + 1])
		paid.append(pm + int(r.tf) + int(r.tg))
	t.check(paid[0] == 0 and paid[1] > 0 and paid[2] > paid[1] * 2, "tax none, light, full: %s" % [paid])
	# A full store: nothing is lost.
	r.due = []
	r.told = 0
	r.tax = Held.Tax.FULL
	col.deposit_goods(Defs.Res.STONE, 1 << 20)
	t.check(col.storage_free() == 0, "his storage is full")
	var due := 0
	var told := TW._news(s, "Your storage is full. ")
	for i in 3:
		_day(s, sid, 10)
		due += TownFight._sum(r.last)
	t.check(due > 0 and TownFight._sum(r.due) == due, "%d wait in the town, %d were due" % [TownFight._sum(r.due), due])
	t.check(TW._news(s, "Your storage is full. ") == told + 1, "told once")
	_same(t, s, "tax that waits")
	# The first day some go, more from a broken town.
	var gone := []
	for n in [0, 5, 100]:
		var b = TF._copy(s)
		var q: Dictionary = b.held_towns.rows[sid]
		q.days = 0
		q.broken = n
		var all := _sum(b, cid, "ad")
		var had: int = q.ad
		_day(b, sid, 10)
		gone.append((had - int(q.ad)) * 100 / had)
		t.check(_sum(b, cid, "ad") == all, "they go to their civ")
	t.check(gone == [Held.LEAVE_PCT, Held.LEAVE_PCT + 5 * Held.LEAVE_PER_HOUSE, Held.LEAVE_MOST], "%s of 100 leave" % [gone])

func test_clock_stands_still(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	_do(s, "keep", sid)
	var r: Dictionary = s.held_towns.rows[sid]
	r.clock = DAY - 60
	TF._steps(s, 90)
	t.check(int(r.days) == 1, "a day went by")
	r.clock = DAY - 60
	var was := str(r)
	s.players[0].present = false
	t.check(not CivWar._open(s, 0), "he is away")
	TF._steps(s, 120)
	t.check(str(r) == was, "nothing happens while he is away: %s" % r)

func test_rising(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	var town: String = s.civs.sets[sid].name
	_do(s, "keep", sid)
	var r: Dictionary = s.held_towns.rows[sid]
	r.days = 3
	r.unrest = 960
	r.food = 50000000
	r.ad = 60000
	s.diplo._row(s, cid, 0)[Diplo.WAR] = 0                 # (peace: only the rising makes them enemies)
	s.diplo._after(s, s.tick)
	t.check(s.diplo.wars == 0, "peace with the civ")
	_day(s, sid, 0)
	t.check(int(r.unrest) == 1000 and int(r.warn) == 1 and int(r.rise) == 0 and TW._news(s, "The people of %s will rise" % town) == 1, "a day's warning")
	var b = TF._copy(s)
	_day(b, sid, 10)
	t.check(int(b.held_towns.rows[sid].warn) == 0 and int(b.held_towns.rows[sid].rise) == 0, "enough soldiers in time: no rising")
	b = TF._copy(s)
	_day(b, sid, 0)
	t.check(not b.held_towns.rows.has(sid) and b.civs.civs[cid].settlements.has(sid), "nobody there: it is theirs again")
	r.clock = 0
	r.unrest = 1000
	var ad: int = r.ad
	s.held_towns._rise(s, r, 5, s.tick)
	t.check(int(r.rise) != 0 and s.town_fight.fighting(sid), "they rise")
	if not s.town_fight.fighting(sid):
		return
	var f: Dictionary = s.town_fight.rows[sid]
	t.check(int(f.men) == ad * Held.RISE_PCT / 100000 and int(f.men) == 9 and int(r.ad) == ad - 9000, "9 of 60 grown-ups fight: %d" % f.men)
	t.check(s.held_towns.wars != 0 and s._dip_key == s.held_towns.wars, "enemies now")
	b = _same(t, s, "the rising")
	_same(t, b, "twice")
	TF._steps(s, 300)
	TF._steps(b, 300)
	t.check(b.state_hash() == s.state_hash(), "it goes on the same after a load%s" % TF._unlike(s, b))
	# He goes away in the middle of it.
	b = TF._copy(s)
	if int(b.held_towns.rows[sid].rise) != 0:
		b.players[0].present = false
		TF._steps(b, 60)
		t.check(int(b.held_towns.rows[sid].rise) == 0 and b.held_towns.wars == 0 and not b.town_fight.fighting(sid), "it waits for him")
		_owed(t, b, cid, sid)
	# Won, also with other soldiers of that civ not far away (the garrison of the next town).
	var near: int = s.army.squads.create(AD.Faction.CIV_FIRST + cid)
	var c: Dictionary = s.civs.sets[sid]
	var u: int = s.army.spawn("guard", AD.Faction.CIV_FIRST + cid, int(c.x) * AD.SUB + AD.SUB / 2, (int(c.y) + int(c.r) + 30) * AD.SUB, near)
	t.check(u >= 0, "one of theirs stands outside")
	if s.town_fight.rows.has(sid):
		TF._defenders_gone(s, sid)
	TF._steps(s, 60)
	t.check(int(r.rise) == 0 and int(r.unrest) == Held.UNREST_WON and s.held_towns.wars == 0 and s.held_towns.rows.has(sid), "put down: %s" % r)
	t.check(TW._news(s, "put down the rising in %s" % town) == 1, "and he is told")
	t.check(s.army.is_live(u), "that one is still there")
	TF._gone(s, [near])
	# Lost.
	r.ad = 60000
	r.unrest = 1000
	s.held_towns._rise(s, r, 5, s.tick)
	TF._gone(s, w[3])
	TF._steps(s, Held.RISE_LOST_TICKS + 60)
	t.check(not s.held_towns.rows.has(sid) and s.civs.civs[cid].settlements.has(sid) and not s.town_fight.fighting(sid), "lost: theirs again")
	t.check(s.held_towns.wars == 0 and not s.held_towns.has_state(), "and no trace of it")
	TF._people(t, s, cid, "after a lost rising")

## He went away in the middle of a rising: it stays owed until he fights it.
func _owed(t, b, cid: int, sid: int) -> void:
	var r: Dictionary = b.held_towns.rows[sid]
	var town: String = b.civs.sets[sid].name
	var said := "The people of %s will rise again in a quarter of a day." % town
	var old := str(r)
	TF._steps(b, Held.AGAIN_TICKS + 60)
	t.check(str(r) == old and TW._news(b, said) == 0, "nothing moves while he is away: %s" % r)
	b = _same(t, b, "an owed rising")
	r = b.held_towns.rows[sid]
	b.players[0].present = true
	TF._steps(b, 60)
	var f: Dictionary = b.held_towns.info(b, sid)
	t.check(TW._news(b, said) == 1 and f.again and f.warn and not f.rise and int(f.left) > 0 and int(f.left) < Held.AGAIN_TICKS, "back: he is told once: %s" % f)
	# He can not talk it away.
	_do(b, "back", sid)
	t.check(b.held_towns.rows.has(sid) and not b.held_towns.can_give(0, cid, sid), "no giving it back before")
	var c = TF._copy(b)
	TF._gone(c, _squads(c, 0))
	TF._steps(c, Held.AGAIN_TICKS)
	t.check(not c.held_towns.rows.has(sid), "nobody there when they rise: it is theirs")
	# A calm town and many soldiers change nothing: they rise, 15 of 100 grown-ups again.
	var days: int = r.days
	var ad: int = r.ad
	r.unrest = 500
	var till: int = b.tick + Held.AGAIN_TICKS
	while b.tick < till and int(r.rise) == 0:
		b.step()
	t.check(int(r.rise) != 0 and b.town_fight.fighting(sid) and int(r.days) == days and TW._news(b, said) == 1, "they rise again, and no day went by: %s" % r)
	if b.town_fight.rows.has(sid):
		t.check(int(b.town_fight.rows[sid].men) == ad * Held.RISE_PCT / 100000, "as strong as before: %d of %d" % [b.town_fight.rows[sid].men, ad / 1000])
		TF._defenders_gone(b, sid)
		TF._steps(b, 60)
		t.check(int(r.rise) == 0 and int(r.warn) == 0 and int(r.unrest) == Held.UNREST_WON and b.held_towns.can_give(0, cid, sid), "won: it is over: %s" % r)

static func _squads(s, pid: int) -> Array:
	var out: Array = []
	for sq in s.army.squads.n:
		if s.army.squads.is_live(sq) and s.army.squads.faction[sq] == AD.player_faction(pid):
			out.append(sq)
	return out

## Too few soldiers lose the town, as many as the panel asks for keep it.
func test_rising_strength(t) -> void:
	for e in [[36, 1, false], [36, 4, true], [48, 1, false], [48, 5, true], [60, 2, false], [60, 3, null], [60, 6, true], [60, 8, true]]:
		var w := _fallen(t, 1)
		if w[0] == null:
			return
		var o := _rising(w, e[0], e[1])
		if e[2] != null:   # (half of them: it can go either way)
			t.check(o.kept == e[2], "%s" % [o])

## The town of _fallen with `ad` grown-ups rises against n guards on its plaza.
static func _rising(w: Array, ad: int, n: int) -> Dictionary:
	var s = w[0]
	var sid: int = w[2]
	_do(s, "keep", sid)
	var r: Dictionary = s.held_towns.rows[sid]
	r.unrest = 1000
	r.food = 50000000
	r.ad = ad * 1000
	TF._gone(s, w[3])
	TF._steps(s, 30)
	var mine := TF._troops(s, n, w[4][0], w[4][1])
	var need: int = Held.need_of(r)
	var t0: int = s.tick
	s.held_towns._rise(s, r, n, s.tick)
	var men: int = s.town_fight.rows[sid].men
	var left := men
	var broke := -1
	while s.held_towns.rows.has(sid) and int(r.rise) != 0 and s.tick < t0 + 9000:
		s.step()
		if s.town_fight.rows.has(sid):
			left = s.town_fight.rows[sid].men
		if broke < 0 and int(r.lost) > 0:
			broke = s.tick - t0
	return {"guards": n, "need": need, "rebels": men, "kept": s.held_towns.rows.has(sid) and int(r.rise) == 0, "ticks": s.tick - t0,
		"rebels_left": left, "guards_left": TF._inside(s, mine, s.civs.layout(sid).rect, 60), "broke": broke}

func test_back_and_restart(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	var was: Array = s.civs.civs[cid].settlements.duplicate()
	_do(s, "keep", sid)
	var b = TF._copy(s)
	_do(s, "back", sid, 0, 1)
	t.check(s.held_towns.rows.has(sid), "nobody else gives it away")
	var st := _st(s, cid)
	var others: Array = s.held_towns.word_cost(s, 0, cid, Held.BACK_GAIN)
	_do(s, "back", sid)
	t.check(s.civs.civs[cid].settlements == was and not s.held_towns.has_state(), "it is theirs again, in its place")
	t.check(_st(s, cid) == st + Held.BACK_GAIN, "it earns %d: %d, was %d" % [Held.BACK_GAIN, _st(s, cid), st])
	for e in others:
		t.check(_st(s, e[0]) == int(e[2]), "%s heard" % [e])
	_same(t, s, "given back")
	TF._steps(s, TownFight.HOLD_TICKS + 300)
	t.check(not s.held_towns.has_state() and TF._inside(s, w[3], s.civs.layout(sid).rect, 10) > 0,
		"his soldiers are still there and do not take it a second time")
	b.held_towns.on_restart(b, 0)
	t.check(b.civs.civs[cid].settlements == was and not b.held_towns.has_state(), "he starts over: his towns go home")

## The host banned him (net/session.gd ban sends towns_home): the towns he holds go home, and nothing else changes.
func test_a_banned_player(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	var was: Array = s.civs.civs[cid].settlements.duplicate()
	_do(s, "keep", sid)
	s.add_player("Bob", "", 1)
	s.held_towns.rows[sid].pid = 1
	var bob = s.players[1].colony
	var had := [bob.population(), bob.buildings.size(), Array(bob.stock)]
	t.check(Commands.SCOPE.get("towns_home", "") == Commands.SYS, "the host's command alone")
	var c := {"type": "towns_home", "tick": 0, "pid": 1}
	for e in [[1, 1], [2, 1], [-1, 0], [-1, 7], [-1, -1]]:
		c.by = e[0]
		c.pid = e[1]
		s._apply(c.duplicate())
		t.check(s.held_towns.rows.has(sid) and int(s.held_towns.rows[sid].pid) == 1, "by %d for %d changes nothing" % e)
	s.players[1].present = false
	c.by = -1
	c.pid = 1
	s._apply(JSON.parse_string(JSON.stringify(c)))
	t.check(not s.held_towns.has_state() and s.civs.civs[cid].settlements == was, "banned: the town is theirs again")
	t.check([bob.population(), bob.buildings.size(), Array(bob.stock)] == had, "his colony is as it was")
	_same(t, s, "banned")

## Tax that waited in the town: what fits comes in when he gives it back himself, never when he was thrown out, and he
## is told what stayed behind.
func test_waiting_tax_on_the_way_back(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var town: String = s.civs.sets[sid].name
	_do(s, "keep", sid)
	var stay := "you had not collected stayed in %s." % town
	var ways := {"the button": func(b): _do(b, "back", sid), "nobody asked him": func(b): b.held_towns.give_back(b, sid),
		"risen": func(b): b.held_towns._rise(b, b.held_towns.rows[sid], 0, b.tick), "a new start": func(b): b.held_towns.on_restart(b, 0)}
	for k in ways:
		for room in [5, 100]:
			var b = TF._copy(s)
			var col = b.colony
			col.stock[Defs.Res.STONE] = 0
			col.stock[Defs.Res.STONE] = col.room_for(Defs.Res.LOGS) - room
			t.check(col.room_for(Defs.Res.LOGS) == room and int(col.stock[Defs.Res.STONE]) >= 0, "room for %d: %d" % [room, col.room_for(Defs.Res.LOGS)])
			b.held_towns.rows[sid].due = [Defs.Res.LOGS, 12]
			var had: int = col.stock[Defs.Res.LOGS]
			var full: int = TW._news(b, "Your storage is full. ")
			ways[k].call(b)
			var came := mini(12, room) if k == "the button" else 0
			t.check(not b.held_towns.rows.has(sid) and int(col.stock[Defs.Res.LOGS]) == had + came, "%s: %d logs came in: %d, had %d" % [k, came, col.stock[Defs.Res.LOGS], had])
			t.check(TW._news(b, "%d %s %s" % [12 - came, Defs.RES_NAMES[Defs.Res.LOGS], stay]) == int(came < 12) and TW._news(b, stay) == int(came < 12),
				"%s: what stayed behind is said" % k)
			t.check(TW._news(b, "Your storage is full. ") == full, "%s: and nothing about waiting" % k)

static func _town_term(sid: int) -> Dictionary:
	return {"k": "town", "s": 0, "n": sid, "res": ""}

func test_town_on_the_peace_paper(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	var peace := {"k": "peace", "s": 0, "n": 0, "res": ""}
	var offer := Commands.diplo_offer(s.tick, cid, [peace, _town_term(sid)], 0, 0)
	if not s.diplo.open_paper(cid, 0).is_empty():   # (they asked for peace when it fell)
		s.diplo._close(s.diplo.open_paper(cid, 0), "lapsed", "late")
	t.check(Diplo.offer_refusal(s, 0, offer) == "You can not give them that town now.", "not his yet: %s" % Diplo.offer_refusal(s, 0, offer))
	_do(s, "keep", sid)
	var r: Dictionary = s.held_towns.rows[sid]
	t.check(Diplo.offer_refusal(s, 0, offer) == "", "now it is: %s" % Diplo.offer_refusal(s, 0, offer))
	t.check(Diplo.offer_refusal(s, 0, Commands.diplo_offer(s.tick, cid, [peace, _town_term(sid), _town_term(sid)], 0, 0)) != "", "once a paper")
	r.rise = 1
	t.check(Diplo.offer_refusal(s, 0, offer) != "", "not while its people fight")
	r.rise = 0
	var q: Array = Diplo._read_term(_town_term(sid))
	t.check(Diplo.term_text(s, q, "X") == "you give %s back to X" % s.civs.sets[sid].name, Diplo.term_text(s, q, "X"))
	t.check(Diplo._read_term({"k": "town", "s": 1, "n": sid})[1] == 0, "only he gives")
	var row: Array = s.diplo._row(s, cid, 0)
	var v: int = s.diplo.worth_of(s, cid, 0, q, row)
	t.check(v > Held.WORTH and v <= Held.WORTH_MOST, "worth %d to them" % v)
	var terms := [Diplo._read_term(peace), q]
	var d: Dictionary = s.diplo._write(cid, 0, 0, "offered", s.tick, s.tick + DAY, terms, 0, 0, "", {})
	var yes := Commands.diplo_accept(s.tick, int(d.id))
	t.check(Diplo.answer_refusal(s, 0, yes) == "", "he may sign: %s" % Diplo.answer_refusal(s, 0, yes))
	var b = _same(t, s, "a town on the paper")
	b.held_towns.give_back(b, sid)
	t.check(Diplo.answer_refusal(b, 0, yes) == Diplo.reason_text("town"), "the town is gone: %s" % Diplo.answer_refusal(b, 0, yes))
	t.check(b.diplo.judge(b, cid, 0, [q], 0, 0).act == "decline", "and they want none of it")
	var st := _st(s, cid)
	s.diplo._sign(s, d, s.tick)
	t.check(not s.held_towns.rows.has(sid) and s.civs.civs[cid].settlements.has(sid), "signed: it is theirs")
	t.check(int(row[Diplo.WAR]) == 0 and _st(s, cid) == st + 3 + Held.BACK_GAIN, "peace, and %d for the town: %d, was %d" % [Held.BACK_GAIN, _st(s, cid), st])
	_same(t, s, "after the peace")

## n soldiers of that civ around p.
static func _theirs(t, s, cid: int, n: int, p: Vector2i) -> Array:
	var out: Array = []
	var sq: int = s.army.squads.create(AD.Faction.CIV_FIRST + cid)
	for ring in 20:   # the nearest free tiles first
		for i in (2 * ring + 1) * (2 * ring + 1):
			var d := Vector2i(i % (2 * ring + 1) - ring, i / (2 * ring + 1) - ring)
			var x := posmod(p.x + d.x, Defs.WORLD_W)
			if out.size() < n and maxi(absi(d.x), absi(d.y)) == ring and s.world.passable(x, p.y + d.y):
				out.append(s.army.spawn("guard", AD.Faction.CIV_FIRST + cid, x * AD.SUB + AD.SUB / 2, (p.y + d.y) * AD.SUB + AD.SUB / 2, sq))
	t.check(out.size() == n and out.min() >= 0, "%d of theirs at %s: %s" % [n, p, out])
	return out

## Which town they march on: the one with too few guards; well guarded ones only every second day.
func test_what_they_aim_at(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	_do(s, "keep", sid)
	var h = s.held_towns
	var need: int = Held.need_of(h.rows[sid])
	var here: int = h.guards(s)[sid]
	if here < need:
		var at: Vector2i = h._mid(s, sid)
		TF._troops(s, need - here, at.x, at.y)
	t.check(h.guards(s)[sid] >= need and need > 1, "well guarded: %d, needs %d" % [h.guards(s)[sid], need])
	var r: Dictionary = s.civ_war.rows[cid].duplicate(true)
	var even: int = (s.tick / DAY / 2 + 1) * 2 * DAY + 100
	s.tick = even
	t.check(h.aim_at(s, s.civ_war, r) and int(r.aim) == CivWar.Aim.RETAKE and h.target(r) == sid, "an even day: the town (aim %d)" % r.aim)
	s.tick = even + DAY
	r.aim = CivWar.Aim.DEMAND
	t.check(not h.aim_at(s, s.civ_war, r) and int(r.aim) == CivWar.Aim.DEMAND, "an odd day: his home, as ever (aim %d)" % r.aim)
	# Their old capital is his too, nearer to them and guarded well.
	var seat: int = s.civs.civs[cid].settlements[0]
	h.rows[seat] = h.rows[sid].duplicate(true)
	h.rows[seat].sid = seat
	h.rows[seat].unrest = 0
	var mid: Vector2i = h._mid(s, seat)
	TF._troops(s, 2, mid.x, mid.y)
	t.check(h.guards(s)[seat] >= Held.need_of(h.rows[seat]), "the capital has its guard")
	s.tick = even
	t.check(h.aim_at(s, s.civ_war, r) and h.target(r) == seat, "both strong: the nearer one")
	for u in s.army.n:
		if s.army.is_live(u) and Held._dist(s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB, int(s.civs.sets[sid].x), int(s.civs.sets[sid].y)) <= int(s.civs.sets[sid].r):
			s.army.kill(u)
	t.check(h.guards(s)[sid] == 0 and h.guards(s)[seat] > 0, "the far one is empty now")
	for d in 2:
		s.tick = even + d * DAY
		r.aim = CivWar.Aim.DEMAND
		t.check(h.aim_at(s, s.civ_war, r) and h.target(r) == sid, "day %d: the one with too few guards" % d)

func test_they_take_it_back(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	_do(s, "keep", sid)
	for u in s.army.n:
		if s.army.is_live(u) and s.army.faction[u] == AD.player_faction(0):
			s.army.kill(u)
	# Peace first: the garrison's fight ends, and a host raised for the war goes home.
	var w0: Array = s.diplo._row(s, cid, 0)
	w0[Diplo.WAR] = 0
	w0[Diplo.GRUDGE] = 0
	w0[Diplo.ST] = 0
	s.diplo._after(s, s.tick)
	var till: int = s.tick + 2 * DAY
	while s.tick < till and (_host(s, cid) > 0 or s.town_fight.rows.has(sid)):
		s.step()
	t.check(_host(s, cid) == 0 and not s.town_fight.rows.has(sid) and s.held_towns.rows.has(sid), "quiet again: %s" % [s.civ_war.rows.get(cid)])
	if not s.held_towns.rows.has(sid):
		return
	s.held_towns.rows[sid].unrest = 0
	TW._rich(s, cid)
	TW._anger(s, cid)
	t.check(TW._go(t, s, s.tick + 6 * DAY, cid, CivWar.St.MUSTER), "they arm (state %d)" % TW._state(s, cid))
	if TW._state(s, cid) != CivWar.St.MUSTER:
		return
	var r: Dictionary = s.civ_war.rows[cid]
	t.check(int(r.aim) == CivWar.Aim.RETAKE and s.held_towns.target(r) == sid, "for the town: aim %d" % r.aim)
	var said := "They come to take back %s." % s.civs.sets[sid].name
	t.check(TW._news(s, said) == 1 and TW._news(s, "the town you hold") == 0, "and say so a day before, with its name")
	t.check(ArmyScreen.host_want(s.civ_war.host_info(cid), s).begins_with(said), "the army screen too: %s" % ArmyScreen.host_want(s.civ_war.host_info(cid), s))
	var h: Dictionary = s.held_towns.rows[sid]
	var at := Vector2i(int(r.tx), int(r.ty))
	var b = _same(t, s, "they arm")
	# One pass of theirs at a time.
	var bh: Dictionary = b.held_towns.rows[sid]
	var br: Dictionary = b.civ_war.rows[cid]
	var c: Dictionary = b.civs.sets[sid]
	var out := Vector2i(int(c.x), int(c.y) + int(c.r) + 45)
	t.check(b.civ_war._units(b, br).is_empty() and not b.held_towns.retake(b, br) and int(bh.foe) == 0, "nobody is there yet")
	# (The first soldier of the host is the one outside, both times.)
	_theirs(t, b, cid, 1, out)
	var ahead := _theirs(t, b, cid, 1, at)
	_theirs(t, b, cid, 2, out)
	t.check(not b.held_towns.retake(b, br) and int(bh.foe) == 0, "one who ran ahead of three does not take it")
	_theirs(t, b, cid, 3, at)
	t.check(not b.held_towns.retake(b, br) and int(bh.foe) == 30 and TW._news(b, "within 60 seconds to keep it") == 1, "4 of 7 stand in it, he is told")
	t.check(not b.held_towns.retake(b, br) and int(bh.foe) == 60, "and the clock goes on with their first man outside")
	for u in ahead:
		b.army.state[u] = AD.St.DOWNED
	t.check(not b.held_towns.retake(b, br) and int(bh.foe) == 90, "3 of 6 on their feet are enough")
	TF._troops(b, 1, at.x, at.y)
	t.check(not b.held_towns.retake(b, br) and int(bh.foe) == 0, "one soldier of his stops it")
	b.players[0].present = false
	b.raids.set_presence(0, false, b.tick)
	t.check(not b.civ_war.siege.here(b, b.civ_war, br, at, 5) and b.held_towns.rows.has(sid), "his line dropped: they stay")
	b.raids.past_grace(0, b.tick)
	t.check(b.civ_war.siege.here(b, b.civ_war, br, at, 5) and b.held_towns.rows.has(sid), "away past the five minutes: they leave")
	b.held_towns.give_back(b, sid)
	b.civ_war.siege.launch(b, b.civ_war, br)
	t.check(int(br.aim) == CivWar.Aim.RAID, "it is theirs already: they come for goods")
	# The whole way.
	t.check(TW._go(t, s, s.tick + 12 * DAY, cid, CivWar.St.HERE), "they are there (state %d)" % TW._state(s, cid))
	var saved := false
	while s.held_towns.rows.has(sid) and TW._state(s, cid) == CivWar.St.HERE:
		s.step()
		if not saved and int(h.foe) > 300:
			saved = true
			_same(t, s, "they stand in it")
	t.check(saved and not s.held_towns.rows.has(sid) and s.civs.civs[cid].settlements.has(sid), "a minute with nobody of his there and it is theirs")
	t.check(TW._news(s, "belongs to %s again" % Trade.civ_name(s, cid)) == 1, "he is told once")
	TF._steps(s, 60)
	t.check(TW._state(s, cid) == CivWar.St.LEAVE, "and they go home (state %d)" % TW._state(s, cid))

## rev-held 4: tax that waits comes in as soon as there is room, not with the next day's tax.
func test_waiting_tax_comes_when_there_is_room(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	_do(s, "keep", sid)
	_do(s, "tax", sid, Held.Tax.NONE)
	var r: Dictionary = s.held_towns.rows[sid]
	var col = s.colony
	col.stock[Defs.Res.STONE] = 0
	col.stock[Defs.Res.STONE] = col.room_for(Defs.Res.LOGS) + 1000
	r.due = [Defs.Res.LOGS, 12]
	var said: int = TW._news(s, "Your storage is full. ")
	TF._steps(s, 120)
	t.check(r.due == [Defs.Res.LOGS, 12] and int(r.told) == 1 and TW._news(s, "Your storage is full. ") == said + 1, "no room: it waits and he is told once: %s" % r)
	col.stock[Defs.Res.STONE] -= 1100
	t.check(col.room_for(Defs.Res.LOGS) >= 100, "room for %d" % col.room_for(Defs.Res.LOGS))
	var days := int(r.days)
	var b = TF._copy(s)   # the same without any tax that waits
	b.held_towns.rows[sid].due = []
	TF._steps(s, 60)
	TF._steps(b, 60)
	t.check(int(col.stock[Defs.Res.LOGS]) == int(b.colony.stock[Defs.Res.LOGS]) + 12, "12 logs came in: %d, without them %d" % [col.stock[Defs.Res.LOGS], b.colony.stock[Defs.Res.LOGS]])
	t.check(r.due.is_empty() and int(r.told) == 0 and int(r.days) == days, "nothing waits any more, and no day went by: %s" % r)
	_same(t, s, "the tax came in")

## rev-held 5: a rising is told to the one who holds the town, not to everybody who is at war with its old civ.
func test_rising_is_his_news_alone(t) -> void:
	var w := _two_at_war(t, 1)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[3]
	_do(s, "keep", sid)
	t.check(s.held_towns.holder(sid) == 0, "the village is his")
	var r: Dictionary = s.held_towns.rows[sid]
	r.ad = 60000
	s.held_towns._rise(s, r, 5, s.tick)
	t.check(s.town_fight.fighting(sid) and TownFight._at_war(s, w[1], 1), "they rise, and the other one is at war with them too")
	t.check(TW._news(s, " rise! ", 0) == 1 and TW._news(s, " rise! ", 1) == 0, "he hears it, the other one does not: %d, %d" % [TW._news(s, " rise! ", 0), TW._news(s, " rise! ", 1)])

## rev-held 6: a town with no grown-up left can not rise: no fight of 0, and no "put down" for nothing.
func test_nobody_left_to_rise(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	_do(s, "keep", sid)
	TF._steps(s, 30)
	var r: Dictionary = s.held_towns.rows[sid]
	r.ad = 900
	r.unrest = Held.UNREST_MAX
	r.warn = 1
	var news: int = s.players[0].trade.news.size()
	s.held_towns._rise(s, r, 5, s.tick)
	t.check(not s.town_fight.fighting(sid) and int(r.rise) == 0 and int(r.warn) == 0 and int(r.unrest) == Held.UNREST_WON, "no fight: %s" % r)
	t.check(s.held_towns.wars == 0, "and no war with them")
	t.check(TW._news(s, "is able to fight. There is no rising.") == 1 and TW._news(s, " rise! ") == 0, "he is told")
	var b = _same(t, s, "nobody rose")
	TF._steps(s, 60)
	TF._steps(b, 60)
	t.check(s.held_towns.rows.has(sid) and s.players[0].trade.news.size() == news + 1, "it is still his, and nothing more is said")
	t.check(b.state_hash() == s.state_hash(), "and goes on the same%s" % TF._unlike(s, b))

## rev-held 7: a guest writes his own JSON: a list where a number belongs is refused before anything reads it.
func test_bad_fields(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var good := Commands.held_town(s.tick, "keep", sid)
	good.by = 0
	for f in ["op", "sid", "v"]:
		for v in [[], {}, null, 1.5, "x", NAN]:
			if f == "op" and v is String:
				continue   # (an unknown word: apply() knows what to do with it)
			var c: Dictionary = good.duplicate(true)
			c[f] = v
			t.check(CmdCheck.refusal(c) != "", "%s = %s is refused" % [f, v])
			s.events.clear()
			s.event_to.clear()
			s._apply(c)
			t.check(s.held_towns.asks.has(sid) and s.held_towns.rows.is_empty() and s.event_to == [0], "%s = %s: nothing happens, and he is told: %s" % [f, v, s.events])
	t.check(CmdCheck.refusal(JSON.parse_string(JSON.stringify(good))) == "", "a good one passes")
	s._apply(JSON.parse_string(JSON.stringify(good)))
	t.check(s.held_towns.holder(sid) == 0, "and works")

## rev-held 9: the day to choose does not run out while he is away.
func test_choice_waits_for_him(t) -> void:
	var w := _fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	s.held_towns.asks[sid].until = s.tick + 30
	s.players[0].present = false
	TF._steps(s, 120)
	t.check(s.held_towns.asks.has(sid), "he is away: his choice is still open")
	if not s.held_towns.asks.has(sid):
		return
	_same(t, s, "a choice that waits")
	s.players[0].present = true
	TF._steps(s, 1)
	t.check(s.held_towns.asks.has(sid) and int(s.held_towns.asks[sid].until) >= s.tick, "back: he has the time he had: %s at %d" % [s.held_towns.asks.get(sid), s.tick])
	TF._steps(s, 60)
	t.check(not s.held_towns.asks.has(sid) and not s.held_towns.rows.has(sid), "and then it runs out")
