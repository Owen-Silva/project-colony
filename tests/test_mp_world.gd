extends RefCounted
## Lane MP-WORLD (civs / trade / families half; net/MP_CONTRACT.md 7): AI civs see EVERY player colony. Migrant
## groups walk to `-1 - pid` (old saves' -1 = pid 0), each player's trade meets and caravans on its own, families'
## seeds are salted per pid, toasts go to the right player (sim.event_to), civ_name resolves a player's virtual civ
## id, and the single-player call shapes (one colony, or a one-colony list) give the same state bit for bit.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const CivLife = preload("res://sim/civs/civ_life.gd")
const Trade = preload("res://sim/trade.gd")
const Player = preload("res://sim/player.gd")
const R = Defs.Res

const DAY := LC.DAY_TICKS
const YEAR := LC.YEAR_TICKS
const SEED := 4242

class Col extends RefCounted:
	var home := Vector2i.ZERO
	var families = null

class Fam extends RefCounted:
	var pull := 90
	var got: Array = []
	func pull_score() -> int:
		return pull
	func accept_migrants(group: Dictionary) -> int:
		got.append(group.duplicate())
		return int(group.adults) + int(group.children) + int(group.elders)

static func _col(x: int, pull: int = 90) -> Col:
	var c := Col.new()
	c.home = Vector2i(x, 4000)
	var f := Fam.new()
	f.pull = pull
	c.families = f
	return c

## Two calm civs far apart: West (x 1000) next to colony 0, East (x 6000) next to colony 1 (each out of the
## other colony's PLAYER_MIGRATION_RANGE), so the frontier draw sends each civ's young adults to its own neighbour.
static func _two_life() -> CivLife:
	var l := CivLife.new()
	l.add_civ(0, {"name": "West", "x": 1000, "y": 5000, "tech0": 2, "tech_steps": [], "room": 900, "pop": 300, "fert": 120, "mat": 100})
	l.add_civ(1, {"name": "East", "x": 6000, "y": 5000, "tech0": 2, "tech_steps": [], "room": 900, "pop": 300, "fert": 120, "mat": 100})
	l.finish(4321, 0)
	l.rain_override = 100
	return l

## The crisis shape of test_civ_life: Dry (rain 10, famine) sends people out, Roomy may take the refused.
static func _dry_life() -> CivLife:
	var l := CivLife.new()
	l.add_civ(0, {"name": "Dry", "x": 1000, "y": 5000, "tech0": 1, "tech_steps": [], "room": 300, "pop": 200, "fert": 70, "mat": 100})
	l.add_civ(1, {"name": "Roomy", "x": 1500, "y": 5000, "tech0": 1, "tech_steps": [], "room": 900, "pop": 100, "fert": 100, "mat": 100})
	l.finish(1234, 0)
	l.rain_civ[0] = 10
	return l

static func _group(from: int, to: int, arrive: int, gid: int) -> Dictionary:
	return {"from": from, "to": to, "adults": 3, "children": 1, "elders": 0, "reason": "famine", "arrive": arrive,
		"home": false, "x": 1000, "y": 5000, "tried": [from, to], "gid": gid}

# --- civ_life with stub colonies ----------------------------------------------------------------

