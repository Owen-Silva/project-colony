extends SceneTree
## The long hands-off test of the space build (lane space-soak). One game played on several machines in one process:
##   A = the host (net/lockstep.gd), B = a real friend's machine, a third player who only sends orders, up to three
##   machines loaded from saves of A, and a friend who joins late. Every message travels as text. Everything after the
##   start is done by ORDERS (Universe.send -> net/lockstep.gd -> the bundles); the sim's own functions are never called
##   on a machine that plays, only on throw-away copies that weigh a landing.
##   godot --headless --path . -s tools/space_soak.gd -- --seed=1 --days=20 [--wall=3000] [--break=cargo|late|forget]
## Prints one DAY line a day and one last line, "SPACE SOAK OK|BAD ...". The kinds of event that did not happen are in
## zero=; tools/cloud_space_soak.sh wants every kind at least once over all its seeds.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Commands = preload("res://sim/commands.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Universe = preload("res://sim/space/universe.gd")
const Ships = preload("res://sim/space/ship.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Flights = preload("res://sim/space/flights.gd")
const Power = preload("res://sim/power.gd")
const Pad = preload("res://sim/space/pad.gd")
const Rest = preload("res://sim/space/rest.gd")
const Census = preload("res://sim/space/census.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const F = preload("res://tests/test_space_flights.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const ShipRig = preload("res://tests/test_space_ship.gd")
const Books = preload("res://tests/test_space_books.gd")
const R = Defs.Res

const HOME := 0                    # Universe.HOME; checked at the start
const CHECK := 600                 # ticks between two full checks
const CREW := 24                   # places in the works crew: two pads of six, the generators, the stores
const PLAY := 30                   # turns between two looks at one player's affairs
const KINDS := ["pad", "plant", "ship_built", "launch", "land", "colony", "goods_out", "goods_back", "hero", "settlers",
	"trade_colony", "trade_player", "leave_flight", "ban", "sleep", "wake", "full_pad", "no_room", "not_yours",
	"taken_back", "raid_loading", "load", "load_air", "late_join"]
const NAMES := ["Ana", "Ben", "Cy", "Dee"]
## What the host tops a home town up to with "cheat give" orders: [good, how much].
const KEEP := [[R.BREAD, 130], [R.LOGS, 110], [R.STONE, 110], [R.PLANKS, 110], [R.STEEL, 110], [R.ALLOY, 45],
	[R.ENGINE, 10], [R.ELECTRONICS, 55], [R.FUEL, 65], [R.CONCRETE, 125]]

var seed_ := 1
var days := 20
var wall := 3000
var broken := ""
var rng := RandomNumberGenerator.new()

var host = Lockstep.new()
var cls := {}                      # slot -> Lockstep, null while his world is on the way. 90 and up = loaded from a save
var inbox := {}                    # slot -> [[kind, payload]]
var up: Array = []                 # [slot, text] from the clients to the host
var stub: Array = []               # the orders of player 2, who has no machine of his own here
var here := {}                     # pid -> true: in the game now
var late_cmd = null                # --break=late: the order that machine B gets one turn late
var broke := false                 # the break has been done

var P := {}                        # pid -> what the player remembers
var kinds := {}
var fails: Array = []              # [tick, words]
var notes := {}
var refused := {}                  # words -> how often
var trips := 0
var towns := {}                    # "pid@planet"
var gave := 0
var deals_done := {}
var weighed := 0
var unweighed := 0
var orders := 0
var joins := 0
var loads := 0
var flying := {}                   # ship id -> [t0, census of its load at the launch, to, goods, pid]
var arrived := {}                  # "id@t1" of the landings weighed on arrival
var had := {}                      # ship id -> phase one turn ago
var napping := {}
var ordered := {}                  # "pid@pad" -> a rocket was ordered there
var weigh := {}                    # the order being weighed with the clock standing still
var plan := {}                     # what this seed does when
var back: Array = []               # [tick, pid]: who comes back when
var gone_mid := {}                 # pid -> he left with a ship in the air
var last_deal := -100000
var t_start := 0

func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=")
		var v := kv[1] if kv.size() > 1 else ""
		match kv[0]:
			"seed": seed_ = int(v)
			"days": days = int(v)
			"wall": wall = int(v)
			"break": broken = v
	t_start = Time.get_ticks_msec()
	if _start():
		_play_all()
	_end()
	quit(0)

# --- The checks (static: tests/test_space_soak.gd proves that each of them can fail) ----------------------------------

## People, heroes, goods and coins that are more or fewer now. parts = a rocket was taken apart: what it was built of
## may have come in.
static func losses(was: Dictionary, now: Dictionary, parts := false) -> Array:
	var out: Array = []
	for k in _keys(was, now):
		if not (k in ["people", "heroes", "coins", "squads"] or String(k).begins_with("good ") or String(k).begins_with("arms ")):
			continue
		var d := int(now.get(k, 0)) - int(was.get(k, 0))
		if d == 0:
			continue
		if parts and d > 0 and d <= _part(String(k)):
			continue
		out.append("%s %s: %d, now %d" % [k, "lost" if d < 0 else "made", int(was.get(k, 0)), int(now.get(k, 0))])
	return out

## The other sums (ages, health, experience) that moved.
static func odd(was: Dictionary, now: Dictionary) -> Array:
	var out: Array = []
	for k in _keys(was, now):
		if int(now.get(k, 0)) != int(was.get(k, 0)) and not String(k).begins_with("good ") \
				and not (k in ["people", "heroes", "coins", "squads"]) and not String(k).begins_with("arms "):
			out.append("%s: %d, now %d" % [k, int(was.get(k, 0)), int(now.get(k, 0))])
	return out

static func _keys(a: Dictionary, b: Dictionary) -> Array:
	var ks: Array = a.keys()
	for k in b:
		if not a.has(k):
			ks.append(k)
	ks.sort()
	return ks

static func _part(k: String) -> int:
	for w in PadTest.WHOLE:
		if k == "good " + String(Defs.RES_IDS[w[0]]):
			return int(w[1])
	return 0

## The first ship whose trip is not as it should be, or "".
static func ships_bad(u) -> String:
	var ids := {}
	for r in u.fleet.rows:
		var id := int(r.id)
		if ids.has(id):
			return "ship %d is on the list twice" % id
		ids[id] = true
		if int(r.ph) != Ships.Ph.WAY:
			if not int(r.ph) in [Ships.Ph.LOADING, Ships.Ph.LANDED, Ships.Ph.LOST]:
				return "ship %d is in no known phase (%d)" % [id, int(r.ph)]
			continue
		var must: int = Ships.trip_ticks(u.gal(), int(r.from), int(r.to))
		if int(r.t1) - int(r.t0) != must:
			return "ship %d takes %d ticks for a trip of %d" % [id, int(r.t1) - int(r.t0), must]
		if not (r.at as Array).is_empty() and u.tick > int(r.t1) + CHECK and u.bodies.has(int(r.to)) \
				and not Manifest.crowded(u.bodies[int(r.to)], int(r.pid), r.load):
			return "ship %d is %d ticks late though a place was picked" % [id, u.tick - int(r.t1)]
	return ""

## Stock below 0, a person twice in one town, a hero in two places, books that do not add up: the first of them, or "".
static func towns_bad(u) -> String:
	for id in u.ids:
		var s = u.bodies[id]
		for p in s.players:
			var c = p.colony
			if c == null:
				continue
			for r in Defs.RES_COUNT:
				if int(c.stock[r]) < 0:
					return "stock below 0: player %d on planet %d has %d %s" % [p.pid, id, int(c.stock[r]), Defs.RES_IDS[r]]
			var seen := {}
			for a in c.agents:
				if seen.has(int(a.id)):
					return "person counted twice: %d in player %d's town on planet %d" % [int(a.id), p.pid, id]
				seen[int(a.id)] = true
		var why := Census.books(s)
		if why != "":
			return "books on planet %d: %s" % [id, why]
	for pid in u.home.players.size():
		var n := 0
		for id in u.ids:
			var p = u.bodies[id].player(pid)
			n += 1 if p != null and p.present else 0
		for r in u.fleet.rows:
			n += 1 if int(r.pid) == pid and (r.load as Dictionary).has("hero") else 0
		if n > 1:
			return "person counted twice: the hero of player %d is in %d places" % [pid, n]
		if n == 0 and u.online(pid):
			return "person lost: the hero of player %d is nowhere" % pid
	return ""

## A short look at a world, cheap enough for every turn: equal worlds give equal text.
static func glance(u) -> String:
	var out: Array = [u.tick, u.naps.keys()]
	for r in u.fleet.rows:
		out.append([int(r.id), int(r.ph), int(r.t0), int(r.t1), str(r.at), Manifest.goods_in(r.load),
			(r.load as Dictionary).get("people", []).size(), (r.load as Dictionary).has("hero")])
	for id in u.ids:
		for p in u.bodies[id].players:
			if p.colony != null:
				out.append([id, hash(p.colony.stock), p.colony.agents.size(), int(p.colony.next_id), p.present])
	return str(out)

## What differs between two worlds, in words.
static func what_differs(a, b) -> String:
	if a.tick != b.tick:
		return "tick %d/%d" % [a.tick, b.tick]
	var ia: Array = a.fleet.rows.map(func(r): return int(r.id))
	var ib: Array = b.fleet.rows.map(func(r): return int(r.id))
	for id in ia:
		if not ib.has(id):
			return "ship %d is missing" % id
	for id in ib:
		if not ia.has(id):
			return "ship %d is one too many" % id
	for i in ia.size():
		var ra: Dictionary = a.fleet.rows[i]
		var rb: Dictionary = b.fleet.rows[i]
		var d := Census.diff(Census.of_load(ra.load), Census.of_load(rb.load))
		if not d.is_empty():
			return "the load of ship %d differs, %s" % [ia[i], "; ".join(d.slice(0, 3))]
	var t := Books._differs(JSON.parse_string(SaveSystem.to_json(a, 1)), JSON.parse_string(SaveSystem.to_json(b, 1)), "")
	return t.strip_edges().left(400) if t != "" else "nothing that a save holds"

## A person's family as the running town looks it up (cit.household_of, an index no save holds) and as his own row says
## (what a machine that loads the world builds that index from), where the two differ. Reads only.
static func family_index_bad(u) -> Array:
	var out: Array = []
	for id in u.ids:
		for p in u.bodies[id].players:
			var c = p.colony
			if c == null or c.cit_host == null or c.cit == null:
				continue
			var men: Array = c.agents.duplicate()
			var lt = u.bodies[id].letters
			var away: Array = [] if lt == null else lt.couriers.filter(func(k): return int(k.pid) == int(p.pid)).map(func(k): return k.agent)
			men.append_array(away)                 # a courier on the road is not in colony.agents
			for a in men:
				var idx := int(c.cit.household_of(int(a.id)))
				var row := int(a.get("hh", 0))
				if idx != row:
					var is_in: Array = []
					for h in c.cit.hh.ids():
						if c.cit.hh.members[h].has(int(a.id)):
							is_in.append(int(h))
					out.append("person %d of player %d on planet %d: family %d by the index, %d by the row, member of %s%s" % [int(a.id), int(p.pid), int(id), idx, row, is_in, ", away as a courier" if away.has(a) else ""])
	return out

## The values of the towns' own objects that are not the same right after a load: what the save does not carry.
## Most are harmless (caches); a list to read when a loaded machine differs later. Reads only.
static func not_carried(a, b) -> Array:
	var out: Array = []
	for id in a.ids:
		for i in a.bodies[id].players.size():
			var ca = a.bodies[id].players[i].colony
			var cb = b.bodies[id].players[i].colony
			if ca == null or cb == null:
				continue
			_vars_differ(ca, cb, "%d.%d.colony" % [id, i], out)
			for k in ["cit_host", "cit", "families"]:
				_vars_differ(ca.get(k), cb.get(k), "%d.%d.%s" % [id, i, k], out)
			if ca.get("cit") != null and cb.get("cit") != null:
				for k in ["hh", "ch", "gov", "land", "planner", "barter", "jobs", "schools", "sk"]:
					_vars_differ(ca.cit.get(k), cb.cit.get(k), "%d.%d.cit.%s" % [id, i, k], out)
	return out

static func _vars_differ(x, y, path: String, out: Array) -> void:
	if x == null or y == null:
		if (x == null) != (y == null):
			out.append(path + " missing")
		return
	for q in x.get_property_list():
		if (int(q.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		var v = x.get(q.name)
		var w = y.get(q.name)
		if v is Object or v is Callable or w is Object or w is Callable:
			continue
		if typeof(v) == typeof(w) and v == w:
			continue
		var sv := str(v)
		var sw := str(w)
		if sv == sw:
			continue
		var at := 0
		while at < mini(sv.length(), sw.length()) and sv[at] == sw[at]:
			at += 1
		out.append("%s.%s ..%s / ..%s" % [path, q.name, sv.substr(maxi(0, at - 12), 40), sw.substr(maxi(0, at - 12), 40)])

# --- The machines ----------------------------------------------------------------------------------------------------

func _bundle(text: String) -> void:
	for s in inbox:
		inbox[s].append(["b", _late(text) if s == 1 and broken == "late" else text])

## --break=late: machine B gets the first space_load one turn after everybody else.
func _late(text: String) -> String:
	if late_cmd != null:
		var b: Dictionary = JSON.parse_string(text)
		var c: Array = b.get("c", [])
		c.push_front([late_cmd[0], [late_cmd[1]]])
		b["c"] = c
		late_cmd = null
		return JSON.stringify(b)
	if broke or not text.contains("space_load"):
		return text
	var b: Dictionary = JSON.parse_string(text)
	for e in b.get("c", []):
		for cmd in e[1]:
			if String(cmd.type) == "space_load":
				late_cmd = [e[0], cmd]
				(e[1] as Array).erase(cmd)
				broke = true
				print("BREAK late tick=%d: machine B gets player slot %d's space_load one turn late" % [host.uni.tick, int(e[0])])
				return JSON.stringify(b)
	return text

func _snapshot(slots: Array, turn: int, text: String) -> void:
	for s in slots:
		if inbox.has(int(s)):
			inbox[int(s)].append(["snap", [turn, text, host.roster.duplicate(true)]])

func _join(slot: int, name: String, pid := -1) -> void:
	if slot != 2:                      # player 2 has no machine here: his orders come from `stub`
		cls[slot] = null
		inbox[slot] = []
	host.host_add_player(slot, name, pid)
	here[slot] = true
	joins += 1

func _leave(slot: int) -> void:
	host.host_remove_player(slot)
	here.erase(slot)
	if cls.has(slot):
		_drop(cls[slot])
		cls.erase(slot)
		inbox.erase(slot)

func _drop(ls) -> void:
	if ls == null:
		return
	ls.stop()
	for sg in ls.get_signal_list():
		for c in ls.get_signal_connection_list(sg.name):
			ls.disconnect(sg.name, c.callable)

func _start_machine(slot: int, turn: int, text: String, roster: Dictionary) -> void:
	var u = Universe.new()
	var err := SaveSystem.from_json(text, u)
	if err != "":
		_fail("%s can't load the world: %s" % [_name(slot), err])
		return
	var ls = Lockstep.new()
	ls.pace = false
	if slot < 90:
		ls.to_host.connect(func(x): up.append([slot, JSON.stringify(x)]))
	ls.desynced.connect(func(i): _fail("%s says the worlds differ: %s" % [_name(slot), str(i).left(200)]))
	cls[slot] = ls
	ls.start_client(u, slot, turn, JSON.parse_string(JSON.stringify(roster)))

func _name(slot: int) -> String:
	return "machine load%d" % (slot - 89) if slot >= 90 else "machine B" if slot == 1 else "machine of player %d" % slot

func _pump() -> void:
	for s in cls.keys():
		var got: Array = inbox[s]
		inbox[s] = []
		for m in got:
			if m[0] == "snap":
				if cls[s] == null:
					_start_machine(s, m[1][0], m[1][1], m[1][2])
				else:
					_fail("%s was sent the world again" % _name(s))
			elif cls[s] != null:
				cls[s].client_bundle(JSON.parse_string(m[1]))
		if cls[s] != null:
			while cls[s].ready():
				cls[s].run_next()
	var got := up
	up = []
	for m in got:
		var x: Dictionary = JSON.parse_string(m[1])
		if x.t == "in":
			host.host_input(m[0], int(x.u), x.c)
		elif x.t == "hash":
			host.host_hash(m[0], int(x.u), int(x.h), int(x.tick))

## One turn on every machine. False = the game can't go on.
func _turn() -> bool:
	for k in 20:
		if here.has(2) and host.missing().has(2):
			var c: Array = stub
			stub = []
			host.host_input(2, host.turn, JSON.parse_string(JSON.stringify(c)))
		if host.ready():
			break
		_pump()
	if not host.ready():
		_fail("the host waits for %s at turn %d (%s)" % [host.missing(), host.turn, host.stopped])
		return false
	_before_landings()
	host.run_next()
	_pump()
	_hear()
	_compare()
	return fails.is_empty()

## The first turn after which two machines are not the same any more names the tick.
func _compare() -> void:
	var g := ""
	for s in cls:
		if cls[s] == null:
			continue
		if cls[s].turn != host.turn:
			_fail("%s is at turn %d, the host at %d %s" % [_name(s), cls[s].turn, host.turn, cls[s].stopped])
			return
		if g == "":
			g = glance(host.uni)
		if glance(cls[s].uni) != g:
			_fail("%s differs: %s" % [_name(s), what_differs(host.uni, cls[s].uni)])
			return

func _fail(words: String) -> void:
	fails.append([host.uni.tick if host.uni != null else 0, words])
	if fails.size() <= 5:
		print("FAIL tick=%d %s" % [fails[-1][0], words])

func _note(k: String) -> void:
	if not notes.has(k) and notes.size() < 40:
		print("NOTE tick=%d %s" % [host.uni.tick, k.left(300)])
	notes[k] = int(notes.get(k, 0)) + 1

func _did(k: String, n := 1) -> void:
	kinds[k] = int(kinds.get(k, 0)) + n

## What the game told the players in this turn (kept nowhere else: the lists are for the screen only).
func _hear() -> void:
	for id in host.uni.ids:
		for t in host.uni.bodies[id].events:
			var s := String(t)
			if s == Manifest.E_NOT_YOURS:
				_did("not_yours")
			elif s == Flights.E_STORE or s == Manifest.E_POP or s == Flights.HERO_ONLY:
				_did("no_room")
			elif s == "There is already a rocket on this pad.":
				_did("full_pad")
			elif not (s.ends_with(".") and s.length() < 90 and (s.begins_with("There ") or s.begins_with("That ")
					or s.begins_with("You ") or s.begins_with("Bring ") or s.begins_with("Land ") or s.begins_with("Pick ")
					or s.begins_with("Storage ") or s.begins_with("Someone ") or s.begins_with("Not ") or s.begins_with("No "))):
				continue
			if refused.has(s) or refused.size() < 60:
				refused[s] = int(refused.get(s, 0)) + 1
	for u in _worlds():
		for id in u.ids:
			u.bodies[id].events.clear()
			u.bodies[id].event_to.clear()

func _worlds() -> Array:
	var out: Array = [host.uni]
	for ls in cls.values():
		if ls != null:
			out.append(ls.uni)
	return out

# --- The start -------------------------------------------------------------------------------------------------------

func _start() -> bool:
	rng.seed = seed_ * 7919 + 17
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = false
	var s = Sim.new()
	s.new_game(seed_, -1, -1, Sim.GEN_GAME)
	s.difficulty = Defs.Difficulty.PEACEFUL
	for pid in [1, 2]:
		var h: Vector2i = s.colony.home
		var at: Vector2i = s.find_landing(posmod(h.x + (90 if pid == 1 else -90), Defs.WORLD_W), h.y)
		s.add_player(NAMES[pid], "", pid, at)
	for p in s.players:
		if p.colony == null or not _gift(s, int(p.pid)):
			print("SPACE SOAK BAD seed=%d no room for the town of player %d" % [seed_, int(p.pid)])
			return false
	var u = Universe.around(s)
	if u.HOME != HOME or u.target() < 0:
		print("SPACE SOAK BAD seed=%d no planet to fly to" % seed_)
		return false
	print("START seed=%d days=%d sun=%s weather=%s. Given, not earned: the tech, grown colonists, a town with a pad, one ready rocket each, power for ever, goods by the host's give orders; the rest by orders."
		% [seed_, days, s.sun_on, s.weather_on])
	print("routes: %s" % ("in this build, not played by this tool yet" if CmdCheck.FIELDS.keys().any(func(k): return String(k).begins_with("space_route")) else "not in this build"))
	host.pace = false
	host.start_host(u, NAMES[0], 0)
	host.bundle_out.connect(_bundle)
	host.snapshot_out.connect(_snapshot)
	host.desynced.connect(func(i): _fail("the host says the worlds differ: %s" % str(i).left(200)))
	host.input_refused.connect(func(slot, why): _note("input of slot %d refused: %s" % [slot, why]))
	host.letter_dropped.connect(func(pid, why): _note("a deal of player %d was dropped: %s" % [pid, why]))
	here[0] = true
	for pid in [1, 2]:
		host.host_sys(Commands.player_offline(0, pid))
	_join(1, NAMES[1], 1)
	_join(2, NAMES[2], 2)
	joins = 0
	for pid in 4:
		P[pid] = {"hold": rng.randi_range(0, 900) * pid, "stay": {}, "taken": {}, "moved": {}, "unloaded": {}, "raid": false,
			"wrong": 0, "full": 0, "place": {}, "staff": {}, "home_n": 0}
	var all := days * Defs.DAY_TICKS
	plan = {"end": all, "loads": [all / 4, all / 2, all * 3 / 4], "leave": {1: rng.randi_range(all / 10, all / 3), 2: rng.randi_range(all / 3, all / 2)},
		"late": all * 55 / 100 + rng.randi_range(0, all / 20), "ban": all * 80 / 100, "raid": rng.randi_range(0, 2)}
	host.uni.send(HOME, Commands.set_speed(0, 3))
	return true

## The town a player starts with: what the space tests give (tools/qa/space_rig.gd), for any player.
func _gift(s, pid: int) -> bool:
	var c = s.player(pid).colony
	c.difficulty = Defs.Difficulty.PEACEFUL
	c.tech.levels_switch_on()
	c.tech.unlock_all(true)
	for id in ["space_alloys", "rocketry", "space_flight"]:
		c.tech.done[id] = true
	var p := _spot(s, c, 14, 12)
	if p.x < 0:
		return false
	var pad := _put(c, "launch_pad", p.x + 4, p.y + 2)
	_put(c, "warehouse", p.x + 10, p.y + 2)
	_put(c, "warehouse", p.x + 10, p.y + 6)
	for i in 4:
		_put(c, "house", p.x, p.y + 1 + i * 3)
	_put(c, "power_pole", p.x + 8, p.y + 7)
	for i in 4:
		_put(c, "coal_generator", p.x + 4 + (i % 2) * 2, p.y + 7 + (i / 2) * 2)["fuel"] = 2000000000
	ShipRig._grow(s, pid, 22)
	for w in KEEP:
		c.deposit_goods(int(w[0]), maxi(0, int(w[1]) - int(c.stock[w[0]])))   # by the books of the citizens too
	pad["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	c.set_workers(int(pad.id), 6)
	return true

static func _put(c, kind: String, x: int, y: int) -> Dictionary:
	var b: Dictionary = c._new_building(kind, posmod(x, Defs.WORLD_W), y)
	c._add_building(b)
	c.debug_complete(int(b.id))
	return c.building(int(b.id))

static func _spot(s, c, w: int, h: int) -> Vector2i:
	for r in range(6, 45):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var ok := true
				for oy in range(-1, h + 1):
					for ox in range(-1, w + 1):
						ok = ok and s.world.passable(posmod(c.home.x + dx + ox, Defs.WORLD_W), c.home.y + dy + oy)
					if not ok:
						break
				if ok:
					return Vector2i(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)
	return Vector2i(-1, -1)

# --- The game --------------------------------------------------------------------------------------------------------

func _play_all() -> void:
	var day := 0
	var next_check := CHECK
	var turns := 0
	while host.uni.tick < plan.end and fails.is_empty():
		if not _turn():
			return
		turns += 1
		_scan()
		if not weigh.is_empty():
			_weigh_on()
		elif not host.uni.home.paused:
			_happen()
			if weigh.is_empty() and turns % PLAY < 3 and turns >= 40:
				_play(turns % PLAY)
			elif weigh.is_empty() and turns % 200 == 50:
				_feed()
			elif weigh.is_empty() and turns % 100 == 70:
				_trade()
		if host.uni.tick >= next_check:
			next_check = host.uni.tick - host.uni.tick % CHECK + CHECK
			_check()
		if host.uni.tick / Defs.DAY_TICKS > day:
			day = host.uni.tick / Defs.DAY_TICKS
			_day_line(day)
			if (Time.get_ticks_msec() - t_start) / 1000 > wall:
				_fail("out of time: %d s for %d days" % [wall, day])
	if fails.is_empty():
		_check()

func _day_line(day: int) -> void:
	var u = host.uni
	print("DAY %d tick=%d people=%s trips=%d ships=%d colonies=%d asleep=%d weighed=%d orders=%d machines=%d s=%d pads=%s zero=%s" % [day, u.tick,
		"/".join(u.home.players.map(func(p): return str(0 if p.colony == null else p.colony.agents.size()))), trips,
		u.fleet.rows.size(), towns.size(), u.naps.size(), weighed, orders, 2 + cls.size() - (0 if here.has(2) else 1),
		(Time.get_ticks_msec() - t_start) / 1000, _pad_words(), _zero()])

## Every home pad: which step its rocket is at and why it does not go on.
func _pad_words() -> String:
	var out: Array = []
	for pid in 3:
		if host.uni.home.player(pid).colony == null:
			continue
		for b in _pads(pid):
			out.append("%d:%s%s" % [pid, "-" if not b.has("rk") else "%d.%d" % [int(b.rk.s), int(b.rk.n)],
				"" if Pad.why(host.uni.home, b) == "" else "(%s)" % Pad.why(host.uni.home, b)])
	return "[%s]" % " ".join(out)

func _zero() -> String:
	var z := KINDS.filter(func(k): return int(kinds.get(k, 0)) == 0)
	return "none" if z.is_empty() else ",".join(z)

func _check() -> void:
	var h := F._hash(host.uni)
	for s in cls:
		if cls[s] != null and F._hash(cls[s].uni) != h:
			_fail("%s differs since the last %d ticks: %s" % [_name(s), CHECK, what_differs(host.uni, cls[s].uni)])
			return
	for why in [ships_bad(host.uni), towns_bad(host.uni)]:
		if why != "":
			_fail(why)
	for why in family_index_bad(host.uni):
		_note(why)
	for r in host.uni.fleet.rows:
		if int(r.ph) == Ships.Ph.WAY and (r.at as Array).is_empty() and host.uni.tick > int(r.t1) + 7200 and host.uni.online(int(r.pid)) and here.has(int(r.pid)):
			_note("ship %d of player %d waits over planet %d for more than 7200 ticks" % [int(r.id), int(r.pid), int(r.to)])

## An order of player pid for planet body, as his machine sends it.
func _order(pid: int, body: int, cmd: Dictionary) -> void:
	var why := CmdCheck.refusal(cmd)
	if why != "":
		_fail("the tool made a bad order: %s %s" % [str(cmd).left(150), why])
		return
	orders += 1
	if pid == 0:
		host.uni.send(body, cmd)
	elif pid == 2:
		if body != HOME:
			cmd["body"] = body
		stub.append(cmd)
	elif cls.get(pid) != null:
		cls[pid].uni.send(body, cmd)

# --- Weighing: everything counted before and after ---------------------------------------------------------------------

## The order runs with the clock standing still, and everything there is is counted before and after it.
func _weigh(pid: int, body: int, cmd: Dictionary, what: String) -> void:
	weigh = {"pid": pid, "body": body, "cmd": cmd, "what": what, "step": 0, "at": host.turn + host.delay + 3}
	host.uni.send(HOME, Commands.set_paused(0, true))

func _weigh_on() -> void:
	if host.turn < int(weigh.at):
		return
	var u = host.uni
	weigh.at = host.turn + host.delay + 3
	weigh.step = int(weigh.step) + 1
	match int(weigh.step):
		1:
			if not u.home.paused:
				_note("the pause did not come")
			weigh["was"] = F._count(u)
			weigh["naps"] = u.naps.keys()
			_order(int(weigh.pid), int(weigh.body), weigh.cmd)
		2:
			if u.naps.keys() == weigh.naps:
				_weighed("%s of player %d on planet %d" % [weigh.what, int(weigh.pid), int(weigh.body)], weigh.was, F._count(u), int(weigh.body) == HOME and weigh.what == "unload")
			else:
				unweighed += 1
			if weigh.what == "land":
				_weigh_landing(int(weigh.cmd.ship))
			u.send(HOME, Commands.set_paused(0, false))
		_:
			weigh = {}

func _weighed(what: String, was: Dictionary, now: Dictionary, parts: bool) -> void:
	weighed += 1
	var bad := losses(was, now, parts)
	if not bad.is_empty():
		_fail("%s: %s" % [what, "; ".join(bad.slice(0, 4))])
	var o := odd(was, now)
	if not o.is_empty():
		_note("%s moved %s" % [what.get_slice(" ", 0), "; ".join(o.slice(0, 3))])

## Ships that come down in the next turn: is all aboard that left, and does a copy of the world lose nothing by it?
func _before_landings() -> void:
	var u = host.uni
	if u.home.paused:
		return
	for r in u.fleet.rows.duplicate():
		var id := int(r.id)
		if int(r.ph) != Ships.Ph.WAY or int(r.t1) > u.tick + int(u.home.speed) or arrived.has("%d@%d" % [id, int(r.t1)]):
			continue
		arrived["%d@%d" % [id, int(r.t1)]] = true
		if broken == "cargo" and not broke and Manifest.goods_in(r.load) > 0:
			broke = true
			print("BREAK cargo tick=%d: one unit falls out of ship %d on every machine" % [u.tick, id])
			for w in _worlds():
				var g: Array = w.fleet.ship(id).load.goods
				g[0][1] = int(g[0][1]) - 1
		if flying.has(id):
			var bad := losses(flying[id][1], Census.of_load(r.load))
			if not bad.is_empty():
				_fail("goods lost on the way: ship %d lands with %s" % [id, "; ".join(bad.slice(0, 4))])
				return
		_weigh_landing(id)

func _weigh_landing(id: int) -> void:
	var u = host.uni
	var r: Dictionary = u.fleet.ship(id)
	if r.is_empty() or int(r.ph) != Ships.Ph.WAY:
		return
	if u.asleep(int(r.to)):
		unweighed += 1
		return
	var c = Universe.new()
	var err := SaveSystem.from_json(SaveSystem.to_json(u, 1), c)
	if err != "":
		_fail("a copy of the world can't be loaded: %s" % err)
		return
	var was := F._count(c)
	var to := int(r.to)
	var pid := int(r.pid)
	var hides: bool = (r.load as Dictionary).has("hero") and not u.online(pid)
	F._arrive(c, id)
	if hides and not (c.fleet.ship(id).get("load", {}) as Dictionary).has("hero"):
		# The hero of a player who is away stands nowhere (universe.gd "his hero"): the game must know where he comes back.
		was["heroes"] = int(was["heroes"]) - 1
		was["hero hp"] = int(was["hero hp"]) - int(r.load.hero.hp)
		if c.where(pid) != to:
			_fail("person lost: the hero of player %d landed on planet %d while he was away, but comes back on %d" % [pid, to, c.where(pid)])
			return
	_weighed("landing of ship %d on planet %d" % [id, to], was, F._count(c), to == HOME)

# --- What the players do -------------------------------------------------------------------------------------------------

## Everything seen from outside: launches, landings, towns, planets asleep, rockets finished, a fight at home.
func _scan() -> void:
	var u = host.uni
	var now := {}
	for r in u.fleet.rows:
		var id := int(r.id)
		now[id] = int(r.ph)
		if int(r.ph) == Ships.Ph.WAY and (not flying.has(id) or flying[id][0] != int(r.t0)):
			var l: Dictionary = r.load
			flying[id] = [int(r.t0), Census.of_load(l), int(r.to), Manifest.goods_in(l), int(r.pid)]
			trips += 1
			_did("launch")
			if l.has("hero"):
				_did("hero")
			if not l.get("people", []).is_empty():
				_did("settlers")
	for id in flying.keys():
		if now.get(id, -1) != Ships.Ph.WAY:
			var f: Array = flying[id]
			flying.erase(id)
			_did("land")
			var pid: int = f[4]
			if f[3] > 0:
				_did("goods_back" if f[2] == HOME else "goods_out")
				P[pid]["to%d" % f[2]] = true
				if P[pid].has("to%d" % HOME) and P[pid].keys().any(func(k): return k is String and k.begins_with("to") and k != "to%d" % HOME):
					_did("trade_colony")
			if f[2] == HOME:
				P[pid].home_n += 1
				P[pid].hold = u.tick + rng.randi_range(600, 5400)
			elif u.population(pid, f[2]) >= 0 and not towns.has("%d@%d" % [pid, f[2]]):
				towns["%d@%d" % [pid, f[2]]] = true
				_did("colony")
	for id in u.naps:
		if not napping.has(id):
			napping[id] = true
			_did("sleep")
	for id in napping.keys():
		if not u.naps.has(id):
			napping.erase(id)
			_did("wake")
	if u.tick % 60 > 2:
		return
	for pid in 3:
		for b in _pads(pid):
			var k := "%d@%d" % [pid, int(b.id)]
			if ordered.has(k) and b.has("rk") and int(b.rk.s) >= Pad.STEPS.size():
				ordered.erase(k)
				_did("ship_built")
	if u.fleet.rows.any(func(r): return int(r.ph) == Ships.Ph.LOADING and int(r.from) == HOME and not (r.load as Dictionary).is_empty()) \
			and Rest._fight(u.home) != "":
		_did("raid_loading")

func _pads(pid: int) -> Array:
	var c = host.uni.home.player(pid).colony
	return [] if c == null else c.buildings.filter(func(b): return b.kind == Pad.KIND and b.done)

## What happens to the players: leaving, coming back, the ban, saves, the late friend.
func _happen() -> void:
	var u = host.uni
	var up_: Array = u.fleet.rows.filter(func(r): return int(r.ph) == Ships.Ph.WAY and u.tick < int(r.t1) - 600 and u.tick > int(r.t0) + 60)
	for pid in plan.leave.keys():
		if u.tick >= int(plan.leave[pid]) and here.has(pid) and up_.any(func(r): return int(r.pid) == pid):
			plan.leave.erase(pid)
			back.append([u.tick + rng.randi_range(1800, 6000), pid])
			_leave(pid)
			print("LEAVE tick=%d player %d with a ship in the air" % [u.tick, pid])
			return
	for b in back:
		if u.tick >= int(b[0]):
			back.erase(b)
			_join(int(b[1]), NAMES[b[1]], int(b[1]))
			_did("leave_flight")
			print("BACK tick=%d player %d" % [u.tick, int(b[1])])
			return
	if not plan.loads.is_empty() and u.tick >= int(plan.loads[0]) and cls.values().all(func(ls): return ls != null) and back.is_empty():
		if not up_.is_empty() or int(kinds.get("load_air", 0)) > 0 or u.tick > int(plan.loads[0]) + Defs.DAY_TICKS:
			plan.loads.pop_front()
			_load_machine(not up_.is_empty())
			return
	if plan.has("late") and u.tick >= int(plan.late) and back.is_empty():
		plan.erase("late")
		_join(3, NAMES[3])
		print("JOIN tick=%d a friend who was never here" % u.tick)
		return
	if here.has(3) and int(kinds.get("late_join", 0)) == 0 and u.home.players.size() == 4 and u.home.players[3].present and cls.get(3) != null:
		_did("late_join")
	if plan.has("ban") and u.tick >= int(plan.ban) and here.has(2) and (up_.any(func(r): return int(r.pid) == 2) or u.tick > int(plan.ban) + int(plan.end) / 10):
		plan.erase("ban")
		host.host_sys(Commands.towns_home(0, 2))
		_leave(2)
		_did("ban")
		print("BAN tick=%d player 2, ships of his: %d" % [u.tick, u.fleet.rows.filter(func(r): return int(r.pid) == 2).size()])

func _load_machine(air: bool) -> void:
	var u = host.uni
	var slot := 90 + loads
	loads += 1
	inbox[slot] = []
	cls[slot] = null
	_start_machine(slot, host.turn, SaveSystem.to_json(u, 1), host.roster)
	_did("load")
	if air:
		_did("load_air")
	print("LOAD tick=%d %s from a save, ships in the air: %s" % [u.tick, _name(slot), air])
	if cls[slot] != null:
		for w in not_carried(u, cls[slot].uni).slice(0, 60):
			print("UNSAVED tick=%d %s" % [u.tick, String(w).replace("\n", " ").left(260)])
	if broken == "forget" and not broke and cls[slot] != null and not cls[slot].uni.fleet.rows.is_empty():
		broke = true
		print("BREAK forget tick=%d: %s forgets one ship" % [u.tick, _name(slot)])
		cls[slot].uni.fleet.rows.pop_back()

## Food and goods for the home towns, by the host's orders.
func _feed() -> void:
	for pid in 3:
		var c = host.uni.home.player(pid).colony
		if c == null:
			continue
		for w in KEEP:
			var lack := int(w[1]) - int(c.stock[w[0]])
			if lack * 2 >= int(w[1]) and c.room_for(w[0]) > 0:
				_order(0, HOME, Commands.cheat(0, "give", [Defs.RES_IDS[w[0]], mini(lack, c.room_for(w[0]))], pid))
				gave += lack

func _trade() -> void:
	var u = host.uni
	var s = u.home
	if s.deals != null:
		for id in range(1, int(s.deals.next_id)):
			var st := String(s.deals.deal(id).get("state", ""))
			if st == "done" and not deals_done.has(id):
				deals_done[id] = true
				_did("trade_player")
		for pid in 3:
			if not here.has(pid) or not u.online(pid):
				continue
			for d in s.deals.incoming(pid):
				var from := int(d.parties[0].pid)
				if String(d.state) != "waiting" or from < 0 or from == pid:
					continue
				var c := Commands.deal_accept(0, int(d.id), _way(pid, from))
				var no: String = s.deals.answer_refusal(s, pid, c)
				if no == "":
					_order(pid, HOME, c)
					return
				_note("a deal can't be accepted: %s" % no)
	if u.tick < last_deal + Defs.DAY_TICKS:
		return
	var by := rng.randi_range(0, 2)
	var to := (by + rng.randi_range(1, 2)) % 3
	if not here.has(by) or not here.has(to) or not u.online(by):
		return
	last_deal = u.tick
	_order(by, HOME, Commands.deal_offer(0, to, "logs", rng.randi_range(5, 15), "stone", rng.randi_range(5, 15), 0, 0, _way(by, to)))

func _way(a: int, b: int) -> String:
	var s = host.uni.home
	return CourierRoute.encode(CourierRoute.plan(s.world, s.player(a).colony.home, s.player(b).colony.home))

## One look at player pid's affairs; at most one order comes of it.
func _play(pid: int) -> void:
	var u = host.uni
	if not here.has(pid) or not u.online(pid) or u.home.player(pid).colony == null:
		return
	var p: Dictionary = P[pid]
	for r in u.fleet.rows:
		if int(r.pid) == pid and _play_ship(u, p, pid, r):
			return
	if _wrong(u, p, pid) or _build(u, p, pid):
		return
	var day: int = u.tick / Defs.DAY_TICKS
	if u.tick < int(p.hold) or day % 4 == 3:       # every fourth day nobody sets out: the planets fall asleep
		if day % 4 == 3 and u.tick % Defs.DAY_TICKS > 15000 and not u.naps.is_empty() and u.where(pid) == HOME \
				and u.population(pid, u.target()) >= 0 and rng.randi_range(0, 5) == 0:
			_order(pid, u.target(), Commands.auto_assign(0, false))   # an order for the town wakes it
		return
	for b in _pads(pid):
		if b.has("rk") and int(b.rk.s) >= Pad.STEPS.size() and not u.fleet.rows.any(func(r): return int(r.pid) == pid and int(r.from) == HOME and int(r.get("pad", 0)) == int(b.id)):
			var want := _cargo_out(u, pid)
			if not want.is_empty():
				_load(pid, HOME, int(b.id), want)
				p.hold = u.tick + 200
			return

## Three of four loads are weighed.
func _load(pid: int, body: int, pad: int, want: Dictionary) -> void:
	var c := Commands.space_load(0, pad, want)
	if rng.randi_range(0, 3) > 0:
		_weigh(pid, body, c, "load")
	else:
		_order(pid, body, c)

func _cargo_out(u, pid: int) -> Dictionary:
	var c = u.home.player(pid).colony
	var first: bool = u.population(pid, u.target()) < 0
	var want := {}
	if u.where(pid) == HOME:
		want["hero"] = true
	elif first:
		return {}
	var people := _people(c, 3 if first else rng.randi_range(0, 2), 9)
	if first and people.is_empty():
		_note("player %d has nobody to found a town with" % pid)
		return {}
	if not people.is_empty():
		want["people"] = people
	var big := rng.randi_range(0, 2) == 0
	var goods: Array = []
	var left := Manifest.MAX_GOODS
	for r in [R.BREAD, R.LOGS, R.STONE, R.PLANKS]:
		var n := mini(left, mini(100 if big else rng.randi_range(10, 40), Manifest.free_goods(c, r)))
		if n > 0:
			goods.append([r, n])
			left -= n
	if not goods.is_empty():
		want["goods"] = goods
	return want

func _people(c, n: int, stay: int) -> Array:
	var out: Array = []
	for a in c.agents:
		if out.size() < n and c.agents.size() - out.size() > stay and Manifest._people_error(c, [int(a.id)], {}) == "" and Manifest.Families.can_work(a):
			out.append(int(a.id))
	return out

func _play_ship(u, p: Dictionary, pid: int, r: Dictionary) -> bool:
	var id := int(r.id)
	var to := int(r.to)
	match int(u.fleet.phase(r, u.tick)):
		Ships.Ph.WAY:
			if (r.at as Array).is_empty():
				return rng.randi_range(0, 9) == 0 and _pick(u, pid, id, to, false)
			if not p.moved.has(id) and rng.randi_range(0, 7) == 0:
				p.moved[id] = true
				_order(pid, to, Commands.space_land(0, id, -1, -1))
				return true
			return false
		Ships.Ph.LOADING:
			pass
		_:
			return (r.at as Array).is_empty() and int(r.ph) == Ships.Ph.WAY and _pick(u, pid, id, to, true)
	var body := int(r.from)
	var pad := int(r.get("pad", 0))
	var empty: bool = (r.load as Dictionary).is_empty()
	if body == HOME:
		p.unloaded.erase(id)
		if empty or u.tick < int(p.hold):
			return false
		if not p.raid and pid == int(plan.raid) and u.tick > Defs.DAY_TICKS:
			p.raid = true
			p.hold = u.tick + 900
			_raid(u, pid)
			return true
		if not p.taken.has(id) and rng.randi_range(0, 4) == 0:
			p.taken[id] = true
			_did("taken_back")
			_weigh(pid, HOME, Commands.space_unload(0, pad), "unload")
			return true
		p.taken[id] = true
		_launch(u, pid, HOME, pad, u.target())
		return true
	if not u.bodies.has(body):
		return false
	if not p.unloaded.has(id):
		p.unloaded[id] = u.tick + rng.randi_range(900, 5400)
		if not empty:
			_weigh(pid, body, Commands.space_unload(0, pad), "unload")
			return true
	if u.tick < int(p.unloaded[id]):
		return false
	var hero_here: bool = u.where(pid) == body
	if hero_here or empty:
		var want := {}
		if hero_here:
			want["hero"] = true
		var c = u.bodies[body].player(pid).colony
		if c != null:
			var some := _people(c, rng.randi_range(0, 1), 3)
			if not some.is_empty():
				want["people"] = some
			var goods: Array = []
			for g in [R.LOGS, R.STONE, R.PLANKS]:
				var n := mini(20, Manifest.free_goods(c, g) / 2)
				if n > 0 and empty:
					goods.append([g, n])
			if not goods.is_empty():
				want["goods"] = goods
		if not want.is_empty():
			_load(pid, body, pad, want)
			return true
		_note("a ship on planet %d has nothing to take home" % body)
		return false
	_launch(u, pid, body, pad, HOME)
	p.unloaded.erase(id)
	return true

func _launch(u, pid: int, body: int, pad: int, to: int) -> void:
	var at := Vector2i(-1, -1)
	if rng.randi_range(0, 1) == 0:
		var spots: Array = u.good_spots(to, pid)
		if not spots.is_empty():
			at = _one_of(spots)
	_order(pid, body, Commands.space_launch(0, pad, to, at.x, at.y))

## Mostly the first place, a player's own free pad if he has one: a ship in the open at home is taken apart.
func _one_of(spots: Array) -> Vector2i:
	return spots[0] if rng.randi_range(0, 3) > 0 else spots[rng.randi_range(0, spots.size() - 1)]

func _pick(u, pid: int, id: int, to: int, slow: bool) -> bool:
	var spots: Array = u.good_spots(to, pid)
	if spots.is_empty():
		_note("no good place on planet %d for player %d" % [to, pid])
		return false
	var at := _one_of(spots)
	var c := Commands.space_land(0, id, at.x, at.y)
	if slow:
		_weigh(pid, to, c, "land")
	else:
		_order(pid, to, c)
	return true

## Three hostile foot soldiers near the town while its ship loads, and eight of its own to meet them.
func _raid(u, pid: int) -> void:
	var h: Vector2i = u.home.player(pid).colony.home
	for d in [[AD.Faction.BANDIT, 14, 3, "militia"], [AD.player_faction(pid), 9, 8, "swordsman"]]:
		var at := h
		for i in 24:
			var t := Vector2i(posmod(h.x + int(d[1]) + i % 6, Defs.WORLD_W), h.y + i / 6 * 2 - 3)
			if u.home.world.passable(t.x, t.y):
				at = t
				break
		_order(0, HOME, CA.army_spawn(0, d[3], int(d[0]), at.x, at.y, int(d[2])))
	print("RAID tick=%d on player %d while his ship loads" % [u.tick, pid])

## Once a day: an order for somebody else's ship, and a rocket for a pad that has one.
func _wrong(u, p: Dictionary, pid: int) -> bool:
	if u.tick >= int(p.wrong) and u.tick > 3000:
		for r in u.fleet.rows:
			if int(r.pid) != pid:
				p.wrong = u.tick + Defs.DAY_TICKS
				if int(r.ph) == Ships.Ph.WAY or rng.randi_range(0, 1) == 0:
					_order(pid, int(r.to), Commands.space_land(0, int(r.id), -1, -1))
				else:
					_weigh(pid, int(r.from), Commands.space_unload(0, -int(r.id)), "unload")
				return true
	if u.tick >= int(p.full) and u.tick > 3000 and u.where(pid) == HOME:
		for b in _pads(pid):
			if b.has("rk"):
				p.full = u.tick + Defs.DAY_TICKS
				_order(pid, HOME, Commands.space_rocket(0, int(b.id), true))
				return true
	return false

## A second pad and a plant, workers, and a new rocket for a pad that has none.
func _build(u, p: Dictionary, pid: int) -> bool:
	if u.where(pid) != HOME:
		return false
	var c = u.home.player(pid).colony
	for kind in ["launch_pad", "alloy_foundry"]:
		var n: int = c.buildings.filter(func(b): return b.kind == kind and b.done).size()
		var name := "pad" if kind == "launch_pad" else "plant"
		if n >= (2 if name == "pad" else 1):
			if p.place.has(kind) and not p.place.has(kind + " done"):
				p.place[kind + " done"] = true
				_did(name)
		elif not p.place.has(kind):
			p.place[kind] = true
			var at := _free_place(c, kind)
			if at.x < 0:
				_note("player %d has no place for a %s" % [pid, kind])
				continue
			_order(pid, HOME, Commands.place(0, kind, at.x, at.y))
			return true
	if not p.staff.has("crew"):
		p.staff["crew"] = true
		_order(pid, HOME, {"type": "cit_crew", "tick": 0, "slots": CREW, "pay": int(c.cit.gov.crew_pay)})
		return true
	for b in c.buildings:                # a town with citizens staffs these from its works crew: the panel's Add workers
		if not b.done or not (b.kind == "launch_pad" or b.kind == "alloy_foundry") or u.tick < int(p.staff.get(int(b.id), 0)):
			continue
		p.staff[int(b.id)] = u.tick + 1800
		var at := _pole_for(c, b)
		if at.x >= 0:
			_order(pid, HOME, Commands.place(0, "power_pole", at.x, at.y))
			return true
		if b.kind == "launch_pad" and int(b.workers) < 6:
			_order(pid, HOME, {"type": "cit_staff", "tick": 0, "id": int(b.id), "n": 6})
			return true
	for b in _pads(pid):
		if not b.has("rk") and not ordered.has("%d@%d" % [pid, int(b.id)]):
			ordered["%d@%d" % [pid, int(b.id)]] = true
			_order(pid, HOME, Commands.space_rocket(0, int(b.id), true))
			return true
	return false

## The place nearest the town's first power pole, so that one more pole reaches it.
func _free_place(c, kind: String) -> Vector2i:
	var poles: Array = c.buildings.filter(func(b): return b.kind == "power_pole")
	var o: Vector2i = c.home if poles.is_empty() else Vector2i(int(poles[0].x), int(poles[0].y))
	for r in range(1, 40):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) == r and c.placement_error(kind, posmod(o.x + dx, Defs.WORLD_W), o.y + dy) == "":
					return Vector2i(posmod(o.x + dx, Defs.WORLD_W), o.y + dy)
	return Vector2i(-1, -1)

## Where the next pole goes for a building no pole reaches: linked to a standing pole, nearest the building. x -1 = none needed.
func _pole_for(c, b: Dictionary) -> Vector2i:
	var best := Vector2i(-1, -1)
	var near := 1 << 20
	var poles: Array = c.buildings.filter(func(q): return q.kind == "power_pole")
	for q in poles:
		near = mini(near, Power.dist_to_foot(Vector2i(int(q.x), int(q.y)), b))
	if poles.is_empty() or near <= Power.reach_range(c):
		return best
	var link: int = Power.link_range(c)
	for q in poles:
		for dy in range(-link, link + 1):
			for dx in range(-link, link + 1):
				var t := Vector2i(posmod(int(q.x) + dx, Defs.WORLD_W), int(q.y) + dy)
				var d: int = Power.dist_to_foot(t, b)
				if d < near and c.placement_error("power_pole", t.x, t.y) == "":
					near = d
					best = t
	return best

# --- The end ---------------------------------------------------------------------------------------------------------

func _end() -> void:
	if host.uni == null:
		return
	var words := refused.keys()
	words.sort_custom(func(a, b): return refused[a] > refused[b])
	for w in words.slice(0, 14):
		print("SAID %dx %s" % [refused[w], String(w)])
	for k in notes:
		if notes[k] > 1:
			print("NOTES %dx %s" % [notes[k], String(k).left(200)])
	print("KINDS %s" % " ".join(KINDS.map(func(k): return "%s=%d" % [k, int(kinds.get(k, 0))])))
	var ticks: int = maxi(1, host.uni.tick)
	var ms := float(Time.get_ticks_msec() - t_start) / ticks
	print("COST ms_tick=%.2f for all machines together, weighed=%d not weighed=%d orders=%d goods given=%d" % [ms, weighed, unweighed, orders, gave])
	var lost := fails.filter(func(f): return String(f[1]).contains("lost") or String(f[1]).contains("made") or String(f[1]).contains("twice")).size()
	print("SPACE SOAK %s seed=%d days=%d trips=%d colonies=%d trades=%d lost=%d joins=%d loads=%d first_diff=%s ms_tick=%.2f zero=%s" % [
		"OK" if fails.is_empty() else "BAD", seed_, ticks / Defs.DAY_TICKS, trips, towns.size(), deals_done.size() + int(kinds.get("trade_colony", 0)),
		lost, joins, loads, "none" if fails.is_empty() else "%d (%s)" % [fails[0][0], fails[0][1]], ms, _zero()])
	for ls in cls.values() + [host]:
		_drop(ls)
