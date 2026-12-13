extends SceneTree
## Lane v021-mp-lag: input-to-visible-move latency (and a desync soak) in a real two-instance game: a host and a guest
## over a localhost WebSocket, turns paced in real time like the game, 60 frames a second, the network round trip set
## by tools/qa/mplag_proxy.py (the guest connects through it). tools/qa/cloud_mplag.sh runs it. No UI is clicked: the
## sessions are driven from code (tools/lockstep_duo.gd style), so the New World page does not matter here.
## --mode=probe: each side presses "move" from rest about every 1.5 s (alternating directions), lets go once the move
##   shows, and logs per press: sim_ms = until my hero's drawn position (main.gd's interpolation of the agreed world)
##   moves 1 px; vis_ms = until the position actually drawn for my hero moves 1 px (the agreed one plus the own-hero
##   prediction offset of game/hero_predict.gd when that file exists; without it vis_ms = sim_ms).
## --mode=soak: both sides run the scripted lockstep bot (walking, building, workers, roads, speed, pause) plus random
##   walking until --secs; both stop acting 6 s before the end so every sent command has run; logs every hash
##   checkpoint, every input-delay change, PLAYER commands sent and run per slot, desyncs, resyncs, stalls.
## Lines: "MPLAG press ...", "MPLAG cp u=.. h=..", "MPLAG dl u=.. d=..", "MPLAG result ...", "MPLAG soak ...".
## godot --headless --path . -s tools/qa/mplag_probe.gd -- --role=host|client [--port=41760 --url=ws://127.0.0.1:41761
##   --out=mplag_out --secs=45 --mode=probe|soak --tag=rtt60 --seed=4242]

const Defs = preload("res://sim/defs.gd")
const Session = preload("res://net/session.gd")
const Commands = preload("res://sim/commands.gd")
const MeView = preload("res://game/me_view.gd")
const Bot = preload("res://tests/lockstep_bot.gd")
const TB = preload("res://tests/test_balance.gd")
const Lockstep = preload("res://net/lockstep.gd")
const PRED_PATH := "res://game/hero_predict.gd"
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX
const DIRS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const QUIET_MS := 6000              # soak: no new commands in the last 6 s (everything sent has run by the end)

var role := "host"
var port := 41760
var url := ""
var out := "mplag_out"
var secs := 45
var mode := "probe"
var tag := ""
var seed_v := 4242
var ses
var player
var bot
var pred = null
var t0 := 0
var wall_ms := 0
var done := false
var pid := -1
var start_at := -1                  # Time.get_ticks_msec() when measuring/acting starts (-1 = not yet)
var end_at := -1
# probe
var phase := "idle"
var di := 0
var press_us := 0
var start_drawn := Vector2.ZERO
var start_vis := Vector2.ZERO
var sim_ms := -1.0
var vis_ms := -1.0
var next_at := 0
var hold_until := 0
var stop_at := 0
var still_ms := 0
var sims: Array = []
var viss: Array = []
var blocked := 0
var drawn := Vector2.ZERO
var vis := Vector2.ZERO
var last_us := 0
# smoothness (probe): drawn speed along the press while holding (px/s), backward frames, the drawn stop overshoot (px)
var last_dt := 0.0
var last_vis := Vector2.ZERO
var last_drawn := Vector2.ZERO
var vis_v: Array = []
var drawn_v: Array = []
var vis_back := 0
var drawn_back := 0
var stop_prog_max := 0.0
var over_ok := false              # this stop followed a normal hold (not a blocked press)
var overs: Array = []
# soak
var sent_play := 0                  # PLAYER-scope commands I made (they must all run: ran_cmds[my slot])
var cps := 0
var desyncs := 0
var resyncs := 0
var dl_changes := 0
var dl_min := 999
var dl_max := 0
var last_dl := -1
var acted_turn := -1
var stall_max := 0
var stalls_1s := 0
var max_frame_ms := 0.0
var rng := RandomNumberGenerator.new()

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			match kv[0]:
				"role": role = kv[1]
				"port": port = int(kv[1])
				"url": url = kv[1]
				"out": out = kv[1]
				"secs": secs = int(kv[1])
				"mode": mode = kv[1]
				"tag": tag = kv[1]
				"seed": seed_v = int(kv[1])
	if url == "":
		url = "ws://127.0.0.1:%d" % port
	rng.seed = 77 if role == "host" else 99
	Engine.max_fps = 60
	DirAccess.make_dir_recursive_absolute(out)
	t0 = Time.get_ticks_msec()
	wall_ms = (secs + 150) * 1000
	if ResourceLoader.exists(PRED_PATH):
		pred = load(PRED_PATH).new()
	if role == "host":
		player = TB.Player.new(seed_v, Defs.Difficulty.CHILL)
		ses = _session("mplag-host-key-0123456789abcdef")
		ses.mp_path = out + "/mp.json"
		ses.world_request.connect(func(rpid: int, cmd: Dictionary): ses.grant(cmd, rpid))
		var err: String = ses.start_host(player.s, "Owen", port)
		if err != "":
			print("MPLAG error: " + err)
			quit(2)
			return
		pid = 0
		_wrap_out(player.s)
		var f := FileAccess.open(out + "/code.txt", FileAccess.WRITE)
		f.store_string(ses.code)
		f.close()
		print("MPLAG host up: port %d tag %s mode %s secs %d predict %s paused %s present %s" % [port, tag, mode, secs,
			str(pred != null), str(player.s.paused), str(MeView.present(player.s, 0))])
	else:
		var code := ""
		while code == "" and Time.get_ticks_msec() - t0 < 120000:
			if FileAccess.file_exists(out + "/code.txt"):
				code = FileAccess.get_file_as_string(out + "/code.txt").strip_edges()
			else:
				OS.delay_msec(100)
		ses = _session("mplag-guest-key-0123456789abcdef")
		var err: String = ses.start_join(url, code, "Sam")
		print("MPLAG client joining %s via %s: %s" % [code, url, err if err != "" else "ok"])
	last_us = Time.get_ticks_usec()

