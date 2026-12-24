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
##   CR   (with ST) what the free crew does while a public site is open, and what the open sites wait for
##   ST   one public site or level up finished: its days from placing to done
##   BV   (with ST) a building finished, or finished one level more, after the charter: its goods at base value (DC.BASE_VP)
##   VAL  since the charter: value built in per owner, value made by the town (BASE_VP) and by companies (DE.base_prices)
##   JX   some people without work, one by one       EC   the economy's people and posts (after the charter)
##   JN   (lane v032-join) the join's table: people, children, deaths so far, companies closed so far, hires so far, food
##        gatherers and meals in the store, finished buildings of level 3, 4 and 5 (the town's own | everybody's)
##   CL   one company closed: its age, the cause the economy gives, the group (what ran out), its hands against the hands
##        it asked for on its last days, and its books of the evening before
##   CS   companies so far: founded, open, closed by group, and the closed and open ones by kind
## --neutral=N (town): the scripted player's first order after the charter goes out N ticks later and nothing else differs,
## so two such games show how far equal games drift apart.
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
const LS_CHILD := 1
const SITE_ORDER := ["build", "carry", "coming", "hand", "made", "cut_off"]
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
	var cr := {}                 # crew work while a public site is open: name -> summed over the samples
	var open_at := {}            # open public site ("id" or "id^level") -> [tick first seen, samples, samples short of a good]
	var st_n := 0
	var st_ticks := 0
	var bval := {}               # building id -> value of its goods at the last look (0 while it is not finished)
	var built := {}              # owner -> value finished since the charter
	var built_n := {}            # owner -> how many
	var built_r: Array = Defs.zeros()   # goods built into finished public buildings since the charter
	var made_c: Array = []       # c.produced at the charter
	var prod_was := {}           # company serial -> prod_d at the last look
	var firm_v := [0, 0]         # value companies made since the charter: [family workplaces, all others]
	var prices := DE.base_prices()
	var day0 := [0, 0, 0, 0, 0, 0]   # split, people without work and snapshots at the last DY line
	var co := {}                 # company (firm id) -> its books at the last day end
	var co_seq := 0              # first cause-log record not read yet
	var co_founded := 0
	var tr_row := ""
	var tr_empty := 0
	var tr_most := 0
	var tr_days := 0
	var tr_owes := 0
	var co_by := {}              # group -> companies closed
	var co_kind := {}            # kind -> companies closed
	var co_lost := 0             # cause-log records that had left the ring before they were read

	func _add(d: Dictionary, k: String, n: int) -> void:
		d[k] = int(d.get(k, 0)) + n

	func step() -> void:
		var t: int = s.tick
		var c = s.colony
		if c.cit == null:
			return
		if chart_at < 0 and c.cit.chartered:
			chart_at = t
			print("CHARTER seed=%d day=%.1f hash=%d" % [sd, float(t) / DAY, s.state_hash()])
			_signed(c)
		if made0.is_empty():
			made0 = Array(c.produced).duplicate()
		var m := t / MIN
		if m != seen:
			seen = m
			_sample(c)
		if t % 300 == 0:
			_crew(c, t)
			_value(c, t)
		if SNAPS.has(t % DAY):
			_snap(c)
		if t > 0 and t % DAY == 0:
			_day(c, t / DAY)
		if t > 0 and t % (every * DAY) == 0:
			report()

	## Lane brick-first: what the state office will keep of each building good, set on signing day, next to what the public
	## store holds and what the open public sites still lack at that moment.
	func _signed(c) -> void:
		if c.econ == null or c.econ.gov == null:
			return
		var o := ""
		for r: int in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS, Defs.Res.CUT_STONE, Defs.Res.BRICKS]:
			o += " %s=%d/%d/%d" % [Defs.RES_NAMES[r], int(c.econ.gov.reserve[r]), int(c.cit.pub[r]), int(c.cit_host._site_need(0, r))]
		c.cit_host._need_tick = -1        # the sum was taken between two steps: the next step counts its own
		print("SG seed=%d (reserve/public store/open public sites)%s" % [sd, o])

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
		_companies(c, day)

	## The companies that closed since the last day end, each with its books of that evening; then today's books.
	func _companies(c, day: int) -> void:
		if c.econ == null or not c.econ.chartered():
			return
		var e = c.econ
		var f = e.firms
		var cash := int(e.ledger.bal(DE.ACC_GOV))
		tr_empty = tr_empty + 1 if cash <= 0 else 0
		tr_most = maxi(tr_most, tr_empty)
		tr_days += int(cash <= 0)
		tr_owes += int(e.gov.in_arrears())
		if day % 20 == 0:
			tr_row += " d%d=%d/%d" % [day, cash / 1000, int(e.ledger.loan(DE.ACC_GOV)) / 1000]
		var now: int = e.news.seq()
		var recs: Array = e.news.since(co_seq)
		co_lost += maxi(0, now - co_seq - recs.size())
		co_seq = now
		for rec in recs:
			if int(rec.kind) == DE.NewsKind.FIRM_OPEN:
				co_founded += 1
			elif int(rec.kind) == DE.NewsKind.FIRM_BANKRUPT and int(rec.subject) < f.n:   # (above: a foreign one)
				_closed(c, rec, day)
		var fam := {}
		for row in e.handover_firms():
			fam[int(row[1])] = int(row[2])
		var next := {}
		for fid in f.n:
			var st: int = int(f.status[fid])
			if st == DE.FS_FREE or st == DE.FS_LIQUIDATING:
				continue
			var was: Dictionary = co.get(fid, {})
			var hands: Array = []
			if int(was.get("serial", -1)) == int(f.serial[fid]):
				hands = was.hands.duplicate()
			hands.append([_workers(f, fid, f.workers_c), _workers(f, fid, f.want_c)])
			if hands.size() > 5:
				hands.pop_front()
			var g: int = int(f.s_g[int(f.kind[fid])])
			next[fid] = {"serial": int(f.serial[fid]), "st": st, "age": int(f.age_d[fid]), "hands": hands,
				"family": int(fam.get(fid, 0)), "sold": int(f.sales_ema[fid]),
				"stock": int(f.last_off[fid]) + int(f.inv_out[fid]), "price": int(e.market.prices[g]),
				"cost": int(f.vc_unit[fid]), "profit": int(f.profit_ema[fid]),
				"cash": int(e.ledger.bal(DE.ACC_FIRM + fid)), "loan": int(e.ledger.loan(DE.ACC_FIRM + fid))}
		co = next

	func _closed(c, rec: Dictionary, day: int) -> void:
		var kind := String(DE.SECTORS[int(rec.a)].kind) if int(rec.a) >= 0 and int(rec.a) < DE.SECTORS.size() else "unknown"
		var cause := int(rec.cause)
		var row: Dictionary = co.get(int(rec.subject), {})
		var have := 0
		var want := 0
		for h in row.get("hands", []):
			have += int(h[0])
			want += int(h[1])
		var group := "money_other"
		if cause == DE.Cause.VACANT:
			group = "no_tenants"
		elif cause == DE.Cause.FIRE or cause == DE.Cause.STORM or cause == DE.Cause.RAID:
			group = "building_lost"
		elif row.is_empty():
			group = "opened_and_closed_within_a_day"
		elif int(row.st) == DE.FS_BUILDING:
			group = "never_built"
		elif want > 0 and have * 2 < want:
			group = "no_workers"
		elif cause == DE.Cause.DEMAND_DOWN or cause == DE.Cause.COMPETITION or cause == DE.Cause.GLUT:
			group = "no_buyers"
		elif cause == DE.Cause.INPUT_COST:
			group = "dear_inputs"
		elif cause == DE.Cause.WAGE_COST:
			group = "dear_wages"
		elif cause == DE.Cause.RATE or cause == DE.Cause.CREDIT_TIGHT:
			group = "no_credit"
		_add(co_by, group, 1)
		_add(co_kind, kind, 1)
		var hid := int(row.get("family", 0))
		var owner := "nobody" if hid <= 0 else ("family" if c.cit.hh.is_alive(hid) else "family_gone")
		print("CL seed=%d day=%d kind=%s company=%d group=%s cause=%s age=%d owner=%s hands=%s sold_day=%d stock=%d price=%d cost=%d profit=%d cash=%d loan=%d" % [
			sd, day, kind, int(rec.subject), group, String(DE.CAUSE_IDS[cause]), int(row.get("age", 0)), owner,
			str(row.get("hands", [])).replace(" ", ""), int(row.get("sold", 0)), int(row.get("stock", 0)),
			int(row.get("price", 0)), int(row.get("cost", 0)), int(row.get("profit", 0)), int(row.get("cash", 0)),
			int(row.get("loan", 0))])

	func _companies_line(c, head: String) -> void:
		var f = c.econ.firms
		var open := {}
		var open_n := 0
		var heads := 0
		for fid in f.n:
			var st: int = int(f.status[fid])
			if st == DE.FS_FREE or st == DE.FS_LIQUIDATING:
				continue
			open_n += 1
			heads += (_workers(f, fid, f.workers_c) + HostColony.ECON_SCALE - 1) / HostColony.ECON_SCALE
			_add(open, String(DE.SECTORS[int(f.kind[fid])].kind), 1)
		var closed_n := 0
		for k in co_by:
			closed_n += int(co_by[k])
		print("CS %s founded_later=%d open=%d people_shown=%d closed=%d records_lost=%d by=%s closed_kinds=%s open_kinds=%s" % [head,
			co_founded, open_n, heads, closed_n, co_lost, _pairs(co_by), _pairs(co_kind), _pairs(open)])

	func _pairs(d: Dictionary) -> String:
		var ks: Array = d.keys()
		ks.sort()
		var o := PackedStringArray()
		for k in ks:
			o.append("%s:%d" % [k, int(d[k])])
		return "[" + ",".join(o) + "]"

	## What an open public site can use now: "build" (all its goods are there), "carry" (the public holds some of them),
	## "coming" (the rest is on its way), "hand" (short of a good people can gather), "made" (short of a made one).
	func _site(c, cost: Array, got: Array, inc: Array) -> String:
		var full := true
		var r0 := ""
		for r in cost.size():
			if int(got[r]) < int(cost[r]):
				full = false
			if int(cost[r]) - int(got[r]) - int(inc[r]) <= 0:
				continue
			if mini(int(c.stock[r]) - int(c.stock_reserved[r]), int(c.cit.held(0, r))) > 0:
				return "carry"
			if r0 != "hand":
				r0 = "hand" if HostColony.COMMONS_KIND.has(r) else "made"
		return "build" if full else ("coming" if r0 == "" else r0)

	func _crew(c, t: int) -> void:
		var live := {}
		var ids := {}
		var best := ""
		for b in c.buildings:
			if int(b.get("own", 0)) != 0 or b.has("eo"):
				continue
			var up: bool = b.done and b.has("up")
			if b.done and not up:
				continue
			var cost: Array = Levels.step_cost(String(b.kind), int(b.up)) if up else Defs.cost_of(b)
			var got: Array = b.up_dl if up else b.delivered
			var w: String = "cut_off" if c._skip_unreachable(b) else _site(c, cost, got, b.up_inc if up else b.incoming)
			var key := "%s#%d%s" % [b.kind, int(b.id), "^%d" % int(b.up) if up else ""]
			live[key] = true
			ids[int(b.id)] = 0
			var row: Array = open_at.get(key, [t, 0, 0])
			row[1] += 1
			row[2] += 1 if w == "hand" or w == "made" or w == "cut_off" else 0
			open_at[key] = row
			_add(cr, "site_" + w, 1)
			if best == "" or SITE_ORDER.find(w) < SITE_ORDER.find(best):
				best = w
		for key: String in open_at.keys():
			if live.has(key):
				continue
			var row: Array = open_at[key]
			var gone: bool = c.building(int(key.get_slice("#", 1).get_slice("^", 0))) == null
			if not gone:
				st_n += 1
				st_ticks += t - int(row[0])
			print("ST seed=%d day=%.2f era=%s site=%s %s days=%.2f short_share=%d%%" % [sd, float(t) / DAY,
				"charter" if c.cit.chartered else "before", key, "gone" if gone else "done", float(t - int(row[0])) / DAY,
				int(row[2]) * 100 / int(row[1])])
			open_at.erase(key)
		if live.is_empty():
			return
		_add(cr, "samples", 1)
		_add(cr, "best_" + best, 1)
		_add(cr, "sites", live.size())
		var busy := 0
		var stand := 0
		for aid in c.cit.crew_ids():
			var a = c.agent(int(aid))
			if a == null or not HostColony._free_crew(a):
				continue
			_add(cr, "free", 1)
			var k := String(a.task.get("k", ""))
			var w := "other_" + k
			if (k == "haul" and ids.has(int(a.task.get("to", 0)))) or (k == "build" and ids.has(int(a.task.get("b", 0)))):
				w = "site_haul" if k == "haul" else "site_build"
				busy += 1
			elif k == "gather":
				w = "gather"
			elif k == "" or k == "wander":
				w = "stand"
				stand += 1
			_add(cr, "do_" + w, 1)
		_add(cr, "at_once_%s" % ("0" if busy == 0 else ("1-3" if busy <= 3 else ("4-6" if busy <= 6 else ("7-12" if busy <= 12 else "13+")))), 1)
		cr["max_busy"] = maxi(int(cr.get("max_busy", 0)), busy)

	func _worth(cost: Array) -> int:
		var v := 0
		for r in mini(cost.size(), DC.BASE_VP.size()):
			v += int(cost[r]) * int(DC.BASE_VP[r])
		return v

	## What was built and made since the charter, counted by value and not by number.
	func _value(c, t: int) -> void:
		var on: bool = c.cit.chartered
		if on and made_c.is_empty():
			made_c = Array(c.produced).duplicate()
		for b in c.buildings:
			var id := int(b.id)
			var cost: Array = Levels.cost_of(b) if b.done else []
			var v := _worth(cost)
			var was := int(bval.get(id, 0))
			bval[id] = maxi(v, was)
			if v <= was or not on:
				continue
			var who := _own_name(b)
			if who == "company" and int(b.eo) == 0:
				who = "state"
			_add(built, who, v - was)
			_add(built_n, who, 1)
			if who == "public":
				var step: Array = cost if was == 0 else Levels.step_cost(String(b.kind), Levels.lv(b))
				for r in mini(step.size(), built_r.size()):
					built_r[r] += int(step[r])
			print("BV seed=%d day=%.2f owner=%s site=%s#%d lv=%d value=%d" % [sd, float(t) / DAY, who, b.kind, id, Levels.lv(b), v - was])
		if not on or c.econ == null or not c.econ.chartered():
			return
		var f = c.econ.firms
		var fam := {}
		for row in c.econ.handover_firms():
			fam[int(row[1])] = true
		for fid in f.n:
			var key := int(f.serial[fid])
			var u := int(f.prod_d[fid])
			var was := int(prod_was.get(key, 0))
			prod_was[key] = u
			firm_v[0 if fam.has(fid) else 1] += (u - was if u >= was else u) * int(prices[int(f.s_g[int(f.kind[fid])])])

	func _val_line(c, head: String) -> void:
		if made_c.is_empty():
			return
		var o := ""
		for who in ["public", "state", "family", "company"]:
			o += " built_%s=%d n_%s=%d" % [who, int(built.get(who, 0)), who, int(built_n.get(who, 0))]
		var made: Array = []
		for r in made_c.size():
			made.append(int(c.produced[r]) - int(made_c[r]))
		var in_open := 0             # goods lying in public sites that are not finished
		var stands := [0, 0]         # value and levels of all finished public buildings
		var all := [0, 0]
		for b in c.buildings:
			var pub := _own_name(b) == "public"
			if b.done:
				all[0] += _worth(Levels.cost_of(b))
				all[1] += Levels.lv(b)
				if pub:
					stands[0] += _worth(Levels.cost_of(b))
					stands[1] += Levels.lv(b)
			if pub and (not b.done or b.has("up")):
				in_open += _worth(b.delivered if not b.done else b.up_dl)
		print("VAL %s people=%d%s in_open=%d made=%d firms_family=%d firms_other=%d stand_public=%d lv_public=%d stand_all=%d lv_all=%d" % [
			head, c.population(), o, in_open, _worth(made), firm_v[0], firm_v[1], stands[0], stands[1], all[0], all[1]])
		var x := ""
		for r in made.size():
			if int(made[r]) != 0 or int(built_r[r]) != 0:
				x += " %s=%d/%d/%d" % [String(Defs.RES_NAMES[r]).replace(" ", "_"), int(made[r]), int(built_r[r]), int(c.stock[r])]
		print("VR %s made/built_public/store%s" % [head, x])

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
		var o := ""
		var ck: Array = cr.keys()
		ck.sort()
		for k: String in ck:
			o += " %s=%d" % [k, int(cr[k])]
		print("CR %s%s" % [head, o])
		var last := "deaths=%d sites_done=%d site_days=%.2f" % [int(cit._stats.get("deaths", 0)), st_n, float(st_ticks) / DAY]
		cr.clear()
		if c.econ != null and c.econ.chartered():
			_econ(c, head)
			var f = c.econ.firms
			var open := 0
			for fid in f.n:
				open += 0 if int(f.status[fid]) == DE.FS_FREE else 1
			last += " companies=%d ever=%d family_rows=%d family_open=%d" % [open, int(f.next_serial),
				c.econ.cit_hand.get("rows", []).size(), c.econ.handover_firms().size()]
			_companies_line(c, head)
		print("SUM %s %s" % [head, last])
		_join_line(c, head)
		_val_line(c, head)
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

	func _join_line(c, head: String) -> void:
		var child := 0
		var hand := 0
		for a in c.agents:
			child += int(int(a.get("hh", 0)) > 0 and int(a.get("ls", 0)) == LS_CHILD)
			hand += int(int(a.get("hg", 0)) == 1)
		var closed := 0
		var posts := 0
		var filled := 0
		if c.econ != null and c.econ.chartered():
			var f = c.econ.firms
			closed = int(f.next_serial)
			for fid in f.n:
				if int(f.status[fid]) == DE.FS_FREE:
					continue
				closed -= 1
				for k in DE.WORK_CLS:
					posts += int(f.want_c[fid * DE.CLS_COUNT + k])
					filled += int(f.workers_c[fid * DE.CLS_COUNT + k])
		var mine := [0, 0, 0]
		var all := [0, 0, 0]
		for b in c.buildings:
			var lv: int = Levels.lv(b)
			if b.done and lv >= 3:
				all[mini(lv, 5) - 3] += 1
				mine[mini(lv, 5) - 3] += int(int(b.get("own", 0)) == 0 and not b.has("eo"))
		print("JN %s people=%d child=%d deaths=%d closed=%d posts=%d filled=%d hires=%d gatherers=%d meals=%d lv3=%d|%d lv4=%d|%d lv5=%d|%d" % [
			head, c.population(), child, int(c.cit._stats.get("deaths", 0)), closed, posts, filled,
			int(c.cit._stats.get("hires", 0)), hand, c.food_meals(), mine[0], all[0], mine[1], all[1], mine[2], all[2]])
		# Lane brick-first: the town's treasury and its debt at the end of every 20th day, and the days it was empty.
		print("TR %s (treasury/debt)%s empty_days=%d longest=%d days_behind_on_bills=%d" % [head, tr_row, tr_days, tr_most, tr_owes])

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


