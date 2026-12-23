extends RefCounted
## Lane old-lvl: a world from before building levels (v0.2.11 and older: 22 goods in its market) has companies with more
## people than their level has posts now. Loaded, they go up levels until their posts seat everybody, building and lot
## with them, or keep the posts they lack (firms.kept): no layoff wave on the first day (sim/econ/old_firms.gd).
## The town is the 20-family charter town (test_citizens_charter). Its save is edited into such a world: firm levels,
## staff, the handover rows without cells and grace, and the market cut to 22 goods. The same edit with all of today's
## goods is a world of this version: it must be left alone, and it shows what the repair is for.
## Reads firms.kept by name only, so that the file also runs on a tree without the repair (and fails there).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const Levels = preload("res://sim/levels.gd")
const LevelsGrowth = preload("res://sim/levels_growth.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")
const TEL = preload("res://tests/test_econ_levels.gd")

const HOUR := 750
const DAYS := 3
const PAID := 5000             # the state pays the sitting company half its price: land worth enough for level 2
const BUSY := 100000000        # sales a day that keep every post wanted (no layoffs for want of customers)

static var _made: Dictionary = {}

## The chartered town, two hours in, with a shop company that has no building on the map. {d: save, sit: charter firm
## whose building can grow to level 2, shop: fid, hash}
static func _town() -> Dictionary:
	if not _made.is_empty():
		return _made
	var s = CitT._town(31)
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	while s.tick < 9000 or s.tick % HOUR != 5:
		s.step()
	CitT._send(s, CE.charter(s.tick))
	if not Charter.chartered(c):
		return {"why": CitT._last_event(s)}
	for i in 2 * HOUR:
		s.step()
	var e = c.econ
	var fm = e.firms
	var out := {"why": "", "sit": -1, "bid": 0, "shop": -1}
	for row in e.cit_hand.get("rows", []):
		var fid := int(row[1])
		var b = c.building(int(row[0]))
		var si := int(fm.kind[fid])
		var lk := DE.level_kind(si)
		if b == null or si < 0 or not Levels.has_levels(lk):
			continue
		var cell := Defs.tkey(int(b.x), int(b.y))
		# This far from the centre a building is worth 18 or 19 of the 30 level 2 asks. A subsidy on what it makes does it.
		var g := DE.good_of_res(LevelsGrowth._out_res(String(b.kind)))
		var paid := int(e.gov.subsidy[g]) if g >= 0 else 0
		if g >= 0 and out.sit < 0:
			e.gov.subsidy[g] = PAID
		var ds: Dictionary = c.econ_desirability(cell, lk, 2)
		var ok: bool = Levels.lv(b) == 1 and int(fm.level[fid]) == 1 and int(fm.proj[fid]) < 0 and c.econ_level_max(lk) >= 2 \
			and String(ds.block) == "" and int(ds.score) >= int(ds.need) and Levels.grow_anchor(c, b, 2).x >= 0
		print("old_firm_levels town: fid %d %s firm L%d bld L%d posts %d score %d/%d block '%s' %s" % [fid, b.kind,
			int(fm.level[fid]), Levels.lv(b), int(fm.jobs_at(si, 1)), int(ds.score), int(ds.need), String(ds.block),
			"can grow" if ok else ""])
		if ok and out.sit < 0 and String(DE.SECTORS[si].kind) != "housing":
			out.sit = fid
			out.bid = int(b.id)
		elif g >= 0 and out.sit < 0:
			e.gov.subsidy[g] = paid
	out.shop = int(fm.create("shop", -1, DE.ACC_HH + DE.Cls.OWN))
	if out.shop >= 0:
		fm.activate(out.shop, 1)
	out["d"] = JSON.parse_string(JSON.stringify(s.to_dict()))
	out["hash"] = s.state_hash()
	_made = out
	return out

