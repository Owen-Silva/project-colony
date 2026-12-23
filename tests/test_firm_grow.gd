extends RefCounted
## Lane firm-grow: companies grow after the charter. A company is busy by its own posts, not by the people shown on
## the map; while the town has no builder company its own people put its next level up; a subsidy counts in what an
## upgrade is expected to earn.

const DE = preload("res://sim/econ/defs_econ.gd")
const LG = preload("res://sim/levels_growth.gd")
const CW = preload("res://tests/test_crew_wage.gd")
const EL = preload("res://tests/test_econ_levels.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")

## Every company building of the town whose company works: [[building, fid], ...].
static func _works(c) -> Array:
	var out: Array = []
	for row in c.econ.handover_firms():
		var b = c.building(int(row[0]))
		if b != null and b.done and c.econ.firms.status[int(row[1])] == DE.FS_ACTIVE and LG.Levels.family(String(b.kind)) != "homes":
			out.append([b, int(row[1])])
	return out

static func _staffed(fm, fid: int, w: int) -> void:
	for c in DE.WORK_CLS:
		fm.workers_c[fid * DE.CLS_COUNT + c] = w if c == 0 else 0

static func _demand(c, b) -> String:
	return String(LG._demand_parts(c, String(b.kind), b, LG.out_of(c, String(b.kind), b))[0][0])

func test_firm_grow_busy_by_its_posts(t) -> void:
	var c = CW._town(43, true).colony
	var fm = c.econ.firms
	c.econ.market.short_bp.fill(0)
	var seen := 0
	for r in _works(c):
		var b: Dictionary = r[0]
		var fid: int = r[1]
		var posts: int = fm.jobs_at(fm.kind[fid], fm.level[fid])
		b.workers = 0                      # (whatever the map shows)
		_staffed(fm, fid, posts)
		var full := LG.desirability(c, b)
		t.check(_demand(c, b) == "busy", "%s with %d of %d posts filled is busy" % [b.kind, posts, posts])
		_staffed(fm, fid, posts / 2)
		b.workers = 99
		var half := LG.desirability(c, b)
		t.check(_demand(c, b) == "idle", "%s with %d of %d posts filled is not" % [b.kind, posts / 2, posts])
		t.check(int(full.score) - int(half.score) == LG.DEMAND_MID or int(full.score) == 100,
			"%s: full %d, half empty %d" % [b.kind, full.score, half.score])
		seen += 1
	t.check(seen > 0, "the town has working companies: %d" % seen)
	# A company that opened after the charter is found by its building's owner.
	var w: Array = _works(c)[0]
	var nb: Dictionary = (w[0] as Dictionary).duplicate()
	nb.id = 987654
	nb.eo = DE.ACC_FIRM + int(w[1])
	_staffed(fm, int(w[1]), fm.jobs_at(fm.kind[w[1]], fm.level[w[1]]))
	t.check(_demand(c, nb) == "busy", "a new company's building asks its own company")

func test_firm_grow_busy_near_the_centre_passes_level_2(t) -> void:
	var c = CW._town(43, true).colony
	var fm = c.econ.firms
	c.econ.market.short_bp.fill(0)
	c.econ.gov.subsidy.fill(0)
	var r: Array = _works(c)[0]
	var b: Dictionary = r[0]
	var fid: int = r[1]
	var posts: int = fm.jobs_at(fm.kind[fid], fm.level[fid])
	b.lv = 1
	# (the land's own points, whatever this town's map gives: the lot is the best one the city has)
	var land: Array = LG._land_parts(c, String(b.kind), int(b.x), int(b.y), int(b.w), int(b.h))
	_staffed(fm, fid, posts)
	var full := LG.desirability(c, b)
	_staffed(fm, fid, posts / 2)
	var half := LG.desirability(c, b)
	print("  firm-grow: %s land %s: full %d, half %d, need %d" % [b.kind, str(land), full.score, half.score, full.need])
	t.check(int(full.score) >= int(full.need), "a full company in the town passes level 2: %s" % str(full))
	t.check(int(half.score) < int(half.need), "a half empty one does not: %s" % str(half))

