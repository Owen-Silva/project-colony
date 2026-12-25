extends SceneTree
## Lane home-check: why does no family home grow after the charter (sim/citizens/home_growth.gd)? Reads only.
## Right before the step in which the day's growth pass runs, every full home with a couple gets the FIRST condition that
## stops it, in the order the game asks: cap | per | poor (the working classes hold nothing over their needs) | tech |
## goods | up (growing already) | price | lot | go (nothing stops it). Right after that step: how many did grow.
##   godot --headless --path . -s tools/qa/home_check.gd -- --town=play [--jobs=1] [--reserve=0] [--days=40]
##   godot --headless --path . -s tools/qa/home_check.gd -- --town=bricks --seed=1 [--days=60] [--wall=4000]
## --town=play = the charter test's town with play-1224's fair set-up (charter_life.gd --fair=1), signed on day 8.
## --town=bricks = an ordinary town of bricks_town.gd's scripted player, --days after ITS charter.
## --reserve=0 = the state's reserve of the goods a home grows with is set to 0 right after signing (econ_set_reserve).
## --keep=floor = the rule since lane home-keep: held back is the reserve or one building's worth, the smaller (GOODS lines).
## --seed=N with --town=play = the same town on another map. --sites=1 = the player places a barracks, a warehouse and a
## weaver on days 2, 10 and 20 after signing. SITE = one public building (or level up): days from placing to done.
## --late=54,56,58 = the same three buildings once more on those days, meant for after homes have grown. BEFORE = what the
## town looked like when one was placed; LATE = days to finish, what it waited for, what reached growing homes meanwhile.
## --late=short = a school, a clinic and a warehouse together, in the first hour after day 20 in which at least two family
## homes are open and miss planks that are not on their way either. SHORT = that hour, or none until day 60 and the most
## such homes seen in one hour.
## --mode=firms = only what companies do, no question about homes; runs on v0.3.1 too. FIRMS = one row a day, FIRMSUM at the
## end: hours from start to finish of every site, companies open a day, people who go hungry and arrears (looked at hourly),
## worth of the public buildings (base value of their materials).
## --probe=0 = nothing is read: the HASH must be the same as with 1, or the probe changes the town.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const GROWTH := "res://sim/citizens/home_growth.gd"
const DC := preload("res://sim/citizens/defs_cit.gd")
const T = preload("res://tests/test_citizens_charter.gd")
const BT = preload("res://tools/qa/bricks_town.gd")
const DAY := Defs.DAY_TICKS
const PRE := 8 * DAY
const FED := 1500
const KEEP := 60
const KEEP_HOME := 400
const LOOK := 25                  # ticks between two looks at the growing homes and the --late buildings
const STOPS := ["cap", "per", "poor", "tech", "goods", "up", "price", "lot", "go"]

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("HC error: %s:%d: %s" % [file, line, why if why != "" else code])

