extends SceneTree
## Space over a real server (lane space-wire; driven by tools/cloud_space_gate.sh). One `-- --server <id>` process, three
## clients, each its own process and player key:
##   make  writes the world: player 0's town with three launch pads and a full rocket on each.
##   a     (profile 1 = the server's own key, colony 0) flies: hero and people to the other planet, a while there with orders
##         to both towns, home again, the planet falls asleep, an order wakes it, it sleeps again; then the next rocket. On the
##         second trip he leaves the game on the way and comes back after a while. At the end he stops the server.
##   b     (--profile=2, invite code) stays all the time and plays the scripted bot.
##   c     (--profile=3, invite code) joins when the first ship is on its way, then plays the bot to the end.
## Every client prints its hash at each checkpoint ("SG cp") and every SAMPLE turns what it sees of the planets, the ships and
## the heroes ("SG st"); the script compares both. "SG step .." = what a did.
## godot --headless --path . -s tools/space_gate.gd -- --role=make|a|b|c --port=P [--code=C] [--out=DIR] [--turns=36000]

const Session = preload("res://net/session.gd")
const WorldStore = preload("res://game/world_store.gd")
const Universe = preload("res://sim/space/universe.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const Pad = preload("res://sim/space/pad.gd")
const Rest = preload("res://sim/space/rest.gd")
const Bot = preload("res://tests/lockstep_bot.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const Trips = preload("res://tests/test_space_trips.gd")
const F = preload("res://tests/test_space_flights.gd")

const SAMPLE := 300
const STAY := 1200                 # turns a stays on the other planet
const TOO_LONG := 9000             # turns one step of a may take
const CUE_MIN := 12                # minutes c waits for the first ship to leave

var opts := {"role": "b", "port": "41771", "code": "", "out": "space_out", "turns": "36000"}
var ses
var bot
var pid := -1
var first := -1                    # the turn I first came in
var last := -1
var acted := -1
var cps := 0
var ended := ""
var fails: Array = []
var done := false
var started := 0
var step := "wait"                 # what a is doing
var since := 0                     # the turn it began
var trip := 0
var ship := 0
var to := -1
var back_at := 0                   # when a comes back into the game, 0 = he is in it
var stopping := false

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			opts[kv[0]] = kv[1]
	started = Time.get_ticks_msec()
	if opts.role == "make":
		_make()
	elif opts.role != "c":
		_join()

func _make() -> void:
	var u = Universe.around(PadTest._town(0))
	for i in 2:
		Trips._build(u.home, 0, Pad.KIND)
	Trips._fill(u, u.HOME, 0)
	u.home.colony.stock[Defs.Res.BREAD] = 4000
	var store = WorldStore.new()
	var meta: Dictionary = store.create_world("Space Gate", 424242, 1, "")
	var err: String = store.save_sim(String(meta.get("id", "")), u, 1)
	print("SG pads %d" % Pad.of(u.home, 0).size())
	print("SG WORLD %s" % meta.id if err == "" else "SG BAD %s" % err)
	done = true
	quit(0 if err == "" else 1)

func _join() -> void:
	ses = Session.new()
	ses.drive = false
	ses.log_lines = true
	ses.ls.pace = false
	ses.ls.turns_per_advance = 1
	ses.ls.checkpoint.connect(func(u, tk, h):
		cps += 1
		print("SG cp u=%d tick=%d h=%d" % [u, tk, h]))
	ses.ls.desynced.connect(func(info): _fail("desync %s" % JSON.stringify(info)))
	ses.ls.resynced.connect(func(info): _fail("resynced %s" % JSON.stringify(info)))
	ses.ls.desync_part.connect(func(text, info): print("SG desync part %s %s" % [text, JSON.stringify(info)]))
	ses.attached.connect(_attached)
	ses.ended.connect(func(why): ended = why)
	root.add_child(ses)
	var err: String = ses.start_join("ws://127.0.0.1:%d" % int(opts.port), "" if opts.role == "a" else String(opts.code),
		{"a": "Owner", "b": "Second", "c": "Third"}[opts.role], "", "")
	if err != "":
		_fail("join: " + err)
		_finish()

func _attached(_sim, again: bool) -> void:
	if not again:
		return
	pid = int(ses.my_pid)
	if first < 0:
		first = int(ses.ls.turn)
	bot = Bot.new(0 if pid == 0 else 1, pid)
	var u = ses.ls.uni
	print("SG in role=%s pid=%d turn=%d tick=%d hero of 0 at %d, ships %s, asleep %s" % [opts.role, pid, ses.ls.turn, u.tick, u.where(0),
		u.ships().map(func(r): return r.phase_name), u.naps.keys()])
	if opts.role == "a" and pid != 0:
		_fail("a is not player 0")

func _fail(why: String) -> void:
	fails.append(why)
	print("SG fail: " + why)

func _process(_delta: float) -> bool:
	if done:
		return true
	if Time.get_ticks_msec() - started > 50 * 60 * 1000:
		_fail("50 minutes are over at step %s" % step)
		_finish()
		return true
	if ses == null:
		if opts.role == "c" and FileAccess.file_exists(String(opts.out) + "/inflight.txt"):
			_join()
		elif opts.role == "c" and Time.get_ticks_msec() - started > CUE_MIN * 60 * 1000:
			_fail("no cue: the first ship did not leave in %d minutes" % CUE_MIN)
			_finish()
			return done
		elif back_at > 0 and Time.get_ticks_msec() > back_at:
			back_at = 0
			_join()
		return false
	for i in 24:
		if not done and ses != null:
			_frame()
	return done

func _frame() -> void:
	var ls = ses.ls
	# Not ls.ready(): a turn arrives and is played inside one ses.tick(), so between two ticks the next one is never there.
	if ls.uni != null and ls.sim != null and ls.stopped == "" and not ls.awaiting_world() and bot != null and ls.turn != acted:
		acted = ls.turn
		if opts.role != "a" or ls.uni.where(0) == 0:
			bot.act(ls.sim, ls.turn)
		if opts.role == "a":
			_fly(ls.uni, int(ls.turn))
			if ses == null or done:
				return
	ses.tick(0.0)
	if ls.sim != null and ls.turn != last:
		last = ls.turn
		if ls.turn % SAMPLE == 0:
			_sample(ls.uni)
	if ended != "" or ls.stopped != "":
		if not (stopping or ended.contains("server was stopped")):
			_fail("ended: %s %s" % [ended, ls.stopped])
		_finish()

func _sample(u) -> void:
	var d := {}
	for id: int in u.ids:
		d[str(id)] = u.bodies[id].players.map(func(p): return [p.present, p.colony.population() if p.colony != null else -1,
			p.colony.stock_total() if p.colony != null else 0, p.colony.buildings.size() if p.colony != null else 0])
	print("SG st u=%d %s" % [ses.ls.turn, JSON.stringify([u.tick, d, u.naps.keys(), u.space_hash(), u.home.players.map(func(p): return u.where(p.pid)),
		u.fleet.rows.map(func(r): return [r.id, r.ph, r.from, r.to, r.t0, r.t1])])])

# --- What a does ---------------------------------------------------------------------------------------------------------

func _go(next: String, note := "") -> void:
	print("SG step trip=%d %s turn=%d tick=%d %s" % [trip + 1, next, ses.ls.turn, ses.ls.uni.tick, note])
	step = next
	since = int(ses.ls.turn)

func _fly(u, turn: int) -> void:
	var at: int = u.where(0)
	if step != "idle" and turn - since > TOO_LONG:
		_fail("too long at '%s': hero at %d, ships %s, awake because '%s'" % [step, at, JSON.stringify(u.ships(0)), Rest.why_awake(u, to) if u.awake(to) else ""])
		_go("idle")
	match step:
		"wait":
			if u.home.players.size() > 1 and u.online(1) and turn - first > 200:
				to = u.target()
				_go("load")
		"load":
			if at < 0:
				ship = -at
				_go("launch")
			elif (turn - since) % 60 == 0:
				var c = u.home.player(0).colony
				var pads: Array = Pad.of(u.home, 0).filter(func(id): return Pad.ready(u.home, c.building(id)) == "")
				if pads.is_empty():
					_go("idle", "no rocket left")
					return
				u.send(0, Commands.space_load(u.tick, pads[0], {"hero": true, "people": F._people(u, clampi(u.home.player(0).colony.agents.size() - 2, 0, 4)), "goods": [[Defs.Res.BREAD, 30]]}))
		"launch":
			var r: Dictionary = u.ship(ship)
			if r.get("phase_name") == "on the way":
				_go("fly", "%d ticks" % (r.end - r.start))
				if trip == 0:
					FileAccess.open(String(opts.out) + "/inflight.txt", FileAccess.WRITE).store_string("go")
			elif (turn - since) % 60 == 1:
				var spots: Array = u.good_spots(to, 0)
				var why: String = u.why_launch(0, r.pad, to)
				if why != "" or spots.is_empty():
					_fail("can't launch: '%s', %d places" % [why, spots.size()])
				u.send(0, Commands.space_launch(u.tick, r.pad, to, spots[0].x if not spots.is_empty() else -1, spots[0].y if not spots.is_empty() else -1))
		"fly":
			var r: Dictionary = u.ship(ship)
			if at == to:
				_go("there", "town of %d, asleep %s" % [u.population(0, to), u.asleep(to)])
			elif trip == 1 and back_at == 0 and (u.tick - int(r.start)) * 3 > int(r.end) - int(r.start):
				_go("fly", "leaves the game")
				ses.close()
				ses.queue_free()
				ses = null
				bot = null
				back_at = Time.get_ticks_msec() + 150 * 1000
		"there":
			var k := turn - since
			if k % 200 == 100:
				u.send(to, Commands.auto_assign(u.tick, k % 400 == 100))
			if k % 300 == 150:                      # both towns get orders while he is here
				for id: int in [0, to]:
					var p = u.bodies[id].player(0)
					var q: Vector2i = bot._spot(u.bodies[id], "shelter", p.colony.home, k)
					if q.x >= 0:
						u.send(id, Commands.place(u.tick, "shelter", q.x, q.y))
			if k >= STAY:
				_go("load for home")
		"load for home":
			if at < 0:
				_go("launch for home")
			elif (turn - since) % 60 == 0:
				var one: Array = u.bodies[to].player(0).colony.agents.map(func(a): return int(a.id)).slice(0, 1)
				u.send(to, Commands.space_load(u.tick, -ship, {"hero": true, "people": one}))
		"launch for home":
			if u.ship(ship).get("phase_name") == "on the way":
				_go("fly home")
			elif (turn - since) % 60 == 1:
				var why: String = u.why_launch(0, -ship, 0, to)
				if why != "":
					_fail("can't fly home: %s" % why)
				u.send(to, Commands.space_launch(u.tick, -ship, 0))
		"fly home":
			if at == 0:
				_go("falls asleep")
		"falls asleep":
			if u.asleep(to):
				_go("asleep")
		"asleep":
			if turn - since == 600:
				u.send(to, Commands.auto_assign(u.tick, true))
			if not u.asleep(to):
				_go("woken", str(u.news(0)))
		"woken":
			if u.asleep(to):
				_go("asleep again")
				trip += 1
				_go("load")
		"idle":
			if turn - first >= int(opts.turns) and not stopping:
				stopping = true
				_go("idle", "stops the server")
				var why: String = ses.stop_server()
				if why != "":
					_fail("stop: " + why)

func _finish() -> void:
	if done:
		return
	done = true
	var ls = ses.ls if ses != null else null
	print("SG end role=%s pid=%d first=%d last=%d checkpoints=%d trips=%d" % [opts.role, pid, first, last, cps, trip])
	print("SG proof role=%s %s" % [opts.role, "ok" if fails.is_empty() and ls != null and first >= 0 else "BAD " + "; ".join(PackedStringArray(fails))])
	if ses != null:
		ses.close()
	quit(0 if fails.is_empty() else 1)