func _session(key: String):
	var s = Session.new()
	s.drive = false
	s.key_override = key
	s.log_lines = false
	s.ls.checkpoint.connect(func(u, tk, h):
		cps += 1
		print("MPLAG cp u=%d tick=%d h=%d" % [u, tk, h]))
	s.ls.desynced.connect(func(info):
		desyncs += 1
		print("MPLAG desync %s" % JSON.stringify(info)))
	s.ls.resynced.connect(func(info):
		resyncs += 1
		print("MPLAG resynced %s" % JSON.stringify(info)))
	s.attached.connect(_on_attached)
	root.add_child(s)
	return s

func _on_attached(sim, first: bool) -> void:
	if role == "client":
		pid = ses.my_pid
		print("MPLAG joined pid %d slot %d turn %d first %s" % [pid, ses.ls.me, ses.ls.turn, str(first)])
	_wrap_out(sim)

## Count the PLAYER commands I make on their way into the lockstep (soak: every one must run).
func _wrap_out(sim) -> void:
	var inner: Callable = sim.net_out
	if inner.is_null():
		return
	sim.net_out = func(cmd: Dictionary):
		if Commands.scope_of(String(cmd.get("type", ""))) == Commands.PLAYER:
			sent_play += 1
		inner.call(cmd)

func _sim():
	return ses.ls.sim if ses != null else null

func _ready_to_act() -> bool:
	var s = _sim()
	if s == null or pid < 0 or pid >= s.players.size() or not MeView.present(s, pid):
		return false
	if role == "host":
		return ses.ls.roster.size() >= 2 and _guest_present()
	return true

func _guest_present() -> bool:
	var s = _sim()
	for slot in ses.ls.roster:
		var p: int = ses.ls.pid_of_slot(slot)
		if p > 0 and p < s.players.size() and bool(s.players[p].present):
			return true
	return false

func _process(_delta: float) -> bool:
	if done:
		return true
	var now := Time.get_ticks_msec()
	var us := Time.get_ticks_usec()
	var dt := (us - last_us) / 1000000.0
	last_us = us
	if start_at >= 0:
		max_frame_ms = maxf(max_frame_ms, dt * 1000.0)
	if now - t0 > wall_ms:
		_finish("wall-clock limit")
		return true
	if start_at < 0 and _ready_to_act():
		start_at = now + 2500        # settle (the join snapshot, the first pings, the first delay picks)
		end_at = start_at + secs * 1000
		print("MPLAG start in 2.5 s: turn %d tick %d" % [ses.ls.turn, _sim().tick])
	var acting := start_at >= 0 and now >= start_at and now < end_at - (QUIET_MS if mode == "soak" else 0)
	if acting:
		if mode == "probe":
			_probe_before(now)
		else:
			_soak_act(now)
	ses.tick(dt)
	_after_tick(now, dt)
	var st: int = ses.ls.stall_ms()
	if st > stall_max and start_at >= 0 and now >= start_at:
		stall_max = st
	if start_at >= 0 and now >= end_at:
		_finish("done")
	if ses.ls.stopped != "" and not done:
		_finish("stopped: " + ses.ls.stopped)
	return done

