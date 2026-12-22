extends SceneTree
## Army perf ladder (army plan s5, the baseline gate): the whole Sim tick with the EXISTING army core running fights
## inside a real single-player game, so the army's cost is seen against the 33 ms tick budget (30 tps) and its own
## 8 ms share target. Measurement only: no sim/game file is touched.
##   godot --headless --path . -s tools/army_perf_ladder.gd -- [--rungs=none,400,1000,2000,3x400] [--ticks=900]
##         [--warm=60] [--colony=60|bare] [--out=suite_out/army_perf]
## Each rung is a fresh Sim (seed 77) with a 60-person colony (families_simbench's layout; --colony=bare = new game
## only), warmed 600 ticks, then the fights are spawned through the Sim's own command path (`army_spawn` squads of 12
## via Sim.enqueue, plus one `army_focus` point per fight) on grass arenas painted 160+ tiles east of home
## (army_scenarios.arena). Every squad is then sent in with the arena's order helper (ENGAGE, AGGRESSIVE). Sides:
## PLAYER vs BANDIT, 70 % melee (militia / swordsman squads) in front, 30 % archers behind.
## Rungs: "none" = the colony with no army (control); "N" = one fight of N units (N/2 a side); "KxN" = K fights of N
## units each, 130 tiles apart (PvP: several HOT fights in different places at once).
## The army's share is timed exactly: Sim.army is swapped for a subclass whose tick() times super.tick() (same rows,
## same maths; the Sim calls army.tick once per step). Per measured tick: Sim.step() wall time and army.tick() time.
## Lines: "ARMYPERF rung=.. units=.. fights=.. hot=.. warm=.. fighting~.. live_end=.. tick_mean=..ms tick_p95=..ms
## tick_max=..ms army_mean=..ms army_p95=..ms army_max=..ms share=..% tick_p95<33 PASS|OVER army_p95<8 PASS|OVER",
## then "ARMY PERF rungs=.. within=.. over=.. over_list=.. worst_tick_p95=..ms worst_army_p95=..ms". JSON: one file
## per rung plus summary.json in --out. Exit 0 whenever every rung ran (over budget is a finding, not a failure).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")

const TICK_BUDGET_US := 33000      # 30 tps
const ARMY_BUDGET_US := 8000       # the army's share target
const COLONY_WARM := 600
const SQ := 12                     # army_spawn squad size (AD.SQUAD_MAX)
const BLOCKS_PER_ROW := 10         # army_spawn lays a squad out 4 wide x 3 deep; blocks 5 tiles apart
const FIGHT_DX := 130              # tiles between fight centres
const FIGHT_X0 := 160              # first fight centre, tiles east of home

## Sim.army replacement: the same army, with its tick() timed.
class TimedArmy extends "res://sim/army/army.gd":
	var acc_us := 0
	func tick(s) -> void:
		var t0 := Time.get_ticks_usec()
		super(s)
		acc_us += Time.get_ticks_usec() - t0
	var died := {}   # "cause by faction" -> men
	func _die(u: int, by: int, cause: String) -> void:
		var k := "%s by %d" % [cause, faction[by] if by >= 0 else -1]
		died[k] = int(died.get(k, 0)) + 1
		super(u, by, cause)

var AS = null
var _errors := 0

func _init() -> void:
	AS = load("res://tools/army_scenarios.gd")
	if AS == null or not AS.can_instantiate():
		print("ARMY PERF FAIL (tools/army_scenarios.gd does not compile)")
		quit(1)
		return
	var opts := _opts()
	var rungs: PackedStringArray = String(opts.get("rungs", "none,400,1000,2000,3x400")).split(",", false)
	var ticks := int(opts.get("ticks", "900"))
	var warm := int(opts.get("warm", "60"))
	var colony: String = opts.get("colony", "60")
	var out_dir: String = opts.get("out", "suite_out/army_perf")
	var abs_out := out_dir if out_dir.is_absolute_path() else ProjectSettings.globalize_path("res://" + out_dir)
	DirAccess.make_dir_recursive_absolute(abs_out)
	var meta := {"godot": Engine.get_version_info().string, "cpu": OS.get_processor_name(),
		"cores": OS.get_processor_count(), "os": OS.get_name(), "ticks": ticks, "warm": warm, "colony": colony,
		"tick_budget_ms": TICK_BUDGET_US / 1000.0, "army_budget_ms": ARMY_BUDGET_US / 1000.0}
	print("ARMYPERF meta godot=%s cpu=\"%s\" cores=%d ticks=%d warm=%d colony=%s" % [meta.godot, meta.cpu, meta.cores,
		ticks, warm, colony])
	var results: Array = []
	var over: PackedStringArray = []
	var worst_tick := 0
	var worst_army := 0
	if opts.has("host"):   # war-l1: --host = only the civ host step
		_host(ticks, colony)
		return
	for r in rungs:
		var res := _rung(r.strip_edges(), ticks, warm, colony)
		if res.is_empty():
			_errors += 1
			continue
		results.append(res)
		if not res.tick_ok or not res.army_ok:
			over.append(res.rung)
		worst_tick = maxi(worst_tick, int(res.tick_p95_us))
		worst_army = maxi(worst_army, int(res.army_p95_us))
		_write(abs_out.path_join("rung_%s.json" % res.rung), res)
	_write(abs_out.path_join("summary.json"), {"meta": meta, "rungs": results, "over": Array(over)})
	print("ARMY PERF rungs=%d within=%d over=%d over_list=%s worst_tick_p95=%.3fms worst_army_p95=%.3fms errors=%d" % [
		results.size(), results.size() - over.size(), over.size(), ",".join(over) if over.size() > 0 else "-",
		worst_tick / 1000.0, worst_army / 1000.0, _errors])
	quit(0 if _errors == 0 else 1)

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

