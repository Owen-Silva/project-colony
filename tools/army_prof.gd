extends SceneTree
## Army perf breakdown (measurement only, never part of the game): builds a perf layout (tools/army_scenarios.gd
## build_perf), copies it into a subclass of the army whose hot methods are wrapped with wall-clock timers, ticks it
## and prints exclusive microseconds per tick for each method (avg over all ticks, and over the slowest 1 % of
## ticks), with call counts. Wrapping costs ~1 us per call (see the "calib" line); counts show where it adds up.
##   godot --headless --path . -s tools/army_prof.gd -- [--perf=400,2000] [--giant=1000,2000] [--perf-ticks=900]

const AD = preload("res://sim/army/army_defs.gd")
const NAMES := ["tick(self)", "_classify", "_rebuild_lists", "morale_tick", "_think", "_act", "_pick", "_take_slot",
	"_target_ok", "_order_goal", "strike", "strike_terms", "_suppress", "_clear_attackers", "_step", "_enter",
	"_los_now", "_down", "_die", "rout", "_slots_full", "shock_squad", "_pick_walled"]

class P extends "res://sim/army/army.gd":
	var ex := PackedInt64Array()    # exclusive usec per method (this tick)
	var ct := PackedInt64Array()    # calls per method (this tick)
	var _kid := 0
	func _w0() -> int:
		var s := _kid
		_kid = 0
		return s
	func _w1(i: int, t0: int, saved: int) -> void:
		var dt := Time.get_ticks_usec() - t0
		ex[i] += dt - _kid
		ct[i] += 1
		_kid = saved + dt
	func tick(s) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super.tick(s); _w1(0, t0, sv)
	func _classify() -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._classify(); _w1(1, t0, sv)
	func _rebuild_lists() -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._rebuild_lists(); _w1(2, t0, sv)
	func morale_tick(u: int, secs: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super.morale_tick(u, secs); _w1(3, t0, sv)
	func _think(u: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._think(u); _w1(4, t0, sv)
	func _act(u: int, dt: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._act(u, dt); _w1(5, t0, sv)
	func _pick(u: int, acq: int, det: int) -> int:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); var r := super._pick(u, acq, det); _w1(6, t0, sv); return r
	func _take_slot(u: int, v: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._take_slot(u, v); _w1(7, t0, sv)
	func _target_ok(u: int, v: int, op: int) -> bool:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); var r := super._target_ok(u, v, op); _w1(8, t0, sv); return r
	func _order_goal(u: int, sq: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._order_goal(u, sq); _w1(9, t0, sv)
	func strike(u: int, v: int, d2: int, fallback: bool) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super.strike(u, v, d2, fallback); _w1(10, t0, sv)
	func strike_terms(u: int, v: int, d2: int, fallback: bool) -> PackedInt32Array:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); var r := super.strike_terms(u, v, d2, fallback); _w1(11, t0, sv); return r
	func _suppress(v: int, amount: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._suppress(v, amount); _w1(12, t0, sv)
	func _clear_attackers(v: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._clear_attackers(v); _w1(13, t0, sv)
	func _step(u: int, tx: int, ty: int, dt: int) -> bool:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); var r := super._step(u, tx, ty, dt); _w1(14, t0, sv); return r
	func _enter(u: int, nx: int, ny: int) -> bool:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); var r := super._enter(u, nx, ny); _w1(15, t0, sv); return r
	func _los_now(u: int, v: int) -> bool:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); var r := super._los_now(u, v); _w1(16, t0, sv); return r
	func _down(v: int, by: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._down(v, by); _w1(17, t0, sv)
	func _die(u: int, by: int, cause: String) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super._die(u, by, cause); _w1(18, t0, sv)
	func rout(u: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super.rout(u); _w1(19, t0, sv)
	func _slots_full(v: int) -> bool:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); var r := super._slots_full(v); _w1(20, t0, sv); return r
	func shock_squad(sq: int, amount: int) -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); super.shock_squad(sq, amount); _w1(21, t0, sv)
	func _pick_walled(u: int, nc: int) -> int:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); var r := super._pick_walled(u, nc); _w1(22, t0, sv); return r
	func calib() -> void:
		var sv := _w0(); var t0 := Time.get_ticks_usec(); _w1(0, t0, sv)

