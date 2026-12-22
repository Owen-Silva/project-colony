extends SceneTree
## v0.2.1 lane L17 bench (research/army-modern.md 9.3, army-plan.md 5). Measures, judges against the plan's budgets,
## never changes the sim. One "L17 <item> PASS|FAIL ..." line per judged item; raw numbers in l17_out/*.json.
##   godot --headless --path . -s tools/l17_bench.gd -- --mode=ladder [--units=400,1000,2000] [--ticks=900]
##       full Sim (60-person colony) + units/200 fights of 200 (militia/swordsman front, archers behind), ENGAGE.
##       Per rung: Sim.step and Army.tick mean / p99 / worst. Budget (army-plan 5): tick p99 < 33 ms, army p99 < 8 ms.
##   ... --mode=modern [--ticks=1800]
##       tools/l17_scenes.gd modern scene (200 infantry + 40 tanks + 20 artillery) firing for 60 s. Budget: army
##       share p99 < 8 ms. Also the 9.3 budget table asserted from the constants.
##   ... --mode=market [--days=10]
##       tools/l17_scenes.gd arms market scene (citizens Chill, 12 family shops, 8 open requests, 32 deals) for
##       --days game days (3x speed = 3 steps a frame: the same per-step cost, so it is run step by step). One
##       household review a shop every 60 ticks (round robin), timed with the market. Budgets: citizens + market
##       mean <= 0.10 ms and worst <= 0.40 ms a tick; the market slow tick (on phase) p99 < 0.02 ms.
##   ... --mode=oldsave --in=<v0.2.0 save json>
##       loads a save made at the v0.2.0 tag (tools/l17_compat.gd --mode=save), plays 600 ticks, saves and reloads.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Combat = preload("res://sim/army/combat.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Levels = preload("res://sim/levels.gd")
const Compat = preload("res://tools/l17_compat.gd")
const Scenes = preload("res://tools/l17_scenes.gd")

const TICK_BUDGET_US := 33000
const ARMY_BUDGET_US := 8000
const CIT_MEAN_US := 100.0
const CIT_WORST_US := 400
const SLOW_BUDGET_US := 20
const REVIEW_EVERY := 60

class TimedArmy extends "res://sim/army/army.gd":
	var acc_us := 0
	var rout_t := PackedInt32Array()     # v021-ladder4: the tick of every break (behaviour check, same job vs AB_REF)
	func tick(s) -> void:
		var t0 := Time.get_ticks_usec()
		super(s)
		acc_us += Time.get_ticks_usec() - t0
	func rout(u: int) -> void:
		rout_t.append(now)
		super.rout(u)

class TimedMarket extends "res://sim/army/arms_market.gd":
	var acc_us := 0
	var on := false
	var slow := PackedInt32Array()
	func slow_tick(t: int) -> void:
		var t0 := Time.get_ticks_usec()
		super(t)
		var d := Time.get_ticks_usec() - t0
		acc_us += d
		if on and t % SLOW_TICKS == SLOW_PHASE:
			slow.append(d)

## Profiling pass only (--mode=market-prof): every helper slow_tick calls, timed per call while a slow tick runs.
## The wrappers add a call layer, so these numbers are a split, not the budget measurement (that is --mode=market).
class ProfMarket extends TimedMarket:
	var in_slow := false
	var pf := {}          # name -> [calls, usec] summed over on-phase slow ticks
	var cur := {}         # this slow tick's split
	var worst_us := 0
	var worst_split := {}
	var worst_tick := -1
	var worst_rows := []
	func _add(k: String, d: int) -> void:
		if not in_slow:
			return
		var e = cur.get(k, [0, 0])
		cur[k] = [int(e[0]) + 1, int(e[1]) + d]
	func slow_tick(t: int) -> void:
		var phase := t % SLOW_TICKS == SLOW_PHASE
		in_slow = phase and on
		cur = {}
		var rows := [makers_n(), offers_n(), requests_n(), deals_n(), ms.size()]
		var t0 := Time.get_ticks_usec()
		super(t)
		var d := Time.get_ticks_usec() - t0
		if in_slow:
			_add("total", d)
			for k in cur:
				var e = pf.get(k, [0, 0])
				pf[k] = [int(e[0]) + int(cur[k][0]), int(e[1]) + int(cur[k][1])]
			if d > worst_us:
				worst_us = d
				worst_split = cur.duplicate()
				worst_tick = t
				worst_rows = rows
		in_slow = false
	func _pay(di: int, amt: int, apply: bool) -> int:
		var t0 := Time.get_ticks_usec()
		var r: int = super(di, amt, apply)
		_add("_pay", Time.get_ticks_usec() - t0)
		return r
	func _deliver(di: int, t: int) -> bool:
		var t0 := Time.get_ticks_usec()
		var r: bool = super(di, t)
		_add("_deliver", Time.get_ticks_usec() - t0)
		return r
	func _cart_ticks(bid: int) -> int:
		var t0 := Time.get_ticks_usec()
		var r: int = super(bid)
		_add("_cart_ticks", Time.get_ticks_usec() - t0)
		return r
	func _drop_request(ri: int) -> void:
		var t0 := Time.get_ticks_usec()
		super(ri)
		_add("_drop_request", Time.get_ticks_usec() - t0)
	func remove_maker(bid: int) -> void:
		var t0 := Time.get_ticks_usec()
		super(bid)
		_add("remove_maker", Time.get_ticks_usec() - t0)
	func _margin_add(bid: int, dv: int) -> void:
		var t0 := Time.get_ticks_usec()
		super(bid, dv)
		_add("_margin_add", Time.get_ticks_usec() - t0)
	func _bid_rows(rid: int) -> PackedInt32Array:
		var t0 := Time.get_ticks_usec()
		var r: PackedInt32Array = super(rid)
		_add("_bid_rows", Time.get_ticks_usec() - t0)
		return r
	func _miss_reason(ri: int, now: int) -> int:
		var t0 := Time.get_ticks_usec()
		var r: int = super(ri, now)
		_add("_miss_reason", Time.get_ticks_usec() - t0)
		return r
	func _note_miss(t: int, item: int, value: int, why: int) -> void:
		var t0 := Time.get_ticks_usec()
		super(t, item, value, why)
		_add("_note_miss", Time.get_ticks_usec() - t0)
	func _auto_pick(ri: int) -> bool:
		var t0 := Time.get_ticks_usec()
		var r: bool = super(ri)
		_add("_auto_pick", Time.get_ticks_usec() - t0)
		return r

