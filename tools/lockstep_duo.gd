extends SceneTree
## Lane lockstep (MP-NET): two real game instances over a localhost WebSocket (two processes; tools/cloud_lockstep_duo.sh).
## Host: a new world (seed), the balance player (tests/test_balance.gd Player: builds a real colony) plus the scripted
## multiplayer bot for colony 0, opened with an invite code it writes to <out>/code.txt; mp.json lives in <out>. It
## grants every WORLD request a guest makes (world_request -> grant). The host runs alone for PRE_MIN game minutes, then
## holds until a guest's colony is promised. Client: waits for the code, joins mid-game (a new colony: its pid comes
## from the welcome), plays the bot for that pid, stalls once (sleeps STALL_MS: the host must wait), leaves after
## LEAVE_TURNS turns and rejoins with the same key: the same pid and colony, no code needed. Both run turns as fast as
## inputs allow (no real-time pacing). The host stops at join tick + MINUTES game minutes.
## Prints: "DUO cp u=.. tick=.. h=.." at every hash checkpoint, "DUO pl u=.. pid=.. ..." every SAMPLE_EVERY turns
## (state samples the job compares between the logs), "DUO desync ..." on a desync, "DUO rejoin pid a -> b, ..." (both),
## "DUO grants n (...)" (host), "DUO player pid=.." per colony at the end, "DUO end ..." with turns and commands per slot.
## --start=town: the host starts the sandbox's developed, chartered town instead (economy on; bots only).
## godot --headless --path . -s tools/lockstep_duo.gd -- --role=host|client [--minutes=60 --seed=4242 --port=41731 --out=duo_out --start=town --wall_min=52]

const Defs = preload("res://sim/defs.gd")
const Session = preload("res://net/session.gd")
const LS = preload("res://net/lockstep.gd")
const Bot = preload("res://tests/lockstep_bot.gd")
const TB = preload("res://tests/test_balance.gd")

const STALL_MS := 2500
const TURNS_PER_FRAME := 24
const PRE_MIN := 2                 # host: game minutes alone before it holds for the guest
const NO_GUEST_MS := 240 * 1000    # host: no guest colony after this long = give up
const LEAVE_TURNS := 12000         # client: leaves after this many turns of its first session
const SAMPLE_EVERY := 1000         # turns between "DUO pl" state samples

var role := "host"
var minutes := 60
var seed_v := 4242
var port := 41731
var out := "duo_out"
var start := "survival"          # "town": the sandbox's developed, chartered town (economy running), bots only
var wall_ms := 52 * 60 * 1000
var ses
var bot
var player                       # host: the balance player
var join_tick := -1
var target_tick := -1
var t_start := 0
var last_think := -1
var stalled := false
var left_once := false
var rejoin_at := 0
var joins := 0
var cps := 0
var max_stall := 0
var done := false
var ended_why := ""
var last_turn := -1
var acted_turn := -1             # the bots act once per turn (the host holds turns while it waits for the guest)
var hash_sum := 0
var hash_n := 0
var hash_max := 0
var slot_pid := {}               # every slot seen in the roster -> its pid (ran_cmds per pid)
var cmd_carry := {}              # client: pid -> commands run in the first session
# rejoin proof
var guest_pid := -1              # host: the guest's pid at its first join; client: my pid at the first attach
var guest_slot := -1             # host: the guest's current slot
var rejoin_pid := -1             # the pid after the rejoin
var rejoin_turn := -1
var away_turn := -1              # host: the turn the guest's slot left the roster
var away_seen := false
var present_away := true         # host: s.players[guest].present while the guest was away (must be false)
var grants := {}                 # host: WORLD request type -> count granted
var last_sample := {}            # the last "DUO pl" sample: {u, rows: [[pid, name, civ, present, pop, stock, buildings]]}
var finish_turn := -1            # host: after the target, finish here (a sample turn + INPUT_DELAY + 4: the guest has run it)

func _on_attached(sim, first: bool) -> void:
	if not first:
		return
	print("DUO joined at turn %d tick %d" % [ses.ls.turn, sim.tick])
	if role != "client":
		return
	var p: int = ses.my_pid
	print("DUO guest pid %d (ls.my_pid %d, slot %d)" % [p, ses.ls.my_pid(), ses.ls.me])
	if guest_pid < 0:
		guest_pid = p
		bot = Bot.new(1, p)
	else:
		rejoin_pid = p
		rejoin_turn = ses.ls.turn
		bot.pid = p
		print("DUO client rejoined at turn %d as pid %d" % [rejoin_turn, p])