func _init() -> void:
	var AS = load("res://tools/army_scenarios.gd")
	if AS == null or not AS.can_instantiate():
		print("PROF FAIL (tools/army_scenarios.gd does not compile)")
		quit(1)
		return
	var opts := {}
	for s in OS.get_cmdline_user_args():
		if s.begins_with("--"):
			var kv := s.substr(2).split("=", true, 1)
			opts[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var ticks := int(opts.get("perf-ticks", "900"))
	for spec in [["perf", false], ["giant", true]]:
		if not opts.has(spec[0]):
			continue
		for s in String(opts[spec[0]]).split(","):
			if int(s) > 0:
				_one(AS, int(s), spec[1], ticks)
	print("PROF DONE")
	quit(0)

func _one(AS, units: int, giant: bool, ticks: int) -> void:
	var c: Dictionary = AS.build_perf(units, giant)
	var p := P.new()
	p.attach_world(c.world)
	p.from_dict(c.army.to_dict())
	var nm := NAMES.size()
	p.ex.resize(nm)
	p.ct.resize(nm)
	# calibration: cost of one empty wrapped call (lands in the caller's exclusive time)
	var tc := Time.get_ticks_usec()
	for i in 10000:
		p.calib()
	var calib_ns := (Time.get_ticks_usec() - tc) / 10
	var per_tick: Array = []      # [total usec, ex copy, ct copy]
	var hist := PackedInt64Array()   # state * 2 + (0 hot, 1 warm); 14 = routers at their goal; 15 = standing fighters
	hist.resize(16)
	for t in 60 + ticks:
		p.ex.fill(0)
		p.ct.fill(0)
		p._kid = 0
		var t0 := Time.get_ticks_usec()
		p.tick(null)
		var dt := Time.get_ticks_usec() - t0
		if t >= 60:
			per_tick.append([dt, p.ex.duplicate(), p.ct.duplicate(), t])
			for u in p.n:
				var st: int = p.state[u]
				hist[st * 2 + (0 if p.lod[u] == AD.Lod.HOT else 1)] += 1
				if st == AD.St.ROUT and p.x[u] == p.gx[u] and p.y[u] == p.gy[u]:
					hist[14] += 1
				elif st == AD.St.FIGHT and p.stand[u] == 1:
					hist[15] += 1
	var tag := "%s%d" % ["giant" if giant else "groups", units]
	var win := ""     # mean usec per 60-tick window (when in the fight the cost sits)
	for w0 in range(0, per_tick.size(), 60):
		var sw := 0
		var nw := 0
		for k in range(w0, mini(per_tick.size(), w0 + 60)):
			sw += int(per_tick[k][0])
			nw += 1
		win += " %d" % (sw / maxi(1, nw))
	print("PROF %s windows of 60 ticks (usec):%s" % [tag, win])
	_report(tag + " all", per_tick, nm, p)
	per_tick.sort_custom(func(a, b): return a[0] > b[0])
	_report(tag + " p99set", per_tick.slice(0, maxi(1, per_tick.size() / 100)), nm, p)
	var ticks_s := ""
	for i in mini(10, per_tick.size()):
		ticks_s += " %d:%d" % [per_tick[i][3], per_tick[i][0]]
	var hs := ""
	for st in 7:
		hs += " %s=%.0f/%.0f" % [AD.STATE_NAMES[st], float(hist[st * 2]) / ticks, float(hist[st * 2 + 1]) / ticks]
	print("PROF %s states hot/warm per tick:%s rout_at_goal=%.0f standing=%.0f" % [tag, hs, float(hist[14]) / ticks, float(hist[15]) / ticks])
	print("PROF %s calib=%dns/wrapped call  slowest ticks (tick:usec)%s" % [tag, calib_ns, ticks_s])

func _report(tag: String, rows: Array, nm: int, p) -> void:
	var ex := PackedInt64Array(); ex.resize(nm)
	var ct := PackedInt64Array(); ct.resize(nm)
	var tot := 0
	for r in rows:
		tot += int(r[0])
		for i in nm:
			ex[i] += r[1][i]
			ct[i] += r[2][i]
	var k := maxi(1, rows.size())
	var order := range(nm)
	order.sort_custom(func(a, b): return ex[a] > ex[b])
	var s := "PROF %s n=%d tick=%.1fus hot=%d warm=%d:" % [tag, rows.size(), float(tot) / k, p.n_hot, p.n_warm]
	for i in order:
		if ct[i] == 0:
			continue
		s += " %s=%.1fus/%.1f" % [NAMES[i], float(ex[i]) / k, float(ct[i]) / k]
	print(s)