## The host's am_owner (called once per maker per slow tick), timed into the same split.
class ProfHost extends Scenes.BenchHost:
	var mkt = null
	func am_owner(bid: int) -> int:
		var t0 := Time.get_ticks_usec()
		var r: int = super(bid)
		if mkt != null:
			mkt._add("host.am_owner", Time.get_ticks_usec() - t0)
		return r
	func am_any_lost(rows: PackedInt32Array, st: int, off: int) -> bool:
		var t0 := Time.get_ticks_usec()
		var r: bool = super(rows, st, off)
		if mkt != null:
			mkt._add("host.am_any_lost", Time.get_ticks_usec() - t0)
		return r

## Profiling pass only (ladder-prof): times the army's own phases inside tick. Keys timed while another timed call
## is open are booked as "name@n" (inclusive inside their parent), so the top-level keys add up to the army tick
## minus "rest" (orders / supply / LOS / vehicles / the list loops themselves). The wrappers cost time too: the
## split is for finding the hot function, never the budget number.
class ProfArmy extends TimedArmy:
	var depth := 0
	var cur := {}
	var rows: Array = []
	# v021-ladder5: the profile clock stops while _pick re-runs a capped pick uncapped to compare (skew = time spent so)
	var skew := 0
	var cap_tot := {}
	func _now() -> int:
		return Time.get_ticks_usec() - skew
	func _ct(k: String) -> void:
		cap_tot[k] = int(cap_tot.get(k, 0)) + 1
	func _k(k: String, t0: int) -> void:
		depth -= 1
		var key := k if depth == 0 else k + "@n"
		cur[key] = int(cur.get(key, 0)) + _now() - t0
		cur["#" + k] = int(cur.get("#" + k, 0)) + 1
	func tick(s) -> void:
		cur = {}
		depth = 0
		# v021-ladder3: hot rows walking in that sit out this tick (the CLOSE_K cadence; counted before the timer, from
		# the state at the tick's start; on 4c8e8fe7, which has _npk but no hot cadence, the rows that would sit out)
		if get("_npk") != null and get("_sdt") != null:
			var hk := 0
			var ck := int(get("CLOSE_K"))
			var nw: int = s.tick if s != null else now
			for i in _hot_n:
				var u := _hot[i]
				if state[u] == AD.St.FIGHT and stand[u] == 0 and target[u] >= -1 and brk[u] < 0 and (u + nw) % ck != 0:
					hk += 1
			cur["#h_skip"] = hk
		var t0 := _now()
		super(s)
		cur["_total"] = _now() - t0
		# v021-ladder: what the rows were doing at the end of the tick (outside the timed part): h/w = hot/warm,
		# fs = FIGHT standing (striking), f0 = FIGHT with no slot, fm = FIGHT stepping in, mv/id/rt/dn = MOVE/IDLE/ROUT/DOWNED
		cur["#closing"] = _close.size()
		# v021-ladder2: kill re-thinks still queued after the tick (pairs in _rp; get(): AB_REF trees lack it). The
		# queue's own pass (_rethink_due) is not wrapped (an older tree has no such function to call super on); its
		# re-thinks are booked as top-level _think
		var rp = get("_rp")
		if rp != null:
			cur["#rp_pend"] = int(rp.size()) / 2
			# v021-ladder3: of those, the re-picks the pick budget put off to the next tick (row stored as -1 - row)
			var pd := 0
			for i in range(1, rp.size(), 2):
				if int(rp[i]) < 0:
					pd += 1
			cur["#pk_def"] = pd
		cur["#hot_n"] = _hot_n
		for u in n:
			var st := state[u]
			if st == AD.St.FREE:
				continue
			var k := "#h_" if lod[u] != AD.Lod.WARM else "#w_"
			if st == AD.St.FIGHT:
				k += "fs" if stand[u] == 1 else ("f0" if slot[u] < 0 else "fm")
			elif st == AD.St.MOVE:
				k += "mv"
			elif st == AD.St.IDLE:
				k += "id"
			elif st == AD.St.ROUT:
				k += "rt"
			elif st == AD.St.DOWNED:
				k += "dn"
			else:
				k += "ot"
			cur[k] = int(cur.get(k, 0)) + 1
		rows.append(cur)
	func shells_step() -> void:
		depth += 1
		var t0 := _now()
		super()
		_k("shells_step", t0)
	func _classify() -> void:
		depth += 1
		var t0 := _now()
		super()
		_k("_classify", t0)
	func _rebuild_lists() -> void:
		depth += 1
		var t0 := _now()
		super()
		_k("_rebuild_lists", t0)
	func _closing_tick() -> void:
		# v021-ladder2: closing rows walking in that sit out this tick (CLOSE_K cadence; counted before the timer, from
		# the state at the loop's start, so a think that changes a row's state is not seen)
		# the lane's names are read with get(): AB_REF runs copy this file into an older tree that lacks them
		var ck = get("CLOSE_K")
		if get("_sdt") != null:
			if ck == null:
				ck = 3
			var sk := 0
			for u in _close:
				if state[u] == AD.St.FIGHT and stand[u] == 0 and target[u] >= -1 and brk[u] < 0 and (u + now) % int(ck) != 0:
					sk += 1
			cur["#cl_skip"] = int(cur.get("#cl_skip", 0)) + sk
		depth += 1
		var t0 := _now()
		super()
		_k("_closing_tick", t0)
	func _breath_tick() -> void:
		depth += 1
		var t0 := _now()
		super()
		_k("_breath_tick", t0)
	func morale_tick(u: int, secs: int) -> void:
		depth += 1
		var t0 := _now()
		super(u, secs)
		_k("morale_tick", t0)
	func _think(u: int) -> void:
		depth += 1
		var t0 := _now()
		super(u)
		_k("_think", t0)
	func _act(u: int, dt: int) -> void:
		var sdt = get("_sdt")
		if sdt != null and int(sdt) > 1:
			cur["#cl_k"] = int(cur.get("#cl_k", 0)) + 1     # v021-ladder2: a closing row's CLOSE_K-tick act
		depth += 1
		var t0 := _now()
		super(u, dt)
		_k("_act", t0)
	func _act_garrison(u: int, dt: int) -> void:
		depth += 1
		var t0 := _now()
		super(u, dt)
		_k("_act_garrison", t0)
	func _step(u: int, tx: int, ty: int, dt: int) -> bool:
		depth += 1
		var s0 := stuck[u]
		var t0 := _now()
		var r: bool = super(u, tx, ty, dt)
		_k("_step", t0)
		# v021-ladder2: blocked steps (stuck grew), and of those the ones skipped by the every-2nd-tick retry
		if stuck[u] > s0:
			cur["#step_blk"] = int(cur.get("#step_blk", 0)) + 1
			if dt == 1 and not _wide and s0 > 0 and ((u ^ now) & 1) != 0:
				cur["#step_skip"] = int(cur.get("#step_skip", 0)) + 1
		return r
	func _strikes(u: int, v: int, d2: int, fallback: bool, dt: int) -> void:
		depth += 1
		var t0 := _now()
		super(u, v, d2, fallback, dt)
		_k("_strikes", t0)
	func fire_area_act(u: int) -> bool:
		depth += 1
		var t0 := _now()
		var r: bool = super(u)
		_k("fire_area_act", t0)
		return r
	func _squad_front(sq: int) -> void:
		depth += 1
		var t0 := _now()
		super(sq)
		_k("_squad_front", t0)
	# v021-perf: the parts of _think (all nested, so booked as "@n")
	func _pick(u: int, acq: int, det: int) -> int:
		# v021-ladder5: what kind of pick: pk_new = no target (a first pick or a lost target's next), pk_re = a re-pick
		# with a live target (pk_re_sl: holding a melee slot on it; pk_keep: it picked the same target again),
		# pk_none = nothing found, pk_fp = a put-off re-pick run at the top of the tick (_fp)
		var v0 := target[u]
		var sl0 := slot[u]
		depth += 1
		var t0 := _now()
		var r: int = super(u, acq, det)
		_k("_pick", t0)
		# v021-ladder5: a capped pick (_pcap) re-run uncapped, untimed: does the cap change who it fights? A re-pick
		# keeps its target when it finds nobody; a kill's capped pick that finds nobody runs the full scan anyway
		var pc = get("_pcap")
		if pc != null and int(pc) > 0:
			var c0 := Time.get_ticks_usec()
			var aw0 := aware[u]
			set("_pcap", 0)
			var rf: int = super(u, acq, det)
			set("_pcap", pc)
			aware[u] = aw0
			var kind := "kill" if v0 == -1 else "re"
			_ct(kind)
			var ec := r if r != -1 or v0 == -1 else v0
			var ef := rf if rf != -1 or v0 == -1 else v0
			if r == -1 and v0 == -1:
				_ct(kind + "_none")     # nothing near: the caller runs the full scan, same result
			elif ec != ef:
				_ct(kind + "_diff")
				if ef >= 0 and ec >= 0:
					var fdx: int = Defs.wrap_delta_sub(x[ef], x[u])
					var fdy: int = y[ef] - y[u]
					var cdx: int = Defs.wrap_delta_sub(x[ec], x[u])
					var cdy: int = y[ec] - y[u]
					var df := int(sqrt(float(fdx * fdx + fdy * fdy))) / AD.SUB
					var dc := int(sqrt(float(cdx * cdx + cdy * cdy))) / AD.SUB
					cap_tot[kind + "_diff_dtiles"] = int(cap_tot.get(kind + "_diff_dtiles", 0)) + df - dc
					if cls[ef] != cls[ec]:
						_ct(kind + "_diff_cls")
			skew += Time.get_ticks_usec() - c0
		var pk := "#pk_new" if v0 == -1 else "#pk_re"
		cur[pk] = int(cur.get(pk, 0)) + 1
		if v0 >= 0 and sl0 >= 0:
			cur["#pk_re_sl"] = int(cur.get("#pk_re_sl", 0)) + 1
		if v0 >= 0 and r == v0:
			cur["#pk_keep"] = int(cur.get("#pk_keep", 0)) + 1
		if r == -1:
			cur["#pk_none"] = int(cur.get("#pk_none", 0)) + 1
		if get("_fp") == true:
			cur["#pk_fp"] = int(cur.get("#pk_fp", 0)) + 1
		return r
	func _pick_walled(u: int, nc: int) -> int:
		depth += 1
		var t0 := _now()
		var r: int = super(u, nc)
		_k("_pick_walled", t0)
		cur["#cand"] = int(cur.get("#cand", 0)) + nc
		return r
	func _take_slot(u: int, v: int) -> void:
		depth += 1
		var t0 := _now()
		super(u, v)
		_k("_take_slot", t0)
	func _target_ok(u: int, v: int, op: int) -> bool:
		depth += 1
		var t0 := _now()
		var r: bool = super(u, v, op)
		_k("_target_ok", t0)
		return r
	func indirect_pick(u: int) -> int:
		depth += 1
		var t0 := _now()
		var r: int = super(u)
		_k("indirect_pick", t0)
		return r
	func _order_goal(u: int, sq: int) -> void:
		depth += 1
		var t0 := _now()
		super(u, sq)
		_k("_order_goal", t0)
	func _think_garrison(u: int) -> void:
		depth += 1
		var t0 := _now()
		super(u)
		_k("_think_garrison", t0)
	func _set_target(u: int, v: int) -> void:
		depth += 1
		var t0 := _now()
		super(u, v)
		_k("_set_target", t0)
	# v021-ladder: the parts of _act / a kill (nested)
	func strike(u: int, v: int, d2: int, fallback: bool) -> void:
		depth += 1
		var t0 := _now()
		super(u, v, d2, fallback)
		_k("strike", t0)
	func _enter(u: int, nx: int, ny: int) -> bool:
		depth += 1
		var t0 := _now()
		var r: bool = super(u, nx, ny)
		_k("_enter", t0)
		return r
	func _clear_attackers(v: int) -> void:
		depth += 1
		var t0 := _now()
		super(v)
		_k("_clear_attackers", t0)
	func _down(v: int, by: int) -> void:
		depth += 1
		var t0 := _now()
		super(v, by)
		_k("_down", t0)
	func _die(u: int, by: int, cause: String) -> void:
		depth += 1
		var t0 := _now()
		super(u, by, cause)
		_k("_die", t0)