func test_mp_world_migrants_reach_both_colonies(t) -> void:
	var l := _two_life()
	l.player_names = ["Ann's colony", "Free Folk"]
	var c0 := _col(1000)
	var c1 := _col(6000)
	var cols := [c0, c1]
	var dests := {}
	var tick := 0
	while tick < YEAR:
		tick = l.next_due
		l.step(tick, cols)
		for g in l.groups:
			if not bool(g.home):
				dests[int(g.to)] = true
	var f0: Fam = c0.families
	var f1: Fam = c1.families
	t.check(dests.has(-1) and dests.has(-2), "groups walked to both colonies (-1 and -2): %s" % [dests.keys()])
	t.check(not f0.got.is_empty() and not f1.got.is_empty(), "both families got arrivals (%d, %d)" % [f0.got.size(), f1.got.size()])
	var ok := true
	for g in f0.got:
		ok = ok and int(g.from) == 0
	for g in f1.got:
		ok = ok and int(g.from) == 1
	t.check(ok, "each colony's arrivals came from its own neighbour civ")
	t.check(l.player_received == _people(f0.got) + _people(f1.got), "player_received counts both colonies (%d)" % l.player_received)
	var said := [false, false]
	for e in l.news:
		said[0] = said[0] or String(e[3]).contains("for Ann's colony")
		said[1] = said[1] or String(e[3]).contains("for Free Folk")
	t.check(said[0] and said[1], "shared news names each player's colony (player_names)")
	t.check(l._cols.size() == 1 and l._cols[0] == null, "no colony held between steps")
	# deterministic: the same year again
	var l2 := _two_life()
	l2.player_names = ["Ann's colony", "Free Folk"]
	var d0 := _col(1000)
	var d1 := _col(6000)
	l2.advance_to(tick, [d0, d1])
	t.check(JSON.stringify(l.to_save()) == JSON.stringify(l2.to_save()), "same inputs, same civ life (step loop = advance_to)")

static func _people(got: Array) -> int:
	var n := 0
	for g in got:
		n += int(g.adults) + int(g.children) + int(g.elders)
	return n

func test_mp_world_group_dest_routing_and_old_save(t) -> void:
	var l := _two_life()
	l.frontier = false
	var arrive := 50
	l.groups.append(_group(0, -1, arrive, 900))     # an old save's group: -1 = the (only) player = pid 0
	l.groups.append(_group(1, -2, arrive + 1, 901))
	var d: Dictionary = JSON.parse_string(JSON.stringify(l.to_save()))
	var l2 := _two_life()
	l2.frontier = false
	t.check(l2.from_save(d), "the save loads")
	t.check(l2.groups.size() == 2 and int(l2.groups[0].to) == -1 and int(l2.groups[1].to) == -2, "destinations kept through a save")
	l2.next_due = mini(l2.next_due, arrive)
	var c0 := _col(1000)
	var c1 := _col(6000)
	l2.advance_to(arrive + 1, [c0, c1])
	var f0: Fam = c0.families
	var f1: Fam = c1.families
	t.check(f0.got.size() == 1 and int(f0.got[0].from) == 0, "to -1 reached pid 0 (%d groups)" % f0.got.size())
	t.check(f1.got.size() == 1 and int(f1.got[0].from) == 1, "to -2 reached pid 1 (%d groups)" % f1.got.size())
	t.check(CivLife.dest_of(0) == CivLife.PLAYER and CivLife.dest_of(3) == -4 and CivLife.pid_of_dest(-4) == 3 \
		and CivLife.pid_of_dest(5) == -1, "dest_of / pid_of_dest")
	# single player (one colony, not a list): -1 still reaches it; a -2 group finds no colony and is refused
	var l3 := _two_life()
	l3.frontier = false
	l3.groups.append(_group(0, -1, arrive, 900))
	l3.next_due = mini(l3.next_due, arrive)
	var c := _col(1000)
	l3.advance_to(arrive, c)
	t.check((c.families as Fam).got.size() == 1, "single colony: the -1 group arrived")

func test_mp_world_n1_list_equals_single(t) -> void:
	for mk in ["two", "dry"]:
		var la: CivLife = _two_life() if mk == "two" else _dry_life()
		var lb: CivLife = _two_life() if mk == "two" else _dry_life()
		var ca := _col(1000)
		var cb := _col(1000)
		la.advance_to(YEAR, ca)
		lb.advance_to(YEAR, [cb])
		var fa: Fam = ca.families
		var fb: Fam = cb.families
		t.check(JSON.stringify(la.to_save()) == JSON.stringify(lb.to_save()) and JSON.stringify(fa.got) == JSON.stringify(fb.got),
			"%s: one colony == a one-colony list over a year (%d arrivals)" % [mk, fa.got.size()])
		t.check(not fa.got.is_empty(), "%s: the year moved people to the colony" % mk)
		# no colony at all: null == []-less single shape
		var ln: CivLife = _two_life() if mk == "two" else _dry_life()
		ln.advance_to(YEAR / 4, null)
		t.check(ln.player_received == 0, "%s: no colony, nobody received" % mk)

