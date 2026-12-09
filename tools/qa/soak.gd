extends SceneTree
## QA night Q5 soak (+ the families / civs / trade / hauling / economy parts of Q3, measured over game days). Report-only:
## it reads the game, never changes game code.
##
##   Sim only (headless, as fast as it steps):
##     <godot> --headless --path . -s tools/qa/soak.gd -- --mode=sim --seed=7 --days=10 [--sandbox=1] [--out=qa_out/soak]
##   Full game (main.tscn: layers, HUD, UI code all live), under xvfb + opengl3 or --headless:
##     <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/soak.gd -- --mode=game --seed=7 --days=10 --tpf=60
##   Cloud: tools/qa/cloud_soak.sh (env SEEDS, DAYS, MODE=sim|game|both, SANDBOX=1).
##
## Worlds: survival Chill on --seed, governed by the stage 3 pacing lane's scripted player (tests/test_stage3_pacing.gd
## S3Player = test_balance.gd's Player + stage 3), whose commands go straight to the sim. Once the player's whole PLAN is
## placed and no site is open, a light KEEPER (--keeper=1) adds one house a day while free beds < 2 (and pop < --popcap)
## and a farm when meals per head fall under 6 (staffed), so families can grow past the PLAN's two houses. With
## --sandbox=1 the world is the sandbox Developed town (Sandbox.setup_new(sim, "town", instant), as main._on_new_world does),
## no player.
## Game mode creates the world "QA sys soak s<seed>" the way the title's Create New World does (world_store.create_world + main._on_new_world),
## sets 3x with main.change_speed, then each frame steps the sim --tpf extra ticks itself (the player thinks / steers
## per tick like in sim mode); main's own clock still steps its 3x on top. Once a game day (--tour=1) it opens and closes
## every menu-bar screen and the map while the sim runs, and saves the world (main.save_world, timed, file size).
##
## Output (in --out, file stem <world>_<mode>): .csv one row per game day, .json {cfg, rows, summary, errors}, and log
## lines "SOAK row ...", "SOAK ERR ..." (error groups), "SOAK END ..." (one line summary). A Logger counts every engine /
## script ERROR, SCRIPT ERROR and WARNING, grouped by kind + message (digits folded) + source, with the first game minute.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Colony = preload("res://sim/colony.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Hazards = preload("res://sim/hazards.gd")
const Automation = preload("res://sim/automation.gd")
const Families = preload("res://sim/families.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const S3P = preload("res://tests/test_stage3_pacing.gd")
const TB = preload("res://tests/test_balance.gd")
const DAY := Defs.DAY_TICKS
const TPM := 1800                      # ticks per game minute
const PLAYER_DEST := -1                # civ_life PLAYER: a migrant group's destination = your colony

class ErrLog extends Logger:
	var mx := Mutex.new()
	var groups := {}                   # key -> {kind, msg, at, script_at, n, first_tick, first_real_s}
	var counts := {"ERROR": 0, "SCRIPT ERROR": 0, "WARNING": 0}
	var cur_tick := -1                 # set by the main thread; -1 = before the world exists
	var t0 := Time.get_ticks_msec()
	var _re := RegEx.create_from_string("[0-9]+")

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
		var kind := "ERROR"
		if error_type == ERROR_TYPE_WARNING:
			kind = "WARNING"
		elif error_type == ERROR_TYPE_SCRIPT:
			kind = "SCRIPT ERROR"
		var msg := (rationale if rationale != "" else code).strip_edges().left(300)
		var at := "%s (%s:%d)" % [function, file, line]
		var sat := ""
		for bt in script_backtraces:
			if bt != null and bt.get_frame_count() > 0:
				sat = "%s (%s:%d)" % [bt.get_frame_function(0), bt.get_frame_file(0), bt.get_frame_line(0)]
				break
		var key := "%s|%s|%s|%s" % [kind, _re.sub(msg, "#", true), at, sat]
		mx.lock()
		counts[kind] = int(counts.get(kind, 0)) + 1
		if not groups.has(key) and groups.size() < 400:
			groups[key] = {"kind": kind, "msg": msg, "at": at, "script_at": sat, "n": 0, "first_tick": cur_tick,
				"first_real_s": (Time.get_ticks_msec() - t0) / 1000.0}
		if groups.has(key):
			groups[key].n += 1
		mx.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass

	func sorted() -> Array:
		mx.lock()
		var out: Array = groups.values().duplicate(true)
		mx.unlock()
		out.sort_custom(func(a, b): return int(a.n) > int(b.n))
		return out

var cfg := {"mode": "sim", "seed": 7, "days": 10, "sandbox": 0, "tpf": 60, "out": "qa_out/soak", "tour": 1, "keeper": 1,
	"popcap": 60, "real": 40.0, "save": 1, "prof": 0, "dawn": 0, "dwin": 0, "snap": 0, "tdiag": 0}
var worst_ticks: Array = []            # --prof=1: the 6 slowest steps with Sim.prof / Colony.prof and what was due
var civ_news: Array = []               # civ life events that matter (famine, collapse, migrants...), with text
var _news_tick := -1
var group_dest := {}                   # migrant groups seen on the road, by destination ("player" or civ id)
var _groups_seen := {}
var civ_table_start: Array = []
var civ_table_end: Array = []

## Per civ: tech, people, alive, road tiles capital -> crate (trade.dist_of), in trade reach, met, Chebyshev tiles
## capital -> landing crate (x wraps).
func _civ_table(s) -> Array:
	var out: Array = []
	if s.civs == null or s.civs.life == null:
		return out
	var home: Vector2i = s.colony.home
	for id in s.civs.life.ids:
		var cs = s.civs.life.civ[id]
		var dx := absi(int(cs.x) - home.x)
		dx = mini(dx, Defs.WORLD_W - dx)
		var cheb := maxi(dx, absi(int(cs.y) - home.y))
		var tr = s.trade
		out.append("civ%d tech=%d pop=%d alive=%d cheb=%d road=%d reach=%d met=%d" % [int(id), int(cs.tech), s.civs.life.pop_of(id),
			int(bool(cs.alive)), cheb, tr.dist_of(id) if tr != null else -1, int(tr.in_reach(id)) if tr != null else -1,
			int(tr.is_met(id)) if tr != null else -1])
	return out
var errlog: ErrLog
var world := ""                        # "s7" / "sb7"
var rows: Array = []
var main = null
var p = null                           # S3Player (survival) or null (sandbox)
var t_real0 := 0
# per-run trackers
var start_tick := 0
var deaths_cause := {}                 # cause -> n (from "A colonist died (<cause>). N left." events)
var deaths_seen := 0                   # deaths whose event we parsed
var deaths_total := 0                  # ids that vanished (any cause)
var ids_prev := {}                     # agent id -> life stage at the last row
var grew_up := 0
var aged := 0
var oldest_days := 0
var hero_downs := 0
var _was_down := false
var offered := 0                       # people in migrant groups that reached your colony (accepted + refused)
var _mig_pending := {}                 # "from:arrive" -> people, groups now walking to you
var deals_seen_tick := -1
var deals_n := 0
var deals_cents := 0
var deals_coin := 0
var keeper_built := {"house": 0, "farm": 0}
var _keeper_farms := {}                # [x, y] key -> true (placed by the keeper; staffed when done)
var paused_fixes := 0
var tour_opened := {}                  # slot -> times opened
var save_ms_max := 0.0
var save_bytes := 0
var events_max := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			var k: String = kv[0]
			if cfg.has(k):
				cfg[k] = type_convert(kv[1], typeof(cfg[k])) if typeof(cfg[k]) != TYPE_STRING else kv[1]
	world = ("sb%d" if int(cfg.sandbox) == 1 else "s%d") % int(cfg.seed)
	DirAccess.make_dir_recursive_absolute(String(cfg.out))
	errlog = ErrLog.new()
	OS.add_logger(errlog)
	Colony.prof_on = int(cfg.prof) == 1
	Sim.prof_on = int(cfg.prof) == 1
	if int(cfg.tdiag) == 1:
		var tr_script = load("res://sim/trade.gd")   # untyped: main's trade.gd has no ap_diag (A/B base side)
		tr_script.ap_diag = true
	t_real0 = Time.get_ticks_msec()
	print("SOAK start world=%s cfg=%s display=%s adapter=%s" % [world, cfg, DisplayServer.get_name(),
		RenderingServer.get_video_adapter_name()])
	_run.call_deferred()

func _run() -> void:
	if String(cfg.mode) == "game":
		await _run_game()
	else:
		_run_sim()
	_finish()

# --- Worlds ------------------------------------------------------------------------------------------------------

func _new_sandbox_sim():
	var s = Sim.new()
	s.new_game(int(cfg.seed) & 0x7fffffff)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	var t0 := Time.get_ticks_usec()
	Sandbox.setup_new(s, "town", true)
	print("SOAK sandbox town built in %.1f ms (%d buildings, %d colonists)" % [(Time.get_ticks_usec() - t0) / 1000.0,
		s.colony.buildings.size(), s.colony.population()])
	return s

func _new_player() -> void:
	p = S3P.S3Player.new(int(cfg.seed), Defs.Difficulty.CHILL)
	Colony.prof_on = int(cfg.prof) == 1  # the balance player's profilers: only with --prof=1 (worst-tick breakdown)
	Sim.prof_on = int(cfg.prof) == 1

func _bind(s) -> void:
	if p != null and p.s != s:
		p.s = s
		p._pop = s.colony.population()
		p.path = null
		p.dir = Vector2i.ZERO
		p.gathering = false
		p.target = Vector2i(-1, -1)
		p.reach_tick = -(1 << 40)

# --- Sim mode --------------------------------------------------------------------------------------------------------

func _run_sim() -> void:
	var s
	if int(cfg.sandbox) == 1:
		s = _new_sandbox_sim()
	else:
		_new_player()
		s = p.s
	_begin(s)
	_row(s, 0, PackedInt32Array(), 0, {})
	for d in int(cfg.days):
		var us := PackedInt32Array()
		us.resize(DAY)
		var pl_us := 0
		for i in DAY:
			var r := _step_once(s)
			us[i] = r[0]
			pl_us += r[1]
			_events(s)
		_daily(s)
		_row(s, d + 1, us, pl_us, {})
		if _real_s() > float(cfg.real) * 60.0:
			print("SOAK stop: real-time cap %.0f min after day %d" % [float(cfg.real), d + 1])
			break
	end_hash = s.state_hash()   # lane dawn: the same seed must end in the same state (lockstep)

## --prof=1 (qanight-sys): every tick over 5 / 10 / 20 ms is counted; for those over 10 ms the biggest part of
## Sim.prof (colony.step split by Colony.prof) is tallied, plus pathfinding / chunk generation / what was due, and pop.
const SIM_PARTS := ["commands", "creatures.refresh", "hero", "clock+weather", "creatures.step", "colony.step", "rest"]
const COL_PARTS := ["colony.1s_block", "colony.tick_s3", "colony.agents"]
var slow := {"over5": 0, "over10": 0, "over20": 0, "part10": {}, "due10": {}, "pf_heavy10": 0, "chunks10": 0,
	"by_day10": {}, "pop10": {}}
## lane tradeperf: every tick over 10 ms, one entry each (us, day, day_time, part, due, pf, ap = a caravan's approach
## leg started this tick), and the ticks on which a caravan's approach ran (trade.gd _approach: its route search).
var slow_list: Array = []
var ap_ticks: Array = []               # [us, day, day_time]
var _ap_now := false
var warm_dts: Array = []               # ticks that are a multiple of 15 with a caravan <= 900 ticks from its approach (the
                                       # lane's warm ticks; the same ticks on main for comparison): us
var _last_sim = null

func _tally_slow(s, dt: int, pfd: Dictionary, flags: String) -> void:
	if dt <= 5000:
		return
	slow.over5 += 1
	if dt <= 10000:
		return
	slow.over10 += 1
	if dt > 20000:
		slow.over20 += 1
	var bi := 0
	for i in Sim.prof.size():
		if Sim.prof[i] > Sim.prof[bi]:
			bi = i
	var part: String = SIM_PARTS[bi] if bi < SIM_PARTS.size() else str(bi)
	if part == "colony.step":
		var ci := 0
		for i in mini(3, Colony.prof.size()):
			if Colony.prof[i] > Colony.prof[ci]:
				ci = i
		part = COL_PARTS[ci]
	slow.part10[part] = int(slow.part10.get(part, 0)) + 1
	var dkey := flags.replace("econ_slot=", "e").left(24) if flags != "" else "-"
	dkey = dkey.substr(0, dkey.find(" e")) if dkey.find(" e") > 0 else dkey
	slow.due10[dkey] = int(slow.due10.get(dkey, 0)) + 1
	if int(pfd.get("pf_us", 0)) * 2 > dt:
		slow.pf_heavy10 += 1
	if int(pfd.get("chunks_gen", 0)) > 0:
		slow.chunks10 += 1
	var dd := str((s.tick - 1 - start_tick) / DAY)
	slow.by_day10[dd] = int(slow.by_day10.get(dd, 0)) + 1
	slow_list.append({"us": dt, "day": (s.tick - 1 - start_tick) / DAY, "dt": (s.tick - 1) % DAY, "part": part,
		"due": flags.substr(0, flags.find(" econ")), "pf": pfd, "ap": int(_ap_now), "pop": s.colony.population()})
	var pk := str(s.colony.population() / 10 * 10)
	slow.pop10[pk] = int(slow.pop10.get(pk, 0)) + 1

## --dawn=1 (qanight-sys, S-7): on the last night tick of every 3rd day (pop >= 15) a clone of the sim (save -> load)
## wakes every sheltering colonist by hand the way Colony._tick_agent does when night_call drops (_release, then
## _think), timing each one. The clone's derived caches start cold, so first every gather building's reach is warmed
## (timed separately as warm_ms). Then the real dawn tick runs as usual (its time is the next tick's dt).
const SaveSystem = preload("res://sim/save_system.gd")
var dawns: Array = []
var _dawn_pending := false
var _dawn_json := ""
var _skip_until := -1

func _dawn_probe(s, json: String) -> void:
	var k = Sim.new()
	if SaveSystem.from_json(json, k) != "":
		return
	var c = k.colony
	var w0 := Time.get_ticks_usec()
	var rl0 := Pathfind.relabels
	var rc0 := Pathfind.reach_calls
	for b in c.buildings:
		if b.done and Defs.bdef(b.kind).has("radius") and Defs.bdef(b.kind).has("gather"):
			c._gather_reach(b.kind, b.x, b.y)
	var warm := Time.get_ticks_usec() - w0
	var warm_rl := Pathfind.relabels - rl0
	var warm_rc := Pathfind.reach_calls - rc0
	c.night_call = false
	c._paths_left = Colony.PATHS_PER_TICK
	var per: Array = []
	var by := {}
	var total := 0
	for a in c.agents.duplicate():
		if String(a.task.get("k", "")) != "shelter":
			continue
		var pf := [Pathfind.calls, Pathfind.reach_calls, Pathfind.relabels, Pathfind.usec_total]
		var u := Time.get_ticks_usec()
		c._release(a)
		a.wait = 0
		if String(a.task.get("k", "")) == "shelter":
			a.task = {}
		if a.path.is_empty() and a.task.is_empty():
			c._think(a)
		var dt := Time.get_ticks_usec() - u
		total += dt
		var bk := ""
		if int(a.b) != 0 and c.building(int(a.b)) != null:
			bk = String(c.building(int(a.b)).kind)
		var key := "%s:%s" % [bk if bk != "" else ("child" if int(a.get("ls", 0)) == 1 else "idle"),
			String(a.task.get("k", "-")) if a.task is Dictionary else "-"]
		if not by.has(key):
			by[key] = [0, 0]
		by[key][0] += 1
		by[key][1] += dt
		per.append({"id": int(a.id), "us": dt, "key": key, "pf": Pathfind.calls - int(pf[0]),
			"reach": Pathfind.reach_calls - int(pf[1]), "relabel": Pathfind.relabels - int(pf[2]),
			"pf_us": Pathfind.usec_total - int(pf[3])})
	per.sort_custom(func(x, y): return int(x.us) > int(y.us))
	var r := {"day": (s.tick - 1 - start_tick) / DAY, "tick": s.tick - 1, "pop": s.colony.population(),
		"buildings": c.buildings.size(), "warm_ms": snappedf(warm / 1000.0, 0.01), "warm_relabels": warm_rl,
		"warm_reach": warm_rc, "woke": per.size(), "think_ms": snappedf(total / 1000.0, 0.01), "by": by,
		"top": per.slice(0, 6)}
	r["idle_split"] = _idle_split(c)
	dawns.append(r)
	print("SOAK dawn %s" % JSON.stringify(r))

## --dwin=N (lane dawn): the N ticks from each dawn (the step where the shelter call drops with day_time < N) are
## timed: per dawn {day, pop, release tick us, window max / sum us, last tick a colonist still held its shelter task
## (wake delay, ticks)}, and every window tick at pop >= 40 goes into one list for p50 / p99 / max.
## --snap=P: the last night tick of every 3rd day with pop >= P writes the save (SaveSystem.to_json) to
## <out>/snap_<world>_d<day>.json (lane dawn: load it in tools/dawn_probe.gd to time one dawn tick by hand).
var dwins: Array = []
var end_hash := 0
var _dw: Dictionary = {}
var _dw_late := PackedInt32Array()     # window ticks, pop >= 40
var _dw_rel_late := PackedInt32Array() # release ticks only, pop >= 40

func _dawn_window(s, call0: bool, dt: int) -> void:
	var c = s.colony
	if call0 and not c.night_call and int(s.day_time) < int(cfg.dwin):
		if not _dw.is_empty():
			dwins.append(_dw)
		_dw = {"day": (s.tick - 1 - start_tick) / DAY, "tick": s.tick - 1, "pop": c.population(), "rel_us": dt,
			"max_us": dt, "sum_us": dt, "n": 1, "wake_delay": 0}
		_dw_pos = {}
		_dw_moved = []
		for a in c.agents:
			if not a.down:
				_dw_pos[int(a.id)] = Vector2i(int(a.x), int(a.y))
		if c.population() >= 40:
			_dw_rel_late.append(dt)
			_dw_late.append(dt)
		_dw_held(s)
		return
	if _dw.is_empty() or s.tick - 1 - int(_dw.tick) >= int(cfg.dwin):
		return
	_dw.max_us = maxi(int(_dw.max_us), dt)
	_dw.sum_us = int(_dw.sum_us) + dt
	_dw.n = int(_dw.n) + 1
	if int(_dw.pop) >= 40:
		_dw_late.append(dt)
	_dw_held(s)

## wake_delay: ticks after the dawn tick that a colonist still held its shelter task; moved: per colonist the tick
## offset of its first step after dawn (summarised p50 / p90 / max in the per-dawn record at the window's end;
## base and lane games differ after the first dawn the idle budget changed, so compare p50s, not single colonists).
var _dw_pos := {}
var _dw_moved: Array = []

func _dw_held(s) -> void:
	var c = s.colony
	if c.night_call:
		return
	var off: int = s.tick - 1 - int(_dw.tick)
	for a in c.agents:
		if a.down:
			continue
		if String(a.task.get("k", "")) == "shelter":
			_dw.wake_delay = off + 1
		var id := int(a.id)
		if _dw_pos.has(id) and Vector2i(int(a.x), int(a.y)) != _dw_pos[id]:
			_dw_pos.erase(id)
			_dw_moved.append(off)
	if off + 1 >= int(cfg.dwin):
		_dw_moved.sort()
		var m: Array = _dw_moved
		_dw["moved"] = m.size()
		_dw["unmoved"] = _dw_pos.size()
		_dw["moved_p50"] = m[m.size() / 2] if not m.is_empty() else -1
		_dw["moved_p90"] = m[mini(m.size() - 1, m.size() * 9 / 10)] if not m.is_empty() else -1
		_dw["moved_max"] = m.back() if not m.is_empty() else -1

static func _pct(v: PackedInt32Array, q: float) -> int:
	if v.is_empty():
		return 0
	var w := v.duplicate()
	w.sort()
	return w[mini(w.size() - 1, int(floor(q * (w.size() - 1) + 0.5)))]

func _dwin_summary() -> Dictionary:
	if not _dw.is_empty():
		dwins.append(_dw)
		_dw = {}
	var wd := 0
	var mp50 := PackedInt32Array()
	var mp90 := PackedInt32Array()
	for d in dwins:
		wd = maxi(wd, int(d.wake_delay))
		if int(d.get("moved", 0)) > 0:
			mp50.append(int(d.moved_p50))
			mp90.append(int(d.moved_p90))
	return {"windows": dwins.size(), "late_windows": _dw_rel_late.size(), "late_ticks": _dw_late.size(),
		"late_p50_us": _pct(_dw_late, 0.5), "late_p99_us": _pct(_dw_late, 0.99), "late_max_us": _pct(_dw_late, 1.0),
		"late_rel_p50_us": _pct(_dw_rel_late, 0.5), "late_rel_max_us": _pct(_dw_rel_late, 1.0),
		"wake_delay_max_ticks": wd, "moved_p50_max": _pct(mp50, 1.0),
		"moved_p90_max": _pct(mp90, 1.0), "per_dawn": dwins}

## Colony._think_idle's steps timed one by one (usec summed over up to 6 jobless adults that found nothing: wander /
## wait), on the clone after the wake-up above; each helper is called the way _think_idle calls it.
func _idle_split(c) -> Dictionary:
	var parts := {"douse": 0, "sites_supply": 0, "sites_build": 0, "idle_first": 0, "orders_hi": 0, "outputs_scan": 0,
		"orders_vs_haul": 0, "ground_find_haul": 0, "feed_scan": 0, "idle_last": 0, "orders_any": 0, "think_idle_whole": 0}
	var n := 0
	for a in c.agents:
		if n >= 6:
			break
		if int(a.b) != 0 or int(a.get("ls", 0)) != 0 or int(a.carry) >= 0:
			continue
		var tk := String(a.task.get("k", ""))
		if tk != "" and tk != "wander":
			continue
		n += 1
		var u := 0
		a.task = {}
		u = Time.get_ticks_usec(); Hazards.think_douse(c, a); parts.douse += Time.get_ticks_usec() - u
		u = Time.get_ticks_usec()
		for b in c.buildings:
			if b.done or c._skip_unreachable(b):
				continue
		parts.sites_supply += Time.get_ticks_usec() - u
		u = Time.get_ticks_usec()
		for b in c.buildings:
			if b.done or not c._supplied(b) or c._skip_unreachable(b):
				continue
		parts.sites_build += Time.get_ticks_usec() - u
		u = Time.get_ticks_usec(); Automation.idle_first(c, a); parts.idle_first += Time.get_ticks_usec() - u
		a.task = {}
		u = Time.get_ticks_usec()
		if c.orders != null:
			c.orders.free_pick(c, a, 2)
		parts.orders_hi += Time.get_ticks_usec() - u
		a.task = {}
		u = Time.get_ticks_usec()
		var best = null
		var best_n := 2
		for b in c.buildings:
			if not b.done or int(Defs.bdef(b.kind).cap) == 0 or c._skip_unreachable(b):
				continue
			if Automation.prio(b) != 1:
				continue
			var nn := 0
			for rr in Defs.RES_COUNT:
				nn += int(b.out[rr]) - int(b.out_res[rr])
			if nn > best_n:
				best = b
				best_n = nn
		c.room_for(Defs.Res.FOOD)
		c.food_stored()
		parts.outputs_scan += Time.get_ticks_usec() - u
		u = Time.get_ticks_usec()
		if c.orders != null:
			c.orders.free_pick_vs_haul(c, a, best)
		parts.orders_vs_haul += Time.get_ticks_usec() - u
		a.task = {}
		u = Time.get_ticks_usec(); c.ground.find_haul(c, a); parts.ground_find_haul += Time.get_ticks_usec() - u
		u = Time.get_ticks_usec()
		for b in c.buildings:
			if b.done and b.workers > 0 and Defs.bdef(b.kind).has("recipe") and Automation.prio(b) == 1:
				c._skip_unreachable(b)
		parts.feed_scan += Time.get_ticks_usec() - u
		u = Time.get_ticks_usec(); Automation.idle_last(c, a); parts.idle_last += Time.get_ticks_usec() - u
		a.task = {}
		u = Time.get_ticks_usec()
		if c.orders != null:
			c.orders.free_pick(c, a)
		parts.orders_any += Time.get_ticks_usec() - u
		a.task = {}
		u = Time.get_ticks_usec(); c._think_idle(a); parts.think_idle_whole += Time.get_ticks_usec() - u
	parts["agents"] = n
	return parts

## One tick: the player thinks every THINK_TICKS and steers every tick (like Player.run), then the sim steps.
## Returns [step usec, player usec].
func _step_once(s) -> Array:
	var pu := 0
	if p != null:
		var p0 := Time.get_ticks_usec()
		if s.tick - _last_think >= TB.THINK_TICKS:      # like play_driver: main's own steps may skip a multiple
			_last_think = s.tick - s.tick % TB.THINK_TICKS
			p._think()
		p._hero()
		pu = Time.get_ticks_usec() - p0
	var flags := ""
	if int(cfg.prof) == 1:              # what was due this tick (worst-tick attribution)
		flags = "sec=%d civ=%d trade=%d econ_slot=%d" % [int(s.tick % 30 == 0), int(s.civs != null and s.tick >= s.civs.next_due),
			int(s.trade != null and s.tick >= s.trade.next_due), s.tick % DE.HOUR_TICKS]
	if int(cfg.dawn) == 1 and int(s.day_time) == DAY - 1 and s.colony.population() >= 15 \
			and ((s.tick - start_tick) / DAY) % 3 == 0:
		_dawn_json = SaveSystem.to_json(s, 1)     # the clone is made after the real dawn tick (it resets Pathfind's labels)
		_dawn_pending = true
	if int(cfg.snap) > 0 and int(s.day_time) == DAY - 1 and s.colony.population() >= int(cfg.snap) \
			and ((s.tick - start_tick) / DAY) % 3 == 0:
		var sf := FileAccess.open("%s/snap_%s_d%d.json" % [String(cfg.out), world, (s.tick - start_tick) / DAY], FileAccess.WRITE)
		sf.store_string(SaveSystem.to_json(s, 1))
		sf.close()
	var call0: bool = s.colony.night_call
	var pf0 := [Pathfind.calls, Pathfind.usec_total, Pathfind.reach_calls, Pathfind.border_calls, s.world.gen_count,
		Pathfind.relabels]
	var ap_out: Array = []
	_last_sim = s
	var warm_tick := false
	if s.trade != null:
		for cv in s.trade.caravans:
			if String(cv.leg) == "out" and int(cv.t1) <= s.tick:
				ap_out.append(cv)
			if String(cv.leg) == "out" and int(cv.t1) > s.tick and int(cv.t1) - s.tick <= 900 and s.tick % 15 == 0:
				warm_tick = true
	var u0 := Time.get_ticks_usec()
	s.step()
	var dt := Time.get_ticks_usec() - u0
	_ap_now = false
	for cv in ap_out:
		if String(cv.leg) != "out":
			_ap_now = true
	if warm_tick:
		warm_dts.append(dt)
	if _ap_now:
		ap_ticks.append([dt, (s.tick - 1 - start_tick) / DAY, (s.tick - 1) % DAY])
	if int(cfg.dwin) > 0:
		_dawn_window(s, call0, dt)
	var skip: bool = int(s.tick) <= _skip_until   # the ticks right after a dawn probe re-label the real world: not counted
	if _dawn_pending:
		_dawn_pending = false
		var col_real := Array(Colony.prof)
		var rl_real := Pathfind.relabels - int(pf0[5])
		_dawn_probe(s, _dawn_json)
		_dawn_json = ""
		dawns.back()["real_dawn_ms"] = snappedf(dt / 1000.0, 0.01)
		dawns.back()["real_col"] = col_real
		dawns.back()["real_relabels"] = rl_real
		print("SOAK dawn real day %d: %.2f ms (relabels %d)" % [int(dawns.back().day), dt / 1000.0, rl_real])
		_skip_until = s.tick + 90
	var pfd := {}
	if int(cfg.prof) == 1 and not skip:   # qanight-sys: how often slow ticks happen and which part ran long
		pfd = {"pf_calls": Pathfind.calls - int(pf0[0]), "pf_us": Pathfind.usec_total - int(pf0[1]),
			"reach_calls": Pathfind.reach_calls - int(pf0[2]), "border_calls": Pathfind.border_calls - int(pf0[3]),
			"chunks_gen": s.world.gen_count - int(pf0[4]), "relabels": Pathfind.relabels - int(pf0[5])}
		_tally_slow(s, dt, pfd, flags)
	if int(cfg.prof) == 1 and not skip and (worst_ticks.size() < 6 or dt > int(worst_ticks.back().us)):
		worst_ticks.append({"us": dt, "tick": s.tick - 1, "day": (s.tick - 1 - start_tick) / DAY, "pop": s.colony.population(),
			"sim": Array(Sim.prof), "col": Array(Colony.prof), "cmd": Sim.prof_cmd, "due": flags, "pf": pfd})
		worst_ticks.sort_custom(func(a, b): return int(a.us) > int(b.us))
		if worst_ticks.size() > 6:
			worst_ticks.pop_back()
	if p != null:
		var p1 := Time.get_ticks_usec()
		p._note()
		pu += Time.get_ticks_usec() - p1
	if s.tick % 30 == 0:
		_watch_migrants(s)
		var down: bool = int(s.hero_down) > 0
		if down and not _was_down:
			hero_downs += 1
		_was_down = down
	errlog.cur_tick = s.tick
	return [dt, pu]

## Sim mode: parses the toasts for deaths ("A colonist died (<cause>). N left."), then drops them (no HUD drains
## them; Player.run clears them too).
func _events(s) -> void:
	var ev: Array = s.events
	if ev.is_empty():
		return
	events_max = maxi(events_max, ev.size())
	for e in ev:
		var t := str(e)
		if t.begins_with("A colonist died ("):
			var cause := t.substr(17, t.find(")") - 17)
			deaths_cause[cause] = int(deaths_cause.get(cause, 0)) + 1
			deaths_seen += 1
	ev.clear()

var _skip_first := false
var _last_think := -(1 << 40)

## Game mode: the same parse, but the newest toast stays for main's HUD (marked seen). Deaths in main's own clock
## steps are cleared by main before we see them: deaths_total (vanished ids) is the real count.
func _events_game(s) -> void:
	var ev: Array = s.events
	if ev.is_empty():
		_skip_first = false
		return
	var from := 1 if _skip_first else 0
	events_max = maxi(events_max, ev.size())
	for i in range(from, ev.size()):
		var t := str(ev[i])
		if t.begins_with("A colonist died ("):
			var cause := t.substr(17, t.find(")") - 17)
			deaths_cause[cause] = int(deaths_cause.get(cause, 0)) + 1
			deaths_seen += 1
	var last = ev.back()
	ev.clear()
	ev.append(last)
	_skip_first = true

## Migrant groups walking to your colony: when one stops being on its way here (it arrived; accepted or refused),
## its people count as offered. accepted = civs.life.player_received.
func _watch_migrants(s) -> void:
	if s.civs == null or s.civs.life == null:
		return
	var now := {}
	for g in s.civs.life.groups:
		var gk := "%d:%d:%d" % [int(g.from), int(g.to), int(g.arrive)]
		if not _groups_seen.has(gk):
			_groups_seen[gk] = true
			var dk := "home" if bool(g.get("home", false)) else ("player" if int(g.to) == PLAYER_DEST else "civ%d" % int(g.to))
			group_dest[dk] = int(group_dest.get(dk, 0)) + 1
		if int(g.to) == PLAYER_DEST and not bool(g.get("home", false)):
			now["%d:%d" % [int(g.from), int(g.arrive)]] = int(g.adults) + int(g.children) + int(g.elders)
	for k in _mig_pending:
		if not now.has(k):
			offered += int(_mig_pending[k])
	_mig_pending = now

func _begin(s) -> void:
	start_tick = s.tick
	for a in s.colony.agents:
		ids_prev[int(a.id)] = int(a.get("ls", 0))

## Once a game day: who grew up / aged / died, the keeper.
func _daily(s) -> void:
	var c = s.colony
	var now := {}
	for a in c.agents:
		var id := int(a.id)
		var ls := int(a.get("ls", 0))
		now[id] = ls
		if ids_prev.has(id):
			var was := int(ids_prev[id])
			if was == Families.CHILD and ls == Families.ADULT:
				grew_up += 1
			elif was != Families.ELDER and ls == Families.ELDER:
				aged += 1
		oldest_days = maxi(oldest_days, Families.age_days(a, s.tick))
	for id in ids_prev:
		if not now.has(id):
			deaths_total += 1
	ids_prev = now
	_keeper(s)

## After the player's whole PLAN is placed and nothing is under construction: one house a day while free beds < 2,
## a farm while meals per head < 6; farms it placed get staffed once built. Real commands, real costs.
func _keeper(s) -> void:
	if p == null or int(cfg.keeper) != 1:
		return
	var c = s.colony
	for b in c.buildings:
		if b.kind == "farm" and b.done and _keeper_farms.has("%d:%d" % [b.x, b.y]):
			var cap := int(Defs.bdef("farm").cap)
			if int(b.workers) < cap and c.idle_count() > 0:
				s.enqueue(Commands.set_workers(s.tick, b.id, cap))
	if p.ids.size() < TB.PLAN.size():
		return
	for b in c.buildings:
		if not b.done:
			return
	var pop: int = c.population()
	var pend: int = s.families.pending_births() if s.families != null else 0
	if c.housing_capacity() - pop - pend < 2 and pop < int(cfg.popcap) and _afford(c, "house"):
		var at: Vector2i = p._spot("house", c.home)
		if at.x >= 0:
			s.enqueue(Commands.place(s.tick, "house", at.x, at.y))
			keeper_built.house += 1
			return
	var farms := 0
	for b in c.buildings:
		farms += int(b.kind == "farm")
	if c.food_meals() < pop * 6 and farms * 4 < pop and _afford(c, "farm"):
		var at2: Vector2i = p._spot("farm", c.home)
		if at2.x >= 0:
			s.enqueue(Commands.place(s.tick, "farm", at2.x, at2.y))
			_keeper_farms["%d:%d" % [at2.x, at2.y]] = true
			keeper_built.farm += 1

func _afford(c, kind: String) -> bool:
	var cost: Array = Defs.bdef(kind).cost
	for r in Defs.RES_COUNT:
		if int(c.stock[r]) < int(cost[r]) + 10 * int(cost[r] > 0):
			return false
	return true

# --- Game mode ------------------------------------------------------------------------------------------------------

func _run_game() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await process_frame
	var store = main.world_store
	var meta: Dictionary = store.create_world("QA sys soak %s" % world, int(cfg.seed), Defs.Difficulty.CHILL, "")
	if meta.is_empty():
		print("SOAK fail: create_world returned nothing")
		return
	if int(cfg.sandbox) == 1:          # what title_menu.create_from_page adds for a sandbox world
		meta["world_type"] = "sandbox"
		meta["sandbox_start"] = "town"
		meta["instant_build"] = true
		store.save_meta(meta)
	main._on_new_world(String(meta.id))
	for i in 3:
		await process_frame
	var s = main.sim
	if not main.playing or main.title.visible:
		print("SOAK fail: the world did not start (playing %s, title %s)" % [main.playing, main.title.visible])
		return
	var guard := 0
	while int(s.speed) < 3 and guard < 20:
		guard += 1
		main.change_speed(1)
		await process_frame
		await process_frame
	if int(s.speed) != 3:
		print("SOAK note: speed stayed %d after %d presses" % [s.speed, guard])
	if int(cfg.sandbox) != 1:
		_new_player()
		_bind(s)
	_begin(s)
	var wdir: String = store.world_dir(String(meta.id))
	print("SOAK game world=%s id=%s speed=%d tick=%d pop=%d" % [world, meta.id, s.speed, s.tick, s.colony.population()])
	_row(s, 0, PackedInt32Array(), 0, _frame_stats(PackedFloat32Array(), PackedFloat32Array()))
	var day := 0
	var us := PackedInt32Array()
	var pl_us := 0
	var fr := PackedFloat32Array()     # wall ms between frames
	var vw := PackedFloat32Array()     # that minus our own stepping (= main + views + render)
	var last := Time.get_ticks_usec()
	var tour_step := 0
	var tour_frames := 0
	var day_end := start_tick + DAY
	var main_ticks := 0
	while day < int(cfg.days):
		var tk0: int = s.tick
		await process_frame
		var now := Time.get_ticks_usec()
		main_ticks += s.tick - tk0     # ticks main's own clock stepped during the last frame
		var own := 0
		if s != main.sim:
			print("SOAK note: main.sim changed (tick %d)" % s.tick)
			s = main.sim
			_bind(s)
		for i in int(cfg.tpf):
			var r := _step_once(s)
			us.append(r[0])
			pl_us += r[1]
			own += r[0] + r[1]
			_events_game(s)
		var wall := (now - last) / 1000.0
		fr.append(wall)
		vw.append(maxf(0.0, wall - float(_own_prev) / 1000.0))
		_own_prev = own
		last = now
		if s.paused and (tour_step == 0 or tour_step > 20):
			s.paused = false
			paused_fixes += 1
		# the daily tour: each menu-bar screen 12 frames open, then the map, while the sim keeps stepping
		if int(cfg.tour) == 1 and tour_step > 0:
			tour_frames += 1
			if tour_frames >= 12:
				tour_frames = 0
				_tour_step(tour_step)
				tour_step += 1
				if tour_step > 20:
					tour_step = 0
					main.menus.close_all()
					main.close_map()
					main.menu_bar.sync_open()
		while s.tick >= day_end:
			day += 1
			day_end += DAY
			_daily(s)
			var extra := {}
			if int(cfg.save) == 1:
				var t0 := Time.get_ticks_usec()
				var err: String = main.save_world()
				var ms := (Time.get_ticks_usec() - t0) / 1000.0
				save_ms_max = maxf(save_ms_max, ms)
				var f := FileAccess.open(wdir + "world.json", FileAccess.READ)
				save_bytes = f.get_length() if f != null else -1
				extra = {"save_ms": snappedf(ms, 0.1), "save_err": err}
			extra.merge(_frame_stats(fr, vw))
			extra["main_ticks"] = main_ticks
			main_ticks = 0
			_row(s, day, us, pl_us, extra)
			us = PackedInt32Array()
			pl_us = 0
			fr = PackedFloat32Array()
			vw = PackedFloat32Array()
			if int(cfg.tour) == 1:
				tour_step = 1
				tour_frames = 0
		if _real_s() > float(cfg.real) * 60.0:
			print("SOAK stop: real-time cap %.0f min at game day %d" % [float(cfg.real), day])
			break
		if s.game_over:
			print("SOAK stop: game over at tick %d" % s.tick)
			break

var _own_prev := 0

## Tour steps 1..20: odd = open slot / map, even = close it. Slots 0..8 (build, command, map, people, tech, economy,
## trade, army, more) by main.press_menu (the 1-9 keys' path), then the full map by toggle_map.
func _tour_step(st: int) -> void:
	var slot := (st - 1) / 2
	var opening := st % 2 == 1
	if slot <= 8:
		main.press_menu(slot)
		if opening:
			tour_opened[slot] = int(tour_opened.get(slot, 0)) + int(main.menus.is_open(slot))
	elif slot == 9:
		main.toggle_map()
		if opening:
			tour_opened["map_key"] = int(tour_opened.get("map_key", 0)) + int(main.map_view.visible)

func _frame_stats(fr: PackedFloat32Array, vw: PackedFloat32Array) -> Dictionary:
	var o := {"frames": fr.size(), "frame_ms_mean": 0.0, "frame_ms_p99": 0.0, "frame_ms_worst": 0.0, "view_ms_mean": 0.0,
		"view_ms_worst": 0.0}
	if fr.is_empty():
		return o
	var a := Array(fr)
	a.sort()
	var tot := 0.0
	for v in fr:
		tot += v
	var vt := 0.0
	var vmax := 0.0
	for v in vw:
		vt += v
		vmax = maxf(vmax, v)
	o.frame_ms_mean = snappedf(tot / fr.size(), 0.01)
	o.frame_ms_p99 = snappedf(float(a[mini(a.size() - 1, int(a.size() * 0.99))]), 0.01)
	o.frame_ms_worst = snappedf(float(a.back()), 0.01)
	o.view_ms_mean = snappedf(vt / maxi(1, vw.size()), 0.01)
	o.view_ms_worst = snappedf(vmax, 0.01)
	return o

# --- Rows -------------------------------------------------------------------------------------------------------------

func _row(s, day: int, us: PackedInt32Array, pl_us: int, extra: Dictionary) -> void:
	var c = s.colony
	var r := {"world": world, "mode": String(cfg.mode), "day": day, "tick": s.tick, "game_min": snappedf((s.tick - start_tick) / float(TPM), 0.1),
		"real_s": snappedf(_real_s(), 0.1)}
	# tick cost (sim.step only) and the player's share
	var n := us.size()
	if n > 0:
		var a := Array(us)
		a.sort()
		var tot := 0
		for v in us:
			tot += v
		r["tick_ms_mean"] = snappedf(tot / 1000.0 / n, 0.001)
		r["tick_ms_p99"] = snappedf(int(a[mini(n - 1, int(n * 0.99))]) / 1000.0, 0.001)
		r["tick_ms_worst"] = snappedf(int(a.back()) / 1000.0, 0.001)
		r["player_ms_tick"] = snappedf(pl_us / 1000.0 / n, 0.001)
	else:
		r["tick_ms_mean"] = 0.0
		r["tick_ms_p99"] = 0.0
		r["tick_ms_worst"] = 0.0
		r["player_ms_tick"] = 0.0
	# memory and objects
	r["mem_mb"] = snappedf(OS.get_static_memory_usage() / 1048576.0, 0.01)
	r["mem_peak_mb"] = snappedf(OS.get_static_memory_peak_usage() / 1048576.0, 0.01)
	r["objects"] = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	r["resources"] = int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	r["nodes"] = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	r["orphans"] = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	if main != null:
		r["video_mb"] = snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1)
	# people
	var b: Dictionary = s.families.bands(c) if s.families != null else {"children": 0, "adults": c.population(), "elders": 0}
	r["pop"] = c.population()
	r["adults"] = int(b.adults)
	r["children"] = int(b.children)
	r["elders"] = int(b.elders)
	r["beds"] = c.housing_capacity()
	r["births"] = int(s.families.births_total) if s.families != null else 0
	r["pregnant"] = s.families.pregnant.size() if s.families != null else 0
	r["deaths"] = deaths_total
	r["deaths_old"] = int(s.families.deaths_old_total) if s.families != null else 0
	var dc := ""
	for k in deaths_cause:
		dc += "%s:%d;" % [k, deaths_cause[k]]
	r["death_causes"] = dc
	r["grew_up"] = grew_up
	r["aged"] = aged
	r["oldest_days"] = oldest_days
	r["migrants_in"] = int(s.families.migrants_total) if s.families != null else 0
	r["migrants_offered"] = offered
	r["mig_walking_here"] = 0
	for k in _mig_pending:
		r["mig_walking_here"] += int(_mig_pending[k])
	r["pull"] = s.families.pull_score() if s.families != null else -1
	r["policy"] = String(s.families.policy) if s.families != null else ""
	r["hunger"] = int(c.hunger)
	r["meals"] = c.food_meals()
	r["hero_downs"] = hero_downs
	# stock, storage, buildings
	r["stock_total"] = c.stock_total()
	r["storage_free"] = c.storage_free()
	r["capacity"] = c.capacity()
	r["buildings"] = c.buildings.size()
	var sites := 0
	for bb in c.buildings:
		sites += int(not bb.done)
	r["sites"] = sites
	r["idle"] = c.idle_count()
	r["tech"] = str(c.tech.current)
	var neg := ""
	for i in Defs.RES_COUNT:
		if int(c.stock[i]) < 0:
			neg += "%s:%d;" % [Defs.RES_IDS[i], int(c.stock[i])]
	r["neg_stock"] = neg
	# hauling
	var g = c.ground
	r["ground_piles"] = g.pile_count()
	r["ground_units"] = g.unit_count()
	var open_n := 0
	for ck in g.open:
		open_n += g.open[ck].size()
	r["haul_open"] = open_n
	r["ground_dirty"] = g.dirty.size()
	var carrying := 0
	var carried := 0
	var hauls := 0
	var ghauls := 0
	for a in c.agents:
		if int(a.carry) >= 0:
			carrying += 1
			carried += int(a.amt)
		var t = a.get("task")
		if t is Dictionary and String(t.get("k", "")) == "haul":
			hauls += 1
			ghauls += int(t.has("g"))
	r["carrying"] = carrying
	r["carried_units"] = carried
	r["haul_tasks"] = hauls
	r["ground_hauls"] = ghauls
	r["carts"] = int(c.tech.unlocked("carts"))
	r["chunks_cached"] = s.world._cache.size()
	r["events_max"] = events_max
	# civs
	var alive := 0
	var cpop := 0
	var moods := ""
	if s.civs != null and s.civs.life != null:
		var L = s.civs.life
		for id in L.ids:
			var cs = L.civ[id]
			var sm: Dictionary = s.civs.summary(id)
			if bool(cs.alive):
				alive += 1
				cpop += int(sm.get("pop", 0))
			moods += "%d:%s:%d;" % [id, String(sm.get("mood", "?")), int(sm.get("pop", 0))]
		r["civs_total"] = L.ids.size()
		r["groups_on_road"] = L.groups.size()
		var road_people := 0
		for gg in L.groups:
			road_people += int(gg.adults) + int(gg.children) + int(gg.elders)
		r["road_people"] = road_people
		var ec: Dictionary = L.event_counts
		for k in ["famine", "famine_end", "collapse", "crash", "emigrants", "immigrants", "scattered", "decline", "growth", "harvest", "tech"]:
			r["civ_" + k] = int(ec.get(k, 0))
		r["civ_steps"] = int(L.steps)
		r["player_received"] = int(L.player_received)
		for nw in L.news:
			if int(nw[0]) > _news_tick and String(nw[2]) in ["famine", "collapse", "crash", "emigrants", "immigrants", "scattered", "decline"]:
				if civ_news.size() < 120:
					civ_news.append("d%.1f civ%d %s: %s" % [(int(nw[0]) - start_tick) / float(DAY), int(nw[1]), nw[2], String(nw[3]).left(140)])
		if not L.news.is_empty():
			_news_tick = maxi(_news_tick, int(L.news.back()[0]))
	r["civs_alive"] = alive
	r["civ_pop"] = cpop
	r["civ_moods"] = moods
	civ_table_end = _civ_table(s)
	if day == 0:
		civ_table_start = civ_table_end
	# trade
	if s.trade != null:
		var T = s.trade
		r["met"] = T.met.size()
		var legs := {}
		for cv in T.caravans:
			legs[String(cv.leg)] = int(legs.get(String(cv.leg), 0)) + 1
		r["caravans"] = T.caravans.size()
		var ls := ""
		for k in legs:
			ls += "%s:%d;" % [k, legs[k]]
		r["caravan_legs"] = ls
		r["trades"] = int(T.trades)
		for d in T.deals:
			if int(d.tick) > deals_seen_tick:
				deals_n += 1
				deals_coin += int(d.coin_in) + int(d.coin_out)
				var pr: Dictionary = d.get("prices", {})
				for k in d.got:
					deals_cents += int(d.got[k]) * int(pr.get(k, 0))
				for k in d.gave:
					deals_cents += int(d.gave[k]) * int(pr.get(k, 0))
		if not T.deals.is_empty():
			deals_seen_tick = maxi(deals_seen_tick, int(T.deals.back().tick))
		r["deals"] = deals_n
		r["deal_cents"] = deals_cents
		r["deal_coin"] = deals_coin
		r["trade_news"] = T.news.size()
	# economy (the sandbox town is chartered)
	var e = c.econ
	r["econ"] = int(e != null and e.chartered())
	if e != null and e.chartered():
		r["e_h"] = int(e.h)
		for i in DE.IND_COUNT:
			r["e_" + String(DE.IND_IDS[i])] = e.indicator(i)
		var inv: Array = e.check_invariants()
		r["e_inv_now"] = inv.size()
		r["e_inv_first"] = String(inv[0]).left(80) if not inv.is_empty() else ""
		r["e_inv_fail_h"] = int(e.inv_fail)
		r["e_contracts"] = e.contracts.items.size()
		r["e_refusals"] = e.refusals.size()
		r["e_shocks"] = e.shocks.size()
	# save size (sim mode; game mode saves through main and reports the file)
	if main == null and int(cfg.save) == 1:
		var t0 := Time.get_ticks_usec()
		var txt := JSON.stringify(s.to_dict())
		r["save_ms"] = snappedf((Time.get_ticks_usec() - t0) / 1000.0, 0.1)
		r["save_kb"] = txt.length() / 1024
	else:
		r["save_kb"] = save_bytes / 1024
	if p != null:
		for k in ["planks", "settler", "bread", "cloth", "research", "first_iron", "parts"]:
			r["m_" + k] = snappedf(int(p.first[k]) / float(TPM), 0.1) if p.first.has(k) else -1
		r["keeper_house"] = keeper_built.house
		r["keeper_farm"] = keeper_built.farm
		var st := ""
		for nm in S3P.PLAN3:
			var pb = c.building(p.ids3.get(nm[0], 0))
			st += "%s:%s/%d;" % [nm[0], (str(c.building_status(pb)) if pb.done else "site") if pb != null else "-", int(pb.workers) if pb != null else 0]
		r["s3"] = st.replace(",", " ")
	r["errors"] = errlog.counts["ERROR"]
	r["script_errors"] = errlog.counts["SCRIPT ERROR"]
	r["warnings"] = errlog.counts["WARNING"]
	r["paused_fixes"] = paused_fixes
	r.merge(extra)
	# NaN / INF anywhere
	var bad := ""
	for k in r:
		if typeof(r[k]) == TYPE_FLOAT and (is_nan(r[k]) or is_inf(r[k])):
			bad += k + ";"
	r["nan_fields"] = bad
	rows.append(r)
	print("SOAK row %s d=%d tick=%d ms=%.3f/%.3f/%.3f pl=%.3f mem=%.1f obj=%d nodes=%d orph=%d pop=%d(%d/%d/%d) beds=%d births=%d deaths=%d %s mig=%d/%d hunger=%d meals=%d store=%d free=%d ground=%d/%d hauls=%d carry=%d civs=%d/%d cpop=%d road=%d fam=%d col=%d met=%d car=%d deals=%d econ=%s err=%d/%d/%d%s" % [
		world, day, s.tick, r.tick_ms_mean, r.tick_ms_p99, r.tick_ms_worst, r.player_ms_tick, r.mem_mb, r.objects, r.nodes, r.orphans,
		r.pop, r.adults, r.children, r.elders, r.beds, r.births, r.deaths, dc, r.migrants_in, offered, r.hunger, r.meals,
		r.stock_total, r.storage_free, r.ground_piles, r.ground_units, r.ground_hauls, r.carrying, alive, int(r.get("civs_total", 0)), cpop,
		int(r.get("road_people", 0)), int(r.get("civ_famine", 0)), int(r.get("civ_collapse", 0)), int(r.get("met", 0)),
		int(r.get("caravans", 0)), deals_n, ("money=%d cpi=%d u=%d firms=%d inv=%d" % [r.e_money, r.e_cpi, r.e_u_bp, r.e_firms, r.e_inv_now]) if r.econ == 1 else "-",
		r.errors, r.script_errors, r.warnings,
		(" frame=%.1f/%.1f view=%.1f" % [r.frame_ms_mean, r.frame_ms_worst, r.view_ms_mean]) if r.has("frame_ms_mean") else ""])

