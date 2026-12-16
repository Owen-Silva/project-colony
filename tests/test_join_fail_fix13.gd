extends RefCounted
## fix13 #3 (rc-review-player #3): one colony that finds no place to land must not stall the join queue. Before the
## fix every joiner queued behind it, and every later joiner, waited on "Finding a place to land..." forever and the
## failed joiner heard nothing. Now: the failed colony is dropped, the queue behind it moves down one pid and lands,
## a later join lands on the next pid, every machine's roster moves the same way (lockstep: equal hashes), the failed
## joiner's machine (and the host) get landing_failed, and the host refuses it with Session.T_NO_LAND.
##
## The failure is forced the same way on every machine at the same turn boundary: the head search's own pid is set to
## 0 while only player 0 has a colony, so _pick_landing_in finds no other home and answers (-1, -1) at once.

const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")

const CAP := 6000    # sim steps: the queue behind a failure must land well inside this
const LCAP := 1500   # lockstep turns (four machines each)

func _game(sd: int):
	var s = Sim.new()
	s.new_game(sd, -1, -1, 2)
	return s

static func _names(s) -> Array:
	var out: Array = []
	for p in s.players:
		out.append(String(p.name) if p != null else "")
	return out

## One sim: three colonies queued, the head's search fails; the two behind it land as pids 1 and 2, the failed pid is
## reported once, and a later join lands as pid 3.
func test_joinfail_sim_queue_moves_on(t) -> void:
	var was_b: int = Player.spread_budget
	var s = _game(5)
	for i in 10:
		s.step()
	Player.spread_budget = 1          # the head must still be searching when the failure is forced
	s.enqueue_net(Commands.player_join(s.tick, 1, "Ann", "Ann Folk", 1, true))
	s.enqueue_net(Commands.player_join(s.tick, 2, "Bea", "Bea Folk", 2, true))
	s.enqueue_net(Commands.player_join(s.tick, 3, "Cid", "Cid Folk", 3, true))
	s.step()
	Player.spread_budget = was_b
	var queued: bool = s.joining.size() == 3 and int(s.joining[0]["pid"]) == 1
	if queued:
		s.joining[0]["ls"]["pid"] = 0   # forced: no other home to land near
	var failed: Array = []
	var steps := 0
	for i in CAP:
		s.step()
		steps += 1
		if s.has_method("take_join_failed"):
			failed.append_array(s.take_join_failed())
		if s.joining.is_empty():
			break
	var after: Array = _names(s)
	var drained: bool = s.joining.is_empty()
	var late := false
	if drained:
		s.enqueue_net(Commands.player_join(s.tick, s.next_pid(), "Dee", "Dee Folk", 4, true))
		for i in CAP:
			s.step()
			if s.joining.is_empty():
				break
		late = s.players.size() == 4 and String(s.players[3].name) == "Dee" and s.players[3].colony != null
	print("  joinfail sim: queued=%s steps=%d failed=%s players=%s joining=%d late=%s" % [
			queued, steps, failed, after, s.joining.size(), late])
	t.check(queued, "three colonies queued, the head (pid 1) still searching when its failure is forced")
	t.check(drained, "the queue behind the failed colony drains (it did not stall)")
	t.check(after.size() == 3 and after[1] == "Bea" and after[2] == "Cid",
			"Bea and Cid land as pids 1 and 2 (the failed colony's pid goes to the one behind it): %s" % [after])
	t.check(failed == [1], "the failed pid is reported once: %s" % [failed])
	t.check(late, "a later join lands as pid 3")

