extends RefCounted
## Lane fs-econ (QA 1216 issue 6/4/7): after the charter a citizens town must found firms, hire its idle people and
## sell its goods. The 20-family Chill town of test_citizens_charter signs at half a day and runs on; a line a day:
## firms by status, founded, unemployment, inflation, budget, goods offered vs sold, crew vs idle people.
## Diagnostic run (8 days on, cloud): COLONY_FS_ECON=1.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Charter = preload("res://sim/charter.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Families = preload("res://sim/families.gd")
const TC = preload("res://tests/test_citizens_charter.gd")

static func _status(e) -> String:
	var n := PackedInt64Array()
	n.resize(DE.FS_IDS.size())
	n.fill(0)
	for fid in e.firms.n:
		n[int(e.firms.status[fid])] += 1
	var out := ""
	for i in range(1, DE.FS_IDS.size()):
		if n[i] > 0:
			out += "%s=%d " % [DE.FS_IDS[i], n[i]]
	return out

static func _firms(e) -> String:
	var out := ""
	for fid in e.firms.n:
		var st := int(e.firms.status[fid])
		if st == DE.FS_FREE:
			continue
		var w := 0
		var wn := 0
		for c in DE.WORK_CLS:
			w += int(e.firms.workers_c[fid * DE.CLS_COUNT + c])
			wn += int(e.firms.want_c[fid * DE.CLS_COUNT + c])
		out += "[%d %s %s w%d/%d cash%d inv%d] " % [fid, String(DE.SECTORS[int(e.firms.kind[fid])].kind),
			DE.FS_IDS[st], w, wn, int(e.ledger.bal(DE.ACC_FIRM + fid)) / 1000, int(e.firms.inv_out[fid])]
	return out

static func _goods(e) -> String:
	var m = e.market
	var out := ""
	for g in DE.G:
		var sup := int(m.sup_tot[g])
		var sold := int(m.sold_pd[g])
		var dem := 0
		for k in DE.CAT_COUNT:
			dem += int(m.dem_cat[g * DE.CAT_COUNT + k])
		if sup > 0 or sold > 0 or dem > 0:
			out += "%s:sup%d/sold%d/dem%d/p%d/ref%d/mv%d/t%d,%d,%d,%d " % [DE.GOOD_IDS[g], sup, sold, dem, int(m.prices[g]),
				int(m.ref_cost[g]), int(m.move_bp[g]), int(m.terms[g * 4]), int(m.terms[g * 4 + 1]), int(m.terms[g * 4 + 2]), int(m.terms[g * 4 + 3])]
	return out + "retail_bp=%d" % int(m.retail_bp)

static func _labour(e) -> String:
	var out := ""
	for c in DE.CLS_COUNT:
		out += "%s:pop%d/lf%d/emp%d/vac%d " % [DE.CLS_IDS[c], int(e.households.pop(c)), int(e.households.lf(c)),
			int(e.households.emp(c)), int(e.labor.vacancies(c)) if c < e.labor.vac_c.size() else 0]
	return out

