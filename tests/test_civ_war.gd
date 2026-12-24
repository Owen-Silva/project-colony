extends RefCounted
## sim/civs/civ_war.gd (lane war-l1): a civ the player has angered warns, arms real people, marches, robs and goes home.
## The clock is moved a pass at a time (_go) while nobody is on the map; with soldiers at the town the whole sim steps.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Raids = preload("res://sim/army/raids.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const TL = preload("res://tests/test_letters.gd")
const WireRaids = preload("res://tests/test_army_wire_raids.gd")
const DAY := Defs.DAY_TICKS
const St = CivWar.St

static var _seed := 0

## A world past the new-colony shield where every civ has met the player, and one of them can walk here: [sim, civ id].
static func _world(t, bandits := false) -> Array:
	for seed in ([_seed] if _seed > 0 else [77, 4242, 9001, 5, 11]):
		var s = Sim.new()
		s.new_game(seed)
		for cid in s.civs.civ_ids():
			if s.civ_war._reachable(s, cid, 0) and s.civs.life.alive(cid) and s.civ_war._edge(s, cid, 0).x >= 0:
				_seed = seed
				for c in s.civs.civ_ids():
					s.players[0].trade.meet(s, c, "test")
				s.tick = Raids.PROTECTION_TICKS + 5 * DAY
				s.civs.advance_to(s.tick, s.colony)
				var col = s.colony
				s.raids.set_colony(0, col.home.x, col.home.y, 100, 0, 0, false)
				if not bandits:
					s.raids._next_event = 1 << 50
				_rich(s, cid)
				return [s, cid]
	t.check(false, "no seed with a civ in reach")
	return [null, -1]

## Enough people, food and arms for a host.
static func _rich(s, cid: int) -> void:
	var c = s.civs.life.civ[cid]
	c.ad = maxi(c.ad, 200000)
	c.goods = maxi(c.goods, 900000)
	c.food = maxi(c.food, 60000000)
	c.short = 0

## Deep grudge: the diplomacy's own clock turns it into a warning and a day later a war.
static func _anger(s, cid: int, pid := 0) -> Array:
	if s.diplo == null:
		s.diplo = Diplo.new()
	s.diplo.opened |= 1 << pid
	var w: Array = s.diplo._row(s, cid, pid)
	w[Diplo.ST] = -80
	w[Diplo.GRUDGE] = 100
	s.diplo._after(s, s.tick)
	return w

static func _news(s, words: String, pid := 0) -> int:
	return s.players[pid].trade.news.filter(func(e): return String(e.text).contains(words)).size()

static func _state(s, cid: int) -> int:
	return int(s.civ_war.rows[cid].state) if s.civ_war.rows.has(cid) else -1

## To tick `until`, or until civ `cid` is in state `stop`. Checks the head count on every pass.
static func _go(t, s, until: int, cid := -1, stop := -1) -> bool:
	while s.tick < until:
		var on_map := false
		for k in s.civ_war.rows:
			on_map = on_map or int(s.civ_war.rows[k].state) in [St.HERE, St.LEAVE]
		if on_map:
			s.step()
		else:
			var nt: int = (s.tick / 30 + 1) * 30
			while s.diplo != null and s.diplo.next_due <= nt:
				s.tick = maxi(s.tick, s.diplo.next_due)
				s.diplo.step(s)
			s.tick = nt
			s.civs.advance_to(nt, s.colony)
			if s.civ_war.due(s):
				s.civ_war.step(s)
		for k in s.civ_war.rows:
			var r: Dictionary = s.civ_war.rows[k]
			var c = s.civs.life.civ[k]
			if c.alive and c.away != int(r.soldiers) * 1000:
				t.check(false, "civ %d has %d away but %d soldiers in state %d at %d" % [k, c.away, r.soldiers, r.state, s.tick])
				return false
		if stop >= 0 and _state(s, cid) == stop:
			return true
	return stop < 0

