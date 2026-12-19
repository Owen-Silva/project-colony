extends SceneTree
## Lane fs-soak (2026-12-15): one scripted friend in a LONG server session (driven by tools/qa/cloud_server_soak.sh).
## Every friend is its own process and its own player key (--profile), joined to one `-- --server <id>` process on
## 127.0.0.1:<port>. Tools only: it plays through the same Session / Lockstep / scripted Bot as tools/server_gate.gd.
##   p0  (no --profile = the server's own key): colony 0, the admin. Sets speed 3 (the world ages 3x: a day is ~200 s),
##       grants the others' "give" WORLD requests and denies the rest, spawns militia for PvP at --army_at, unlocks
##       Boatbuilding for everyone at --outpost_at, and asks the server to stop at every --stop_at (a restart; the job
##       starts the server again) and at --end_at (the end).
##   p1.. (--profile=N --code=INVITE): a new colony, then the same colony on every later join (a known key).
## Everyone: plays the Bot by day; at night stands still, builds a shelter by the hero if none is near and votes to
## sleep (Commands.sleep_ready) once it may; writes letters (half with goods: a courier) every --letter_s to another
## online colony; places one outpost after --outpost_at; orders its own squads to engage another colony (PvP).
## Leaves on its own at --leave_at (a clean close; the job starts a new process later). After "The server was
## stopped." or a time-out it joins again every 3 s until --end_at (a friend pressing Join again).
## Prints (t = seconds since --t0, the job's start):
##   SOAK cp u=<turn> tick=<tick> h=<hash>          every lockstep checkpoint (the job compares them between friends)
##   SOAK win role= t= turn= tick= day= players= online= turns= maxgap_ms= tick_avg_us= tick_max_us= desyncs=
##            mem_mb= objs= pop= bld= sleeping=   every --win_s seconds while attached
##   SOAK ev role= t= <what>                        joins, leaves, ends, votes, letters, outposts, army, stop asks
##   SOAK done role= t= why= desyncs= joins= cps=   once, last
## godot --headless --path . -s tools/qa/server_soak.gd -- --role=pN --port=P --t0=<unix s> --end_at=<s>
##     [--code=INVITE] [--profile=N] [--out=soak_out] [--leave_at=s] [--stop_at=s,s] [--army_at=s] [--outpost_at=s]
##     [--letter_s=90] [--win_s=30]