## The 60-person colony of every rung, warmed, with the timed army.
func _town(ta, colony: String):
	var s = Sim.new()
	s.new_game(77)
	var c = s.colony
	if colony != "bare":
		for k in ["storage", "storage", "farm", "farm", "farm", "farm", "forager"]:
			_place(c, k)
		for i in 10:
			_place(c, "house")
		c.add_colonists(55)
		for b in c.buildings:
			if b.done and int(Defs.bdef(b.kind).get("cap", 0)) > 0:
				c.set_workers(b.id, int(Defs.bdef(b.kind).cap))
	# the timed army in place of the Sim's own (as Sim._reset_survival binds it)
	ta.attach(s)
	ta.sim = null
	s.army = ta
	for i in COLONY_WARM:
		s.step()
	return s

## --host (war-l1): 60 soldiers of a civ at the town against the same 60 as bandits (same kinds, places and orders), five
## times each in turn, plus civ_war's own pass with ten hosts on the road. "CIVHOST" lines; judge the ratio.
func _host(ticks: int, colony: String) -> void:
	var best := [1 << 60, 1 << 60]
	var ends := [0, 0]   # soldiers still on the field: the two runs compare only while both hosts stay
	for round_ in 5:
		for civ in 2:
			var ta := TimedArmy.new()
			var s = _town(ta, colony)
			s.tick = 6 * Defs.DAY_TICKS
			var cid: int = s.civs.civ_ids()[0]
			var cw = s.civ_war
			s.diplo = load("res://sim/civs/diplo.gd").new()
			s.players[0].trade.meet(s, cid, "bench")
			s.raids._next_event = 1 << 50
			s.diplo.opened = 1
			var w: Array = s.diplo._row(s, cid, 0)
			w[1] = 100
			w[5] = 1
			s.diplo._after(s, s.tick)
			s.civs.life.civ[cid].ad = 900000
			s.civs.life.civ[cid].goods = 900000
			s.civs.life.civ[cid].food = 60000000   # (a hungry civ calls its host home)
			s.civs.life.civ[cid].short = 0
			var h: Vector2i = s.colony.home
			var r := {}
			for k in cw.K_INT:
				r[k] = 0
			for k in cw.K_ARR:
				r[k] = []
			r.cid = cid
			r.soldiers = s.civs.life.soldiers_out(cid, 60, 2)
			r.kinds = cw._kinds(1, 60)
			r.tx = h.x
			r.ty = h.y
			r.ex = posmod(h.x + 40, Defs.WORLD_W)
			r.ey = h.y
			cw._arrive(s, r, s.tick)
			if civ == 1:
				r.tx = posmod(h.x + Defs.WORLD_W / 2, Defs.WORLD_W)   # (never "at the town": it must not rob and leave mid-run)
				cw.rows[cid] = r
			else:   # the same people as bandits
				var men: Array = []   # (spawned anew: the spatial index keeps the faction a row was born with)
				for u in ta.n:
					if ta.is_live(u) and ta.faction[u] == 3 + cid:
						men.append([ta.kind[u], ta.x[u], ta.y[u], r.squads.find(ta.squad[u])])
						ta.kill(u)
				var bs: Array = []
				for sq in r.squads:
					bs.append(ta.squads.create(1))
					ta.squads.stance[bs.back()] = 2
				for m in men:
					ta.ammomax[ta.spawn(m[0], 1, m[1], m[2], bs[m[3]])] = 0
				for sq in bs:
					ta.set_order(sq, 1, h.x, h.y)
				ta.died.clear()
			for i in 30:
				s.step()
			var t0 := Time.get_ticks_usec()
			for i in ticks:
				s.step()
			var us := (Time.get_ticks_usec() - t0) / maxi(1, ticks)
			best[civ] = mini(best[civ], us)
			ends[civ] = ta.live
			if round_ == 0:
				var sts := {}
				var facs := {}
				for u in ta.n:
					sts[ta.state[u]] = int(sts.get(ta.state[u], 0)) + 1
					facs[ta.faction[u]] = int(facs.get(ta.faction[u], 0)) + 1
				print("CIVHOST field army_us=%d hot=%d warm=%d states=%s factions=%s died=%s lead=%d,%d home=%d,%d" % [ta.acc_us / maxi(1, ticks),
					ta.n_hot, ta.n_warm, sts, facs, ta.died, ta.x[0] / 256, ta.y[0] / 256, h.x, h.y])
			if civ == 1 and round_ == 0:
				var i: Dictionary = cw.host_info(cid)
				print("CIVHOST host state=%d soldiers=%d lost=%d hungry=%d war=%d news=%s" % [i.state, i.soldiers, i.lost,
					s.civs.life.civ[cid].short, w[5], s.players[0].trade.news.slice(-3).map(func(e): return e.text)])
			print("CIVHOST round=%d %s units=60 live_end=%d tick_mean=%dus" % [round_, "civ" if civ == 1 else "bandits", ta.live, us])
			if round_ == 0 and civ == 1:   # ten hosts on the road
				for k in 10:
					var q: Dictionary = r.duplicate(true)
					q.cid = s.civs.civ_ids()[k % s.civs.civ_ids().size()]
					q.state = 2
					q.arrive_tick = 1 << 50
					cw.rows[int(q.cid)] = q
					s.diplo._row(s, int(q.cid), 0)[5] = 1
				var t1 := Time.get_ticks_usec()
				for i in 1000:
					cw.step(s)
				print("CIVHOST road hosts=%d pass=%.1fus (every 30 ticks)" % [cw.rows.size(), (Time.get_ticks_usec() - t1) / 1000.0])
	if absi(ends[0] - ends[1]) > 6 or ends[1] == 0:
		print("CIVHOST BAD: %d bandits and %d soldiers left, not the same fight" % ends)
	print("CIVHOST SUMMARY bandits=%dus civ=%dus ratio=%.3f" % [best[0], best[1], float(best[1]) / maxi(1, best[0])])
	quit(0)