static func _crew(c) -> String:
	var crew: PackedInt32Array = c.cit.crew_ids()
	var crew_free := 0
	var idle := 0
	var workers := 0
	for a in c.agents:
		if not Families.can_work(a):
			continue
		workers += 1
		if int(a.b) == 0:
			idle += 1
			if int(a.get("gov", 0)) == 1:
				crew_free += 1
	var pub_gap := 0
	for b in c.buildings:
		if int(b.get("own", 0)) == 0 and int(Defs.bdef(b.kind).get("cap", 0)) > 0 and bool(b.get("done", true)):
			pub_gap += maxi(0, int(Defs.bdef(b.kind).get("cap", 0)) - int(b.workers))
	var st: String = ""
	if c.econ != null:
		var gs: int = DE.good_of_res(Defs.Res.STONE)
		var m = c.econ.market
		var who: Array = []
		for i in m.sel[gs].size():
			who.append("%d:%d" % [int(m.sel[gs][i]), int(m.selq[gs][i])])
		var tnd: Array = []
		for it in c.econ.contracts.items:
			if bool(it.by_state) and int(it.kind) == 0 and DE.good(String(it.spec.good)) == gs:
				tnd.append("%s:%d/%d:b%d" % [String(it.state), int(it.spec.qty), int(it.delivered), (it.bids as Array).size()])
		var gbid := 0
		var bq: PackedInt64Array = m.bq
		for i in range(0, bq.size(), 4):
			if int(bq[i]) == gs and int(bq[i + 1]) == DE.ACC_GOV:
				gbid += int(bq[i + 2])
		st = " stone_res=%d stone_pub=%d stone_sellers=%s tenders=%s gov_bid=%d stone_p=%d cut=%d" % [int(c.econ.gov.reserve[Defs.Res.STONE]),
			int(c.cit.pub[Defs.Res.STONE]), str(who), str(tnd), gbid, int(m.price(gs)), int(c.stock[Defs.Res.CUT_STONE])]
		var ms: Array = []
		for b in c.buildings:
			if String(b.kind) == "mason":
				ms.append("%d:o%d:w%d:t%d:h%d:d%d:in%d:s%d" % [int(b.id), int(b.get("own", 0)), int(b.workers), int(b.get("target", 0)),
					int(c.cit_host.held.has(int(b.id))), int(b.done), int(b.inp[Defs.Res.STONE]), int(c.cit_host.pub_stocked(b))])
		st += " masons=%s idle_mode=%d" % [str(ms), int(c.cit.idle_mode)]
	return "crew=%d places=%d crew_free=%d idle=%d/%d pub_open=%d stone=%d logs=%d%s" % [crew.size(), int(c.cit.crew_places()),
		crew_free, idle, workers, pub_gap, int(c.stock[Defs.Res.STONE]), int(c.stock[Defs.Res.LOGS]), st]

static func _entry(e) -> String:
	var en = e.entry
	var out := "hurdle=%d born=%d no_site=%d booked=%d | " % [int(en.hurdle), int(en.born), int(en.no_site), int(en.booked)]
	for si in DE.SECTORS.size():
		var gp := int(en.gap[si]) if si < en.gap.size() else 0
		var bl := int(en.blocked[si]) if si < en.blocked.size() else 0
		var ro := int(en.roi[si]) if si < en.roi.size() else 0
		if gp != 0 or bl != 0 or ro != 0:
			out += "%s:gap%d/bl%d/roi%d " % [String(DE.SECTORS[si].kind), gp, bl, ro]
	return out

## Lane fs-econ-4 #4: physical work at the families' (firm) buildings after the charter. busy = workers there on a
## gather / mill / craft / farm / tend task; prod = the colony's cumulative physical output of the building materials.
static func _phys(c) -> String:
	var fb := {}
	var w := 0
	for b in c.buildings:
		if b.done and int(b.get("own", 0)) != 0 and int(b.workers) > 0:
			fb[int(b.id)] = String(b.kind)
			w += int(b.workers)
	var busy := {}
	for a in c.agents:
		var k := String(a.task.get("k", ""))
		if fb.has(int(a.b)) and ["gather", "mill", "craft", "farm", "tend"].has(k):
			var kn: String = fb[int(a.b)]
			busy[kn] = int(busy.get(kn, 0)) + 1
	var pr := PackedStringArray()
	for r in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS, Defs.Res.CUT_STONE, Defs.Res.CLOTH, Defs.Res.FOOD]:
		pr.append("%s=%d" % [String(Defs.RES_NAMES[r]), int(c.produced[r])])
	return "firm_bld=%d firm_w=%d busy=%s prod %s pub %s" % [fb.size(), w, str(busy), " ".join(pr),
		"logs=%d stone=%d planks=%d cut=%d" % [int(c.cit.pub[Defs.Res.LOGS]), int(c.cit.pub[Defs.Res.STONE]),
		int(c.cit.pub[Defs.Res.PLANKS]), int(c.cit.pub[Defs.Res.CUT_STONE])]]

static func _day_line(s, d: int) -> String:
	var c = s.colony
	var e = c.econ
	var ind: Dictionary = e.snapshot().get("ind", {})
	var fl: Dictionary = e.snapshot().get("ledger", {}).get("flows_prev_day", {})
	return "FSECON day=%d %s| u=%s infl=%s treas=%s tax=%s cls=%s | %s\n  labour %s\n  goods %s\n  firms %s\n  flows %s\n  entry %s\n  phys %s" % [
		d, _status(e), str(ind.get("u_bp")), str(ind.get("infl_bp")), str(ind.get("treasury")), str(e.gov.tax), str(e.gov.tax_cls), _crew(c), _labour(e),
		_goods(e), _firms(e), str(fl), _entry(e), _phys(c)]