func test_firm_grow_nothing_before_the_charter(t) -> void:
	var c = CW._town(43, false).colony
	var seen := 0
	for b in c.buildings:
		if not b.done or LG.Levels.family(String(b.kind)) == "homes" or int(LG.Levels.row(b).get("cap", 0)) <= 0:
			continue
		var was: int = int(b.get("workers", 0))
		var cap: int = int(LG.Levels.row(b).cap)
		b.workers = cap
		var d1: Array = LG._demand_parts(c, String(b.kind), b, LG.out_of(c, String(b.kind), b))
		b.workers = 0
		var d0: Array = LG._demand_parts(c, String(b.kind), b, LG.out_of(c, String(b.kind), b))
		b.workers = was
		if d1[0][0] == "short_output":
			continue
		t.check(d1 == [["busy", LG.DEMAND_MID]] and d0 == [["idle", 0]], "%s before the charter: the people in it, as before" % b.kind)
		seen += 1
	t.check(seen > 0, "workplaces looked at before the charter: %d" % seen)

# --- Its own crew while the town has no builder ------------------------------------------------------------------------

const H := DE.HOURS_PER_DAY

## A town of the economy with one upgrade begun and no builder at work: [econ, host, fid, project].
static func _upgrade(seed: int) -> Array:
	var r: Array = EL.new()._expanding(seed)
	var e = r[0]
	for f in e.firms.n:
		if e.firms.kind[f] == DE.sector("builder") and e.firms.status[f] == DE.FS_ACTIVE:
			e.firms.status[f] = DE.FS_BUILDING
	e.firms._dirty = true
	return [e, r[1], r[2], e.construction._find(e.firms.proj[int(r[2])])]

static func _hours(r: Array, n: int) -> void:
	for i in n:
		r[0].hour(r[1])

static func _supply(e, p: Dictionary, bp: int) -> void:
	for mt in p.mats:
		mt[2] = int(mt[1]) * bp / DE.BP
	p.materials_bp = e.construction._mat_calc(p)

func test_firm_grow_own_crew(t) -> void:
	var r := _upgrade(9)
	var e = r[0]
	var fm = e.firms
	var fid: int = r[2]
	var p: Dictionary = r[3]
	t.check(p.has("x") and int(p.crew) == 0, "an upgrade starts with no crew")
	e.construction._own_crews(e)
	var n: int = p.crew
	t.check(n > 0 and int(p.contractor) < 0, "no builder in the town: its owner's crew of %d" % n)
	# Materials cap the work: none on site, a tenth of it at most.
	_supply(e, p, 0)
	var some: int = e.construction.hands_wanted(int(p.pid))
	t.check(some > 0 and some <= n, "it can start before materials come: %d of %d" % [some, n])
	p.done_mh = int(p.work_h) * 100
	t.check(e.construction.hands_wanted(int(p.pid)) == 0, "then it waits for materials and hires nobody")
	_staffed(fm, fid, 50)
	e.construction.work_hour(int(p.last_h) + 1)      # soon: a week later the project is given up as stalled
	t.check(int(p.done_mh) == int(p.work_h) * 100 and e.construction._live(p), "no work past the materials on site, whoever is there")
	_supply(e, p, 5000)
	t.check(e.construction.hands_wanted(int(p.pid)) > 0, "half the materials: work again")
	# Production first: only the people its plan does not need.
	var need: int = (fm.rate_mu[fid] * H + fm._upw(fid, fm.kind[fid]) - 1) / fm._upw(fid, fm.kind[fid])
	_staffed(fm, fid, need)
	t.check(fm.crew_hands(fid) == 0, "%d people, all needed for its work: none builds" % need)
	_staffed(fm, fid, need + 3)
	t.check(fm.crew_hands(fid) == 3, "3 more than it needs: 3 build")

