extends SceneTree
## Lane perf-city: where the dev-only Developed city's frame goes (tools only; nothing in a shipped path reads this).
## Cloud: tools/cloud_perf_city.sh (headless + windowed under xvfb/llvmpipe).
##   headless:  godot --headless --path . -s tools/perf_city_probe.gd -- [--seed=7] [--ticks=1800] [--warm=300]
##     Builds the city exactly as the game does (DevCity.setup_new(s)), then steps WARM + TICKS ticks with the existing
##     Sim / Colony / HostColony / Citizens profilers on and prints per system "PCP TICK part=P avg_us=A p99_us=Q
##     max_us=M" (avg = sum / ticks, so parts add up to step), the econ cost per econ slot ("PCP ESLOT"), and the
##     hash after the run ("PCP HASH": the profilers only read the clock, so it equals an unprofiled run's).
##   windowed:  godot --path . --resolution 1280x720 -s tools/perf_city_probe.gd -- --fps [--secs=8]
##     The city on main (the real loop steps it), camera parked on the town hall. For each (speed, zoom) case: 3 s
##     warm, then secs of frames: "PCP FRAME" (frame ms avg/p99, ticks/s, sim ms per frame, process ms, render cpu
##     ms, draw calls, primitives, objects, nodes, main.prof parts per frame), then at 1x zoom 0.5 a layer ablation
##     ("PCP LAYER": each top-level layer hidden in turn for 2 s: frame ms and draw calls without it).
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const DevCity = preload("res://sim/dev_city.gd")
const DE = preload("res://sim/econ/defs_econ.gd")

const PARTS := ["step", "cmd", "cre_refresh", "hero", "clock", "cre_army", "colony", "col_1s", "col_s3", "col_agents",
	"col_food", "host", "cit", "staff_firm", "econ", "rest"]
const CIT_PARTS := ["c0", "c1", "c2", "c3", "c4", "c5", "c6", "c7n", "c8sf"]
const CASES := [[1, 0.5], [3, 0.5], [1, 1.0], [3, 1.0]]

var wseed := 7
var ticks := 1800
var warm := 300
var fps := false
var secs := 8.0
var main
var s

