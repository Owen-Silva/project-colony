extends RefCounted
## Lane play-1216: the v0.2.x systems inside the full playthrough (tools/qa/play_driver.gd owns this as `v2`).
## Everything a player does here goes through REAL input via the driver's helpers (_place = Build picker + ghost +
## right click, _use = right click the building, keys G / 8, real clicks on tabs and buttons). Reads of the sim are
## checks only. Log lines: "V2 CHECK PASS|FAIL <item> | expected .. | got ..", "V2 NOTE ..", "V2 DAY ..".
##
##  charter_pre()  just before "Sign it": records the families' goods (econ_charter_input's households), the store,
##                 people with a job.
##  charter_post() right after: savings converted (cit_hand.claims_value = the families' goods at the new prices; goods
##                 with no market good are named: nobody is paid for them), claims folded into the store, every price
##                 > 0, every working class's wage > 0, one firm per family workplace row, the HUD money readout.
##  tick()         each driver loop: one "V2 DAY" row per econ day for the first DAYS days (prices, wages paid,
##                 unemployment, firms, goods on offer that never sell = stuck), the Prices / Businesses / Freight
##                 pages opened by input and checked against the sim on day 1 and day DAYS, then the late tour once.
##  tour()         army (key 8, barracks placed by input if missing, Recruit), outpost (Build picker, a valid spot),
##                 dock (Build picker on the nearest shore), letters (solo: no Letters button). Shots for each.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Charter = preload("res://sim/charter.gd")
const Levels = preload("res://sim/levels.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")
const R = Defs.Res
const TPM := 1800
const DAYS := 5            # Economy pages on day 1 and day DAYS
const ROW_DAYS := 10       # lane play-1216b: day rows (baseline) for days 0..ROW_DAYS
const PO = preload("res://ui/econ/page_overview.gd")

var d                      # the driver (SceneTree)
var qa
var pre := {}              # charter_pre's record
var signed_h := -1         # econ.h when the charter_post ran
var last_day := -1
var stuck := {}            # good -> days on offer with 0 sold
var pages_done := {}       # day -> true
var tour_state := ""       # "" not yet, "done"
var results: Array = []    # {item, ok, want, got}
var day_rows: Array = []

func _init(driver) -> void:
	d = driver
	qa = driver.qa

func _main():
	return d.main

func check(item: String, ok: bool, want: String, got: String, sev := "MED") -> bool:
	results.append({"item": item, "ok": ok, "want": want, "got": got, "game_min": snappedf(qa.game_min(), 0.1)})
	qa.say("V2 CHECK", "%s %s | expected %s | got %s" % ["PASS" if ok else "FAIL", item, want, got])
	if not ok:
		d._anomaly("v2_" + item, "%s: expected %s, got %s" % [item, want, got], sev)
	return ok

func note(t: String) -> void:
	qa.say("V2 NOTE", t)

# --- Charter --------------------------------------------------------------------------------------------------------

func charter_pre() -> void:
	var c = _main().sim.colony
	var x: Dictionary = c.econ_charter_input()
	var goods := []
	goods.resize(Defs.RES_COUNT)
	goods.fill(0)
	for h in x.get("households", []):
		var cl: Array = h.get("claims", [])
		for r in mini(cl.size(), Defs.RES_COUNT):
			goods[r] += maxi(0, int(cl[r]))
	var working := 0
	for a in c.agents:
		if int(a.b) != 0:
			working += 1
	pre = {"goods": goods, "stock": Array(c.stock).duplicate(), "held": held(c), "cycles": in_cycles(c), "ups": upgrades(c), "pop": c.population(), "working": working,
		"households": (x.get("households", []) as Array).size(), "pub": Array(x.get("public_stock", [])),
		"game_min": qa.game_min(), "tick": int(_main().sim.tick)}
	var gl := []
	for r in Defs.RES_COUNT:
		if goods[r] > 0:
			gl.append("%s %d" % [Defs.RES_NAMES[r], goods[r]])
	note("charter_pre: %d families, pop %d, %d with a building job, families' goods: %s" % [pre.households, pre.pop,
		working, ", ".join(gl)])