func test_firm_grow_own_crew_builds_and_is_paid(t) -> void:
	var r := _upgrade(9)
	var e = r[0]
	var fm = e.firms
	var fid: int = r[2]
	var p: Dictionary = r[3]
	var before := 0
	var most := 0
	var wages := 0
	var over := false
	for d in 60:
		_hours(r, H)
		if fm.proj[fid] < 0:
			break
		if int(p.crew) > 0:
			most = maxi(most, fm._staff(fid))
			wages = maxi(wages, fm.pay_d[fid])
			before = maxi(before, int(p.done_mh))
		over = over or int(p.done_mh) > int(p.work_h) * 1000 * maxi(int(p.materials_bp), e.construction.MAT_HEADSTART_BP) / DE.BP
	print("  firm-grow: crew %d, staff up to %d, pay up to %d, work %d of %d, project %s, level %d" % [p.crew, most, wages,
		int(p.done_mh) / 1000, p.work_h, p.state, fm.level[fid]])
	t.check(before > 0, "its own people built: %d" % before)
	t.check(most > fm.jobs_at(fm.kind[fid], 1) and wages > 0, "it hired for it (%d people) and paid them (%d a day)" % [most, wages])
	t.check(not over, "never more work than the materials on site allow")
	t.check(e.check_invariants().is_empty(), "invariants: %s" % str(e.check_invariants()))

func test_firm_grow_a_builder_takes_new_upgrades(t) -> void:
	var r := _upgrade(10)
	var e = r[0]
	var fm = e.firms
	var p: Dictionary = r[3]
	e.construction._own_crews(e)
	t.check(int(p.crew) > 0, "its own crew at first")
	var fb: int = fm.create("builder", 41, DE.ACC_HH + DE.Cls.OWN)
	fm.activate(fb, 1)
	t.check(fm.active_in(DE.sector("builder")) == 1, "a builder company works in the town")
	p.done_mh = 5000
	e.construction._own_crews(e)
	t.check(int(p.crew) > 0, "an upgrade it has begun: it finishes it")
	p.done_mh = 0
	e.construction._own_crews(e)
	t.check(int(p.crew) == 0, "one nobody began goes to the builder company")
	e.construction._own_crews(e)
	t.check(int(p.crew) == 0, "and stays there")

func test_firm_grow_own_crew_save_and_copies(t) -> void:
	var a := _upgrade(12)
	var b := _upgrade(12)
	_hours(a, 3 * H + 5)
	_hours(b, 3 * H + 5)
	t.check(int((a[3] as Dictionary).crew) > 0, "mid-upgrade with its own crew")
	t.check(a[0].state_hash() == b[0].state_hash(), "two copies, one hash")
	b[0] = EL.new()._reload(b[0])
	t.check(a[0].state_hash() == b[0].state_hash(), "a save in the middle: the same hash")
	_hours(a, 4 * H)
	_hours(b, 4 * H)
	t.check(a[0].state_hash() == b[0].state_hash(), "and 4 days on (%d / %d)" % [a[0].state_hash(), b[0].state_hash()])
	t.check(b[0].check_invariants().is_empty(), "invariants: %s" % str(b[0].check_invariants()))

# --- The subsidy in an upgrade's expected return ------------------------------------------------------------------------

## A chartered town, one working company made ready to grow: [sim, fid, its good].
static func _ready_firm(seed: int) -> Array:
	var s = CW._town(seed, true)
	var e = s.colony.econ
	e.firms.grace_h = -1000000      # past the charter's grace: nobody grows just for having too many people
	for row in _works(s.colony):
		var fid: int = row[1]
		var g: int = e.firms.s_g[e.firms.kind[fid]]
		if g < 0 or int(e.firms.proj[fid]) >= 0 or int(e.firms.level[fid]) != 1:
			continue
		e.firms.age_d[fid] = 30
		e.firms.util_ema[fid] = DE.BP
		e.firms.profit_ema[fid] = 1000
		return [s, fid, g]
	return [s, -1, -1]

## Run the scan as the quarter does and say whether firm fid is among its candidates.
static func _scanned(e, fid: int) -> bool:
	e.entry._left = PackedInt64Array()
	e.entry._left.resize(DE.SECTORS.size())
	e.entry._left.fill(1000)
	e.entry._prod_n = PackedInt64Array()
	e.entry._prod_n.resize(DE.SECTORS.size())
	e.entry._pool = 0
	e.entry._exp_scan(e)
	for i in range(0, e.entry._cand.size(), 2):
		if int(e.entry._cand[i]) == fid:
			return true
	return false

