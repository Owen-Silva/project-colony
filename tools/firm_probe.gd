extends SceneTree
## Lane firm-grow: why companies do or do not grow, company by company, in the town of tools/subsidy_ab.gd (same world, same
## seeds). Read only: it steps the town and prints. Days --at (default 3,9,12,18,24,30,36), space separated key=value:
##   FIRM = one company that is not a home   TOWN = the town   and as they happen:
##   FOOD = what the people need, buy and have to eat, and per meal good what is made, bought, on offer and its price
##   MATS = homes open and being built, sites by what they wait for, and what is made, bought and asked of building materials
##   LIFE = every day: homes open, homes finished since the start, beds, families with a home of their own, the dead
##   SCAN = the quarterly upgrade check, how many companies each rule refused (homes counted apart)
##   UP = an upgrade began / done / dropped   BANK = a bankruptcy, its cause and the company the day before
##   godot --headless --path . -s tools/firm_probe.gd -- --seed=1 --bp=0 --days=36 [--families=60]
## Tables from the logs: python3 tools/firm_probe_table.py <log>...   Cloud: tools/cloud_firm_probe.sh
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const Levels = preload("res://sim/levels.gd")
const DevCity = preload("res://sim/dev_city.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Entry = preload("res://sim/econ/entry.gd")
const AT := [3, 9, 12, 18, 24, 30, 36]

var cfg := {"seed": 1, "bp": 0, "days": 36, "families": 60}
var seen := {}        # serial -> {"lv0", "charter", "ups", "day"}: first seen open
var why := {}         # serial -> the rule that refused it at the last quarterly check ("ok" = may start)
var last := {}        # fid -> the FIRM text of the day before (a bankrupt company's last state)
var works := {}       # serial -> [pid, level] of a running upgrade
var news_seq := 0
var broke := 0
var missed := 0       # missed meals since day 1 (rises of colony.hunger, which a meal eaten lowers again)
var opened := {}      # serial of every home company seen open
var opened0 := 0      # of them on day 0
var held := {}        # cause id -> times the news said a company was held back

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=")
		if kv.size() == 2 and cfg.has(kv[0]):
			cfg[kv[0]] = int(kv[1])
	var s = Sim.new()
	Sim.citizens_new_worlds = true
	s.new_game(int(cfg.seed))
	Sim.citizens_new_worlds = false
	var made: Dictionary = DevCity.setup_new(s, int(cfg.families), false)
	var c = s.colony
	var e = c.econ
	if e == null or not e.chartered():
		print("PROBE END seed=%d fail=no_charter %s" % [cfg.seed, made.get("charter", "")])
		quit(1)
		return
	for n in Tech.LEVELS_NODES:
		if int(n.stage) <= Tech.STAGE_OPEN_MAX:
			c.tech.done[n.id] = true
	c.tech.done["power"] = true
	if int(cfg.bp) > 0:
		for g in DE.G:
			e.apply_command(CE.set_subsidy(s.tick, DE.GOOD_IDS[g], int(cfg.bp)), c)
	print("PROBE start seed=%d bp=%d people=%d buildings=%d hash=%d" % [cfg.seed, cfg.bp, c.agents.size(), c.buildings.size(), s.state_hash()])
	_life(c, e)
	opened0 = opened.size()
	for d in range(1, int(cfg.days) + 1):
		for i in Defs.DAY_TICKS:
			var st0: int = e.entry._st
			var hu0: int = c.hunger
			s.step()
			missed += maxi(0, c.hunger - hu0)
			if st0 == 3 and int(e.entry._st) != 3:
				_scan(e, d)
		_day(e, d)
		print("LIFE seed=%d bp=%d day=%d %s" % [cfg.seed, cfg.bp, d, _life(c, e)])
		if d in AT or d == int(cfg.days):
			_town(c, e, d)
			print("FOOD seed=%d bp=%d day=%d %s" % [cfg.seed, cfg.bp, d, _food(c, e)])
			print("MATS seed=%d bp=%d day=%d %s" % [cfg.seed, cfg.bp, d, _mats(e)])
			for f in int(e.firms.n):
				if _maker(e, f):
					print("FIRM seed=%d bp=%d day=%d %s" % [cfg.seed, cfg.bp, d, _firm(c, e, f)])
	print("PROBE END seed=%d bp=%d days=%d bankrupt=%d held=%s inv_fail=%d hash=%d" % [cfg.seed, cfg.bp, cfg.days, broke,
		str(held).replace(" ", ""), int(e.inv_fail), s.state_hash()])
	quit(0)

## Homes and beds are the town's housing companies; families, roofless and dead are the citizens who walk the map.
func _life(c, e) -> String:
	var fm = e.firms
	var hs: int = fm._house_si()
	var homes := 0
	var beds := 0
	for f in int(fm.n):
		if int(fm.kind[f]) == hs and int(fm.status[f]) == DE.FS_ACTIVE:
			homes += 1
			beds += fm.beds_at(int(fm.level[f]))
			opened[int(fm.serial[f])] = true
	var fams := 0
	var housed := 0
	var dead := -1
	if c.cit_host != null:
		var cit = c.cit_host.cit
		dead = int(cit._stats.get("deaths", 0))
		for h in range(1, int(cit.hh.cap)):
			if int(cit.hh.alive[h]) != 0:
				fams += 1
				housed += int(int(cit.hh.home[h]) != 0)
	var roofless := 0
	for a in c.agents:
		roofless += int(int(a.get("sh", 0)) == 0)
	return "homes=%d finished=%d beds=%d pop=%d families=%d housed=%d people=%d roofless=%d dead=%d bankrupt=%d missed=%d" % [homes,
		opened.size() - opened0, beds, e.households.pop_total(), fams, housed, c.agents.size(), roofless, dead, broke, missed]

func _maker(e, f: int) -> bool:
	var st: int = e.firms.status[f]
	return st != DE.FS_FREE and st != DE.FS_LIQUIDATING and DE.level_kind(int(e.firms.kind[f])) != "house"

## The rule that refuses company f an upgrade now, in the order sim/econ/entry.gd _exp_scan asks them ("ok" = none).
func _refusal(e, f: int) -> String:
	if not e.entry.has_method("why_not"):
		return "unknown"      # a tree from before the rule could say it
	# (it asks between ticks, so it hands in the colony; a tree from before firm-grow-2 takes no colony)
	var w: String = e.entry.callv("why_not", [e, f, e._col.get_ref()] if e.entry.get_method_argument_count("why_not") > 2 else [e, f])
	return "ok" if w == "" else w

func _scan(e, d: int) -> void:
	var n := {}
	var homes := {}
	var st: int = e.entry._st
	e.entry._st = 4            # the scan just ended: its sums still count, also when it picked nobody (put back below)
	for f in int(e.firms.n):
		if int(e.firms.status[f]) != DE.FS_ACTIVE:
			continue
		var w := _refusal(e, f)
		if _maker(e, f):
			why[int(e.firms.serial[f])] = w
			n[w] = int(n.get(w, 0)) + 1
		else:
			homes[w] = int(homes.get(w, 0)) + 1
	e.entry._st = st
	print("SCAN seed=%d bp=%d day=%d started_next=%d makers=%s homes=%s" % [cfg.seed, cfg.bp, d, e.entry._cand.size() / 2,
		str(n).replace(" ", ""), str(homes).replace(" ", "")])

## Once a day: who opened, whose upgrade began, ended or was dropped, and the day's bankruptcies and "held back" news.
func _day(e, d: int) -> void:
	var fm = e.firms
	var nw = e.news
	var recs: Array = []
	for slot in DE.NEWS_RING:
		var j: int = slot * DE.NEWS_FIELDS
		if int(nw.ring[j]) >= news_seq and slot < int(nw.count):
			recs.append([int(nw.ring[j]), int(nw.ring[j + 2]), int(nw.ring[j + 3]), int(nw.ring[j + 4]), int(nw.ring[j + 6]), int(nw.ring[j + 7])])
	recs.sort_custom(func(a, b): return a[0] < b[0])
	for r in recs:
		news_seq = r[0] + 1
		if r[1] == DE.NewsKind.FIRM_BANKRUPT and r[2] < 100000:
			broke += 1
			print("BANK seed=%d bp=%d day=%d cause=%s jobs=%d was: %s" % [cfg.seed, cfg.bp, d, DE.CAUSE_IDS[r[3]], r[5], last.get(r[2], "?")])
		elif r[1] == DE.NewsKind.FIRM_EXPAND and (r[4] == r[5] or r[4] < 0):
			held[DE.CAUSE_IDS[r[3]]] = int(held.get(DE.CAUSE_IDS[r[3]], 0)) + 1
	last.clear()
	for f in int(fm.n):
		if not _maker(e, f):
			continue
		var ser: int = fm.serial[f]
		var active: bool = int(fm.status[f]) != DE.FS_BUILDING
		if active and not seen.has(ser):
			seen[ser] = {"lv0": int(fm.level[f]), "charter": fm.grace.has(f) and int(fm.grace[f][0]) == ser, "ups": 0, "day": d}
		if active and works.has(ser) and int(fm.proj[f]) != int(works[ser][0]):
			var done: bool = int(fm.level[f]) > int(works[ser][1])
			if done:
				seen[ser].ups += 1
			print("UP seed=%d bp=%d day=%d ser=%d kind=%s %s lv=%d began=%d" % [cfg.seed, cfg.bp, d, ser, DE.SECTORS[int(fm.kind[f])].kind,
				"done" if done else "dropped", fm.level[f], works[ser][2]])
			works.erase(ser)
		if active and int(fm.proj[f]) >= 0 and not works.has(ser):
			works[ser] = [int(fm.proj[f]), int(fm.level[f]), d]
			print("UP seed=%d bp=%d day=%d ser=%d kind=%s began to=%d" % [cfg.seed, cfg.bp, d, ser, DE.SECTORS[int(fm.kind[f])].kind, fm.proj_lvl[f]])
		last[f] = _firm(null, e, f)

func _firm(c, e, f: int) -> String:
	var fm = e.firms
	var si: int = fm.kind[f]
	var ser: int = fm.serial[f]
	var s: Dictionary = seen.get(ser, {})
	var p = e.construction._by_pid.get(int(fm.proj[f])) if int(fm.proj[f]) >= 0 else null
	var proj := "-"
	if p != null:
		proj = "%s/%dd/%d%%/mat%d%%/crew%d" % [p.state, (e.h - int(p.h0)) / DE.HOURS_PER_DAY,
			int(p.done_mh) / 10 / maxi(1, int(p.work_h)), int(p.materials_bp) / 100, int(p.crew)]
	var t := "ser=%d kind=%s st=%d lv=%d open=%s ups=%d posts=%d staff=%d cash=%d loan=%d age=%d util=%d profit=%d short=%d why=%s proj=%s" % [
		ser, DE.SECTORS[si].kind, fm.status[f], fm.level[f],
		"?" if s.is_empty() else ("c%d" if s.charter else "n%d") % s.lv0, 0 if s.is_empty() else s.ups,
		fm.jobs_at(si, int(fm.level[f])), fm._staff(f), e.ledger.bal(DE.ACC_FIRM + f) / 1000, e.ledger.loan(DE.ACC_FIRM + f) / 1000,
		fm.age_d[f], fm.util_ema[f], fm.profit_ema[f] / 1000, e.market.short_bp[int(fm.s_g[si])], why.get(ser, "-"), proj]
	if c == null:
		return t
	var b = c.econ_building_at(fm.site(f)) if int(fm.site(f)) >= 0 else null
	if b == null:
		return t + " map=none"
	var d: Dictionary = c.econ_desirability(fm.site(f), DE.level_kind(si), int(fm.level[f]) + 1)
	return t + " map=%s%d shown=%d/%d score=%d need=%d block=%s parts=%s" % [b.kind, int(b.get("lv", 1)), int(b.get("workers", 0)),
		Levels.crew_max(b), d.score, d.need, "-" if d.block == "" else d.block, str(d.parts).replace(" ", "").replace("\"", "")]

func _town(c, e, d: int) -> void:
	var fm = e.firms
	var lv := PackedInt64Array()
	var up := PackedInt64Array()
	lv.resize(DE.LEVEL_TOP + 1)
	up.resize(DE.LEVEL_TOP + 1)
	lv.fill(0)
	up.fill(0)
	var posts := 0
	var staff := 0
	for f in int(fm.n):
		if int(fm.status[f]) != DE.FS_ACTIVE or not _maker(e, f):
			continue
		var l := clampi(int(fm.level[f]), 0, DE.LEVEL_TOP)
		lv[l] += 1
		if int(seen.get(int(fm.serial[f]), {}).get("ups", 0)) > 0:
			up[l] += 1
		posts += fm.jobs_at(int(fm.kind[f]), l)
		staff += fm._staff(f)
	var pub := 0
	var pubw := 0
	var lf := 0
	var emp := 0
	for k in DE.WORK_CLS:
		pub += e.labor.workers_at(DE.ACC_GOV, k)
		pubw += e.labor.wanted_at(DE.ACC_GOV, k)
		lf += e.households.lf(k)
		emp += e.households.emp(k)
	var pr := {}
	for p in e.construction.projects:
		if e.construction._live(p):
			var key := "%s%s%s" % ["x_" if p.has("x") else "new_", p.state, "_crew" if int(p.crew) > 0 else ""]
			pr[key] = int(pr.get(key, 0)) + 1
	# What every upgrade of a maker waits for: a builder (no crew of its own, no builder company working), materials
	# (done all that those on site allow), people (a crew it cannot fill), else it is being built or in a builder's queue.
	var ww := {"no_builders": 0, "no_materials": 0, "no_people": 0, "queue": 0, "building": 0}
	for f in int(fm.n):
		var p = e.construction._by_pid.get(int(fm.proj[f])) if int(fm.proj[f]) >= 0 else null
		if p == null or not p.has("x") or not e.construction._live(p) or int(fm.status[f]) != DE.FS_ACTIVE or not _maker(e, f):
			continue
		var own: bool = int(p.crew) > 0
		if not own and int(p.contractor) < 0 and fm.active_in(e.construction._si_builder) == 0:
			ww.no_builders += 1
		elif int(p.done_mh) + 1000 > int(p.work_h) * maxi(int(p.materials_bp), 1000) / 10 and int(p.materials_bp) < DE.BP:
			ww.no_materials += 1
		elif own:
			ww["building" if not fm.has_method("crew_hands") or fm.crew_hands(f) > 0 else "no_people"] += 1
		else:
			ww.queue += 1
	var hungry := 0
	for a in c.agents:
		hungry += 1 if int(a.get("hun", 0)) > 0 else 0
	var fed: Array = []
	for k in DE.CLS_COUNT:
		fed.append(int(e.households.sat[k * DE.TIERS]))
	print("TOWN seed=%d bp=%d day=%d makers=%s upgraded=%s posts=%d staff=%d builders=%d constr_queue=%d constr_cap=%d constr_short=%d projects=%s public=%d/%d unemployed=%d/%d u_bp=%d bankrupt=%d gdp_y=%d treasury=%d cpi=%d pop=%d waits=%s missed=%d hungry=%d/%d fed=%s" % [
		cfg.seed, cfg.bp, d, str(Array(lv).slice(1)).replace(" ", ""), str(Array(up).slice(1)).replace(" ", ""), posts, staff,
		fm.active_in(e.construction._si_builder), e.construction.queue_h(), e.construction.capacity_h(),
		e.market.short_bp[e.construction._cg], str(pr).replace(" ", ""), pub, pubw, lf - emp, lf, e.indicator(DE.Ind.U_BP), broke,
		e.indicator(DE.Ind.GDP_Y) / 1000, e.indicator(DE.Ind.TREASURY) / 1000, e.indicator(DE.Ind.CPI), e.indicator(DE.Ind.POP), str(ww).replace(" ", "").replace("\"", ""), missed, hungry, c.agents.size(), str(fed).replace(" ", "")])

## Meals a day in the economy's units (3 per head): need, what the budget would buy at the cheapest meal's price, bought;
## the families' own store and the town's (host meals), then per good: companies, posts filled/posts, made, bought and
## asked for a day (averages), units on offer, price and unit cost (the cheapest maker's).
func _food(c, e) -> String:
	var m = e.market
	var fm = e.firms
	var hh = e.households
	var need := 0
	var money := 0
	for k in DE.CLS_COUNT:
		need += int(hh.pop_c[k]) * int(DE.NEEDS[0].per_cap_mu) / 1000
		money += int(hh.budget_d[k])
	var stock := 0
	for r in Defs.FOOD_EAT_ORDER:
		stock += int(c.stock[r]) * int(Defs.MEAL_VALUE[r])
	var pan = c.econ_pantry()
	var t := ""
	var cheap := 1 << 40
	var bought := 0
	for i in hh._meal_g.size():
		var g: int = hh._meal_g[i]
		var mv: int = hh._meal_v[i]
		cheap = mini(cheap, int(m.prices[g]) / mv)
		bought += int(m.sales_ema[g]) * mv
		var n := 0
		var at := 0
		var posts := 0
		var vc := 0
		for f in int(fm.n):
			if int(fm.status[f]) == DE.FS_ACTIVE and int(fm.s_g[fm.kind[f]]) == g:
				n += 1
				at += fm._staff(f)
				posts += fm.jobs_at(int(fm.kind[f]), int(fm.level[f]))
				vc = int(fm.vc_unit[f]) if vc == 0 else mini(vc, int(fm.vc_unit[f]))
		t += " %s(x%d)=[firms:%d,staff:%d/%d,made:%d,sold:%d,asked:%d,offer:%d,price:%d,cost:%d]" % [DE.GOOD_IDS[g], mv, n, at, posts,
			m.supply_ema[g], m.sales_ema[g], m.dem_cat[g * DE.CAT_COUNT + DE.CAT_HOUSEHOLD], m.supply(g), m.prices[g], vc]
	return "need=%d affordable=%d bought=%d home_gap=%d town_store=%d%s" % [need, money / maxi(1, cheap), bought,
		int(pan.pantry_gap()) if pan != null else -1, stock, t]

## Homes: companies that let, their beds, homes begun and not open. Sites (homes, others): all, those short of a material,
## done %. Then per building material: companies, posts filled/posts, made, bought and asked for a day (averages), units the
## sites still miss, on offer, price, short bp.
func _mats(e) -> String:
	var m = e.market
	var fm = e.firms
	var hs: int = fm._house_si()
	var homes := 0
	var beds := 0
	var begun := 0
	for f in int(fm.n):
		if int(fm.kind[f]) == hs and int(fm.status[f]) == DE.FS_ACTIVE:
			homes += 1
			beds += fm.beds_at(int(fm.level[f]))
		elif int(fm.kind[f]) == hs and int(fm.status[f]) == DE.FS_BUILDING:
			begun += 1
	var n := [0, 0]
	var wait := [0, 0]
	var done := [0, 0]
	var miss := {}
	for p in e.construction.projects:
		if not e.construction._live(p):
			continue
		var i := 0 if String(p.kind) == "housing" else 1
		n[i] += 1
		done[i] += int(p.done_mh) / 10 / maxi(1, int(p.work_h))
		var lacks := false
		for mt in p.mats:
			var left: int = maxi(0, int(mt[1]) - int(mt[2]))
			miss[int(mt[0])] = int(miss.get(int(mt[0]), 0)) + left
			lacks = lacks or left > 0
		wait[i] += int(lacks)
	var t := "homes=%d beds=%d begun=%d vacant_bp=%d home_sites=%d short=%d done=%d%% other_sites=%d short=%d done=%d%%" % [homes, beds, begun,
		e.indicator(DE.Ind.HOUSING_VAC_BP), n[0], wait[0], done[0] / maxi(1, n[0]), n[1], wait[1], done[1] / maxi(1, n[1])]
	for id: String in ["planks", "cut_stone", "bricks"]:
		var g := DE.good(id)
		var k := 0
		var at := 0
		var posts := 0
		for f in int(fm.n):
			if int(fm.status[f]) == DE.FS_ACTIVE and int(fm.s_g[fm.kind[f]]) == g:
				k += 1
				at += fm._staff(f)
				posts += fm.jobs_at(int(fm.kind[f]), int(fm.level[f]))
		t += " %s=[firms:%d,staff:%d/%d,made:%d,sold:%d,asked:%d,missing:%d,offer:%d,price:%d,short:%d]" % [id, k, at, posts, m.supply_ema[g],
			m.sales_ema[g], m.dem_cat[g * DE.CAT_COUNT + DE.CAT_CONSTRUCTION], int(miss.get(g, 0)), m.supply(g), m.prices[g], m.short_bp[g]]
	return t
