extends SceneTree
## navy-n3 step 6: the 2-peer lockstep check for the air force (briefs/navy-n3.md: planes recruited and flown through the
## real command stream, the net path; no hash divergence; Linux AND Windows). The driver is tools/qa/navy_cmd_xplat.gd's
## (a host and a client net/lockstep.gd wired in memory as in tests/test_mp_net.gd: every message goes through JSON like
## on the wire, the client starts from the host's save). The host plays pid 1 (a second colony); the client plays pid 0,
## the colony of tests/test_air.gd air_arena (tests/test_outposts_port.gd claim_docks plus a finished home airport and a
## finished claim airport whose outpost store holds FUEL).
## Before the session (the world both start from): four bandit riflemen on dry land 20-40 tiles from the home airport.
## The client's commands, all through Sim.enqueue -> Lockstep (local_command -> host_input -> bundle -> every machine):
##   recruit two fighters, a bomber and a scout plane at the home airport (one air squad); AIR_ORDER strike on the
##   bandits (bombs: splash shells; guns), then scout a far point, then base (re-base to the claim airport: they land
##   and refuel from its outpost's store), then go (hold over a point, fighters as air cover, fuel burning). Each
##   order waits until every plane is parked with a full tank. Refused on every machine: an AIR_ORDER for a squad
##   with no planes (the Sim: "Can't order that: that squad has no planes.") and op "loiter" (no such op: commands_army).
##   The host sends an AIR_ORDER for the client's air squad (another player's squad: dropped unheard everywhere).
## Every EVERY turns both machines' Lockstep.state_hash must match (and the fixture's, recorded on Linux); the
## Lockstep's own checkpoints (HASH_EVERY) must raise no desync.
##   godot --headless --path . -s tools/qa/air_xplat.gd -- [--out=path.json] [--fixture=res://tools/qa/air_xplat.json]
## Prints AIRX lines, then ONE verdict line: "AIR XPLAT ok os=<os> checked=N diff=0 fixture=<match|none>
## end=<hash> ..." or "AIR XPLAT FAIL os=<os> <reasons>".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Air = preload("res://sim/army/air.gd")
const Outposts = preload("res://sim/outposts.gd")
const TA = preload("res://tests/test_air.gd")
const R = Defs.Res

const TURNS := 3600
const EVERY := 30
const SLOT := 1            # the client's connection
const AIR := 0             # the client's colony (pid)
const HOST_PID := 1        # the host's colony
const T_RECRUIT := 30
const T_NOPLANES := 40     # AIR_ORDER for the bandit-free rifle squad: refused by the Sim
const T_BADOP := 50        # op "loiter" (no such op; "patrol" is a real one since navy-n10): refused by commands_army
const T_SPOOF := 300       # the host's AIR_ORDER for the client's air squad
const ORDERS := ["strike", "scout", "base", "go"]

var host = Lockstep.new()
var cl = Lockstep.new()
var q: Array = []          # host -> client: ["b", text] / ["snap", [turn, text, roster json]]
var up: Array = []         # client -> host: JSON text
var desyncs: Array = []
var why: PackedStringArray = []
# the scenario (tiles; row / squad ids are the same on every machine)
var h := Vector2i.ZERO
var ph := 0                # home airport port id
var pc := 0                # claim airport port id
var idh := -1              # home airport building id
var rsq := -1              # the client's rifle squad (no planes)
var bsq := -1              # the bandits' squad
var bandit_at := Vector2i(-1, -1)
var scout_at := Vector2i(-1, -1)
var go_at := Vector2i(-1, -1)
var sent := {}             # client script: step -> client turn it went out
var obs := {"h": {}, "c": {}}   # per machine: refused, recruit_no, fuel_min, aloft_max, crashed, news
var evlog := 0


# --- driver (tools/qa/navy_cmd_xplat.gd's) ---------------------------------------------------------------------------