func test_firm_grow_subsidy_counts_in_the_return(t) -> void:
	var s = _ready_firm(43)[0]
	var e = s.colony.econ
	var fm = e.firms
	# Every company, at prices from its cost up to half as much again: the subsidy only ever turns "low return" into
	# "worth it", and for some company at some price it does.
	var seen := 0
	var turned := 0
	for row in _works(s.colony):
		var fid: int = row[1]
		var g: int = fm.s_g[fm.kind[fid]]
		if g < 0 or int(fm.proj[fid]) >= 0 or int(fm.level[fid]) != 1:
			continue
		seen += 1
		fm.dir_kind[fid] = 0
		fm.age_d[fid] = 30
		fm.util_ema[fid] = DE.BP
		fm.profit_ema[fid] = 1000
		e.market.short_bp[g] = 5000
		if e.ledger.bal(DE.ACC_FIRM + fid) < 20000000:
			e.ledger.transfer(DE.ACC_GOV, DE.ACC_FIRM + fid, 20000000, DE.Tag.SUBSIDY, DE.Cause.POLICY)
		var was: int = e.market.prices[g]
		for k in 11:
			e.market.prices[g] = int(fm.vc_unit[fid]) * (20 + k) / 20
			e.gov.subsidy[g] = 0
			var in0 := _scanned(e, fid)
			var w0: String = e.entry.why_not(e, fid)
			t.check(k > 0 or (not in0 and w0 == "low_return"), "%s at cost, no subsidy: no upgrade, '%s'" % [row[0].kind, w0])
			e.gov.subsidy[g] = DE.SUBSIDY_MAX_BP
			var in1 := _scanned(e, fid)
			var w1: String = e.entry.why_not(e, fid)
			t.check(in1 or not in0, "%s: a subsidy never stops an upgrade" % row[0].kind)
			t.check(w0 == "low_return" or w1 != "low_return", "%s: a subsidy never lowers the return" % row[0].kind)
			if w0 == "low_return" and w1 != "low_return":
				turned += 1
		e.market.prices[g] = was
		e.gov.subsidy[g] = 0
	print("  firm-grow: %d companies, the top subsidy made the upgrade worth it %d times" % [seen, turned])
	t.check(seen > 0 and turned > 0, "the subsidy makes some upgrade worth it: %d of %d companies" % [turned, seen])
	var g0 := 0
	t.check(e.entry._subs(e)[g0] == 0, "0 bp adds nothing")
	e.gov.subsidy[g0] = DE.SUBSIDY_MAX_BP
	e.gov.arrears_on = 1
	t.check(e.entry._subs(e)[g0] == 0, "a town that has stopped paying subsidies is not counted on")
	e.gov.arrears_on = 0

# --- What holds it back, in words ---------------------------------------------------------------------------------------

func test_firm_grow_the_reason_is_the_rule(t) -> void:
	var s = CW._town(43, true)
	var e = s.colony.econ
	for i in H * 4:
		e.hour(s)
	for f in e.firms.n:                 # some busy and earning, some past the grace
		if f % 3 == 0:
			e.firms.util_ema[f] = DE.BP
			e.firms.profit_ema[f] = 1000
			e.firms.age_d[f] = 30
	_scanned(e, -1)
	var cand := {}
	for i in range(0, e.entry._cand.size(), 2):
		cand[int(e.entry._cand[i])] = true
	var n := 0
	var h0: int = e.state_hash()
	for f in e.firms.n:
		if e.firms.status[f] == DE.FS_ACTIVE:
			var w: String = e.entry.why_not(e, f)
			t.check((w == "") == cand.has(f), "firm %d: '%s', candidate %s" % [f, w, cand.has(f)])
			n += 1
	t.check(n > 10 and e.state_hash() == h0, "%d companies asked, nothing changed" % n)

