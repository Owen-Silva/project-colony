extends RefCounted
## Lane fs-econ-4 (Owen 12-16: "make sure when you sign the charter the transition to currency works properly").
## On the 20-family citizens town of tests/test_econ_pay.gd, signed:
##  1. Balanced start: the charter scales the income-tax schedule so the day's taxes cover the public payroll
##     (government.balanced_start); a second call finds nothing left to raise (or every class at the cap), and the
##     raise is logged as a TAX_CHANGE caused by the charter.
##  5. The state posts cut at the charter day read "lost their job: the town charter", never "a policy change".
##  3. The first entry round runs on charter day (entry.charter_round).
##  4. A handover firm's building outside the food chain rests after the charter: the firm is the one source.
##  6. The Overview's "GDP a year" waits for a whole economy year instead of scaling the first days up.

const DE = preload("res://sim/econ/defs_econ.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const Ov = preload("res://ui/econ/page_overview.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const Auto = preload("res://sim/automation.gd")
const Defs = preload("res://sim/defs.gd")

func test_fs4_balanced_start_and_charter_layoffs(t) -> void:
	var s = PayT._town_signed()
	var e = s.colony.econ
	t.check(e != null and e.chartered() and not e.cit_hand.is_empty(), "the citizens town signs its charter")
	if e == null or not e.chartered():
		return
	var gv = e.gov
	var cap := int(DE.TAX_CAP_BP[0])
	# 1. the schedule is raised from the defaults, progressive order kept, logged as the charter's doing
	var raised := false
	for r in e.news.since(0):
		if int(r.kind) == DE.NewsKind.TAX_CHANGE and int(r.cause) == DE.Cause.CHARTER:
			raised = true
			t.check(int(r.a) == int(gv.tax[0]), "the charter's TAX_CHANGE names the new headline rate (%d = %d)" % [int(r.a), int(gv.tax[0])])
	t.check(raised == (int(gv.tax[0]) > int(DE.TAX_START_BP[0])), "a raised start rate is in the news as the charter's (tax %s)" % [gv.tax])
	var asc := true
	for c in DE.CLS_COUNT - 1:
		asc = asc and (int(gv.tax_cls[c]) <= int(gv.tax_cls[c + 1]))
	t.check(asc, "the class schedule stays progressive: %s" % [gv.tax_cls])
	var all_cap := true
	for c in DE.WORK_CLS:
		all_cap = all_cap and int(gv.tax_cls[c]) >= cap
	var k: int = gv.balanced_start()
	t.check(k == DE.BP or all_cap, "after the charter the taxes already cover the payroll (k %d, classes %s)" % [k, gv.tax_cls])
	print("FS4 charter tax=%s cls=%s k=%d" % [gv.tax, gv.tax_cls, k])
	# 5. two econ days: no state layoff from the charter day says "a policy change"
	var bad: Array = []
	var named := 0
	for _h in 2 * DE.HOURS_PER_DAY:
		e.hour(s)
	for r in e.news.since(0):
		if int(r.kind) != DE.NewsKind.LAYOFF or int(r.h) >= 2 * DE.HOURS_PER_DAY:
			continue
		if int(r.cause) == DE.Cause.POLICY:
			bad.append(String(r.text))
		if int(r.cause) == DE.Cause.CHARTER:
			named += 1
			t.check(String(r.text).contains("the town charter"), "charter-day layoff news names the charter: '%s'" % String(r.text))
	t.check(bad.is_empty(), "no charter-day layoff blamed on 'a policy change': %s" % [bad])
	print("FS4 charter-day layoffs named after the charter: %d; blamed on a policy change: %s" % [named, bad])

func test_fs4_gdp_card_waits_for_a_year(t) -> void:
	var gdp := 12000000
	for days in [0, 1, 4, DE.YEAR_DAYS - 1, DE.YEAR_DAYS, 2 * DE.YEAR_DAYS]:
		var s := {"ind": {"gdp_y": gdp, "gdp_growth_bp": 250}, "stats": {"days": days}}
		var c: Array = Ov.gdp_card(s)
		if days < DE.YEAR_DAYS:
			t.check(String(c[0]) == Ov.GDP_WAIT_SHORT and String(c[3]).begins_with(Ov.GDP_WAIT) and (c[2] as Array).is_empty(),
				"day %d: GDP a year says not enough data yet ('%s' / '%s')" % [days, c[0], c[3]])
			if days > 0:
				var so_far: int = gdp * days / DE.YEAR_DAYS
				t.check(String(c[3]).contains(EUI.money(s, so_far)), "day %d: the hover gives the output so far, %s" % [days, EUI.money(s, so_far)])
		else:
			t.check(String(c[0]) == EUI.money_short(s, gdp) and String(c[3]).contains(EUI.money(s, gdp)),
				"day %d: GDP a year = the sim's gdp_y (%s)" % [days, c[0]])
			t.check(String(c[3]).contains("on last year") == (days >= 2 * DE.YEAR_DAYS), "day %d: 'on last year' only after two years" % days)

func test_fs4_tax_gap_words(t) -> void:
	var Lv = load("res://ui/econ/page_levers.gd")
	t.check(Lv.gap_text("1,240 LZG", -1240000, false) == "Spending is 1,240 LZG a year more than taxes bring in.",
		"deficit words: '%s'" % Lv.gap_text("1,240 LZG", -1240000, false))
	t.check(Lv.gap_text("5 LZG", -5000, true).begins_with("At the rates you set, spending would be 5 LZG"), "pending deficit words")
	t.check(Lv.gap_text("0 LZG", 0, false) == "" and Lv.gap_text("9 LZG", 9000, true) == "", "no words when taxes cover spending")
	# with the treasury: a 1,200 LZG/yr gap is 100 LZG a day (12-day year)
	t.check(Lv.gap_text("1,200 LZG", -1200000, false, 500000).ends_with(" Savings cover about 5 days."), "5 days of savings: '%s'" % Lv.gap_text("1,200 LZG", -1200000, false, 500000))
	t.check(Lv.gap_text("1,200 LZG", -1200000, false, 3600000).ends_with(" Savings cover about 3 years."), "36 days = 3 years")
	t.check(Lv.gap_text("1,200 LZG", -1200000, false, 50000).ends_with(" Savings cover less than a day."), "under a day")
	t.check(Lv.gap_text("65 LZG", -65000, true, 170000000).ends_with(" Savings cover it for more than 100 years."),
		"a tiny gap on a big treasury: no 2607 years")
	t.check(Lv.gap_text("1,200 LZG", -1200000, false, 0).ends_with(" The treasury is empty."), "empty treasury")

## 3. The first entry round runs on charter day: its scan is done at the charter on an estimate of unmet household
## demand (entry.charter_unmet), so founding starts in the first hours instead of at the end of day 3.
func test_fs4_entry_on_charter_day(t) -> void:
	var s = PayT._town_signed()
	var e = s.colony.econ
	if e == null or not e.chartered():
		t.check(false, "the citizens town signs its charter")
		return
	var en = e.entry
	var est: PackedInt64Array = en.charter_unmet(e)
	var want := 0
	for g in DE.G:
		t.check(int(est[g]) >= 0, "unmet estimate is never negative (%s)" % DE.GOOD_IDS[g])
		want += int(est[g])
	print("FS4 charter entry est=%s gap=%s blocked=%s hurdle=%d st=%d" % [est, en.gap, en.blocked, int(en.hurdle), int(en._st)])
	t.check(int(en.hurdle) > 0, "the charter ran the entry scan (hurdle %d)" % int(en.hurdle))
	t.check(est == en.charter_unmet(e), "the estimate is deterministic")
	var born0 := int(en.born)
	for _h in DE.HOURS_PER_DAY:
		e.hour(s)
	print("FS4 charter entry day1 born=%d st=%d est_units=%d" % [int(en.born) - born0, int(en._st), want])
	t.check(int(en._st) == 0, "the charter's founding rounds finish within the first day")

## Lane econ-food: the staffing gate (blocked 3) holds founders back from a sector that cannot fill its posts, but not
## from a food the shops run short of; a non-food sector stays held back however short its good is.
func test_fs4_short_food_passes_the_staffing_gate(t) -> void:
	var s = PayT._town_signed()
	var e = s.colony.econ
	if e == null or not e.chartered():
		t.check(false, "the citizens town signs its charter")
		return
	var en = e.entry
	var fm = e.firms
	var food := int(en._sec_of[DE.good("food")])
	var other := int(en._sec_of[DE.good("cloth")])
	var fids: Array = []
	for fid in fm.n:
		if int(fm.status[fid]) == DE.FS_ACTIVE and fids.size() < 2:
			fids.append(fid)
	t.check(fids.size() == 2 and food >= 0 and other >= 0, "two working firms to staff thinly")
	if fids.size() < 2:
		return
	# every firm of the two sectors out of the way, then one thinly staffed firm in each (1 of 4 posts)
	for fid in fm.n:
		if int(fm.kind[fid]) == food or int(fm.kind[fid]) == other:
			fm.status[fid] = DE.FS_MOTHBALL
	for i in 2:
		var f: int = fids[i]
		fm.status[f] = DE.FS_ACTIVE
		fm.kind[f] = food if i == 0 else other
		for c in DE.WORK_CLS:
			fm.want_c[f * DE.CLS_COUNT + c] = 0
			fm.workers_c[f * DE.CLS_COUNT + c] = 0
		fm.want_c[f * DE.CLS_COUNT] = 4
		fm.workers_c[f * DE.CLS_COUNT] = 1
	for short_bp in [en.SHORT_SEEN_BP - 1, en.SHORT_SEEN_BP, 9000]:
		e.market.short_bp[DE.good("food")] = short_bp
		e.market.short_bp[DE.good("cloth")] = short_bp
		en._scan(e)
		var held: bool = short_bp < en.SHORT_SEEN_BP
		t.check((int(en._unstaffed[food]) == 1) == held, "food %d bp short: thinly staffed foragers %s new founders" % [short_bp, "hold back" if held else "do not hold back"])
		t.check(int(en._unstaffed[other]) == 1, "cloth %d bp short: the staffing gate still holds" % short_bp)

## Lane econ-food: what a short food is made of (flour for bread, wheat for flour) passes the gate too, while it is
## short itself; it does not when the shops have enough bread or enough flour.
func test_fs4_short_food_inputs_pass_the_gate(t) -> void:
	var s = PayT._town_signed()
	var e = s.colony.econ
	if e == null or not e.chartered():
		t.check(false, "the citizens town signs its charter")
		return
	var en = e.entry
	for row in [[9000, 9000, 9000, true, true], [9000, 9000, 0, true, false], [9000, 0, 9000, false, false],
			[0, 9000, 9000, false, false]]:
		e.market.short_bp[DE.good("bread")] = row[0]
		e.market.short_bp[DE.good("flour")] = row[1]
		e.market.short_bp[DE.good("wheat")] = row[2]
		t.check(en.meal_short(e, DE.good("flour")) == row[3], "bread %d flour %d wheat %d short: flour" % row.slice(0, 3))
		t.check(en.meal_short(e, DE.good("wheat")) == row[4], "bread %d flour %d wheat %d short: wheat" % row.slice(0, 3))
	e.market.short_bp[DE.good("planks")] = 9000
	t.check(not en.meal_short(e, DE.good("planks")), "planks are in no food")

class _Store:
	var meals := 0
	func host():
		return self
	func econ_stock(r: int) -> int:
		return meals if r == Defs.Res.FOOD else 0
	func population() -> int:
		return 50

## Lane econ-food: the food warning comes while there is food left, once per shortage, with the numbers and what to do.
func test_fs4_food_warning_days_ahead(t) -> void:
	var s = PayT._town_signed()
	var e = s.colony.econ
	if e == null or not e.chartered():
		t.check(false, "the citizens town signs its charter")
		return
	var n = e.news
	n.food_r = PackedInt64Array()
	n.food_low = 0
	var st := _Store.new()
	var said: Array = []
	# steady, a slow fall (10+ days left), a fast fall, empty, back up, a fast fall again
	var path := [600, 600, 580, 560, 460, 340, 200, 60, 0, 0, 40, 90, 140, 200, 120, 40]
	for i in path.size():
		var q: int = n.seq()
		st.meals = path[i]
		n._food_watch(st)
		for it in n.since(q):
			if int(it.kind) == DE.NewsKind.FOOD_LOW:
				said.append([i, String(it.text)])
	t.check(said.size() == 2 and int(said[0][0]) == 5 and int(said[1][0]) == 15, "warned at 340 meals and again in the second shortage: %s" % str(said))
	t.check(not said.is_empty() and String(said[0][1]) == "Food is running out: 340 meals left, 3 days' worth. Add Works crew places (Government, G): free crew gather food.",
		"the warning's words: %s" % str(said))
	# A town that signs its charter with a small store (seed 7 of tests/test_fs_econ.gd) is told at the second day's close.
	n.food_r = PackedInt64Array()
	n.food_low = 0
	var early: Array = []
	for m in [532, 394, 276]:
		var q1: int = n.seq()
		st.meals = m
		n._food_watch(st)
		for it in n.since(q1):
			if int(it.kind) == DE.NewsKind.FOOD_LOW:
				early.append(String(it.text))
	t.check(early.size() == 1 and early[0].begins_with("Food is running out: 394 meals left, 2 days' worth."),
		"a small opening store is warned about after one day's fall: %s" % str(early))
	n.food_low = 1
	var back = n.get_script().new()
	back.from_dict(n.to_dict())
	t.check(back.food_low == 1 and back.food_r == n.food_r, "the watch survives a save")
	t.check(EUI.is_big({"kind": DE.NewsKind.FOOD_LOW}), "the warning is a toast")

## Lane econ-food: after the charter people out of work gather food by hand while the public store holds under 4 meals
## a person (host_colony.hungry_hands): one grown-up per ECON_SCALE unemployed. They still count as idle, so a firm or
## the works crew hires them away; employed again, or with 8 meals a person in store, they stop.
func test_fs4_hungry_town_gathers(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	if e == null or not e.chartered():
		t.check(false, "the citizens town signs its charter")
		return
	var hs = e.households
	var host = c.cit_host
	var idle0: int = host.cit_idle_adults().size()
	var had := {}                          # what the idle grown-ups were doing when the charter was signed
	for id in host.cit_idle_adults():
		var j := int(c.agent(int(id)).job)
		had[j] = int(had.get(j, 0)) + 1
		c.cit.set_job(int(id), DC.Job.NONE, 0)
	print("FS4 hungry jobs at the charter %s (none %d, commons %d), dry marks %s" % [had, DC.Job.NONE, DC.Job.COMMONS, c.cit._dry])
	c.cit._dry = {}                        # berries in reach of every family
	for k in DE.WORK_CLS:
		hs.emp_c[k] = hs.lf_c[k]
	hs.emp_c[0] = int(hs.lf_c[0]) - 2 * host.ECON_SCALE    # work for all but two people
	for r in Defs.FOOD_EAT_ORDER:
		c.cit.pub[int(r)] = 0
	host.hungry_hands()
	var on := _gatherers(c)
	print("FS4 hungry idle %d lf %d emp %d gather %s" % [idle0, int(hs.lf_c[0]), int(hs.emp_c[0]), on])
	t.check(idle0 >= 2 and on.size() == 2, "an empty store sends the two people out of work to gather (idle %d, sent %s)" % [idle0, on])
	for id in on:
		t.check(host._firm_idle(c.agent(int(id))), "a gatherer can still be hired (#%d)" % int(id))
	host.hungry_hands()
	t.check(_gatherers(c) == on, "the next day sends nobody more")
	hs.emp_c[0] = hs.lf_c[0]
	host.hungry_hands()
	t.check(_gatherers(c).is_empty(), "with work for everybody they stop")
	hs.emp_c[0] = int(hs.lf_c[0]) - 2 * host.ECON_SCALE
	host.hungry_hands()
	t.check(_gatherers(c).size() == 2, "out of work again: they gather again")
	c.cit.pub[Defs.Res.FOOD] = int(c.population()) * 8
	host.hungry_hands()
	t.check(_gatherers(c).is_empty(), "with 8 meals a person in store they stop")
	t.check(DC.COMMONS_PCT < 100, "gathering by hand makes less than a forager's job (%d%%)" % DC.COMMONS_PCT)

static func _gatherers(c) -> Array:
	var out: Array = []
	for a in c.agents:
		if int(a.get("hg", 0)) == 1 and int(a.job) == DC.Job.COMMONS:
			out.append(int(a.id))
	return out

## 4. One source per firm building: after the charter a handover firm's building outside the food chain rests (its
## people stand at their posts; the economy's firm makes the goods), so nothing it would make reaches the public store
## from that building. Food-chain firm buildings keep working (the town eats from the public store).
func test_fs4_firm_buildings_rest(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var e = c.econ
	if e == null or not e.chartered():
		t.check(false, "the citizens town signs its charter")
		return
	for _i in 300:
		s.step()
	var rests := 0
	var works := 0
	var firm_out := {}
	var firm_ids := {}
	for row in e.handover_firms():
		var b = c.building(int(row[0]))
		if b == null or not b.done:
			continue
		firm_ids[int(b.id)] = true
		var food: bool = c.cit_host.FIRM_FOOD_KINDS.has(String(b.kind))
		var r: int = Auto.output_res(c, b)
		t.check(c.cit_host.firm_rests(b) == (not food), "a %s firm building %s" % [b.kind, "works (food chain)" if food else "rests"])
		if food:
			works += 1
		else:
			rests += 1
			t.check(Auto.target_reached(c, b), "a resting %s reads as at its line for its workers" % b.kind)
			if r >= 0:
				firm_out[r] = true
	t.check(rests > 0, "the town hands over at least one firm outside the food chain (%d resting, %d working)" % [rests, works])
	# goods only resting firm buildings make: production stands still
	for b in c.buildings:
		if b.done and not firm_ids.has(int(b.id)):
			firm_out.erase(Auto.output_res(c, b))
	var before := {}
	for r in firm_out:
		before[r] = int(c.produced[r])
	for _i in 1500:
		s.step()
	for r in firm_out:
		t.check(int(c.produced[r]) == int(before[r]), "nobody makes %s at a resting firm building (%d -> %d)" % [Defs.RES_NAMES[r], int(before[r]), int(c.produced[r])])
	print("FS4 firm buildings: %d resting, %d food chain working, firm-only goods %s" % [rests, works, firm_out.keys()])