func charter_post() -> void:
	var m = _main()
	var c = m.sim.colony
	var e = c.econ
	if e == null:
		check("charter_econ", false, "colony.econ set after signing", "null", "HIGH")
		return
	signed_h = int(e.h)
	var snap: Dictionary = e.snapshot()
	# 1 savings converted: the families' goods at the new prices. The charter command applies INPUT_DELAY lockstep
	# turns after the click, so the families can eat or store a unit between charter_pre and the signing tick (fs-econ-2:
	# exactly one 0.36 unit, 360 mills, in some runs): value what the sim took at its signing tick (cit_hand.goods,
	# econ.gd _handover) and check that against the pre-click record separately, a unit or two of drift allowed.
	var value := 0
	var unpaid := []
	var hand: Dictionary = e.cit_hand if e.get("cit_hand") != null else {}
	var goods: Array = pre.get("goods", [])
	var taken: Array = hand.get("goods", [])
	if taken.size() == goods.size() and not goods.is_empty():
		var drift := []
		var drift_big := []
		for r in goods.size():
			var dg := int(taken[r]) - int(goods[r])
			if dg != 0:
				drift.append("%s %d->%d" % [Defs.RES_NAMES[r], int(goods[r]), int(taken[r])])
				if absi(dg) > maxi(3, int(goods[r]) / 10):
					drift_big.append(drift[drift.size() - 1])
		note("charter_goods: click tick %d, signing tick %d, families' goods changed meanwhile: %s" % [
			int(pre.get("tick", -1)), int(e.charter_tick), ", ".join(drift) if not drift.is_empty() else "none"])
		check("charter_goods_taken", drift_big.is_empty(), "the goods the charter took = the families' goods at the click (+-a few units of eating)",
			"off: %s" % [", ".join(drift_big)] if not drift_big.is_empty() else "within a few units")
		goods = taken
	for r in goods.size():
		if int(goods[r]) <= 0:
			continue
		var g := DE.good_of_res(r)
		if g < 0:
			unpaid.append("%s %d" % [Defs.RES_NAMES[r], int(goods[r])])
			continue
		value += int(goods[r]) * int(e.market.prices[g])
	if pre.is_empty():
		note("charter_post without charter_pre (no families' record)")
	elif Charter.citizens_world(c):
		check("charter_savings", int(hand.get("claims_value", -1)) == value,
			"cit_hand.claims_value = families' goods at market prices (%s)" % EUI.money(snap, value),
			"%s (%d mills vs %d)" % [EUI.money(snap, int(hand.get("claims_value", -1))), int(hand.get("claims_value", -1)), value], "HIGH")
		check("charter_unpaid_goods", unpaid.is_empty(), "every good the families held is paid for",
			"no market good for: %s" % [", ".join(unpaid)] if not unpaid.is_empty() else "all paid")
		var left := 0
		var cz = c.cit
		if cz != null:
			for h in cz.hh.ids():
				for r in Defs.RES_COUNT:
					left += maxi(0, int(cz.hh.claim(h, r)))
		check("charter_claims_folded", left == 0, "families' claims folded into the store (0 left)", "%d units still claimed" % left)
	# 2 nothing lost from the store. The charter command applies INPUT_DELAY lockstep turns after the click and the town
	# keeps working meanwhile: builders and haulers carry store goods to sites and workshop inputs (fs-sim seed 7: logs
	# 444 -> 439 over 29 ticks). So judge the town's whole holding (held: store, hands, sites, upgrade steps, workshops
	# and the goods a running cycle has taken). In that window it is lowered only by a meal or two (the 2), by a cycle
	# that finishes (its goods are now the product) and by an upgrade that finishes (its goods are now the building):
	# the last two are counted, not guessed. A loss at signing itself (the store or the families' share) still fails.
	var lost := []
	var moved := []
	var st0: Array = pre.get("stock", [])
	var h0: Array = pre.get("held", [])
	var h1: Array = held(c)
	var spent: Array = upgrades_done(c, pre.get("ups", {}))
	var cyc: Array = cycles_may_finish(c, pre.get("cycles", []), int(m.sim.tick) - int(pre.get("tick", 0)))
	for r in mini(st0.size(), Defs.RES_COUNT):
		var ds := int(c.stock[r]) - int(st0[r])
		if r < h0.size():
			var dh := int(h1[r]) - int(h0[r])
			if dh < -(2 + int(cyc[r]) + int(spent[r])):
				lost.append("%s %d->%d (store %d->%d, cycles %d, upgrades %d)" % [Defs.RES_NAMES[r], int(h0[r]), int(h1[r]), int(st0[r]), int(c.stock[r]),
					int(cyc[r]), int(spent[r])])
			elif ds < -2:
				moved.append("%s store %d->%d, town %d->%d" % [Defs.RES_NAMES[r], int(st0[r]), int(c.stock[r]), int(h0[r]), int(h1[r])])
		elif ds < -2:
			lost.append("%s %d->%d" % [Defs.RES_NAMES[r], int(st0[r]), int(c.stock[r])])
	var gained := []
	for r in mini(st0.size(), Defs.RES_COUNT):
		if int(c.stock[r]) > int(st0[r]) + 2:
			gained.append("%s %d->%d" % [Defs.RES_NAMES[r], int(st0[r]), int(c.stock[r])])
	var ticks := int(m.sim.tick) - int(pre.get("tick", -1))
	if not moved.is_empty():
		note("charter_store: %d ticks click->check, store goods moved to hands/sites/workshops meanwhile: %s" % [ticks, ", ".join(moved)])
	check("charter_store_kept", lost.is_empty(), "the town keeps its goods across signing (store + hands + sites + workshops)",
		"lost: %s over %d ticks (store rose meanwhile: %s)" % [lost, ticks, gained] if not lost.is_empty() else "kept")
	# 3 prices and wages
	var zero := []
	for g in DE.G:
		if DE.good_shown(g) and int(e.market.price(g)) <= 0:
			zero.append(String(DE.GOOD_IDS[g]))
	check("charter_prices", zero.is_empty(), "every shown good has a price > 0", "price 0: %s" % [zero] if not zero.is_empty() else "all > 0")
	var wages := []
	var wage_ok := true
	for cl in DE.WORK_CLS:
		var w: int = int(e.labor.wage(cl))
		wages.append("%s %s" % [DE.CLS_NAMES[cl], EUI.money(snap, w)])
		wage_ok = wage_ok and w > 0
	check("charter_wages", wage_ok, "every working class has a wage > 0", ", ".join(wages))
	# 4 firms from the family workplaces
	if Charter.citizens_world(c):
		var rows: Array = e.handover_firms()
		var owned := 0
		for b in c.buildings:
			if b.done and int(b.get("own", 0)) > 0 and int(b.workers) > 0:
				owned += 1
		check("charter_firms", owned == 0 or rows.size() >= 1,
			"one firm per staffed family workplace (%d staffed)" % owned, "%d handover firms, %d firms alive" % [rows.size(), e.firms.count()])
	note("charter_post: h=%d currency '%s' (%s) firms %d" % [signed_h, Charter.currency_name(c), Charter.currency_symbol(c), e.firms.count()])
	note("charter_post store: %s" % _store_line(c))
	await qa.shot("v2_charter_after")