func _on_ended(why: String) -> void:
	print("DUO ended: " + why)
	ended_why = why

func _on_request(pid: int, cmd: Dictionary) -> void:
	var t := String(cmd.get("type", "?"))
	if t == "speed":
		t = "speed%d" % int(cmd.get("value", 0))
	elif t == "pause":
		t = "pause_on" if bool(cmd.get("on", false)) else "pause_off"
	grants[t] = int(grants.get(t, 0)) + 1
	ses.grant(cmd)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			match kv[0]:
				"role": role = kv[1]
				"minutes": minutes = int(kv[1])
				"seed": seed_v = int(kv[1])
				"port": port = int(kv[1])
				"out": out = kv[1]
				"start": start = kv[1]
				"wall_min": wall_ms = int(kv[1]) * 60 * 1000
	DirAccess.make_dir_recursive_absolute(out)
	t_start = Time.get_ticks_msec()
	if role == "host":
		player = TB.Player.new(seed_v, Defs.Difficulty.CHILL)
		if start == "town":
			preload("res://sim/sandbox.gd").setup_new(player.s, "town", true)
		bot = Bot.new(0, 0)
		ses = _session("duo-host-key-0123456789abcdef")
		ses.mp_path = out + "/mp.json"
		ses.world_request.connect(_on_request)
		var err: String = ses.start_host(player.s, "Owen", port)
		if err != "":
			print("DUO error: " + err)
			quit(2)
			return
		var f := FileAccess.open(out + "/code.txt", FileAccess.WRITE)
		f.store_string(ses.code)
		f.close()
		print("DUO host up: port %d code %s seed %d minutes %d wall_min %d" % [port, ses.code, seed_v, minutes, wall_ms / 60000])
	else:
		_join()

func _session(key: String):
	var s = Session.new()
	s.drive = false
	s.key_override = key
	s.ls.pace = false
	s.ls.turns_per_advance = 1
	s.ls.checkpoint.connect(func(u, tk, h):
		cps += 1
		print("DUO cp u=%d tick=%d h=%d" % [u, tk, h]))
	s.ls.desynced.connect(func(info): print("DUO desync %s" % JSON.stringify(info)))
	s.ls.desync_part.connect(func(text, info): print("DUO desync part %s %s" % [text, JSON.stringify(info)]))
	s.ls.resynced.connect(func(info): print("DUO resynced %s" % JSON.stringify(info)))   # a desync healed (still a fail)
	s.attached.connect(_on_attached)
	s.ended.connect(_on_ended)
	root.add_child(s)
	return s

func _join() -> void:
	var code := ""
	var t0 := Time.get_ticks_msec()
	while code == "" and Time.get_ticks_msec() - t0 < 120000:
		if FileAccess.file_exists(out + "/code.txt"):
			code = FileAccess.get_file_as_string(out + "/code.txt").strip_edges()
		else:
			OS.delay_msec(100)
	ses = _session("duo-guest-key-0123456789abcdef")
	last_turn = -1
	# A rejoin needs no code (the host knows this key); the first join sends it. need_names stays unconnected: the
	# session sends "Sam" and its default civ itself.
	var err: String = ses.start_join("ws://127.0.0.1:%d" % port, code if joins == 0 else "", "Sam")
	joins += 1
	print("DUO client joining (%d) with %s: %s" % [joins, code if joins == 1 else "no code", err if err != "" else "ok"])

func _process(_delta: float) -> bool:
	if done:
		return true
	if Time.get_ticks_msec() - t_start > wall_ms:
		_finish("wall-clock limit")
		return true
	for i in TURNS_PER_FRAME:              # one turn per inner step: the bots act between turns
		if done:
			break
		if role == "host":
			_host_frame()
		else:
			_client_frame()
	return done

