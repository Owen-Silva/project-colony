extends SceneTree
## Server lockstep gate client (lane sm2-gate; driven by tools/cloud_server_gate.sh). Three roles, each its own process
## and its own player key (--profile), all joining one `-- --server <id>` process on 127.0.0.1:<port>:
##   a  (profile 1 = the server's own key): colony 0, the admin. Plays the scripted bot for colony 0 for PHASE turns,
##      asks the server for a link code for colony 0 (admin new_link), writes it to <out>/link.txt, then drops.
##   b  (--profile=2, the invite code): a new colony. Plays the bot for its colony the whole run; ends when the server
##      is stopped ("The server was stopped.").
##   c  (--profile=3): waits for <out>/link.txt, joins with that link code (hello "claim") and must come back as colony
##      0 (same pid, same names, admin), plays colony 0's bot for PHASE more turns, checks the server lists this PC as a
##      linked PC of colony 0 (online), then asks the server to stop as its admin.
## Turns run as fast as the server's bundles arrive (no client pacing; the server paces turns in real time).
## Prints "GATE cp u=.. tick=.. h=.." at every lockstep hash checkpoint, "GATE pl u=.. pid=.. ..." state samples every
## SAMPLE_EVERY turns (the job compares both between the logs), "GATE desync ..." / "GATE resynced ..." on a desync,
## "GATE me role=.. pid=.. admin=.. name=.. civ=.." once attached, "GATE link ..." (a, c), "GATE end ..." and one
## "GATE proof role=.. ok|BAD (...)" line. Never prints a player key (link codes and the invite code are not keys).
## godot --headless --path . -s tools/server_gate.gd -- --role=a|b|c --port=P [--code=INVITE] [--out=gate_out]
##     [--phase=3000] [--profile=N] [--wall_min=15]

const Session = preload("res://net/session.gd")
const Bot = preload("res://tests/lockstep_bot.gd")

const TURNS_PER_FRAME := 24
const SAMPLE_EVERY := 300          # turns between "GATE pl" samples
const LINK_WAIT_MS := 180 * 1000   # c: link.txt must appear within this long, plus phase turns at 30/s (a plays them first)
const ADMIN_WAIT_MS := 20 * 1000   # a: the link code / c: the linked-PC list must arrive within this long

var role := "a"
var port := 41760
var code := ""
var out := "gate_out"
var phase := 3000
var wall_ms := 15 * 60 * 1000
var ses
var bot
var t_start := 0
var done := false
var ended_why := ""
var last_turn := -1
var acted_turn := -1
var cps := 0
var desyncs := 0
var first_turn := -1               # the turn I attached at
var my_pid := -1
var step := "join"                 # a: join, play, link, gone; b: join, play; c: wait, join, play, pcs, stop, gone
var step_at := 0
var link_code := ""
var fails: Array = []
var stop_asked := false
var pcs_seen := ""

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			match kv[0]:
				"role": role = kv[1]
				"port": port = int(kv[1])
				"code": code = kv[1]
				"out": out = kv[1]
				"phase": phase = int(kv[1])
				"wall_min": wall_ms = int(kv[1]) * 60 * 1000
	DirAccess.make_dir_recursive_absolute(out)
	t_start = Time.get_ticks_msec()
	print("GATE start role=%s port=%d phase=%d profile=%d" % [role, port, phase, Session.profile()])
	if role == "c":
		step = "wait"
		step_at = Time.get_ticks_msec()
	else:
		_join("")

func _join(claim: String) -> void:
	ses = Session.new()
	ses.drive = false
	ses.log_lines = true
	ses.ls.pace = false
	ses.ls.turns_per_advance = 1
	ses.ls.checkpoint.connect(func(u, tk, h):
		cps += 1
		print("GATE cp u=%d tick=%d h=%d" % [u, tk, h]))
	ses.ls.desynced.connect(func(info):
		desyncs += 1
		print("GATE desync %s" % JSON.stringify(info)))
	ses.ls.desync_part.connect(func(text, info): print("GATE desync part %s %s" % [text, JSON.stringify(info)]))
	ses.ls.resynced.connect(func(info):
		desyncs += 1
		print("GATE resynced %s" % JSON.stringify(info)))
	ses.attached.connect(_on_attached)
	ses.ended.connect(func(why):
		print("GATE ended: " + why)
		ended_why = why)
	ses.admin_note.connect(func(op, why): print("GATE admin_result op=%s why='%s'" % [op, why]))
	root.add_child(ses)
	var nm: String = {"a": "Owner", "b": "Second", "c": "Linker"}.get(role, "Gate")
	var err: String = ses.start_join("ws://127.0.0.1:%d" % port, code if role == "b" else "", nm, "", claim)
	print("GATE joining role=%s with %s: %s" % [role, "a link code" if claim != "" else ("the invite code" if code != "" and role == "b" else "no code"), err if err != "" else "ok"])
	if err != "":
		_finish("join failed: " + err)
	else:
		step = "join"