## A search that fails inside its own player_join command is only marked ("fail", saved and hashed) and dropped at
## the next step: a save taken between the two carries the mark, and both worlds drop it on the same step.
func test_joinfail_fail_mark_is_saved_and_hashed(t) -> void:
	var was_b: int = Player.spread_budget
	var s = _game(6)
	for i in 5:
		s.step()
	Player.spread_budget = 1
	s.enqueue_net(Commands.player_join(s.tick, 1, "Ann", "Ann Folk", 1, true))
	s.step()
	Player.spread_budget = was_b
	var queued: bool = s.joining.size() == 1
	var h0: int = s.state_hash()
	if queued:
		s.joining[0]["fail"] = true
	var h1: int = s.state_hash()
	var s2 = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), s2)
	var kept: bool = err == "" and s2.joining.size() == 1 and bool(s2.joining[0].get("fail", false))
	var same: bool = err == "" and s2.state_hash() == h1
	s.step()
	if err == "":
		s2.step()
	var dropped: bool = s.joining.is_empty() and s.players.size() == 1 and err == "" and s2.joining.is_empty()
	var after: bool = err == "" and s.state_hash() == s2.state_hash()
	print("  joinfail mark: queued=%s hash_moves=%s kept=%s same=%s dropped=%s after_equal=%s" % [
			queued, h1 != h0, kept, same, dropped, after])
	t.check(queued, "one colony queued, still searching")
	t.check(h1 != h0, "the fail mark is in the state hash")
	t.check(kept and same, "the fail mark survives a save and load, hash equal")
	t.check(dropped and after, "both worlds drop the marked colony on the same step and stay equal")

## In-memory lockstep: a host and one client Lockstep per joiner, as the session wires them.
class Net extends RefCounted:
	var host = Lockstep.new()
	var cls := {}                  # slot -> client Lockstep
	var to_cl: Array = []          # [kind, payload]
	var to_host: Array = []        # [slot, json]
	var desyncs: Array = []
	var failed: Array = []         # [who (slot, 0 = host), pid, slot]
	var gone := {}                 # slots the host removed (refused): their messages no longer reach it
	var done := {}                 # slots whose own landing failed: they stop (Session ends them)
	var budget_until := -1         # turns <= this run with spread budget 1 (on every machine)
	var force_turn := -1           # before this turn every machine forces the head (pid 1) to fail
	var forced := {}               # who -> true
	func _init(seed: int) -> void:
		var s = Sim.new()
		s.new_game(seed, -1, -1, 2)
		host.pace = false
		host.turns_per_advance = 1
		host.start_host(s, "Host")
		host.bundle_out.connect(func(tx): to_cl.append(["b", tx]))
		host.snapshot_out.connect(func(slots, u, text): to_cl.append(["snap", [slots, u, text, host.roster.duplicate(true)]]))
		host.desynced.connect(func(i): desyncs.append(i))
		if host.has_signal("landing_failed"):
			host.landing_failed.connect(_host_failed)
	func _host_failed(pid: int, slot: int) -> void:
		failed.append([0, pid, slot])
		if slot >= 0:
			host.host_remove_player(slot)   # as Session._on_landing_failed does (then refuses that peer)
			gone[slot] = true
	func add(slot: int, name: String) -> int:
		var c = Lockstep.new()
		c.pace = false
		c.turns_per_advance = 1
		c.desynced.connect(func(i): desyncs.append(i))
		c.to_host.connect(func(m): to_host.append([slot, JSON.stringify(m)]))
		if c.has_signal("landing_failed"):
			c.landing_failed.connect(_cl_failed.bind(slot))
		cls[slot] = c
		return host.host_add_player(slot, name, -1, name + " Folk")
	func _cl_failed(pid: int, sl: int, slot: int) -> void:
		failed.append([slot, pid, sl])
		if sl == slot:
			done[slot] = true
	func dispose() -> void:
		var all: Array = [host]
		all.append_array(cls.values())
		for o in all:
			o.stop()
			for sg in o.get_signal_list():
				for c in o.get_signal_connection_list(sg.name):
					o.disconnect(sg.name, c.callable)
	func live(slot: int) -> bool:
		return cls.has(slot) and not done.has(slot) and cls[slot].sim != null
	func pump() -> void:
		for m in to_cl:
			if m[0] == "b":
				for sl in cls:
					if live(sl):
						cls[sl].client_bundle(JSON.parse_string(m[1]))
			else:
				for sl in m[1][0]:
					var c = cls.get(int(sl))
					if c == null or gone.has(int(sl)):
						continue
					var s2 = Sim.new()
					SaveSystem.from_json(m[1][2], s2)
					var r = JSON.parse_string(JSON.stringify(m[1][3]))
					if c.sim != null:
						c.client_snap(s2, int(m[1][1]), r)
					else:
						c.start_client(s2, int(sl), int(m[1][1]), r)
		to_cl.clear()
		for e in to_host:
			if gone.has(int(e[0])):
				continue
			var m = JSON.parse_string(e[1])
			if m.t == "in":
				host.host_input(int(e[0]), int(m.u), m.c)
			elif m.t == "hash":
				host.host_hash(int(e[0]), int(m.u), int(m.h), int(m.tick))
			elif m.t == "desync_seen":
				host.host_resync(int(e[0]), int(m.info.turn))
		to_host.clear()
	## Before machine `who` runs its next turn: the same budget and the same forced failure at the same turn everywhere.
	func _prep(who: int, c) -> void:
		Player.spread_budget = 1 if c.turn <= budget_until else Player.SPREAD_BUDGET
		if c.turn == force_turn and not c.sim.joining.is_empty() and int(c.sim.joining[0]["pid"]) == 1:
			c.sim.joining[0]["ls"]["pid"] = 0
			forced[who] = true
	func run(n: int) -> void:
		for i in n:
			if host.ready():
				_prep(0, host)
				host.run_next()
			pump()
			for sl in cls:
				if live(sl) and cls[sl].ready():
					_prep(sl, cls[sl])
					cls[sl].run_next()
			pump()
	## Clients run every turn the host has sent (no host turns): all machines then stand on the same turn.
	func settle() -> void:
		for i in 50:
			pump()
			var moved := false
			for sl in cls:
				if live(sl) and cls[sl].ready():
					_prep(sl, cls[sl])
					cls[sl].run_next()
					moved = true
			pump()
			if not moved:
				return
	static func rows(ls) -> Array:
		var out: Array = []
		for s in ls.roster:
			out.append([int(s), int(ls.roster[s].pid), String(ls.roster[s].name)])
		out.sort()
		return out