## A host of `cid` at the town.
static func _here(t) -> Array:
	var w := _world(t)
	var s = w[0]
	if s == null:
		return w
	_anger(s, w[1])
	t.check(_go(t, s, s.tick + 12 * DAY, w[1], St.HERE), "a host arrives (state %d)" % _state(s, w[1]))
	return w

func test_war_nothing_in_peace(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var h: int = s.state_hash()
	t.check(not s.civ_war.has_state() and not s.to_dict().has("civ_war"), "no key in the save")
	t.check(not s.state_array().any(func(e): return e is Array and not e.is_empty() and e[0] is String and e[0] == "civ_war"), "nothing hashed")
	t.check(s.civ_war.host_info(0).is_empty() and s.civ_war.hosts_for(0).is_empty(), "nobody marches")
	var g: Dictionary = s.civ_war.strength_of(int(s.civs.civ_ids()[0]))
	t.check(int(g.adults) > 0 and int(g.away) == 0 and int(g.march) <= CivWar.HOST_CAP[s.difficulty], "strength %s" % g)
	t.check(s.state_hash() == h, "reading changes nothing")
	s.diplo = Diplo.new()
	s.tick = 300
	t.check(s.civ_war.due(s), "looked at once diplomacy is open")
	s.civ_war.step(s)
	t.check(not s.civ_war.has_state(), "no quarrel, no row")

func test_war_march_time(t) -> void:
	var hour := DAY / 24
	for pair in [[1, "1 game hour"], [hour, "1 game hour"], [hour + 1, "2 game hours"], [DAY, "24 game hours"]]:
		t.check(CivWar._march_time(pair[0]) == pair[1], "march of %d ticks takes %s" % pair)

func test_war_whole_trip(t) -> void:
	var w := _world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var f: int = AD.Faction.CIV_FIRST + cid
	_anger(s, cid)
	var c = s.civs.life.civ[cid]
	t.check(_go(t, s, s.tick + 3 * DAY, cid, St.MUSTER), "arms (state %d)" % _state(s, cid))
	var told: int = s.tick
	var i: Dictionary = s.civ_war.host_info(cid)
	t.check(_news(s, "is arming %d soldiers" % i.soldiers) == 1 and int(i.soldiers) >= CivWar.HOST_MIN, "says so: %s" % i)
	t.check(_news(s, "They march in one game day") == 1, "the warning uses game days")
	t.check(_news(s, " demands: ") == 1 and not s.diplo.open_paper(cid, 0).is_empty(), "with a paper that ends it")
	t.check(int(i.aim) == CivWar.Aim.DEMAND and s.civ_war.hosts_for(0).size() == 1, "one host")
	var sum := 0
	for k in i.kinds:
		sum += int(i.kinds[k])
	t.check(sum == int(i.soldiers) and int(s.civs.summary(cid).adults) == (c.ad + c.away) / 1000, "every soldier has a kind and is still an adult of the civ")
	t.check(_go(t, s, s.tick + 4 * DAY, cid, St.MARCH), "marches")
	t.check(s.tick - told >= DAY and s.diplo.war(0, f), "a whole day after the news (%d), at war" % (s.tick - told))
	t.check(s.army.live == 0, "nobody on the map on the way")
	i = s.civ_war.host_info(cid)
	t.check(int(i.arrive) > int(i.launch) and int(i.launch) == s.tick, "walks %d ticks" % (int(i.arrive) - int(i.launch)))
	t.check(_news(s, "They arrive in about %s." % CivWar._march_time(int(i.arrive) - int(i.launch))) == 1, "arrival in game hours")
	t.check(_go(t, s, int(i.arrive) + 30, cid, St.HERE), "arrives")
	t.check(s.tick >= int(i.arrive) and s.army.live == int(i.soldiers), "%d real soldiers" % s.army.live)
	s.colony.stock[0] = maxi(int(s.colony.stock[0]), 60)
	var had: int = s.colony.stock_total()
	s.step()
	t.check(s.army.HOS[f] == 1 and s.army.HOS[f * AD.FACTION_MAX] == 1, "alone too, they are enemies")
	t.check(_go(t, s, s.tick + Raids.STAY_TICKS + 60, cid, St.LEAVE), "turns to go")
	i = s.civ_war.host_info(cid)
	t.check(not i.loot.is_empty() and s.colony.stock_total() < had, "with goods: %s of %d" % [i.loot, had])
	t.check(_news(s, "goods and are leaving") == 1, "said so")
	t.check(_go(t, s, s.tick + Raids.LEAVE_TICKS + 60, cid, St.HOME), "off the map")
	t.check(s.army.live == 0 or not _any(s, f), "no soldier left behind")
	var before: int = c.ad + c.away
	var lost := int(s.civ_war.rows[cid].lost)
	s.tick = int(s.civ_war.rows[cid].arrive_tick) / 30 * 30 + 30
	s.civ_war.step(s)
	t.check(_state(s, cid) == St.REST and c.away == 0 and c.ad == before, "home: all adults again, %d lost" % lost)
	t.check(_news(s, "are home") == 1, "and the player hears it")
	var rest: int = s.tick
	_rich(s, cid)
	t.check(_go(t, s, rest + 8 * DAY, cid, St.MUSTER), "comes again while the war lasts")
	t.check(s.tick >= rest + CivWar.REST_DAYS * DAY, "after a rest (%d)" % (s.tick - rest))
	t.check(_news(s, "is arming") >= 2, "and warns again")

static func _any(s, f: int) -> bool:
	for u in s.army.n:
		if s.army.faction[u] == f and s.army.state[u] != AD.St.FREE:
			return true
	return false

func test_war_all_die(t) -> void:
	var w := _here(t)
	var s = w[0]
	if s == null or _state(s, w[1]) != St.HERE:
		return
	var cid: int = w[1]
	var c = s.civs.life.civ[cid]
	var n := int(s.civ_war.rows[cid].soldiers)
	var ad: int = c.ad
	var died: int = c.died
	s.civ_war._remove(s, s.civ_war.rows[cid])
	s.civ_war.step(s)
	t.check(_state(s, cid) == St.REST and int(s.civ_war.rows[cid].lost) == n, "all %d lost" % n)
	t.check(c.away == 0 and c.ad == ad and c.died == died + n * 1000, "gone from its adults for good")
	t.check(_news(s, "None of the %d soldiers" % n) == 1, "told")

func test_war_half_die(t) -> void:
	var w := _here(t)
	var s = w[0]
	if s == null or _state(s, w[1]) != St.HERE:
		return
	var cid: int = w[1]
	var c = s.civs.life.civ[cid]
	var r: Dictionary = s.civ_war.rows[cid]
	var n := int(r.soldiers)
	var all: int = c.ad + c.away
	var us: PackedInt32Array = s.civ_war._units(s, r)
	for i in (n + 1) / 2:
		s.army.kill(us[i])
	s.civ_war.step(s)
	t.check(_state(s, cid) == St.LEAVE and int(r.soldiers) == n - (n + 1) / 2, "half dead: it gives up")
	t.check(c.ad + c.away == all - (n + 1) / 2 * 1000, "the dead are gone from the civ")
	var sum := 0
	for i in range(1, r.kinds.size(), 2):
		sum += int(r.kinds[i])
	t.check(sum == int(r.soldiers), "kinds follow")
	t.check(_go(t, s, s.tick + Raids.LEAVE_TICKS + 60, cid, St.HOME) and not _any(s, AD.Faction.CIV_FIRST + cid), "the rest walk home")

func test_war_stolen_goods_come_back(t) -> void:
	var w := _here(t)
	var s = w[0]
	if s == null or _state(s, w[1]) != St.HERE:
		return
	var r: Dictionary = s.civ_war.rows[w[1]]
	s.colony.stock[0] = 40
	var had: int = s.colony.stock_total()
	var got: int = s.civ_war._rob(s, r, 1000)
	t.check(got > 0 and s.colony.stock_total() == had - got, "took %d of %d" % [got, had])
	s.civ_war._remove(s, r)
	s.civ_war.step(s)
	t.check(s.colony.stock_total() == had and r.loot.is_empty(), "dead men carry nothing: %d again" % s.colony.stock_total())

func test_war_sign_the_demand(t) -> void:
	var w := _world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	_anger(s, cid)
	var c = s.civs.life.civ[cid]
	t.check(_go(t, s, s.tick + 3 * DAY, cid, St.MUSTER), "arms")
	s.colony.stock[0] = 100
	var goods: int = c.goods
	var n := int(s.civ_war.rows[cid].soldiers)
	var d: Dictionary = s.diplo.open_paper(cid, 0)
	var cmd := Commands.diplo_accept(s.tick, int(d.id))
	cmd["by"] = 0
	s.enqueue_net(cmd)
	s.apply_due()
	t.check(String(d.state) == "signed", "signed: %s" % d)
	s.tick += 30
	s.civ_war.step(s)
	t.check(_state(s, cid) == St.WAIT and c.away == 0 and c.goods == goods + n * CivWar.ARM_GOODS * 1000, "back to work with their arms")
	t.check(_news(s, "Nobody marches") == 1, "told")
	_go(t, s, s.tick + 4 * DAY)
	t.check(not s.civ_war.has_state(), "and no row is left")

func test_war_peace_on_the_road(t) -> void:
	var w := _world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	_anger(s, cid)
	t.check(_go(t, s, s.tick + 6 * DAY, cid, St.MARCH), "marches")
	var from: int = s.tick
	_go(t, s, s.tick + 1500)
	s.civ_war.on_peace(cid, 0)
	_go(t, s, s.tick + 30)
	var r: Dictionary = s.civ_war.rows[cid]
	t.check(int(r.state) == St.HOME and int(r.arrive_tick) - s.tick == s.tick - from, "turns round: as far back as it came")
	t.check(_news(s, "turned back") == 1 and s.army.live == 0, "told, and never on the map")

func test_war_who_is_left_alone(t) -> void:
	var w := _world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	_anger(s, cid)
	_go(t, s, s.tick + 1)
	s.difficulty = Defs.Difficulty.PEACEFUL
	s.civ_war.difficulty = 0
	t.check(s.civ_war._host_size(s, cid, 0) == 0 and int(s.civ_war.strength_of(cid).march) == 0, "Peaceful")
	for d in [[Defs.Difficulty.CHILL, 30], [Defs.Difficulty.HARD, 60]]:
		s.civ_war.difficulty = d[0]
		s.civs.life.civ[cid].ad = 5000000
		s.civs.life.civ[cid].goods = 9000000
		t.check(s.civ_war._host_size(s, cid, 0) == d[1], "at most %d (%d)" % [d[1], s.civ_war._host_size(s, cid, 0)])
	s.players[0].present = false
	t.check(s.civ_war._host_size(s, cid, 0) == 0, "offline")
	s.players[0].present = true
	var o: int = Raids.K_PROT_FROM
	var was: int = s.raids.cols[o]
	s.raids.cols[o] = s.tick
	t.check(s.civ_war._host_size(s, cid, 0) == 0, "new colony")
	s.raids.cols[o] = was
	s.raids.cols[Raids.K_LAST_RAID] = s.tick - 10
	t.check(s.civ_war._host_size(s, cid, 0) == 0, "just raided by bandits")
	s.raids.cols[Raids.K_LAST_RAID] = -(1 << 50)
	var food: int = s.civs.life.civ[cid].food
	s.civs.life.civ[cid].food = 0
	t.check(s.civ_war._host_size(s, cid, 0) == 0, "hungry civs stay home")
	s.civs.life.civ[cid].food = food
	t.check(s.civ_war._host_size(s, cid, 0) == 60, "and otherwise it would")

func test_war_peaceful_world(t) -> void:
	var w := _world(t)
	var s = w[0]
	if s == null:
		return
	s.difficulty = Defs.Difficulty.PEACEFUL
	_anger(s, w[1])
	_go(t, s, s.tick + 6 * DAY)
	t.check(not s.civ_war.has_state() and _news(s, "is arming") == 0 and s.army.live == 0, "nobody arms on Peaceful")

func test_war_offline_before_launch(t) -> void:
	var w := _world(t)
	var s = w[0]
	if s == null:
		return
	_anger(s, w[1])
	t.check(_go(t, s, s.tick + 3 * DAY, w[1], St.MUSTER), "arms")
	s.players[0].present = false
	_go(t, s, s.tick + 3 * DAY)
	t.check(_state(s, w[1]) == St.WAIT and s.civs.life.civ[w[1]].away == 0, "gone offline: nobody leaves (state %d)" % _state(s, w[1]))

func test_war_two_hosts_a_player(t) -> void:
	var w := _world(t)
	var s = w[0]
	if s == null:
		return
	var h: Vector2i = s.colony.home
	var ids: Array = s.civs.civ_ids().slice(0, 4)
	for cid in ids:   # (all of them next door)
		var c = s.civs.life.civ[cid]
		c.x = s.civs.life.civ[w[1]].x
		c.y = s.civs.life.civ[w[1]].y
		if not c.alive:
			continue
		_rich(s, cid)
		_anger(s, cid)
	_go(t, s, s.tick + 3 * DAY)
	t.check(s.civ_war.hosts_for(0).size() == CivWar.HOSTS_PER_PLAYER, "%d of %d angry civs march" % [s.civ_war.hosts_for(0).size(), ids.size()])
	t.check(s.civ_war.rows.size() > CivWar.HOSTS_PER_PLAYER, "the others wait their turn")

func test_war_fallen_civ(t) -> void:
	var w := _here(t)
	var s = w[0]
	if s == null or _state(s, w[1]) != St.HERE:
		return
	var cid: int = w[1]
	s.civs.life._collapse(s.civs.life.civ[cid], s.tick)
	s.civ_war.step(s)
	t.check(not s.civ_war.rows.has(cid) and not _any(s, AD.Faction.CIV_FIRST + cid), "a fallen civ's soldiers scatter")
	t.check(_news(s, "has fallen. Its soldiers") == 1, "told")

func test_war_restart(t) -> void:
	var w := _here(t)
	var s = w[0]
	if s == null or _state(s, w[1]) != St.HERE:
		return
	var cid: int = w[1]
	var n := int(s.civ_war.rows[cid].soldiers)
	s.civ_war.on_restart(s, 0)
	t.check(_state(s, cid) == St.HOME and not _any(s, AD.Faction.CIV_FIRST + cid), "a restarted town is left at once")
	t.check(int(s.civ_war.rows[cid].soldiers) == n and s.civs.life.civ[cid].away == n * 1000, "everyone walks home")

func test_war_save_load(t) -> void:
	var w := _world(t, true)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	_anger(s, cid)
	for stop in [St.MUSTER, St.MARCH, St.HERE]:
		if not _go(t, s, s.tick + 12 * DAY, cid, stop):
			t.check(false, "never in state %d (is %d)" % [stop, _state(s, cid)])
			return
		if stop == St.HERE:
			for i in 200:
				s.step()
		var q = Sim.new()
		t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "loads in state %d" % stop)
		t.check(q.civ_war.canonical() == s.civ_war.canonical() and q.civs.life.civ[cid].away == s.civs.life.civ[cid].away, "same rows")
		t.check(q.state_hash() == s.state_hash(), "same hash in state %d" % stop)
		if stop == St.MARCH:   # (skip the road: both arrive while stepping)
			s.civ_war.rows[cid].arrive_tick = s.tick + 60
			q.civ_war.rows[cid].arrive_tick = s.tick + 60
		for i in 400:
			s.step()
			q.step()
			if i % 50 == 49 and s.state_hash() != q.state_hash():
				t.check(false, "apart %d ticks after a load in state %d" % [i + 1, stop])
				return
		t.check(true, "still the same 400 ticks on")