## One compact line a day (lane fs-econ-4 #1 measuring): unemployment, firms alive (not free, not liquidating), the
## income-tax schedule, the treasury and yesterday's household spending (consumer sales), public wages and income tax.
static func _sum_line(e, d: int) -> String:
	var alive := 0
	for fid in e.firms.n:
		var st := int(e.firms.status[fid])
		if st != DE.FS_FREE and DE.FS_IDS[st] != "liquidating":
			alive += 1
	var ind: Dictionary = e.snapshot().get("ind", {})
	var fl: Dictionary = e.snapshot().get("ledger", {}).get("flows_prev_day", {})
	var bud := 0
	var dep := 0
	for c in DE.CLS_COUNT:
		bud += int(e.households.budget_d[c])
		dep += maxi(0, int(e.ledger.bal(DE.ACC_HH + c)))
	return "FSECON sum d=%d u=%s alive=%d tax=%s cls=%s treas=%s spend=%s wage_pub=%s wage=%s tax_inc=%s bud=%d dep=%d" % [
		d, str(ind.get("u_bp")), alive, str(e.gov.tax), str(e.gov.tax_cls), str(ind.get("treasury")),
		str(fl.get("sale_consumer", 0)), str(fl.get("wage_public", 0)), str(fl.get("wage", 0)), str(fl.get("tax_income", 0)),
		bud, dep]

## COLONY_FS_LEVELS=<n>: a town that can grow tall. Every level research open today, a set of services, power poles all
## over the town and n coal plants (kept fuelled in run()), so the homes' steps depend on the economy and the growth rules.
static func _levels_town(s, plants: int) -> Array:
	const Tk = preload("res://sim/tech.gd")
	var c = s.colony
	for n in Tk.LEVELS_NODES:
		if int(n.stage) <= Tk.STAGE_OPEN_MAX:
			c.tech.done[n.id] = true
	c.tech.done["power"] = true
	c.instant_build = true
	for kind in ["well", "town_hall", "school", "clinic"]:
		var p: Vector2i = Sandbox._spot(s, kind, c.home)
		c.debug_complete(int(c.place(kind, p.x, p.y)))
	var poles := 0
	for oy in range(-24, 25, 6):
		for ox in range(-24, 25, 6):
			for off in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 0), Vector2i(0, 2)]:
				var id: int = c.place("power_pole", posmod(c.home.x + ox + off.x, Defs.WORLD_W), c.home.y + oy + off.y)
				if id > 0:
					c.debug_complete(id)
					poles += 1
					break
	var gens: Array = []
	for i in plants:
		var p: Vector2i = Sandbox._spot(s, "coal_generator", c.home)
		var id: int = c.place("coal_generator", p.x, p.y)
		if id > 0:
			c.debug_complete(id)
			gens.append(id)
	c.instant_build = false
	print("FSECON levels town: poles=%d plants=%d of %d" % [poles, gens.size(), plants])
	return gens

## LEVELS town: TALL_HOMES let houses that want to grow. The economy's own part is held still so only the growth rules
## (age, one step a quarter each, 8 a quarter, services, power, beds) decide the day a home reaches a level: every bed
## is taken, the state owns them and tells them to expand, and they have the money. Each stands by a road and a pole.
const TALL_HOMES := 8
const TALL_STEP_H := 48            # a posted step is built this many hours later (crews and materials never short)

