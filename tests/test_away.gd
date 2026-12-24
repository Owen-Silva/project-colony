extends RefCounted
## v0.3.1 "a fair world for the friend who is away": the shield of who left last, offers that wait, tribute that rests,
## towns with nobody left, "while you were away".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Rel = preload("res://sim/army/relations.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const TL = preload("res://tests/test_letters.gd")
const TCD = preload("res://tests/test_civ_diplo.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const TP = preload("res://tests/test_pacts.gd")
const TD = preload("res://tests/test_deals.gd")
const Deals = preload("res://sim/deals.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Rig = preload("res://tests/net_rig.gd")
const DAY := Defs.DAY_TICKS

static func _host(s, cmds: Array) -> void:
	for c in cmds:
		c["by"] = -1
	WB._apply_now(s, cmds)

static func _steps(s, n: int) -> void:
	for i in n:
		s.step()

## The shield of who is away, asked in both places that keep it (raids and creatures; fights between players).
static func _safe(s, pid: int) -> Array:
	return [s.raids.colony_offline_reduced(pid, s.tick), s.relations.shielded(pid, s.tick)]

static func _same_after_load(t, s, n: int, what: String) -> void:
	var copy = WB._roundtrip(t, s, what)
	for pid in s.players.size():
		t.check(_safe(copy, pid) == _safe(s, pid), "%s: a loaded world gives pid %d another shield" % [what, pid])
	_steps(s, n)
	_steps(copy, n)
	t.check(copy.state_hash() == s.state_hash(), "%s: diverged %d ticks after a load" % [what, n])

# --- 1. The last one to leave is safe when the next one logs in ---------------------------------------------------

func test_away_last_to_leave_is_safe(t) -> void:
	var r: Array = WB._duo(t, 7311)
	if r.is_empty():
		return
	var s = r[0]
	_steps(s, 20)
	_host(s, [Commands.player_offline(0, 0)])
	_steps(s, 5)
	_host(s, [Commands.player_offline(0, 1)])
	_steps(s, 3)
	t.check(_safe(s, 1) == [false, false], "the grace after leaving is gone altogether")
	_host(s, [Commands.player_online(0, 0)])
	t.check(_safe(s, 1) == [true, true], "nobody was on, pid 0 came in: pid 1 has no shield, got %s" % [_safe(s, 1)])
	t.check(_safe(s, 0) == [false, false], "pid 0 got a shield for leaving and coming back, got %s" % [_safe(s, 0)])
	_same_after_load(t, s, 40, "one is back")
	t.check(_safe(s, 1) == [true, true], "the shield of pid 1 went away by itself")
	_host(s, [Commands.player_online(0, 1)])
	# (he was gone for three ticks of this world: the shield was for his absence, and buys him no return window)
	t.check(_safe(s, 1) == [false, false], "pid 1 was hardly away and came back with a shield, got %s" % [_safe(s, 1)])
	_steps(s, 5)
	_host(s, [Commands.player_offline(0, 1)])
	_steps(s, Rel.RETURN_WINDOW_TICKS / 100)
	t.check(not s.raids.cols.is_empty() and s.relations.shield_state(1, s.tick) == 1,
		"pid 1 dropped while pid 0 plays: five minutes of grace as ever, got state %d" % s.relations.shield_state(1, s.tick))

## The world was shut with his friend on, and is opened again: he may have left hours ago, so no five minutes to rob him in.
## Asked of a real host and a real server (net/session.gd start_host).
func test_away_reopened_world(t) -> void:
	for server in [false, true]:
		var how := "server" if server else "host"
		var r: Array = WB._duo(t, 7311)
		if r.is_empty():
			return
		var s = r[0]
		_steps(s, 20)
		s._enter_player(s.players[1])             # pid 1 stands somewhere that is not his way home
		var h: Vector2i = s.players[1].colony.home
		for dx in range(5, 60):
			var x := posmod(h.x + dx, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
			if s.hero_swim_free(x, s.hero_y):
				s.hero_x = x
				s.prev_x = x
				break
		s._enter_player(s.players[0])
		var stood: Vector2i = s.hero_tile_for(1)
		t.check(s.players[1].present and _safe(s, 1) == [false, false], how + ": he plays")
		var q = _reopen(t, s, server, how + "_1")
		if q == null:
			return
		t.check(not q.players[1].present and _safe(q, 1) == [true, true] and q.away(1), "%s: opened without him, no shield: %s" % [how, _safe(q, 1)])
		t.check(_safe(q, 0) == [server, server], "%s: pid 0 has %s" % [how, _safe(q, 0)])
		_same_after_load(t, q, 40, how + ": opened")
		q = _reopen(t, q, server, how + "_2")      # once more: the same for both
		if q == null:
			return
		t.check(_safe(q, 0) == [server, server] and _safe(q, 1) == [true, true], "%s, opened twice: %s %s" % [how, _safe(q, 0), _safe(q, 1)])
		var late = WB._roundtrip(t, q, how + ": for later")
		_steps(q, 600)
		_host(q, [Commands.player_online(0, 1)])   # he joins again at once: nothing lost, nothing won
		t.check(_safe(q, 1) == [false, false], "%s: back within the five minutes with a shield: %s" % [how, _safe(q, 1)])
		t.check(q.hero_tile_for(1) == stood, "%s: he stands at %s, left at %s" % [how, q.hero_tile_for(1), stood])
		_same_after_load(t, q, 40, how + ": he is back")
		late.tick += Rel.OFFLINE_GRACE_TICKS       # another friend, after a real absence: the return window as ever
		t.check(_safe(late, 1) == [true, true], how + ": the shield stays after the five minutes")
		_host(late, [Commands.player_online(0, 1)])
		t.check(late.relations.shield_state(1, late.tick) == 3 and _safe(late, 1) == [true, true], how + ": no return window after a real absence")

## s saved, loaded and opened by a host or a server on this machine for a few turns; null = it did not start.
static func _reopen(t, s, server: bool, name: String):
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", name + ": it loads")
	var rig = Rig.new(t, "away_open_" + name, server, q)
	if rig.h == null:
		return null
	t.check(rig.turns(4), name + ": the turns run")
	q = rig.h.ls.sim
	rig.stop()
	return q

func test_away_drop_and_return_alone(t) -> void:
	var r: Array = WB._duo(t, 7311)
	if r.is_empty():
		return
	var s = r[0]
	_steps(s, 10)
	_host(s, [Commands.player_offline(0, 1)])
	_steps(s, 10)
	# pid 0 stays on: somebody else's command and a second "online" for who is on change nothing
	_host(s, [Commands.player_online(0, 0)])
	t.check(_safe(s, 1) == [false, false], "pid 1 dropped while pid 0 plays: no shield before the five minutes")
	# the last one drops and is back at once: his friend counts as away, he himself gets nothing for it
	_host(s, [Commands.player_offline(0, 0)])
	_steps(s, 2)
	_host(s, [Commands.player_online(0, 0)])
	t.check(_safe(s, 0) == [false, false] and _safe(s, 1) == [true, true], "0 and 1: %s %s" % [_safe(s, 0), _safe(s, 1)])

func test_away_new_player_on_an_empty_server(t) -> void:
	var r: Array = WB._duo(t, 7311)
	if r.is_empty():
		return
	var s = r[0]
	_steps(s, 10)
	_host(s, [Commands.player_offline(0, 0), Commands.player_offline(0, 1)])
	_steps(s, 2)
	_host(s, [Commands.player_join(0, 2, "Mia", "Free Folk", 2)])
	t.check(_safe(s, 0) == [true, true] and _safe(s, 1) == [true, true],
		"a new player came to an empty server: %s %s" % [_safe(s, 0), _safe(s, 1)])

## away-fix 6: a save from before the clocks stood still: an offer to who was offline keeps what it had left at the load
## (it got a whole new day, or was gone one tick after his return).
func test_away_old_save_offers_keep_their_time(t) -> void:
	var s = TD._stocked(t, WB.SEED_B)
	if s == null:
		return
	TP._open(s)
	TP._pact(s, 0, 1, "offer", "peace")
	TD._offer(s)
	TD._walk_all(s)
	var d: Dictionary = s.deals.deals[-1]
	t.check(String(d.state) == "waiting" and s.relations.offer_of(0, 1) != 0, "two offers wait: " + String(d.state))
	_host(s, [Commands.player_offline(0, 1)])
	var o: int = (0 * Rel.PLAYERS + 1) * Rel.S_N + Rel.S_UNTIL
	d.until = s.tick + 700                                # the clocks as the old version kept them
	s.relations.pacts[o] = s.tick + 900
	s.relations._pact_derive()
	s.deals._reschedule()
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "it loads")
	for i in 2:
		var e: Dictionary = q.deals.deals[-1]
		t.check(Deals.rests(e) and q.deals.left(e, q.tick) == 700, "load %d: the deal has %d of 700 ticks left" % [i, q.deals.left(e, q.tick)])
		t.check(q.relations.offer_rests(0, 1) and q.relations.offer_left(0, 1, q.tick) == 900, "load %d: the peace offer has %d of 900" % [i, q.relations.offer_left(0, 1, q.tick)])
		if i == 0:
			_steps(q, 40)
			var again = Sim.new()
			SaveSystem.from_json(SaveSystem.to_json(q, 1), again)
			t.check(again.state_hash() == q.state_hash(), "a newer save is changed by the load")
			q = again
	_host(q, [Commands.player_online(0, 1)])
	t.check(int(q.deals.deals[-1].until) == q.tick + 700 and q.relations.offer_left(0, 1, q.tick) == 900, "back: the clocks go on")

## An offer to who is only away waits; one to a banned player ends (the host's command), and its sender hears it.
func test_away_offers_to_a_banned_player_end(t) -> void:
	var s = TD._stocked(t, WB.SEED_B)
	if s == null:
		return
	TP._open(s)
	TP._pact(s, 0, 1, "offer", "peace")
	TD._offer(s)
	TD._walk_all(s)
	_host(s, [Commands.player_offline(0, 1)])
	_steps(s, 5)
	t.check(Deals.is_open(s.deals.deals[-1]) and s.relations.offer_of(0, 1) != 0, "he is only away and the offers are gone")
	_host(s, [{"type": "player_banned", "tick": 0, "pid": 1}])
	t.check(not Deals.is_open(s.deals.deals[-1]), "the trade offer to a banned player still waits")
	t.check(s.relations.offer_of(0, 1) == 0, "the peace offer to a banned player still waits")
	t.check(_said(s, "that player is banned", 0) == 2, "its sender heard %d of 2" % _said(s, "that player is banned", 0))
	_same_after_load(t, s, 40, "after the ban")

## And one from a banned player: nobody can say yes to it any more.
func test_away_offers_from_a_banned_player_end(t) -> void:
	var s = TD._stocked(t, WB.SEED_B)
	if s == null:
		return
	TP._open(s)
	TP._pact(s, 0, 1, "offer", "peace")
	TD._offer(s)
	TD._walk_all(s)
	_host(s, [Commands.player_offline(0, 1)])
	_steps(s, 5)
	t.check(Deals.is_open(s.deals.deals[-1]) and s.relations.offer_of(0, 1) != 0, "two offers wait for him")
	_host(s, [{"type": "player_banned", "tick": 0, "pid": 0}])
	_same_after_load(t, s, 40, "after the ban of the sender")
	_host(s, [Commands.player_online(0, 1)])
	t.check(not Deals.is_open(s.deals.deals[-1]), "a trade offer from a banned player still waits")
	t.check(s.relations.offer_of(0, 1) == 0, "a peace offer from a banned player still waits")
	t.check(_said(s, "that player is banned", 1) == 2, "he heard %d of 2" % _said(s, "that player is banned", 1))
	TP._pact(s, 1, 0, "accept", "peace")
	t.check(s.relations.pact_of(0, 1) == 0, "peace with somebody who can never come back")

# --- 3. Tribute rests while you are away --------------------------------------------------------------------------

## Two players who know the first civilization, pid 1 with `food` food; [sim, civ id], or [] when there is no such world.
static func _paying(t, food: int) -> Array:
	var s = TL._duo(t, 77, false)
	if s == null:
		return []
	var cid: int = s.civs.civ_ids()[0]
	for p in s.players:
		p.trade.meet(s, cid, "test")
	var c = s.players[1].colony
	c.withdraw(Defs.Res.FOOD, int(c.stock[Defs.Res.FOOD]))
	if food > 0:
		c.deposit_goods(Defs.Res.FOOD, food)
	return [s, cid]

func test_away_tribute_rests(t) -> void:
	for side in 2:                            # 0 = he pays them, 1 = they pay him
		var r := _paying(t, 60)
		if r.is_empty():
			return
		var s = r[0]
		var cid: int = r[1]
		var c = s.players[1].colony
		s.civs.player_trade(cid, 100000000, 0, 0, s.tick)  # (a civ pays from what it has to spare)
		var d := TCD._signed(s, cid, [{"k": "tribute", "s": side, "n": 5, "res": "food"}, {"k": "peace"}], 20, 0, 1)
		t.check(String(d.state) == "signed", "side %d: signed" % side)
		var have := int(c.stock[Defs.Res.FOOD])
		TCD._run(s, s.tick + DAY)
		var moved := int(c.stock[Defs.Res.FOOD]) - have
		t.check(moved == (-5 if side == 0 else 5), "side %d: a day with him here moves 5 food, got %d" % [side, moved])
		_host(s, [Commands.player_offline(0, 1)])
		TCD._run(s, s.tick + Rel.OFFLINE_GRACE_TICKS)      # (a tribute day inside the grace is paid as ever)
		have = int(c.stock[Defs.Res.FOOD])
		var until := int(d.until)
		TCD._run(s, s.tick + 3 * DAY)
		t.check(int(c.stock[Defs.Res.FOOD]) == have, "side %d: food moved while he was away: %d, had %d" % [side, c.stock[Defs.Res.FOOD], have])
		t.check(int(d.until) == until + 3 * DAY, "side %d: the term ran on: %d days more" % [side, (int(d.until) - until) / DAY])
		t.check(TCD._news(s, "rests while you are away", 1) == 1, "side %d: said %d times" % [side, TCD._news(s, "rests while you are away", 1)])
		s.civs.player_trade(cid, 100000000, 0, 0, s.tick)
		var copy = WB._roundtrip(t, s, "tribute rests")
		_host(s, [Commands.player_online(0, 1)])
		_host(copy, [Commands.player_online(0, 1)])
		TCD._run(s, s.tick + DAY)
		TCD._run(copy, copy.tick + DAY)
		t.check(absi(int(c.stock[Defs.Res.FOOD]) - have) == 5 and int(d.until) == until + 3 * DAY, "side %d: it goes on when he is back" % side)
		t.check(copy.state_hash() == s.state_hash(), "side %d: diverged after a load" % side)

func test_away_no_missed_day(t) -> void:
	var r := _paying(t, 0)
	if r.is_empty():
		return
	var s = r[0]
	var cid: int = r[1]
	var d := TCD._signed(s, cid, [{"k": "tribute", "s": 0, "n": 20, "res": "food"}, {"k": "peace"}], 20, 0, 1)
	_host(s, [Commands.player_offline(0, 1)])
	s.tick += Rel.OFFLINE_GRACE_TICKS + 1                  # (no tribute day inside the grace)
	s.diplo._after(s, s.tick)
	TCD._run(s, s.tick + 6 * DAY)
	t.check(String(d.state) == "signed" and s.diplo.at_peace(cid, 1), "the peace broke while he was away: " + String(d.state))
	t.check(TCD._news(s, "could not pay", 1) == 0, "a missed day was counted")
	_host(s, [Commands.player_online(0, 1)])
	TCD._run(s, s.tick + 2 * DAY)
	t.check(String(d.state) == "broken" and String(d.why) == "unpaid", "with him here two short days break it as ever: " + String(d.state))
	# the warning that follows: his day to sign waits for him
	var w: Array = s.diplo.rows[cid * 8 + 1]
	w[Diplo.GRUDGE] = 100
	w[Diplo.ST] = -90
	w[Diplo.WARN] = s.tick
	_host(s, [Commands.player_offline(0, 1)])
	for i in 4:
		TCD._run(s, s.tick + DAY)
		w[Diplo.GRUDGE] = 100
	t.check(int(w[Diplo.WAR]) == 0 and int(w[Diplo.WARN]) > 0, "war on a colony whose player is away: %s" % [w])
	_host(s, [Commands.player_online(0, 1)])
	for i in 3:
		TCD._run(s, s.tick + DAY)
		w[Diplo.GRUDGE] = 100
	t.check(int(w[Diplo.WAR]) == 1, "he is back and does nothing about it: war as ever, %s" % [w])

## away-fix 5: one day on which two goods of one agreement stay unpaid is one missed day, said once. Each agreement
## counts for itself, and a loaded copy goes on the same.
func test_away_two_goods_one_missed_day(t) -> void:
	for split in [false, true]:
		var what := "two agreements" if split else "one agreement"
		var r := _paying(t, 0)
		if r.is_empty():
			return
		var s = r[0]
		var cid: int = r[1]
		var c = s.players[1].colony
		c.withdraw(Defs.Res.LOGS, int(c.stock[Defs.Res.LOGS]))
		var food := {"k": "tribute", "s": 0, "n": 20, "res": "food"}
		var logs := {"k": "tribute", "s": 0, "n": 20, "res": "logs"}
		var ds: Array = [TCD._signed(s, cid, [food, {"k": "peace"}], 20, 0, 1), TCD._signed(s, cid, [logs], 20, 0, 1)] if split \
			else [TCD._signed(s, cid, [food, logs, {"k": "peace"}], 20, 0, 1)]
		for d in ds:
			t.check(String(d.state) == "signed", "%s: signed" % what)
		TCD._run(s, s.tick + DAY)
		t.check(int(c.stock[Defs.Res.FOOD]) < 20 and int(c.stock[Defs.Res.LOGS]) < 20, "%s: he had something to pay with" % what)
		for d in ds:
			t.check(String(d.state) == "signed" and (d.terms as Array).size() == (1 if split and d == ds[1] else 2 if split else 3),
				"%s: broken after one short day: %s %s" % [what, d.state, d.terms])
		t.check(TCD._news(s, "could not pay", 1) == ds.size(), "%s: said %d times" % [what, TCD._news(s, "could not pay", 1)])
		var copy = WB._roundtrip(t, s, what)
		TCD._run(s, s.tick + DAY)
		TCD._run(copy, copy.tick + DAY)
		for d in ds:
			t.check(String(d.state) == "broken" and String(d.why) == "unpaid", "%s: two short days break it: %s" % [what, d.state])
		t.check(copy.state_hash() == s.state_hash(), "%s: diverged after a load" % what)

## away-fix 3: a warning with half a day left when the shield went up has half a day left on the return, also when he is
## back just before the next civ day (it was war on that very tick).
func test_away_warning_keeps_its_time(t) -> void:
	var r := _paying(t, 0)
	if r.is_empty():
		return
	var s = r[0]
	var cid: int = r[1]
	var d := TCD._signed(s, cid, [{"k": "tribute", "s": 0, "n": 20, "res": "food"}, {"k": "peace"}], 20, 0, 1)
	TCD._run(s, s.tick + 3 * DAY)
	t.check(String(d.state) == "broken" and String(d.why) == "unpaid", "nothing to pay with: " + String(d.state))
	TCD._run(s, int(s.tick / DAY + 1) * DAY + Diplo.phase(cid))   # on a day of this civ (each has its own hour)
	var from: int = s.tick
	var w: Array = s.diplo.rows[cid * 8 + 1]
	w[Diplo.WAR] = 0
	w[Diplo.WARN] = from
	s.tick = from + DAY / 2 - Rel.OFFLINE_GRACE_TICKS     # the shield goes up half a day into the warning
	_host(s, [Commands.player_offline(0, 1)])
	for i in 4:
		_angry(w)
		TCD._run(s, from + (i + 1) * DAY)
	TCD._run(s, from + 5 * DAY - 10)
	t.check(int(w[Diplo.WAR]) == 0 and int(w[Diplo.WARN]) > 0, "away: %s" % [w])
	_host(s, [Commands.player_online(0, 1)])
	var left: int = int(w[Diplo.WARN]) + DAY - s.tick
	t.check(absi(left - DAY / 2) <= 1, "%d ticks left to sign, it was half a day (%d)" % [left, DAY / 2])
	_angry(w)
	var copy = WB._roundtrip(t, s, "a warning")
	for x in [s, copy]:
		var y: Array = x.diplo.rows[cid * 8 + 1]
		TCD._run(x, from + 5 * DAY)
		t.check(int(y[Diplo.WAR]) == 0, "war 10 ticks after he came back: %s" % [y])
		_angry(y)
		TCD._run(x, from + 6 * DAY)
		t.check(int(y[Diplo.WAR]) == 1, "and he did nothing about it: war as ever, %s" % [y])
	t.check(copy.state_hash() == s.state_hash(), "a loaded world went another way")

static func _angry(w: Array) -> void:
	w[Diplo.GRUDGE] = 100
	w[Diplo.ST] = -90

## away-fix 4: a line dropped in a fight is no way home. Back inside the grace he stands where he left; later, or when
## something was built on that spot, he starts at home.
func test_away_quick_return_is_no_way_home(t) -> void:
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	_steps(s, 5)
	var h = s.players[1].hero
	var home: Vector2i = s.players[1].colony.home
	var far := Vector2i.ZERO
	for x in range(20, 60):
		var at := Vector2i(Defs.wrap_x(home.x + x) * Defs.SUB + Defs.SUB / 2, home.y * Defs.SUB + Defs.SUB / 2)
		if s.hero_free(at.x, at.y):
			far = at
			break
	t.check(far != Vector2i.ZERO, "no open ground east of home")
	for gone in [30, Rel.OFFLINE_GRACE_TICKS - 1, Rel.OFFLINE_GRACE_TICKS]:
		h.x = far.x
		h.y = far.y
		_host(s, [Commands.player_offline(0, 1)])
		s.tick += gone
		_host(s, [Commands.player_online(0, 1)])
		var there: bool = h.x == far.x and h.y == far.y
		t.check(there == (gone < Rel.OFFLINE_GRACE_TICKS), "gone %d ticks: he stands at %s, he left at %s" % [gone, Vector2i(h.x, h.y) / Defs.SUB, far / Defs.SUB])
		t.check(s.players[1].present, "gone %d ticks: he is here" % gone)
	h.x = far.x
	h.y = far.y
	_host(s, [Commands.player_offline(0, 1)])
	s.world.blocked[Defs.tkey(far.x / Defs.SUB, far.y / Defs.SUB)] = 1
	_host(s, [Commands.player_online(0, 1)])
	t.check(h.x != far.x and s.hero_free(h.x, h.y), "he stands inside a building")

# --- 2. Offers between friends wait for the friend ----------------------------------------------------------------

func test_away_pact_offer_waits(t) -> void:
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	_steps(s, 5)
	TP._open(s)
	TP._pact(s, 0, 1, "offer", "peace")
	t.check(not s.relations.offer_rests(0, 1) and not PlayersPanel.pact_view(s, 0, 1).has("wait"), "pid 1 is here: a day to answer")
	s.tick += 1000
	_host(s, [Commands.player_offline(0, 1)])
	var left: int = Rel.PACT_OFFER_TICKS - 1000
	t.check(s.relations.offer_rests(0, 1) and s.relations.offer_left(0, 1, s.tick) == left, "left %d" % s.relations.offer_left(0, 1, s.tick))
	t.check(bool(PlayersPanel.pact_view(s, 0, 1).get("wait", false)), "the panel says it waits")
	s.tick += 5 * DAY
	s.relations.pact_step(s)
	t.check(s.relations.offer_of(0, 1) == Rel.PACT_PEACE and s.relations.offer_left(0, 1, s.tick) == left, "five days on: it ran out without him")
	var copy = WB._roundtrip(t, s, "an offer that waits")
	for w in [s, copy]:
		_host(w, [Commands.player_online(0, 1)])
		t.check(not w.relations.offer_rests(0, 1) and w.relations.offer_left(0, 1, w.tick) == left, "back: the clock goes on")
		w.tick += left - 1
		w.relations.pact_step(w)
		t.check(w.relations.offer_of(0, 1) == Rel.PACT_PEACE, "it stands to its last tick")
		w.tick += 1
		w.relations.pact_step(w)
		t.check(w.relations.offer_of(0, 1) == 0 and w.relations.pacts.is_empty(), "then it runs out")
	t.check(copy.state_hash() == s.state_hash(), "diverged after a load")
	# made while he is away: a full day from his return; the sender can take it back meanwhile
	_host(s, [Commands.player_offline(0, 1)])
	TP._pact(s, 0, 1, "offer", "ally")
	t.check(s.relations.offer_rests(0, 1) and s.relations.offer_left(0, 1, s.tick) == Rel.PACT_OFFER_TICKS, "a full day waits for him")
	TP._pact(s, 0, 1, "withdraw", "ally")
	t.check(s.relations.offer_of(0, 1) == 0 and s.relations.pacts.is_empty(), "taken back while he is away")
	# the sender's own absence changes nothing for who is here
	TP._pact(s, 1, 0, "offer", "peace")
	t.check(not s.relations.offer_rests(1, 0), "pid 0 is here to answer")

func test_away_trade_offer_waits(t) -> void:
	var s = TD._stocked(t, 707)
	if s == null:
		return
	var id := TD._offer(s)
	TD._walk_all(s)
	TD._home_all(s)
	var d: Dictionary = s.deals.deal(id)
	var left: int = s.deals.left(d, s.tick)
	_host(s, [Commands.player_offline(0, 1)])
	t.check(Deals.rests(d) and s.deals.left(d, s.tick) == left and s.deals.next_due == Deals.FAR, "it waits: %s" % [d])
	TD._adv(s, s.tick + 8 * DAY)
	t.check(String(d.state) == "waiting" and s.deals.left(d, s.tick) == left, "eight days on: " + String(d.state))
	t.check(s.deals.answer_refusal(s, 0, Commands.deal_withdraw(s.tick, id)) == "", "the sender can take it back")
	var copy = WB._roundtrip(t, s, "a trade offer that waits")
	for w in [s, copy]:
		_host(w, [Commands.player_online(0, 1)])
		var q: Dictionary = w.deals.deal(id)
		t.check(not Deals.rests(q) and w.deals.left(q, w.tick) == left, "back: the clock goes on")
		TD._adv(w, int(q.until))
		t.check(String(q.state) == "waiting", "it stands to its last tick")
		TD._adv(w, int(q.until) + 1)
		t.check(String(q.state) == "lapsed", "then it runs out")
	t.check(copy.state_hash() == s.state_hash(), "diverged after a load")
	# it arrives while he is away: three whole days from his return
	_host(s, [Commands.player_offline(0, 1)])
	id = TD._offer(s)
	TD._walk_all(s)
	d = s.deals.deal(id)
	t.check(String(d.state) == "waiting" and Deals.rests(d) and s.deals.left(d, s.tick) == 3 * DAY, "arrived: %s" % [d])
	TD._do(s, 0, Commands.deal_withdraw(s.tick, id))
	t.check(String(d.state) == "withdrawn", "taken back while he is away")

# --- 4b. A town with nobody left gets people again ----------------------------------------------------------------

const LANDED := "New settlers have landed"
const DC = preload("res://sim/citizens/defs_cit.gd")
const AD = preload("res://sim/army/army_defs.gd")

static func _all_die(c) -> void:
	for a in c.agents.duplicate():
		c._kill(a, "a test")

static func _said(s, words: String, pid: int) -> int:
	var n := 0
	for i in s.events.size():
		if String(s.events[i]).contains(words) and int(s.event_to[i]) == pid:
			n += 1
	return n

static func _world(diff: int, cit: bool):
	var s = Sim.new()
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = cit
	s.new_game(4242)
	Sim.citizens_new_worlds = was
	s.enqueue(Commands.set_difficulty(0, diff))
	_steps(s, 31)
	return s

func test_away_empty_town_lands_again(t) -> void:
	for cit in [true, false]:
		for diff in 3:
			var what := "citizens %s, difficulty %d" % [cit, diff]
			var s = _world(diff, cit)
			var c = s.colony
			var people: int = int(DC.party(diff)["people"]) if cit else Defs.START_COLONISTS
			t.check(c.agents.size() == people and (c.cit != null) == cit, "%s: it starts with %d" % [what, c.agents.size()])
			t.check(not c.to_dict().has("relief") and not c.canonical_keys().has("relief"), "%s: a living town has the field" % what)
			for round_no in 2:                       # it happens again when they die too
				c.withdraw(Defs.Res.FOOD, int(c.stock[Defs.Res.FOOD]))
				c.hunger = 3
				_all_die(c)
				var blds: int = c.buildings.size()
				_steps(s, 30)
				t.check(c.relief > s.tick + DAY - 31 and c.relief <= s.tick + DAY, "%s: due %d at %d" % [what, c.relief, s.tick])
				t.check(c.canonical_keys().has("relief") and c.canonical_part("relief") == str(c.relief), "%s: not in the hash" % what)
				c.relief = s.tick + 60               # (a day of waiting, cut short)
				var had: PackedInt32Array = PackedInt32Array(c.stock)
				var copy = WB._roundtrip(t, s, what)
				_steps(s, 29)
				t.check(c.agents.is_empty(), "%s: they came early" % what)
				var next: int = c.next_id
				_steps(s, 61)
				_steps(copy, 90)
				t.check(copy.state_hash() == s.state_hash(), "%s: diverged after a load" % what)
				t.check(c.agents.size() == people, "%s: %d came, not %d" % [what, c.agents.size(), people])
				t.check(c.relief == 0 and not c.to_dict().has("relief"), "%s: the wait is not over" % what)
				t.check(c.hunger == 0 and c.buildings.size() == blds, "%s: hunger %d, %d buildings of %d" % [what, c.hunger, c.buildings.size(), blds])
				t.check(c.next_id >= next + people, "%s: old ids came back" % what)
				for i in had.size():
					t.check(int(c.stock[i]) >= had[i] or i == Defs.Res.FOOD, "%s: goods %d went away" % [what, i])
				if cit:
					var fams: Array = DC.party(diff)["families"]
					var homes := {}
					for a in c.agents:
						homes[c.cit.household_of(int(a.id))] = true
					t.check(not homes.has(0) and homes.size() == fams.size(), "%s: families %s" % [what, homes.keys()])
			t.check(_said(s, LANDED, 0) >= 1, "%s: nothing was said" % what)

func test_away_empty_town_waits_a_day(t) -> void:
	var s = _world(Defs.Difficulty.CHILL, true)
	var c = s.colony
	_all_die(c)
	_steps(s, 30)
	var due: int = c.relief
	_steps(s, due - s.tick - 1)
	t.check(c.agents.is_empty() and c.relief == due, "the wait moved: %d, was %d" % [c.relief, due])
	_steps(s, 31)
	t.check(c.agents.size() == int(DC.party(Defs.Difficulty.CHILL)["people"]), "a day later: %d people" % c.agents.size())

func test_away_empty_town_not_when_someone_lives(t) -> void:
	var s = _world(Defs.Difficulty.CHILL, true)
	var c = s.colony
	_all_die(c)
	c.couriers = 1                                   # on the road with a letter: he comes home
	_steps(s, 60)
	t.check(c.relief == 0, "a courier is alive")
	c.couriers = 0
	_steps(s, 60)
	t.check(c.relief > 0, "nobody is")
	# Hard with the hero down is lost, as ever
	s = _world(Defs.Difficulty.HARD, true)
	c = s.colony
	_all_die(c)
	_steps(s, 60)
	c.relief = s.tick + 60
	s.hurt_hero(100000, "a test")
	_steps(s, 120)
	t.check(s.game_over and c.agents.is_empty() and c.relief == 0, "a lost colony got people: over %s, %d" % [s.game_over, c.agents.size()])

func test_away_empty_town_under_attack(t) -> void:
	var r: Array = WB._duo(t, WB.SEED_B)
	if r.is_empty():
		return
	var s = r[0]
	var c = s.players[1].colony
	_steps(s, 31)
	_host(s, [Commands.player_offline(0, 1)])
	s.relations.past_grace(1, s.tick)
	s.raids.past_grace(1, s.tick)
	_all_die(c)
	_steps(s, 31)
	t.check(c.relief > 0 and s.away(1), "nobody left, and he is away")
	c.relief = s.tick
	var at: Vector2i = WB._free_run(s, c, 2)
	var u: int = s.army.spawn("militia", AD.Faction.BANDIT, at.x * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	t.check(s._foes_in(c), "a bandit at the stores is an attack")
	t.check(not s._foes_in(s.players[0].colony), "the other town has none")
	var had: int = c.relief
	s._enter_player(s.players[1])
	s._relief()
	t.check(c.agents.is_empty() and c.relief == had, "they landed in the middle of an attack")
	s._leave_player()
	var copy = WB._roundtrip(t, s, "waiting for the attackers to go")
	t.check(copy.players[1].colony.relief == had, "the wait was not saved")
	s.army.kill(u)
	_steps(s, 31)
	t.check(c.agents.size() == Defs.START_COLONISTS, "the attackers are gone: %d people" % c.agents.size())
	t.check(_said(s, LANDED, 1) == 1 and _said(s, LANDED, 0) == 0, "told: him %d, the other %d" % [_said(s, LANDED, 1), _said(s, LANDED, 0)])
	# back at his desk he gets them at once, attack or not
	_host(s, [Commands.player_online(0, 1)])
	_all_die(c)
	_steps(s, 31)
	c.relief = s.tick
	s.army.spawn("militia", AD.Faction.BANDIT, at.x * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	s._enter_player(s.players[1])
	s._relief()
	s._leave_player()
	t.check(c.agents.size() == Defs.START_COLONISTS, "he is here: %d people" % c.agents.size())
