extends SceneTree
## navy-n5 step 6: the 2-peer lockstep check for the navy commands (briefs/navy-n5.md: SHIP_ORDER and UNLOAD_AT
## through the real command stream, the net path, not direct sim calls; no hash divergence; Linux AND Windows).
## A host and a client net/lockstep.gd wired in memory as in tests/test_mp_net.gd (Hub): every message goes through
## JSON like on the wire (a client's waypoints arrive as floats), the client starts from the host's save (SaveSystem
## JSON snapshot). The host plays pid 1 (a second colony); the client plays pid 0, the navy colony of
## tests/test_outposts_port.gd claim_docks (home dock A, a claim river with dock C, a channel joining the rivers).
## Before the session (the world both start from): a landing craft in the claim river with three riflemen aboard.
## The client's commands, all through Sim.enqueue -> Lockstep (local_command -> host_input -> bundle -> every machine):
##   recruit a patrol boat at dock A; UNLOAD_AT: the craft sails down the claim river and west along the channel and
##   beaches on the south bank (the riflemen step ashore); SHIP_ORDER: the boat sails down the home river and east
##   along the channel, out past COLONY_RADIUS (away: no refuel); AIR_ORDER (reserved: refused on every machine);
##   RETURN_TO_BASE once the boat is there: to the nearest own dock (Army.navy_base: outpost dock C), where it refuels
##   from that outpost's store only (navy-n5b; it holds no FUEL here, so the boat keeps what it had: not topped to full).
##   The host sends a SHIP_ORDER for the client's craft squad (another player's squad: dropped unheard everywhere).
## Every EVERY turns both machines' Lockstep.state_hash must match (and the fixture's, recorded on Linux); the
## Lockstep's own checkpoints (HASH_EVERY) must raise no desync.
##   godot --headless --path . -s tools/qa/navy_cmd_xplat.gd -- [--out=path.json] [--fixture=res://tools/qa/navy_cmd_xplat.json]
## Prints NAVYX lines, then ONE verdict line: "NAVY XPLAT ok os=<os> checked=N diff=0 fixture=<match|none>
## end=<hash> ..." or "NAVY XPLAT FAIL os=<os> <reasons>".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const Ships = preload("res://sim/army/ship.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const R = Defs.Res

const TURNS := 2700
const EVERY := 30
const SLOT := 1            # the client's connection
const NAVY := 0            # the client's colony (pid)
const HOST_PID := 1        # the host's colony
const T_RECRUIT := 30
const T_SPOOF := 45
const T_AIR := 90
const REACH := Vector2i(66, 21)   # the SHIP_ORDER's end (from home): east along the channel, past COLONY_RADIUS 64

var host = Lockstep.new()
var cl = Lockstep.new()
var q: Array = []          # host -> client: ["b", text] / ["snap", [turn, text, roster json]]
var up: Array = []         # client -> host: JSON text
var desyncs: Array = []
var why: PackedStringArray = []
# the scenario (tiles; row / squad ids are the same on every machine)
var h := Vector2i.ZERO
var ida := -1
var pa := 0
var craft := -1
var csq := -1
var isq := -1
var beach := Vector2i(-1, -1)
var sent := {}             # client script: step -> client turn it went out
var boat_start := Vector2i(-1, -1)
var home_port := -1        # the port RETURN_TO_BASE sails to (Army.navy_base: the nearest own dock, outpost dock C)
var obs := {"h": {}, "c": {}}   # per machine: reached, fuel_min, landed, refused, recruit_no
var evlog := 0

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
		print("NAVY XPLAT FAIL os=%s setup %s" % [osn, " ".join(why)])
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
	var got_pid: int = host.host_add_player(SLOT, "Navy", NAVY)
	if got_pid != NAVY:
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
				print("NAVYX diverged turn=%d host=%d client=%d" % [u, hh[u], hc[u]])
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
		print("NAVYX facts client %s" % JSON.stringify(fc, "", true))
	fh["ran_client_cmds"] = int(host.ran_cmds.get(SLOT, 0))
	print("NAVYX facts %s" % JSON.stringify(fh, "", true))
	print("NAVYX sent %s" % JSON.stringify(sent, "", true))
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
			print("NAVYX wrote %s (%d hashes)" % [args.out, hashes.size()])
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
						print("NAVYX fixture turn=%d want=%s got=%d" % [e[0], want.get(int(e[0]), "none"), e[1]])
			if fdiff > 0 or want.size() != hashes.size():
				why.append("fixture_diff=%d (%d vs %d hashes)" % [fdiff, hashes.size(), want.size()])
				fx_s = "diff=%d" % fdiff
			else:
				fx_s = "match"
	host.stop()
	cl.stop()
	var ms := Time.get_ticks_msec() - t0
	if why.is_empty():
		print("NAVY XPLAT ok os=%s checked=%d diff=0 fixture=%s end=%d turns=%d client_cmds=%d ms=%d" % [osn, checked,
			fx_s, end, TURNS, int(fh.ran_client_cmds), ms])
	else:
		print("NAVY XPLAT FAIL os=%s %s" % [osn, " ".join(why)])
	quit()