## Lane brick-4: from day LOOK_FROM on, once a minute, what the scripted player's rules and the game say about making each
## public building one level bigger. Reads only; a line set every --every days, numbers are averages over the samples:
## RU stands   kind=buildings at level 1/2/3/4, and who may be raised
## RW kind>to  what holds it: "GAME: ..." = Levels.can_upgrade's own words, "HE: ..." = the player's own rule
## RI          samples with no public upgrade open, with no site either, and what the game would have allowed then
## RP          want list, goods under their mark, makers told to stand down, power, crew, coal, treasury
## RO / RF     an upgrade seen begun / ended;  RX = an order the game refused, in its own words
class Look extends RefCounted:
	const LOOK_FROM := 50
	const RAISE := ["research_hut", "sawmill", "mason", "quarry"]    # TownPlayer._raise4
	var p = null
	var sd := 0
	var every := 5
	var n := 0
	var hold := {}               # "kind>to" -> {reason: building samples}
	var idle := {}
	var want := {}
	var tight := {}
	var stood := {}
	var up_at := {}              # id -> [to, first tick, kind]
	var refused := {}
	var low := [1 << 30, 0]      # least and summed power per cent of the public machines
	var low_n := 0
	var short_n := 0
	var sums := {}

	func _add(d: Dictionary, k: String, v := 1) -> void:
		d[k] = int(d.get(k, 0)) + v

	## Before the player clears the messages.
	func hear() -> void:
		for e in p.s.events:
			var line := str(e)
			if line.begins_with("Can't "):
				_add(refused, line.left(120))

	func step() -> void:
		var t: int = p.s.tick
		if t < LOOK_FROM * DAY or t % MIN != 0:
			return
		_look(t)
		if t % (every * DAY) == 0 and t > LOOK_FROM * DAY:
			_report(t)

	## The player's own rule for a building the game would let him raise ("" = he orders it at his next look).
	func _rule(b: Dictionary, to: int, bricks: bool, any_up: bool, low_up: bool, kinds: Array) -> String:
		if low_up:
			return "one upgrade is open"
		if bricks and to == 3 and RAISE.has(b.kind):
			return "one upgrade is open" if any_up else ""
		if not kinds.has(b.kind):
			if b.kind == "coal_generator":
				return "not on his list: power is not short"
			for r in BT.MARKS:
				if p._real(BT.MARKS[r][2]) == b.kind:
					return "not on his list: its good is not short"
			return "never on his list"
		if b.kind == "research_hut" and to > 3:
			return "never on his list"
		var cost: Array = Levels.upgrade_cost(b.kind, to - 1, to)
		for r in Defs.RES_COUNT:
			if p._have(r) - int(p.owed4[r]) < (int(cost[r]) + 1) / 2:
				return "on his list, under half the %s in store" % Defs.RES_NAMES[r]
		return ""

	func _whole(kind: String, to: int) -> bool:
		var cost: Array = Levels.upgrade_cost(kind, to - 1, to)
		for r in Defs.RES_COUNT:
			if p._have(r) - int(p.owed4[r]) < int(cost[r]):
				return false
		return true

	func _look(t: int) -> void:
		var c = p.s.colony
		n += 1
		var pubs: Array = []
		var any_up := false
		var low_up := false
		var sites := 0
		var now := {}
		for b in c.buildings:
			if int(b.get("own", 0)) != 0 or b.has("eo"):
				continue
			pubs.append(b)
			sites += int(not b.done and b.kind != "power_pole")
			if b.has("up"):
				any_up = true
				low_up = low_up or int(b.up) < 3
				now[int(b.id)] = true
				if not up_at.has(int(b.id)):
					up_at[int(b.id)] = [int(b.up), t, b.kind]
					print("RO seed=%d day=%.1f %s#%d to %d begun" % [sd, float(t) / DAY, b.kind, int(b.id), int(b.up)])
		for id in up_at.keys():
			if not now.has(id):
				print("RF seed=%d day=%.1f %s#%d to %d ended after %.1f days" % [sd, float(t) / DAY, up_at[id][2], id, up_at[id][0], float(t - int(up_at[id][1])) / DAY])
				up_at.erase(id)
		var q: Vector2i = p._power4()
		var kinds: Array = ["coal_generator"] if q.y < q.x + 20 else []
		short_n += int(not kinds.is_empty())
		kinds.append("research_hut")
		for r in p.tight_at:
			kinds.append(p._real(BT.MARKS[r][2]))
			_add(tight, Defs.RES_NAMES[r])
		var bricks: bool = c.cit != null and c.cit.chartered and c.tech.unlocked("brickmaking")
		var can := [0, 0, 0, 0]      # to level 3, ... goods whole; to level 2, ... goods whole
		var none_open: bool = not any_up
		for b in pubs:
			if b.done and p.busy4.get(int(b.id), true) == false:
				_add(stood, b.kind)
			if b.done and int(Levels.row(b).get("power_use", 0)) > 0:
				low[0] = mini(low[0], int(b.get("pw", 0)))
				low[1] += int(b.get("pw", 0))
				low_n += 1
			if not Levels.has_levels(b.kind) or not b.done:
				continue
			var lv: int = Levels.lv(b)
			var no := String(Levels.can_upgrade(c, b, lv + 1))
			if lv < 3 and no == "":
				var i := 0 if lv == 2 else 2
				can[i] += 1
				can[i + 1] += int(_whole(b.kind, lv + 1))
			if lv >= 3:
				continue
			var k := "%s>%d" % [b.kind, lv + 1]
			if not hold.has(k):
				hold[k] = {}
			var why := "GAME: " + no
			if no == "":
				var he := _rule(b, lv + 1, bricks, any_up, low_up, kinds)
				why = "HE: " + (he if he != "" else "orders it next")
			_add(hold[k], why)
		_add(idle, "no_upgrade_open", int(none_open))
		_add(idle, "nor_a_site", int(none_open and sites == 0))
		if none_open:
			_add(idle, "level3_allowed", int(can[0] > 0))
			_add(idle, "level3_allowed_goods_whole", int(can[1] > 0))
			_add(idle, "level2_allowed", int(can[2] > 0))
			_add(idle, "level2_allowed_goods_whole", int(can[3] > 0))
		for w in p.wish_now.split(";", false):
			_add(want, w.strip_edges())
		_add(sums, "people", c.population())
		_add(sums, "crew", c.cit.crew_ids().size())
		_add(sums, "free_crew", p._free4().size())
		_add(sums, "sites", sites)
		_add(sums, "power_want", q.x)
		_add(sums, "power_give", q.y)
		for r in [Defs.Res.COAL, Defs.Res.IRON, Defs.Res.LOGS, Defs.Res.PLANKS, Defs.Res.CUT_STONE, Defs.Res.BRICKS, Defs.Res.PARTS, Defs.Res.STEEL]:
			_add(sums, Defs.RES_NAMES[r], p._have(r))

	## The deposits of one ore the player looks at (TownPlayer._dep_spot): what is left, and why a mine may not stand there.
	func _deposits(c, dep: int) -> String:
		var rad: int = Defs.COLONY_RADIUS
		var all := 0
		var live := 0
		var left := 0
		var why := {}
		for d in p.s.world.deposits_in_rect(c.home.x - rad, c.home.y - rad, 2 * rad + 1, 2 * rad + 1):
			if int(d.kind) != dep:
				continue
			all += 1
			if c.deposit_left(int(d.id)) <= 0:
				continue
			live += 1
			left += int(c.deposit_left(int(d.id)))
			for q in d.tiles:
				for oy in [0, -1]:
					for ox in [0, -1]:
						var no := String(p.s.placement_error("mine", posmod(int(q.x) + ox, Defs.WORLD_W), int(q.y) + oy))
						_add(why, no if no != "" else "free")
		return "deposits=%d not_empty=%d left=%d corners: %s" % [all, live, left, str(why)]

	## Averages over the samples, the biggest first.
	func _avg(d: Dictionary) -> String:
		var ks: Array = d.keys()
		ks.sort_custom(func(a, b): return int(d[a]) > int(d[b]) or (int(d[a]) == int(d[b]) and str(a) < str(b)))
		var o := PackedStringArray()
		for k in ks:
			o.append("%s=%.2f" % [k, float(d[k]) / maxi(1, n)])
		return " | ".join(o)

	func _report(t: int) -> void:
		var head := "seed=%d day=%d" % [sd, t / DAY]
		var c = p.s.colony
		var lvs := {}
		for b in c.buildings:
			if int(b.get("own", 0)) != 0 or b.has("eo") or not Levels.has_levels(b.kind):
				continue
			if not lvs.has(b.kind):
				lvs[b.kind] = [0, 0, 0, 0, 0]
			lvs[b.kind][clampi(Levels.lv(b), 1, 4) if b.done else 0] += 1
		var o := PackedStringArray()
		var ks: Array = lvs.keys()
		ks.sort()
		for k in ks:
			o.append("%s=%d/%d/%d/%d+%d" % [k, lvs[k][1], lvs[k][2], lvs[k][3], lvs[k][4], lvs[k][0]])
		print("RU %s (level 1/2/3/4 + sites) %s" % [head, " ".join(o)])
		ks = hold.keys()
		ks.sort()
		for k in ks:
			print("RW %s %s %s" % [head, k, _avg(hold[k])])
		print("RI %s samples=%d %s" % [head, n, _avg(idle)])
		print("RP %s want: %s ;; short: %s ;; stood down: %s" % [head, _avg(want), _avg(tight), _avg(stood)])
		print("RP %s power_short_by_his_rule=%.2f machines_power least=%d mean=%d ;; treasury=%d arrears=%s ;; %s" % [head, float(short_n) / maxi(1, n),
			low[0] if low_n > 0 else -1, low[1] / maxi(1, low_n), c.econ.ledger.bal(DE.ACC_GOV), c.econ.gov.in_arrears(), _avg(sums)])
		print("RX %s refused orders %s said=%s" % [head, str(refused), str(p.said)])
		for dep in [Defs.Deposit.COAL, Defs.Deposit.IRON]:
			print("RD %s %s %s" % [head, "coal" if dep == Defs.Deposit.COAL else "iron", _deposits(c, dep)])
		n = 0
		short_n = 0
		low = [1 << 30, 0]
		low_n = 0
		for d in [hold, idle, want, tight, stood, sums, refused]:
			d.clear()