## The town's save with companies `plan` (fid -> [level, staff]) as an older version left them; `goods` in its market.
static func _save(plan: Dictionary, goods: int) -> Dictionary:
	var d: Dictionary = (_town().d as Dictionary).duplicate(true)
	var ed: Dictionary = d.colony.econ
	var fd: Dictionary = ed.firms
	var rows: Array = ed.labor.rows
	var n := int(ed.labor.n)
	for fid: int in plan:
		var si := int(fd.kind[fid])
		var wts := PackedInt64Array()
		for k in DE.WORK_CLS:
			wts.append(int(DE.SECTORS[si].cls_bp[k]))
		var split := F.alloc_largest_remainder(int(plan[fid][1]), wts)
		fd.level[fid] = int(plan[fid][0])
		fd.sales_ema[fid] = BUSY
		var acct := DE.ACC_FIRM + fid
		n = maxi(n, acct + 1)
		for k in DE.WORK_CLS:
			var i := acct * DE.WORK_CLS + k
			var was := 0
			var at := -1
			for r in range(0, rows.size() - 3, 4):
				if int(rows[r]) == i:
					at = r
					was = int(rows[r + 3])
			if at < 0:
				at = rows.size()
				rows.append_array([i, 0, int(ed.labor.wage[k]), 0])
			rows[at + 1] = split[k]
			rows[at + 3] = split[k]
			fd.workers_c[fid * DE.CLS_COUNT + k] = split[k]
			fd.want_c[fid * DE.CLS_COUNT + k] = split[k]
			for key in ["pop", "lf", "emp"]:
				ed.hh[key][k] = int(ed.hh[key][k]) + split[k] - was
	ed.labor.n = n
	(ed.cit as Dictionary).erase("gh")
	for row: Array in ed.cit.rows:
		row.resize(4)
	if goods < DE.G:
		d.colony.econ = TEL.new()._to_n(ed, goods)
	return d

static func _load(d: Dictionary):
	var s = Sim.new()
	s.from_dict(JSON.parse_string(JSON.stringify(d)))
	return s

static func _staff(s, fid: int) -> int:
	return CitT._firm_workers(s.colony.econ, fid)

static func _kept(s) -> Dictionary:
	var k = s.colony.econ.firms.get("kept")
	return k if k is Dictionary else {}

## DAYS days on, with pay in the companies' tills. Returns the staff of `fids` each day.
static func _run(s, fids: Array) -> Array:
	var e = s.colony.econ
	for fid: int in fids:
		e.ledger.charter_grant(DE.ACC_FIRM + fid, 200000000, DE.Cause.CHARTER)
	var out: Array = []
	for day in DAYS:
		for i in DE.HOURS_PER_DAY * HOUR:
			s.step()
		out.append(fids.map(func(f): return _staff(s, f)))
	return out

func _ready_town(t) -> Dictionary:
	var o := _town()
	t.check(String(o.why) == "" and int(o.sit) >= 0 and int(o.shop) >= 0, "the town has a company whose building can grow and a shop: %s" % [
		str([o.get("why"), o.get("sit"), o.get("shop")])])
	return o if String(o.why) == "" and int(o.sit) >= 0 and int(o.shop) >= 0 else {}

func test_old_firms_get_the_level_that_seats_their_staff(t) -> void:
	var o := _ready_town(t)
	if o.is_empty():
		return
	var sit: int = o.sit
	var shop: int = o.shop
	var fd: Dictionary = o.d.colony.econ.firms
	var j1 := int(DE.SECTORS[int(fd.kind[sit])].jobs)
	var j2 := int(DE.SECTORS[int(fd.kind[shop])].jobs)
	# The family company: level 1 with two levels' people. The shop: the old level 2, which had four times level 1's posts.
	var plan := {sit: [1, j1 * 2], shop: [2, j2 * 4]}
	var s = _load(_save(plan, DE.G_V2))
	var c = s.colony
	var fm = c.econ.firms
	var b = c.building(int(o.bid))
	t.check(int(fm.level[sit]) == 2 and Levels.lv(b) == 2, "the family company and its building are both level 2: company %d, building %d" % [
		int(fm.level[sit]), Levels.lv(b)])
	t.check(Vector2i(int(b.w), int(b.h)) == Levels.size(String(b.kind), 2), "the building stands on level 2's lot: %dx%d" % [int(b.w), int(b.h)])
	t.check(int(fm.site(sit)) >= 0 and c.econ_building_at(int(fm.site(sit))) == b, "the company knows its building")
	t.check(int(fm.level[shop]) == 3, "the shop has the level with its posts: %d" % int(fm.level[shop]))
	for fid in [sit, shop]:
		t.check(_staff(s, fid) <= int(fm.jobs_at(fm.kind[fid], fm.level[fid])), "everybody has a post: fid %d, %d people, %d posts" % [
			fid, _staff(s, fid), int(fm.jobs_at(fm.kind[fid], fm.level[fid]))])
	t.check(not _kept(s).has(sit) and not _kept(s).has(shop), "nothing left to keep: %s" % str(_kept(s)))
	t.check(c.econ.check_invariants().is_empty(), "invariants: %s" % str(c.econ.check_invariants()))
	# Saved and loaded again: the same world, no second raise.
	var h: int = s.state_hash()
	var s2 = _load(s.to_dict())
	t.check(s2.state_hash() == h, "saved and loaded again: the same hash")
	t.check(int(s2.colony.econ.firms.level[sit]) == 2 and int(s2.colony.econ.firms.level[shop]) == 3, "no second raise")
	var days := _run(s, [sit, shop])
	print("old_firm_levels raised: %s -> %s" % [str([j1 * 2, j2 * 4]), str(days)])
	for d in DAYS:
		t.check(int(days[d][0]) >= j1 * 2 and int(days[d][1]) >= j2 * 4, "day %d: nobody was laid off: %s" % [d + 1, str(days[d])])

