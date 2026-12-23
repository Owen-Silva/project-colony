extends SceneTree
## Lane server-soak (2026-12-23): one scripted friend on the friends server for hours. tools/qa/server_life.py starts and
## stops these (its head says what the run does). Each friend is its own process and player key (--profile), and plays
## through the real Session: the scripted Bot by day (build, staff, gather, roads, research), plus laws, letters and
## trade deals with a real courier road, and army orders. p0 (no --profile = the server's own key) is the admin: it turns
## the sun and the weather on, sets the speed, answers what the others ask for, declares the war and times a save.
## After "The server was stopped." or a time-out it joins again every 3 s, as a friend pressing Join again.
## Control file (--ctl): the driver writes "leave" (a clean close) or "end" there.
## Prints (t = seconds since --t0):
##   LIFE cp t= turn= tick= h=                   every lockstep checkpoint
##   LIFE win role= t= turn= tick= day= ...      every --win_s seconds while attached
##   LIFE save role= t= day= ms= kb= parse_ms=   what one save of this world costs here (p0, every --save_s)
##   LIFE ev role= t= <what>                     join, attached, ended, DESYNC, RESYNCED, law, letter, deal, war, raid
##   LIFE done role= t= why= ...                 once, last
## godot --headless --path . -s tools/qa/server_life.gd -- --role=pN --port=P --t0=<unix s> --ctl=<file> [--code=] [--profile=N]
##     [--war_at=s] [--army_at=s] [--speed=3] [--win_s=30] [--save_s=300] [--order_s=100]

const Session = preload("res://net/session.gd")
const Bot = preload("res://tests/lockstep_bot.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Route = preload("res://sim/courier_route.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Raids = preload("res://sim/army/raids.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const LAWS := [["rations", "equal"], ["work_day", "long"], ["levy", 500], ["shelter_grant", 1], ["night_work", "fires"],
	["work_day", "normal"], ["rations", "off"], ["levy", 1000], ["shelter_grant", 0], ["night_work", "home"], ["levy", 0]]
const GOODS := ["logs", "stone", "food"]

var a := {"role": "p0", "port": "41790", "code": "", "t0": "0", "ctl": "", "war_at": "-1", "army_at": "-1", "speed": "3",
	"win_s": "30", "save_s": "300", "order_s": "100"}
var role := "p0"
var num := 0
var t0 := 0.0
var ses
var bot
var attached := false
var done := false
var ended_why := ""
var my_pid := -1
var joins := 0
var cps := 0
var desyncs := 0
var acted_turn := -1
var rejoin_at := -1
var sent_ms := 0
var ctl_next := 0.0
var next := {}                # what -> t it is due
var n := {"law": 0, "letter": 0, "offer": 0, "accept": 0, "refused": 0, "army": 0}
var routes := {}              # pid -> [t, route]
var raid_ids := {}
var war_said := ""
var war_on := false
var army_spawned := false
var sky := ""
var w_start := 0.0
var w_turns := 0
var w_maxgap := 0
var w_tick_us := 0
var w_tick_max := 0
var last_turn := -1
var last_turn_ms := 0

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		var kv := String(arg).trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			a[kv[0]] = kv[1]
	role = String(a.role)
	num = role.trim_prefix("p").to_int()
	t0 = String(a.t0).to_float()
	Engine.max_fps = 60
	var now := _t()
	next = {"law": now + 40.0 + num * 9.0, "letter": now + 60.0 + num * 11.0, "offer": now + 80.0 + num * 13.0, "answer": now + 20.0,
		"admin": now, "war": _f("war_at"), "army": _f("army_at") + 15.0, "save": now + 60.0, "raid": now}
	_ev("start port=%s profile=%d" % [a.port, Session.profile()])
	_join()

func _f(k: String) -> float:
	return String(a[k]).to_float()

func _t() -> float:
	return Time.get_unix_time_from_system() - t0

func _ev(what: String) -> void:
	print("LIFE ev role=%s t=%.1f %s" % [role, _t(), what])

