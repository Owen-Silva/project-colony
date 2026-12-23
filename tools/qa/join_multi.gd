extends SceneTree
## lane join-hitch: friends join, and come back, in the middle of building, a war, a night and a trade: two, then three,
## then four machines (the engines of a game in memory, tests/test_join_spread.gd Net; every message goes through JSON).
## After each join every machine must have the host's turn, hash and saved text, and no checkpoint may have differed.
## mode=spread (all over several frames) | frame (all in one) | mixed (the host spread, every other machine in one)
## Lines start with "JM "; the last one: join_multi <mode>: <joins> joins, <n> wrong

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Join = preload("res://tests/test_join_spread.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TT = preload("res://tests/test_town_fight.gd")
const TL = preload("res://tests/test_letters.gd")
const MEN := 48

var N
var mode := "spread"
var cid := -1
var sid := -1
var wrong := 0
var joins := 0

func check(ok: bool, what := "") -> void:
	if not ok:
		wrong += 1
		print("JM %s WRONG: %s" % [mode, what])

func _one(s, by: int, c: Dictionary) -> void:
	c["by"] = by
	s.enqueue_net(c)
	s.apply_due()

## Two colonies, a declared war a day old with soldiers before the town, and an offer that has arrived.
func _world():
	var w: Array = TW._world(self)
	var s = w[0]
	if s == null:
		return null
	cid = w[1]
	sid = s.civs.civs[cid].settlements[0]
	var h: Vector2i = s.players[0].colony.home
	if s.add_player("Sam", "", 1) == null:
		s.add_player("Sam", "", 1, s.find_landing(posmod(h.x + 300, Defs.WORLD_W), h.y))
	check(s.players.size() == 2, "two colonies")
	TL._dry(s)
	s.players[0].colony.deposit_goods(Defs.Res.LOGS, 60)
	s.players[1].colony.deposit_goods(Defs.Res.STONE, 60)
	s._raids_rebuild()
	_one(s, 0, Commands.diplo_war(s.tick, cid))
	_one(s, 0, Commands.deal_offer(s.tick, 1, "logs", 10, "stone", 10, 0, 0, TL._route_for(s, 0, 1)))
	for i in Defs.DAY_TICKS + 120:
		s.step()
		s.events.clear()
		s.event_to.clear()
	var c: Dictionary = s.civs.sets[sid]
	TT._troops(s, MEN, posmod(int(c.x) + int(c.r) + 12, Defs.WORLD_W), int(c.y))
	var out = Sim.new()
	check(SaveSystem.from_json(SaveSystem.to_json(s, 1), out) == "", "the world loads")
	return out

func _text(s) -> String:
	return SaveSystem.to_text(SaveSystem.to_save(s, 1).sim)

## Every machine against the host.
func _same(where: String) -> void:
	N.settle()
	var want: int = Lockstep.state_hash(N.host.sim)
	var text := _text(N.host.sim)
	for slot in N.cls:
		var e = N.cls[slot]
		check(e.sim != null and e.turn == N.host.turn, "%s: player %d is not at the host's turn" % [where, slot])
		if e.sim == null:
			continue
		check(Lockstep.state_hash(e.sim) == want, "%s: player %d has another world" % [where, slot])
		var mine := _text(e.sim)
		if mine != text:
			var i := 0
			while i < mini(mine.length(), text.length()) and mine[i] == text[i]:
				i += 1
			check(false, "%s: player %d saves another text, from %d: %s | %s" % [where, slot, i, text.substr(maxi(i - 60, 0), 120), mine.substr(maxi(i - 60, 0), 120)])
	check(N.desyncs.is_empty(), "%s: checkpoints differed: %s" % [where, N.desyncs])
	print("JM %s %s | turn %d tick %d | machines %d | hash %d | text %d KB | held %d frames" % [mode, where, N.host.turn, N.host.sim.tick,
		1 + N.cls.size(), want, text.length() / 1024, N.held])

## A friend comes in now: pid -1 = a new colony, else back to that one.
func _come(slot: int, pid: int, what: String) -> void:
	var before: int = N.snaps
	var e = Lockstep.new()
	N.setup(e, mode == "spread")
	e.to_host.connect(func(m): N._to_host(slot, JSON.parse_string(JSON.stringify(m))))
	N.cls[slot] = e
	N.bots[slot] = Join.Bot.new(slot)
	N.host.host_add_player(slot, "P%d" % slot, pid)
	for i in 6000:
		if e.sim != null:
			break
		N.frame()
	joins += 1
	check(N.snaps == before + 1, "%s: the world came %d times" % [what, N.snaps - before])
	_same(what + ", at once")
	check(N.run_to(N.host.turn + 90), what + ": the game goes on")
	_same(what + ", 90 turns on")

func _go(slot: int) -> void:
	N.host.host_remove_player(slot)
	N.cls.erase(slot)
	N.bots.erase(slot)
	check(N.run_to(N.host.turn + 20), "the game goes on without player %d" % slot)

func _initialize() -> void:
	for x in OS.get_cmdline_user_args():
		mode = String(x).trim_prefix("mode=")
	var s = _world()
	if s == null:
		print("join_multi %s: no world" % mode)
		quit(1)
		return
	N = Join.Net.new()
	N.setup(N.host, mode != "frame")
	N.host.start_host(s, "Host")
	N.host.bundle_out.connect(func(b): N.q.append(["b", b]))
	N.host.snapshot_out.connect(func(slots, u, text): N.q.append(["snap", slots, u, text, N.host.roster.duplicate(true)]))
	check(N.run_to(130), "the host plays alone")
	print("JM %s start: buildings %d, wars %d, deals %d" % [mode, s.players[0].colony.buildings.size(), s.diplo.wars, s.deals.deals.size()])
	_come(1, 1, "building (2 machines)")
	# war: the soldiers go for the town
	var ids: Array = []
	var S = N.host.sim.army.squads
	for sq in S.n:
		if S.is_live(sq) and S.size(sq) > 0 and S.faction[sq] == AD.player_faction(0):
			ids.append(sq)
	var c: Dictionary = N.host.sim.civs.sets[sid]
	N.host.sim.enqueue(Commands.army_order(N.host.sim.tick, ids, "engage", int(c.x), int(c.y)))
	for i in 60:
		if N.host.sim.town_fight.fighting(sid):
			break
		N.run_to(N.host.turn + 10)
	check(N.host.sim.diplo.wars != 0 and N.host.sim.town_fight.fighting(sid), "a fight in the town (squads %d, wars %d)" % [ids.size(), N.host.sim.diplo.wars])
	_come(2, -1, "war (3 machines)")
	# night
	N.host.sim.enqueue(Commands.cheat(N.host.sim.tick, "time_set", ["night"]))
	N.run_to(N.host.turn + 30)
	check(N.host.sim.is_night(), "it is night")
	_come(3, -1, "night (4 machines)")
	# trade: Sam says yes, the goods are on their way; one leaves and comes back
	var hs = N.host.sim
	var d: Dictionary = hs.deals.deals[0] if hs.deals != null and not hs.deals.deals.is_empty() else {}
	check(String(d.get("state", "none")) == "waiting", "the offer waits: %s" % [d.get("state", "none")])
	# (the bots have built with the goods since the offer was made: both sides get what the deal needs, by commands)
	for pid in 2:
		hs.enqueue(Commands.cheat(hs.tick, "give", ["logs", 40], pid))
		hs.enqueue(Commands.cheat(hs.tick, "give", ["stone", 40], pid))
	N.run_to(N.host.turn + 5)
	for i in 30:                       # (a colonist may not be free to go at once)
		hs = N.host.sim
		if d.is_empty() or String(hs.deals.deal(int(d.id)).get("state", "")) != "waiting":
			break
		N.settle()
		var yes := Commands.deal_accept(N.cls[1].sim.tick, int(d.id), TL._route_for(hs, 1, 0))
		var why: String = hs.deals.answer_refusal(hs, 1, yes)
		if why == "":
			N.cls[1].sim.enqueue(yes)
		else:
			print("JM %s trade: not yet: %s" % [mode, why])
		N.run_to(N.host.turn + 10)
	hs = N.host.sim
	d = hs.deals.deal(int(d.get("id", 0)))
	print("JM %s trade: %s, couriers %d" % [mode, d.get("state", "gone"), hs.letters.couriers.size() if hs.letters != null else 0])
	check(not String(d.get("state", "gone")) in ["waiting", "gone"], "the deal is under way: %s" % [d.get("state", "gone")])
	_go(2)
	var back := -1
	for p in N.host.sim.players:
		if p.name == "P2":
			back = p.pid
	_come(4, back, "trade, back again (4 machines)")
	_go(1)
	_go(3)
	_come(5, 1, "trade, Sam back (3 machines)")
	print("join_multi %s: %d joins, %d wrong" % [mode, joins, wrong])
	N.dispose()
	quit(0 if wrong == 0 else 1)