# --- Days after the charter -------------------------------------------------------------------------------------------

## The town's holding of each resource: store + carried by colonists + delivered to buildings and sites + workshop
## inputs and outputs. Hauling only moves goods between these.
static func held(c) -> Array:
	var h: Array = in_cycles(c)
	_add(h, c.stock)
	for a in c.agents:
		var r := int(a.get("carry", -1))
		if r >= 0 and r < h.size():
			h[r] += int(a.get("amt", 0))
	for b in c.buildings:
		for k in ["delivered", "inp", "out", "up_dl"]:
			if b.get(k) != null:
				_add(h, b[k])
	return h

static func _add(h: Array, v) -> void:
	for r in mini(h.size(), v.size()):
		h[r] += int(v[r])

## One cycle's goods of a workshop row ([[r, n], ...]): the recipe, the menu row `rc`, or the single craft (with its
## optional goods). The batch is the caller's.
static func _cycle_ins(kind: String, rc: int, opt: bool) -> Array:
	var d: Dictionary = Defs.bdef(kind)
	if rc >= 0:
		return d.crafts[rc]["in"] if d.has("crafts") and rc < d.crafts.size() else []
	if d.has("recipe"):
		return [[int(d.recipe["in"]), int(d.recipe.in_n)]]
	if d.has("craft"):
		return d.craft.get("ins", []) + (d.craft.get("opt", []) if opt else [])
	return []

## Goods taken from the workshops' inputs by the cycles running now, per resource.
static func in_cycles(c) -> Array:
	var h: Array = Defs.zeros()
	for a in c.agents:
		var t: Dictionary = a.get("task", {})
		if not t.get("w", false) or not String(t.get("k", "")) in ["mill", "craft"]:
			continue
		var b = c.building(int(t.b))
		if b != null:
			for e in _cycle_ins(String(b.kind), int(t.get("rc", -1)), bool(t.get("opt", false))):
				h[int(e[0])] += int(e[1]) * int(t.get("bt", 1))
	return h

## The most a finished cycle can have used up `ticks` after `running` (in_cycles then): those cycles, and per worker
## the cycles short enough to start and finish inside the window (none in the usual 30 to 40 ticks).
static func cycles_may_finish(c, running: Array, ticks: int) -> Array:
	var h: Array = Defs.zeros()
	_add(h, running)
	for a in c.agents:
		var b = c.building(int(a.get("b", 0)))
		if b == null or not b.get("done", false):
			continue
		var d: Dictionary = Defs.bdef(String(b.kind))
		var lvd: Dictionary = Levels.row(b)
		var rows := []            # [ticks, goods]
		if Array(d.get("crafts", [])).size() > 0:
			for i in d.crafts.size():
				rows.append([int(d.crafts[i].ticks), _cycle_ins(String(b.kind), i, false)])
		else:
			var one: Dictionary = d.get("recipe", d.get("craft", {}))
			if not one.is_empty():
				rows.append([int(one.ticks) * 100 / Levels.speed_of(lvd), _cycle_ins(String(b.kind), -1, true)])
		var most: Array = Defs.zeros()
		for row in rows:
			var times: int = ticks / maxi(1, int(row[0]))
			for e in row[1]:
				most[int(e[0])] = maxi(int(most[int(e[0])]), int(e[1]) * times * Levels.batch_of(lvd))
		_add(h, most)
	return h

## Upgrades under way: building id -> the level it goes to.
static func upgrades(c) -> Dictionary:
	var u := {}
	for b in c.buildings:
		if b.has("up"):
			u[int(b.id)] = [String(b.kind), int(b.up)]
	return u

## Goods of the upgrades in `was` that have finished since: they are part of the building now.
static func upgrades_done(c, was: Dictionary) -> Array:
	var h: Array = Defs.zeros()
	for id in was:
		var b = c.building(int(id))
		if b != null and not b.has("up") and Levels.lv(b) == int(was[id][1]):
			_add(h, Levels.step_cost(String(was[id][0]), int(was[id][1])))
	return h

func tick() -> void:
	var m = _main()
	var c = m.sim.colony
	await _retry_locked()
	gate_check("natural research")
	if c.econ == null or signed_h < 0:
		if tour_state == "" and float(d.cfg.get("v2tour", -1.0)) >= 0.0 and qa.game_min() >= float(d.cfg.v2tour):
			tour_state = "done"
			await tour()
		return
	var e = c.econ
	var day: int = (int(e.h) - signed_h) / 24
	if day == last_day:
		return
	last_day = day
	if day <= ROW_DAYS:
		_day_row(e, day)
	if (day == 1 or day == DAYS) and not pages_done.has(day):
		pages_done[day] = true
		await pages(day)
	if day >= 1 and tour_state == "":
		tour_state = "done"
		await tour()