func _initialize() -> void:
	# A recording starts in a world with the shared clock and the old storms, whatever a new world of the game starts with.
	Sim.sun_new_worlds = false
	Sim.weather_new_worlds = false
	var args := {}
	for a: String in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var osn := OS.get_name().to_lower()
	var t0 := Time.get_ticks_msec()
	var s = _world()
	if s == null:
		print("AIR XPLAT FAIL os=%s setup %s" % [osn, " ".join(why)])
		quit()
		return
	host.pace = false
	host.start_host(s, "Host", HOST_PID)
	host.bundle_out.connect(_on_bundle)
	host.snapshot_out.connect(_on_snapshot)
	host.desynced.connect(_on_desync.bind("host"))
	host.want_parts.connect(_on_want_parts)
	cl.pace = false
	cl.to_host.connect(_on_up)
	cl.desynced.connect(_on_desync.bind("client"))
	var got_pid: int = host.host_add_player(SLOT, "Air", AIR)
	if got_pid != AIR:
		why.append("join_pid=%d" % got_pid)
	var hh := {}      # host turn -> hash
	var hc := {}      # client turn -> hash
	var last_c := -1
	for _r in TURNS * 4:
		if host.turn < TURNS:
			_host_act()
			if host.ready():
				host.run_next()
				_after(host, hh, "h")
		_pump()
		if cl.sim != null:
			if last_c != cl.turn:
				last_c = cl.turn
				_client_act()
			if cl.ready():
				cl.run_next()
				_after(cl, hc, "c")
		_pump()
		if host.turn >= TURNS and cl.sim != null and cl.turn >= TURNS:
			break
	if cl.sim == null:
		why.append("client_never_joined")
	elif cl.turn < TURNS or host.turn < TURNS:
		why.append("stalled host=%d client=%d" % [host.turn, cl.turn])
	# host vs client at every common checkpoint
	var checked := 0
	var diff := 0
	var hashes: Array = []
	var keys: Array = hh.keys()
	keys.sort()
	for u in keys:
		hashes.append([u, hh[u]])
		if not hc.has(u):
			continue
		checked += 1
		if int(hc[u]) != int(hh[u]):
			diff += 1
			if diff <= 5:
				print("AIRX diverged turn=%d host=%d client=%d" % [u, hh[u], hc[u]])
	if checked < TURNS / EVERY - 3:
		why.append("checked=%d" % checked)
	if diff > 0:
		why.append("host_client_diff=%d" % diff)
	if not desyncs.is_empty():
		why.append("desyncs=%d first=%s" % [desyncs.size(), JSON.stringify(desyncs[0])])
	var fh := _facts(host.sim, "h")
	var fc := _facts(cl.sim, "c") if cl.sim != null else {}
	if JSON.stringify(fh, "", true) != JSON.stringify(fc, "", true):
		why.append("facts_differ")
		print("AIRX facts client %s" % JSON.stringify(fc, "", true))
	fh["ran_client_cmds"] = int(host.ran_cmds.get(SLOT, 0))
	print("AIRX facts %s" % JSON.stringify(fh, "", true))
	print("AIRX sent %s" % JSON.stringify(sent, "", true))
	_judge(fh)
	var end := int(hh[keys[keys.size() - 1]]) if not keys.is_empty() else 0
	var fx_s := "none"
	if args.has("out"):
		var f := FileAccess.open(String(args.out), FileAccess.WRITE)
		if f == null:
			why.append("cannot_write_out")
		else:
			f.store_string(JSON.stringify({"turns": TURNS, "every": EVERY, "hashes": hashes, "facts": fh}, "  ", true))
			f.close()
			print("AIRX wrote %s (%d hashes)" % [args.out, hashes.size()])
	if args.has("fixture"):
		var fd = JSON.parse_string(FileAccess.get_file_as_string(String(args.fixture)))
		if typeof(fd) != TYPE_DICTIONARY:
			why.append("no_fixture")
			fx_s = "missing"
		else:
			var want := {}
			for e in fd.get("hashes", []):
				want[int(e[0])] = int(e[1])
			var fdiff := 0
			for e in hashes:
				if not want.has(int(e[0])) or int(want[int(e[0])]) != int(e[1]):
					fdiff += 1
					if fdiff <= 3:
						print("AIRX fixture turn=%d want=%s got=%d" % [e[0], want.get(int(e[0]), "none"), e[1]])
			if fdiff > 0 or want.size() != hashes.size():
				why.append("fixture_diff=%d (%d vs %d hashes)" % [fdiff, hashes.size(), want.size()])
				fx_s = "diff=%d" % fdiff
			else:
				fx_s = "match"
	host.stop()
	cl.stop()
	var ms := Time.get_ticks_msec() - t0
	if why.is_empty():
		print("AIR XPLAT ok os=%s checked=%d diff=0 fixture=%s end=%d turns=%d client_cmds=%d ms=%d" % [osn, checked,
			fx_s, end, TURNS, int(fh.ran_client_cmds), ms])
	else:
		print("AIR XPLAT FAIL os=%s %s" % [osn, " ".join(why)])
	quit()