func test_old_firm_on_a_blocked_lot_keeps_its_staff(t) -> void:
	var o := _ready_town(t)
	if o.is_empty():
		return
	var sit: int = o.sit
	var j1 := int(DE.SECTORS[int(o.d.colony.econ.firms.kind[sit])].jobs)
	var w := j1 * 4
	# Poles all around the building: no room for a bigger lot.
	var s0 = _load(_save({sit: [2, w]}, DE.G))
	var b0 = s0.colony.building(int(o.bid))
	for y in range(int(b0.y) - 1, int(b0.y) + int(b0.h) + 1):
		for x in range(int(b0.x) - 1, int(b0.x) + int(b0.w) + 1):
			var id: int = s0.colony.place("power_pole", posmod(x, Defs.WORLD_W), y)
			if id != 0:
				s0.colony.debug_complete(id)
	t.check(Levels.grow_anchor(s0.colony, b0, 2).x < 0, "the lot is blocked")
	var d: Dictionary = JSON.parse_string(JSON.stringify(s0.to_dict()))
	d.colony.econ = TEL.new()._to_n(d.colony.econ, DE.G_V2)
	var s = _load(d)
	var fm = s.colony.econ.firms
	var b = s.colony.building(int(o.bid))
	var posts := int(fm.jobs_at(fm.kind[sit], 2))
	t.check(int(fm.level[sit]) == 2 and Levels.lv(b) == 1 and int(b.w) == int(b0.w), "level and building stay: company %d, building %d" % [
		int(fm.level[sit]), Levels.lv(b)])
	t.check(posts < w and _kept(s).has(sit) and int(_kept(s).get(sit, [0, 0])[1]) == w, "it keeps %d posts over its level's %d: %s" % [w, posts, str(_kept(s))])
	var h: int = s.state_hash()
	var s2 = _load(s.to_dict())
	t.check(s2.state_hash() == h and str(_kept(s2)) == str(_kept(s)) and int(s2.colony.econ.firms.level[sit]) == 2,
		"saved and loaded again: the same hash, posts and level")
	var days := _run(s, [sit])
	print("old_firm_levels kept: %d on %d posts -> %s, kept %s" % [w, posts, str(days), str(_kept(s))])
	for k in DAYS:
		t.check(int(days[k][0]) == w, "day %d: nobody was laid off: %d of %d" % [k + 1, int(days[k][0]), w])
	# People who leave take their post with them.
	fm.workers_c[sit * DE.CLS_COUNT] -= 1
	if fm.has_method("posts"):
		fm._keep_day(sit)
		t.check(int(fm.posts(sit)) == w - 1, "one person left: %d posts" % int(fm.posts(sit)))
		fm.workers_c[sit * DE.CLS_COUNT] = 0
		fm.workers_c[sit * DE.CLS_COUNT + 1] = 0
		fm.workers_c[sit * DE.CLS_COUNT + 2] = 0
		fm._keep_day(sit)
		t.check(int(fm.posts(sit)) == posts and not _kept(s).has(sit), "at its level's posts it is a company like any other")
	else:
		t.check(false, "firms.posts is missing")

## The save of a town where the state had the sitting company's building raised to its top level and the company was never
## told (level 1, its people as they were). `shut`: the building stands dark. `goods` in the market.
static func _raised_save(o: Dictionary, goods: int, shut: bool = false) -> Dictionary:
	var j1 := int(DE.SECTORS[int(o.d.colony.econ.firms.kind[int(o.sit)])].jobs)
	var s = _load(_save({int(o.sit): [1, j1]}, DE.G))
	var c = s.colony
	var b = c.building(int(o.bid))
	for to in range(2, Levels.max_level(String(b.kind)) + 1):
		c._econ_level(b, to)
	if shut:
		b.ab = 1
		b.abandoned = true
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	if goods < DE.G:
		d.colony.econ = TEL.new()._to_n(d.colony.econ, goods)
	return d