class Watch:
	var Growth = load(GROWTH) if ResourceLoader.exists(GROWTH) else null      # v0.3.1 has no such rule
	var tag := ""
	var on := true
	var signed := -1              # tick the charter was first seen
	var due := false
	var grown0 := 0
	var base := {}
	var born0 := 0
	var pop0 := 0
	var days := 0
	var days_full := 0            # days with at least one full home with a couple
	var days_go := 0              # days with one nothing stops
	var sum := {}
	var short := {}               # good -> days it closed a step that is open by tech
	var by_state := {}            # good -> such days on which it would have been enough without the state's reserve
	var go_last := 0
	var lots := {}
	var keep_floor := false
	var gold_low := -1            # the least the treasury held at any full hour
	var gold0 := 0
	var lack_h := 0               # hours in which an open public site missed more of a building material than the store held
	var lack := {}                # building material -> [those hours, hours the store held less than one building's worth]
	var stock_low := {}           # building material -> the least the public store held at any full hour
	var open := {}                # public building id * 16 + the level it grows to (0 = being built) -> tick first seen
	var built: Array[int] = []    # hours each finished one took
	var late: Array[Dictionary] = []   # the --late buildings, in the order they were placed
	var rising := {}              # id of a growing family home -> [kind, level it grows to, goods that reached it so far]
	var drawn: Array = []         # [tick, good, units] that reached growing homes
	var jobs := {}                # company building site (pid) -> [kind, state, planks that reached it]
	var moved := {}               # what the market counted since signing: "made", "sold", "homes" (planks), "logs", "logs_sold"
	var seen := {}                # the market's own counters of today at the last look
	var sites_got := 0            # planks that reached company sites
	var yday := {}                # moved and the site counts at the last daily row
	var firms_only := false
	var span := {"done": [], "cancelled": []}   # hours from start to end of each company site that ended
	var live_h := []              # hours the open ones have waited so far (last look)
	var worth0 := 0
	var hrs := {"n": 0, "hungry": 0, "hungry_any": 0, "arrears": 0, "firms": 0, "people": 0}
	var full_store := false       # signed with a reserve of a home's good above one building's worth (the rule's case)

	func before(s) -> void:
		var c = s.colony
		due = false
		if c.econ == null or not Charter.chartered(c):
			return
		if signed < 0:
			signed = s.tick
			base = c.cit._stats.duplicate()
			born0 = c.families.births_total
			pop0 = c.population()
			var goods := []
			for r in home_goods():
				if on and not firms_only and int(c.econ.gov.reserve[r]) > int(c.cit_host._build_floor(r)):
					full_store = true
				goods.append("%s=%d/%d" % [Defs.RES_IDS[r], int(c.econ.gov.reserve[r]), int(c.cit.pub[r])])
			worth0 = worth(c)
			print("HC SIGNED %s day=%.2f people=%d reserve/store %s" % [tag, float(s.tick) / DAY, pop0, " ".join(goods)])
		if int(s.day_time) + 1 < DAY:
			return
		due = true
		grown0 = int(c.cit._stats.get("homes_grown", 0))
		if on and firms_only:
			days += 1
			_planks(c.econ, c)
			_firms(s, c)
		elif on:
			_read(s, c)
			c.cit_host._need_tick = -1      # counted here on the step's own tick: the step counts for itself
			if "_mk_tick" in c.cit_host:       # older trees have no such count
				c.cit_host._mk_tick = -1
			c.forget_tick()

	func after(s) -> void:
		if on and signed >= 0 and int(s.tick) % 750 == 0:
			_town(s, s.colony)
			_hour(s.colony)
		if on and signed >= 0 and int(s.tick) % LOOK == 0:
			if not firms_only:
				_homes(s, s.colony)
			_late(s, s.colony)
			_market(s.colony.econ)
		if not due:
			return
		due = false
		var c = s.colony
		var st: Dictionary = c.cit._stats
		print("HC GREW %s d=%d today=%d foretold=%d homes_grown=%d weddings=%d births=%d people=%d idle=%d expecting=%d" % [tag, days,
			int(st.get("homes_grown", 0)) - grown0, go_last, since(st, "homes_grown"), since(st, "weddings"),
			int(c.families.births_total) - born0, c.population(), c.idle_count(), c.families.pending_births()])
		if on:
			c.forget_tick()

	## Company building sites and the plank market, look by look. Reads only.
	func _market(e) -> void:
		var m = e.market
		var g: int = DE.good_of_res(Defs.Res.PLANKS)
		var lg: int = DE.good_of_res(Defs.Res.LOGS)
		var now := {"made": int(m.added_d[g]), "sold": int(m.sold_d[g]), "homes": int(m.hh_d[g]), "logs": int(m.added_d[lg]), "logs_sold": int(m.sold_d[lg])}
		for k in now:
			var was: int = int(seen.get(k, now[k]))
			moved[k] = int(moved.get(k, 0)) + (int(now[k]) - was if int(now[k]) >= was else int(now[k]))   # (it starts at 0 each day)
		seen = now
		for p in e.construction.projects:
			if int(p.owner) < DE.ACC_FIRM:
				continue
			var got := 0
			for x in p.mats:
				if int(x[0]) == g:
					got += int(x[2])
			var was: Array = jobs.get(int(p.pid), [String(p.kind), "", 0])
			var st := String(p.state)
			if span.has(st) and was[1] != st:
				span[st].append(int(p.end_h) - int(p.h0) if int(p.end_h) >= 0 else int(e.h) - int(p.h0))
			sites_got += maxi(0, got - int(was[2]))
			jobs[int(p.pid)] = [String(p.kind), String(p.state), maxi(got, int(was[2]))]

	static func worth(c) -> int:
		var v := 0
		for b in c.buildings:
			if not b.done or int(b.get("own", 0)) != 0 or int(b.get("eo", 0)) > 0:
				continue
			var cost: Array = Levels.cost_of(b)
			for r in mini(cost.size(), DC.BASE_VP.size()):
				v += int(cost[r]) * int(DC.BASE_VP[r])
		return v

	func _hour(c) -> void:
		var h := 0
		for a in c.agents:
			h += int(int(a.get("hun", 0)) >= 10)
		hrs.n += 1
		hrs.hungry += h
		hrs.hungry_any += int(h > 0)
		hrs.arrears += int(c.econ.gov.in_arrears())
		hrs.firms += int(c.econ.firms.count())
		hrs.people += int(c.population())

	func _firms(s, c) -> void:
		var by := {}
		for b in c.buildings:
			if b.done and int(b.get("own", 0)) == 0 and int(b.get("eo", 0)) == 0 and int(b.get("workers", 0)) > 0:
				by[String(b.kind)] = int(by.get(String(b.kind), 0)) + int(b.workers)
		print("HC FIRMS %s d=%d firms=%d sites=%s people=%d births=%d idle=%d crew=%d places=%d worth=%d treasury=%d hours=%s public_posts=%s" % [tag, days,
			c.econ.firms.count(), str(company()).replace(" ", ""), c.population(), int(c.families.births_total) - born0, c.idle_count(),
			c.cit._crew.size(), c.cit.crew_places(), worth(c), int(c.econ.ledger.bal(DE.ACC_GOV)), str(hrs).replace(" ", ""), str(by).replace(" ", "")])

	func firms_end(s, c) -> void:
		live_h = []
		for p in c.econ.construction.projects:
			if int(p.owner) >= DE.ACC_FIRM and String(p.state) in ["queued", "active"]:
				live_h.append(int(c.econ.h) - int(p.h0))
		print("HC FIRMSUM %s n=%s firms_end=%d worth=%d->%d hours=%s births=%d people=%d->%d done_h=%s cancelled_h=%s open_h=%s" % [tag,
			str(company()).replace(" ", ""), c.econ.firms.count(), worth0, worth(c), str(hrs).replace(" ", ""),
			int(c.families.births_total) - born0, pop0, c.population(), str(span.done).replace(" ", ""),
			str(span.cancelled).replace(" ", ""), str(live_h).replace(" ", "")])

	func company() -> Dictionary:
		var n := {"started": jobs.size(), "finished": 0, "cancelled": 0, "open": 0}
		for k in jobs:
			var st: String = jobs[k][1]
			n["finished" if st == "done" else ("cancelled" if st == "cancelled" else "open")] += 1
		return n

	## One row a day: PLANKS = made, sold, to families, to company sites; the makers; the price. CSITES = who waits.
	func _planks(e, c) -> void:
		var g: int = DE.good_of_res(Defs.Res.PLANKS)
		var lg: int = DE.good_of_res(Defs.Res.LOGS)
		var m = e.market
		var fm = e.firms
		var tot := moved.duplicate()
		tot["to_sites"] = sites_got
		tot.merge(company())
		var day := {}
		for k in tot:
			if k != "open":
				day[k] = int(tot[k]) - int(yday.get(k, 0))
		yday = tot
		var firms := {}
		for si in fm.s_g.size():
			if int(fm.s_g[si]) == g or int(fm.s_g[si]) == lg:
				firms["planks" if int(fm.s_g[si]) == g else "logs"] = "%d make %d a day" % [int(fm.producers(si)), int(fm.sector_rate_h(si)) * DE.HOURS_PER_DAY]
		var own := 0
		for b in c.buildings:
			own += int(b.workers) if b.done and String(b.kind) == "sawmill" and int(b.get("own", 0)) == 0 and not b.has("eo") else 0
		print("HC PLANKS %s d=%d today %s | open=%d | on offer planks=%d (state %d) logs=%d | price planks=%d logs=%d | companies %s | town sawmill crew=%d store=%d" % [
			tag, days, str(day).replace(" ", ""), tot.open, int(m.supply(g)), int(m.offered(DE.ACC_GOV, g)), int(m.supply(lg)), int(m.prices[g]), int(m.prices[lg]),
			firms, own, int(c.cit.pub[Defs.Res.PLANKS])])
		var n := {"live": 0, "wait": 0, "permit": 0, "none_yet": 0, "idle8": 0, "need": 0, "got": 0, "need8": 0, "oldest_d": 0}
		var kinds := {}
		for p in e.construction.projects:
			if String(p.state) != "queued" and String(p.state) != "active":
				continue
			n.live += 1
			for x in p.mats:
				var miss: int = int(x[1]) - int(x[2])
				if int(x[0]) != g or miss <= 0:
					continue
				var idle: int = (int(e.h) - int(p.last_h)) / DE.HOURS_PER_DAY
				n.wait += 1
				n.permit += int(not bool(p.approved))
				n.none_yet += int(int(x[2]) == 0)
				n.need += miss
				n.got += int(x[2])
				n.idle8 += int(idle >= 8)
				n.need8 += miss if idle >= 8 else 0
				n.oldest_d = maxi(int(n.oldest_d), idle)
				kinds[String(p.kind)] = int(kinds.get(String(p.kind), 0)) + miss
		print("HC CSITES %s d=%d planks %s by_kind=%s" % [tag, days, str(n).replace(" ", ""), str(kinds).replace(" ", "")])

	## Goods that reached growing family homes since the last look. Reads only.
	func _homes(s, c) -> void:
		for id in c._upg:
			var b = c.building(int(id))
			if b != null and b.has("up") and int(b.get("own", 0)) > 0 and int(b.get("up_by", 0)) > 0 and not rising.has(int(id)):
				rising[int(id)] = [String(b.kind), int(b.up), Defs.zeros()]
		for id in rising.keys():
			var b = c.building(id)
			var h: Array = rising[id]
			var now: Array = h[2]
			var over: bool = b == null or not b.has("up")
			if not over:
				now = b.up_dl
			elif b != null and Levels.lv(b) >= int(h[1]):
				now = Levels.step_cost(h[0], h[1])          # finished between two looks: all of it came
			for r in mini(now.size(), Defs.RES_COUNT):
				if int(now[r]) > int(h[2][r]):
					drawn.append([int(s.tick), r, int(now[r]) - int(h[2][r])])
			if over:
				rising.erase(id)
			else:
				h[2] = now.duplicate()

	func reached(from: int, to: int) -> Dictionary:
		var out := {}
		for x in drawn:
			if int(x[0]) > from and int(x[0]) <= to:
				out[Defs.RES_IDS[x[1]]] = int(out.get(Defs.RES_IDS[x[1]], 0)) + int(x[2])
		return out

	## The family homes (new ones and growing ones) that miss planks which are not on their way: how many, and the planks.
	static func short_homes(c) -> Vector2i:
		var out := Vector2i.ZERO
		for b in c.buildings:
			if int(b.get("own", 0)) <= 0 or not DC.is_home(String(b.kind)):
				continue
			var left := 0
			if not b.done:
				left = int(Defs.cost_of(b)[Defs.Res.PLANKS]) - int(b.delivered[Defs.Res.PLANKS]) - int(b.incoming[Defs.Res.PLANKS])
			elif b.has("up") and int(b.get("up_by", 0)) > 0:
				left = int(Levels.step_cost(String(b.kind), int(b.up))[Defs.Res.PLANKS]) - int(b.up_dl[Defs.Res.PLANKS]) \
					- int(b.up_inc[Defs.Res.PLANKS])
			if left > 0:
				out += Vector2i(1, left)
		return out

	func placed(s, d: int, kind: String, id: int, short := false) -> void:
		if not on:
			return
		var c = s.colony
		_homes(s, c)
		var b = c.building(id) if id != 0 else null
		var need := []
		if b != null:
			var cost: Array = Defs.cost_of(b)
			for r in cost.size():
				if int(cost[r]) > 0:
					need.append("%s=%d/%d" % [Defs.RES_IDS[r], int(cost[r]), int(c.cit.pub[r])])
		var grown := since(c.cit._stats, "homes_grown")
		var got := reached(int(s.tick) - 5 * DAY, int(s.tick))
		var x := {"kind": kind, "id": id, "d": d, "tick": int(s.tick), "goods": -1, "done": -1, "gone": id == 0, "wait": {},
			"grown": grown, "got": got, "real": short or (full_store and grown > 0 and not got.is_empty())}
		late.append(x)
		print("HC BEFORE %s d=%d %s #%d full_store=%s homes_grown=%d growing_now=%d reached_homes_5d=%s need/store %s exercised=%s" % [tag, d,
			kind, id, full_store, grown, rising.size(), str(got).replace(" ", ""), " ".join(need), x.real])

	## The --late buildings: when the goods were in, when it stood, which good neither lay on site, was on its way nor was in the store.
	func _late(s, c) -> void:
		for x in late:
			if x.gone or int(x.done) >= 0:
				continue
			var b = c.building(int(x.id))
			if b == null:
				x.gone = true
				continue
			if b.done:
				x.done = int(s.tick)
				if int(x.goods) < 0:
					x.goods = int(s.tick)
				continue
			var cost: Array = Defs.cost_of(b)
			var all := true
			for r in mini(cost.size(), Defs.RES_COUNT):
				var left: int = int(cost[r]) - int(b.delivered[r])
				all = all and left <= 0
				if left - int(b.incoming[r]) > int(c.cit.pub[r]):
					var k: String = Defs.RES_IDS[r]
					x.wait[k] = int(x.wait.get(k, 0)) + LOOK
			if all and int(x.goods) < 0:
				x.goods = int(s.tick)

	func late_end(s) -> void:
		var n := 0
		for x in late:
			n += 1
			var to: int = int(x.done) if int(x.done) >= 0 else int(s.tick)
			var waits := []
			for k in x.wait:
				waits.append("%s:%.3f" % [k, float(x.wait[k]) / DAY])
			print("HC LATE %s n=%d %s #%d placed=%d state=%s done=%.3f days=%.3f goods_in=%.3f waited=%s grown_before=%d reached_5d=%s reached_meanwhile=%s exercised=%s" % [
				tag, n, x.kind, x.id, x.d, "gone" if x.gone else ("done" if int(x.done) >= 0 else "open"), float(to - signed) / DAY,
				float(to - int(x.tick)) / DAY, float((int(x.goods) if int(x.goods) >= 0 else to) - int(x.tick)) / DAY,
				"none" if waits.is_empty() else ",".join(waits), x.grown, str(x.got).replace(" ", ""),
				str(reached(int(x.tick), to)).replace(" ", ""), x.real])

	## Lane firm-goods: does the state itself miss a material for a public site? (The host's count is thrown away after.)
	func _lacks(c) -> void:
		var h = c.cit_host
		var any := false
		for r in Defs.RES_COUNT:
			var need: int = 0 if int(Defs.MEAL_VALUE[r]) > 0 else int(h._site_need(0, r))
			var one: int = 0 if int(Defs.MEAL_VALUE[r]) > 0 else int(h._build_floor(r))
			if need <= 0 and one <= 0:
				continue
			var row: Array = lack.get(Defs.RES_IDS[r], [0, 0])
			row[0] += int(int(c.cit.pub[r]) < need)
			row[1] += int(int(c.cit.pub[r]) < one)
			lack[Defs.RES_IDS[r]] = row
			any = any or int(c.cit.pub[r]) < need
		lack_h += int(any)
		h._need_tick = -1

	## Treasury, building materials and public sites, once an hour. Reads only.
	func _town(s, c) -> void:
		var gold: int = int(c.econ.ledger.bal(DE.ACC_GOV))
		if gold_low < 0:
			gold0 = gold
		gold_low = gold if gold_low < 0 else mini(gold_low, gold)
		for r in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS]:
			stock_low[r] = mini(int(stock_low.get(r, 1 << 40)), int(c.cit.pub[r]))
		_lacks(c)
		var now := {}
		var kinds := {}
		for b in c.buildings:
			if int(b.get("own", 0)) != 0 or int(b.get("eo", 0)) > 0:
				continue
			if not b.done or (b.has("up") and int(b.get("up_by", 0)) == 0):
				var k: int = int(b.id) * 16 + (int(b.up) if b.done else 0)
				now[k] = true
				kinds[k] = b.kind
				if not open.has(k):
					open[k] = int(s.tick)
		for k in open.keys():
			if now.has(k):
				continue
			var b = c.building(k / 16)
			var hours: int = (int(s.tick) - int(open[k])) / 750
			var done: bool = b != null and (b.done if k % 16 == 0 else Levels.lv(b) >= k % 16)
			if done:
				built.append(hours)
			print("HC SITE %s #%d %s%s placed=%.2f %s=%.2f days=%.2f" % [tag, k / 16, "?" if b == null else str(b.kind),
				"" if k % 16 == 0 else " to level %d" % (k % 16), float(int(open[k]) - signed) / DAY,
				"done" if done else "gone", float(int(s.tick) - signed) / DAY, float(int(s.tick) - int(open[k])) / DAY])
			open.erase(k)
		if int(s.tick) % DAY == 0:
			var waits := []
			for k in open:
				waits.append("#%d %s %.1fd" % [k / 16, kinds[k], float(int(s.tick) - int(open[k])) / DAY])
			print("HC TOWN %s day=%.1f treasury=%d low=%d logs=%d stone=%d planks=%d sites_open=%d %s" % [tag,
				float(int(s.tick) - signed) / DAY, gold, gold_low, c.cit.pub[Defs.Res.LOGS], c.cit.pub[Defs.Res.STONE],
				c.cit.pub[Defs.Res.PLANKS], open.size(), " ; ".join(waits)])

	func since(st: Dictionary, k: String) -> int:
		return int(st.get(k, 0)) - int(base.get(k, 0))

	static func home_goods() -> Array:
		var out := []
		for at in Levels.max_level("shelter"):
			var step: Array = Levels.step_cost(Levels.place_as("shelter", at)[0], at + 1)
			for r in step.size():
				if int(step[r]) > 0 and not out.has(r):
					out.append(r)
		return out

	func _read(s, c) -> void:
		var h = c.cit_host
		var e = c.econ
		days += 1
		var n_all: int = c.population()
		_planks(e, c)
		var cap: bool = h.cit_at_cap()
		var allowed: int = (n_all + Growth.PER - 1) / Growth.PER
		var running: int = h.cit_upgrades_running()
		var money: Array = h.cit_savings()
		var poor: bool = int(money[0]) <= 0 or int(money[1]) <= 0
		# --- the steps: tech, then each good with what every reserve takes
		var lock := {}
		var price := {}
		var lack := {}
		var goods := home_goods()
		var held := {}
		var site := {}
		var state := {}
		var co := {}
		var own := {}
		for r in goods:
			held[r] = int(c.cit.held(0, r))
			site[r] = int(h._site_need(0, r))
			state[r] = mini(int(h._state_keep(r)), int(h._build_floor(r))) if keep_floor else int(h._state_keep(r))
			co[r] = 0
			own[r] = 0
		h._less_company_sites(e, co)
		h._less_own_use(own)
		for at in Levels.max_level("shelter"):
			var kind: String = Levels.place_as("shelter", at)[0]
			var fk: String = Levels.place_as("shelter", at + 1)[0]
			var why: String = Levels.level_unlocked(c, kind, at + 1)
			if why == "" and fk != kind and not c.tech.kind_unlocked(fk):
				why = "%s locked" % fk
			if why != "":
				lock[at] = why
			var step: Array = Levels.step_cost(kind, at + 1)
			var p := 0
			var miss := []
			for r in step.size():
				var need: int = int(step[r])
				if need <= 0:
					continue
				var g: int = DE.good_of_res(r)
				p += need * int(e.market.price(g)) if g >= 0 else 0
				var spare: int = held[r] - site[r] - state[r] + co[r] + own[r]
				if g < 0 or spare < need:
					miss.append(Defs.RES_IDS[r])
				if why == "":
					print("HC GOODS %s d=%d lv%d>%d %s need=%d held=%d -sites=%d -state=%d -company=%d -workshops=%d spare=%d%s" % [
						tag, days, at, at + 1, Defs.RES_IDS[r], need, held[r], site[r], state[r], -int(co[r]), -int(own[r]), spare,
						" SHORT" if spare < need else ""])
					if spare < need:
						var k := "lv%d:%s" % [at, Defs.RES_IDS[r]]
						short[k] = int(short.get(k, 0)) + 1
						by_state[k] = int(by_state.get(k, 0)) + int(spare + int(state[r]) >= need)
			price[at] = p
			lack[at] = miss
		var offer: Array = h.cit_growth_offer()
		# --- the homes
		var n := {}
		for k in STOPS:
			n[k] = 0
		var alone := {"goods": 0, "price": 0, "lot": 0}     # each asked by itself, whatever stops the home first
		var lv := {}
		var couples := 0
		var full := 0
		var notes := []
		var lot_n := {}
		for hid in c.cit.hh.ids():
			var mem = c.cit.hh.members[hid]
			var able := 0
			for aid in mem:
				able += int(int(h.cit_ls(int(aid))) == 0)
			if able < 2:
				continue
			couples += 1
			var bid: int = int(c.cit.hh.home[hid])
			var b = c.building(bid) if bid > 0 else null
			if b == null or not b.done or int(b.get("own", 0)) != hid or mem.size() < int(Levels.row(b).get("beds", 0)) \
					or mem.size() < Growth.LEAST:
				continue
			var at: int = Levels.lv(b)
			if at >= Levels.max_level("shelter"):
				continue
			full += 1
			lv[at] = int(lv.get(at, 0)) + 1
			var share: int = mem.size() * int(money[0]) / int(money[1]) if int(money[1]) > 0 else 0
			var lot: String = "" if b.has("up") else Levels.can_upgrade(c, b, at + 1, hid)
			var no_goods: bool = not lack[at].is_empty()
			alone.goods += int(no_goods)
			alone.price += int(share < int(price[at]))
			alone.lot += int(lot != "")
			if lot != "":
				var w := lot.get_slice(":", 0).left(60) + (":" + lot.get_slice(":", 1).left(40) if lot.contains(":") else "")
				lot_n[w] = int(lot_n.get(w, 0)) + 1
				lots[w] = int(lots.get(w, 0)) + 1
			var why := "go"
			if cap:
				why = "cap"
			elif allowed <= running:
				why = "per"
			elif poor:
				why = "poor"
			elif lock.has(at):
				why = "tech"
			elif no_goods:
				why = "goods"
			elif b.has("up"):
				why = "up"
			elif share < int(price[at]):
				why = "price"
			elif lot != "":
				why = "lot"
			n[why] += 1
			if notes.size() < 3:
				notes.append("#%d lv%d n=%d share=%d price=%d %s" % [bid, at, mem.size(), share, price[at], why])
		go_last = mini(int(n.go), maxi(0, allowed - running))
		days_full += int(full > 0)
		days_go += int(int(n.go) > 0)
		for k in STOPS:
			sum[k] = int(sum.get(k, 0)) + int(n[k])
		print("HC DAY %s d=%d day=%d people=%d cap=%d growing=%d/%d savings=%d heads=%d offer=%s price=%s locked=%s" % [tag, days, int(s.day),
			n_all, int(cap), running, allowed, money[0], money[1], str(offer[0].keys()), str(price), str(lock)])
		print("HC STOP %s d=%d couples=%d full=%d %s | %s | alone goods=%d price=%d lot=%d | bylevel=%s" % [tag, days, couples, full,
			" ".join(STOPS.map(func(k): return "%s=%d" % [k, n[k]])), _births_full(c), alone.goods, alone.price, alone.lot, str(lv)])
		if not notes.is_empty():
			print("HC HOMES %s d=%d %s" % [tag, days, " ; ".join(notes)])
		if not lot_n.is_empty():
			print("HC LOT %s d=%d %s" % [tag, days, str(lot_n)])

	## The homes whose couple the BIRTHS call "full" (people who sleep there), by whose home it is: "own_full" = the family
	## alone fills its own home (the growth rule can help), "own_guests" = its own, filled by others who sleep there,
	## "public" = the town's, "other" = somebody else's.
	func _births_full(c) -> String:
		var able := {}
		for a in c.agents:
			var hid := int(a.get("sh", 0))
			if hid != 0:
				able[hid] = int(able.get(hid, 0)) + int(int(a.get("ls", 0)) == 0 and not a.down)
		var pend := {}
		for p in c.families.pregnant:
			pend[int(p[1])] = int(pend.get(int(p[1]), 0)) + 1
		var n := {"own_full": 0, "own_guests": 0, "public": 0, "other": 0}
		for hid in able:
			var b = c.building(hid)
			var p: int = int(pend.get(hid, 0))
			if b == null or not b.done or int(able[hid]) / 2 - p <= 0:
				continue
			var beds: int = int(Levels.row(b).get("beds", 0))
			if beds == 0 or int(c._slots_used(hid)) + p < beds:
				continue
			var o: int = int(b.get("own", 0))
			if o == 0:
				n.public += 1
			elif o < c.cit.hh.members.size() and int(c.cit.hh.home[o]) == int(hid):
				n["own_full" if c.cit.hh.members[o].size() >= beds else "own_guests"] += 1
			else:
				n.other += 1
		return "births_full own_full=%d own_guests=%d public=%d other=%d" % [n.own_full, n.own_guests, n.public, n.other]

	func end(s, why: String, errors: int) -> void:
		var c = s.colony
		var st: Dictionary = c.cit._stats if c.cit != null else {}
		print("HC SUM %s end=%s signed=%.1f days=%d people=%d->%d homes_grown=%d weddings=%d births=%d | home-days %s | days_full=%d days_go=%d | short=%s enough_without_state=%s | lots=%s | real=%ds errors=%d" % [
			tag, why, float(signed) / DAY, days, pop0, c.population(), since(st, "homes_grown"), since(st, "weddings"),
			int(c.families.births_total) - born0, " ".join(STOPS.map(func(k): return "%s=%d" % [k, int(sum.get(k, 0))])),
			days_full, days_go, str(short).replace(" ", ""), str(by_state).replace(" ", ""), str(lots), Time.get_ticks_msec() / 1000, errors])
		if on and c.econ != null and signed >= 0:
			var waiting := []
			for k in open:
				waiting.append("%.1f" % (float(int(s.tick) - int(open[k])) / DAY))
			var hours := 0
			for v in built:
				hours += v
			print("HC SITES %s treasury=%d->%d low=%d | store logs=%d stone=%d planks=%d lows=%s | public built=%d mean_days=%.2f longest=%.2f still_open=%d waiting_days=%s | idle=%d" % [
				tag, gold0, int(c.econ.ledger.bal(DE.ACC_GOV)), gold_low, c.cit.pub[Defs.Res.LOGS], c.cit.pub[Defs.Res.STONE],
				c.cit.pub[Defs.Res.PLANKS], str(stock_low.values()), built.size(),
				float(hours) / 24.0 / maxi(1, built.size()), float(0 if built.is_empty() else built.max()) / 24.0, open.size(),
				str(waiting), c.idle_count()])
			print("HC LACK %s site_hours=%d by_good[site,one_building]=%s" % [tag, lack_h, str(lack).replace(" ", "")])
			late_end(s)
			firms_end(s, c)
			var kinds := {}
			for k in jobs:
				kinds[jobs[k][0]] = int(kinds.get(jobs[k][0], 0)) + 1
			print("HC COMPANY %s sites %s by_kind=%s planks to_sites=%d %s" % [tag, str(company()).replace(" ", ""), str(kinds).replace(" ", ""), sites_got, str(moved).replace(" ", "")])
		print("HC HASH %s tick=%d hash=%d" % [tag, s.tick, s.state_hash()])