func _day_row(e, day: int) -> void:
	var snap: Dictionary = e.snapshot()
	var pr := []
	var sold_none := []
	for g in DE.G:
		if not DE.good_shown(g):
			continue
		var id := String(DE.GOOD_IDS[g])
		pr.append("%s=%s" % [id, EUI.money_short(snap, int(e.market.price(g)))])
		var offer: int = int(e.market.sup_tot[g]) if g < e.market.sup_tot.size() else 0
		var sold: int = int(e.market.sold_pd[g]) if g < e.market.sold_pd.size() else 0
		if offer > 0 and sold == 0:
			stuck[id] = int(stuck.get(id, 0)) + 1
			sold_none.append("%s(%d)" % [id, offer])
		else:
			stuck.erase(id)
	var un := []
	var wp := []
	for cl in DE.WORK_CLS:
		un.append("%d/%d" % [int(e.households.unemp(cl)), int(e.households.lf(cl))])
		wp.append(EUI.money_short(snap, int(e.firms.wages_paid_day(cl))))
	var row := {"day": day, "h": int(e.h), "prices": " ".join(pr), "unemp": un, "wages_paid": wp, "firms": e.firms.count(),
		"on_offer_unsold": sold_none, "gov": EUI.money_short(snap, int(e.ledger.bal(DE.ACC_GOV))),
		# lane play-1216b baseline: the sim's own indicators (bp = basis points) + the Overview's yearly budget rate.
		# e.indicator(), not e.stats.indicator(): exact ones (U_BP, TREASURY, GOV_DEBT, FIRMS) are computed in econ.gd
		# and stats.ind never holds them (play-1216c: u_bp/treasury read 0 every day while the Overview showed 1.8% / 101k)
		"u_bp": int(e.indicator(DE.Ind.U_BP)), "infl_bp": int(e.indicator(DE.Ind.INFL_BP)),
		"treasury": EUI.money_short(snap, int(e.indicator(DE.Ind.TREASURY))),
		"budget_y": EUI.money_short(snap, PO.budget_balance_y(snap)), "budget_pending": PO.budget_pending(snap),
		"gov_debt": EUI.money_short(snap, int(e.indicator(DE.Ind.GOV_DEBT))),
		"ind_firms": int(e.indicator(DE.Ind.FIRMS))}
	row["store"] = _store_line(_main().sim.colony)
	day_rows.append(row)
	qa.say("V2 DAY", str(row))
	for id in stuck:
		if int(stuck[id]) == 3:
			d._anomaly("v2_stuck_goods", "%s on offer with 0 sold for 3 econ days after the charter" % id, "MED")

## Lane fs-rc (lead check): the store against its capacity and the room the state office's market buys stop at
## (Colony.econ_room), the public stone, and the stone the unfinished public sites still lack (delivered + incoming).
func _store_line(c) -> String:
	var stone := Defs.res_index("stone")
	var pub := int(c.cit.public_stock(stone)) if c.cit != null else int(c.stock[stone])
	var sites := 0
	var lack := 0
	for b in c.buildings:
		if b != null and not b.done and int(b.get("own", 0)) == 0:
			var need := maxi(0, int(Defs.cost_of(b)[stone]) - int(b.delivered[stone]) - int(b.incoming[stone]))
			if need > 0:
				sites += 1
				lack += need
	return "stock %d / cap %d (free %d, econ_room %d), stone %d (public %d), public sites lacking stone %d (%d)" % [
		int(c.stock_total()), int(c.capacity()), int(c.storage_free()), int(c.econ_room(stone)), int(c.stock[stone]), pub,
		sites, lack]

## Economy window by input (G -> Government -> Economy tab -> Open, or G straight to it): Prices rows vs the sim,
## Businesses and Freight shots.
func pages(day: int) -> void:
	var m = _main()
	var es = m.econ_screen
	await qa.esc_clear()
	await qa.tap(KEY_G)
	await qa.wait(0.8)
	if not es.is_open() and m.cit_ui != null:
		var g = m.cit_ui.gov
		if g.is_open() and g.tab_buttons.has("economy"):
			await qa.click(g.tab_buttons["economy"])
			await qa.wait(0.6)
			if g.econ_open_button.is_visible_in_tree():
				await qa.click(g.econ_open_button)
				await qa.wait(0.8)
	if not check("econ_window_d%d" % day, es.is_open(), "G (then Government > Economy > Open) opens the Economy window", "open %s" % es.is_open(), "HIGH"):
		await qa.shot("v2_econ_missing_d%d" % day)
		await qa.esc_clear()
		return
	await qa.shot("v2_econ_overview_d%d" % day)
	for pid in ["prices", "business", "freight"]:
		var b: Button = es.tab_buttons.get(pid)
		if b == null or not b.is_visible_in_tree():
			note("day %d: tab %s hidden" % [day, pid])
			continue
		await qa.click(b)
		await qa.wait(0.7)
		await qa.shot("v2_econ_%s_d%d" % [pid, day])
		if pid == "prices":
			_check_prices(es, day)
		elif pid == "business":
			var rows: int = es.find_children("Firm_*", "", true, false).size()
			note("day %d: Businesses page lists %d Firm_ rows; sim firms alive %d" % [day, rows, m.sim.colony.econ.firms.count()])
		elif pid == "freight":
			var nc = qa.node("NoCarriers", es, false)
			var nl = qa.node("NoLines", es, false)
			note("day %d: Freight page: NoCarriers shown %s '%s', NoLines shown %s '%s'" % [day,
				nc != null and nc.is_visible_in_tree(), nc.text if nc is Label else "", nl != null and nl.is_visible_in_tree(), nl.text if nl is Label else ""])
	await qa.esc_clear()