const Session = preload("res://net/session.gd")
const Bot = preload("res://tests/lockstep_bot.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SleepVote = preload("res://sim/sleep_vote.gd")
const Defs = preload("res://sim/defs.gd")
const PA = preload("res://sim/probe_acc.gd")   # PROBE navy-slow
const NavyDriver = preload("res://tools/qa/navy_soak_driver.gd")

const TURNS_PER_FRAME := 24
const REJOIN_EVERY_MS := 3000
const LEAVE_HOLD_S := 60.0      # lane navy-n12: the longest a leave waits for ships / planes to be moving
const STOP_HOLD_S := 90.0       # lane navy-n12s: the longest the restart stop waits for a ship / plane row in motion

var role := "p0"
var port := 41790
var code := ""
var out := "soak_out"
var t0 := 0.0
var end_at := 600.0
var leave_at := -1.0
var stop_at: Array = []
var army_at := -1.0
var outpost_at := -1.0
var letter_s := 90.0
var win_s := 30.0
var navy_at := -1.0          # lane navy-n12: p0 / p1 drive ships, planes, freight lines and the PvP front from here
var navy = null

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
var rejoin_at := -1          # ticks_msec of the next join try (-1 = none pending)
var stops_sent := 0
var final_stop := false
var army_done := false
var tech_done := false
var outpost_tries := 0
var outpost_ok := false
var next_letter := 0.0
var letters_sent := 0
var next_army_order := 0.0
var next_admin := 0.0
var night_id := -1           # which night the vote logic last acted in (day number)
var night_shelter := false
var night_voted := false
var was_sleeping := false
# window stats
var w_start := 0.0
var w_turns := 0
var w_maxgap := 0
var w_tick_us := 0
var w_tick_max := 0
var last_turn := -1
var last_turn_ms := 0

func _initialize() -> void:
	PA.on = true   # PROBE navy-slow
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"role": role = kv[1]
			"port": port = int(kv[1])
			"code": code = kv[1]
			"out": out = kv[1]
			"t0": t0 = kv[1].to_float()
			"end_at": end_at = kv[1].to_float()
			"leave_at": leave_at = kv[1].to_float()
			"stop_at":
				for s in kv[1].split(",", false):
					stop_at.append(String(s).to_float())
			"army_at": army_at = kv[1].to_float()
			"outpost_at": outpost_at = kv[1].to_float()
			"letter_s": letter_s = kv[1].to_float()
			"win_s": win_s = kv[1].to_float()
			"navy_at": navy_at = kv[1].to_float()
	if t0 <= 0.0:
		t0 = Time.get_unix_time_from_system()
	DirAccess.make_dir_recursive_absolute(out)
	if navy_at > 0.0 and (role == "p0" or role == "p1"):
		navy = NavyDriver.new(_ev, role, navy_at, army_at)
	next_letter = _t() + 30.0 + float(role.trim_prefix("p").to_int()) * 7.0
	_ev("start port=%d profile=%d end_at=%d leave_at=%d stop_at=%s" % [port, Session.profile(), int(end_at), int(leave_at), str(stop_at)])
	_join()

func _t() -> float:
	return Time.get_unix_time_from_system() - t0

func _ev(what: String) -> void:
	print("SOAK ev role=%s t=%.1f %s" % [role, _t(), what])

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
		print("SOAK cp u=%d tick=%d h=%d" % [u, tk, h]))
	ses.ls.desynced.connect(func(info):
		desyncs += 1
		_ev("DESYNC %s" % JSON.stringify(info).left(400)))
	ses.ls.resynced.connect(func(info):
		desyncs += 1
		_ev("RESYNCED %s" % JSON.stringify(info).left(400)))
	ses.attached.connect(_on_attached)
	var mine_ses = ses
	ses.ended.connect(func(why):
		if mine_ses != ses:
			return                     # an old session's late word
		ended_why = why
		_ev("ended why='%s'" % why)
		if navy != null and my_pid == 0 and ses.ls.sim != null:
			navy.dump(ses.ls.sim, "ended")
			navy.moving_line(ses.ls.sim, my_pid, "ended", _t()))
	root.add_child(ses)
	joins += 1
	var nm := "Friend%s" % role.trim_prefix("p")
	if role == "p0":
		nm = "Owner"
	var err: String = ses.start_join("ws://127.0.0.1:%d" % port, code if joins == 1 else "", nm, "")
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
	_ev("attached first=%s pid=%d admin=%s turn=%d tick=%d players=%d" % [str(first), my_pid, str(ses.is_admin()),
		int(ses.ls.turn), int(sim.tick), sim.players.size()])
	if navy != null:
		navy.moving_line(sim, my_pid, "attach", _t())
		if my_pid == 0:
			navy.dump(sim, "attach")
	if role == "p0" and my_pid == 0:
		sim.enqueue(Commands.set_speed(sim.tick, 3))
		sim.enqueue(Commands.set_paused(sim.tick, false))