# --- the world both machines start from -----------------------------------------------------------------------------

func _world():
	var d := OP.claim_docks()
	var s = d[0]
	var c = d[1]
	h = d[2]
	pa = int(d[3])
	ida = int(d[5])
	if pa == 0 or ida <= 0:
		why.append("no_home_dock")
		return null
	c.tech.unlock("naval_yards")
	c.add_colonists(40)
	for item in ArmsScr.ARMS_COUNT:
		c.arms.add(item, 0, 20)
	OP._room(c, R.FUEL, 60)
	c.deposit_goods(R.FUEL, 60)
	if int(c.stock[R.FUEL]) < 10:
		why.append("home_fuel=%d" % int(c.stock[R.FUEL]))
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	if p == null or s.players.size() != 2:
		why.append("no_second_colony")
		return null
	var a = s.army
	var f0 := AD.player_faction(NAVY)
	csq = a.squads.create(f0)
	craft = a.spawn_ship("landing_craft", f0, h.x + 73, h.y - 5, csq)
	isq = a.squads.create(f0)
	for k in 3:
		a.spawn("rifleman", f0, (h.x + 74) * AD.SUB + AD.SUB / 2, (h.y - 6 + k) * AD.SUB + AD.SUB / 2, isq)
	var aboard: int = a.board(craft, isq) if craft >= 0 else 0
	if aboard != 3:
		why.append("aboard=%d craft=%d" % [aboard, craft])
		return null
	beach = Vector2i(h.x + 50, h.y + 24)
	print("NAVYX setup home=%s craft=%s beach=+%s players=%d fuel=%d" % [h, _tile(a, craft) - h, beach - h,
		s.players.size(), int(c.stock[R.FUEL])])
	return s

# --- the scripts ----------------------------------------------------------------------------------------------------