func test_firm_grow_help_words(t) -> void:
	var L := LG.LEVER_SUBSIDY
	t.check(LG.help_text(LG.help_mask("sawmill", [["busy", 15], ["far", 4], ["road", 10]]), "planks")
		== "A shortage of planks, a subsidy or a more central lot would help", "busy and far out")
	t.check(LG.help_text(LG.help_mask("sawmill", [["idle", 0], ["centre", 16], ["no_road", 0], ["subsidy", L]]), "planks")
		== "More workers, a shortage of planks or a road next to it would help", "idle, no road, the top subsidy")
	t.check(LG.help_mask("sawmill", [["short_output", 30], ["centre", 16], ["road", 10], ["subsidy", L]]) == 0, "nothing left to give")
	t.check(LG.help_mask("sawmill", []) == 0 and LG.help_text(0) == "", "no parts, no words")
	t.check(LG.help_text(LG.help_mask("house", [["roomy", 0], ["far", 9]])) == "A more central lot or fuller homes would help", "homes")
	var r: Array = EL.new()._new_econ(8, 2000)
	var e = r[0]
	var s0: int = e.news.seq()
	e.news.log(DE.NewsKind.FIRM_EXPAND, 0, DE.Cause.LOW_LAND_VALUE, LG.HELP_SHORTAGE | LG.HELP_SUBSIDY, 2, 2)
	e.news.log(DE.NewsKind.FIRM_EXPAND, 0, DE.Cause.LOW_LAND_VALUE, 0, 2, 2)
	var got: Array = e.news.since(s0)
	t.check(String(got[0].text).ends_with(" cannot grow past level 2: its land value is too low. A shortage of what it makes or a subsidy would help."),
		"the news says what helps: %s" % got[0].text)
	t.check(String(got[1].text).ends_with(" cannot grow past level 2: low land value."), "an old story keeps its words: %s" % got[1].text)

func test_firm_grow_panel_says_why(t) -> void:
	var P = load("res://ui/levels_panel.gd")
	var r := _ready_firm(43)
	var c = r[0].colony
	var e = c.econ
	var fid: int = r[1]
	var b = null
	for row in _works(c):
		if int(row[1]) == fid:
			b = row[0]
	t.check(b != null, "its building")
	if b == null:
		return
	var d := {"score": 20, "need": 30, "block": "", "parts": [["busy", 15], ["far", 4]]}
	e.firms.util_ema[fid] = 4000
	t.check(P.company_wait(c, b, d) == "it is not busy enough. It uses 40% of what it could make and needs 80%", "unused: %s" % P.company_wait(c, b, d))
	e.firms.util_ema[fid] = DE.BP
	e.firms.profit_ema[fid] = -5
	t.check(P.company_wait(c, b, d).begins_with("it makes no profit. A shortage of "), "no profit: %s" % P.company_wait(c, b, d))
	t.check(P.company_wait(c, b, d).ends_with(" or a subsidy would help"), "and what helps")
	# Most companies stand in a building a family owns: the panel shows the line there too.
	var said := "Held back: " + String(P.company_wait(c, b, LG.desirability(c, b)))
	t.check(int(b.get("own", 0)) > 0 and P.state(c, b).lines.has(said), "the family's panel has '%s': %s" % [said, str(P.state(c, b).lines)])