func _process(_delta: float) -> bool:
	if done:
		return true
	var now := _t()
	if now > end_at + 120.0:
		_finish("wall limit")
		return true
	# lane navy-n12: hold the leave (up to LEAVE_HOLD_S) until a plane is airborne and a ship at sea, so the
	# rejoin_while_flying / _at_sea counters see a real mid-move leave; the p1back relaunch comes at leave+120.
	var navy_live: bool = navy != null and attached and ses != null and ses.ls.sim != null
	if leave_at > 0.0 and role != "p0" and navy_live and now >= leave_at - 30.0:
		navy.pre_leave(ses.ls.sim, my_pid, now)
	var hold: bool = navy_live and now < leave_at + LEAVE_HOLD_S and not navy.moving(ses.ls.sim, my_pid)
	if leave_at > 0.0 and now >= leave_at and role != "p0" and not hold:
		_ev("leaving (clean close)")
		if navy != null and attached and ses.ls.sim != null:
			navy.moving_line(ses.ls.sim, my_pid, "leave", now)
		_finish("left")
		return true
	if ended_why != "":
		if rejoin_at < 0:
			if now >= end_at - 20.0 or ended_why.contains("ban") or ended_why.contains("refused"):
				_finish("ended: " + ended_why)
				return true
			rejoin_at = Time.get_ticks_msec() + REJOIN_EVERY_MS
			if ses != null:
				ses.close()
		elif Time.get_ticks_msec() >= rejoin_at:
			_join()
		return false
	for i in TURNS_PER_FRAME:
		_frame()
		if done or ended_why != "":
			break
	if attached and ses.ls.sim != null:
		_script(now)
	if now - w_start >= win_s:
		_win_print(now)
	return done

func _frame() -> void:
	var ls = ses.ls
	if ls.sim != null and attached and ls.ready() and bot != null and ls.turn != acted_turn and not ls.sim.is_night():
		acted_turn = ls.turn
		bot.act(ls.sim, ls.turn)
	var a := Time.get_ticks_usec()
	ses.tick(0.0)
	var dt := Time.get_ticks_usec() - a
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

## Once per frame while attached: night vote, letters, admin duties, army, outposts, the stop asks.
func _script(now: float) -> void:
	var s = ses.ls.sim
	if my_pid < 0 or my_pid >= s.players.size() or ses.ls.stopped != "":
		return
	var pl = s.players[my_pid]
	if s.sleeping != was_sleeping:
		was_sleeping = s.sleeping
		var c: Array = SleepVote.counts(s)
		_ev("sleeping=%s votes=%s day=%d" % [str(s.sleeping), str(c), int(s.tick / Defs.DAY_TICKS)])
	if s.is_night():
		var day := int(s.tick / Defs.DAY_TICKS)
		if day != night_id:
			night_id = day
			night_shelter = false
			night_voted = false
			s.enqueue(Commands.move(s.tick, 0, 0))
		if not night_voted and SleepVote.can_sleep(s, my_pid):
			if not s.sleep_ready.has(my_pid):
				s.enqueue(Commands.sleep_ready(s.tick, true))
				_ev("sleep vote day=%d" % day)
			night_voted = true
		elif not night_voted and not night_shelter:
			night_shelter = true
			_ev("night day=%d no shelter by the hero: %s" % [day, "placed one" if _place_shelter(s) else "no spot"])
	# letters to another online colony (half carry goods: a courier)
	if now >= next_letter:
		next_letter = now + letter_s
		var to := _other(s, letters_sent)
		if to >= 0:
			var goods := letters_sent % 2 == 1
			s.enqueue(Commands.letter(s.tick, to, "soak letter %d from %s" % [letters_sent, role], "logs" if goods else "", 5 if goods else 0))
			letters_sent += 1
			_ev("letter n=%d to=%d goods=%s" % [letters_sent, to, str(goods)])
	if role == "p0" and my_pid == 0:
		_admin(s, now)
	if navy != null:
		navy.tick(s, my_pid, now)
	if navy == null and army_at > 0.0 and now >= army_at + 15.0 and now >= next_army_order:
		next_army_order = now + 45.0
		_army_orders(s)
	if outpost_at > 0.0 and now >= outpost_at + 20.0 and not outpost_ok and outpost_tries < 3 and now >= outpost_at + 20.0 + outpost_tries * 30.0:
		outpost_tries += 1
		var why := _place_outpost(s)
		outpost_ok = why == ""
		_ev("outpost try=%d %s" % [outpost_tries, "placed" if outpost_ok else "not placed: " + why])