func test_war_two_players(t) -> void:
	var s = TL._duo(t, 77, false)
	if s == null:
		return
	s.tick = Raids.PROTECTION_TICKS + 5 * DAY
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
	var h: Vector2i = s.players[1].colony.home
	for dx in [200, -200, 120, -120, 80, 65]:   # (put it on player 1's own land)
		c.x = posmod(h.x + dx, Defs.WORLD_W)
		c.y = h.y
		if s.civ_war._reachable(s, cid, 1):
			break
	_rich(s, cid)
	_anger(s, cid, 1)
	t.check(_go(t, s, s.tick + 3 * DAY, cid, St.MUSTER), "arms (state %d)" % _state(s, cid))
	t.check(s.civ_war.hosts_for(1).size() == 1 and s.civ_war.hosts_for(0).is_empty(), "against the one who angered it")
	t.check(_news(s, "is arming", 1) == 1 and _news(s, "is arming", 0) == 0, "and only that player is told")

## away-fix 9: the shield goes up while a host is here: it turns round, and from the first tick on it hurts nothing of his.
func test_war_shield_spares_what_is_his(t) -> void:
	for shield in [false, true]:
		var w := _here(t)
		var s = w[0]
		if s == null or _state(s, w[1]) != St.HERE:
			return
		if shield:
			s.raids.reprotect(0, s.tick)
		var from: int = s.tick
		s.step()
		var u := -1
		for sq in s.civ_war.rows[w[1]].squads:
			if s.army.squads.is_live(sq) and s.army.squads.size(sq) > 0:
				u = s.army.squads.members[sq][0]
		var hurt := WireRaids.harm(t, s, u, AD.Faction.CIV_FIRST + int(w[1]))
		t.check(hurt == ([false, false, false, false] if shield else [true, true, true, true]), "shield %s: hurt [soldier, hero, wall, shell] = %s" % [shield, hurt])
		while s.tick < from + 31:
			s.step()
		t.check(_state(s, w[1]) == (St.LEAVE if shield else St.HERE), "shield %s: state %d after a second" % [shield, _state(s, w[1])])