## After ses.tick: a turn that just ran is counted (hash cost, roster slots) and sampled every SAMPLE_EVERY turns.
func _after_tick() -> void:
	var ls = ses.ls
	if ls.sim == null or ls.turn == last_turn:
		return
	last_turn = ls.turn
	hash_sum += int(ls.hash_us)
	hash_n += 1
	hash_max = maxi(hash_max, int(ls.hash_us_max))
	for slot in ls.roster:
		slot_pid[int(slot)] = int(ls.roster[slot].get("pid", slot))
	if ls.turn % SAMPLE_EVERY == 0:
		var s = ls.sim
		var rows: Array = []
		for pid in s.players.size():
			var pl = s.players[pid]
			rows.append([pid, String(pl.name), String(pl.civ), bool(pl.present), pl.colony.population(),
				pl.colony.stock_total(), pl.colony.buildings.size()])
			print("DUO pl u=%d pid=%d tick=%d present=%s pop=%d stock=%d buildings=%d" % [ls.turn - 1, pid, s.tick,
				str(bool(pl.present)), pl.colony.population(), pl.colony.stock_total(), pl.colony.buildings.size()])
		last_sample = {"u": ls.turn - 1, "tick": s.tick, "rows": rows}

func _host_frame() -> void:
	var ls = ses.ls
	if ls.sim != player.s:
		player.s = ls.sim                    # the world was re-loaded for a joiner: same game, new object
	# alone: run PRE_MIN game minutes, then hold (no turns) until the guest's colony is promised (its join must land
	# in a bundle, so turns run again from then on)
	ls.turns_per_advance = 0 if ls.host_next_pid() < 2 and ls.sim.tick >= PRE_MIN * 60 * Defs.TICK_RATE else 1
	if join_tick < 0:
		for slot in ls.roster:
			if int(slot) != 0:
				guest_slot = int(slot)
				guest_pid = int(ls.roster[slot].get("pid", -1))
				join_tick = ls.sim.tick
				target_tick = join_tick + minutes * 60 * Defs.TICK_RATE
				print("DUO guest in at turn %d tick %d: slot %d pid %d; running to tick %d" % [ls.turn, join_tick, guest_slot, guest_pid, target_tick])
		if join_tick < 0 and Time.get_ticks_msec() - t_start > NO_GUEST_MS:
			_finish("no guest")
			return
	elif guest_pid >= 0:
		var cur := -1
		for slot in ls.roster:
			if int(slot) != 0:
				cur = int(slot)
		if cur < 0 and rejoin_pid < 0:       # away
			if away_turn < 0:
				away_turn = ls.turn
				print("DUO guest away at turn %d tick %d" % [ls.turn, ls.sim.tick])
			elif ls.turn > away_turn + 2 and guest_pid < ls.sim.players.size():
				away_seen = true
				present_away = bool(ls.sim.players[guest_pid].present)
		elif cur >= 0 and cur != guest_slot and rejoin_pid < 0:
			rejoin_pid = int(ls.roster[cur].get("pid", -1))
			rejoin_turn = ls.turn
			print("DUO guest back at turn %d tick %d: slot %d pid %d" % [ls.turn, ls.sim.tick, cur, rejoin_pid])
			guest_slot = cur
	var s = ls.sim
	if ls.ready() and ls.turn != acted_turn:
		acted_turn = ls.turn
		if start != "town" and s.tick / TB.THINK_TICKS != last_think:
			last_think = s.tick / TB.THINK_TICKS
			player._think()
		if start != "town":
			player._hero()
		bot.act(s, ls.turn)
	ses.tick(0.0)
	_after_tick()
	max_stall = maxi(max_stall, ls.stall_ms())
	if finish_turn < 0 and target_tick >= 0 and ls.sim.tick >= target_tick:
		finish_turn = (ls.turn / SAMPLE_EVERY + 1) * SAMPLE_EVERY + LS.INPUT_DELAY + 4
		print("DUO target tick %d reached at turn %d; finishing at turn %d" % [ls.sim.tick, ls.turn, finish_turn])
	if finish_turn >= 0 and ls.turn >= finish_turn:
		_finish("target reached")

