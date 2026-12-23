extends RefCounted
## Lane firm-grow: companies grow after the charter. A company is busy by its own posts, not by the people shown on
## the map; while the town has no builder company its own people put its next level up; a subsidy counts in what an
## upgrade is expected to earn.

const DE = preload("res://sim/econ/defs_econ.gd")
const LG = preload("res://sim/levels_growth.gd")
const CW = preload("res://tests/test_crew_wage.gd")

## Every company building of the town whose company works: [[building, fid], ...].
static func _works(c) -> Array:
	var out: Array = []
	for row in c.econ.handover_firms():
		var b = c.building(int(row[0]))
		if b != null and b.done and c.econ.firms.status[int(row[1])] == DE.FS_ACTIVE and not LG._homes_like(String(b.kind)):
			out.append([b, int(row[1])])
	return out

static func _staffed(fm, fid: int, w: int) -> void:
	for c in DE.WORK_CLS:
		fm.workers_c[fid * DE.CLS_COUNT + c] = w if c == 0 else 0

static func _demand(c, b) -> String:
	return String(LG._demand_parts(c, String(b.kind), b)[0][0])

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
		if not b.done or LG._homes_like(String(b.kind)) or LG.Levels.family(String(b.kind)) == "homes" or int(LG.Levels.row(b).get("cap", 0)) <= 0:
			continue
		var was: int = int(b.get("workers", 0))
		var cap: int = int(LG.Levels.row(b).cap)
		b.workers = cap
		var d1: Array = LG._demand_parts(c, String(b.kind), b)
		b.workers = 0
		var d0: Array = LG._demand_parts(c, String(b.kind), b)
		b.workers = was
		if d1[0][0] == "short_output":
			continue
		t.check(d1 == [["busy", LG.DEMAND_MID]] and d0 == [["idle", 0]], "%s before the charter: the people in it, as before" % b.kind)
		seen += 1
	t.check(seen > 0, "workplaces looked at before the charter: %d" % seen)