func _drawn_pos(s, alpha: float) -> Vector2:
	var hx := MeView.hero_x(s, pid)
	var px := MeView.prev_x(s, pid)
	var rx := float(hx) - float(Defs.wrap_delta_sub(hx, px)) * (1.0 - alpha)
	var ry := lerpf(float(MeView.prev_y(s, pid)), float(MeView.hero_y(s, pid)), alpha)
	return Vector2(rx / SUB_PER_PX, ry / SUB_PER_PX)

func _after_tick(now: int, dt: float) -> void:
	var s = _sim()
	if s == null or pid < 0 or pid >= s.players.size():
		return
	var d = ses.ls.get("delay")
	var dl := int(d) if d != null else Lockstep.INPUT_DELAY
	if dl != last_dl:
		if last_dl >= 0:
			dl_changes += 1
		last_dl = dl
		dl_min = mini(dl_min, dl)
		dl_max = maxi(dl_max, dl)
		print("MPLAG dl u=%d d=%d t=%d" % [ses.ls.turn, dl, now - t0])
	last_dt = dt
	last_drawn = drawn
	last_vis = vis
	drawn = _drawn_pos(s, ses.alpha)
	vis = drawn
	if pred != null:
		vis = drawn + pred.offset(s, ses.ls, pid, ses.alpha, dt, float(SUB_PER_PX))
	if mode == "probe":
		_probe_after(now)

# --- probe ---------------------------------------------------------------------------------------------------------

func _probe_before(now: int) -> void:
	var s = _sim()
	if phase != "idle" or now < next_at or MeView.hero_down(s, pid) != 0 or s.paused:
		return
	var d: Vector2i = DIRS[di]
	start_drawn = drawn
	start_vis = vis
	press_us = Time.get_ticks_usec()
	sim_ms = -1.0
	vis_ms = -1.0
	s.enqueue(Commands.move(s.tick, d.x, d.y))
	phase = "pressed"

func _probe_after(now: int) -> void:
	var s = _sim()
	var el := (Time.get_ticks_usec() - press_us) / 1000.0
	match phase:
		"pressed":
			if vis_ms < 0.0 and vis.distance_to(start_vis) >= 1.0:
				vis_ms = el
			if sim_ms < 0.0 and drawn.distance_to(start_drawn) >= 1.0:
				sim_ms = el
			if sim_ms >= 0.0 and vis_ms >= 0.0:
				sims.append(sim_ms)
				viss.append(vis_ms)
				print("MPLAG press role=%s n=%d dir=%s sim_ms=%.0f vis_ms=%.0f d=%d ping=%d buf=%d" % [role, sims.size(),
					str(DIRS[di]), sim_ms, vis_ms, last_dl, _ping(), ses.ls.buffered()])
				phase = "holding"
				hold_until = now + 250
			elif el > 3000.0:
				blocked += 1
				over_ok = false
				print("MPLAG blocked role=%s dir=%s sim_ms=%.0f vis_ms=%.0f" % [role, str(DIRS[di]), sim_ms, vis_ms])
				_release(s, now)
				di = (di + 2) % 4          # try the other axis
		"holding":
			var dirv := Vector2(DIRS[di])
			if last_dt > 0.0005:
				var vv := (vis - last_vis).dot(dirv)
				var dv := (drawn - last_drawn).dot(dirv)
				vis_v.append(vv / last_dt)
				drawn_v.append(dv / last_dt)
				if vv < -0.5:
					vis_back += 1
				if dv < -0.5:
					drawn_back += 1
			if now >= hold_until:
				stop_prog_max = (vis - start_vis).dot(dirv)
				over_ok = true
				_release(s, now)
				di = di ^ 1                # back the other way next time (stays near home)
		"stopping":
			if over_ok:
				stop_prog_max = maxf(stop_prog_max, (vis - start_vis).dot(Vector2(DIRS[di ^ 1])))
			var moving: bool = MeView.hero_x(s, pid) != MeView.prev_x(s, pid) or MeView.hero_y(s, pid) != MeView.prev_y(s, pid)
			if moving:
				still_ms = now
			if (now - still_ms > 300 and now - stop_at > 300) or now - stop_at > 3000:
				if over_ok:
					overs.append(stop_prog_max - (vis - start_vis).dot(Vector2(DIRS[di ^ 1])))
				phase = "idle"
				next_at = now + 300 + rng.randi_range(0, 500)

