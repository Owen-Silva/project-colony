extends RefCounted
## Lane fs-econ-4 (Owen 12-16: "make sure when you sign the charter the transition to currency works properly").
## On the 20-family citizens town of tests/test_econ_pay.gd, signed:
##  1. Balanced start: the charter scales the income-tax schedule so the day's taxes cover the public payroll
##     (government.balanced_start); a second call finds nothing left to raise (or every class at the cap), and the
##     raise is logged as a TAX_CHANGE caused by the charter.
##  5. The state posts cut at the charter day read "lost their job: the town charter", never "a policy change".
##  3. The first entry round runs on charter day (entry.charter_round).
##  6. The Overview's "GDP a year" waits for a whole economy year instead of scaling the first days up.

const DE = preload("res://sim/econ/defs_econ.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const Ov = preload("res://ui/econ/page_overview.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")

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