## bricks_town.gd's scripted player with the watch around every step.
class Town extends BT.TownPlayer:
	var w: Watch
	var after_days := 60
	func _births(_t: int) -> void:         # right before each step
		w.before(s)
	func _hear() -> void:                  # right after it
		w.after(s)
		super()
		if w.signed >= 0 and int(s.tick) - w.signed >= after_days * DAY + 10:
			out_bytes = LOG_MAX + 1          # play_chain's own way to stop at the next look
	func say(line: String) -> void:
		if line.begins_with("T ") or line.begins_with("END"):
			print(line.left(300))

var _errs := Errs.new()
var w := Watch.new()

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	OS.add_logger(_errs)
	Colony.prof_on = false
	Sim.prof_on = false
	w.on = _arg("probe", "1") == "1"
	w.tag = _arg("tag", "run")
	w.firms_only = _arg("mode", "") == "firms"
	w.keep_floor = _arg("keep", "state") == "floor"
	var wall := int(_arg("wall", "4000"))
	if _arg("town", "play") == "bricks":
		var p := Town.new(int(_arg("seed", "1")), Defs.Difficulty.CHILL)
		p.w = w
		p.after_days = int(_arg("days", "60"))
		p.raising = 3
		p.stuck_min = 40
		p.trace_min = 1440
		p.set("births_days", 1)       # v0.3.1's player has no such count
		var end: String = p.play_chain(200.0, wall)
		w.end(p.s, "done" if end == "log" else end, _errs.count)
	else:
		_play(int(_arg("days", "40")), wall)
	quit()