## "none" -> [0, 0]; "400" -> [1, 400]; "3x400" -> [3, 400] (fights, units per fight).
func _parse(r: String) -> PackedInt32Array:
	if r == "none":
		return PackedInt32Array([0, 0])
	if "x" in r:
		var p := r.split("x")
		return PackedInt32Array([maxi(1, int(p[0])), maxi(2, int(p[1]))])
	return PackedInt32Array([1, maxi(2, int(r))])

func _rung(r: String, ticks: int, warm: int, colony: String) -> Dictionary:
	var fu := _parse(r)
	var fights := fu[0]
	var per := fu[1]
	var t_build := Time.get_ticks_msec()
	var ta := TimedArmy.new()
	var s = _town(ta, colony)
	var c = s.colony
	# fights: arenas, then the spawn + focus commands through the Sim's queue
	var plan: Array = []    # per squad, in command order: [fight, side, target tile x, target tile y]
	var centers: Array = []
	var hx: int = c.home.x
	var hy: int = c.home.y
	for f in fights:
		var cx := posmod(hx + FIGHT_X0 + f * FIGHT_DX, Defs.WORLD_W)
		var cy := hy
		centers.append([cx, cy])
		var side_n := per / 2
		var rows := (_squads_of(side_n) + BLOCKS_PER_ROW - 1) / BLOCKS_PER_ROW
		AS.arena(s.world, cx, cy, BLOCKS_PER_ROW * 5 / 2 + 12, rows * 4 + 14)
		_side(s, plan, f, AS.SIDE_A, side_n, cx, cy, 1)
		_side(s, plan, f, AS.SIDE_B, per - side_n, cx, cy, -1)
	if fights > 0:
		s.enqueue({"type": "army_focus", "tick": s.tick, "points": centers.slice(0, AD.FOCUS_MAX)})
	s.step()   # applies the queue (army_spawn / army_focus run in Sim._apply)
	var a = s.army
	if a != ta or a.squads.n != plan.size() or a.live != fights * per:
		print("ARMYPERF rung=%s FAIL (spawned squads=%d of %d, live=%d of %d)" % [r, a.squads.n, plan.size(), a.live,
			fights * per])
		return {}
	for sq in plan.size():
		var p: Array = plan[sq]
		AS.order(a, sq, AD.Op.ENGAGE, p[2], p[3], AD.Stance.AGGRESSIVE)
	var build_ms := Time.get_ticks_msec() - t_build
	for i in maxi(0, warm - 1):
		s.step()
	var hot0: int = a.n_hot
	var warm0: int = a.n_warm
	var tick_s := PackedInt32Array()
	var army_s := PackedInt32Array()
	tick_s.resize(ticks)
	army_s.resize(ticks)
	var fight_sum := 0
	var fight_n := 0
	for t in ticks:
		ta.acc_us = 0
		var t0 := Time.get_ticks_usec()
		s.step()
		tick_s[t] = Time.get_ticks_usec() - t0
		army_s[t] = ta.acc_us
		if (t & 31) == 0 and a.live > 0:
			fight_n += 1
			for u in a.n:
				if a.state[u] == AD.St.FIGHT:
					fight_sum += 1
	var ts := _stats(tick_s)
	var ar := _stats(army_s)
	var share: float = 100.0 * ar.sum / maxf(1.0, ts.sum)
	var res := {"rung": r, "units": fights * per, "fights": fights, "per_fight": per, "squads": plan.size(),
		"hot": hot0, "warm": warm0, "fighting": fight_sum / maxi(1, fight_n), "live_end": a.live, "ticks": ticks,
		"tick_mean_us": ts.mean, "tick_p95_us": ts.p95, "tick_max_us": ts.max,
		"army_mean_us": ar.mean, "army_p95_us": ar.p95, "army_max_us": ar.max, "army_share_pct": snappedf(share, 0.1),
		"tick_ok": ts.p95 < TICK_BUDGET_US, "army_ok": ar.p95 < ARMY_BUDGET_US, "build_ms": build_ms,
		"pop": c.population()}
	# end-of-rung state hashes (after the timed loop, so never timed): the army's canonical rows and the whole Sim.
	# A perf-only change must leave both identical on every rung.
	var ahash: int = hash(a.canonical())
	var shash: int = s.state_hash()
	res["army_hash"] = ahash
	res["state_hash"] = shash
	print("ARMYPERF rung=%s units=%d fights=%d hot=%d warm=%d fighting~%d live_end=%d tick_mean=%.3fms tick_p95=%.3fms tick_max=%.3fms army_mean=%.3fms army_p95=%.3fms army_max=%.3fms share=%.1f%% tick_p95<33 %s army_p95<8 %s ahash=%d shash=%d" % [
		r, res.units, fights, hot0, warm0, res.fighting, a.live, ts.mean / 1000.0, ts.p95 / 1000.0, ts.max / 1000.0,
		ar.mean / 1000.0, ar.p95 / 1000.0, ar.max / 1000.0, share, "PASS" if res.tick_ok else "OVER",
		"PASS" if res.army_ok else "OVER", ahash, shash])
	return res