func _check_prices(es, day: int) -> void:
	var e = _main().sim.colony.econ
	var snap: Dictionary = e.snapshot()
	var bad := []
	var n := 0
	for g in DE.G:
		if not DE.good_shown(g):
			continue
		var row = qa.node("Price_" + String(DE.GOOD_IDS[g]), es, false)
		if row == null:
			bad.append("%s: no row" % DE.GOOD_IDS[g])
			continue
		var now = qa.node("Now", row, false)
		var want := EUI.money(snap, e.market.price(g))
		n += 1
		if now == null or now.text != want:
			bad.append("%s shows '%s' sim %s" % [DE.GOOD_IDS[g], now.text if now != null else "-", want])
	check("prices_page_d%d" % day, bad.is_empty(), "each Prices row's Now = the sim's price (%d goods)" % n, "%s" % [bad] if not bad.is_empty() else "all match")

# --- The late tour: army, outpost, dock, letters -------------------------------------------------------------------

func tour() -> void:
	note("tour at game min %.1f (chartered %s)" % [qa.game_min(), Charter.chartered(_main().sim.colony)])
	await qa.esc_clear()
	await d.ctl_defences()   # lane play-1216b: walls / landmine / bridge pick + right click / Esc
	await _army()
	await _outpost()
	await _dock()
	await _letters()

var spot_errs := {}          # the last _spot scan: placement error -> count (why no spot)

func _spot(kind: String, rmin: int, rmax: int, angles := 16) -> Vector2i:
	var m = _main()
	var h: Vector2i = m.sim.colony.home
	spot_errs = {}
	for r in range(rmin, rmax):
		for k in angles:
			var a := TAU * float(k) / float(angles)
			var t := Vector2i(Defs.wrap_x(h.x + int(round(cos(a) * r))), h.y + int(round(sin(a) * r)))
			var e: String = m.my_placement_error(kind, t.x, t.y)
			if e == "":
				return t
			spot_errs[e] = int(spot_errs.get(e, 0)) + 1
	return Vector2i(-1, -1)

func _top_errs() -> String:
	var ks: Array = spot_errs.keys()
	ks.sort_custom(func(a, b): return int(spot_errs[a]) > int(spot_errs[b]))
	var out: Array = []
	for k in ks.slice(0, 3):
		out.append("%s x%d" % [k, int(spot_errs[k])])
	return ", ".join(out)

func _first(kind: String):
	for b in _main().sim.colony.buildings:
		if b.kind == kind:
			return b
	return null

func _why_locked(kind: String) -> String:
	var c = _main().sim.colony
	if not c.tech.kind_unlocked(kind):
		return "locked (tech)"
	# lane fs-rc (3a): the build dock's own words (citizens on: a site pays from the public share; "(storage full)"
	# when the colony store has no room for the rest, as the state office's market buys stop there)
	# Loaded by name, not preloaded: the playbase gate runs this driver on an older tree with no short_text.
	var cost: Array = Defs.bdef(kind).cost
	var bd: Script = load("res://ui/build_dock.gd")
	for m in bd.get_script_method_list():
		if m.name == "short_text":
			return bd.call("short_text", _main().sim, cost)
	var cz = c.get("cit")
	var short := []
	for r in mini(cost.size(), Defs.RES_COUNT):
		var have: int = int(c.stock[r]) if cz == null else int(cz.public_stock(r))
		if have < int(cost[r]):
			short.append("%s %d/%d" % [Defs.RES_NAMES[r], have, int(cost[r])])
	return "short: %s" % [", ".join(short)] if not short.is_empty() else ""

func _army() -> void:
	var m = _main()
	var scr = m.army_screen
	await qa.tap(KEY_8)
	var opened: bool = await qa.until(func(): return scr != null and scr.is_open(), 2.0)
	check("army_key8", opened, "key 8 opens the Army screen", "open %s" % opened)
	if not opened:
		await qa.shot("v2_army_missing")
		await qa.esc_clear()
		return
	await qa.shot("v2_army_open")
	var bar = _first("barracks")
	await qa.esc_clear()
	if bar == null:
		var why := _why_locked("barracks")
		if why != "":
			note("barracks not placed: %s" % why)
			return
		var sp := _spot("barracks", 4, 24)
		if sp.x < 0:
			note("no barracks spot within 24 of home")
			return
		var ok: bool = await d._place("barracks", sp.x, sp.y)
		check("army_place_barracks", ok, "the Build picker places a barracks at %s" % sp, "placed %s" % ok)
		if not ok:
			return
		bar = _first("barracks")
		note("barracks site %d placed at %s; waiting for it to finish before recruiting" % [bar.id, sp])
		tour_state = "army_wait"
		return
	if not bool(bar.done):
		note("barracks %d not finished yet" % bar.id)
		return
	await qa.tap(KEY_8)
	await qa.until(func(): return scr.is_open(), 2.0)
	var tab = qa.node("Tab_Recruit", scr.root)
	if tab != null:
		await qa.click(tab)
		await qa.wait(0.5)
	var c = m.sim.colony
	var before: int = c.mil.count() if c.mil != null else 0
	var plus = qa.node("Plus", scr.root)
	for i in 4:
		if plus == null:
			break
		await qa.click(plus)
		await qa.wait(0.2)
		plus = qa.node("Plus", scr.root)
	var go = qa.node("Recruit", scr.root)
	await qa.shot("v2_army_recruit")
	var why2: String = go.tooltip_text if go is Button and go.disabled else ""
	if go is Button and not go.disabled:
		await qa.click(go)
		await qa.wait(1.0)
	var after: int = c.mil.count() if c.mil != null else 0
	note("army: soldiers %d -> %d after Recruit (button %s, disabled reason '%s')" % [before, after, go != null, why2])
	await qa.shot("v2_army_after")
	await qa.esc_clear()