# --- The full sim, two players --------------------------------------------------------------------

static func _duo(t, seed: int = SEED):
	var s = Sim.new()
	s.new_game(seed)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "a second player landed")
	return s if p != null else null

## Steps every player's trade in due order (no acting switch: trade must find its own player's colony).
static func _run_trades(s, until: int) -> void:
	var guard := 0
	while guard < 100000:
		guard += 1
		var due := 1 << 60
		for p in s.players:
			due = mini(due, int(p.trade.next_due))
		if due > until:
			break
		s.tick = maxi(s.tick, due)
		for p in s.players:
			if int(p.trade.next_due) <= s.tick:
				p.trade.step(s)
	s.tick = maxi(s.tick, until)

static func _nearest(s, tr) -> int:
	var best := -1
	var bd := 1 << 30
	for cid in s.civs.civ_ids():
		var dd: int = tr.dist_of(cid)
		if dd >= 0 and dd < bd and s.civs.life.civ[cid].alive:
			bd = dd
			best = int(cid)
	return best

static func _last_to(s, prefix: String) -> int:
	for i in range(s.events.size() - 1, -1, -1):
		if String(s.events[i]).begins_with(prefix):
			return int(s.event_to[i])
	return -99

func test_mp_world_trade_and_events_per_player(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var p0 = s.players[0]
	var p1 = s.players[1]
	t.check(int(p0.trade.pid) == 0 and int(p1.trade.pid) == 1, "each trade knows its player (%d, %d)" % [p0.trade.pid, p1.trade.pid])
	t.check(p0.trade != p1.trade and p0.families != p1.families, "separate trade and families per player")
	var a: int = s.civs.civ_ids()[0]
	t.check(p0.trade.dist_of(a) != p1.trade.dist_of(a), "road distances from each player's own home (%d, %d)" % [p0.trade.dist_of(a), p1.trade.dist_of(a)])
	# contact by migrants: a group walking to pid 1 (-2) meets player 1 only
	s.civs.life.groups.append(_group(a, CivLife.dest_of(1), s.tick + 30, 999))
	var road: Array = s.civs.groups_on_road()
	t.check(not road.is_empty() and int(road[-1].pid) == 1, "groups_on_road names the player it walks to")
	_run_trades(s, s.tick + Trade.CONTACT_TICKS)
	t.check(p1.trade.is_met(a) and String(p1.trade.met[a][1]) == "migrants", "player 1 met civ %d by its migrants: %s" % [a, p1.trade.met.get(a)])
	t.check(not p0.trade.met.has(a) or String(p0.trade.met[a][1]) != "migrants", "player 0 did not meet them by those migrants")
	t.check(_last_to(s, "You met") == 1, "the meeting toast went to pid 1 (to %d)" % _last_to(s, "You met"))
	s.civs.life.groups.clear()
	# caravans to both colonies: each meets its nearest civ, both stocked, the long road shortened
	var got := [0, 0]
	for p in s.players:
		var cid := _nearest(s, p.trade)
		t.check(cid >= 0 and p.trade.dist_of(cid) <= Trade.CARAVAN_RANGE, "pid %d has a civ in caravan range (%d tiles)" % [p.pid, p.trade.dist_of(cid)])
		if cid < 0:
			return
		if not p.trade.is_met(cid):
			p.trade.meet(s, cid, "explored")
			t.check(_last_to(s, "You met") == int(p.pid), "pid %d's meeting toast went to pid %d" % [p.pid, _last_to(s, "You met")])
		var c = s.civs.life.civ[cid]
		c.food = maxi(int(c.need), 1000) * 20
		c.goods = 0
		c.wealth = 1000000
		p.colony.stock[R.LOGS] = 150
		p.colony.stock[R.FOOD] = 20
		p.colony.stock[R.STONE] = 10
		p.trade.far_ticks = 1
	var start: int = s.tick
	var logs0 := [int(p0.colony.stock[R.LOGS]), int(p1.colony.stock[R.LOGS])]
	_run_trades(s, start + 3 * DAY)
	for p in s.players:
		got[p.pid] = p.trade.deals.size()
	t.check(got[0] >= 1 and got[1] >= 1, "caravans traded with both colonies (%d, %d deals)" % [got[0], got[1]])
	t.check(int(p1.colony.stock[R.LOGS]) != logs0[1] or int(p1.colony.stock[R.FOOD]) != 20, "player 1's own storage changed hands")
	var to_c := {}
	for i in s.events.size():
		if String(s.events[i]).begins_with("Caravan from"):
			to_c[int(s.event_to[i])] = true
	t.check(not to_c.has(-1) and not to_c.is_empty(), "caravan toasts go to a player, never everyone: %s" % [to_c.keys()])

func test_mp_world_names_families_and_civ_step(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var p0 = s.players[0]
	var p1 = s.players[1]
	t.check(s.civs.civ_name(Player.civ_id_of(1)) == "Free Folk", "virtual civ id of pid 1 = its civ name (%s)" % s.civs.civ_name(Player.civ_id_of(1)))
	t.check(s.civs.civ_name(Player.civ_id_of(0)) != "", "pid 0's virtual civ id has a name (%s)" % s.civs.civ_name(Player.civ_id_of(0)))
	t.check(s.civs.civ_name(Player.civ_id_of(4)) == "", "an empty seat has no name")
	var a: int = s.civs.civ_ids()[0]
	t.check(s.civs.civ_name(a) == String(s.civs.civs[a].name), "AI civ names unchanged")
	t.check(Trade.civ_name(s, Player.civ_id_of(1)) == "Free Folk", "trade's civ_name resolves a player too")
	t.check(int(p0.families.seed) == int(s.seed), "pid 0's families keep the world seed")
	t.check(int(p1.families.seed) != int(s.seed) and int(p1.families.seed) == int(p1.colony.salted_seed(int(s.seed))), "pid 1's families seed is salted")
	p1.families.apply_policy(s, {"policy": "nope"})
	t.check(_last_to(s, "Can't set the immigration policy") == 1, "a family message goes to its player")
	p0.families.apply_policy(s, {"policy": "nope"})
	t.check(_last_to(s, "Can't set the immigration policy") == 0, "and pid 0's to pid 0")
	# the shared civ phase sees both colonies and names them, and holds no colony afterwards
	var due: int = s.civs.next_due
	s.civs.step(due)
	var l = s.civs.life
	t.check(l.player_names.size() == 2 and String(l.player_names[1]) == "Free Folk", "civ life knows the players' names: %s" % [l.player_names])
	t.check(l._cols.size() == 1 and l._cols[0] == null, "no colony held after the civ step")

func test_mp_world_n1_sim_same_state(t) -> void:
	var sa = Sim.new()
	sa.new_game(SEED)
	var sb = Sim.new()
	sb.new_game(SEED)
	var until: int = sa.tick + 60 * DAY
	sa.civs.advance_to(until, sa.colony)
	sb.civs.advance_to(until, [sb.colony])
	t.check(JSON.stringify(sa.civs.life.to_save()) == JSON.stringify(sb.civs.life.to_save()), "N=1: one colony == [colony] over 60 days")
	t.check(sa.state_hash() == sb.state_hash(), "N=1: same state_hash")
	t.check(sa.civs.civ_name(Player.civ_id_of(0)) == "your colony" or String(sa.players[0].civ) != "", "single player names its colony")
