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
##   YT   (lane young-towns) every day from day 14 to the charter: the public food, what came in and where it went, the
##        crew and its places, what the charter still misses; YF one public food building; YE who ate public food
##        YS the open public sites and the goods they lack, rock near home, the public quarries
## --late=N (town): every order of the scripted player after day 1 goes out N ticks later. --crew=auto: he never touches
## the crew's places or pay, so the game's own rule sets them. --outpost=1: he follows the stone warning (bricks_town.gd).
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
const Charter = preload("res://sim/charter.gd")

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
	var co_by := {}              # group -> companies closed
	var co_kind := {}            # kind -> companies closed
	var co_lost := 0             # cause-log records that had left the ring before they were read

	var yt := {"food": -1, "in": 0, "last": 0, "made": 0, "pay_day": -1, "paid": 0, "rations": 0, "start": 0, "low": 0, "n": 0}
	var walks := false           # --walks=1: each failed walk to a quarry's rock is searched again in other ways (lane rock-path)
	var walk_seen := {}          # quarry id -> [world mark, failed walks under it, printed under it]
	var walk_n := 0              # lines printed
	var walk_maps := {}          # quarry id -> maps drawn
	var walk_sum := {}           # quarry id -> {answer: failed walks}
	var yt_eat := {}             # family -> its count of public meals at the last day end

	var pit := {}                # lane rock-path: public quarry -> what its mark and crew did (reads only, works on old trees)

	## Every 25 ticks: does a public quarry change its mark (dry) or go from crew to no crew and back?
	func _pits(c, t: int) -> void:
		for b in c.buildings:
			if b.kind != "quarry" or not b.done or int(b.get("own", 0)) != 0:
				continue
			var id := int(b.id)
			var dry := int(b.get("dry", 0))
			var on := int(b.workers) > 0
			var way: Array = b.get("noway", [])
			if not pit.has(id):
				pit[id] = {"dry": 0, "on": on, "marks": 0, "crews": 0, "said": 0, "tries": 0, "way": -1, "row": "", "day": -1,
					"idle": 0, "far": 0}
			var e: Dictionary = pit[id]
			e.marks += int(dry != e.dry)
			e.crews += int(on != e.on)
			if way.is_empty():
				e.way = -1
			elif int(way[0]) != e.way:
				e.said += int(e.way < 0)     # the line is said when the note is made
				e.tries += int(e.way >= 0)
				e.way = int(way[0])
			e.far += int(dry == 3)
			e.dry = dry
			e.on = on
			if t / DAY != e.day:
				e.day = t / DAY
				e.row += " %d:%d/%d" % [e.day, dry, int(b.workers)]

	var homes := false           # --homes=1: each rock tile and daily try refused for the way back (lane rock-home), one hash a day
	var home_was := {}           # quarry id -> [its skip list, tick of its last daily try] one step ago
	var home_n := [0, 0, -1]     # tiles refused, tries refused, tick of the first
	var home_x := [-1, 0, 0, 0, 0]   # search nodes and time so far; most nodes in one tick, that tick; longest search time in one tick (us)

	var ticks := false           # --ticks=1: HT, the search work of every tick; the way-home part where tools/qa/home_split.py patched the tree
	var pf: Object = load("res://sim/pathfind.gd")
	var home_seen := {}          # way-home searches already made: [tile, store, walk map]

	## HT tick nodes us | searches for the way home: how many, their nodes, search us, whole us, nodes of repeats, most nodes of one
	func _tick_row(t: int, nodes: int, us: int) -> void:
		var h := [0, 0, 0, 0, 0, 0]
		var hl = pf.get("home_log")
		if hl != null:
			for e: Array in hl:
				h[0] += int(e[0])
				h[1] += int(e[1])
				h[2] += int(e[2])
				h[3] += int(e[3])
				h[4] += int(e[1]) if home_seen.has(e[4]) else 0
				h[5] = maxi(h[5], int(e[1]))
				home_seen[e[4]] = true
			hl.clear()
		if nodes > 0 or h[0] > 0:
			print("HT %d %d %d %d %d %d %d %d %d" % [t, nodes, us, h[0], h[1], h[2], h[3], h[4], h[5]])

	## Every tick, from the failed searches: a tile new on a public quarry's skip list, or a daily try, whose failed search
	## went from beside that rock to a building and not to the rock itself. Reads only; an old tree has no such line.
	func _homes(c, t: int) -> void:
		var nodes: int = Pathfind.expanded_total
		var us: int = Pathfind.usec_total
		if int(home_x[0]) >= 0:
			if nodes - int(home_x[0]) > int(home_x[2]):
				home_x[2] = nodes - int(home_x[0])
				home_x[3] = t
			home_x[4] = maxi(int(home_x[4]), us - int(home_x[1]))
			if ticks:
				_tick_row(t, nodes - int(home_x[0]), us - int(home_x[1]))
		home_x[0] = nodes
		home_x[1] = us
		var had: bool = Pathfind.diag
		Pathfind.diag = true
		var fl: Array = Pathfind.fail_log.duplicate() if had else []
		if not walks:
			Pathfind.fail_log.clear()
		for b in c.buildings:
			if b.kind != "quarry" or not b.done or int(b.get("own", 0)) != 0:
				continue
			var way: Array = b.get("noway", [])
			var now := [b.skip.duplicate(), int(way[0]) if not way.is_empty() else -1]
			var was: Array = home_was.get(int(b.id), [[], -1])
			home_was[int(b.id)] = now
			if fl.is_empty():
				continue
			for e in now[0]:
				if was[0].has(e):
					continue
				var p := Defs.key_tile(int(e[0]))
				if not fl.any(func(f): return Defs.tile_dist(f[1], p) == 0):
					_home_line(c, t, b, "tile", p, fl)
			if int(was[1]) >= 0 and now[1] != was[1] and int(b.get("dry", 0)) == 3:
				for e in now[0]:
					if _home_line(c, t, b, "try", Defs.key_tile(int(e[0])), fl):
						break
		if t % DAY == 0:
			print("HD seed=%d day=%d hash=%d stone=%d" % [sd, t / DAY, s.state_hash(), int(c.produced[Defs.Res.STONE])])

	func _home_line(c, t: int, q: Dictionary, what: String, p: Vector2i, fl: Array) -> bool:
		for f in fl:
			if Defs.tile_dist(f[0], p) > 1:
				continue
			for b in c.buildings:
				if b.done and int(b.id) != int(q.id) and c.center(b) == f[1]:
					home_n[int(what == "try")] += 1
					if int(home_n[2]) < 0:
						home_n[2] = t
					print("HOME seed=%d tick=%d day=%.2f quarry=#%d %s=%d,%d from=%d,%d store=%s#%d budget=%d areas=%d/%d" % [sd, t, float(t) / DAY,
						int(q.id), what, p.x, p.y, f[0].x, f[0].y, b.kind, int(b.id), f[3], f[4], f[5]])
					return true
		return false

	func pits_end() -> void:
		if homes:
			print("HOMESUM seed=%d tiles=%d tries=%d first_tick=%d searches=%d nodes=%d most_nodes_in_a_tick=%d at=%d longest_us_in_a_tick=%d" % [sd,
				home_n[0], home_n[1], home_n[2], Pathfind.calls, Pathfind.expanded_total, home_x[2], home_x[3], home_x[4]])
		var ids := pit.keys()
		ids.sort()
		var marks := 0
		var crews := 0
		var said := 0
		for id in ids:
			var e: Dictionary = pit[id]
			marks += e.marks
			crews += e.crews
			said += e.said
			print("QS seed=%d #%d marks=%d crew_on_off=%d line=%d tries=%d far_days=%.1f day:dry/crew%s" % [sd, id, e.marks, e.crews, e.said,
				e.tries, float(e.far) * 25 / DAY, e.row])
		print("QSUM seed=%d charter_day=%.1f stone=%d quarries=%d marks=%d crew_on_off=%d lines=%d" % [sd, float(chart_at) / DAY,
			int(s.colony.produced[Defs.Res.STONE]), ids.size(), marks, crews, said])

	func _add(d: Dictionary, k: String, n: int) -> void:
		d[k] = int(d.get(k, 0)) + n

	func step() -> void:
		var t: int = s.tick
		var c = s.colony
		if c.cit == null:
			return
		if t % 25 == 0:
			_pits(c, t)
		if homes:
			_homes(c, t)
		if walks:
			_walks(c, t)
		if idle_pits:
			_idle_pits(c, t)
		if chart_at < 0 and c.cit.chartered:
			chart_at = t
			print("CHARTER seed=%d day=%.1f hash=%d" % [sd, float(t) / DAY, s.state_hash()])
		if made0.is_empty():
			made0 = Array(c.produced).duplicate()
		_food_flow(c)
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
		_young(c, day)
		_companies(c, day)
		_reserve_cap(c, day)

	## Lane reserve-cap: the state's money and debts, the store, all research points so far, the longest open public site.
	func _reserve_cap(c, day: int) -> void:
		var pts := 0
		for n in c.tech.nodes():
			pts += int(c.tech.cost(n.id)) if c.tech.done.has(n.id) else int(c.tech.progress(n.id))
		var hungry := 0
		for a in c.agents:
			hungry += int(int(a.get("hun", 0)) >= 10)
		var wait := 0
		var what := "none"
		for key: String in open_at:
			var d: int = day * DAY - int(open_at[key][0])
			if d > wait:
				wait = d
				what = key
		var on: bool = c.econ != null and c.econ.chartered()
		var goods := ""
		for r in [Defs.Res.LOGS, Defs.Res.PLANKS, Defs.Res.STONE]:
			goods += "%s%d/%d" % ["" if goods == "" else ",", int(c.cit.held(0, r)), int(c.econ.gov.reserve[r]) if on else 0]
		print("RC seed=%d day=%d people=%d births=%d deaths=%d hungry=%d treasury=%d arrears=%d logs,planks,stone=%s research=%d tech=%s wait=%.1f:%s" % [sd, day,
			c.population(), int(c.cit._stats.get("births", 0)), int(c.cit._stats.get("deaths", 0)), hungry,
			int(c.econ.ledger.bal(DE.ACC_GOV)) if on else 0, int(on and c.econ.gov.in_arrears()), goods, pts,
			c.tech.current if c.tech.current != "" else "none", float(wait) / DAY, what])

	func _pub_food(c) -> int:
		var n := 0
		for r in Defs.FOOD_EAT_ORDER:
			n += int(c.cit.held(0, int(r)))
		return n

	## Every tick: the public food's income, and the drop at the sunrise pay.
	func _food_flow(c) -> void:
		var g = c.cit.gov
		var pf := _pub_food(c)
		if int(yt.food) < 0:
			yt.food = pf
			yt.start = pf
			yt.pay_day = int(g.pay_day)
		if int(g.pay_day) != int(yt.pay_day):     # a new day: yesterday's rest and today's first
			yt.pay_day = int(g.pay_day)
			yt["in"] = int(yt["in"]) + int(g.food_in[1]) - int(yt.last) + int(g.food_in[0])
			yt.paid = int(yt.paid) + maxi(0, int(yt.food) - pf)
		else:
			yt["in"] = int(yt["in"]) + int(g.food_in[0]) - int(yt.last)
		yt.last = int(g.food_in[0])
		yt.food = pf
		yt.n = int(yt.n) + 1
		if pf < c.cit.crew_ids().size() * int(g.crew_pay) * 2:
			yt.low = int(yt.low) + 1

	func _young(c, day: int) -> void:
		var cit = c.cit
		var g = cit.gov
		var hh = cit.hh
		var host = c.cit_host
		var made := 0
		for r in Defs.FOOD_EAT_ORDER:
			made += int(c.produced[int(r)])
		var rat: int = int(cit._stats.get("rations", 0))
		var crew := {}
		for aid in cit.crew_ids():
			crew[int(cit.household_of(int(aid)))] = true
		var eat := {"homeless": [0, 0, 0], "crew": [0, 0, 0], "other": [0, 0, 0]}   # families, people, meals
		var now := {}
		for hid in hh.ids():
			now[int(hid)] = int(hh.rations[hid])
			var d: int = int(hh.rations[hid]) - int(yt_eat.get(int(hid), 0))
			if d > 0:
				var e: Array = eat["homeless" if int(hh.home[hid]) == 0 else ("crew" if crew.has(int(hid)) else "other")]
				e[0] += 1
				e[1] += int(hh.size_of(hid))
				e[2] += d
		yt_eat = now
		if day >= 14 and not cit.chartered:
			var free := 0
			for aid in cit.crew_ids():
				var a = c.agent(int(aid))
				if a != null and host._free_crew(a):
					free += 1
			var pf: int = int(yt.food)
			var size: int = cit.crew_ids().size()
			var pay: int = int(g.crew_pay)
			var rations: int = rat - int(yt.rations)
			var inc: int = int(yt["in"])
			var tm: int = made - int(yt.made)
			var levy: int = int(g.levy_bp())
			var farm: int = maxi(0, (inc * 10000 - levy * tm) / maxi(1, 10000 - levy))   # estimate: public hands' part
			var gap: int = (int(g.crew_slots) + 1) * pay * 3
			print("YT seed=%d day=%d food=%d->%d in=%d (public_hands~%d levy~%d of %d made) out: paid=%d rations=%d rest=%d | income=%d bill=%d low_ticks=%d/%d | crew=%d slots=%d places=%d set_by_player=%s pay=%d free=%d keep=%d | food_for_one_more: player=%d auto=%d | law rations=%s levy=%d" % [
				sd, day, int(yt.start), pf, inc, farm, inc - farm, tm, int(yt.paid), rations,
				int(yt.start) + inc - int(yt.paid) - rations - pf, int(g.food_income()), size * pay, int(yt.low), int(yt.n),
				size, int(g.crew_slots), int(cit.crew_places()), str(g.crew_set), pay, free, int(host.staff_keep()), gap,
				(int(g.crew_slots) + 1) * pay * 4, str(g.laws["rations"]), levy])
			for b in c.buildings:
				if int(b.get("own", 0)) != 0 or not HostColony.FOOD_KINDS.has(String(b.kind)):
					continue
				if not b.done:
					print("YF seed=%d day=%d %s#%d NOT_BUILT" % [sd, day, b.kind, int(b.id)])
					continue
				var out: int = Automation.output_res(c, b)
				print("YF seed=%d day=%d %s#%d level=%d workers=%d/%d set=%s out=%s can_work=%s pays=%s why=%s" % [sd, day, b.kind,
					int(b.id), Levels.lv(b), int(b.workers), Levels.crew_max(b), str(host.held.get(int(b.id), "-")),
					str(Defs.RES_NAMES[out]) if out >= 0 else "none", str(Automation._can_work(c, b)), str(host._food_pays(b)),
					str(host.pub_staff_why(int(b.id))).replace(" ", "_")])
			print("YE seed=%d day=%d families,people,meals homeless=%s crew=%s other=%s" % [sd, day, str(eat.homeless).replace(" ", ""),
				str(eat.crew).replace(" ", ""), str(eat.other).replace(" ", "")])
			var hall = Charter.hall(c)
			var labs: Array = []
			for b in c.buildings:
				if b.kind == "research_hut" and int(b.get("own", 0)) == 0:
					labs.append("%d/%d%s" % [int(b.workers), Levels.crew_max(b) if b.done else 0, "" if b.done else "_not_built"])
			var goods: Array = []
			for r in [Defs.Res.LOGS, Defs.Res.PLANKS, Defs.Res.CLOTH, Defs.Res.CUT_STONE]:
				goods.append("%d+%d/%d" % [int(cit.held(0, r)), int(hall.delivered[r]) if hall != null else 0,
					int(Defs.bdef(Charter.KIND).cost[r])])
			print("YC seed=%d day=%d civics=%s research=%s:%d labs=%s hall=%s logs,planks,cloth,cut_stone=%s hands=%d sites=%s" % [sd, day,
				str(c.tech.unlocked("civics")), c.tech.current if c.tech.current != "" else "none",
				int(c.tech.progress(c.tech.current)) if c.tech.current != "" else 0, str(labs).replace(" ", ""),
				"none" if hall == null else ("done" if hall.done else "site"), str(goods).replace(" ", ""), size, str(host._public_site_open())])
			var open_sites: Array = []
			for b in c.buildings:
				if b.done or int(b.get("own", 0)) != 0:
					continue
				var cost: Array = Defs.bdef(b.kind).cost
				var lacks := ""
				for r in cost.size():
					if int(b.delivered[r]) < int(cost[r]):
						lacks += "%s%s:%d/%d(public:%d)" % ["" if lacks == "" else ",", Defs.RES_NAMES[r], int(b.delivered[r]), int(cost[r]),
							int(cit.held(0, r))]
				open_sites.append("%s#%d[%s]" % [b.kind, int(b.id), lacks if lacks != "" else "nothing"])
			for id in c._upg:
				var u = c.building(int(id))
				if u != null and int(u.get("own", 0)) == 0:
					open_sites.append("%s#%d^" % [u.kind, int(id)])
			var rock := [0, 0]           # rock and boulders within 25 and within 50 tiles of the first fire, reachable or not
			for dy in range(-50, 51):
				for dx in range(-50, 51):
					var tt: int = c.world.tile(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)
					if tt == Defs.Terrain.ROCK or tt == Defs.Terrain.BOULDER:
						rock[1] += 1
						if maxi(absi(dx), absi(dy)) <= 25:
							rock[0] += 1
			var pits: Array = []
			for b in c.buildings:
				if b.kind == "quarry" and b.done and int(b.get("own", 0)) == 0:
					pits.append("#%d:%d/%d_left=%d%s" % [int(b.id), int(b.workers), Levels.crew_max(b), int(c.gather_tiles("quarry", b.x, b.y)), _left_why(c, b)])
			print("YS seed=%d day=%d open=%s rock25,50=%s quarries=%s stone=%d told=%s" % [sd, day, str(open_sites).replace(" ", "_"),
				str(rock).replace(" ", ""), str(pits).replace(" ", ""), int(cit.held(0, Defs.Res.STONE)),
				str(c.get("rock")).replace(" ", "")])
		yt.start = int(yt.food)
		yt["in"] = 0
		yt.paid = 0
		yt.low = 0
		yt.n = 0
		yt.made = made
		yt.rations = rat
		host.forget_tick()       # the answers kept for one tick: the next step counts them itself

	## Why the rock a quarry still counts is not taken: the tests of Colony._find_gather, one count each (the first that
	## says no), then the tiles a worker would take now. Reads only.
	func _left_why(c, b: Dictionary) -> String:
		var o: Vector2i = c.center(b)
		var r := int(c.def("quarry").radius)
		var reach: PackedByteArray = c._gather_reach("quarry", b.x, b.y)
		var skip := {}
		for e in b.skip:
			if e[1] > c.tick or e[1] == -c.world_mark():
				skip[e[0]] = true
		var n := {"held": 0, "no_path": 0, "built_on": 0, "civ_land": 0, "free": 0}
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var x := posmod(o.x + dx, Defs.WORLD_W)
				var y := o.y + dy
				if reach[(dy + r) * (2 * r + 1) + dx + r] == 0 or not c.def("quarry").gather.has(c.world.tile(x, y)):
					continue
				var tk := Defs.tkey(x, y)
				if c.reserved.has(tk):
					n.held += 1
				elif skip.has(tk):
					n.no_path += 1
				elif c.world.blocked.has(tk):
					n.built_on += 1
				elif c.civs != null and c.civs.owner_at(x, y) >= 0:
					n.civ_land += 1
				else:
					n.free += 1
		return "(held%d,no_path%d,built_on%d,civ_land%d,free%d)" % [n.held, n.no_path, n.built_on, n.civ_land, n.free]

	## Lane rock-path: is rock that a worker's walk failed to reach really out of reach? Each failed search of this tick
	## that put a tile on a quarry's skip list is asked again: from the same place, from the quarry's own ring, and with
	## no area and a far bigger budget. Reads only.
	func _walks(c, t: int) -> void:
		if t < 10 * DAY:
			return
		if not Pathfind.diag:
			Pathfind.diag = true
			Pathfind.fail_log.clear()
			return
		if t % DAY == 0 and not walk_sum.is_empty():
			print("WSUM seed=%d day=%d %s" % [sd, t / DAY, str(walk_sum).replace(" ", "")])
		if Pathfind.fail_log.is_empty():
			return
		var fl: Array = Pathfind.fail_log.duplicate()
		Pathfind.diag = false
		var mark: int = c.world_mark()
		for f in fl:
			var aim: Vector2i = f[1]
			var tk := Defs.tkey(aim.x, aim.y)
			for b in c.buildings:
				if b.kind == "quarry" and b.done and b.skip.has([tk, -mark]):
					_walk(c, t, b, f, tk, mark)
		Pathfind.diag = true
		Pathfind.fail_log.clear()

	var idle_pits := false       # --idle=1: what each public quarry's crew does and why it does not cut (lane rock-idle-probe)
	var idle_n := {}             # quarry id -> {what its crew is doing: samples since the last row}

	var idle_new := {}           # agent id -> [day, {state: true}]: a state is printed the first time each day

	## A way from where a crew member stands to the ring of building b: steps with the game's own budget, then with ten times it.
	func _way(c, a: Dictionary, b) -> String:
		if b == null:
			return "no_building"
		var ring: Dictionary = c._ring_goals(b)
		var p = Pathfind.find(c.world, c._agent_tile(a), ring, c.center(b))
		if p != null:
			return "%d" % p.size()
		p = Pathfind._find_dict(c.world, c._agent_tile(a), ring, c.center(b), 60000)
		return "none(far_budget=%s)" % ("none" if p == null else str(p.size()))

	func _idle_state(c, t: int) -> void:
		for a in c.agents:
			if int(a.b) == 0:
				continue
			var b = c.building(int(a.b))
			if b == null or b.kind != "quarry" or int(b.get("own", 0)) != 0:
				continue
			var id := int(a.id)
			var e: Array = idle_new.get(id, [-1, {}])
			if e[0] != t / DAY:
				e = [t / DAY, {}]
				idle_new[id] = e
			var key := "#%d %s.%s carry=%d pf=%d" % [int(a.b), a.task.get("k", "none"), a.task.get("s", ""), int(a.carry), mini(int(a.get("pf", 0)), 4)]
			if not e[1].has(key):
				e[1][key] = true
				print("IDLEV seed=%d day=%.3f a%d at=%s %s wait=%d tile=%s to=%s" % [sd, float(t) / DAY, id, c._agent_tile(a), key, int(a.wait),
					Defs.key_tile(int(a.task.t)) if a.task.get("k", "") == "gather" and a.task.has("t") else "-", a.task.get("to", "-")])

	## Every 25 ticks count what each crew member is at; every 6 hours a row per quarry with crew, and what the town hall
	## and the sawmill lack and where stone lies. Reads only: its path searches keep nothing and are not logged.
	func _idle_pits(c, t: int) -> void:
		if t < 12 * DAY:
			return
		_idle_state(c, t)
		if t % 25 != 0:
			return
		var dg: bool = Pathfind.diag
		Pathfind.diag = false
		_idle_rows(c, t)
		Pathfind.diag = dg

	func _idle_rows(c, t: int) -> void:
		var row: bool = t % (DAY / 4) == 0
		var st := Defs.Res.STONE
		var stone_out := {}
		for b in c.buildings:
			if int(b.out[st]) > 0:
				stone_out["%s%d" % [b.kind, int(b.id)]] = [int(b.out[st]), int(b.out_res[st])]
			if b.kind != "quarry" or not b.done or int(b.get("own", 0)) != 0:
				continue
			var id := int(b.id)
			if not idle_n.has(id):
				idle_n[id] = {}
			var who: Array = []
			for a in c.agents:
				if int(a.b) != id:
					continue
				var k := String(a.task.get("k", ""))
				var key := "%s.%s" % [k, a.task.get("s", "")] if k != "" else "none_wait%d" % (int(a.wait) / 30 * 30)
				if int(a.carry) >= 0:
					key += "+%s" % Defs.RES_NAMES[int(a.carry)]
				_add(idle_n[id], key.replace(" ", "_"), 1)
				if row:
					who.append({"id": int(a.id), "at": c._agent_tile(a), "task": a.task, "wait": int(a.wait), "carry": [int(a.carry), int(a.amt)],
						"job": int(a.get("job", 0)), "gov": int(a.get("gov", 0)), "pf": int(a.get("pf", 0)), "path": a.path.size() if a.get("path") != null else -1,
						"to_store": _way(c, a, c._nearest_storage(a)), "to_quarry": _way(c, a, b)})
			if row and (int(b.workers) > 0 or not who.is_empty()):
				var piles: Array = []        # its stone on the ground: tile, units, promised, ticks nobody tries it, a crew member's way
				var one = null
				for a in c.agents:
					if int(a.b) == id:
						one = a
				for tk in c.ground.by_owner.get(id, {}):
					var p: Array = c.ground.get_pile(tk)
					var at := Defs.key_tile(tk)
					var w := "-"
					if one != null and piles.size() < 4:
						w = str(Pathfind.find(c.world, c._agent_tile(one), c._tile_goals(at, true), at) != null)
					piles.append([at, int(p[1]), int(p[2]), maxi(0, int(p[5]) - t), w])
				var from: Array = []         # who carries from it now
				for a in c.agents:
					if a.task.get("k", "") == "haul" and (int(a.task.get("from", 0)) == id or int(c.ground.get_pile(int(a.task.g))[3] if a.task.has("g") and c.ground.get_pile(int(a.task.g)) != null else 0) == id):
						from.append(int(a.id))
				print("IDLEG seed=%d day=%.2f #%d ground_free=%d piles[tile,n,promised,skip,way]=%s carried_by=%s" % [sd, float(t) / DAY, id, c.ground.owned_free(id), piles, from])
				var fill := {}
				for r in Defs.RES_COUNT:
					if int(b.out[r]) > 0 or int(b.out_res[r]) > 0:
						fill[Defs.RES_NAMES[r]] = [int(b.out[r]), int(b.out_res[r])]
				print("IDLE seed=%d day=%.2f #%d at=%s workers=%d dry=%d unreach=%d fire=%d target=%d fill[lies,claimed]=%s cap=%d claim_op=%d room_other=%d free=%d skip=%d since6h=%s crew=%s" % [
					sd, float(t) / DAY, id, c.center(b), int(b.workers), int(b.get("dry", 0)), int(b.get("unreach", 0)) - t, int(b.get("fire", 0)),
					int(b.get("target", 0)), fill, Levels.out_cap(b), int(c._opc.get(b.id, 0)), c.capacity() - c.stock_total() - c.storage_incoming - maxi(0, c.food_room() - c.food_stored()),
					c.storage_free(), b.skip.size(), idle_n[id], who])
				idle_n[id] = {}
		if row:
			var lacks: Array = []
			for b in c.buildings:
				if not b.done and (b.kind == "town_hall" or b.kind == "sawmill"):
					var cost: Array = Defs.cost_of(b)
					for r in Defs.RES_COUNT:
						if int(b.delivered[r]) < int(cost[r]):
							lacks.append("%s%d:%s=%d/%d(coming=%d)" % [b.kind, int(b.id), Defs.RES_NAMES[r], int(b.delivered[r]), int(cost[r]), int(b.incoming[r])])
			var hands := [0, 0]          # crew without a post: all, and those with nothing to do now (they carry from a full store)
			for a in c.agents:
				if int(a.b) == 0 and int(a.get("gov", 0)) == 1:
					hands[0] += 1
					hands[1] += int(a.task.is_empty())
			print("IDLET seed=%d day=%.2f free_crew[all,no_task]=%s lacks=%s stone[store,made]=%s cut[store]=%d stone_at[lies,claimed]=%s ops=%d home=%s" % [sd, float(t) / DAY, hands, lacks,
				[int(c.stock[st]), int(c.produced[st])], int(c.stock[Defs.Res.CUT_STONE]), stone_out, c.op_count(), c.home])

	func _walk(c, t: int, b: Dictionary, f: Array, tk: int, mark: int) -> void:
		var start: Vector2i = f[0]
		var aim: Vector2i = f[1]
		var goals: Dictionary = c._tile_goals(Defs.key_tile(tk), false)
		var ring: Dictionary = c._ring_goals(b)
		var from_ring := -1
		for k in ring:
			var p = Pathfind.find(c.world, Defs.key_tile(int(k)), goals, aim)
			if p != null and (from_ring < 0 or p.size() < from_ring):
				from_ring = p.size()
		var to_ring = Pathfind.find(c.world, start, ring, c.center(b))
		var why := "ring_no" if from_ring < 0 else ("only_from_here" if to_ring != null else "cut_from_quarry")
		var id := int(b.id)
		if not walk_sum.has(id):
			walk_sum[id] = {}
		_add(walk_sum[id], why, 1)
		var e: Array = walk_seen.get(id, [-1, 0, 0])
		if e[0] != mark:
			e = [mark, 0, 0]
		e[1] += 1
		walk_seen[id] = e
		if e[2] >= 2 or walk_n >= 160:
			return
		e[2] += 1
		walk_n += 1
		var again = Pathfind.find(c.world, start, goals, aim)
		var n_exp := Pathfind.last_expanded
		var reg := Pathfind._region(start, goals)
		var joined := Pathfind.connected(c.world, start, goals, true)
		var big = Pathfind._find_dict(c.world, start, goals, aim, 60000)
		var big_exp := Pathfind.last_expanded
		print("WALK seed=%d day=%.2f #%d mark=%d why=%s from=%s tile=%s dist=%d quarry=%s goals=%d again=%s exp=%d region=%s joined=%d big=%s exp=%d to_ring=%s ring_to_tile=%d goal_area=%d start_area=%d start_open=%s" % [
			sd, float(t) / DAY, id, mark, why, start, aim, Defs.tile_dist(start, aim), c.center(b), goals.size(),
			"none" if again == null else str(again.size()), n_exp, reg.size, joined, "none" if big == null else str(big.size()), big_exp,
			"none" if to_ring == null else str(to_ring.size()), from_ring, int(f[4]), int(f[5]), str(c.world.passable(start.x, start.y))])
		if int(walk_maps.get(id, 0)) < 2:
			_add_n(walk_maps, id)
			_map(c, start, aim, b, big if big != null else [])

	func _add_n(d: Dictionary, k: int) -> void:
		d[k] = int(d.get(k, 0)) + 1

	## S where he stood, X the rock, Q the quarry, # another building, R rock, . open ground, o the long way round (when
	## one was found), else the terrain's number as a letter (a = 0).
	func _map(c, start: Vector2i, aim: Vector2i, b: Dictionary, way: Array) -> void:
		var on := {}
		for k in way:
			on[int(k)] = true
		var o: Vector2i = c.center(b)
		var half := 45
		print("WMAP #%d middle %s" % [int(b.id), o])
		for dy in range(-half, half + 1):
			var row := ""
			for dx in range(-half, half + 1):
				var x := posmod(o.x + dx, Defs.WORLD_W)
				var y := o.y + dy
				var tt: int = c.world.tile(x, y)
				var k := Defs.tkey(x, y)
				if x == posmod(start.x, Defs.WORLD_W) and y == start.y:
					row += "S"
				elif x == posmod(aim.x, Defs.WORLD_W) and y == aim.y:
					row += "X"
				elif x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h:
					row += "Q"
				elif on.has(k):
					row += "o"
				elif c.world.blocked.has(k):
					row += "#"
				elif c.world.passable(x, y):
					row += "."
				elif tt == Defs.Terrain.ROCK or tt == Defs.Terrain.BOULDER:
					row += "R"
				else:
					row += char(97 + tt)
			print("WMAP ", row)

	## The companies that closed since the last day end, each with its books of that evening; then today's books.
	func _companies(c, day: int) -> void:
		if c.econ == null or not c.econ.chartered():
			return
		var e = c.econ
		var f = e.firms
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
	var shift := 0               # --neutral: ticks the first order after the charter waits
	var due := -1
	var order_late := 0             # --late: ticks every order after day 1 waits
	var late_due := -1
	var hands_free := false      # --crew=auto

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)

	func _cit_crew() -> void:
		if not hands_free:
			super()

	func _crew4() -> void:
		if not hands_free:
			super()

	func _think() -> void:
		if order_late > 0 and int(s.tick) >= DAY:
			late_due = int(s.tick) + order_late
			return
		if shift > 0 and s.colony.cit != null and s.colony.cit.chartered:
			due = int(s.tick) + shift
			return
		super()

	func _hear() -> void:         # once after each step
		super()
		if due >= 0 and int(s.tick) >= due:
			due = -1
			var n: int = s.pending_count()
			super._think()
			if s.pending_count() > n:
				print("NEUTRAL first order after the charter %d ticks late, at day %.4f" % [shift, float(s.tick) / DAY])
				shift = 0
		if late_due >= 0 and int(s.tick) >= late_due:
			late_due = -1
			super._think()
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
		probe.walks = _arg("walks", "0") == "1"
		probe.idle_pits = _arg("idle", "0") == "1"
		probe.homes = _arg("homes", "0") == "1"
		probe.ticks = _arg("ticks", "0") == "1"
	var end := "days"
	var world = null
	if mode == "town":
		var p := ProbedTown.new(sd, Defs.Difficulty.CHILL)
		p.shift = clampi(int(_arg("neutral", "0")), 0, 200)
		p.order_late = clampi(int(_arg("late", "0")), 0, 200)
		p.hands_free = _arg("crew", "") == "auto"
		p.out_on = _arg("outpost", "0") == "1"
		world = p.s
		if probe != null:
			probe.s = world
			p.probe = probe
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
	if probe != null:
		probe.pits_end()
	print("HASH mode=%s seed=%d day=%.1f hash=%d" % [mode, sd, float(world.tick) / DAY, world.state_hash()])
	print("WORKS mode=%s seed=%d end=%s day=%.1f people=%d real=%ds %s" % [mode, sd, end, float(world.tick) / DAY,
		world.colony.population(), Time.get_ticks_msec() / 1000, "OK" if end == "days" else "BAD"])
	quit()