## Each company's line names its own good, whatever its building's kind says: a mine's kind does not say which ore.
func test_firm_grow_panel_names_the_right_good(t) -> void:
	var P = load("res://ui/levels_panel.gd")
	var r := _ready_firm(43)
	var c = r[0].colony
	var e = c.econ
	var fid: int = r[1]
	var fm = e.firms
	var b = null
	for row in _works(c):
		if int(row[1]) == fid:
			b = row[0]
	t.check(b != null, "its building")
	if b == null:
		return
	# [the company's sector, its building's kind, what it makes]
	for x in [["mine", "mine", "iron ore"], ["coal_mine", "mine", "coal"], ["quarry", "quarry", "stone"],
			["woodcutter", "woodcutter", "logs"], ["farm", "farm", "wheat"], ["housing", "house", ""]]:
		var si: int = DE.sector(x[0])
		var g: int = fm.s_g[si]
		fm.kind[fid] = si
		b.kind = x[1]
		b.erase("lv")
		var good: String = x[2]
		var hint := "" if good == "" else ". A shortage of %s or a subsidy would help" % good
		fm.profit_ema[fid] = -5
		var d := {"score": 20, "need": 30, "block": "", "parts": [["roomy", 0] if good == "" else ["busy", 15], ["far", 4]]}
		var w: String = P.company_wait(c, b, d)
		t.check(w == "it makes no profit" + hint, "%s, no profit: %s" % [x[0], w])
		w = P.company_wait(c, b, {"score": 50, "need": 30, "block": "", "parts": [["short_output", 30]]})
		t.check(w == "it makes no profit" + ("" if good == "" else ". A subsidy would help"), "%s, no profit and short already: %s" % [x[0], w])
		fm.profit_ema[fid] = 1000
		e.market.short_bp[g] = 0
		fm.vc_unit[fid] = e.market.prices[g] * 2
		w = P.company_wait(c, b, d)
		t.check(w == ("the town has enough homes for the people here" if good == "" else "the town has enough " + good + hint),
			"%s, no demand: %s" % [x[0], w])
		var m: int = LG.help_mask(x[1], d.parts)
		var both: int = LG.HELP_SHORTAGE | LG.HELP_SUBSIDY
		t.check(m & both == (0 if x[0] == "housing" else both) and m & LG.HELP_CENTRE != 0, "%s, land value: mask %d" % [x[0], m])
		if x[0] == "housing":
			continue
		# The score moves with that good and with no other one.
		e.market.short_bp.fill(DE.BP)
		e.gov.subsidy.fill(DE.SUBSIDY_MAX_BP)
		e.market.short_bp[g] = 0
		e.gov.subsidy[g] = 0
		var pts := str(LG.desirability(c, b).parts)
		t.check(not pts.contains("short_output") and not pts.contains("subsidy"), "%s, only other goods short: %s" % [x[0], pts])
		e.market.short_bp.fill(0)
		e.gov.subsidy.fill(0)
		e.market.short_bp[g] = DE.BP
		e.gov.subsidy[g] = DE.SUBSIDY_MAX_BP
		pts = str(LG.desirability(c, b).parts)
		t.check(pts.contains("short_output") and pts.contains("subsidy"), "%s, %s short: %s" % [x[0], good, pts])
		e.market.short_bp.fill(0)
		e.gov.subsidy.fill(0)

class Ground extends "res://tests/test_tower_district.gd".Town:
	var wheat := false
	func grows_wheat() -> bool:
		return wheat

## A building without a company is scored by the ground it stands on: a mine by its own ore, a farm by its crop.
func test_firm_grow_the_ground_names_the_good(t) -> void:
	var c := Ground.new()
	c.econ = EL.new()._new_econ()[0]
	c.econ.bind(c)
	c.cit.land.place = 20
	var td = load("res://tests/test_tower_district.gd").new()
	var farm: Dictionary = td._building("farm", 1)
	# [building, the good that counts, the farm grows wheat]
	for x in [[_mine(LG.Defs.Res.IRON_ORE), "iron_ore", false], [_mine(LG.Defs.Res.COAL), "coal", false],
			[farm, "food", false], [farm, "wheat", true]]:
		c.wheat = x[2]
		c.econ.market.short_bp.fill(0)
		var s0: int = LG.desirability(c, x[0]).score
		c.econ.market.short_bp.fill(DE.BP)
		c.econ.market.short_bp[DE.good(x[1])] = 0
		var other: int = LG.desirability(c, x[0]).score
		c.econ.market.short_bp.fill(0)
		c.econ.market.short_bp[DE.good(x[1])] = DE.BP
		var own: int = LG.desirability(c, x[0]).score
		t.check(other == s0 and own == s0 + LG.DEMAND_HIGH, "%s: %d, logs and the rest short %d, %s short %d" % [x[0].kind, s0, other, x[1], own])
	# No ore under it, or nothing built yet: no good, so no shortage counts. Research makes none either.
	c.econ.market.short_bp.fill(DE.BP)
	for b in [_mine(-1), td._building("research_hut", 1)]:
		t.check(not str(LG.desirability(c, b).parts).contains("short_output"), "%s: %s" % [b.kind, LG.desirability(c, b).parts])
	t.check(not str(LG.lot_desirability(c, 10, 10, "mine", 2).parts).contains("short_output"), "an empty mine lot")