# --- End --------------------------------------------------------------------------------------------------------------

func _real_s() -> float:
	return (Time.get_ticks_msec() - t_real0) / 1000.0

## Least-squares slope of rows[k] over day, rows from index i0 on.
func _slope(k: String, i0: int) -> float:
	var xs: Array = []
	var ys: Array = []
	for i in range(i0, rows.size()):
		if rows[i].has(k):
			xs.append(float(rows[i].day))
			ys.append(float(rows[i][k]))
	var n := xs.size()
	if n < 2:
		return 0.0
	var mx := 0.0
	var my := 0.0
	for i in n:
		mx += xs[i]
		my += ys[i]
	mx /= n
	my /= n
	var sxy := 0.0
	var sxx := 0.0
	for i in n:
		sxy += (xs[i] - mx) * (ys[i] - my)
		sxx += (xs[i] - mx) * (xs[i] - mx)
	return sxy / sxx if sxx > 0.0 else 0.0

func _econ_verdict() -> String:
	if rows.is_empty() or int(rows.back().get("econ", 0)) != 1:
		return "n/a"
	var out: Array = []
	var first: Dictionary = {}
	for r in rows:
		if int(r.get("econ", 0)) == 1:
			first = r
			break
	var last: Dictionary = rows.back()
	var hd := int(last.e_h) - int(first.e_h)
	var dd := int(last.day) - int(first.day)
	if dd > 0 and hd < dd * 20:
		out.append("econ hours %d over %d days (want ~24/day)" % [hd, dd])
	for k in ["e_money", "e_cpi", "e_pop", "e_wage_index", "e_firms"]:
		if int(last.get(k, 0)) < 0:
			out.append("%s negative %d" % [k, int(last[k])])
		var a := float(first.get(k, 0))
		var b := float(last.get(k, 0))
		if a > 0.0 and (b / a > 10.0 or b / a < 0.1):
			out.append("%s %d -> %d" % [k, int(a), int(b)])
	var frozen: Array = []
	for k in ["e_money", "e_cpi", "e_gdp_y", "e_treasury", "e_wage_index"]:
		var same := 0
		for i in range(maxi(1, rows.size() - 4), rows.size()):
			same += int(rows[i].get(k) == rows[i - 1].get(k))
		if rows.size() > 4 and same >= 4:
			frozen.append(k)
	if not frozen.is_empty():
		out.append("unchanged 4 days: " + ",".join(frozen))
	var inv := 0
	for r in rows:
		inv = maxi(inv, int(r.get("e_inv_now", 0)))
	if inv > 0:
		out.append("invariant failures (max %d/day)" % inv)
	return "ok" if out.is_empty() else "; ".join(out)

