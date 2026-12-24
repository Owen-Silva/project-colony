extends SceneTree
## Lane idle-works: why sawmills and quarries stand empty while people have no work. Measures only: it reads the sim
## with its own Choices instance and puts back the two arrays that instance writes (hh.sat, hh.hungry); --probe=0 and
## --probe=1 must end with the same HASH.
##   godot --headless -s tools/qa/idle_works.gd -- --mode=town --seed=1 --days=40 --probe=1
## --mode=town: the scripted player of bricks_town.gd (wage jobs off, as that tool makes its world).
## --mode=alone: nobody steers, wage jobs on (the world of tests/test_citizens_jobs_balance.gd).
## Lines, each over the last --every days (default 5):
##   TOT  people and work of the town                WP   one workplace: places, workers (mean, min, max), first reason
##   RS   empty places per kind, owner and reason    JL   people without work per reason       GD  goods made and held
##   DY   every day: the works crew and its places, the empty places split by who should fill them
##   JX   some people without work, one by one       EC   the economy's people and posts (after the charter)
## Runs in a v0.3.0 tree too (copy it there together with bricks_town.gd).

const BT = preload("res://tools/qa/bricks_town.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Choices = preload("res://sim/citizens/choices.gd")
const Automation = preload("res://sim/automation.gd")
const Levels = preload("res://sim/levels.gd")
const Pathfind = preload("res://sim/pathfind.gd")

const MIN := 1800
const DAY := 18000
const SNAPS := [3000, 9000, 15000]       # ticks of the day at which the reasons are asked
const JX_MAX := 6
const GOODS := [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS, Defs.Res.CUT_STONE, Defs.Res.FOOD]


class Probe extends RefCounted:
	var s = null
	var sd := 0
	var every := 5
	var ch = Choices.new()
	var seen := -1               # last minute sampled
	var at := {}                 # building id -> [samples, sum of workers, min, max, samples with nobody]
	var why := {}                # building id -> {reason: snapshots}
	var rs := {}                 # "kind|owner|reason" -> empty places summed over the snapshots
	var jl := {}                 # reason -> people summed over the snapshots
	var snaps := 0
	var adults_n := 0
	var rest_n := 0
	var rest_place := 0          # resting adults whose own family has an empty finished workplace
	var lift := [0, 0, 0]        # ... who would work it: if its good sold, if its input came, if both
	var empty_n := 0
	var places_n := 0
	var made0: Array = []
	var jx: Array = []
	var chart_at := -1
	var split := [0, 0, 0, 0]    # empty places: public, crew short of its places | public, else | family | company
	var day0 := [0, 0, 0, 0, 0, 0]   # split, people without work and snapshots at the last DY line

	func _add(d: Dictionary, k: String, n: int) -> void:
		d[k] = int(d.get(k, 0)) + n

	func step() -> void:
		var t: int = s.tick
		var c = s.colony
		if c.cit == null:
			return
		if chart_at < 0 and c.cit.chartered:
			chart_at = t
			print("CHARTER seed=%d day=%.1f" % [sd, float(t) / DAY])
		if made0.is_empty():
			made0 = Array(c.produced).duplicate()
		var m := t / MIN
		if m != seen:
			seen = m
			_sample(c)
		if SNAPS.has(t % DAY):
			_snap(c)
		if t > 0 and t % DAY == 0:
			_day(c, t / DAY)
		if t > 0 and t % (every * DAY) == 0:
			report()

	## One day: the works crew and its places, and the empty places split by who should fill them.
	func _day(c, day: int) -> void:
		var now := [split[0], split[1], split[2], split[3], rest_n, snaps]
		var n: int = now[5] - day0[5]
		if n > 0:
			var o: Array = []
			for k in 5:
				o.append(float(now[k] - day0[k]) / n)
			print("DY seed=%d day=%d era=%s people=%d nowork=%.1f crew=%d/%d public_empty_crew_short=%.1f public_empty_other=%.1f family_empty=%.1f company_empty=%.1f" % [
				sd, day, "charter" if c.cit.chartered else "before", c.population(), o[4], c.cit.crew_ids().size(),
				c.cit.crew_places(), o[0], o[1], o[2], o[3]])
		day0 = now

	func _sample(c) -> void:
		for b in c.buildings:
			if not b.done or Levels.crew_max(b) <= 0:
				continue
			var w := int(b.workers)
			var row: Array = at.get(int(b.id), [0, 0, 999, 0, 0])
			row[0] += 1
			row[1] += w
			row[2] = mini(row[2], w)
			row[3] = maxi(row[3], w)
			row[4] += 1 if w == 0 else 0
			at[int(b.id)] = row

	func _own_name(b: Dictionary) -> String:
		if b.has("eo"):
			return "company"
		return "public" if int(b.get("own", 0)) == 0 else "family"

	func _snap(c) -> void:
		var cit = c.cit
		var sat0: PackedInt32Array = PackedInt32Array(cit.hh.sat)
		var hun0: PackedInt32Array = PackedInt32Array(cit.hh.hungry)
		var firm_of := {}
		if c.econ != null and c.econ.chartered():
			for row in c.econ.handover_firms():
				firm_of[int(row[0])] = int(row[1])
		snaps += 1
		jx.clear()
		var fam := {}             # family id -> its empty finished workplaces
		for b in c.buildings:
			var cap := Levels.crew_max(b)
			if not b.done or cap <= 0:
				continue
			places_n += cap
			var free := cap - int(b.workers)
			if free <= 0:
				continue
			empty_n += free
			var own := int(b.get("own", 0))
			var bid := int(b.id)
			if own != 0 or b.has("eo"):
				split[3 if firm_of.has(bid) or b.has("eo") else 2] += free
			if own > 0 and not b.has("eo") and not cit.chartered:
				if not fam.has(own):
					fam[own] = []
				fam[own].append(b)
				continue
			var r := ""
			if firm_of.has(bid) or b.has("eo"):
				r = _firm_reason(c, b, int(firm_of.get(bid, int(b.get("eo", 0)) - DE.ACC_FIRM)))
			elif own == 0:
				r = _pub_reason(c, b, cap)
				# short: nobody free on the crew (or only the builders kept back) and the crew is below its places
				var hands: bool = r.begins_with("All_crew") or r.begins_with("Free_crew") or r.contains("crew_has_it") or r.contains("out_of_work_has_it")
				split[0 if hands and cit.crew_ids().size() < cit.crew_places() else 1] += free
			else:
				r = "NO_COMPANY_FOR_IT"
			_tell(b, r, free)
		for h: int in cit.hh.ids():
			_family(c, h, fam.get(h, []))
		cit.hh.sat = sat0
		cit.hh.hungry = hun0

	func _tell(b: Dictionary, r: String, free: int) -> void:
		var bid := int(b.id)
		if not why.has(bid):
			why[bid] = {}
		_add(why[bid], r, 1)
		_add(rs, "%s|%s|%s" % [b.kind, _own_name(b), r], free)

	func _pub_reason(c, b: Dictionary, cap: int) -> String:
		var host = c.cit_host
		var bid := int(b.id)
		if host.held.has(bid) and int(b.workers) >= int(host.held[bid]) and int(host.held[bid]) < cap:
			return "PLAYER_SET_%d" % int(host.held[bid])
		var r: String = host.pub_staff_why(bid)
		if r != "":
			return r.get_slice(".", 0).get_slice(":", 0).replace(" ", "_")
		return "NOTHING_HOLDS_IT" if Automation._can_work(c, b) else "CANNOT_WORK"

	func _workers(f, fid: int, a: PackedInt64Array) -> int:
		var n := 0
		for k in DE.WORK_CLS:
			n += int(a[fid * DE.CLS_COUNT + k])
		return n

	## The company's own plan (firms._plan), asked in its order.
	func _firm_reason(c, b: Dictionary, fid: int) -> String:
		var f = c.econ.firms
		if fid < 0 or fid >= f.n:
			return "NO_COMPANY_FOR_IT"
		var st := int(f.status[fid])
		if st == DE.FS_MOTHBALL:
			return "FIRM_RESTS"
		if st != DE.FS_ACTIVE:
			return "FIRM_STATUS_%d" % st
		var w := _workers(f, fid, f.workers_c)
		var want := _workers(f, fid, f.want_c)
		var posts := int(f.posts(fid))
		var heads := mini((w + 4) / 5, Levels.crew_max(b))
		if int(b.workers) < heads:
			return "NO_FREE_HEAD_TO_SHOW"
		if w < want:
			return "FIRM_POSTS_UNFILLED"
		if want >= posts:
			return "FIRM_FULL"
		var g := int(f.s_g[int(f.kind[fid])])
		var sold := int(f.sales_ema[fid])
		var stock := int(f.last_off[fid]) + int(f.inv_out[fid])
		if sold > 0 and stock > 8 * sold:
			return "FIRM_GLUT"
		if int(f.vc_unit[fid]) > 0 and int(c.econ.market.prices[g]) * 10 < int(f.vc_unit[fid]) * 9:
			return "FIRM_PRICE_UNDER_COST"
		var upw := maxi(1, int(f._upw(fid, int(f.kind[fid]))))
		if (sold * 1000 + (5 * sold - stock) * 1000 / 3) < want * upw + upw:
			return "FIRM_FEW_BUYERS"
		return "FIRM_CASH_OR_STEP"

	## A family before the charter: why its own places stay empty, and what its people without work are offered.
	func _family(c, h: int, empties: Array) -> void:
		var cit = c.cit
		ch._c = cit
		ch._snapshot(h)
		ch._needs(-1)
		ch._values()
		var idle := PackedInt32Array()
		var grown := 0
		for i in ch.workers.size():
			if ch.wls[i] != 0:
				continue
			grown += 1
			if ch.wjob[i] == DC.Job.NONE:
				idle.append(i)
		adults_n += grown
		rest_n += idle.size()
		if cit.chartered:
			if not idle.is_empty():
				_add(jl, "AFTER_CHARTER", idle.size())
			ch._c = null
			return
		for b: Dictionary in empties:
			_tell(b, _fam_reason(c, h, b), Levels.crew_max(b) - int(b.workers))
		for i in idle:
			_idle_one(c, h, i, empties)
		ch._c = null

	## v[] of the family's good for worker i, as the work pass sees it.
	func _as(i: int) -> void:
		ch._food_sat(i)
		ch._values_food()

	func _fam_reason(c, h: int, b: Dictionary) -> String:
		var kind := String(b.kind)
		if not DC.UNITS_DAY.has(kind):
			return "NOT_FAMILY_WORK"
		if int(b.get("up", 0)) > 0:
			return "BEING_UPGRADED"
		var best := -1
		var best_v := 0
		var who := -1
		var barred := 0
		for i in ch.workers.size():
			if ch.wjob[i] == DC.Job.BUILDING and ch.wjt[i] == int(b.id):
				continue
			if ch.wls[i] == 0:
				who = i
			if c.cit.jobs_on and not c.cit.jobs.qualifies(ch.workers[i], kind):
				barred += 1
				continue
			_as(i)
			var val: int = ch._bld_value(kind, ch.wls[i])
			if val > best_v:
				best_v = val
				best = i
		if who < 0:
			return "NO_HANDS_LEFT_IN_FAMILY"
		if best >= 0:
			var job: int = ch.wjob[best]
			if job == DC.Job.NONE:
				return "WAITS_FOR_REVIEW"
			var tag: String = DC.JOB_NAMES[job]
			if job == DC.Job.COMMONS:
				tag += "_" + String(Defs.RES_NAMES[ch.wjt[best]])
			elif job == DC.Job.BUILDING:
				var j: int = ch._own_index(ch.wjt[best])
				tag += "_" + (String(ch.own_kind[j]) if j >= 0 else "?")
			return "WORTH_%s_BUT_BETTER_%s" % ["LESS", tag.replace(" ", "_")]
		if barred > 0:
			return "NOT_QUALIFIED"
		_as(who)
		return _zero_reason(h, kind)

	## Why the place is worth nothing: nobody asks for the good, the family has its keep, no input goods.
	func _zero_reason(h: int, kind: String) -> String:
		var u: Array = DC.UNITS_DAY[kind]
		var out := int(u[0])
		var r := ""
		if ch.v[out] <= 0:
			if out == Defs.Res.FOOD:
				r = "OWN_FOOD_ENOUGH"
			elif ch._c.short_days[out] <= 0:
				r = "NOT_SHORT_AT_MARKET"
			else:
				r = "KEEPS_ENOUGH_TO_SELL"
		if int(u[2]) >= 0 and ch._c.hh.claim(h, int(u[2])) <= 0:
			r += ("+" if r != "" else "") + "FAMILY_HAS_NO_INPUT"
		return r if r != "" else "INPUT_WORTH_MORE"

	func _dry(h: int) -> String:
		var o := ""
		for row in DC.COMMONS:
			o += "%s%s " % ["-" if ch._c.commons_dry(h, int(row[0])) else "+", Defs.RES_NAMES[int(row[0])]]
		return o.strip_edges().replace(" ", ",")

	func _idle_one(c, h: int, i: int, empties: Array) -> void:
		_as(i)
		var cit = c.cit
		var ls: int = ch.wls[i]
		var top := 0
		var opt := ""
		for j in ch.own_ids.size():
			if ch.own_done[j] == 1 and DC.UNITS_DAY.has(ch.own_kind[j]) and ch.own_workers[j] < ch.own_cap[j]:
				var x: int = ch._bld_value(ch.own_kind[j], ls)
				if x > top:
					top = x
					opt = "own_" + String(ch.own_kind[j])
		for k in DC.COMMONS.size():
			var x: int = ch._commons_value(k, ls)
			if x > top:
				top = x
				opt = "hand_" + String(Defs.RES_NAMES[int(DC.COMMONS[k][0])])
		var crew_ok: bool = (cit.gov.crew_pay > DC.CREW_ASK_MEALS or ch._all_dry()) and cit.crew_hires(h)
		if crew_ok and cit.crew_open() and ch._crew_value(false) > top:
			top = ch._crew_value(false)
			opt = "crew"
		var got := [false, false, false]
		var kinds := ""
		for b: Dictionary in empties:
			var kind := String(b.kind)
			if not DC.UNITS_DAY.has(kind):
				continue
			kinds += ("," if kinds != "" else "") + kind
			var u: Array = DC.UNITS_DAY[kind]
			var out := int(u[0])
			var inr := int(u[2])
			var vo: int = ch.v[out]
			var vs: int = maxi(vo, int(DC.BASE_VP[out]) * DC.SURPLUS_BP / DC.BP)
			var have: int = cit.hh.claim(h, inr) if inr >= 0 else 1
			var cost: int = int(u[3]) * int(ch.v[inr]) if inr >= 0 else 0
			if have > 0 and int(u[1]) * vs * (DC.BP - ch.levy) / DC.BP > cost:
				got[0] = true
			if int(u[1]) * vo * (DC.BP - ch.levy) / DC.BP > cost:
				got[1] = true
			if int(u[1]) * vs * (DC.BP - ch.levy) / DC.BP > cost:
				got[2] = true
		if kinds != "":
			rest_place += 1
			for k in 3:
				lift[k] += 1 if got[k] else 0
		var r := ""
		if top > 0:
			r = "HAS_OFFER_" + opt
		else:
			r = "OWN_PLACE_WORTH_0" if kinds != "" else "NO_OWN_PLACE"
			r += "/crew_" + ("full" if not cit.crew_open() else ("closed_to_him" if not crew_ok else "pays_0"))
		_add(jl, r, 1)
		if jx.size() < JX_MAX:
			var why_l: Array = cit.reasons(h)
			jx.append("JX seed=%d day=%.1f adult=%d family=%d own_empty=[%s] best=%s:%d food=%d%% plan=%d:%s lacks=%s hand=%s home=%d | %s" % [
				sd, float(s.tick) / DAY, ch.workers[i], h, kinds, opt, top, cit.hh.get_sat(h, DC.Tier.FOOD) / 100,
				int(cit.hh.plan_state[h]), cit.hh.plan_kind[h], _lack(), _dry(h), ch.home_bid,
				String(why_l[why_l.size() - 1]) if not why_l.is_empty() else ""])

	func _lack() -> String:
		var o := ""
		for r in ch.lack.size():
			if ch.lack[r] > 0:
				o += "%s%d," % [Defs.RES_NAMES[r], ch.lack[r]]
		return o if o != "" else "-"

	func _top(d: Dictionary, n: int) -> String:
		var ks: Array = d.keys()
		ks.sort_custom(func(a, b) -> bool: return int(d[a]) > int(d[b]) or (int(d[a]) == int(d[b]) and String(a) < String(b)))
		var o := ""
		for k in mini(n, ks.size()):
			o += "%s%s*%d" % [" " if o != "" else "", ks[k], int(d[ks[k]])]
		return o

	func report() -> void:
		var c = s.colony
		var cit = c.cit
		if cit == null or snaps == 0:
			return
		var head := "seed=%d day=%d era=%s" % [sd, int(s.tick) / DAY, "charter" if cit.chartered else "before"]
		var sn := float(snaps)
		print("TOT %s people=%d adults=%.1f nowork=%.1f nowork_with_own_empty_place=%.1f lift_sells=%.1f lift_input=%.1f lift_both=%.1f places=%.1f empty=%.1f crew=%d/%d jobs_on=%s public_empty_crew_short=%.1f public_empty_other=%.1f family_empty=%.1f company_empty=%.1f" % [
			head, c.population(), adults_n / sn, rest_n / sn, rest_place / sn, lift[0] / sn, lift[1] / sn, lift[2] / sn,
			places_n / sn, empty_n / sn, cit.crew_ids().size(), cit.crew_places(), cit.jobs_on,
			split[0] / sn, split[1] / sn, split[2] / sn, split[3] / sn])
		for b in c.buildings:
			var cap := Levels.crew_max(b)
			var row: Array = at.get(int(b.id), [])
			if not b.done or cap <= 0 or row.is_empty():
				continue
			_wp(c, b, cap, row, head)
		var ks: Array = rs.keys()
		ks.sort()
		for k: String in ks:
			print("RS %s %s %.2f" % [head, k, int(rs[k]) / sn])
		ks = jl.keys()
		ks.sort()
		for k: String in ks:
			print("JL %s %s %.2f" % [head, k, int(jl[k]) / sn])
		for l: String in jx:
			print(l)
		for r: int in GOODS:
			var held := 0
			for h: int in cit.hh.ids():
				held += int(cit.hh.claim(h, r))
			print("GD %s %s made=%d store=%d public=%d families=%d short_days=%d" % [head, Defs.RES_NAMES[r],
				int(c.produced[r]) - int(made0[r]), int(c.stock[r]), int(cit.pub[r]), held, int(cit.short_days[r])])
		if c.econ != null and c.econ.chartered():
			_econ(c, head)
		made0 = Array(c.produced).duplicate()
		at.clear()
		why.clear()
		rs.clear()
		jl.clear()
		snaps = 0
		adults_n = 0
		rest_n = 0
		rest_place = 0
		lift = [0, 0, 0]
		empty_n = 0
		places_n = 0
		split = [0, 0, 0, 0]
		day0 = [0, 0, 0, 0, 0, 0]

	func _wp(c, b: Dictionary, cap: int, row: Array, head: String) -> void:
		var d := Defs.bdef(b.kind)
		var o := ""
		if d.has("gather"):
			o += " reach=%d" % int(c.gather_tiles(b.kind, b.x, b.y))
		if d.get("deposit", false):
			o += " deposit=%d" % int(c.deposit_left(int(b.get("dep", -1))))
		for pair in Automation.inputs(b):
			var r := int(pair[0])
			var own := int(b.get("own", 0))
			o += " input=%s(family=%d,store=%d)" % [Defs.RES_NAMES[r],
				int(c.cit.hh.claim(own, r)) if own > 0 and c.cit.hh.is_alive(own) else -1, int(c.stock[r])]
		var out: int = Automation.output_res(c, b)
		if out >= 0:
			o += " out=%s" % Defs.RES_NAMES[out]
		if c.cit.jobs_on and c.cit.jobs != null:
			o += " hired=%d opening=%d" % [c.cit.jobs.hires_of(int(b.id)).size(), int(c.cit.jobs.opening_index(int(b.id)) >= 0)]
		print("WP %s %s#%d %s:%d places=%d now=%d mean=%.2f min=%d max=%d empty_share=%d%% why=[%s]%s" % [head, b.kind,
			int(b.id), _own_name(b), int(b.get("own", 0)), cap, int(b.workers), float(row[1]) / row[0], row[2], row[3],
			row[4] * 100 / row[0], _top(why.get(int(b.id), {}), 3), o])

	func _econ(c, head: String) -> void:
		var e = c.econ
		var f = e.firms
		var o := ""
		for k in DE.WORK_CLS:
			var want := 0
			var have := 0
			for fid in f.n:
				if int(f.status[fid]) == DE.FS_FREE:
					continue
				want += int(f.want_c[fid * DE.CLS_COUNT + k])
				have += int(f.workers_c[fid * DE.CLS_COUNT + k])
			o += " class%d(force=%d employed=%d company_posts=%d filled=%d)" % [k, int(e.households.lf(k)), int(e.households.emp(k)), want, have]
		print("EC %s nowork_bp=%d%s" % [head, int(e.indicator(DE.Ind.U_BP)), o])
		for row in e.handover_firms():
			var fid := int(row[1])
			var g := int(f.s_g[int(f.kind[fid])])
			var b = c.building(int(row[0]))
			print("FI %s %s#%d company=%d status=%d people=%d wanted=%d posts=%d sold_day=%d stock=%d price=%d cost=%d profit=%d cash=%d" % [
				head, b.kind if b != null else "gone", int(row[0]), fid, int(f.status[fid]), _workers(f, fid, f.workers_c),
				_workers(f, fid, f.want_c), int(f.posts(fid)), int(f.sales_ema[fid]), int(f.last_off[fid]) + int(f.inv_out[fid]),
				int(e.market.prices[g]), int(f.vc_unit[fid]), int(f.profit_ema[fid]), int(e.ledger.bal(DE.ACC_FIRM + fid))])


class ProbedTown extends BT.TownPlayer:
	var probe: Probe = null

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)

	func _hear() -> void:         # once after each step
		super()
		if probe != null:
			probe.step()