static func _mine(ore: int) -> Dictionary:
	return {"kind": "mine", "lv": 1, "x": 10, "y": 10, "w": 3, "h": 3, "done": true, "dep": 1, "ore": ore}

# --- Two upgrades of one building ---------------------------------------------------------------------------------------

## A working company in a building the state may upgrade: [sim, fid, building].
static func _state_firm(seed: int) -> Array:
	var r := _ready_firm(seed)
	var c = r[0].colony
	for row in _works(c):
		if int(row[1]) == int(r[1]):
			var b: Dictionary = row[0]
			b.own = 0
			b.eo = DE.ACC_FIRM + int(r[1])
			return [r[0], int(r[1]), b]
	return [r[0], -1, null]

## While its company makes a building bigger nobody else may start a second upgrade there.
func test_firm_grow_no_second_upgrade_by_the_state(t) -> void:
	var r := _state_firm(43)
	var c = r[0].colony
	var b = r[2]
	t.check(b != null, "a company's building")
	if b == null:
		return
	c.instant_build = false
	t.check(LG.Levels.can_upgrade(c, b, 2) == "", "the state may upgrade it: '%s'" % LG.Levels.can_upgrade(c, b, 2))
	c.econ_upgrade_begin(c.econ.firms.site(r[1]), DE.ACC_FIRM + int(r[1]), 2)
	t.check(int(b.get("eup", 0)) == 2, "its company grows it")
	t.check(LG.Levels.can_upgrade(c, b, 2) == "its company is already making it bigger", "refused: '%s'" % LG.Levels.can_upgrade(c, b, 2))
	t.check(LG.Levels.apply_upgrade(c, {"id": int(b.id), "to": 2, "by": 0}) != "" and not b.has("up"), "the command does nothing")
	c.econ_upgrade_end(c.econ.firms.site(r[1]), false)
	t.check(LG.Levels.can_upgrade(c, b, 2) == "", "and may again once the company stopped")

## The state's upgrade began after the company was picked to grow: the company waits.
func test_firm_grow_no_second_upgrade_by_the_company(t) -> void:
	for busy in [false, true]:
		var r := _state_firm(43)
		var e = r[0].colony.econ
		var fid: int = r[1]
		t.check(r[2] != null, "a company's building")
		if r[2] == null:
			return
		r[0].colony.instant_build = false
		EL.new()._fund(e, fid, e.construction.expansion_cost(String(r[2].kind), 1, 2) * 3 + e.firms.reserve(fid))
		e.entry._left = PackedInt64Array()
		e.entry._left.resize(DE.SECTORS.size())
		e.entry._cand = PackedInt64Array([fid, e.firms.serial_of(fid)])
		e.entry._ci = 0
		e.entry._done = 0
		if busy:
			var why: String = LG.Levels.apply_upgrade(r[0].colony, {"id": int(r[2].id), "to": 2, "by": 0})
			t.check(why == "", "the state's upgrade starts: '%s'" % why)
		e.sim = r[0]          # as in a step: the economy reaches the town's buildings
		e.entry._exp_run(e)
		e.sim = null
		t.check((int(e.firms.proj[fid]) < 0) == busy and r[2].has("eup") != busy,
			"%s: project %d" % ["the state builds, the company waits" if busy else "else it starts", int(e.firms.proj[fid])])

