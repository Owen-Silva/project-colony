extends RefCounted
## Lane firm-grow: companies grow after the charter. A company is busy by its own posts, not by the people shown on
## the map, and the panel and the news say what holds it back.

const DE = preload("res://sim/econ/defs_econ.gd")
const LG = preload("res://sim/levels_growth.gd")
const CW = preload("res://tests/test_crew_wage.gd")
const EL = preload("res://tests/test_econ_levels.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const H := DE.HOURS_PER_DAY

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

# --- Save and copies ---------------------------------------------------------------------------------------------------

func test_firm_grow_save_and_copies(t) -> void:
	var a: Array = EL.new()._expanding(12)
	var b: Array = EL.new()._expanding(12)
	for i in 3 * H + 5:
		a[0].hour(a[1])
		b[0].hour(b[1])
	t.check(a[0].firms.proj[int(a[2])] >= 0, "in the middle of an upgrade")
	t.check(a[0].state_hash() == b[0].state_hash(), "two copies, one hash")
	b[0] = EL.new()._reload(b[0])
	t.check(a[0].state_hash() == b[0].state_hash(), "a save in the middle: the same hash")
	for i in 4 * H:
		a[0].hour(a[1])
		b[0].hour(b[1])
	t.check(a[0].state_hash() == b[0].state_hash(), "and 4 days on (%d / %d)" % [a[0].state_hash(), b[0].state_hash()])
	t.check(b[0].check_invariants().is_empty(), "invariants: %s" % str(b[0].check_invariants()))

# --- What holds it back, in words ---------------------------------------------------------------------------------------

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
	e.sim = s                           # as in a step: the scan looks at the lots
	_scanned(e, -1)
	e.sim = null                        # and between ticks, as a panel asks
	e.entry._st = 4                     # (0 when it picked nobody: the quarter's sums are asked here all the same)
	var cand := {}
	for i in range(0, e.entry._cand.size(), 2):
		cand[int(e.entry._cand[i])] = true
	var n := 0
	var h0: int = e.state_hash()
	for f in e.firms.n:
		if e.firms.status[f] == DE.FS_ACTIVE:
			var w: String = e.entry.why_not(e, f, s.colony)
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
	e.entry._left.resize(DE.SECTORS.size())        # in the middle of a quarter's work, so "low return" is asked too
	e.entry._prod_n.resize(DE.SECTORS.size())
	e.entry._left.fill(0)
	e.entry._prod_n.fill(1)
	e.entry._st = 4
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
		t.check(w == ("the town has enough homes for the people here" if good == "" else "the town has enough " + good + ". A shortage of %s would help" % good),
			"%s, no demand: %s" % [x[0], w])
		# A subsidy is not in what an owner expects a bigger building to earn: the words do not promise it there.
		e.market.short_bp[g] = 5000
		w = P.company_wait(c, b, d)
		if good != "":
			t.check(w == "a bigger building would not earn enough. A shortage of %s would help" % good, "%s, low return: %s" % [x[0], w])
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

## The way a building can still have the state's upgrade and a company at once (the state starts none where a company is,
## Levels.COMPANY_OWNS): its company left, the state (state = true) orders level 2 of the empty building, and a new company
## moves in before that is done. The real calls. "" or what went wrong.
static func _moves_in(c, fid: int, b: Dictionary, state: bool) -> String:
	var site: int = c.econ.firms.site(fid)
	c.econ_abandon(site, 0)
	if not b.has("ab"):
		return "it did not empty"
	if state:
		var why: String = LG.Levels.apply_upgrade(c, {"id": int(b.id), "to": 2, "by": 0})
		if why != "":
			return why
	if c.econ_place(String(b.kind), site, DE.ACC_FIRM + fid, 1) != int(b.id) or b.has("ab") or int(b.eo) != DE.ACC_FIRM + fid:
		return "the company did not move in"
	return "" if b.has("up") == state else "the state's upgrade: %s" % b.has("up")

## The state may not raise a company's building, and the reason is the right one before, during and after the company's
## own work, and while an older upgrade of the state still runs.
func test_firm_grow_no_second_upgrade_by_the_state(t) -> void:
	var r := _state_firm(43)
	var c = r[0].colony
	var b = r[2]
	t.check(b != null, "a company's building")
	if b == null:
		return
	c.instant_build = false
	_state_refused(t, c, b, LG.Levels.COMPANY_OWNS, "before")
	c.econ_upgrade_begin(c.econ.firms.site(r[1]), DE.ACC_FIRM + int(r[1]), 2)
	t.check(int(b.get("eup", 0)) == 2, "its company grows it")
	_state_refused(t, c, b, "its company is already making it bigger", "during")
	t.check(int(b.get("eup", 0)) == 2, "the company's work goes on")
	c.econ_upgrade_end(c.econ.firms.site(r[1]), false)
	_state_refused(t, c, b, LG.Levels.COMPANY_OWNS, "after")
	var why := _moves_in(c, int(r[1]), b, true)
	t.check(why == "", "a company moves in while the state builds: '%s'" % why)
	_state_refused(t, c, b, "already upgrading", "while the state's own runs")

static func _state_refused(t, c, b: Dictionary, want: String, when: String) -> void:
	var was := str(b)
	var got: String = LG.Levels.can_upgrade(c, b, 2)
	t.check(got == want, "%s: refused with '%s', want '%s'" % [when, got, want])
	got = LG.Levels.apply_upgrade(c, {"id": int(b.id), "to": 2, "by": 0})
	t.check(got == want and str(b) == was, "%s: the command does nothing: '%s'" % [when, got])

## The state's upgrade of the building still runs when its company's turn to grow comes: the company waits.
func test_firm_grow_no_second_upgrade_by_the_company(t) -> void:
	for busy in [false, true]:
		var r := _growing_firm(43)
		var e = r[0].colony.econ
		var fid: int = r[1]
		t.check(r[2] != null, "a company's building")
		if r[2] == null:
			return
		r[2].own = 0
		r[2].eo = DE.ACC_FIRM + fid
		e.entry._left = PackedInt64Array()
		e.entry._left.resize(DE.SECTORS.size())
		e.entry._cand = PackedInt64Array([fid, e.firms.serial_of(fid)])
		e.entry._ci = 0
		e.entry._done = 0
		var why := _moves_in(r[0].colony, fid, r[2], busy)
		t.check(why == "", "the company moves in: '%s'" % why)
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
		var open: bool = e.entry._grow_gate(e, fid, e.firms.kind[fid], int(e.firms.level[fid])) == 0
		e.entry._exp_run(e)
		e.sim = null
		t.check(int(e.firms.level[fid]) == 2 and (int(e.firms.proj[fid]) >= 0) == (to == 3 and open), "step to %d: level %d, project %d" % [to, int(e.firms.level[fid]), int(e.firms.proj[fid])])
		if to == 2:
			t.check(e.ledger.bal(acct) == cash and not r[2].has("eup"), "nothing paid, nothing built")

## A save from before: the state's upgrade reached the building's top level, its company stayed one lower. The quarter's
## scan brings the company up, free. In somebody else's building it stays where it is.
func test_firm_grow_catches_up_with_its_building(t) -> void:
	var r := _state_firm(43)
	t.check(r[2] != null, "a company's building")
	if r[2] == null:
		return
	var e = r[0].colony.econ
	var fm = e.firms
	var fid: int = r[1]
	var si: int = fm.kind[fid]
	var b: Dictionary = r[2]
	var top: int = mini(LG.Levels.max_level(String(b.kind)), fm.s_lvmax[si])
	t.check(top > 1, "it has a level above 1: %d" % top)
	e.sim = r[0]          # as in a step: the economy reaches the town's buildings
	_scanned(e, fid)      # whoever else is behind goes first
	b.lv = top
	fm.level[fid] = top - 1
	b.eo = DE.ACC_FIRM + fid + 1
	_scanned(e, fid)
	t.check(int(fm.level[fid]) == top - 1, "not its building: level %d" % int(fm.level[fid]))
	b.eo = DE.ACC_FIRM + fid
	var cash: int = e.ledger.bal(DE.ACC_FIRM + fid)
	var picked := _scanned(e, fid)
	t.check(int(fm.level[fid]) == top, "level %d of %d" % [int(fm.level[fid]), top])
	t.check(e.ledger.bal(DE.ACC_FIRM + fid) == cash and int(fm.proj[fid]) < 0 and not b.has("eup") and not picked, "nothing paid, nothing built")
	var room: int = 1000 - (fm.cap_units(si, top) - fm.cap_units(si, top - 1))
	t.check(int(e.entry._left[si]) == room, "its new output counts in the sector: %d, want %d" % [int(e.entry._left[si]), room])
	e.sim = null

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

## The state's upgrade ends with a company in the building: the company works at that level too, also after a save half
## way.
func test_firm_grow_state_paid_level_is_the_companys(t) -> void:
	var a := _state_firm(43)
	var z := _state_firm(43)
	t.check(a[2] != null and z[2] != null, "a company's building")
	if a[2] == null or z[2] == null:
		return
	var fid: int = a[1]
	for x in [a, z]:
		x[0].colony.instant_build = false
		var why := _moves_in(x[0].colony, fid, x[2], true)
		t.check(why == "", "a company moves in while the state builds: '%s'" % why)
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

## A family's own step, begun before the charter, ends when its workplace is a company's: the company goes to that level
## too, at once and not only at the next quarter.
func test_firm_grow_family_paid_level_is_the_companys(t) -> void:
	var r := _ready_firm(43)
	var c = r[0].colony
	var fm = c.econ.firms
	var fid: int = r[1]
	var b = null
	for row in _works(c):
		if int(row[1]) == fid:
			b = row[0]
	t.check(b != null and int(b.get("own", 0)) > 0 and not b.has("eo"), "a family's workplace that is a company's now")
	if b == null:
		return
	c.instant_build = false
	b.up = 2                          # as Levels.apply_upgrade leaves it when the family pays
	b.up_by = int(b.own)
	b.up_dl = LG.Defs.zeros()
	b.up_inc = LG.Defs.zeros()
	b.up_prog = 0
	if not c._upg.has(int(b.id)):
		c._upg.append(int(b.id))
	t.check(LG.Levels.lv(b) == 1 and int(fm.level[fid]) == 1, "level 1 while it is built")
	LG.Levels.finish_upgrade(c, b)
	t.check(not b.has("up") and LG.Levels.lv(b) == 2, "the building is level %d" % LG.Levels.lv(b))
	t.check(int(fm.level[fid]) == 2, "and so is its company: %d" % int(fm.level[fid]))

## A charter company on the posts it kept from before building levels counts a losing quarter as any company within its
## posts does; with more people than those it does not.
func test_firm_grow_kept_posts_count_their_losses(t) -> void:
	var r := _ready_firm(43)
	var e = r[0].colony.econ
	var fm = e.firms
	var fid: int = r[1]
	t.check(fid >= 0, "a charter company")
	if fid < 0:
		return
	var si: int = fm.kind[fid]
	var w: int = fm.jobs_at(si, fm.level[fid]) + 20
	fm.grace_h = 0
	fm.grace[fid] = [fm.serial_of(fid), -1]
	fm.prof_q[fid * 4 + fm.q_head] = -1000
	fm.loss_q[fid] = 0
	_staffed(fm, fid, w)
	fm.kept.erase(fid)
	fm._review(e, fid, si, r[2], DE.ACC_FIRM + fid)
	t.check(int(fm.loss_q[fid]) == 0, "more people than posts: the quarter does not count (%d)" % int(fm.loss_q[fid]))
	fm.kept[fid] = [fm.serial_of(fid), w]
	t.check(fm.posts(fid) == w, "it kept %d posts" % fm.posts(fid))
	fm._review(e, fid, si, r[2], DE.ACC_FIRM + fid)
	t.check(int(fm.loss_q[fid]) == 1, "on its kept posts: the losing quarter counts (%d)" % int(fm.loss_q[fid]))

# --- firm-grow-2: the lot, the start hour, the panel's answer ----------------------------------------------------------

const FOREIGN := 987654              # a building id nobody has

## A company in a level 1 building that needs a bigger lot for level 2, has the room and passes every rule:
## [sim, fid, building].
static func _growing_firm(seed: int) -> Array:
	var s = CW._town(seed, true)
	var c = s.colony
	var e = c.econ
	var fm = e.firms
	fm.grace_h = -1000000
	c.instant_build = false
	e.entry._left = PackedInt64Array()      # no quarter's sums: what a bigger building earns is not asked here
	for row in _works(c):
		var b: Dictionary = row[0]
		var fid: int = row[1]
		var g: int = fm.s_g[fm.kind[fid]]
		if g < 0 or int(fm.proj[fid]) >= 0 or int(fm.level[fid]) != 1 or LG.Levels.lv(b) != 1:
			continue
		if LG.Levels.size(String(b.kind), 2) == Vector2i(int(b.w), int(b.h)) or LG.Levels.grow_anchor(c, b, 2).x < 0:
			continue
		fm.age_d[fid] = 30
		fm.util_ema[fid] = DE.BP
		fm.profit_ema[fid] = 1000
		_staffed(fm, fid, fm.jobs_at(fm.kind[fid], 1))
		e.market.short_bp[g] = DE.BP
		var d: Dictionary = LG.desirability(c, b)
		if String(d.block) != "" or int(d.score) < int(d.need):
			continue
		EL.new()._fund(e, fid, e.construction.expansion_cost(String(DE.SECTORS[fm.kind[fid]].kind), 1, 2) * 3 + fm.reserve(fid))
		return [s, fid, b]
	return [s, -1, null]

## Build up (or clear again) every free tile round b.
static func _box(c, b: Dictionary, on: bool) -> void:
	for y in range(int(b.y) - 1, int(b.y) + int(b.h) + 1):
		for x in range(int(b.x) - 1, int(b.x) + int(b.w) + 1):
			var k := LG.Defs.tkey(x, y)
			if on and not c.world.blocked.has(k):
				c.world.blocked[k] = FOREIGN
			elif not on and int(c.world.blocked.get(k, 0)) == FOREIGN:
				c.world.blocked.erase(k)

## The scan picked firm fid; its start hour comes.
static func _start_hour(s, fid: int) -> void:
	var e = s.colony.econ
	e.entry._left = PackedInt64Array()
	e.entry._left.resize(DE.SECTORS.size())
	e.entry._cand = PackedInt64Array([fid, e.firms.serial_of(fid)])
	e.entry._ci = 0
	e.entry._done = 0
	e.sim = s          # as in a step: the economy reaches the town's buildings
	e.entry._exp_run(e)
	e.sim = null
	e.entry._left = PackedInt64Array()

## A building with no room for the bigger lot: its company pays nothing and starts nothing, and the panel says why.
func test_firm_grow_no_room_nothing_paid(t) -> void:
	var P = load("res://ui/levels_panel.gd")
	var r := _growing_firm(43)
	t.check(r[2] != null, "a company that may grow")
	if r[2] == null:
		return
	var s = r[0]
	var e = s.colony.econ
	var fid: int = r[1]
	var cash: int = e.ledger.bal(DE.ACC_FIRM + fid)
	var jobs: int = e.construction.projects.size()
	_box(s.colony, r[2], true)
	var why: String = e.entry.why_not(e, fid, s.colony)
	var line: String = P.company_wait(s.colony, r[2], LG.desirability(s.colony, r[2]))
	t.check(why == "no_room", "the rule: '%s'" % why)
	t.check(line == "there is no room around it for a bigger building", "the panel: '%s'" % line)
	_start_hour(s, fid)
	t.check(int(e.firms.proj[fid]) < 0 and not r[2].has("eup"), "nothing starts: project %d" % int(e.firms.proj[fid]))
	t.check(e.ledger.bal(DE.ACC_FIRM + fid) == cash and e.construction.projects.size() == jobs, "nothing is paid or borrowed")
	_box(s.colony, r[2], false)
	_start_hour(s, fid)
	t.check(int(e.firms.proj[fid]) >= 0 and int(r[2].get("eup", 0)) == 2, "with room it starts: project %d" % int(e.firms.proj[fid]))

## The room went while the company was building: the building stays, so its company stays at its level too.
func test_firm_grow_room_lost_half_way(t) -> void:
	var r := _growing_firm(43)
	t.check(r[2] != null, "a company that may grow")
	if r[2] == null:
		return
	var s = r[0]
	var b: Dictionary = r[2]
	var e = s.colony.econ
	var fm = e.firms
	var fid: int = r[1]
	for room in [false, true]:
		_start_hour(s, fid)
		var pid: int = fm.proj[fid]
		t.check(pid >= 0 and int(b.get("eup", 0)) == 2, "it starts: project %d" % pid)
		if pid < 0:
			return
		var p: Dictionary = e.construction._find(pid)
		if not room:
			_box(s.colony, b, true)
		e.sim = s
		e.construction._finish(e, p, e.h)
		e.sim = null
		_box(s.colony, b, false)
		var lv := 2 if room else 1
		t.check(LG.Levels.lv(b) == lv and int(fm.level[fid]) == lv, "room %s: building level %d, company level %d" % [room, LG.Levels.lv(b), int(fm.level[fid])])
		t.check(int(fm.proj[fid]) < 0 and not b.has("eup") and fm.status[fid] == DE.FS_ACTIVE, "and it is free to try again")
		t.check(String(p.state) == ("done" if room else "cancelled"), "the job: %s" % p.state)

## The scan picked the company, then the town changed before its start hour: any rule of the gate that refuses now stops
## it before it borrows or pays, and the news says why when there is a story for it.
func test_firm_grow_the_gate_is_asked_again(t) -> void:
	for how in ["land", "burning"]:
		var r := _growing_firm(43)
		t.check(r[2] != null, "a company that may grow")
		if r[2] == null:
			return
		var s = r[0]
		var b: Dictionary = r[2]
		var e = s.colony.econ
		var fid: int = r[1]
		if how == "land":
			e.market.short_bp.fill(0)
			_staffed(e.firms, fid, 0)
			var d: Dictionary = LG.desirability(s.colony, b)
			t.check(int(d.score) < int(d.need), "its land value fell: %d of %d" % [int(d.score), int(d.need)])
		else:
			b.fire = 5
		var cash: int = e.ledger.bal(DE.ACC_FIRM + fid)
		var jobs: int = e.construction.projects.size()
		var s0: int = e.news.seq()
		_start_hour(s, fid)
		t.check(int(e.firms.proj[fid]) < 0 and not b.has("eup") and e.construction.projects.size() == jobs, "%s: nothing starts" % how)
		t.check(e.ledger.bal(DE.ACC_FIRM + fid) == cash, "%s: nothing is paid or borrowed" % how)
		var got: Array = e.news.since(s0)
		t.check(got.size() == (1 if how == "land" else 0) and (got.is_empty() or String(got[0].text).contains("its land value is too low")), "%s: the news: %s" % [how, str(got)])

## The panel asks between ticks, when the economy has no host: it still gets the lot's answer, and it changes nothing.
func test_firm_grow_panel_asks_the_lot_between_ticks(t) -> void:
	var P = load("res://ui/levels_panel.gd")
	var r := _growing_firm(43)
	t.check(r[2] != null, "a company that may grow")
	if r[2] == null:
		return
	var c = r[0].colony
	var b: Dictionary = r[2]
	var e = c.econ
	var fid: int = r[1]
	t.check(e.sim == null and P.company_wait(c, b, LG.desirability(c, b)) == "", "nothing holds it back: '%s'" % P.company_wait(c, b, LG.desirability(c, b)))
	# Half its people and no shortage: the lot is worth too little. (High margins keep "no demand" out of the way.)
	e.market.short_bp.fill(0)
	_staffed(e.firms, fid, 0)
	e.firms.vc_unit[fid] = 1
	var d: Dictionary = LG.desirability(c, b)
	t.check(int(d.score) < int(d.need), "its land value: %d of %d" % [int(d.score), int(d.need)])
	var h0 := [r[0].state_hash(), e.state_hash()]
	var line: String = P.company_wait(c, b, d)
	t.check(line.begins_with("its land value is too low."), "the panel: '%s'" % line)
	t.check(P.state(c, b).lines.has("Held back: " + line), "in its lines: %s" % str(P.state(c, b).lines))
	b.fire = 5
	t.check(e.entry.why_not(e, fid, c) == "locked", "burning: '%s'" % e.entry.why_not(e, fid, c))
	b.erase("fire")
	t.check([r[0].state_hash(), e.state_hash()] == h0, "asking changed nothing")

## A game that ran through the quarter's work and one that joined from a save after it give every company the same reason,
## in the idle weeks and in the hour before the next scan. While the work runs both have its sums and use them.
func test_firm_grow_a_joined_game_says_the_same(t) -> void:
	var r := _growing_firm(43)
	t.check(r[2] != null, "a company that may grow")
	if r[2] == null:
		return
	var e = r[0].colony.econ
	var fid: int = r[1]
	var ns: int = DE.SECTORS.size()
	e.entry._left.resize(ns)            # what the work leaves behind: no room for more, so a bigger building earns nothing
	e.entry._left.fill(0)
	e.entry._prod_n.resize(ns)
	e.entry._prod_n.fill(1)
	e.entry._cand = PackedInt64Array()
	e.firms.vc_unit[fid] = e.market.prices[e.firms.s_g[e.firms.kind[fid]]] * 2
	e.entry.hurdle = maxi(0, e.entry.hurdle)
	e.entry._st = 0
	var s2 = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(r[0], 1), s2)
	t.check(err == "", "the save loads: '%s'" % err)
	if err != "":
		return
	var e2 = s2.colony.econ
	for st in [0, 1, 4]:                # idle, the scan is due, the companies start
		e.entry._st = st
		e2.entry._st = st
		if st == 4:                     # a save in the middle of the work has its sums
			s2 = Sim.new()
			err = SaveSystem.from_json(SaveSystem.to_json(r[0], 1), s2)
			t.check(err == "", "the save in the middle loads: '%s'" % err)
			if err != "":
				return
			e2 = s2.colony.econ
			t.check(e2.entry._st == 4, "in the middle of the work")
		var a: String = e.entry.why_not(e, fid, r[0].colony)
		var b: String = e2.entry.why_not(e2, fid, s2.colony)
		t.check(a == b and (a == "low_return") == (st == 4), "stage %d: running '%s', joined '%s'" % [st, a, b])
		var same := true
		for f in e.firms.n:
			if e.firms.status[f] == DE.FS_ACTIVE and e.entry.why_not(e, f, r[0].colony) != e2.entry.why_not(e2, f, s2.colony):
				same = false
		t.check(same, "stage %d: every company the same" % st)