func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	var sd := int(_arg("seed", "1"))
	var days := clampi(int(_arg("days", "40")), 1, 200)
	var wall := clampi(int(_arg("wall", "9000")), 10, 20000)
	var mode := _arg("mode", "town")
	var probe: Probe = null
	if _arg("probe", "1") == "1":
		probe = Probe.new()
		probe.sd = sd
		probe.every = maxi(1, int(_arg("every", "5")))
	var end := "days"
	var world = null
	if mode == "town":
		var p := ProbedTown.new(sd, Defs.Difficulty.CHILL)
		world = p.s
		if probe != null:
			probe.s = world
			p.probe = probe
		end = p.play_chain(float(days), wall)
	else:
		var was_c: bool = Sim.citizens_new_worlds
		var was_j: bool = HostColony.jobs_new_worlds
		Sim.citizens_new_worlds = true
		HostColony.jobs_new_worlds = true
		world = Sim.new()
		world.new_game(sd)
		Sim.citizens_new_worlds = was_c
		HostColony.jobs_new_worlds = was_j
		world.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
		if probe != null:
			probe.s = world
		for i in days * DAY:
			if i % MIN == 0 and Time.get_ticks_msec() > wall * 1000:
				end = "wall"
				break
			Pathfind.fail_log.clear()
			world.step()
			if probe != null:
				probe.step()
	print("HASH mode=%s seed=%d day=%.1f hash=%d" % [mode, sd, float(world.tick) / DAY, world.state_hash()])
	print("WORKS mode=%s seed=%d end=%s day=%.1f people=%d real=%ds %s" % [mode, sd, end, float(world.tick) / DAY,
		world.colony.population(), Time.get_ticks_msec() / 1000, "OK" if end == "days" else "BAD"])
	quit()