func _join() -> void:
	if ses != null:
		ses.close()
		ses.queue_free()
	attached = false
	ended_why = ""
	bot = null
	ses = Session.new()
	ses.drive = false
	ses.log_lines = false
	ses.ls.pace = false
	ses.ls.turns_per_advance = 1
	ses.ls.checkpoint.connect(func(u, tk, h):
		cps += 1
		print("LIFE cp t=%.1f turn=%d tick=%d h=%d" % [_t(), u, tk, h]))
	ses.ls.desynced.connect(func(info):
		desyncs += 1
		_ev("DESYNC %s" % JSON.stringify(info).left(400)))
	ses.ls.resynced.connect(func(info):
		desyncs += 1
		_ev("RESYNCED %s" % JSON.stringify(info).left(400)))
	ses.attached.connect(_on_attached)
	var mine = ses
	ses.ended.connect(func(why):
		if mine == ses:
			ended_why = why if why != "" else "(no words)"
			_ev("ended why='%s'" % why))
	root.add_child(ses)
	joins += 1
	sent_ms = Time.get_ticks_msec()
	var err: String = ses.start_join("ws://127.0.0.1:%s" % a.port, String(a.code), "Owner" if num == 0 else "Friend%d" % num, "")
	_ev("join try=%d %s" % [joins, err if err != "" else "sent"])
	if err != "":
		ended_why = "join failed: " + err
	rejoin_at = -1
	last_turn = -1
	_win_reset()

func _on_attached(sim, first: bool) -> void:
	my_pid = int(ses.my_pid)
	attached = true
	bot = Bot.new(0 if my_pid == 0 else 1, my_pid)
	_ev("attached first=%s pid=%d admin=%s turn=%d tick=%d players=%d join_ms=%d" % [str(first), my_pid, str(ses.is_admin()),
		int(ses.ls.turn), int(sim.tick), sim.players.size(), Time.get_ticks_msec() - sent_ms])
	routes.clear()
	if num == 0 and my_pid == 0:
		sim.enqueue(Commands.set_speed(sim.tick, String(a.speed).to_int()))
		sim.enqueue(Commands.set_paused(sim.tick, false))
		if not sim.sun_on:
			sim.enqueue(Commands.cheat(sim.tick, "sun", ["on"]))
		if not sim.weather_on:
			sim.enqueue(Commands.cheat(sim.tick, "weather", ["on"]))

func _process(_delta: float) -> bool:
	if done:
		return true
	var now := _t()
	if now >= ctl_next:
		ctl_next = now + 0.5
		if FileAccess.file_exists(String(a.ctl)):
			_finish("left" if FileAccess.get_file_as_string(String(a.ctl)).strip_edges() == "leave" else "the end")
			return true
	if ended_why != "":
		if rejoin_at < 0:
			rejoin_at = Time.get_ticks_msec() + 3000
			ses.close()
		elif Time.get_ticks_msec() >= rejoin_at:
			_join()
		return false
	for i in 24:
		_frame()
		if ended_why != "":
			break
	if attached and ended_why == "" and ses.ls.sim != null:
		_script(now)
	if now - w_start >= _f("win_s"):
		_win_print(now)
	return false

func _frame() -> void:
	var ls = ses.ls
	if ls.sim != null and attached and ls.ready() and bot != null and ls.turn != acted_turn and not ls.sim.is_night():
		acted_turn = ls.turn
		bot.act(ls.sim, ls.turn)
	var b := Time.get_ticks_usec()
	ses.tick(0.0)
	var dt := Time.get_ticks_usec() - b
	if ls.sim == null or ls.turn == last_turn:
		return
	var ms := Time.get_ticks_msec()
	if last_turn >= 0 and attached:
		w_maxgap = maxi(w_maxgap, ms - last_turn_ms)
		w_turns += int(ls.turn) - last_turn
		w_tick_us += dt
		w_tick_max = maxi(w_tick_max, dt)
	last_turn = int(ls.turn)
	last_turn_ms = ms

func _due(what: String, now: float, every: float) -> bool:
	if float(next[what]) < 0.0 or now < float(next[what]):
		return false
	next[what] = now + every
	return true