## Outpost / dock that were locked (outpost: Logistics, dock: Boatbuilding; owen-recs) or short at tour time: try
## again once, when buildable.
var retry := {}
var retry_next := 0.0

func _retry_locked() -> void:
	if retry.is_empty() or qa.game_min() < retry_next:
		return
	retry_next = qa.game_min() + 5.0
	for k in retry.keys():
		var why := _why_locked(k)
		if why == "locked (tech)" and float(d.cfg.get("tech_assist", -1.0)) >= 0.0 \
				and qa.game_min() >= float(d.cfg.tech_assist):
			_tech_assist()
			why = _why_locked(k)
		if why != "" and why != "locked (tech)" and float(d.cfg.get("build_assist", -1.0)) >= 0.0 \
				and qa.game_min() >= float(d.cfg.build_assist):
			_build_assist(k)
			why = _why_locked(k)
		if why != String(retry[k]):
			retry[k] = why
			note("%s still not buildable at game min %.1f: %s" % [k, qa.game_min(), why] if why != "" else "%s unlocked" % k)
		if why == "":
			retry.erase(k)
			note("%s now buildable at game min %.1f: trying it" % [k, qa.game_min()])
			await qa.esc_clear()
			if k == "outpost":
				await _outpost()
			else:
				await _dock()
			return

## --tech_assist=<game min>: research on a long seed can miss Logistics (outposts) / Boatbuilding (docks) inside a
## cloud run; mark them and their prerequisites done (logged ASSIST) so the outpost / dock placement (real input) still gets exercised.
func _tech_assist() -> void:
	var t = _main().sim.colony.tech
	var gave: Array = []
	for id in ["roads", "carts", "logistics", "boatbuilding"]:
		if id == "boatbuilding":
			gate_check("tech_assist")   # lane play-1216b: Logistics alone must unlock outposts, not docks
		if not t.unlocked(id):
			t.unlock(id)
			gave.append(id)
	qa.say("ASSIST", "tech_assist at %.1f: unlocked %s" % [qa.game_min(), gave])

## Lane play-1216b (round-1 finding: outposts and docks both behind Boatbuilding): with Logistics done and
## Boatbuilding not, the outpost must be unlocked and the dock locked (sim tech + the Build picker's lock).
var gate_done := false
func gate_check(why: String) -> void:
	var m = _main()
	var t = m.sim.colony.tech
	if gate_done or not t.unlocked("logistics") or t.unlocked("boatbuilding"):
		return
	gate_done = true
	var inv_o := _picker_state(m, "outpost")
	var inv_d := _picker_state(m, "dock")
	check("gate_outpost_logistics", t.kind_unlocked("outpost"), "outpost buildable with Logistics, before Boatbuilding (%s)" % why,
		"sim unlocked %s, picker %s" % [t.kind_unlocked("outpost"), inv_o])
	check("gate_dock_boatbuilding", not t.kind_unlocked("dock"), "dock still locked without Boatbuilding (%s)" % why,
		"sim unlocked %s, picker %s" % [t.kind_unlocked("dock"), inv_d])

## fs-fix-ui 14: how the pickers show `kind`: "locked" (a greyed row), "hidden" (not listed until its tech is
## researchable: Contract.transport_shown / modern_shown) or "open". "picker locked false" read as a failure when the
## dock was simply hidden. Inventory first, then the Build dock (build_mode.dock); "a/b" when both exist.
static func _picker_state(m, kind: String) -> String:
	var out: Array = []
	var inv = m.get("inventory")
	if inv != null:
		var t = inv.tiles.get(kind)
		out.append("locked" if inv.is_locked(kind) else ("hidden" if t == null or not (t as Control).visible else "open"))
	var bm = m.get("build_mode")
	var dk = bm.get("dock") if bm != null else null
	if dk != null:
		var r = dk.rows.get(kind)
		out.append("locked" if dk.is_locked(kind) else ("hidden" if r == null or not (r as Control).visible else "open"))
	return "/".join(out) if not out.is_empty() else "?"

## --build_assist=<game min>: once unlocked (outpost: Logistics, dock: Boatbuilding), top the store up to its cost
## (logged ASSIST), so the tour reaches them on a seed where stone runs dry (smoke4: stone 10/20 at g=137).
func _build_assist(kind: String) -> void:
	var c = _main().sim.colony
	var cz = c.get("cit")
	var cost: Array = Defs.bdef(kind).cost
	var gave := []
	for r in mini(cost.size(), Defs.RES_COUNT):
		var have: int = int(c.stock[r]) if cz == null else int(cz.public_stock(r))
		var need: int = int(cost[r]) + 5 - have
		if int(cost[r]) > 0 and need > 0:
			c.stock[r] = int(c.stock[r]) + need
			if cz != null:
				cz.pub[r] = int(cz.pub[r]) + need
			gave.append("%s +%d" % [Defs.RES_NAMES[r], need])
	qa.say("ASSIST", "build_assist at %.1f for %s: gave %s" % [qa.game_min(), kind, gave])