## Host + three joiners (slots 1-3) in one turn; Ann's (pid 1) landing fails on every machine at the same turn. Bea and
## Cid land as pids 1 and 2 on every machine with the right names, each client's my_pid follows, Ann's machine and the
## host get landing_failed for slot 1, a later joiner (slot 4) lands as pid 3, and every machine stays equal.
func test_joinfail_lockstep_peers_move_together(t) -> void:
	var was_b: int = Player.spread_budget
	var N := Net.new(5)
	N.run(20)                                  # the host plays alone first
	N.budget_until = N.host.turn               # the join turn runs with budget 1: nobody lands in it
	N.force_turn = N.host.turn + 1             # Ann's search fails before the next turn, on every machine
	var p1: int = N.add(1, "Ann")
	var p2: int = N.add(2, "Bea")
	var p3: int = N.add(3, "Cid")
	N.run(1)
	var queued: bool = N.host.sim.joining.size() == 3 and int(N.host.sim.joining[0]["pid"]) == 1
	var landed := false
	for i in LCAP / 10:
		N.run(10)
		if N.host.sim.joining.is_empty() and N.host.sim.players.size() >= 3:
			landed = true
			break
	N.settle()
	var p4: int = N.add(4, "Dee")
	var late := false
	for i in LCAP / 10:
		N.run(10)
		if N.host.sim.joining.is_empty() and N.host.sim.players.size() >= 4:
			late = true
			break
	N.run(5)
	N.settle()
	Player.spread_budget = was_b
	var hn: Array = _names(N.host.sim)
	var rows0: Array = Net.rows(N.host)
	var equal := true
	var why := ""
	for sl in [2, 3, 4]:
		var c = N.cls[sl]
		if c.sim == null:
			equal = false
			why += " slot %d has no world;" % sl
			continue
		if c.turn != N.host.turn or c.sim.tick != N.host.sim.tick or c.sim.state_hash() != N.host.sim.state_hash():
			equal = false
			why += " slot %d turn %d/%d hash differs=%s;" % [sl, c.turn, N.host.turn, c.sim.state_hash() != N.host.sim.state_hash()]
		if Net.rows(c) != rows0:
			equal = false
			why += " slot %d roster %s;" % [sl, Net.rows(c)]
		if _names(c.sim) != hn:
			equal = false
			why += " slot %d players %s;" % [sl, _names(c.sim)]
	var mine: Array = []
	for sl in [2, 3, 4]:
		mine.append(N.cls[sl].my_pid() if N.cls[sl].sim != null else -9)
	var host_saw := false
	var ann_saw := false
	var others_saw := 0
	for f in N.failed:
		if int(f[0]) == 0 and int(f[1]) == 1 and int(f[2]) == 1:
			host_saw = true
		elif int(f[0]) == 1 and int(f[1]) == 1 and int(f[2]) == 1:
			ann_saw = true
		elif int(f[1]) == 1 and int(f[2]) == 1:
			others_saw += 1
	var forced_all: bool = N.forced.has(0) and N.forced.has(1) and N.forced.has(2) and N.forced.has(3)
	print("  joinfail lockstep: pids %d,%d,%d late %d queued=%s forced=%s landed=%s late=%s players=%s roster=%s my_pids=%s failed=%s desyncs=%d%s" % [
			p1, p2, p3, p4, queued, N.forced.keys(), landed, late, hn, rows0, mine, N.failed, N.desyncs.size(), why])
	t.check(p1 == 1 and p2 == 2 and p3 == 3 and p4 == 3, "promised pids 1-3, and the later joiner gets pid 3 (Ann's freed one moved down): %d %d %d %d" % [p1, p2, p3, p4])
	t.check(queued and forced_all, "three colonies queued, Ann's failure forced on all four machines at the same turn")
	t.check(landed, "Bea and Cid land (the queue did not stall)")
	t.check(late, "a later joiner still lands")
	t.check(hn.size() == 4 and hn.slice(1) == ["Bea", "Cid", "Dee"], "players by pid on the host: %s" % [hn])
	t.check(rows0 == [[0, 0, "Host"], [2, 1, "Bea"], [3, 2, "Cid"], [4, 3, "Dee"]], "host roster: Ann's slot is gone, the rest moved down: %s" % [rows0])
	t.check(mine == [1, 2, 3], "each client's my_pid is its own colony: %s" % [mine])
	t.check(host_saw and ann_saw, "the host and Ann's own machine get landing_failed(1, slot 1): %s" % [N.failed])
	t.check(others_saw == 2, "Bea's and Cid's machines see the same failure: %d" % others_saw)
	t.check(equal, "every machine on the same turn: same hash, roster and players:%s" % why)
	t.check(N.desyncs.is_empty(), "no desync: %s" % [N.desyncs])
	N.dispose()