static func _tall_homes(s) -> PackedInt64Array:
	var c = s.colony
	var e = c.econ
	var fm = e.firms
	var fids := PackedInt64Array()
	c.instant_build = true
	for r in range(4, 22):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if fids.size() >= TALL_HOMES or maxi(absi(ox), absi(oy)) != r:
					continue
				var x: int = posmod(c.home.x + ox, Defs.WORLD_W)
				var y: int = c.home.y + oy
				var free := true
				for ty in range(-1, 4):
					for tx in range(-1, 4):
						var wx: int = posmod(x + tx, Defs.WORLD_W)
						if c.world.blocked.has(Defs.tkey(wx, y + ty)) or not c.world.passable(wx, y + ty) \
								or c.is_road(wx, y + ty):
							free = false
				if not free or x + 4 >= Defs.WORLD_W or x < 1 or c.placement_error("house", x, y) != "":
					continue
				var cell: int = Defs.tkey(x, y)
				for tx in 3:
					c.roads[Defs.tkey(x + tx, y - 1)] = 1
					c.roads[Defs.tkey(x + tx, y + 3)] = 1
				var pid: int = c.place("power_pole", x + 3, y + 1)
				if pid > 0:
					c.debug_complete(pid)
				var fid: int = fm.create("housing", cell, DE.ACC_HH + DE.Cls.OWN)
				fm.activate(fid, 1)
				e.zoning.claim(cell)
				if int(c.econ_place("house", cell, DE.ACC_FIRM + fid, 1)) == 0:
					print("FSECON tall: no house at %d,%d" % [x, y])
				fids.append(fid)
	c.instant_build = false
	print("FSECON tall: %d homes" % fids.size())
	return fids

## Once an hour: money, the order to expand, enough people for every let bed, and posted steps built after TALL_STEP_H.
static func _tall_hour(c, fids: PackedInt64Array) -> void:
	var e = c.econ
	var fm = e.firms
	var beds := 0
	for fid in fm.n:
		if int(fm.kind[fid]) == DE.sector("housing") and int(fm.status[fid]) == DE.FS_ACTIVE:
			beds += fm.beds_at(int(fm.level[fid]))
	# 10 % more people than beds: the homes stay "crowded" (FULL_HIGH_PCT) while the new beds come in
	var short: int = maxi(beds + 60, int(e.households.beds) * 11 / 10) - int(e.households.pop_total())
	if short > 0:
		e.households.pop_c[DE.Cls.LAB] += short
	for fid in fids:
		if int(fm.status[fid]) != DE.FS_ACTIVE:
			continue
		fm.gov_bp[fid] = DE.BP
		fm.set_directive(fid, fm.DIR_EXPAND, 0)
		var lv: int = int(fm.level[fid])
		if lv < 7:
			var want: int = 2 * int(e.construction.expansion_cost("housing", lv, lv + 1)) + int(fm.reserve(fid))
			var acct: int = DE.ACC_FIRM + fid
			if int(e.ledger.bal(acct)) < want:
				e.ledger.charter_grant(acct, want - int(e.ledger.bal(acct)), DE.Cause.CHARTER)
		var pid: int = int(fm.proj[fid])
		var p = e.construction._find(pid) if pid >= 0 else null
		if p != null and int(e.h) - int(p.h0) >= TALL_STEP_H:
			for mt in p.mats:
				mt[2] = mt[1]
			p.materials_bp = e.construction._mat_calc(p)
			p.done_mh = int(p.work_h) * 1000
			e.construction._touch[pid] = p

## The tall homes: how many stand at each level, and why each of the rest waits.
static func _tall_line(c, fids: PackedInt64Array, d: int) -> String:
	const LG = preload("res://sim/levels_growth.gd")
	var fm = c.econ.firms
	var n := [0, 0, 0, 0, 0, 0, 0, 0]
	var why := {}
	for fid in fids:
		if int(fm.status[fid]) != DE.FS_ACTIVE:
			why["closed"] = int(why.get("closed", 0)) + 1
			continue
		n[int(fm.level[fid])] += 1
		var b = c.econ_building_at(int(fm.cell[fid]))
		var k: String = "no building" if b == null else ("growing" if b.has("eup") else String(LG.desirability(c, b).block))
		if b != null and k == "":
			var ds: Dictionary = LG.desirability(c, b)
			k = "ready %d/%d" % [int(ds.score), int(ds.need)]
		why[k] = int(why.get(k, 0)) + 1
	return "FSECON tall d=%d levels=%s next=%s" % [d, str(n), str(why)]