func _on_attached(sim, first: bool) -> void:
	if not first:
		return
	my_pid = int(ses.my_pid)
	first_turn = int(ses.ls.turn)
	var pl = sim.players[my_pid] if my_pid >= 0 and my_pid < sim.players.size() else null
	print("GATE me role=%s pid=%d admin=%s server=%s name=%s civ=%s turn=%d tick=%d" % [role, my_pid, str(ses.is_admin()),
		str(ses.server_mode()), String(pl.name) if pl != null else "?", String(pl.civ) if pl != null else "?", first_turn, sim.tick])
	bot = Bot.new(0 if my_pid == 0 else 1, my_pid)
	step = "play"
	if role != "b" and (my_pid != 0 or not ses.is_admin()):
		fails.append("role %s wanted colony 0 as admin, got pid %d admin=%s" % [role, my_pid, str(ses.is_admin())])
	if role == "b" and (my_pid < 1 or ses.is_admin()):
		fails.append("role b wanted a new non-admin colony, got pid %d admin=%s" % [my_pid, str(ses.is_admin())])
	if not ses.server_mode():
		fails.append("the welcome did not say server")
	# lane v021-names: the server sends its world's saved planet name in the welcome (one world, one name)
	var wn := String(ses.get("world_name")) if ses.get("world_name") != null else ""
	print("GATE world role=%s name='%s' title='%s'" % [role, wn, String(ses.world_title())])
	if wn == "" or wn != String(ses.world_title()):
		fails.append("the welcome's world name '%s' (title '%s')" % [wn, String(ses.world_title())])

func _process(_delta: float) -> bool:
	if done:
		return true
	if Time.get_ticks_msec() - t_start > wall_ms:
		_finish("wall-clock limit at step " + step)
		return true
	if step == "wait":
		var lp := out + "/link.txt"
		if FileAccess.file_exists(lp):
			link_code = FileAccess.get_file_as_string(lp).strip_edges()
			if link_code != "":
				print("GATE link read by c at %d ms" % (Time.get_ticks_msec() - t_start))
				_join(link_code)
				return false
		if Time.get_ticks_msec() - step_at > LINK_WAIT_MS + int(phase * 1000.0 / 30.0):
			_finish("no link code")
		return false
	for i in TURNS_PER_FRAME:
		if done:
			break
		_frame()
	return done