## Session (host): the failed joiner's peer is refused with T_NO_LAND and loses its slot; the other peers, mp.json's
## key -> pid map, claims, links and the promised seats move down one. Session (client): a client whose slot failed
## ends with T_NO_LAND; another client's my_pid follows the roster.
func test_joinfail_session_refuses_and_moves_pids(t) -> void:
	var probe = Session.new()
	var has: bool = probe.has_method("_on_landing_failed")
	probe.free()
	if not has:
		t.check(false, "Session handles landing_failed (no _on_landing_failed)")
		return
	var sc: Script = load("res://net/session.gd")
	var no_land: String = String(sc.get_script_constant_map().get("T_NO_LAND", ""))
	t.check(no_land.begins_with("No place to land"), "Session.T_NO_LAND says plainly there is no place to land: %s" % no_land)
	var h = Session.new()
	h.log_lines = false
	h.role = "host"
	h.wm.players = {"host": 0, "kA": 1, "kB": 2, "kC": 3}
	h.wm.claims = {2: {"code": "AAAA-BBBB", "expires": 9}}
	h.wm.links = {3: {"code": "CCCC-DDDD", "expires": 9}, 1: {"code": "EEEE-FFFF", "expires": 9}}
	h._new_seats = {1: ["Ann", "Ann Folk"], 2: ["Bea", "Bea Folk"], 3: ["Cid", "Cid Folk"]}
	for i in 3:
		h._peers[101 + i] = {"ws": WebSocketPeer.new(), "slot": 1 + i, "pid": 1 + i, "state": "active",
				"name": ["Ann", "Bea", "Cid"][i], "q": []}
	h._on_landing_failed(1, 1)
	var ann: Dictionary = h._peers[101]
	var refused := false
	for pkt in ann.q:
		var m = JSON.parse_string(String(pkt)) if pkt is String else null
		if m is Dictionary and String(m.get("t", "")) == "refuse" and String(m.get("why", "")) == no_land:
			refused = true
	var hp: Array = [int(ann.pid), int(ann.slot), int(h._peers[102].pid), int(h._peers[103].pid)]
	var players_ok: bool = h.wm.players == {"host": 0, "kB": 1, "kC": 2}
	var claims_ok: bool = h.wm.claims.keys() == [1] and String(h.wm.claims[1].code) == "AAAA-BBBB"
	var links_ok: bool = h.wm.links.keys() == [2] and String(h.wm.links[2].code) == "CCCC-DDDD"
	var seats_ok: bool = h._new_seats == {1: ["Bea", "Bea Folk"], 2: ["Cid", "Cid Folk"]}
	print("  joinfail session host: refused=%s pids=%s state=%s players=%s claims=%s links=%s seats=%s" % [
			refused, hp, ann.state, h.wm.players, h.wm.claims, h.wm.links, h._new_seats])
	t.check(refused and String(ann.state) == "closing", "the failed joiner is refused with T_NO_LAND")
	t.check(hp == [-1, -1, 1, 2], "its pid and slot are cleared; the peers behind it move down one: %s" % [hp])
	t.check(players_ok, "mp.json key -> pid: the failed key forgets its colony, later ones move down: %s" % [h.wm.players])
	t.check(claims_ok and links_ok, "claims and links move with their colony; the failed colony's link is gone")
	t.check(seats_ok, "promised seats move down: %s" % [h._new_seats])
	h.free()
	# Clients: slot 1 failed (pid 1); slot 2 was pid 2.
	var ends: Array = []
	for me in [1, 2]:
		var c = Session.new()
		c.log_lines = false
		c.role = "client"
		c.ls.me = me
		c.ls.roster = {0: {"name": "Host", "from": 0, "pid": 0}, 1: {"name": "Ann", "from": 0, "pid": -1},
				2: {"name": "Bea", "from": 0, "pid": 1}}
		c.my_pid = me
		c._arrive = true
		var got: Array = []
		c.ended.connect(func(why): got.append(why))
		c._on_landing_failed(1, 1)
		ends.append([me, c.my_pid, c._arrive, got])
		c.free()
	print("  joinfail session clients: %s" % [ends])
	t.check(ends[0][3] == [no_land] and not ends[0][2], "the failed joiner's client ends with T_NO_LAND")
	t.check(ends[1][3].is_empty() and ends[1][1] == 1, "another client stays and takes its moved pid from the roster")