func _release(s, now: int) -> void:
	s.enqueue(Commands.move(s.tick, 0, 0))
	phase = "stopping"
	stop_at = now
	still_ms = now

func _ping() -> int:
	if role == "client":
		return int(ses.my_ping)
	for slot in ses.ls.roster:
		var p: int = ses.ls.pid_of_slot(slot)
		if p > 0:
			return int(ses.ping_of(p))
	return -1

# --- soak ----------------------------------------------------------------------------------------------------------

func _soak_act(now: int) -> void:
	var s = _sim()
	if s == null or ses.ls.turn == acted_turn:
		return
	acted_turn = ses.ls.turn
	if bot == null:
		bot = Bot.new(0 if role == "host" else 1, pid)
	bot.act(s, ses.ls.turn)
	if rng.randi_range(0, 45) == 0:            # and walk somewhere now and then, like a person (about every 1.5 s)
		var d: Vector2i = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, -1),
			Vector2i(0, 0)][rng.randi_range(0, 5)]
		s.enqueue(Commands.move(s.tick, d.x, d.y, ["walk", "sprint", "sneak"][rng.randi_range(0, 2)]))

# --- end -----------------------------------------------------------------------------------------------------------

static func _pct(a: Array, p: float) -> float:
	if a.is_empty():
		return -1.0
	var b := a.duplicate()
	b.sort()
	return float(b[clampi(int(round(p * (b.size() - 1))), 0, b.size() - 1)])

static func _mean(a: Array) -> float:
	if a.is_empty():
		return -1.0
	var t := 0.0
	for v in a:
		t += float(v)
	return t / a.size()

func _finish(why: String) -> void:
	if done:
		return
	done = true
	var ls = ses.ls
	if mode == "probe":
		print("MPLAG result tag=%s role=%s n=%d sim_med=%.0f sim_mean=%.0f sim_p90=%.0f vis_med=%.0f vis_mean=%.0f vis_p90=%.0f blocked=%d d_end=%d d_min=%d d_max=%d ping=%d stall_max=%d frame_max=%.0f why=%s" % [
			tag, role, sims.size(), _pct(sims, 0.5), _mean(sims), _pct(sims, 0.9), _pct(viss, 0.5), _mean(viss),
			_pct(viss, 0.9), blocked, last_dl, dl_min, dl_max, _ping(), stall_max, max_frame_ms, why])
		print("MPLAG smooth tag=%s role=%s frames=%d vis_v_p10=%.0f vis_v_med=%.0f vis_v_p90=%.0f vis_back=%d drawn_v_p10=%.0f drawn_v_med=%.0f drawn_v_p90=%.0f drawn_back=%d stop_over_med=%.1f stop_over_max=%.1f" % [
			tag, role, vis_v.size(), _pct(vis_v, 0.1), _pct(vis_v, 0.5), _pct(vis_v, 0.9), vis_back, _pct(drawn_v, 0.1),
			_pct(drawn_v, 0.5), _pct(drawn_v, 0.9), drawn_back, _pct(overs, 0.5), _pct(overs, 1.0)])
	else:
		var ran: Array = []
		for slot in ls.ran_cmds:
			ran.append("%d:%d" % [int(slot), int(ls.ran_cmds[slot])])
		print("MPLAG soak tag=%s role=%s slot=%d pid=%d turns=%d tick=%d cps=%d desyncs=%d resyncs=%d dl_changes=%d d_min=%d d_max=%d sent_play=%d ran=%s stall_max=%d frame_max=%.0f ping=%d why=%s" % [
			tag, role, ls.me, pid, ls.turn, ls.sim.tick if ls.sim != null else -1, cps, desyncs, resyncs, dl_changes,
			dl_min, dl_max, sent_play, ",".join(ran), stall_max, max_frame_ms, _ping(), why])
	quit(0)