func _outpost() -> void:
	var why := _why_locked("outpost")
	if why != "":
		note("outpost not tried: %s" % why)
		retry["outpost"] = why
		return
	# An outpost goes OUTSIDE the home square (Defs.COLONY_RADIUS) on explored land: scan past it, and when nothing
	# is explored out there, walk the hero out in a few directions first (as a player scouting a spot would).
	var r0: int = Defs.COLONY_RADIUS + 3
	var sp := _spot("outpost", r0, r0 + 70, 32)
	if sp.x < 0:
		note("outpost: no spot %d..%d tiles from home yet (%s); walking out to explore" % [r0, r0 + 70, _top_errs()])
		var h: Vector2i = _main().sim.colony.home
		for k in 4:
			var a := TAU * float(k) / 4.0 + 0.4
			var t := Vector2i(Defs.wrap_x(h.x + int(cos(a) * (r0 + 14))), h.y + int(sin(a) * (r0 + 14)))
			for i in 4:
				if await d._approach(t, 6, "scout an outpost spot"):
					break
			sp = _spot("outpost", r0, r0 + 70, 32)
			if sp.x >= 0:
				break
	if sp.x < 0:
		note("outpost: still no valid spot after scouting (%s)" % _top_errs())
		check("outpost_spot", false, "a valid outpost spot outside the home land after scouting", _top_errs())
		return
	var ok: bool = await _place_bm("outpost", sp.x, sp.y)
	check("outpost_place", ok, "Build mode (menu slot 1) places an outpost at %s" % sp, "placed %s" % ok)
	await qa.shot("v2_outpost")