func _admin(s, now: float) -> void:
	if now >= next_admin:
		next_admin = now + 5.0
		for r in ses.world_requests():
			var cmd: Dictionary = r.cmd
			var give := String(cmd.get("type", "")) == "cheat" and String(cmd.get("name", "")) == "give"
			var why: String = ses.grant(cmd, int(r.pid)) if give else ses.deny(cmd, int(r.pid))
			if why != "":
				_ev("answer %s pid=%d: %s" % ["grant" if give else "deny", int(r.pid), why])
	if army_at > 0.0 and now >= army_at and not army_done:
		army_done = true
		var n := 0
		for pid in s.players.size():
			if bool(s.players[pid].present) and n < 3:
				var h: Vector2i = s.players[pid].colony.home
				s.enqueue(CA.army_spawn(s.tick, "militia", AD.player_faction(pid), h.x + 4, h.y + 4, 8, -2))
				n += 1
		_ev("army spawned for %d colonies" % n)
	if outpost_at > 0.0 and now >= outpost_at and not tech_done:
		tech_done = true
		for pid in s.players.size():
			if bool(s.players[pid].present):
				s.enqueue(Commands.cheat(s.tick, "unlock_tech", ["boatbuilding"], pid))
				s.enqueue(Commands.cheat(s.tick, "unlock_tech", ["logistics"], pid))   # navy-n12: outposts need Logistics now (tool drift)
				s.enqueue(Commands.cheat(s.tick, "give", ["logs", 200], pid))
				s.enqueue(Commands.cheat(s.tick, "give", ["stone", 100], pid))
		_ev("boatbuilding + logistics + goods for every online colony")
	# lane navy-n12s: long90 (GH 50383559205) restarted with no ship / plane row in motion ("moving 0"), so
	# restart_mid_flight_same stayed 0. From stop-30 s on, send the next ship round and an air "go" (pre_leave), and
	# hold the restart (up to STOP_HOLD_S) until a row is in motion, the judge's own test.
	var stop_due: bool = stops_sent < stop_at.size() and now >= float(stop_at[stops_sent])
	var stop_hold := false
	if navy != null and stops_sent < stop_at.size() and now >= float(stop_at[stops_sent]) - 30.0:
		navy.pre_leave(s, my_pid, now)
		stop_hold = now < float(stop_at[stops_sent]) + STOP_HOLD_S and navy.rows_moving(s) == 0
	if stop_due and not stop_hold:
		stops_sent += 1
		var why: String = ses.stop_server()
		_ev("stop asked (restart %d): %s moving_rows=%d" % [stops_sent, why if why != "" else "sent",
			navy.rows_moving(s) if navy != null else -1])
	elif not stop_due and not final_stop and now >= end_at:
		final_stop = true
		var why2: String = ses.stop_server()
		_ev("stop asked (the end): %s" % (why2 if why2 != "" else "sent"))

func _other(s, salt: int) -> int:
	var ids: Array = []
	for p in s.players.size():
		if p != my_pid and bool(s.players[p].present):
			ids.append(p)
	return -1 if ids.is_empty() else int(ids[salt % ids.size()])

func _place_shelter(s) -> bool:
	var h: Vector2i = s.hero_tile_for(my_pid)
	var size: Vector2i = Defs.bdef("shelter")["size"]
	for dy in range(-size.y - 2, 3):
		for dx in range(-size.x - 2, 3):
			var x := posmod(h.x + dx, Defs.WORLD_W)
			var y := h.y + dy
			var c := Vector2i(posmod(x + size.x / 2, Defs.WORLD_W), y + size.y / 2)
			if Defs.tile_dist(h, c) > Defs.SHELTER_WARM_RADIUS:
				continue
			if s.placement_error_for("shelter", x, y, my_pid) == "":
				s.enqueue(Commands.place(s.tick, "shelter", x, y))
				return true
	return false

## One outpost on a coarse ring 30..90 tiles from home; "" when placed, else the last reason.
func _place_outpost(s) -> String:
	var home: Vector2i = s.players[my_pid].colony.home
	var last := "no candidate"
	var tried := 0
	for r in [34, 48, 64, 80]:
		for k in 24:
			var ang := TAU * float(k) / 24.0 + float(outpost_tries)
			var x := posmod(home.x + int(round(cos(ang) * r)), Defs.WORLD_W)
			var y := home.y + int(round(sin(ang) * r))
			tried += 1
			var why: String = s.placement_error_for("outpost", x, y, my_pid)
			if why == "":
				s.enqueue(Commands.place(s.tick, "outpost", x, y))
				return ""
			last = why
	return "%s (%d spots)" % [last, tried]