func _squads_of(n: int) -> int:
	return (n + SQ - 1) / SQ

## One side of a fight: ceil(n / 12) `army_spawn` squads in blocks (4 x 3 tiles, 5 apart, BLOCKS_PER_ROW a row),
## melee squads in the front rows, archers behind. back = +1: south of the centre facing north; -1: the mirror.
func _side(s, plan: Array, f: int, fac: int, n: int, cx: int, cy: int, back: int) -> void:
	var nsq := _squads_of(n)
	var melee := (nsq * 7 + 9) / 10
	var left := n
	for i in nsq:
		var here := mini(SQ, left)
		left -= here
		var kind := "archer" if i >= melee else ("militia" if (i & 1) == 0 else "swordsman")
		var col := i % BLOCKS_PER_ROW
		var row := i / BLOCKS_PER_ROW
		var x0 := cx - BLOCKS_PER_ROW * 5 / 2 + col * 5
		# south side grows down from cy + 3; north side grows up from cy - 6 (a block is 3 deep, laid downward)
		var y0 := cy + 3 + row * 4 if back > 0 else cy - 6 - row * 4
		s.enqueue({"type": "army_spawn", "tick": s.tick, "kind": kind, "faction": fac, "x": posmod(x0, Defs.WORLD_W),
			"y": y0, "n": here, "squad": -2})
		plan.append([f, fac, cx, cy - 3 * back])

func _stats(v: PackedInt32Array) -> Dictionary:
	var sum := 0
	var mx := 0
	for x in v:
		sum += x
		mx = maxi(mx, x)
	var so := v.duplicate()
	so.sort()
	var p95: int = so[mini(so.size() - 1, so.size() * 95 / 100)] if so.size() > 0 else 0
	return {"sum": sum, "mean": sum / maxi(1, v.size()), "p95": p95, "max": mx}

func _write(path: String, d: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		print("ARMYPERF cannot write %s (%d)" % [path, FileAccess.get_open_error()])
		_errors += 1
		return
	f.store_string(JSON.stringify(d, "  "))
	f.close()

## families_simbench's placement: a 3-tile grid around home.
func _place(c, kind: String) -> int:
	for off: Vector2i in c._rings(20):
		if maxi(absi(off.x), absi(off.y)) < 3 or posmod(off.x, 3) != 0 or posmod(off.y, 3) != 0:
			continue
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0