class ProbedTown extends BT.TownPlayer:
	var look: Look = null
	var probe: Probe = null
	var shift := 0               # --neutral: ticks each order after the charter waits (the first one alone ended in the same HASH in 11 of 14 towns)
	var due := -1
	var told := false

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)

	func _think() -> void:
		if shift > 0 and s.colony.cit != null and s.colony.cit.chartered:
			due = int(s.tick) + shift
			return
		super()

	func _hear() -> void:         # once after each step
		if look != null:
			look.hear()
		super()
		if due >= 0 and int(s.tick) >= due:
			due = -1
			var n: int = s.pending_count()
			super._think()
			if s.pending_count() > n and not told:
				told = true
				print("NEUTRAL orders after the charter %d ticks late, the first at day %.4f" % [shift, float(s.tick) / DAY])
		if probe != null:
			probe.step()
		if look != null:
			look.step()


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
		p.shift = clampi(int(_arg("neutral", "0")), 0, 200)
		world = p.s
		if probe != null:
			probe.s = world
			p.probe = probe
			p.look = Look.new()
			p.look.p = p
			p.look.sd = sd
			p.look.every = probe.every
		end = p.play_chain(float(days), wall)
		print("JM seed=%d broke=%d deaths=%d %s ms=[%s]" % [sd, p.broke, p.deaths, p.levels(), ",".join(p.ms_rows)])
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