## The client (pid 0), once per client turn: everything goes through its sim's enqueue (net_out -> the Lockstep).
func _client_act() -> void:
	var s = cl.sim
	var u: int = cl.turn
	var a = s.army
	if u == T_RECRUIT:
		s.enqueue(Commands.recruit(s.tick, ida, "patrol_boat", 1))
		var ct := _tile(a, craft)
		s.enqueue(CA.unload_at(s.tick, csq, beach.x, beach.y, [ct, Vector2i(ct.x, h.y + 21), Vector2i(beach.x, h.y + 21),
			Vector2i(beach.x, beach.y - 1)]))
		sent["recruit+unload_at"] = u
	elif u == T_AIR:
		s.enqueue(CA.air_order(s.tick, csq, "patrol", beach.x, beach.y))
		sent["air_order"] = u
	if u <= T_RECRUIT:
		return
	var b := _boat(s)
	if b < 0:
		return
	if not sent.has("ship_order"):
		boat_start = _tile(a, b)
		s.enqueue(CA.ship_order(s.tick, a.squad[b], [boat_start, Vector2i(boat_start.x, h.y + REACH.y), h + REACH]))
		sent["ship_order"] = u
	elif not sent.has("return_to_base") and u >= int(sent.ship_order) + 60 and _tile(a, b) == h + REACH:
		# the route the player's view would plan: Army.navy_base (read-only; it reads army.sim, bound only in a tick)
		var was = a.sim
		a.sim = s
		var nb: Dictionary = a.navy_base(a.squad[b])
		a.sim = was
		sent["return_to_base"] = u
		if nb.is_empty():
			why.append("no_navy_base")
			return
		home_port = int(nb.port)
		var at: Vector2i = nb.at
		var cur := _tile(a, b)
		s.enqueue(CA.return_to_base(s.tick, a.squad[b], [cur, Vector2i(at.x, cur.y), at]))
		print("NAVYX return_to_base client_turn=%d port=%d (dock A %d) from=+%s to=+%s fuel=%d/%d" % [u, home_port, pa,
			cur - h, at - h, a.fuel[b], a.fuelmax[b]])

## The host (pid 1): a SHIP_ORDER for the client's craft squad (another player's: every machine drops it).
func _host_act() -> void:
	if host.turn == T_SPOOF and not sent.has("spoof"):
		var s = host.sim
		s.enqueue(CA.ship_order(s.tick, csq, [Vector2i(h.x + 71, h.y + 21), Vector2i(h.x + 71, h.y + 8)]))
		sent["spoof"] = host.turn

## The colony's patrol boat (the warship auto squad's first ship), or -1.
func _boat(s) -> int:
	var c = s.players[NAVY].colony
	if c.mil == null or c.mil.sq.size() <= B.G_SHIP:
		return -1
	var sq := int(c.mil.sq[B.G_SHIP])
	var a = s.army
	if sq < 0 or not a.squads.is_live(sq):
		return -1
	for m in a.squads.members[sq]:
		if a.is_live(m) and a.mover[m] == AD.Mover.SHIP:
			return m
	return -1

func _tile(a, u: int) -> Vector2i:
	return Vector2i(a.x[u] >> 8, a.y[u] >> 8)

# --- per-turn bookkeeping -------------------------------------------------------------------------------------------

func _after(ls, hashes: Dictionary, tag: String) -> void:
	var s = ls.sim
	if ls.turn % EVERY == 0:
		hashes[ls.turn] = Lockstep.state_hash(s)
	var o: Dictionary = obs[tag]
	var a = s.army
	var b := _boat(s)
	if b >= 0:
		var bt := _tile(a, b)
		var fu := int(a.fuel[b])
		o["fuel_min"] = mini(int(o.get("fuel_min", 1 << 30)), fu)
		if fu > int(o.get("fuel_prev", fu)):   # a rise = a top-up (ships only burn fuel otherwise)
			o["fuel_top"] = maxi(int(o.get("fuel_top", 0)), fu)
		o["fuel_prev"] = fu
		if bt == h + REACH and not o.has("reached"):
			o["reached"] = ls.turn
	if not o.has("landed") and _landed(a) == 3:
		o["landed"] = ls.turn
	# events are view-only (never saved or hashed) and capped at 20: drain them each turn so none are missed
	for i in s.events.size():
		var t := String(s.events[i])
		if t.contains("Can't order that"):
			o["refused"] = int(o.get("refused", 0)) + 1
		if t.contains("Can't recruit"):
			o["recruit_no"] = int(o.get("recruit_no", 0)) + 1
		if tag == "h" and evlog < 60:
			evlog += 1
			print("NAVYX event turn=%d to=%d %s" % [ls.turn, int(s.event_to[i]) if i < s.event_to.size() else -9, t])
	s.events.clear()
	s.event_to.clear()
	if tag == "h" and ls.turn % 300 == 0:
		var cs := (_tile(a, craft) - h) if a.is_live(craft) else Vector2i(-1, -1)
		var bs := (_tile(a, b) - h) if b >= 0 else Vector2i(-1, -1)
		print("NAVYX turn=%d craft=+%s boat=+%s fuel=%s landed=%d" % [ls.turn, cs, bs,
			("%d/%d" % [a.fuel[b], a.fuelmax[b]]) if b >= 0 else "-", _landed(a)])