func _clock() -> int:
	return Time.get_ticks_usec()

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seed="):
			wseed = a.substr(7).to_int()
		elif a.begins_with("--ticks="):
			ticks = a.substr(8).to_int()
		elif a.begins_with("--warm="):
			warm = a.substr(7).to_int()
		elif a.begins_with("--secs="):
			secs = a.substr(7).to_float()
		elif a == "--fps":
			fps = true
	if not fps:
		_build()
		_headless()
		quit(0)
		return
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	Sim.citizens_new_worlds = true
	s = Sim.new()
	s.new_game(wseed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	var r: Dictionary = DevCity.setup_new(s)
	var c = s.colony
	print("PCP BUILD seed=%d ms=%d agents=%d buildings=%d open_day=%d charter='%s' pop=%d" % [wseed,
		Time.get_ticks_msec() - t0, c.agents.size(), c.buildings.size(), int(r.get("open_day", -1)),
		String(r.get("charter", "")), c.econ.households.pop_total() if c.econ != null else -1])

func _pct(a: PackedInt64Array, q: float) -> int:
	var b := a.duplicate()
	b.sort()
	return int(b[mini(b.size() - 1, int(b.size() * q))])

func _headless() -> void:
	for i in warm:
		s.step()
	Sim.prof_on = true
	Colony.prof_on = true
	HostColony.prof_on = true
	HostColony.prof_clock = Callable(self, "_clock")
	var c = s.colony
	var rows := []
	for p in PARTS:
		var a := PackedInt64Array()
		a.resize(ticks)
		rows.append(a)
	var cit0 := PackedInt64Array()
	if c.cit != null:
		cit0 = c.cit.prof.duplicate()
	var eslot := {}
	var eslot_n := {}
	for i in ticks:
		for k in HostColony.prof.size():
			HostColony.prof[k] = 0
		var sf0: int = int(c.cit.prof[8]) if c.cit != null else 0
		var slot: int = int(c.econ.phase_next) if c.econ != null else -1
		var t0 := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - t0
		var sf: int = (int(c.cit.prof[8]) if c.cit != null else 0) - sf0
		var host: int = int(HostColony.prof[0])
		var col: int = int(Colony.prof[3])
		var econ: int = int(Sim.prof[5]) - col - host
		var food: int = col - int(Colony.prof[0]) - int(Colony.prof[1]) - int(Colony.prof[2])
		var v := [dt, Sim.prof[0], Sim.prof[1], Sim.prof[2], Sim.prof[3], Sim.prof[4], col, Colony.prof[0],
			Colony.prof[1], Colony.prof[2], food, host, host - sf, sf, econ, Sim.prof[6]]
		for p in PARTS.size():
			rows[p][i] = int(v[p])
		if c.econ != null and (s.tick - 1) % DE.HOUR_TICKS == slot:
			eslot[slot] = int(eslot.get(slot, 0)) + econ
			eslot_n[slot] = int(eslot_n.get(slot, 0)) + 1
	for p in PARTS.size():
		var sum := 0
		var mx := 0
		for x in rows[p]:
			sum += x
			mx = maxi(mx, x)
		print("PCP TICK part=%s avg_us=%d p99_us=%d max_us=%d" % [PARTS[p], sum / ticks, _pct(rows[p], 0.99), mx])
	if c.cit != null:
		var parts := []
		for k in mini(CIT_PARTS.size(), c.cit.prof.size()):
			parts.append("%s=%d" % [CIT_PARTS[k], (int(c.cit.prof[k]) - int(cit0[k])) / ticks])
		print("PCP CIT per_tick_us " + " ".join(parts))
	var hp := []
	for k in HostColony.prof.size():
		hp.append(str(HostColony.prof[k]))
	print("PCP HOSTLAST " + ",".join(hp))
	var ks := eslot.keys()
	ks.sort()
	for k in ks:
		print("PCP ESLOT slot=%d n=%d avg_us=%d total_share_us_per_tick=%d" % [k, eslot_n[k], eslot[k] / maxi(1, eslot_n[k]),
			eslot[k] / ticks])
	Sim.prof_on = false
	Colony.prof_on = false
	HostColony.prof_on = false
	print("PCP HASH tick=%d hash=%d agents=%d" % [s.tick, s.state_hash(), c.agents.size()])
	_agent_breakdown(c, 600)

## After the hash (the run's result is already printed): col_agents split by what each colonist does this tick.
## Replays Colony.step's agent loop alone (its per-tick budgets set as step sets them) for n ticks, timing every
## _tick_agent call by the branch it takes, and Pathfind.find's time inside each branch. Only the colony's agents
## move here (the rest of the sim stands still), so it is a profile, not a game.
const ACATS := ["wait", "move", "think_carry", "think_worker", "think_idle", "think_idle_skip", "arrive", "work", "go",
	"shelter"]
const Pathfind = preload("res://sim/pathfind.gd")
## The pieces of one idle think (Colony._think / _think_idle), each timed alone on a copy of an idle colonist (after
## the hash and the agent replay: the pieces may reserve goods; nothing is printed from the state after this).
## Sum of the pieces > one real think (a real think stops at the first job found); this says which part is dear.
const Automation = preload("res://sim/automation.gd")
const Hazards = preload("res://sim/hazards.gd")
const IPIECES := ["think_child", "orders_think", "cit_think", "capacity", "douse", "sites_supply", "sites_build",
	"auto_first", "orders_pick2", "out_scan", "find_haul", "feed_scan", "auto_last", "orders_pick"]
func _idle_pieces(c) -> void:
	var idle := []
	for a in c.agents:
		if a.carry < 0 and int(a.b) == 0 and not a.get("down", false):
			idle.append(a)
	var us := {}
	for k in IPIECES:
		us[k] = 0
	var reps := 0
	for rep in 4:
		for a0 in idle:
			reps += 1
			for k in IPIECES:
				var a: Dictionary = a0.duplicate(true)
				a.task = {}
				a.path = []
				c._cap_hold = -1
				if k != "capacity" and k != "think_child" and k != "orders_think" and k != "cit_think":
					c._cap_hold = c.capacity()
				var t0 := Time.get_ticks_usec()
				_piece(c, a, k)
				us[k] += Time.get_ticks_usec() - t0
				c._cap_hold = -1
	print("PCP IDLE agents=%d samples=%d buildings=%d" % [idle.size(), reps, c.buildings.size()])
	for k in IPIECES:
		print("PCP IPIECE %s us_per_call=%.1f" % [k, float(us[k]) / maxi(1, reps)])

func _piece(c, a: Dictionary, k: String) -> void:
	var cit_on: bool = c.cit_host != null
	match k:
		"think_child":
			if c.families != null:
				c.families.think_child(c, a)
		"orders_think":
			if c.orders != null:
				c.orders.think(c, a)
		"cit_think":
			if cit_on:
				c.cit_host.think(a)
		"capacity":
			c.capacity()
		"douse":
			Hazards.think_douse(c, a)
		"sites_supply":
			for b in c.buildings:
				if b.done or c._skip_unreachable(b) or (cit_on and not c.cit_host.may_site(a, b)):
					continue
				var cost: Array = c.def(b.kind).cost
				for r in Defs.RES_COUNT:
					var rem: int = cost[r] - b.delivered[r] - b.incoming[r]
					var avail: int = c.stock[r] - c.stock_reserved[r]
					if cit_on and rem > 0:
						avail = mini(avail, c.cit_host.avail_for(b, r))
		"sites_build":
			for b in c.buildings:
				if b.done or not c._supplied(b) or c._skip_unreachable(b) or (cit_on and not c.cit_host.may_site(a, b)):
					continue
				c._count_tasks("build", b.id)
		"auto_first":
			Automation.idle_first(c, a)
		"orders_pick2":
			if c.orders != null:
				c.orders.free_pick(c, a, 2)
		"out_scan":
			var room_food: int = c.room_for(Colony.R.FOOD)
			var room_other: int = c.room_for(Colony.R.LOGS)
			var food_short: bool = c.food_stored() < c.agents.size() * 2
			for b in c.buildings:
				if not b.done or int(c.def(b.kind).cap) == 0 or c._skip_unreachable(b):
					continue
				if Automation.prio(b) != 1:
					continue
				var nf := 0
				var no := 0
				for r in Defs.RES_COUNT:
					var av: int = b.out[r] - b.out_res[r]
					if c.is_food(r):
						nf += av
					else:
						no += av
		"find_haul":
			c.ground.find_haul(c, a)
		"feed_scan":
			for b in c.buildings:
				if b.done and b.workers > 0 and c.def(b.kind).has("recipe") and Automation.prio(b) == 1 and not c._skip_unreachable(b) \
						and c._haul_in(a, b, int(c.def(b.kind).recipe["in"])):
					break
		"auto_last":
			Automation.idle_last(c, a)
		"orders_pick":
			if c.orders != null:
				c.orders.free_pick(c, a)

func _agent_breakdown(c, n: int) -> void:
	var us := {}
	var pf := {}
	var cnt := {}
	for k in ACATS:
		us[k] = 0
		pf[k] = 0
		cnt[k] = 0
	var tk_by := {}
	var total := 0
	var has_memo: bool = "_cap_live" in c
	print("PCP MEMO cap_live=%s" % has_memo)
	var now: int = s.tick
	for i in n:
		now += 1
		c.tick = now
		c._paths_left = Colony.PATHS_PER_TICK
		c._cap_hold = -1
		c._idle_left = Colony.IDLE_THINKS_PER_TICK
		if has_memo:              # lane perf-city2: step()'s capacity memo around the agent loop (absent on older trees)
			c._cap_memo = -1
			c._cap_live = true
		var t_all := Time.get_ticks_usec()
		for a in c.agents:
			var k := ""
			var tkk: String = String(a.task.get("k", ""))
			if (c.night_call and not (c.cit_fires and c.cit_host.works_late(a))) or a.down:
				k = "shelter" if tkk != "shelter" else ""
			if k == "":
				if a.wait > 0:
					k = "wait"
				elif not a.path.is_empty():
					k = "move"
				elif a.task.is_empty():
					if a.carry >= 0:
						k = "think_carry"
					elif a.b != 0:
						k = "think_worker"
					elif c._idle_left == 0:
						k = "think_idle_skip"
					else:
						k = "think_idle"
				elif a.task.get("mv", false):
					k = "arrive"
				elif a.task.get("w", false):
					k = "work"
				else:
					k = "go"
			var p0: int = Pathfind.usec_total
			var t0 := Time.get_ticks_usec()
			c._tick_agent(a)
			var dt := Time.get_ticks_usec() - t0
			us[k] += dt
			pf[k] += Pathfind.usec_total - p0
			cnt[k] += 1
			if k == "go" or k == "arrive" or k == "work":
				var kk := k + ":" + tkk
				if not tk_by.has(kk):
					tk_by[kk] = [0, 0]
				tk_by[kk][0] += dt
				tk_by[kk][1] += 1
		total += Time.get_ticks_usec() - t_all
		if has_memo:
			c._cap_live = false
			c._cap_memo = -1
		c._idle_left = -1
	print("PCP AGENTS ticks=%d total_us_per_tick=%d" % [n, total / n])
	_idle_pieces(c)
	for k in ACATS:
		print("PCP ACAT %s us_per_tick=%d calls_per_tick=%.1f us_per_call=%.1f pathfind_us_per_tick=%d" % [k, us[k] / n,
			float(cnt[k]) / n, float(us[k]) / maxi(1, cnt[k]), pf[k] / n])
	var ks := tk_by.keys()
	ks.sort_custom(func(x, y): return tk_by[x][0] > tk_by[y][0])
	for kk in ks.slice(0, 12):
		print("PCP ATASK %s us_per_tick=%d calls_per_tick=%.1f" % [kk, tk_by[kk][0] / n, float(tk_by[kk][1]) / n])

# --- windowed -------------------------------------------------------------------------------------------------------

var _t := 0.0
var _stage := "boot"
var _case := 0
var _acc := {}
var _prof0 := {}
var _steps0 := 0
var _usec0 := 0
var _tick0 := 0
var _frames := PackedFloat64Array()
var _layers := []
var _layer := -1
var _base_ms := 0.0

func _goto_home() -> void:
	var h: Vector2i = s.colony.home
	s.hero_x = posmod(h.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = (h.y + 2) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._reset_view()

func _begin() -> void:
	_acc = {"proc": 0.0, "dc": 0.0, "prim": 0.0, "obj": 0.0, "rcpu": 0.0, "nodes": 0.0}
	_prof0 = main.prof.duplicate()
	_steps0 = main.clock.steps_total
	_usec0 = main.clock.step_usec_total
	_tick0 = s.tick
	_frames = PackedFloat64Array()

func _sample(d: float) -> void:
	_frames.append(d * 1000.0)
	_acc.proc += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	_acc.dc += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	_acc.prim += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	_acc.obj += Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
	_acc.nodes += Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	_acc.rcpu += RenderingServer.viewport_get_measured_render_time_cpu(root.get_viewport_rid())

func _avg_ms() -> float:
	var sum := 0.0
	for v in _frames:
		sum += v
	return sum / maxf(1.0, _frames.size())

func _report(tag: String) -> void:
	var n := maxf(1.0, _frames.size())
	var f := _frames.duplicate()
	f.sort()
	var parts := []
	for k in ["sim", "chunks", "sprites", "night", "hud"]:
		parts.append("%s=%.2f" % [k, (int(main.prof.get(k, 0)) - int(_prof0.get(k, 0))) / 1000.0 / n])
	var steps: int = main.clock.steps_total - _steps0
	var dur := 0.0
	for v in _frames:
		dur += v
	print("PCP FRAME %s frames=%d avg_ms=%.2f p99_ms=%.2f ticks_per_s=%.1f sim_ms_per_frame=%.2f sim_us_per_tick=%d proc_ms=%.2f rcpu_ms=%.2f draw_calls=%d prims=%d objs=%d nodes=%d %s" % [
		tag, _frames.size(), _avg_ms(), f[mini(f.size() - 1, int(f.size() * 0.99))] if f.size() > 0 else 0.0,
		(s.tick - _tick0) * 1000.0 / maxf(1.0, dur), (main.clock.step_usec_total - _usec0) / 1000.0 / n,
		(main.clock.step_usec_total - _usec0) / maxi(1, steps), _acc.proc / n, _acc.rcpu / n, int(_acc.dc / n),
		int(_acc.prim / n), int(_acc.obj / n), int(_acc.nodes / n), " ".join(parts)])

func _count_nodes() -> void:
	var by := {}
	var stack: Array = [main]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var k := n.get_class()
		by[k] = int(by.get(k, 0)) + 1
		for ch in n.get_children():
			stack.append(ch)
	var ks := by.keys()
	ks.sort_custom(func(a, b): return by[a] > by[b])
	var out := []
	for k in ks.slice(0, 12):
		out.append("%s=%d" % [k, by[k]])
	print("PCP NODES " + " ".join(out))
	var per := []
	for ch in main.world_root.get_children():
		per.append("%s=%d" % [ch.name, _subtree(ch)])
	print("PCP WORLDROOT " + " ".join(per))

func _subtree(n: Node) -> int:
	var c := 1
	for ch in n.get_children():
		c += _subtree(ch)
	return c

func _process(d: float) -> bool:
	if not fps:
		return true
	_t += d
	if _stage == "boot":
		if _t < 3.0:
			return false
		_build()
		main._attach(s)
		main.set_hand("")
		main.mouse_override = Vector2(-4000, -4000)
		RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
		_goto_home()
		_set_case()
		_stage = "warm"
		_t = 0.0
		return false
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	if _stage == "warm":
		if _t >= 3.0:
			_stage = "run"
			_t = 0.0
			_begin()
		return false
	if _stage == "run":
		_sample(d)
		if _t >= secs:
			var c: Array = CASES[_case]
			_report("speed=%dx zoom=%.1f" % [c[0], c[1]])
			_case += 1
			if _case >= CASES.size():
				_count_nodes()
				_case = 0
				_set_case()
				_stage = "split"
				_split = {}
				_split_n = 0
				for ch in main.world_root.get_children():
					if ch is CanvasItem:
						_layers.append(ch)
				_layers.append(null)                          # control: nothing hidden (a drift check)
				_layers.append(null)                          # control again at the end
			else:
				_set_case()
				_stage = "warm"
			_t = 0.0
		return false
	if _stage == "split":
		_time_split(d)
		if _t >= 4.0:
			var out := []
			for k in _split:
				out.append("%s=%.3f" % [k, _split[k] / 1000.0 / maxi(1, _split_n)])
			print("PCP SPLIT frames=%d ms_per_frame %s" % [_split_n, " ".join(out)])
			_stage = "lwarm"
			_t = 0.0
		return false
	if _stage == "lwarm":
		if _t >= 1.0:
			_stage = "lrun"
			_t = 0.0
			_begin()
		return false
	if _stage == "lrun":
		_sample(d)
		if _t >= 2.0:
			if _layer < 0:
				_base_ms = _avg_ms()
				_report("layers_base speed=1x zoom=0.5")
			else:
				var n := maxf(1.0, _frames.size())
				var L = _layers[_layer]
				print("PCP LAYER hidden=%s avg_ms=%.2f saves_ms=%.2f draw_calls=%d prims=%d tick=%d world=%s title=%s modal=%s playing=%s cam=%s" % [
					"(none)" if L == null else String(L.name), _avg_ms(), _base_ms - _avg_ms(), int(_acc.dc / n),
					int(_acc.prim / n), s.tick, main.world_root.visible, main.title.visible, main._modal(),
					main.playing, main.camera.position])
				if L != null:
					L.visible = true
			_layer += 1
			if _layer >= _layers.size():
				print("PCP DONE tick=%d" % s.tick)
				return true
			if _layers[_layer] != null:
				_layers[_layer].visible = false
			_stage = "lwarm"
			_t = 0.0
		return false
	return false

## The sprites pass (colony_view.update_sprites, main.prof "sprites") split by part: each part run once more per
## frame on its own, timed (the view parts only set node state from the sim, so a second run changes nothing).
var _split := {}
var _split_n := 0
func _time_split(d: float) -> void:
	var cv = main.colony_view
	if cv == null or s == null:
		return
	var c = s.colony
	_split_n += 1
	var t0 := Time.get_ticks_usec()
	for b in c.buildings:
		cv._update_building(b)
	var t1 := Time.get_ticks_usec()
	for a in c.agents:
		cv._update_agent(a)
	var t2 := Time.get_ticks_usec()
	for cr in s.creatures.list:
		cv._update_creature(cr)
	var t3 := Time.get_ticks_usec()
	if cv.industry != null:
		cv.industry.update(0.0)
	var t4 := Time.get_ticks_usec()
	cv._update_hero()
	var t5 := Time.get_ticks_usec()
	cv._update_ambient(0.0)
	var t6 := Time.get_ticks_usec()
	cv._update_canopy_fade()
	var t7 := Time.get_ticks_usec()
	var ts := [["buildings", t1 - t0], ["agents", t2 - t1], ["creatures", t3 - t2], ["industry", t4 - t3],
		["hero", t5 - t4], ["ambient", t6 - t5], ["canopy", t7 - t6]]
	for e in ts:
		_split[e[0]] = int(_split.get(e[0], 0)) + int(e[1])

func _set_case() -> void:
	var c: Array = CASES[_case]
	s.speed = int(c[0])
	main._set_zoom(float(c[1]))
	main.clock.reset()