## A company in a building that is already bigger (its family's upgrade ended after the charter) takes that level for
## free: nothing is built and nothing is paid. The level after it is a real upgrade again.
func test_firm_grow_a_level_already_built_is_free(t) -> void:
	var r := _state_firm(43)
	t.check(r[2] != null, "a company's building")
	if r[2] == null:
		return
	var e = r[0].colony.econ
	var fid: int = r[1]
	var acct: int = DE.ACC_FIRM + fid
	r[0].colony.instant_build = false
	r[2].lv = 2
	EL.new()._fund(e, fid, e.construction.expansion_cost(String(r[2].kind), 2, 3) * 3 + e.firms.reserve(fid))
	var cash: int = e.ledger.bal(acct)
	for to in [2, 3]:
		e.entry._left = PackedInt64Array()
		e.entry._left.resize(DE.SECTORS.size())
		e.entry._cand = PackedInt64Array([fid, e.firms.serial_of(fid)])
		e.entry._ci = 0
		e.entry._done = 0
		e.sim = r[0]          # as in a step: the economy reaches the town's buildings
		e.entry._exp_run(e)
		e.sim = null
		t.check(int(e.firms.level[fid]) == 2 and (int(e.firms.proj[fid]) >= 0) == (to == 3), "step to %d: level %d, project %d" % [to, int(e.firms.level[fid]), int(e.firms.proj[fid])])
		if to == 2:
			t.check(e.ledger.bal(acct) == cash and not r[2].has("eup"), "nothing paid, nothing built")

## An older, lower upgrade of the company that ends late (both ran in a save from before) takes nothing away.
func test_firm_grow_late_end_never_lowers(t) -> void:
	var r := _state_firm(43)
	var c = r[0].colony
	var b = r[2]
	t.check(b != null, "a company's building")
	if b == null:
		return
	var fm = c.econ.firms
	var fid: int = r[1]
	b.lv = 3
	b.eup = 2
	c.econ_upgrade_end(fm.site(fid), true)
	t.check(LG.Levels.lv(b) == 3 and not b.has("eup"), "the building stays at level 3: %d" % LG.Levels.lv(b))
	fm.level[fid] = 3
	fm.start_project(fid, 777, 2, DE.Cause.DEMAND_UP, 0)
	fm.on_project_done(fid, 777)
	t.check(int(fm.level[fid]) == 3 and int(fm.proj[fid]) < 0, "and so does its company: %d" % int(fm.level[fid]))
	fm.start_project(fid, 778, 4, DE.Cause.DEMAND_UP, 0)
	fm.on_project_done(fid, 778)
	t.check(int(fm.level[fid]) == 4, "a real step up still counts: %d" % int(fm.level[fid]))

## The state pays for a company's bigger building: the company works at that level too, also after a save half way.
func test_firm_grow_state_paid_level_is_the_companys(t) -> void:
	var a := _state_firm(43)
	var z := _state_firm(43)
	t.check(a[2] != null and z[2] != null, "a company's building")
	if a[2] == null or z[2] == null:
		return
	var fid: int = a[1]
	for x in [a, z]:
		x[0].colony.instant_build = false
		var why: String = LG.Levels.apply_upgrade(x[0].colony, {"id": int(x[2].id), "to": 2, "by": 0})
		t.check(why == "", "the state's upgrade starts: '%s'" % why)
		t.check(int(x[0].colony.econ.firms.level[fid]) == 1, "level 1 until it is done")
	var s2 = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(z[0], 1), s2)
	t.check(err == "", "a save half way loads: '%s'" % err)
	if err != "":
		return
	t.check(s2.state_hash() == a[0].state_hash(), "the same hash after it")
	for s in [a[0], s2]:
		var b = s.colony.building(int(a[2].id))
		var jobs: int = s.colony.econ.firms.jobs_at(int(s.colony.econ.firms.kind[fid]), 1)
		LG.Levels.finish_upgrade(s.colony, b)
		var fm = s.colony.econ.firms
		t.check(LG.Levels.lv(b) == 2 and int(fm.level[fid]) == 2, "building level %d, its company %d" % [LG.Levels.lv(b), int(fm.level[fid])])
		t.check(fm.jobs_at(int(fm.kind[fid]), int(fm.level[fid])) > jobs, "with more posts than before")
	for i in 200:
		a[0].step()
		s2.step()
	t.check(s2.state_hash() == a[0].state_hash(), "and 200 ticks on")