## The host's waiting roster work moves with the queue: a pending offline/online for the failed pid itself is dropped
## (that pid now belongs to the colony behind it), a waiting rejoin of the failed pid is dropped, pids above it move
## down one, and the next new colony gets the freed pid.
func test_joinfail_host_waiting_commands_move(t) -> void:
	var h = Lockstep.new()
	if not h.has_method("_landing_failed"):
		t.check(false, "Lockstep handles a failed landing (no _landing_failed)")
		return
	h.start_host(_game(5), "Host")
	h.roster[1] = {"name": "Bea", "from": 3, "pid": 2}
	h._next_pid = 4
	h._sys = [Commands.player_offline(0, 1), Commands.player_online(0, 1), Commands.player_offline(0, 2),
			Commands.player_join(0, 3, "Cid", "", 3, true)]
	h._joins = [{"slot": 7, "name": "Ann", "pid": 1, "new": false}, {"slot": 8, "name": "Cid", "pid": 3, "new": true}]
	var seen: Array = []
	h.landing_failed.connect(func(p, s): seen.append([p, s]))
	h._landing_failed(1)
	var sys: Array = []
	for c in h._sys:
		sys.append([String(c.type), int(c.pid)])
	var joins: Array = []
	for e in h._joins:
		joins.append([int(e.slot), int(e.pid)])
	t.check(sys == [["player_offline", 1], ["player_join", 2]], "waiting commands: f's own dropped, above f down one: %s" % [sys])
	t.check(joins == [[8, 2]], "waiting joins: f's rejoin dropped, above f down one: %s" % [joins])
	t.check(int(h.roster[1].pid) == 1 and h._next_pid == 3, "roster and next pid move down one")
	t.check(seen == [[1, -1]], "landing_failed(f, -1) when no listed slot played f: %s" % [seen])
