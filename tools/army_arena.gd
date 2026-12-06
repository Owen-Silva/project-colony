extends SceneTree
## Army arena harness (stage 5, lane A1). Runs the tactical scenarios of tools/army_scenarios.gd in HOT and/or
## WARM detail and the perf layouts, prints one line per result and a final "ARENA OK" or "ARENA FAIL".
##   godot --headless --path . -s tools/army_arena.gd -- --scenario=all|name[,name] --lod=hot|warm|both
##         [--offsets=8] [--perf=50,200,400,1000,2000] [--giant=1000,2000] [--perf-ticks=900] [--verbose]
## Each scenario runs at start offsets 0..offsets-1 per LOD (army_scenarios.sweep; one run is chaotic). Lines: SCN =
## the single run at offset 0; SWP = wins per side over the offsets and the mean alive / downed per side; LOD = the
## single-run comparison (info only) and the mean comparison (decides).
## Pass rules: the expected side wins EVERY offset in each LOD; WARM has the same majority winner as HOT and its MEAN
## alive per side within max(1, 15 % of that side's initial size) of HOT's (lod_close_mean); no attacker kind can drop
## any defender kind in under 3 hits. Perf lines are measurements (avg / p99 / worst ms per Army.tick), checked
## against the budget only for <= 400 units (avg < 1.2 ms, p99 < 2.0 ms) and reported for the rest.

var AS = null
const AD = preload("res://sim/army/army_defs.gd")

var _fail := 0

func _init() -> void:
	AS = load("res://tools/army_scenarios.gd")
	if AS == null or not AS.can_instantiate():
		print("ARENA FAIL (tools/army_scenarios.gd does not compile)")
		quit(1)
		return
	var opts := _opts()
	if opts.has("trace"):
		AS.trace = int(opts.trace)
	var scen: String = opts.get("scenario", "")
	var lodn: String = opts.get("lod", "both")
	if scen != "":
		var list: PackedStringArray = AS.names() if scen == "all" else scen.split(",")
		_scenarios(list, lodn, opts.has("verbose"), int(opts.get("offsets", str(AS.OFFSETS))))
		if scen == "all":
			_hits()
	if opts.has("perf"):
		_perf(opts.perf, false, int(opts.get("perf-ticks", "900")))
	if opts.has("giant"):
		_perf(opts.giant, true, int(opts.get("perf-ticks", "900")))
	print("ARENA OK" if _fail == 0 else "ARENA FAIL (%d)" % _fail)
	quit(0 if _fail == 0 else 1)

func _opts() -> Dictionary:
	var out := {}
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		args = OS.get_cmdline_args()
	for s in args:
		if not s.begins_with("--"):
			continue
		var kv := s.substr(2).split("=", true, 1)
		out[kv[0]] = kv[1] if kv.size() > 1 else "1"
	return out

func _side(s: int) -> String:
	return "A" if s == 0 else ("B" if s == 1 else "-")