## v021-perf: counts and times Los.first_block (the straight-line traces of _take_slot / _pick_walled) for ladder-prof.
class ProfLos extends "res://sim/army/los.gd":
	var pa = null
	func first_block(ax: int, ay: int, bx: int, by: int, fac: int) -> int:
		pa.depth += 1
		var t0 := Time.get_ticks_usec()
		var r: int = super(ax, ay, bx, by, fac)
		pa._k("first_block", t0)
		return r

var out := "l17_out"

func _init() -> void:
	var o := _opts()
	out = String(o.get("out", "l17_out"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://" + out) if not out.is_absolute_path() else out)
	var mode := String(o.get("mode", ""))
	match mode:
		"ladder":
			for u in String(o.get("units", "400,1000,2000")).split(","):
				_ladder(int(u), int(o.get("ticks", "900")), false)
		"ladder-prof":
			for u in String(o.get("units", "2000")).split(","):
				_ladder(int(u), int(o.get("ticks", "900")), true)
		"modern":
			_consts()
			_modern(int(o.get("ticks", "1800")))
		"market":
			_market(int(o.get("days", "10")), false)
		"market-prof":
			_market(int(o.get("days", "2")), true)
		"oldsave":
			_oldsave(String(o.get("in", "")))
		_:
			print("L17 bench FAIL unknown mode '%s'" % mode)
	quit(0)

func _opts() -> Dictionary:
	var d := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			d[kv[0]] = kv[1]
	return d

func _write(name: String, d: Dictionary) -> void:
	var f := FileAccess.open(out.path_join(name), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(d, "  "))
		f.close()

func _ms(us: float) -> String:
	return "%.3f" % (us / 1000.0)

func _pf(ok: bool) -> String:
	return "PASS" if ok else "FAIL"

# --- Ladder --------------------------------------------------------------------------------------------------

func _ladder(units: int, ticks: int, prof: bool) -> void:
	var fights := maxi(1, units / 200)
	var per := units / fights
	var s = Compat.colony60(77)
	var ta: TimedArmy
	if prof:
		ta = ProfArmy.new()
		var pl := ProfLos.new()
		pl.pa = ta
		ta.los = pl
	else:
		ta = TimedArmy.new()
	ta.attach(s)
	ta.sim = null
	s.army = ta
	for i in 600:
		s.step()
	var c = s.colony
	var as_scr = load("res://tools/army_scenarios.gd")
	var plan: Array = []
	var centers: Array = []
	for f in fights:
		var cx := posmod(int(c.home.x) + 160 + f * 130, Defs.WORLD_W)
		var cy := int(c.home.y)
		centers.append([cx, cy])
		as_scr.arena(s.world, cx, cy, 37, 26)
		for side in 2:
			var fac: int = AD.Faction.PLAYER if side == 0 else AD.Faction.BANDIT
			var n := per / 2 if side == 0 else per - per / 2
			var nsq := (n + 11) / 12
			var melee := (nsq * 7 + 9) / 10
			var left := n
			for i in nsq:
				var here := mini(12, left)
				left -= here
				var kind := "archer" if i >= melee else ("militia" if (i & 1) == 0 else "swordsman")
				var x0 := cx - 25 + (i % 10) * 5
				var y0 := cy + 3 + (i / 10) * 4 if side == 0 else cy - 6 - (i / 10) * 4
				s.enqueue({"type": "army_spawn", "tick": s.tick, "kind": kind, "faction": fac,
					"x": posmod(x0, Defs.WORLD_W), "y": y0, "n": here, "squad": -2})
				plan.append([cx, cy])
	s.enqueue({"type": "army_focus", "tick": s.tick, "points": centers.slice(0, AD.FOCUS_MAX)})
	s.step()
	for sq in plan.size():
		as_scr.order(ta, sq, AD.Op.ENGAGE, int(plan[sq][0]), int(plan[sq][1]), AD.Stance.AGGRESSIVE)
	for i in 59:
		s.step()
	var r := _timed(s, ta, ticks)
	if prof:
		print("L17 ladder-prof walls=%s" % str(ta.los.walls != null))
		_army_split(ta as ProfArmy, units, ticks)
		return
	var ok: bool = r.tick.p99 < TICK_BUDGET_US and r.army.p99 < ARMY_BUDGET_US
	# v021-ladder4: when the fights break (every rout from the spawn on; ticks are the army clock)
	var rt := ta.rout_t.duplicate()
	rt.sort()
	var rl := "routs=%d" % rt.size()
	if rt.size() > 0:
		rl += " rout_first/p25/p50/p75=%d/%d/%d/%d" % [rt[0], rt[rt.size() / 4], rt[rt.size() / 2], rt[rt.size() * 3 / 4]]
	print("L17 ladder-routs units=%d %s" % [units, rl])
	r["routs"] = rt.size()
	var line := "L17 ladder-%d %s units=%d fights=%d live_end=%d tick mean/p99/worst=%s/%s/%s ms army mean/p99/worst=%s/%s/%s ms share=%.1f%% budget(tick p99<33, army p99<8)" % [
		units, _pf(ok), units, fights, ta.live, _ms(r.tick.mean), _ms(r.tick.p99), _ms(r.tick.worst),
		_ms(r.army.mean), _ms(r.army.p99), _ms(r.army.worst), r.share]
	print(line)
	r["units"] = units
	r["spawned_ok"] = plan.size() == ta.squads.n
	_write("ladder_%d.json" % units, r)

## Prints the ladder-prof split: mean per tick over all ticks, then over the ticks at or above the army p99.
func _army_split(pa: ProfArmy, units: int, ticks: int = 0) -> void:
	var rows: Array = pa.rows
	_army_timeline(rows, units, ticks)
	# v021-ladder: the timed window only (the order wave before it is not measured by the budget), its dense opening
	# (the first 150 ticks, where the p99 ticks fall) and its own p99 ticks
	var win: Array = rows.slice(rows.size() - ticks) if ticks > 0 and rows.size() >= ticks else rows
	var tot := PackedInt32Array()
	for r in win:
		tot.append(int(r["_total"]))
	var st := Compat.stats(tot)
	var top: Array = []
	for r in win:
		if int(r["_total"]) >= int(st.p99):
			top.append(r)
	var sets: Array = [["window", win], ["dense0-149", win.slice(0, mini(150, win.size()))], ["p99-ticks", top]]
	for pass_i in sets.size():
		var set_: Array = sets[pass_i][1]
		var sums := {}
		for r in set_:
			for k in r:
				sums[k] = int(sums.get(k, 0)) + int(r[k])
		var n := maxi(1, set_.size())
		var keys: Array = sums.keys()
		keys.sort_custom(func(a, b): return int(sums[a]) > int(sums[b]))
		var top_sum := 0
		var parts: Array = []
		var counts: Array = []
		for k in keys:
			if k == "_total":
				continue
			if String(k).begins_with("#"):
				counts.append("%s=%d" % [String(k).substr(1), int(sums[k]) / n])
				continue
			if not String(k).ends_with("@n"):
				top_sum += int(sums[k])
			parts.append("%s=%s" % [k, _ms(float(sums[k]) / n)])
		print("L17 army-split units=%d %s n=%d army(profiled)=%s ms; %s; rest=%s ms; calls/tick %s" % [units,
			sets[pass_i][0], set_.size(), _ms(float(sums.get("_total", 0)) / n),
			", ".join(parts), _ms(float(int(sums.get("_total", 0)) - top_sum) / n), ", ".join(counts)])
	# v021-ladder5: capped picks over the whole profiled run (re = look re-picks, kill = a kill's re-thinks): how many,
	# how many found nobody near (kill: then the full scan), how many chose a different row than the full scan would,
	# of those how many a row of another class, and the summed extra tiles to the full scan's choice
	var ct: Dictionary = pa.cap_tot
	var keys2: Array = ct.keys()
	keys2.sort()
	var cparts: Array = []
	for k in keys2:
		cparts.append("%s=%d" % [k, int(ct[k])])
	print("L17 pick-cap units=%d %s" % [units, ", ".join(cparts) if cparts.size() > 0 else "none (no _pcap)"])

## v021-ladder: the timed window's profiled army time in 30-tick buckets (mean/max ms, _pick calls per tick) and
## the window offsets of its p99 ticks, so a spike's phase (order wave, re-pick bunching, the first deaths) shows.
func _army_timeline(rows: Array, units: int, ticks: int) -> void:
	if ticks <= 0 or rows.size() < ticks:
		return
	var win: Array = rows.slice(rows.size() - ticks)
	var tot := PackedInt32Array()
	for r in win:
		tot.append(int(r["_total"]))
	var st := Compat.stats(tot)
	var parts: Array = []
	var b := 0
	while b < win.size():
		var e := mini(win.size(), b + 30)
		var sum := 0
		var mx := 0
		var picks := 0
		for k in range(b, e):
			var r: Dictionary = win[k]
			sum += int(r["_total"])
			mx = maxi(mx, int(r["_total"]))
			picks += int(r.get("#_pick", 0))
		parts.append("%d:%s/%s/%d" % [b, _ms(float(sum) / (e - b)), _ms(mx), picks / (e - b)])
		b = e
	var offs: Array = []
	for k in win.size():
		if tot[k] >= int(st.p99):
			offs.append("%d(%s,pk%d)" % [k, _ms(tot[k]), int(win[k].get("#_pick", 0))])
	print("L17 army-timeline units=%d window=%d p99=%s ms buckets(start:mean/max ms/picks per tick) %s" % [units,
		ticks, _ms(st.p99), " ".join(parts)])
	print("L17 army-p99-ticks units=%d %s" % [units, " ".join(offs)])

## Steps `ticks` times; Sim.step and army times per tick.
func _timed(s, ta, ticks: int) -> Dictionary:
	var tv := PackedInt32Array()
	var av := PackedInt32Array()
	tv.resize(ticks)
	av.resize(ticks)
	var peak_shells := 0
	for t in ticks:
		ta.acc_us = 0
		var t0 := Time.get_ticks_usec()
		s.step()
		tv[t] = Time.get_ticks_usec() - t0
		av[t] = ta.acc_us
		peak_shells = maxi(peak_shells, int(ta.shells_n))
	var ts := Compat.stats(tv)
	var ars := Compat.stats(av)
	return {"tick": ts, "army": ars, "share": 100.0 * ars.mean / maxf(1.0, ts.mean), "peak_shells": peak_shells,
		"live_end": int(ta.live)}

# --- Modern scene + constants ---------------------------------------------------------------------------------

func _consts() -> void:
	var rows := [
		["shells in flight", Combat.SHELLS_MAX == 512, "SHELLS_MAX=%d (512)" % Combat.SHELLS_MAX],
		["splash targets", AD.SPLASH_MAX == 8, "SPLASH_MAX=%d (8)" % AD.SPLASH_MAX],
		["splash radius", AD.SPLASH_R_MAX <= 2 * AD.SUB, "SPLASH_R_MAX=%d SUB=%d (<= 2 tiles)" % [AD.SPLASH_R_MAX, AD.SUB]],
		["indirect re-target", AD.RETARGET_TICKS >= 15, "RETARGET_TICKS=%d (no more often than every 15)" % AD.RETARGET_TICKS],
		["vehicle A*", Vehicles.PATHS_PER_TICK <= 4, "PATHS_PER_TICK=%d (<= 4)" % Vehicles.PATHS_PER_TICK],
		["fuel burn", Vehicles.BURN_WHEELED == 1 and Vehicles.BURN_TRACKED <= 2, "BURN wheeled=%d tracked=%d (one decrement a tile)" % [Vehicles.BURN_WHEELED, Vehicles.BURN_TRACKED]],
		["mg burst", _cd("machine_gunner") == 15, "machine_gunner cd=%d (one strike per 15-tick burst)" % _cd("machine_gunner")],
		["market slow tick", MarketScr.SLOW_TICKS == 30 and MarketScr.SLOW_PHASE % 30 > 12 and 750 % MarketScr.SLOW_TICKS == 0,
			"SLOW_TICKS=%d SLOW_PHASE=%d (30, off econ slots t%%750<=12)" % [MarketScr.SLOW_TICKS, MarketScr.SLOW_PHASE]],
		["market rows", MarketScr.OFFERS_MAX == 6 and MarketScr.REQUESTS_MAX == 8 and MarketScr.DEALS_MAX == 32,
			"OFFERS_MAX=%d REQUESTS_MAX=%d DEALS_MAX=%d (6/8/32)" % [MarketScr.OFFERS_MAX, MarketScr.REQUESTS_MAX, MarketScr.DEALS_MAX]],
	]
	for r in rows:
		print("L17 const-%s %s %s" % [String(r[0]).replace(" ", "-"), _pf(bool(r[1])), r[2]])

func _cd(kind: String) -> int:
	for row in AD.UNITS:
		if String(row.id) == kind:
			return int(row.cd)
	return -1

func _modern(ticks: int) -> void:
	var ta := TimedArmy.new()
	var m := Scenes.modern_sim(ta)
	var s = m.sim
	if int(m.spawned) != int(m.units):
		print("L17 modern FAIL spawned %d of %d units (%d squads)" % [m.spawned, m.units, ta.squads.n])
	var r := _timed(s, ta, ticks)
	var ok: bool = r.army.p99 < ARMY_BUDGET_US
	print("L17 modern %s units=%d live_end=%d ticks=%d army mean/p99/worst=%s/%s/%s ms tick mean/p99/worst=%s/%s/%s ms share=%.1f%% peak_shells=%d/%d budget(army p99<8)" % [
		_pf(ok), m.spawned, r.live_end, ticks, _ms(r.army.mean), _ms(r.army.p99), _ms(r.army.worst),
		_ms(r.tick.mean), _ms(r.tick.p99), _ms(r.tick.worst), r.share, r.peak_shells, Combat.SHELLS_MAX])
	print("L17 modern-shells %s peak=%d max=%d" % [_pf(r.peak_shells <= Combat.SHELLS_MAX), r.peak_shells, Combat.SHELLS_MAX])
	r["units"] = m.units
	r["spawned"] = m.spawned
	_write("modern.json", r)

# --- Arms market scene ----------------------------------------------------------------------------------------

func _market(days: int, prof: bool) -> void:
	HostColony.prof_on = true
	HostColony.prof_clock = Callable(Time, "get_ticks_usec")
	var tm: TimedMarket = ProfMarket.new(null) if prof else TimedMarket.new(null)
	var m := Scenes.market_sim(1, tm)
	var s = m.sim
	if String(m.why) != "":
		print("L17 market-setup FAIL %s" % m.why)
		return
	if prof:
		var ph := ProfHost.new(s.colony)
		ph.mkt = tm
		s.colony.arms_host = ph
		tm.attach(ph)
	var shops: Array = m.shops
	print("L17 market-setup PASS shops=%d makers=%d offers=%d requests=%d deals=%d bids=%d pop=%d" % [shops.size(),
		tm.makers_n(), tm.offers_n(), tm.requests_n(), tm.deals_n(), tm.bids_n(), s.colony.population()])
	var ticks := days * Defs.DAY_TICKS
	var cit := PackedInt32Array()
	var mk := PackedInt32Array()
	var both := PackedInt32Array()
	cit.resize(ticks)
	mk.resize(ticks)
	both.resize(ticks)
	var low_deals := DEALS_LOW
	var refills := 0
	var rr := 0
	tm.on = true
	for t in ticks:
		tm.acc_us = 0
		HostColony.prof.fill(0)
		var tick: int = int(s.tick)
		if tick % REVIEW_EVERY == 0:       # one household review a shop every 60 ticks, round robin (timed)
			var t0 := Time.get_ticks_usec()
			tm.maker_review(int(shops[rr % shops.size()]))
			tm.acc_us += Time.get_ticks_usec() - t0
			rr += 1
		s.step()
		cit[t] = int(HostColony.prof[0])
		mk[t] = tm.acc_us
		both[t] = cit[t] + mk[t]
		if tick % Defs.DAY_TICKS == Defs.DAY_TICKS / 2:   # harness top-up, untimed: keep the scene at 32 + 8
			tm.on = false
			low_deals = mini(low_deals, tm.deals_n())
			refills += Scenes.fill(s, tm, shops)
			tm.on = true
	if prof:
		_market_split(tm as ProfMarket)
		return
	var over_n := 0
	for v in both:
		over_n += int(v > CIT_WORST_US)
	var slow_over := 0
	for v in tm.slow:
		slow_over += int(v >= SLOW_BUDGET_US)
	print("L17 market-over ticks over 0.40 ms: %d of %d; slow ticks >= 0.02 ms: %d of %d" % [over_n, ticks, slow_over,
		tm.slow.size()])
	var sc := Compat.stats(cit)
	var sm := Compat.stats(mk)
	var sb := Compat.stats(both)
	var sl := Compat.stats(tm.slow)
	var ok_mean: bool = sb.mean <= CIT_MEAN_US
	var ok_worst: bool = sb.worst <= CIT_WORST_US
	print("L17 market-mean %s citizens+market mean=%s ms (<= 0.10) [citizens %s, market %s] pop=%d days=%d" % [
		_pf(ok_mean), _ms(sb.mean), _ms(sc.mean), _ms(sm.mean), s.colony.population(), days])
	print("L17 market-worst %s citizens+market worst=%s ms (<= 0.40) p99=%s [citizens worst %s p99 %s, market worst %s p99 %s]" % [
		_pf(ok_worst), _ms(sb.worst), _ms(sb.p99), _ms(sc.worst), _ms(sc.p99), _ms(sm.worst), _ms(sm.p99)])
	print("L17 market-slow %s slow tick mean/p99/worst=%s/%s/%s ms n=%d (p99 < 0.02) deals_end=%d low=%d refills=%d requests_end=%d" % [
		_pf(sl.p99 < SLOW_BUDGET_US), _ms(sl.mean), _ms(sl.p99), _ms(sl.worst), tm.slow.size(), tm.deals_n(), low_deals,
		refills, tm.requests_n()])
	_write("market.json", {"cit": sc, "market": sm, "both": sb, "slow": sl, "days": days, "pop": s.colony.population(),
		"deals_end": tm.deals_n(), "low_deals": low_deals, "refills": refills})

const DEALS_LOW := 1 << 30

func _market_split(pm: ProfMarket) -> void:
	var n: int = int(pm.pf.get("total", [0, 0])[0])
	var parts: Array = []
	var named := 0
	for k in pm.pf:
		if k == "total":
			continue
		named += int(pm.pf[k][1])
		parts.append("%s %d calls %.2f us/slow-tick" % [k, int(pm.pf[k][0]), float(pm.pf[k][1]) / maxi(1, n)])
	var tot := float(pm.pf.get("total", [0, 0])[1])
	var states := [0, 0, 0]
	for i in pm.deals_n():
		var st: int = pm.dl[i * MarketScr.DC + MarketScr.D_STATE]
		if st >= 0 and st < 3:
			states[st] += 1
	print("L17 market-split slow ticks=%d mean=%.2f us; helpers=[%s]; inline loops (rest)=%.2f us/slow-tick; deals making/held/cart=%s" % [
		n, tot / maxi(1, n), "; ".join(parts), (tot - named) / maxi(1, n), str(states)])
	print("L17 market-split worst slow tick %d us at tick %d rows(makers,offers,requests,deals,misses)=%s split=%s" % [
		pm.worst_us, pm.worst_tick, str(pm.worst_rows), JSON.stringify(pm.worst_split)])

# --- v0.2.0 save --------------------------------------------------------------------------------------------

func _oldsave(path: String) -> void:
	if not FileAccess.file_exists(path):
		print("L17 oldsave FAIL no save file at %s" % path)
		return
	var text := FileAccess.get_file_as_string(path)
	var meta = JSON.parse_string(FileAccess.get_file_as_string(path + ".meta.json"))
	var s = Sim.new()
	var err: String = SaveSystem.from_json(text, s)
	if err != "":
		print("L17 oldsave FAIL load error: %s" % err)
		return
	var c = s.colony
	var why := ""
	if meta is Dictionary:
		if int(s.tick) != int(meta.tick):
			why += " tick %d != %d" % [s.tick, int(meta.tick)]
		if c.population() != int(meta.pop):
			why += " pop %d != %d" % [c.population(), int(meta.pop)]
		if c.buildings.size() != int(meta.buildings):
			why += " buildings %d != %d" % [c.buildings.size(), int(meta.buildings)]
		if int(meta.army_live) >= 0 and int(s.army.live) != int(meta.army_live):
			why += " army %d != %d" % [s.army.live, int(meta.army_live)]
	# lv-port: a save from before building levels brings every building in at its default level (no "lv" key)
	var fam := 0
	var off := []
	for bb in c.buildings:
		var k := String(bb.get("kind", ""))
		if Levels.has_levels(k):
			fam += 1
		if bb.has("lv") or Levels.lv(bb) != Levels.base_level(k):
			off.append("%s:%d" % [k, Levels.lv(bb)])
	print("L17 oldsave levels %s buildings=%d with_levels=%d off_default=%d %s" % [_pf(off.is_empty() and fam > 0),
		c.buildings.size(), fam, off.size(), str(off.slice(0, 5))])
	if not off.is_empty():
		why += " %d buildings not at their default level" % off.size()
	for i in 600:
		s.step()
	var t2: String = SaveSystem.to_json(s, 1)
	var b = Sim.new()
	var e2: String = SaveSystem.from_json(t2, b)
	if e2 != "":
		why += " re-load error: %s" % e2
	elif b.state_hash() != s.state_hash():
		why += " re-save hash differs"
	print("L17 oldsave %s v0.2.0 save loaded tick=%d pop=%d buildings=%d army_live=%d, 600 ticks played, re-save round trip%s" % [
		_pf(why == ""), s.tick, c.population(), c.buildings.size(), s.army.live, why])