# --- the world both machines start from -----------------------------------------------------------------------------

func _world():
	var d := TA.air_arena()
	var s = d[0]
	var c = d[1]
	h = d[2]
	ph = int(d[3])
	pc = int(d[4])
	idh = int(d[5])
	if ph == 0 or pc == 0:
		why.append("airports home=%d claim=%d" % [ph, pc])
		return null
	c.stock[R.FUEL] += 400
	for p: int in [ph, pc]:
		s.transport.ports[p].berths = 4   # navy-n10: grown airports (4 planes based at each in turn; 3 by default)
	Outposts.store_add(c, int(d[7]), R.FUEL, 60)     # the claim airport's outpost store (refuel after the re-base)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	if p == null or s.players.size() != 2:
		why.append("no_second_colony")
		return null
	var a = s.army
	var home: Vector2i = s.transport.port(ph).berth
	# a rifle squad of the client's (the no-planes refusal) by the home airport
	rsq = a.squads.create(AD.player_faction(AIR))
	a.spawn("rifleman", AD.player_faction(AIR), (home.x - 3) * AD.SUB + AD.SUB / 2, (home.y + 2) * AD.SUB + AD.SUB / 2, rsq)
	# four bandit riflemen on dry land 20-40 tiles out (the strike's victims)
	bandit_at = _dry(a, home + Vector2i(26, 8), home)
	if bandit_at.x < 0:
		why.append("no_dry_tile_for_bandits")
		return null
	bsq = a.squads.create(AD.Faction.BANDIT)
	for k in 4:
		a.spawn("rifleman", AD.Faction.BANDIT, (bandit_at.x + (k & 1)) * AD.SUB + AD.SUB / 2,
			(bandit_at.y + (k >> 1)) * AD.SUB + AD.SUB / 2, bsq)
	scout_at = Vector2i(posmod(home.x - 60, Defs.WORLD_W), clampi(home.y + 30, 0, Defs.WORLD_H - 1))
	var claim: Vector2i = s.transport.port(pc).berth
	go_at = Vector2i(posmod(claim.x + 20, Defs.WORLD_W), clampi(claim.y - 25, 0, Defs.WORLD_H - 1))
	print("AIRX setup home=%s port_home=%d berth=+%s claim=+%s bandits=+%s scout=+%s go=+%s players=%d fuel=%d" % [h, ph,
		home - h, claim - h, bandit_at - h, scout_at - h, go_at - h, s.players.size(), int(c.stock[R.FUEL])])
	return s

## The first dry tile at or round `t` (rings out to 12), not within 4 of `avoid`; (-1, -1) = none.
func _dry(a, t: Vector2i, avoid: Vector2i) -> Vector2i:
	for r in 13:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var x := posmod(t.x + dx, Defs.WORLD_W)
				var y := t.y + dy
				if y < 1 or y >= Defs.WORLD_H - 1 or Defs.tile_dist(Vector2i(x, y), avoid) <= 4:
					continue
				var ok := true
				for k in 4:
					if a.los.tile(posmod(x + (k & 1), Defs.WORLD_W), y + (k >> 1)) == Defs.Terrain.WATER:
						ok = false
				if ok:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

# --- the scripts ----------------------------------------------------------------------------------------------------

## The client (pid 0), once per client turn: everything goes through its sim's enqueue (net_out -> the Lockstep).
func _client_act() -> void:
	var s = cl.sim
	var u: int = cl.turn
	if u == T_RECRUIT:
		s.enqueue(Commands.recruit(s.tick, idh, "fighter", 2))
		s.enqueue(Commands.recruit(s.tick, idh, "bomber", 1))
		s.enqueue(Commands.recruit(s.tick, idh, "scout_plane", 1))
		sent["recruit"] = u
		return
	if u == T_NOPLANES:
		s.enqueue(CA.air_order(s.tick, rsq, "go", bandit_at.x, bandit_at.y))
		sent["no_planes"] = u
	elif u == T_BADOP:
		var sq0 := _air_sq(s)
		s.enqueue(CA.air_order(s.tick, sq0 if sq0 >= 0 else rsq, "loiter", bandit_at.x, bandit_at.y))
		sent["bad_op"] = u
	if u <= T_BADOP:
		return
	var sq := _air_sq(s)
	var i := 0
	while i < ORDERS.size() and sent.has(ORDERS[i]):
		i += 1
	if sq < 0 or i >= ORDERS.size() or not _ready(s.army, sq):
		return
	if i > 0 and u < int(sent[ORDERS[i - 1]]) + 30:
		return      # the last order has not taken off yet on this machine's view (a turn of input delay)
	var o: String = ORDERS[i]
	var at: Vector2i = bandit_at
	if o == "scout":
		at = scout_at
	elif o == "base":
		at = s.transport.port(pc).berth
	elif o == "go":
		at = go_at
	s.enqueue(CA.air_order(s.tick, sq, o, at.x, at.y))
	sent[o] = u
	print("AIRX order %s client_turn=%d sq=%d at=+%s" % [o, u, sq, at - h])