func _script(now: float) -> void:
	var s = ses.ls.sim
	if my_pid < 0 or my_pid >= s.players.size() or ses.ls.stopped != "" or not bool(s.players[my_pid].present):
		return
	var every := _f("order_s")
	if _due("law", now, every * 1.5):
		var law: Array = LAWS[(int(n.law) + num) % LAWS.size()]
		n.law += 1
		s.enqueue({"type": "cit_law", "tick": s.tick, "name": law[0], "value": law[1]})
	if _due("letter", now, every):
		var to := _other(s, int(n.letter))
		if to >= 0:
			var goods := int(n.letter) % 2 == 1
			n.letter += 1
			s.enqueue(Commands.letter(s.tick, to, "letter %d from %s" % [n.letter, role], "logs" if goods else "", 5 if goods else 0, _route(s, to, now)))
	if _due("offer", now, every * 1.2):
		_offer(s, now)
	if _due("answer", now, 5.0):
		_answer(s, now)
	if _due("army", now, 45.0):
		_army(s)
	if num == 0 and my_pid == 0:
		_admin(s, now)

func _offer(s, now: float) -> void:
	var to := _other(s, int(n.offer) + 1)
	if to < 0:
		return
	var k := int(n.offer)
	n.offer += 1
	var cmd := Commands.deal_offer(s.tick, to, GOODS[k % 3], 5, GOODS[(k + 1) % 3], 4, 0, 0, _route(s, to, now))
	if s.deals != null:
		var why: String = s.deals.offer_refusal(s, my_pid, cmd)
		if why != "":
			n.refused += 1
			_ev("deal offer to %d refused: %s" % [to, why])
			return
	s.enqueue(cmd)

func _answer(s, now: float) -> void:
	if s.deals == null:
		return
	for d in s.deals.incoming(my_pid):
		var from := int(d.parties[0].pid)
		var cmd := Commands.deal_accept(s.tick, int(d.id), _route(s, from, now))
		var why: String = s.deals.answer_refusal(s, my_pid, cmd)
		if why == "":
			n.accept += 1
			s.enqueue(cmd)
		else:
			n.refused += 1
			s.enqueue(Commands.deal_decline(s.tick, int(d.id)))
			_ev("deal from %d declined: %s" % [from, why])
		return

## A courier's road from my home to theirs, planned as the desk plans it (kept 5 minutes).
func _route(s, to: int, now: float) -> String:
	if routes.has(to) and now - float(routes[to][0]) < 300.0:
		return routes[to][1]
	var r := Route.encode(Route.plan(s.world, s.players[my_pid].colony.home, s.players[to].colony.home))
	if r == "":
		_ev("no road to %d (reason %d)" % [to, Route.last_reason])
	routes[to] = [now, r]
	return r

func _admin(s, now: float) -> void:
	if _due("admin", now, 5.0):
		for r in ses.world_requests():
			var cmd: Dictionary = r.cmd
			var give := String(cmd.get("type", "")) == "cheat" and String(cmd.get("name", "")) == "give"
			var why: String = ses.grant(cmd, int(r.pid)) if give else ses.deny(cmd, int(r.pid))
			if why != "":
				_ev("answer to pid %d: %s" % [int(r.pid), why])
		var is_sky := "sun=%s weather=%s" % [str(s.sun_on), str(s.weather_on)]
		if is_sky != sky:
			sky = is_sky
			_ev("sky day=%d %s" % [int(s.day), sky])
	if _due("raid", now, 2.0) and s.raids != null:
		for i in s.raids.raid_count():
			var info: Dictionary = s.raids.raid_info(int(s.raids.raids[i * Raids.R_N + Raids.R_ID]))
			if not info.is_empty() and not raid_ids.has(int(info.id)):
				raid_ids[int(info.id)] = true
				_ev("raid id=%d on pid %d units=%d day=%d" % [int(info.id), int(info.pid), int(info.units), int(s.day)])
	if not army_spawned and _f("army_at") >= 0.0 and now >= _f("army_at"):
		army_spawned = true
		for pid in mini(s.players.size(), 3):
			var h: Vector2i = s.players[pid].colony.home
			s.enqueue(CA.army_spawn(s.tick, "militia", AD.player_faction(pid), h.x + 4, h.y + 4, 8, -2))
		_ev("militia for 3 colonies")
	if not war_on and _due("war", now, 60.0):
		_war(s)
	if _due("save", now, _f("save_s")):
		var b := Time.get_ticks_usec()
		var text := SaveSystem.to_json(s, 1)
		var c := Time.get_ticks_usec()
		var j := JSON.new()
		j.parse(text)
		print("LIFE save role=%s t=%.0f day=%.2f ms=%d kb=%d parse_ms=%d" % [role, now, float(s.tick) / Defs.DAY_TICKS, (c - b) / 1000,
			text.length() / 1024, (Time.get_ticks_usec() - c) / 1000])