func _to(s, until: int, slot := false) -> void:
	while s.tick < until or (slot and s.tick % 750 != 5):
		w.before(s)
		s.step()
		w.after(s)

func _feed(c) -> void:
	var more: int = FED - int(c.cit.pub[Defs.Res.FOOD])
	if more > 0:
		c.deposit(Defs.Res.FOOD, more)

## charter_life.gd's _go with --fair=1, without the window and the pictures.
func _play(days: int, wall: int) -> void:
	HostColony.jobs_new_worlds = _arg("jobs", "0") == "1"
	var s = T._town(int(_arg("seed", str(T.SEED))))
	HostColony.jobs_new_worlds = false
	var c = s.colony
	for i in 12:
		var a: Dictionary = c._new_agent(c.home)
		c.agents.append(a)
		c.cit_host.added(a, 0, true)
	for kind in ["warehouse", "warehouse", "warehouse", "shelter", "shelter", "shelter", "shelter"]:
		var at: Vector2i = Sandbox._spot(s, kind, c.home)
		var id: int = c.place_checked(kind, at.x, at.y)
		if id != 0:
			c.debug_complete(id)
	var homes := Watch.home_goods()
	for r in Defs.RES_COUNT:
		if not Defs.FOOD_EAT_ORDER.has(r):
			c.stock_take(r, mini(int(c.cit.pub[r]), int(c.stock[r]) - (KEEP_HOME if homes.has(r) else KEEP)))
	_feed(c)
	T._send(s, {"type": "cit_crew", "slots": 12, "pay": int(c.cit.gov.crew_pay)})
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	for k in range(1, 8):
		_to(s, k * DAY)
		_feed(c)
	_to(s, PRE, true)
	T._send(s, CE.charter(s.tick))
	print("HC PLAY %s chartered=%s people=%d jobs=%s" % [w.tag, Charter.chartered(c), c.population(), c.cit.jobs_on])
	if _arg("reserve", "") != "":
		for r in homes:
			T._send(s, CE.set_reserve(s.tick, String(Defs.RES_IDS[r]), int(_arg("reserve", "0"))))
	var sites := {2: "barracks", 10: "warehouse", 20: "weaver"} if _arg("sites", "0") == "1" else {}
	var late := {}
	var kinds := ["barracks", "warehouse", "weaver"]
	var seek: bool = _arg("late", "") == "short"
	var most := Vector2i.ZERO
	for x in ("" if seek else _arg("late", "")).split(",", false):
		late[int(x)] = kinds[late.size() % 3]
	var d := 0
	while d < days and Time.get_ticks_msec() < wall * 1000:
		d += 1
		_feed(c)
		for h in (range(1, 25) if seek and d > 20 and d <= 60 else []):
			_to(s, PRE + (d - 1) * DAY + 10 + h * DAY / 24)
			var miss: Vector2i = Watch.short_homes(c)
			most = Vector2i(maxi(most.x, miss.x), maxi(most.y, miss.y))
			if miss.x < 2:
				continue
			seek = false
			print("HC SHORT %s d=%d hour=%d homes=%d planks_missing=%d store=%d" % [w.tag, d, h, miss.x, miss.y, int(c.cit.pub[Defs.Res.PLANKS])])
			c.tech.unlock("writing")
			c.tech.unlock("medicine")
			for kind in ["school", "clinic", "warehouse"]:
				var hp2: Vector2i = Sandbox._spot(s, kind, c.home)
				w.placed(s, d, kind, c.place_checked(kind, hp2.x, hp2.y), true)
			break
		if seek and d == 60:
			seek = false
			print("HC SHORT %s none until day 60, most homes=%d most planks_missing=%d" % [w.tag, most.x, most.y])
		_to(s, PRE + d * DAY + 10)
		if d == 3:
			var at: Vector2i = Sandbox._spot(s, "farm", c.home)
			var fresh: int = c.place_checked("farm", at.x, at.y)
			if fresh != 0:
				c.debug_complete(fresh)
		if sites.has(d):
			var sp: Vector2i = Sandbox._spot(s, sites[d], c.home)
			print("HC PLACED %s d=%d %s #%d" % [w.tag, d, sites[d], c.place_checked(sites[d], sp.x, sp.y)])
		if late.has(d):
			var lp: Vector2i = Sandbox._spot(s, late[d], c.home)
			w.placed(s, d, late[d], c.place_checked(late[d], lp.x, lp.y))
	w.end(s, "done" if d >= days else "wall", _errs.count)