func test_old_firm_gets_the_level_of_its_building(t) -> void:
	var o := _ready_town(t)
	if o.is_empty():
		return
	var sit: int = o.sit
	var d := _raised_save(o, DE.G_V2)
	var s = _load(d)
	var c = s.colony
	var fm = c.econ.firms
	var b = c.building(int(o.bid))
	var top := Levels.max_level(String(b.kind))
	t.check(Levels.lv(b) == top and top > 1, "the building is at its top level: %d of %d" % [Levels.lv(b), top])
	var cell := Defs.tkey(int(b.x), int(b.y))
	t.check(String(c.econ_desirability(cell, String(b.kind), 2).block) == "locked", "the building can not grow any more")
	t.check(int(fm.level[sit]) == mini(top, int(fm.lv_max(fm.kind[sit]))), "the company has its building's level: %d" % int(fm.level[sit]))
	t.check(int(fm.site(sit)) == cell, "the company knows its building")
	t.check(_kept(s).is_empty(), "no posts to keep")
	t.check(c.econ.check_invariants().is_empty(), "invariants: %s" % str(c.econ.check_invariants()))
	var s2 = _load(s.to_dict())
	t.check(s2.state_hash() == s.state_hash() and int(s2.colony.econ.firms.level[sit]) == int(fm.level[sit]), "saved and loaded again: the same")
	# A dark building and a building of somebody else say nothing about the company.
	t.check(int(_load(_raised_save(o, DE.G_V2, true)).colony.econ.firms.level[sit]) == 1, "a closed building raises nobody")
	var other: Dictionary = d.duplicate(true)
	for row: Array in other.colony.econ.cit.rows:
		if int(row[1]) == sit:
			row[3] = int(row[3]) + 1
	t.check(int(_load(other).colony.econ.firms.level[sit]) == 1, "an earlier company's building raises nobody")
	# In a save of this version nothing changes at load: a friend who joins has what the host has.
	t.check(int(_load(_raised_save(o, DE.G)).colony.econ.firms.level[sit]) == 1, "a save of this version is left alone")

## Two players who load the same old save, and a friend who joins from the first one's snapshot, stay together.
func test_an_old_save_plays_the_same_for_everybody(t) -> void:
	var o := _ready_town(t)
	if o.is_empty():
		return
	var fd: Dictionary = o.d.colony.econ.firms
	var d := _save({int(o.sit): [1, int(DE.SECTORS[int(fd.kind[int(o.sit)])].jobs) * 2],
		int(o.shop): [2, int(DE.SECTORS[int(fd.kind[int(o.shop)])].jobs) * 40]}, DE.G_V2)
	var a = _load(d)
	var b = _load(d)
	var j = _load(a.to_dict())
	t.check(_kept(a).has(int(o.shop)) and int(a.colony.econ.firms.level[int(o.sit)]) == 2, "one company went up, one keeps posts: %s" % str(_kept(a)))
	t.check(a.state_hash() == b.state_hash() and a.state_hash() == j.state_hash(), "the same hash at the start")
	for h in 2 * DE.HOURS_PER_DAY:
		for i in HOUR:
			a.step()
			b.step()
			j.step()
		if a.state_hash() != b.state_hash() or a.state_hash() != j.state_hash():
			t.check(false, "apart at hour %d: %d %d %d" % [h + 1, a.state_hash(), b.state_hash(), j.state_hash()])
			return
	t.check(true, "two days together")

## The same companies in a save of this version (or of the first builds with levels, which have the same goods).
func test_worlds_of_this_version_are_left_alone(t) -> void:
	var o := _ready_town(t)
	if o.is_empty():
		return
	var s0 = _load(o.d)
	t.check(s0.state_hash() == int(o.hash) and _kept(s0).is_empty(), "a new world loads as it was saved")
	t.check(not (s0.to_dict().colony.econ.firms as Dictionary).has("kept"), "a new world's save has no new key")
	var shop: int = o.shop
	var j2 := int(DE.SECTORS[int(o.d.colony.econ.firms.kind[shop])].jobs)
	var s = _load(_save({shop: [2, j2 * 4]}, DE.G))
	t.check(int(s.colony.econ.firms.level[shop]) == 2 and _kept(s).is_empty(), "a company of a new save keeps its level and gets no extra posts")
	var days := _run(s, [shop])
	print("old_firm_levels not repaired: %d -> %s" % [j2 * 4, str(days)])
	t.check(int(days[0][0]) <= j2 * 2, "without the repair the first day lays off everybody over the posts: %s" % str(days))
	for i in DE.HOURS_PER_DAY * HOUR:
		s0.step()
	print("old_firm_levels new world hash: load %d, a day on %d" % [int(o.hash), s0.state_hash()])