func _war(s) -> void:
	var why := "no civilizations"
	if s.civs != null:
		for cid in s.civs.civ_ids():
			var r: String = Diplo.declare_refusal(s, my_pid, int(cid))
			if r == "":
				s.enqueue(Commands.diplo_war(s.tick, int(cid)))
				war_on = true
				_ev("war declared on civ %d day=%d" % [int(cid), int(s.day)])
				return
			if why == "no civilizations" or not r.begins_with("You have not met"):
				why = r
	if why != war_said:
		war_said = why
		_ev("no war yet: " + why)

func _army(s) -> void:
	if s.army == null:
		return
	var mine: Array = []
	for q in s.army.snapshot().get("squads", []):
		if int(q.get("faction", -1)) == AD.player_faction(my_pid) and int(q.get("n", 0)) > 0:
			mine.append(int(q.get("id", -1)))
	var to := _other(s, int(n.army))
	if mine.is_empty() or to < 0:
		return
	n.army += 1
	var back := int(n.army) % 3 == 0
	var h: Vector2i = s.players[my_pid if back else to].colony.home
	s.enqueue(Commands.army_order(s.tick, mine, "retreat" if back else "engage", h.x, h.y))

func _other(s, salt: int) -> int:
	var ids: Array = []
	for p in s.players.size():
		if p != my_pid and bool(s.players[p].present):
			ids.append(p)
	return -1 if ids.is_empty() else int(ids[salt % ids.size()])

func _win_reset() -> void:
	w_start = _t()
	w_turns = 0
	w_maxgap = 0
	w_tick_us = 0
	w_tick_max = 0

func _win_print(now: float) -> void:
	if attached and ses.ls.sim != null and w_turns > 0:
		var s = ses.ls.sim
		var online := 0
		var pop := 0
		var bld := 0
		for p in s.players:
			online += 1 if bool(p.present) else 0
			pop += int(p.colony.population())
			bld += int(p.colony.buildings.size())
		var deals_done := 0
		if s.deals != null:
			for d in s.deals.deals:
				deals_done += 1 if String(d.state) == "done" else 0
		print("LIFE win role=%s t=%.0f turn=%d tick=%d day=%.2f players=%d online=%d turns=%d secs=%.0f maxgap_ms=%d tick_avg_us=%d tick_max_us=%d mem_mb=%.0f pop=%d bld=%d deals=%d laws=%d letters=%d offers=%d accepts=%d refused=%d" % [
			role, now, int(ses.ls.turn), int(s.tick), float(s.tick) / Defs.DAY_TICKS, s.players.size(), online, w_turns, now - w_start,
			w_maxgap, w_tick_us / maxi(1, w_turns), w_tick_max, Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
			pop, bld, deals_done, n.law, n.letter, n.offer, n.accept, n.refused])
	_win_reset()

func _finish(why: String) -> void:
	done = true
	print("LIFE done role=%s t=%.1f why='%s' desyncs=%d joins=%d cps=%d raids=%d war=%s" % [role, _t(), why, desyncs, joins, cps,
		raid_ids.size(), str(war_on)])
	if ses != null:
		ses.close()
	quit(0)