func _client_frame() -> void:
	if rejoin_at > 0:
		if Time.get_ticks_msec() >= rejoin_at:
			rejoin_at = 0
			_join()
		return
	var ls = ses.ls
	if ls.sim != null and ls.ready() and bot != null and ls.turn != acted_turn:
		acted_turn = ls.turn
		bot.act(ls.sim, ls.turn)
	ses.tick(0.0)
	_after_tick()
	if ls.sim == null:
		if ended_why != "":
			_finish("ended before attach: " + ended_why)
		return
	if not stalled and ls.turns_run == 2000:
		stalled = true
		print("DUO client stalls %d ms at turn %d" % [STALL_MS, ls.turn])
		OS.delay_msec(STALL_MS)
	if not left_once and ls.turns_run >= LEAVE_TURNS:
		left_once = true
		print("DUO client leaves at turn %d tick %d (rejoins in 1 s)" % [ls.turn, ls.sim.tick])
		_report()
		for slot in ls.ran_cmds:
			var p: int = int(slot_pid.get(int(slot), -1))
			cmd_carry[p] = int(cmd_carry.get(p, 0)) + int(ls.ran_cmds[slot])
		slot_pid.clear()
		ses.close()
		ses.queue_free()
		ended_why = ""
		rejoin_at = Time.get_ticks_msec() + 1000
		return
	if ls.stopped != "":
		_finish("stopped: " + ls.stopped)
	elif ended_why != "":
		_finish("host closed")

func _report() -> void:
	var ls = ses.ls
	print("DUO end role=%s turn=%d tick=%d day=%d players=%d cmds=%s checkpoints=%d joins=%d max_stall_ms=%d ms=%d stopped='%s'" % [
		role, ls.turn, ls.sim.tick if ls.sim != null else -1, ls.sim.day if ls.sim != null else -1,
		ls.sim.players.size() if ls.sim != null else -1, JSON.stringify(ls.ran_cmds), cps, joins, max_stall,
		Time.get_ticks_msec() - t_start, ls.stopped])

## The rejoin proof, the per-player lines, the hash cost; false = something this machine saw is wrong.
func _proof() -> bool:
	var ls = ses.ls
	var s = ls.sim
	var ok := true
	if s == null:
		print("DUO proof: no world")
		return false
	var cmds := cmd_carry.duplicate()
	for slot in ls.ran_cmds:
		var p: int = int(slot_pid.get(int(slot), -1))
		cmds[p] = int(cmds.get(p, 0)) + int(ls.ran_cmds[slot])
	# the colonies as of the last sample turn (the host finishes a few turns past one, so the guest has run it too)
	for r in last_sample.get("rows", []):
		print("DUO player pid=%d name=%s civ=%s present=%s pop=%d stock=%d buildings=%d u=%d cmds=%d" % [int(r[0]), r[1],
			r[2], str(r[3]), int(r[4]), int(r[5]), int(r[6]), int(last_sample.u), int(cmds.get(int(r[0]), 0))])
	print("DUO players n=%d at turn %d tick %d" % [s.players.size(), ls.turn, s.tick])
	if s.players.size() != 2:
		ok = false
	var back: bool = guest_pid >= 0 and guest_pid < s.players.size() and bool(s.players[guest_pid].present)
	if role == "host":
		print("DUO rejoin pid %d -> %d, present_away=%s present_back=%s role=host away_seen=%s turns %d..%d" % [guest_pid,
			rejoin_pid, str(present_away), str(back), str(away_seen), away_turn, rejoin_turn])
		if guest_pid < 1 or rejoin_pid != guest_pid or not away_seen or present_away or not back:
			ok = false
		var info: Array = ses.players_info()
		var online := false
		for e in info:
			if int(e.pid) == guest_pid:
				online = bool(e.online)
		print("DUO info colonies=%d guest_online=%s %s" % [info.size(), str(online), JSON.stringify(info)])
		if info.size() != 2 or not online:
			ok = false
		var total := 0
		for k in grants:
			total += int(grants[k])
		print("DUO grants %d (%s)" % [total, JSON.stringify(grants)])
		if total <= 0:
			ok = false
	else:
		print("DUO rejoin pid %d -> %d, present_away=n/a present_back=%s role=client asks=%d" % [guest_pid, rejoin_pid,
			str(back), bot.asks if bot != null else -1])
		if guest_pid < 1 or rejoin_pid != guest_pid or not back or ses.my_pid != guest_pid:
			ok = false
	print("DUO hash_us role=%s mean=%.1f max=%d turns=%d" % [role, float(hash_sum) / maxf(hash_n, 1), hash_max, hash_n])
	print("DUO proof role=%s %s" % [role, "ok" if ok else "BAD"])
	return ok

func _finish(why: String) -> void:
	if done:
		return
	done = true
	print("DUO finish (%s)" % why)
	_report()
	var ok := _proof()
	ses.close()
	quit(0 if (why == "target reached" or why == "host closed") and ses.ls.stopped == "" and ok else 1)