## Riflemen of the craft's party standing on dry land within 3 tiles of the beach.
func _landed(a) -> int:
	var n := 0
	if not a.squads.is_live(isq):
		return 0
	for m in a.squads.members[isq]:
		if not a.is_live(m) or a.ships.riding.has(m):
			continue
		var t := _tile(a, m)
		if a.los.tile(t.x, t.y) != Defs.Terrain.WATER and Defs.tile_dist(t, beach) <= 3:
			n += 1
	return n

func _facts(s, tag: String) -> Dictionary:
	var a = s.army
	var b := _boat(s)
	var o: Dictionary = obs[tag]
	var f := {}
	var ships := 0
	for u in a.n:
		if a.is_live(u) and a.mover[u] == AD.Mover.SHIP and a.faction[u] == AD.player_faction(NAVY):
			ships += 1
	f["ships"] = ships
	f["boat"] = b >= 0
	f["landed"] = _landed(a)
	f["craft_route"] = a.ships.route.has(craft)
	f["reached"] = o.has("reached")
	f["landed_turn"] = int(o.get("landed", -1))
	f["reached_turn"] = int(o.get("reached", -1))
	f["fuel_min"] = int(o.get("fuel_min", -1))
	f["fuel_top"] = int(o.get("fuel_top", -1))
	if b >= 0:
		var bv: Vector2i = s.transport.port(home_port).berth if home_port > 0 else Vector2i(-999, -999)
		f["boat_home_dist"] = Defs.tile_dist(_tile(a, b), bv)
		f["home_port"] = home_port
		f["boat_route"] = a.ships.route.has(b)
		f["boat_fuel"] = int(a.fuel[b])
		f["boat_fuelmax"] = int(a.fuelmax[b])
	f["refused"] = int(o.get("refused", 0))
	f["recruit_refused"] = int(o.get("recruit_no", 0))
	f["home_fuel"] = int(s.players[NAVY].colony.stock[R.FUEL])
	return f

func _judge(f: Dictionary) -> void:
	for k in ["recruit+unload_at", "ship_order", "air_order", "return_to_base", "spoof"]:
		if not sent.has(k):
			why.append("not_sent:%s" % k)
	if int(f.ships) != 2 or not bool(f.boat):
		why.append("ships=%d" % int(f.ships))
	if int(f.landed) != 3:
		why.append("landed=%d" % int(f.landed))
	if not bool(f.reached):
		why.append("boat_never_reached_the_channel_end")
	if int(f.get("boat_home_dist", 99)) > 10:   # (a finished route stays on record: boat_route is logged, not judged)
		why.append("boat_not_home dist=%d" % int(f.get("boat_home_dist", 99)))
	# the refill lands once, on the away -> home flip (NAVY_HOME_R from the berth); the last tiles in burn a little more
	if int(f.fuel_min) >= int(f.get("boat_fuelmax", 0)) or int(f.fuel_top) != int(f.get("boat_fuelmax", -1)):
		why.append("refuel fuel_min=%d top=%d fuel=%d/%d" % [int(f.fuel_min), int(f.fuel_top), int(f.get("boat_fuel", 0)),
			int(f.get("boat_fuelmax", 0))])
	if int(f.refused) != 1:
		why.append("refused=%d (want 1: the AIR_ORDER; the spoof is dropped unheard)" % int(f.refused))
	if int(f.recruit_refused) != 0:
		why.append("recruit_refused=%d" % int(f.recruit_refused))
	if int(f.ran_client_cmds) != 5:
		why.append("ran_client_cmds=%d (want 5)" % int(f.ran_client_cmds))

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