## Homes standing at each level (L1..L7), those growing, and the people: the day homes first reach L4 and L5.
static func _homes_line(c, d: int) -> String:
	const Lv = preload("res://sim/levels.gd")
	var n := [0, 0, 0, 0, 0, 0, 0, 0]
	var up := 0
	for b in c.buildings:
		if b == null or not bool(b.get("done", false)) or Lv.family(String(b.kind)) != "homes":
			continue
		n[clampi(Lv.lv(b), 0, 7)] += 1
		if b.has("up") or b.has("eup"):
			up += 1
	var sup := 0
	var dem := 0
	for w in c.power.networks:
		sup += int(w.supply)
		dem += int(w.demand)
	return "FSECON homes d=%d levels=%s growing=%d people=%d power=%d/%d expanded=%d" % [d, str(n), up,
		int(c.econ.households.pop_total()), dem, sup, int(c.econ.entry.expanded)]

## Sign at half a day, run `days` days on; returns the last day's numbers.
static func run(seed: int, days: int, verbose: bool, real: bool = true) -> Dictionary:
	var s = TC._town(seed)
	var c = s.colony
	if real:
		_trim_real(c)
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	while s.tick < Defs.DAY_TICKS / 2 or s.tick % 750 != 5:
		s.step()
	if verbose:
		print("FSECON pre: %s" % _crew(c))
	var bm := [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS]
	var pre := []
	for rr in bm:
		pre.append(int(c.stock[rr]))
	TC._send(s, CE.charter(s.tick))
	var e = c.econ
	var r := {"chartered": e != null and e.chartered()}
	if not r.chartered:
		return r
	r.bm0 = pre
	var lvt := OS.get_environment("COLONY_FS_LEVELS")
	var gens: Array = _levels_town(s, int(lvt)) if lvt != "" else []
	var tall: PackedInt64Array = _tall_homes(s) if lvt != "" else PackedInt64Array()
	r.gov_offer_bm = 0
	r.gov_buy_stone = 0
	r.u_max = 0
	r.born_d5 = -1
	var gs: int = DE.good_of_res(Defs.Res.STONE)
	var t0: int = s.tick
	var d := 0
	var sold := 0
	var st_prev: int = int(c.stock[Defs.Res.STONE])
	while d < days:
		s.step()
		if not tall.is_empty() and s.tick % (Defs.DAY_TICKS / DE.HOURS_PER_DAY) == 0:
			_tall_hour(c, tall)
		if not gens.is_empty() and s.tick % 750 == 0:
			for gid in gens:
				var gb = c.building(gid)
				if gb != null:
					gb.fuel = 50
					gb.wear = 0
		if verbose and d >= 1 and d < 3:
			var st_now: int = int(c.stock[Defs.Res.STONE])
			if st_now != st_prev:
				var sites := 0
				for b in c.buildings:
					if not bool(b.get("done", true)):
						sites += 1
				print("FSECON stone %d -> %d tick=%d slot=%d sites=%d" % [st_prev, st_now, s.tick, s.tick % 750, sites])
			st_prev = st_now
		if d < 2:
			for rr in bm:
				r.gov_offer_bm = maxi(int(r.gov_offer_bm), int(e.market.offered(DE.ACC_GOV, DE.good_of_res(rr))))
		if d >= 1 and d < 3:
			# after construction drew the public stone down (below), the state buys it back: a bid or a tender
			var q := int(e.contracts.state_pending(gs))
			var bq: PackedInt64Array = e.market.bq
			for i in range(0, bq.size(), 4):
				if int(bq[i]) == gs and int(bq[i + 1]) == DE.ACC_GOV:
					q += int(bq[i + 2])
			r.gov_buy_stone = maxi(int(r.gov_buy_stone), q)
		if (s.tick - t0) % Defs.DAY_TICKS == 0:
			d += 1
			for g in DE.G:
				sold += int(e.market.sold_pd[g])
			r.stone_sold = int(r.get("stone_sold", 0)) + int(e.market.sold_pd[gs])
			if d == 1:
				var now := []
				for rr in bm:
					now.append(int(c.stock[rr]))
				r.bm1 = now
				# a barracks-sized draw on the public store, taken past the office's reserve (lane fs-econ-3: since workshops
				# no longer cut the state's reserve, a 15 draw from a full store left it over the reserve and nothing to buy)
				var keep: int = int(e.gov.reserve[Defs.Res.STONE])
				r.stone_used = c.stock_take(Defs.Res.STONE, maxi(15, int(c.stock[Defs.Res.STONE]) - keep + 15))
			if d == 5:
				r.born_d5 = int(e.entry.born)
			r.u_max = maxi(int(r.u_max), int(e.snapshot().get("ind", {}).get("u_bp", 0)))
			if verbose:
				print(_day_line(s, d))
				print(_sum_line(e, d))
				print(_homes_line(c, d))
				if not tall.is_empty():
					print(_tall_line(c, tall, d))
	var ind: Dictionary = e.snapshot().get("ind", {})
	var active := 0
	for fid in e.firms.n:
		if int(e.firms.status[fid]) == DE.FS_ACTIVE or int(e.firms.status[fid]) == DE.FS_BUILDING:
			active += 1
	r.firms = active
	r.stone_end = int(c.stock[Defs.Res.STONE])
	r.born = int(e.entry.born)
	r.u_bp = int(ind.get("u_bp", 0))
	r.sold = sold
	r.hash = s.state_hash()
	return r