func _scenarios(list: PackedStringArray, lodn: String, verbose: bool, n: int) -> void:
	for nm in list:
		var res := {}
		var swp := {}
		for l in [AD.Lod.HOT, AD.Lod.WARM]:
			if (l == AD.Lod.HOT and lodn == "warm") or (l == AD.Lod.WARM and lodn == "hot"):
				continue
			var t0 := Time.get_ticks_msec()
			var sw = AS.sweep(nm, l, n)
			if typeof(sw) != TYPE_DICTIONARY or not sw.has("ok"):
				_fail += 1
				print("SCN %-9s %s FAIL (no result: script error)" % [nm, "HOT " if l == AD.Lod.HOT else "WARM"])
				continue
			swp[l] = sw
			var r: Dictionary = sw.runs[0]
			res[l] = r
			print("SCN %-9s %s winner=%s expect=%s up=%d/%d alive=%d/%d init=%d/%d ticks=%d walls_broken=%d  (single run, offset 0; %s)" % [nm,
				"HOT " if l == AD.Lod.HOT else "WARM", _side(r.winner), _side(r.expect), r.up[0], r.up[1], r.alive[0], r.alive[1],
				r.initial[0], r.initial[1], r.ticks, r.walls_broken, r.note])
			if not sw.ok:
				_fail += 1
			var per := ""
			for q in sw.runs:
				per += " %d/%d%s" % [q.alive[0], q.alive[1], _side(q.winner).to_lower()]
			print("SWP %-9s %s wins A%d B%d draw%d of %d, mean alive %d.%d/%d.%d, mean down %d.%d/%d.%d |%s | %dms %s" % [nm,
				"HOT " if l == AD.Lod.HOT else "WARM", sw.wins[0], sw.wins[1], sw.wins[2], sw.n, sw.mean10[0] / 10, sw.mean10[0] % 10,
				sw.mean10[1] / 10, sw.mean10[1] % 10, sw.down10[0] / 10, sw.down10[0] % 10, sw.down10[1] / 10, sw.down10[1] % 10, per,
				Time.get_ticks_msec() - t0, "PASS" if sw.ok else ("FAIL (%s)" % sw.why if sw.why != "" else "FAIL (expected %s in every run)" % _side(sw.expect))])
		if swp.has(AD.Lod.HOT) and swp.has(AD.Lod.WARM):
			var h: Dictionary = swp[AD.Lod.HOT]
			var w: Dictionary = swp[AD.Lod.WARM]
			var one: bool = AS.lod_close(res[AD.Lod.HOT], res[AD.Lod.WARM])
			print("LOD %-9s single run (info): alive hot %d/%d warm %d/%d %s" % [nm, res[AD.Lod.HOT].alive[0], res[AD.Lod.HOT].alive[1],
				res[AD.Lod.WARM].alive[0], res[AD.Lod.WARM].alive[1], "close" if one else "apart"])
			var ok: bool = AS.lod_close_mean(h, w)
			if not ok:
				_fail += 1
			print("LOD %-9s mean of %d: winner hot %s warm %s, alive hot %d.%d/%d.%d warm %d.%d/%d.%d tol %d/%d %s" % [nm, h.n,
				_side(h.winner), _side(w.winner), h.mean10[0] / 10, h.mean10[0] % 10, h.mean10[1] / 10, h.mean10[1] % 10,
				w.mean10[0] / 10, w.mean10[0] % 10, w.mean10[1] / 10, w.mean10[1] % 10, maxi(1, int(h.initial[0]) * 15 / 100),
				maxi(1, int(h.initial[1]) * 15 / 100), "PASS" if ok else "FAIL"])

func _hits() -> void:
	var h: Dictionary = AS.hit_table()
	var ok: bool = int(h.min_hits) >= 3 and int(h.min_back_pml) > 0
	if not ok:
		_fail += 1
	print("HITS fewest hits to drop any kind with every bonus stacked: %d (%s); weakest share landing: %d per mille (%s) %s" % [
		h.min_hits, h.min_pair, h.min_back_pml, h.back_pair, "PASS" if ok else "FAIL"])

func _perf(spec: String, giant: bool, ticks: int) -> void:
	for s in spec.split(","):
		var units := int(s)
		if units <= 0:
			continue
		var c: Dictionary = AS.build_perf(units, giant)
		var a = c.army
		var samples := PackedInt32Array()
		var fight_sum := 0
		var hot0 := 0
		var warm0 := 0
		for t in 60 + ticks:
			var t0 := Time.get_ticks_usec()
			a.tick(null)
			var dt := Time.get_ticks_usec() - t0
			if t == 60:
				hot0 = a.n_hot
				warm0 = a.n_warm
			if t >= 60:
				samples.append(dt)
				if (t & 31) == 0:
					for u in a.n:
						if a.state[u] == AD.St.FIGHT:
							fight_sum += 1
		var sum := 0
		var worst := 0
		for v in samples:
			sum += v
			worst = maxi(worst, v)
		var sorted := samples.duplicate()
		sorted.sort()
		var p99: int = sorted[mini(sorted.size() - 1, sorted.size() * 99 / 100)]
		var avg_us := sum / maxi(1, samples.size())
		var fights := fight_sum / maxi(1, (ticks + 31) / 32)
		var budget := ""
		if not giant and units <= 400:
			var ok := avg_us < 1200 and p99 < 2000
			budget = " budget(avg<1.2,p99<2.0) %s" % ("PASS" if ok else "OVER")
		print("PERF %s units=%d groups=%d hot=%d warm=%d fighting~%d live_end=%d avg=%.3fms p99=%.3fms worst=%.3fms over %d ticks%s" % [
			"giant" if giant else "groups", units, c.groups, hot0, warm0, fights, a.live, avg_us / 1000.0, p99 / 1000.0,
			worst / 1000.0, ticks, budget])
	# no army at all: the early-out
	var e = load("res://sim/army/army.gd").new()
	var t1 := Time.get_ticks_usec()
	for i in 1000:
		e.tick(null)
	print("PERF empty army: %.4f ms per tick" % ((Time.get_ticks_usec() - t1) / 1000.0 / 1000.0))