func _finish() -> void:
	var stem := "%s/%s_%s" % [String(cfg.out), world, String(cfg.mode)]
	if rows.is_empty():
		print("SOAK END world=%s mode=%s FAILED: no rows (see log)" % [world, cfg.mode])
		quit(2)
		return
	var keys: Array = []
	for r in rows:
		for k in r:
			if not keys.has(k):
				keys.append(k)
	var f := FileAccess.open(stem + ".csv", FileAccess.WRITE)
	f.store_line(",".join(keys))
	for r in rows:
		var vals: PackedStringArray = []
		for k in keys:
			var v = str(r.get(k, ""))
			vals.append("\"%s\"" % v.replace("\"", "'") if v.contains(",") else v)
		f.store_line(",".join(vals))
	f.close()
	var first: Dictionary = rows[0]
	var last: Dictionary = rows.back()
	var i_half := maxi(1, rows.size() / 2)
	var tick_means: Array = []
	var worst := 0.0
	for r in rows:
		if float(r.tick_ms_mean) > 0.0:
			tick_means.append(float(r.tick_ms_mean))
		worst = maxf(worst, float(r.tick_ms_worst))
	var tm := 0.0
	for v in tick_means:
		tm += v
	var fm := 0.0
	var fw := 0.0
	var nf := 0
	for r in rows:
		if r.has("frame_ms_mean") and int(r.frames) > 0:
			fm += float(r.frame_ms_mean)
			fw = maxf(fw, float(r.frame_ms_worst))
			nf += 1
	var sm := {"world": world, "mode": cfg.mode, "days": int(last.day), "ticks": int(last.tick) - start_tick, "real_s": snappedf(_real_s(), 0.1),
		"mem_start": first.mem_mb, "mem_d1": rows[mini(1, rows.size() - 1)].mem_mb, "mem_end": last.mem_mb,
		"mb_per_day": snappedf(_slope("mem_mb", 1), 0.001), "mb_per_day_late": snappedf(_slope("mem_mb", i_half), 0.001),
		"objects_per_day": snappedf(_slope("objects", 1), 0.1), "orphans_end": last.orphans, "nodes_end": last.nodes,
		"tick_ms_mean": snappedf(tm / maxi(1, tick_means.size()), 0.001), "tick_ms_worst": worst,
		"tick_ms_first": tick_means[0] if not tick_means.is_empty() else 0.0, "tick_ms_last": tick_means.back() if not tick_means.is_empty() else 0.0,
		"frame_ms_mean": snappedf(fm / maxi(1, nf), 0.01), "frame_ms_worst": fw,
		"errors": errlog.counts["ERROR"], "script_errors": errlog.counts["SCRIPT ERROR"], "warnings": errlog.counts["WARNING"],
		"pop": "%d->%d" % [int(first.pop), int(last.pop)], "births": int(last.births), "deaths": deaths_total, "death_causes": deaths_cause,
		"deaths_unparsed": deaths_total - deaths_seen, "grew_up": grew_up, "aged": aged, "oldest_days": oldest_days,
		"migrants_in": int(last.migrants_in), "migrants_offered": offered,
		"civs_alive": "%d->%d" % [int(first.civs_alive), int(last.civs_alive)], "civ_pop": "%d->%d" % [int(first.civ_pop), int(last.civ_pop)],
		"famines": int(last.get("civ_famine", 0)), "collapses": int(last.get("civ_collapse", 0)), "crashes": int(last.get("civ_crash", 0)),
		"emigrant_groups": int(last.get("civ_emigrants", 0)),
		"met": int(last.get("met", 0)), "caravans_now": int(last.get("caravans", 0)), "trades": int(last.get("trades", 0)), "deals": deals_n,
		"deal_cents": deals_cents, "ground_end": "%d piles/%d units" % [int(last.ground_piles), int(last.ground_units)],
		"ground_max": 0, "hunger_max": 0, "econ": _econ_verdict(), "hero_downs": hero_downs, "paused_fixes": paused_fixes,
		"tour_opened": tour_opened, "save_kb_end": int(last.get("save_kb", 0)), "save_ms_max": save_ms_max, "keeper": keeper_built}
	for r in rows:
		sm.ground_max = maxi(int(sm.ground_max), int(r.ground_units))
		sm.hunger_max = maxi(int(sm.hunger_max), int(r.hunger))
	if p != null:
		var ms := {}
		for k in p.first:
			ms[k] = snappedf(int(p.first[k]) / float(TPM), 0.1)
		sm["milestones"] = ms
	sm["group_dest"] = group_dest
	sm["civ_table_start"] = civ_table_start
	sm["civ_table_end"] = civ_table_end
	sm["civ_news"] = civ_news
	sm["worst_ticks"] = worst_ticks
	if int(cfg.prof) == 1:
		sm["slow_ticks"] = slow
		sm["slow_list"] = slow_list
	var aps: Array = []
	for a in ap_ticks:
		aps.append(int(a[0]))
	aps.sort()
	sm["trade_ap"] = {"n": aps.size(), "p50_us": aps[aps.size() / 2] if not aps.is_empty() else 0,
		"max_us": aps.back() if not aps.is_empty() else 0, "ticks": ap_ticks}
	var wd := warm_dts.duplicate()
	wd.sort()
	sm["trade_warm"] = {"n": wd.size(), "p50_us": wd[wd.size() / 2] if not wd.is_empty() else 0,
		"p99_us": wd[wd.size() * 99 / 100] if not wd.is_empty() else 0, "max_us": wd.back() if not wd.is_empty() else 0}
	if _last_sim != null and _last_sim.trade != null and "ap_log" in _last_sim.trade:
		sm["trade_ap_log"] = _last_sim.trade.ap_log
	if int(cfg.dawn) == 1:
		sm["dawns"] = dawns
	sm["hash"] = end_hash
	if int(cfg.dwin) > 0:
		var dws := _dwin_summary()
		sm["dawn_win"] = dws
		var short := dws.duplicate()
		short.erase("per_dawn")
		print("SOAK DWIN %s %s" % [world, JSON.stringify(short)])
		for d in dws.per_dawn:
			print("SOAK DWIN dawn %s" % JSON.stringify(d))
	var errs := errlog.sorted()
	for e in errs:
		e["first_min"] = snappedf((int(e.first_tick) - start_tick) / float(TPM), 0.1) if int(e.first_tick) >= 0 else -1.0
	var jf := FileAccess.open(stem + ".json", FileAccess.WRITE)
	jf.store_string(JSON.stringify({"cfg": cfg, "summary": sm, "errors": errs, "rows": rows}, " "))
	jf.close()
	for i in mini(15, errs.size()):
		var e: Dictionary = errs[i]
		print("SOAK ERR %s n=%d kind=%s first_min=%.1f at=%s script_at=%s msg=%s" % [world, int(e.n), e.kind, float(e.first_min),
			e.at, e.script_at, String(e.msg).left(160)])
	print("SOAK END %s" % JSON.stringify(sm))
	if main != null:
		main.queue_free()
	quit(0)