## Play-like stores (run2, seed 23 Chill at its charter: logs 130, stone 3-25, planks 5-40): the sandbox town keeps
## ~9999 of everything, so nothing is ever short and the state office's sales never bite. Food stays as TC._town left it.
const REAL_STOCK := {Defs.Res.LOGS: 130, Defs.Res.STONE: 25, Defs.Res.PLANKS: 40}
const REAL_OTHER := 20

static func _trim_real(c) -> void:
	for r in Defs.RES_COUNT:
		if Defs.FOOD_EAT_ORDER.has(r):
			continue
		var want: int = int(REAL_STOCK.get(r, REAL_OTHER))
		var extra: int = int(c.stock[r]) - want
		if extra <= 0:
			continue
		# households' claims go first (the public share stays, as in play: the charter's store is public)
		for h in c.cit.hh.ids():
			var x: int = mini(extra, int(c.cit.hh.claim(h, r)))
			if x > 0:
				c.cit.hh.add_claim(h, r, -x)
				c.stock[r] -= x
				extra -= x
		if extra > 0:
			c.stock_take(r, extra)

## Lane fs-econ: the charter keeps the public store's building materials (qa-1216 #7, run1 charter_store_kept: stone
## 74 -> 69 at signing, then the state office sold it while the barracks waited). Every peer the same numbers.
func test_fs_econ_store_kept(t) -> void:
	var r := run(23, 1, false)
	print("FSECON store_kept %s" % str(r))
	t.check(bool(r.get("chartered", false)), "chartered")
	t.check(int(r.get("gov_offer_bm", -1)) == 0, "the state office put no logs/stone/planks on sale (offered %d)" % int(r.get("gov_offer_bm", -1)))
	for i in 3:
		t.check(int(r.bm1[i]) >= int(r.bm0[i]), "building material %d kept across the charter day: %d -> %d" % [i, int(r.bm0[i]), int(r.bm1[i])])

## Lane fs-econ: after the charter the state buys back the public building stone construction drew down (qa-1216 #7).
func test_fs_econ_buyback(t) -> void:
	var r := run(23, 3, false)
	print("FSECON buyback %s" % str(r))
	t.check(bool(r.get("chartered", false)), "chartered")
	t.check(int(r.get("gov_buy_stone", 0)) > 0, "the state bid for or tendered stone after the draw (%d)" % int(r.get("gov_buy_stone", 0)))

## Lane fs-econ: a citizens town's first entry round runs at the first quarter's end, so firms are founded by day 5
## (qa-1216 #6: 0 firms founded for six days while 17-25 % were unemployed).
func test_fs_econ_entry_early(t) -> void:
	var r := run(23, 5, false)
	print("FSECON entry_early %s" % str(r))
	t.check(bool(r.get("chartered", false)), "chartered")
	t.check(int(r.get("born_d5", 0)) > 0, "firms founded by day 5 (%d)" % int(r.get("born_d5", 0)))

func test_fs_econ_diag(t) -> void:
	if OS.get_environment("COLONY_FS_ECON") != "1":
		print("SKIP test_fs_econ.gd:test_fs_econ_diag (COLONY_FS_ECON=1)")
		return
	var r := run(int(OS.get_environment("COLONY_FS_SEED")) if OS.get_environment("COLONY_FS_SEED") != "" else 31,
		int(OS.get_environment("COLONY_FS_DAYS")) if OS.get_environment("COLONY_FS_DAYS") != "" else 8, true)
	print("FSECON result %s" % str(r))
	t.check(bool(r.get("chartered", false)), "chartered")