## away-fix 10: pulling the plug ends no attack. Inside the five minutes a host arrives and stays as for anybody else; once
## the real shield is up it goes, on the march as at the town.
func test_war_quick_leave_stops_nothing(t) -> void:
	for past in [false, true]:
		var w := _here(t)
		var s = w[0]
		if s == null or _state(s, w[1]) != St.HERE:
			return
		s.players[0].present = false
		s.raids.set_presence(0, false, s.tick)
		if past:
			s.raids.past_grace(0, s.tick)
		var from: int = s.tick
		while s.tick < from + 31:
			s.step()
		t.check(_state(s, w[1]) == (St.LEAVE if past else St.HERE), "at the town, past the grace %s: state %d" % [past, _state(s, w[1])])
		w = _world(t)
		s = w[0]
		_anger(s, w[1])
		t.check(_go(t, s, s.tick + 12 * DAY, w[1], St.MARCH), "on the road (state %d)" % _state(s, w[1]))
		var r: Dictionary = s.civ_war.rows[w[1]]
		s.tick = int(r.arrive_tick)
		s.players[0].present = false
		s.raids.set_presence(0, false, s.tick)
		if past:
			s.raids.past_grace(0, s.tick)
		s.civ_war._step_march(s, r, s.civs.life.civ[w[1]], false, s.tick)
		t.check((int(r.state) == St.HERE) == (not past), "arriving, past the grace %s: state %d" % [past, r.state])