## The host (pid 1): an AIR_ORDER for the client's air squad (another player's: every machine drops it).
func _host_act() -> void:
	if host.turn == T_SPOOF and not sent.has("spoof"):
		var s = host.sim
		var sq := _air_sq(s)
		s.enqueue(CA.air_order(s.tick, sq, "go", h.x, h.y))
		sent["spoof"] = host.turn

## The client's air squad (the squad of its lowest live plane row), or -1.
func _air_sq(s) -> int:
	var a = s.army
	for u in a.n:
		if a.is_live(u) and a.mover[u] == AD.Mover.FLY and a.faction[u] == AD.player_faction(AIR):
			return int(a.squad[u])
	return -1

## Every plane of squad sq parked (on the ground) with a full tank.
func _ready(a, sq: int) -> bool:
	var n := 0
	for m in a.squads.members[sq]:
		if not a.is_live(m):
			continue
		n += 1
		if (a.flags[m] & AD.F_AIRBORNE) != 0 or a.vwp[m] != 0 or a.fuel[m] < a.fuelmax[m]:
			return false
	return n > 0

func _tile(a, u: int) -> Vector2i:
	return Vector2i(a.x[u] >> 8, a.y[u] >> 8)

# --- per-turn bookkeeping -------------------------------------------------------------------------------------------

func _after(ls, hashes: Dictionary, tag: String) -> void:
	var s = ls.sim
	if ls.turn % EVERY == 0:
		hashes[ls.turn] = Lockstep.state_hash(s)
	var o: Dictionary = obs[tag]
	var a = s.army
	var up_n := 0
	var planes := 0
	for u in a.n:
		if a.is_live(u) and a.mover[u] == AD.Mover.FLY and a.faction[u] == AD.player_faction(AIR):
			planes += 1
			o["fuel_min"] = mini(int(o.get("fuel_min", 1 << 30)), int(a.fuel[u]))
			if (a.flags[u] & AD.F_AIRBORNE) != 0:
				up_n += 1
	o["aloft_max"] = maxi(int(o.get("aloft_max", 0)), up_n)
	o["planes_max"] = maxi(int(o.get("planes_max", 0)), planes)
	if up_n > 0:
		o["aloft_turns"] = int(o.get("aloft_turns", 0)) + 1
	# events are view-only (never saved or hashed) and capped at 20: drain them each turn so none are missed
	for i in s.events.size():
		var t := String(s.events[i])
		if t.contains("Can't order that"):
			o["refused"] = int(o.get("refused", 0)) + 1
		if t.contains("Can't recruit"):
			o["recruit_no"] = int(o.get("recruit_no", 0)) + 1
		if t.contains("crashed"):
			o["crashed"] = int(o.get("crashed", 0)) + 1
		if t.contains("low on fuel"):
			o["bingo"] = int(o.get("bingo", 0)) + 1
		if tag == "h" and evlog < 60:
			evlog += 1
			print("AIRX event turn=%d to=%d %s" % [ls.turn, int(s.event_to[i]) if i < s.event_to.size() else -9, t])
	s.events.clear()
	s.event_to.clear()
	if tag == "h" and ls.turn % 300 == 0:
		var line: PackedStringArray = []
		for u in a.n:
			if a.is_live(u) and a.mover[u] == AD.Mover.FLY:
				line.append("%d:%s+%s f%d b%d m%d%s" % [u, String(AD.UNITS[a.kind[u]].id).left(4), _tile(a, u) - h,
					a.fuel[u], a.base[u], a.vwp[u], "^" if (a.flags[u] & AD.F_AIRBORNE) != 0 else "_"])
		print("AIRX turn=%d bandits=%d planes %s" % [ls.turn, _bandits(a), " ".join(line)])