func _frame() -> void:
	var ls = ses.ls
	if ls.sim != null and ls.ready() and bot != null and ls.turn != acted_turn and step == "play":
		acted_turn = ls.turn
		bot.act(ls.sim, ls.turn)
	ses.tick(0.0)
	_after_tick()
	if ls.sim == null:
		if ended_why != "":
			_finish("ended before attach: " + ended_why)
		return
	var played: int = int(ls.turn) - first_turn
	match role:
		"a":
			if step == "play" and played >= phase:
				step = "link"
				step_at = Time.get_ticks_msec()
				_sample_mine("a before the link")
				var why: String = ses.new_link(0)
				print("GATE link asked by a at turn %d: %s" % [ls.turn, why if why != "" else "sent"])
				if why != "":
					_finish("new_link: " + why)
					return
			elif step == "link":
				var c := String(ses.link_info(0).get("code", ""))
				if c != "":
					link_code = c
					print("GATE link made at turn %d (code %d chars); a drops now" % [ls.turn, Session.normalize_code(c).length()])
					_report()
					ses.close()
					var f := FileAccess.open(out + "/link.txt", FileAccess.WRITE)
					f.store_string(c)
					f.close()
					_finish("dropped after the link")
					return
				if Time.get_ticks_msec() - step_at > ADMIN_WAIT_MS:
					_finish("no link code arrived")
					return
		"c":
			if step == "play" and played >= phase:
				step = "pcs"
				step_at = Time.get_ticks_msec()
			elif step == "pcs":
				var pcs: Array = ses.linked_pcs(0)
				var linked_on := 0
				for e in pcs:
					if bool(e.get("linked", false)) and bool(e.get("online", false)):
						linked_on += 1
				if pcs.size() >= 2 and linked_on == 1:
					pcs_seen = "pcs=%d linked_online=%d" % [pcs.size(), linked_on]
					print("GATE link pcs of colony 0: %s" % pcs_seen)
					_sample_mine("c before the stop")
					_report()
					var why: String = ses.stop_server()
					print("GATE stop asked by c at turn %d: %s" % [ls.turn, why if why != "" else "sent"])
					stop_asked = true
					step = "stop"
					step_at = Time.get_ticks_msec()
					if why != "":
						_finish("stop_server: " + why)
						return
				elif Time.get_ticks_msec() - step_at > ADMIN_WAIT_MS:
					pcs_seen = "pcs=%d linked_online=%d" % [pcs.size(), linked_on]
					fails.append("colony 0's PC list never showed this linked PC online (%s)" % pcs_seen)
					step = "pcs_failed"
	if ended_why != "" and not done:
		_finish("ended: " + ended_why)
	elif ls.stopped != "" and not done:
		_finish("lockstep stopped: " + ls.stopped)

## After ses.tick: a turn that just ran; every SAMPLE_EVERY turns a state sample of every colony (as lockstep_duo).
func _after_tick() -> void:
	var ls = ses.ls
	if ls.sim == null or ls.turn == last_turn:
		return
	last_turn = ls.turn
	if ls.turn % SAMPLE_EVERY == 0:
		var s = ls.sim
		for pid in s.players.size():
			var pl = s.players[pid]
			print("GATE pl u=%d pid=%d tick=%d name=%s civ=%s pop=%d stock=%d buildings=%d" % [ls.turn - 1, pid, s.tick,
				String(pl.name), String(pl.civ), pl.colony.population(), pl.colony.stock_total(), pl.colony.buildings.size()])

func _sample_mine(when: String) -> void:
	var s = ses.ls.sim
	if s == null or my_pid < 0 or my_pid >= s.players.size():
		return
	var pl = s.players[my_pid]
	print("GATE mine (%s) turn=%d pid=%d name=%s civ=%s pop=%d stock=%d buildings=%d" % [when, ses.ls.turn, my_pid,
		String(pl.name), String(pl.civ), pl.colony.population(), pl.colony.stock_total(), pl.colony.buildings.size()])

func _report() -> void:
	var ls = ses.ls
	print("GATE end role=%s pid=%d turn=%d first_turn=%d played=%d tick=%d players=%d checkpoints=%d desyncs=%d cmds=%s ms=%d stopped='%s'" % [
		role, my_pid, ls.turn, first_turn, int(ls.turn) - first_turn, ls.sim.tick if ls.sim != null else -1,
		ls.sim.players.size() if ls.sim != null else -1, cps, desyncs, JSON.stringify(ls.ran_cmds),
		Time.get_ticks_msec() - t_start, ls.stopped])

func _finish(why: String) -> void:
	if done:
		return
	done = true
	print("GATE finish role=%s (%s)" % [role, why])
	var ok_end := false
	match role:
		"a": ok_end = why == "dropped after the link"
		"b": ok_end = ended_why.contains("server was stopped")
		"c": ok_end = stop_asked and ended_why.contains("server was stopped")
	if not ok_end:
		fails.append("ended wrong: " + why)
	if ses != null and not (role == "a" and why == "dropped after the link"):
		_report()
	if first_turn < 0:
		fails.append("never attached")
	elif role != "c" and int(ses.ls.turn) - first_turn < phase:
		fails.append("played only %d turns (wanted %d+)" % [int(ses.ls.turn) - first_turn, phase])
	if desyncs > 0:
		fails.append("%d desyncs" % desyncs)
	print("GATE proof role=%s %s%s" % [role, "ok" if fails.is_empty() else "BAD", "" if fails.is_empty() else " (" + "; ".join(PackedStringArray(fails)) + ")"])
	if ses != null:
		ses.close()
	quit(0 if fails.is_empty() else 1)
