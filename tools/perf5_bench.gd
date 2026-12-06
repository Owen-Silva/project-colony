extends SceneTree
## Lane perf5: sim tick cost per seed, driven by the balance player (tests/test_balance.gd Player: Chill, the scripted
## human-paced player + hero, 50 game min). Headless, no view. Per run: worst / p99 / p99.9 / mean Sim.step usec and
## the state hash at the end (plus at every quarter, to place a divergence). Per seed, with --reps >= 2: the ticks that
## are slow in EVERY rep (min over reps, so one OS preemption is not a spike) with what ran in them (Sim.prof parts,
## Colony.prof parts, path searches, creature reach checks, chunk gens, the slowest command; with PERF5_SUB=1 and the
## diagnosis wrappers applied, usec per sim function).
## godot --headless --path . -s tools/perf5_bench.gd [-- --seeds=1-16|1,4,9 --reps=2 --minutes=50 --top=5]
## Cloud: tools/cloud_perf5_bench.sh (A/B against a bundled base tree in the same job).

const TB = preload("res://tests/test_balance.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Creatures = preload("res://sim/creatures.gd")
const Colony = preload("res://sim/colony.gd")

const KEEP_US := 1200        # ticks at least this slow keep their breakdown
## PERF5_SUB=1 and tools/p5prof.gd present: per-function usec of the slow ticks (diagnosis wrappers, never committed).
const SUB_NAMES := {0: "placement_error", 1: "gather_count", 2: "_enclosed", 3: "_cut_off", 4: "place_checked",
	5: "_gather_reach", 6: "_find_gather", 7: "_think", 8: "_move", 9: "_think_idle", 10: "_think_worker", 11: "_arrive",
	12: "_work", 13: "_tick_s3", 14: "_tick_health", 15: "_tick_regrow", 16: "_tick_ranches", 17: "_tick_growth",
	20: "pf_labels", 21: "pf_reach_area", 22: "pf_area_sig", 23: "pf_connected", 24: "pf_warm", 25: "pf_find_dict",
	26: "pf_border", 27: "pf_flood", 30: "find_haul", 31: "explore_step", 32: "trade_step", 33: "families_step",
	34: "orders_tick", 35: "civs_step", 36: "creatures_reach"}
var prof_script = null

func _initialize() -> void:
	var seeds: Array = []
	var reps := 2
	var minutes := 50
	var top := 5
	var tag := OS.get_environment("PERF5_TAG")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			seeds = _parse_seeds(a.split("=")[1])
		elif a.begins_with("--reps="):
			reps = maxi(1, int(a.split("=")[1]))
		elif a.begins_with("--minutes="):
			minutes = int(a.split("=")[1])
		elif a.begins_with("--top="):
			top = int(a.split("=")[1])
	if seeds.is_empty():
		seeds = _parse_seeds("1-16")
	var ticks := 30 * 60 * minutes
	if OS.get_environment("PERF5_SUB") == "1" and ResourceLoader.exists("res://tools/p5prof.gd"):
		prof_script = load("res://tools/p5prof.gd")
		prof_script.on = true
		prof_script.add(0, 0)
	if OS.get_environment("PERF5_VERIFY") == "1":   # lane perf5-co: Colony re-checks every memo answer kept across a change
		_script_obj("res://sim/colony.gd").set("reach_verify", true)
	print("P5 start tag=%s seeds=%s reps=%d minutes=%d calib_us=%d" % [tag, seeds, reps, minutes, TB.Player._calib()])
	for sd in seeds:
		var runs: Array = []
		for r in reps:
			var res := _run(sd, ticks)
			runs.append(res)
			var st := _stats(res.us)
			print("P5 run tag=%s seed=%d rep=%d worst=%d t=%d p99=%d p999=%d mean=%.2f hash=%d q=%s calib_us=%d ms=%d" % [tag, sd, r,
				st.worst, st.worst_t, st.p99, st.p999, st.mean, res.hash, res.qh, TB.Player._calib(), res.ms])
			if res.has("memo"):
				print("P5 memo tag=%s seed=%d rep=%d stats=%s extra=%s" % [tag, sd, r, res.memo, res.get("extra", {})])
		if reps < 2:
			continue
		# Per tick: the fastest of the reps (the work the tick really has).
		var mn := PackedInt32Array(runs[0].us)
		for r in range(1, reps):
			var u: PackedInt32Array = runs[r].us
			for i in mn.size():
				if u[i] < mn[i]:
					mn[i] = u[i]
		var st := _stats(mn)
		var same := true
		for r in range(1, reps):
			same = same and runs[r].hash == runs[0].hash
		print("P5 seed tag=%s seed=%d minworst=%d t=%d minp99=%d minp999=%d minmean=%.2f reps_same_hash=%s" % [tag, sd, st.worst,
			st.worst_t, st.p99, st.p999, st.mean, same])
		var idx: Array = []
		for i in mn.size():
			if mn[i] >= KEEP_US:
				idx.append(i)
		idx.sort_custom(func(a, b): return mn[a] > mn[b])
		for k in mini(top, idx.size()):
			var i: int = idx[k]
			var us_all: Array = []
			for r in reps:
				us_all.append(runs[r].us[i])
			# breakdown from the rep where this tick was fastest (least noise)
			var best_r := 0
			for r in reps:
				if runs[r].us[i] < runs[best_r].us[i]:
					best_r = r
			print("P5 top tag=%s seed=%d t=%d min=%d us=%s %s" % [tag, sd, i, mn[i], us_all, runs[best_r].info.get(i, {})])
	print("P5 done tag=%s" % tag)
	quit(0)

static func _parse_seeds(spec: String) -> Array:
	var out: Array = []
	for part in spec.split(","):
		if part.contains("-"):
			var ab := part.split("-")
			for v in range(int(ab[0]), int(ab[1]) + 1):
				out.append(v)
		elif part != "":
			out.append(int(part))
	return out

static func _stats(u: PackedInt32Array) -> Dictionary:
	var s := u.duplicate()
	s.sort()
	var n := s.size()
	var tot := 0
	var worst_t := 0
	for i in n:
		tot += u[i]
		if u[i] > u[worst_t]:
			worst_t = i
	return {"worst": s[n - 1], "worst_t": worst_t, "p99": s[int(n * 0.99)], "p999": s[int(n * 0.999)],
		"mean": float(tot) / n}

## Player.run's loop (tests/test_balance.gd), minus its metrics, plus per-tick timing of Sim.step.
func _run(sd: int, ticks: int) -> Dictionary:
	var t_start := Time.get_ticks_msec()
	var memo0 = _script_obj("res://sim/colony.gd").get("reach_stats")
	if memo0 != null:
		memo0 = memo0.duplicate()
	var p = TB.Player.new(sd, Defs.Difficulty.CHILL)
	var s: Sim = p.s
	var us := PackedInt32Array()
	us.resize(ticks)
	var info := {}
	var qh: Array = []
	for i in ticks:
		if i % TB.THINK_TICKS == 0:
			p._think()
		Pathfind.fail_log.clear()
		p._hero()
		Pathfind.fail_log.clear()
		var pf0 := [Pathfind.calls, Pathfind.fails, Pathfind.expanded_total, Pathfind.usec_total, s.world.gen_count,
			Creatures.reach_usec, Pathfind.oracle_usec, Pathfind.relabels]
		var a0: PackedInt64Array = prof_script.acc.duplicate() if prof_script != null else PackedInt64Array()
		var m0 = _script_obj("res://sim/colony.gd").get("reach_stats")
		if m0 != null:
			m0 = m0.duplicate()
		var u0 := Time.get_ticks_usec()
		s.step()
		var d := Time.get_ticks_usec() - u0
		us[i] = d
		if d >= KEEP_US:
			info[i] = {"paths": Pathfind.calls - pf0[0], "fails": Pathfind.fails - pf0[1], "exp": Pathfind.expanded_total - pf0[2],
				"path_us": Pathfind.usec_total - pf0[3], "gen": s.world.gen_count - pf0[4], "reach_us": Creatures.reach_usec - pf0[5],
				"orc_us": Pathfind.oracle_usec - pf0[6], "relab": Pathfind.relabels - pf0[7], "memo": _delta(m0, _script_obj("res://sim/colony.gd").get("reach_stats")),
				"sim": Array(Sim.prof),
				"col": Array(Colony.prof), "cmd": Sim.prof_cmd, "t30": i % 30, "night": s.is_night(), "pop": s.colony.population(),
				"nb": s.colony.buildings.size()}
			if prof_script != null:
				var sub := {}
				var a1: PackedInt64Array = prof_script.acc
				for k in a1.size():
					if a1[k] - a0[k] >= 50:
						sub[SUB_NAMES.get(k, str(k))] = a1[k] - a0[k]
				info[i]["sub"] = sub
		Pathfind.fail_log.clear()
		if s.tick % 64 == 0:
			s.events.clear()
		p._note()
		if (i + 1) % (ticks / 4) == 0:
			qh.append(s.state_hash())
	var res := {"us": us, "info": info, "hash": s.state_hash(), "qh": qh, "ms": Time.get_ticks_msec() - t_start}
	var ms = _script_obj("res://sim/colony.gd").get("reach_stats")
	if ms != null:
		res.memo = _delta(memo0, ms)
	var hx = _script_obj("res://sim/creatures.gd").get("dbg_herd")      # (a temporary diagnosis patch, if present)
	if hx != null:
		res.extra = hx.duplicate()
		hx.clear()
	return res

## A script as a plain Object: `get`/`set` of a static var that one side of an A/B may not have (null / no-op).
static func _script_obj(path: String) -> Object:
	return load(path)

## b - a per element ([] when either is missing).
static func _delta(a, b) -> Array:
	if a == null or b == null:
		return []
	var out: Array = []
	for i in mini(a.size(), b.size()):
		out.append(b[i] - a[i])
	return out