## My squads (my faction, alive) engage another online colony's home: PvP.
func _army_orders(s) -> void:
	if s.army == null:
		return
	var mine: Array = []
	var fac := AD.player_faction(my_pid)
	for q in s.army.snapshot().get("squads", []):
		if int(q.get("faction", -1)) == fac and int(q.get("n", 0)) > 0:
			mine.append(int(q.get("id", -1)))
	var to := _other(s, int(_t() / 45.0))
	if mine.is_empty() or to < 0:
		return
	var h: Vector2i = s.players[to].colony.home
	var op := "engage" if int(_t() / 45.0) % 3 != 2 else "retreat"
	var tgt: Vector2i = h if op == "engage" else s.players[my_pid].colony.home
	s.enqueue(Commands.army_order(s.tick, mine, op, tgt.x, tgt.y))
	_ev("army %s squads=%d toward pid %d" % [op, mine.size(), to if op == "engage" else my_pid])

func _win_reset() -> void:
	w_start = _t()
	w_turns = 0
	w_maxgap = 0
	w_tick_us = 0
	w_tick_max = 0

func _win_print(now: float) -> void:
	if attached and ses != null and ses.ls.sim != null:
		var s = ses.ls.sim
		var online := 0
		var pop := 0
		var bld := 0
		for p in s.players:
			online += 1 if bool(p.present) else 0
			pop += int(p.colony.population())
			bld += int(p.colony.buildings.size())
		var a_mine := 0
		var a_all := 0
		if s.army != null:
			var fac := AD.player_faction(my_pid)
			for q in s.army.snapshot().get("squads", []):
				a_all += int(q.get("n", 0))
				a_mine += int(q.get("n", 0)) if int(q.get("faction", -1)) == fac else 0
		print("SOAK win role=%s t=%.0f turn=%d tick=%d day=%.2f players=%d online=%d turns=%d maxgap_ms=%d tick_avg_us=%d tick_max_us=%d desyncs=%d mem_mb=%.1f objs=%d pop=%d bld=%d sleeping=%s army=%d/%d" % [
			role, now, int(ses.ls.turn), int(s.tick), float(s.tick) / Defs.DAY_TICKS, s.players.size(), online, w_turns,
			w_maxgap, w_tick_us / maxi(1, w_turns), w_tick_max, desyncs,
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, int(Performance.get_monitor(Performance.OBJECT_COUNT)),
			pop, bld, str(s.sleeping), a_mine, a_all])
		var pl := PackedStringArray()
		var tot := 0
		for i in PA.acc.size():
			if i <= 22: tot += PA.acc[i]
			if PA.acc[i] > 0: pl.append("%d:%d" % [i, PA.acc[i] / maxi(1, w_turns)])
		var cl := PackedStringArray()
		for k in PA.cmd: cl.append("%s:%d" % [k, int(PA.cmd[k]) / maxi(1, w_turns)])
		print("SOAK prof role=%s t=%.0f day=%.2f turns=%d all_us=%d sim_us=%d slots=%s cmds=%s" % [role, now, float(s.tick) / Defs.DAY_TICKS, w_turns, w_tick_us / maxi(1, w_turns), tot / maxi(1, w_turns), ",".join(pl), ",".join(cl)])
		PA.acc.fill(0)
		PA.cmd.clear()
		if navy != null:
			navy.counters_line(now)
			if my_pid == 0:
				navy.pvp_line(s, now)
	_win_reset()

func _finish(why: String) -> void:
	if done:
		return
	done = true
	if navy != null:
		navy.counters_line(_t())
	print("SOAK done role=%s t=%.1f why='%s' desyncs=%d joins=%d cps=%d letters=%d outpost=%s" % [role, _t(), why, desyncs,
		joins, cps, letters_sent, str(outpost_ok)])
	if ses != null:
		ses.close()
	quit(0)