## v0.2.3 ports and the outpost are only in Build mode's docked picker (Contract.catalog_transport), not in E's
## picker. Real input: walk near, menu slot 1, click Row_<kind>, pan the free camera with a middle drag until the
## spot is on screen, LEFT click places (Build mode's rule; the hand outside it places with RIGHT click), Esc leaves.
func _place_bm(kind: String, x: int, y: int) -> bool:
	var m = _main()
	var target := Vector2i(x, y)
	var sz: Vector2i = Defs.bdef(kind).size
	var mid := target + sz / 2
	for i in 3:
		if await d._approach(mid, 6, "place %s (Build mode)" % kind):
			break
	await d._set_dir(Vector2i.ZERO)
	await qa.esc_clear()
	if not await qa.click_menu_slot(1):
		await qa.tap(KEY_1)
	if not await qa.until(func(): return m.build_mode.is_active(), 1.5):
		note("%s: menu slot 1 did not open Build mode" % kind)
		return false
	var dock = m.build_mode.dock
	var row := qa.node("Row_" + kind, dock) as Control
	if row == null:
		note("%s: no Row_%s in Build mode's picker" % [kind, kind])
		await qa.esc_clear()
		return false
	var sc := qa.node("DockScroll", dock, false) as ScrollContainer
	var sv0: int = sc.scroll_vertical if sc != null else -1
	# Lane fs-int (a): the category strip jumps to the row's group (real click on its chip), then the wheel (one row a
	# notch) brings the row in. Before, 30 notches of 33 px left Outpost ~1,650 px below the window (smoke10).
	var cat := String(dock._cat_of.get(kind, ""))
	var chip: Control = (qa.node("Cat_" + cat, dock, false) as Control) if cat != "" else null
	if chip != null and chip.is_visible_in_tree():
		await qa.click(chip)
		await qa.frames(2)
		var hd := qa.node("Heading_" + cat, dock, false) as Control
		var top_ok: bool = hd != null and sc != null and absf(qa.rect_of(hd).position.y - qa.rect_of(sc).position.y) <= float(dock.wheel_step()) + 1.0
		var at_end: bool = sc != null and sc.scroll_vertical >= int(sc.get_v_scroll_bar().max_value - sc.get_v_scroll_bar().page) - 1
		check("bm_cat_jump", top_ok or at_end, "chip Cat_%s puts its heading at the top of the list (or the list at its end)" % cat,
			"heading %s list %s scroll %d -> %d" % [qa.rect_of(hd) if hd != null else "none", qa.rect_of(sc) if sc != null else "none", sv0, sc.scroll_vertical if sc != null else -1])
	else:
		note("%s: no visible category chip Cat_%s in Build mode's picker" % [kind, cat])
	var notches := 0
	for i in 30:
		if sc == null or qa.rect_of(sc).encloses(qa.rect_of(row)):
			break
		await qa.wheel(qa.center_of(sc), qa.rect_of(row).position.y < qa.rect_of(sc).position.y, 1)
		await qa.frames(1)
		notches += 1
	if sc != null and chip != null:
		check("bm_row_in_view", qa.rect_of(sc).encloses(qa.rect_of(row)) and notches <= 8,
			"Row_%s in the list's window after the chip and at most 8 wheel notches" % kind, "%d notches, row %s list %s" % [notches, qa.rect_of(row), qa.rect_of(sc)])
	if sc == null:
		note("%s: no DockScroll in Build mode's picker" % kind)
	elif not qa.rect_of(sc).encloses(qa.rect_of(row)):
		note("%s: 30 wheel steps over Build mode's list left Row_%s outside it (scroll %d -> %d, row %s, list %s); ensure_control_visible" % [
			kind, kind, sv0, sc.scroll_vertical, qa.rect_of(row), qa.rect_of(sc)])
		await qa.shot("v2_%s_wheel" % kind)
		sc.ensure_control_visible(row)
		await qa.frames(3)
	if dock.is_short(kind) and float(d.cfg.get("build_assist", -1.0)) >= 0.0 and qa.game_min() >= float(d.cfg.build_assist):
		_build_assist(kind)        # the public share was spent by other sites while the hero walked here
		await qa.wait(0.6)
	var aimed: Rect2 = qa.rect_of(row)
	await qa.click(row)
	var picked: bool = await qa.until(func(): return m.build_kind == kind, 1.5)
	# The dock starts under the clock card (ui-left 3), so a line more on the card ("Storm coming", "Night soon") moves
	# the whole list down. A click under way just then lands on the row above: a player aims again, once. A row that
	# did not move gets no second click: that miss is a real failure.
	if not picked and qa.rect_of(row) != aimed:
		note("%s: Row_%s moved from %s to %s during the click (the clock card grew or shrank); aiming again" % [
			kind, kind, aimed, qa.rect_of(row)])
		for i in 8:
			if sc == null or qa.rect_of(sc).encloses(qa.rect_of(row)):
				break
			await qa.wheel(qa.center_of(sc), qa.rect_of(row).position.y < qa.rect_of(sc).position.y, 1)
			await qa.frames(1)
		await qa.click(row)
		picked = await qa.until(func(): return m.build_kind == kind, 1.5)
	if not picked:
		note("%s: clicking Row_%s did not put it in the hand (hand '%s', locked %s, short %s)" % [
			kind, kind, m.build_kind, dock.is_locked(kind), dock.is_short(kind)])
		await qa.shot("v2_%s_row" % kind)
		await qa.esc_clear()
		return false
	var vr: Rect2 = d.root.get_visible_rect()
	var cen: Vector2 = vr.get_center()
	for i in 14:
		if qa.world_point(target, 140.0) != null:
			break
		var off: Vector2 = m.tile_to_screen(target) - cen
		await qa.drag(cen, cen - off.limit_length(380.0), MOUSE_BUTTON_MIDDLE)
		await qa.frames(3)
	var pos: Vector2 = m.tile_to_screen(target) + Vector2(sz - Vector2i.ONE) * 0.5 * Defs.TILE_PX * float(m.zoom)
	var px: float = Defs.TILE_PX * float(m.zoom)
	for i in 4:
		await qa.point(pos)
		await qa.frames(2)
		if m.ghost_tile == target:
			break
		pos += Vector2(Vector2i(Defs.wrap_dx(target.x, m.ghost_tile.x), target.y - m.ghost_tile.y)) * px
	if m.ghost_tile != target:
		note("%s: ghost at %s, wanted %s" % [kind, m.ghost_tile, target])
	if await d._ctl_step(kind, pos, x, y):   # lane play-1216b: right click / Esc must drop the Build mode pick
		for i in 3:   # Esc with an empty hand leaves Build mode, so slot 1 opens it again (not toggles it off)
			if not m.build_mode.is_active():
				break
			await qa.tap(KEY_ESCAPE)
			await qa.frames(3)
		return await _place_bm(kind, x, y)
	await qa.click(pos, MOUSE_BUTTON_LEFT)
	var ok: bool = await qa.until(func(): return d._building_at_xy(kind, x, y) != null, 2.0)
	d._ctl_left(kind, ok, "Build mode")
	if not ok:
		note("%s: left click in Build mode placed nothing at %s (ghost %s ok %s, err '%s', on screen %s)" % [
			kind, target, m.ghost_tile, m.ghost_ok, m.my_placement_error(kind, x, y), qa.world_point(target) != null])
	await qa.shot("v2_%s_bm" % kind)
	await qa.esc_clear()
	return ok

func _dock() -> void:
	var why := _why_locked("dock")
	if why != "":
		note("dock not tried: %s" % why)
		retry["dock"] = why
		return
	var sp := _spot("dock", 3, 50)
	if sp.x < 0:
		note("dock: no valid shore spot within 50 tiles of home")
		return
	var ok: bool = await _place_bm("dock", sp.x, sp.y)
	check("dock_place", ok, "Build mode (menu slot 1) places a dock at %s" % sp, "placed %s" % ok)
	await qa.shot("v2_dock")

func _letters() -> void:
	var m = _main()
	var lu = m.letters_ui
	note("letters: letters_ui %s (solo: never made; MP only)" % ("present" if lu != null else "absent"))

## Called by the driver each loop while tour_state == "army_wait": recruit once the barracks is done.
func army_wait() -> void:
	if tour_state != "army_wait":
		return
	var bar = _first("barracks")
	if bar != null and bool(bar.done):
		tour_state = "done"
		await _army()

func summary() -> Dictionary:
	var f := 0
	for r in results:
		if not bool(r.ok):
			f += 1
	return {"checks": results.size(), "fail": f, "days": day_rows, "results": results}