func _bandits(a) -> int:
	return a.squads.size(bsq) if bsq >= 0 and a.squads.is_live(bsq) else 0

func _facts(s, tag: String) -> Dictionary:
	var a = s.army
	var o: Dictionary = obs[tag]
	var f := {}
	var planes := 0
	var at_claim := 0
	var claim: Vector2i = s.transport.port(pc).berth
	for u in a.n:
		if a.is_live(u) and a.mover[u] == AD.Mover.FLY and a.faction[u] == AD.player_faction(AIR):
			planes += 1
			if int(a.base[u]) == pc:
				at_claim += 1
	f["planes"] = planes
	f["planes_max"] = int(o.get("planes_max", 0))
	f["based_at_claim"] = at_claim
	f["bandits_left"] = _bandits(a)
	f["aloft_max"] = int(o.get("aloft_max", 0))
	f["aloft_turns"] = int(o.get("aloft_turns", 0))
	f["fuel_min"] = int(o.get("fuel_min", -1))
	f["refused"] = int(o.get("refused", 0))
	f["recruit_refused"] = int(o.get("recruit_no", 0))
	f["crashed"] = int(o.get("crashed", 0))
	f["bingo"] = int(o.get("bingo", 0))
	f["home_fuel"] = int(s.players[AIR].colony.stock[R.FUEL])
	f["claim_berth"] = [claim.x - h.x, claim.y - h.y]
	return f

func _judge(f: Dictionary) -> void:
	for k in ["recruit", "no_planes", "bad_op", "spoof"] + ORDERS:
		if not sent.has(k):
			why.append("not_sent:%s" % k)
	if int(f.planes_max) != 4 or int(f.planes) != 4:
		why.append("planes=%d max=%d (want 4: no enemy fires on them)" % [int(f.planes), int(f.planes_max)])
	if int(f.aloft_max) < 4:
		why.append("aloft_max=%d" % int(f.aloft_max))
	if int(f.based_at_claim) != 4:
		why.append("based_at_claim=%d (the re-base)" % int(f.based_at_claim))
	if int(f.bandits_left) >= 4:
		why.append("bandits_left=%d (the strike hit nobody)" % int(f.bandits_left))
	if int(f.refused) != 2:
		why.append("refused=%d (want 2: no planes + op loiter; the spoof is dropped unheard)" % int(f.refused))
	if int(f.recruit_refused) != 0:
		why.append("recruit_refused=%d" % int(f.recruit_refused))
	if int(f.crashed) != 0:
		why.append("crashed=%d" % int(f.crashed))

# --- the wire (in memory, through JSON) ----------------------------------------------------------------------------

# --- the wire (tests/test_mp_net.gd Hub, one client) ----------------------------------------------------------------

func _on_bundle(text: String) -> void:
	q.append(["b", text])

func _on_snapshot(slots: Array, u: int, text: String) -> void:
	if slots.has(SLOT):
		q.append(["snap", [u, text, JSON.stringify(host.roster)]])

func _on_desync(info: Dictionary, who: String) -> void:
	info["seen_by"] = who
	desyncs.append(info)

func _on_want_parts(slot: int, u: int) -> void:
	if slot == SLOT and cl.sim != null:
		host.host_parts(slot, u, JSON.parse_string(JSON.stringify(cl.window_recs(u))))

func _on_up(m: Dictionary) -> void:
	up.append(JSON.stringify(m))

func _pump() -> void:
	var batch := q
	q = []
	for m in batch:
		if m[0] == "b":
			if cl.sim != null:
				cl.client_bundle(JSON.parse_string(m[1]))
		else:
			var s2 = Sim.new()
			SaveSystem.from_json(m[1][1], s2)
			if cl.sim != null:
				cl.client_snap(s2, m[1][0], JSON.parse_string(m[1][2]))
			else:
				cl.start_client(s2, SLOT, m[1][0], JSON.parse_string(m[1][2]))
	var ups := up
	up = []
	for e in ups:
		var m = JSON.parse_string(e)
		if m.t == "in":
			host.host_input(SLOT, int(m.u), m.c)
		elif m.t == "hash":
			host.host_hash(SLOT, int(m.u), int(m.h), int(m.tick))
